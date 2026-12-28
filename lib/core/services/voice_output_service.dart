import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'voice_input_service.dart' show ProcessSpawner, kVoiceInstallHint;
import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Which voice speaks: piper on Linux, the system's own voice elsewhere.
enum TtsEngine {
  /// piper synthesizes a wav, PipeWire (or Pulse, or ALSA) plays it.
  piper,

  /// macOS: `/usr/bin/say` writes an AIFF, `/usr/bin/afplay` plays it.
  /// Both ship with every Mac; the voice is the one chosen in System
  /// Settings → Accessibility → Spoken Content.
  macSay,

  /// Windows: the system voice (System.Speech, SAPI) through Windows
  /// PowerShell 5.1, which ships with every Windows 10 and 11; an Italian
  /// voice when one is installed. The same PowerShell plays the wav.
  windowsSapi,
}

/// What text-to-speech found on this machine. Same philosophy as the input
/// side: CLI-first, local-first — no audio (or text) ever leaves the
/// computer.
class TtsTooling {
  /// Absolute path of the program that synthesizes: piper, `say` or
  /// PowerShell. Null when missing.
  final String? piper;

  /// Absolute path of the voice model (.onnx) for piper; for the system
  /// voices of macOS and Windows, [kSystemVoice]. Null when missing.
  final String? voice;

  /// Absolute path of the player, or null.
  final String? player;

  /// The system the hint speaks for; null is this machine. Tests set it.
  final HostOs? os;

  final TtsEngine engine;

  const TtsTooling({
    this.piper,
    this.voice,
    this.player,
    this.os,
    this.engine = TtsEngine.piper,
  });

  bool get ready => piper != null && voice != null && player != null;

  /// Verbatim UI copy for whatever is missing — silence must never be
  /// a mystery.
  String get missingHint {
    if (ready) return '';
    switch (engine) {
      case TtsEngine.macSay:
        return 'Per la voce del Core su macOS mancano say e afplay in '
            '/usr/bin: fanno parte del sistema, quindi qualcosa li ha tolti.';
      case TtsEngine.windowsSapi:
        return 'Per la voce del Core su Windows manca Windows PowerShell '
            '(System32\\WindowsPowerShell\\v1.0\\powershell.exe).';
      case TtsEngine.piper:
        break;
    }
    final missing = <String>[
      if (piper == null) 'piper, che legge il testo',
      if (voice == null) 'una voce',
      if (player == null) 'il programma che riproduce l\'audio',
    ];
    return 'Per la voce del Core manca: ${missing.join('; ')}. '
        '$kVoiceInstallHint';
  }
}

/// The [TtsTooling.voice] of the system voices (no model file).
const kSystemVoice = 'system';

/// Quotes [s] for a PowerShell single-quoted string.
String psQuote(String s) => "'${s.replaceAll("'", "''")}'";

/// The PowerShell that reads [textFile] (UTF-8) and writes [wav] with the
/// system voice, Italian when installed.
String sapiSynthScript(String textFile, String wav) =>
    r"$ErrorActionPreference='Stop'; "
    'Add-Type -AssemblyName System.Speech; '
    r'$s=New-Object System.Speech.Synthesis.SpeechSynthesizer; '
    r'$v=$s.GetInstalledVoices() | Where-Object { $_.Enabled -and '
    r"$_.VoiceInfo.Culture.TwoLetterISOLanguageName -eq 'it' } | "
    'Select-Object -First 1; '
    r'if ($v) { $s.SelectVoice($v.VoiceInfo.Name) }; '
    '\$t=[IO.File]::ReadAllText(${psQuote(textFile)},[Text.Encoding]::UTF8); '
    '\$s.SetOutputToWaveFile(${psQuote(wav)}); '
    r'$s.Speak($t); $s.Dispose()';

/// The PowerShell that plays [wav] and returns when it ends.
String sapiPlayScript(String wav) =>
    '(New-Object System.Media.SoundPlayer ${psQuote(wav)}).PlaySync()';

const _psFlags = ['-NoProfile', '-NonInteractive', '-Command'];

/// Speaks assistant replies with a local voice. One utterance at a time:
/// speaking again stops the previous one — the Core does not talk over
/// itself.
class VoiceOutputService {
  final ProcessSpawner _spawn;
  final String home;
  final String tmpDir;
  final HostOs os;
  final Map<String, String> _env;
  final bool Function(String path) _isFile;

  VoiceOutputService({
    ProcessSpawner? spawn,
    String? home,
    String? tmpDir,
    HostOs? os,
    Map<String, String>? env,
    bool Function(String path)? isFile,
  }) : _spawn = spawn ?? Process.start,
       home = home ?? (userHomeDir() ?? ''),
       tmpDir = tmpDir ?? Directory.systemTemp.path,
       os = os ?? hostOsFrom(Platform.operatingSystem),
       _env = env ?? Platform.environment,
       _isFile = isFile ?? ((p) => File(p).existsSync());

  Process? _player;

  /// The synthesizer while it works. Tracked because stop() used to only
  /// know about the player: muting DURING synthesis was a no-op, and two
  /// fast calls produced two voices at once — the first one unkillable.
  Process? _synth;

  /// Bumped by every [speak] and every [stop]: an utterance whose
  /// generation is stale must never reach the speakers.
  int _generation = 0;

  /// Speech beyond this is an essay, not a reply: the voice reads the
  /// beginning and the eye reads the rest.
  static const int maxSpokenChars = 600;

  List<String> get piperCandidates => [
    '$home/ai/piper/piper/piper',
    '/usr/local/bin/piper',
    // The voice kit the app installs (core/setup).
    '$home/ai/voice/venv/bin/piper',
  ];

  List<String> get voiceCandidates => [
    '$home/ai/piper/voices/it_IT-paola-medium.onnx',
    '$home/ai/piper/voices/it_IT-riccardo-x_low.onnx',
    // What the voice kit downloads for the app's other languages.
    '$home/ai/piper/voices/en_US-lessac-medium.onnx',
    '$home/ai/piper/voices/es_ES-davefx-medium.onnx',
    '$home/ai/piper/voices/pt_BR-faber-medium.onnx',
    '$home/ai/piper/voices/zh_CN-huayan-medium.onnx',
  ];

  static const playerCandidates = [
    '/usr/bin/pw-play',
    '/usr/bin/paplay',
    '/usr/bin/aplay',
  ];

  /// Windows PowerShell 5.1, from the system folder: never PATH.
  String get windowsPowerShell {
    final root = _env['SystemRoot'] ?? _env['SYSTEMROOT'] ?? r'C:\Windows';
    return '$root\\System32\\WindowsPowerShell\\v1.0\\powershell.exe';
  }

  TtsTooling detect() {
    String? first(Iterable<String> paths) {
      for (final p in paths) {
        if (_isFile(p)) return p;
      }
      return null;
    }

    switch (os) {
      case HostOs.macos:
        final say = first(['/usr/bin/say']);
        return TtsTooling(
          piper: say,
          voice: say == null ? null : kSystemVoice,
          player: first(['/usr/bin/afplay']),
          os: os,
          engine: TtsEngine.macSay,
        );
      case HostOs.windows:
        final ps = first([windowsPowerShell]);
        return TtsTooling(
          piper: ps,
          voice: ps == null ? null : kSystemVoice,
          player: ps,
          os: os,
          engine: TtsEngine.windowsSapi,
        );
      case HostOs.linux || HostOs.android || HostOs.other:
        return TtsTooling(
          piper: first(piperCandidates),
          voice: first(voiceCandidates),
          player: first(playerCandidates),
          os: os,
        );
    }
  }

  /// The file the synthesizer writes for [engine]: AIFF for `say`.
  static String audioExtension(TtsEngine engine) =>
      engine == TtsEngine.macSay ? 'aiff' : 'wav';

  /// The argv of the synthesizer writing [out]. piper and `say` read the
  /// text on stdin; PowerShell reads it from [textFile] (stdin there goes
  /// through the console code page and loses the accents).
  static List<String> synthArgs(TtsTooling t, String out, {String? textFile}) =>
      switch (t.engine) {
        TtsEngine.piper => ['--model', t.voice!, '--output_file', out],
        // AIFF by itself; a .wav has to be asked for with its format.
        TtsEngine.macSay => [
          '-o',
          out,
          if (out.endsWith('.wav')) ...[
            '--file-format=WAVE',
            '--data-format=LEI16@22050',
          ],
          '-f',
          '-',
        ],
        TtsEngine.windowsSapi => [..._psFlags, sapiSynthScript(textFile!, out)],
      };

  /// The argv of the player of [audio].
  static List<String> playerArgs(TtsTooling t, String audio) =>
      switch (t.engine) {
        TtsEngine.piper || TtsEngine.macSay => [audio],
        TtsEngine.windowsSapi => [..._psFlags, sapiPlayScript(audio)],
      };

  /// Synthesizes [phrase] into [out] and waits for it: [speak]'s first
  /// half, public so the CI of each system can check the real voice
  /// writes a file. True when the synthesizer ended well.
  Future<bool> synthesizeTo(String phrase, String out) async {
    final tooling = detect();
    // A player is only needed to hear it here.
    if (tooling.piper == null || tooling.voice == null) return false;
    final synth = await _startSynth(tooling, phrase, out);
    final code = await _await(synth);
    _deleteQuietly(_textFileOf(out));
    return code == 0 && _isFile(out);
  }

  /// [text] as a WAV (16 bits, mono), for a voice that comes out somewhere
  /// else: a linked Echo. Null when there is nothing to say or no
  /// synthesizer; no player is needed, and nothing plays here.
  Future<Uint8List?> synthesizeWav(String text) async {
    final phrase = speakable(text);
    if (phrase.isEmpty) return null;
    final dir = await Directory(tmpDir).createTemp('brainiac_wav_');
    try {
      final out = '${dir.path}${Platform.pathSeparator}voice.wav';
      if (!await synthesizeTo(phrase, out)) return null;
      return await File(out).readAsBytes();
    } on FileSystemException {
      return null;
    } finally {
      try {
        await dir.delete(recursive: true);
      } on FileSystemException {
        // Still held for a moment (Windows): the system clears its folder.
      }
    }
  }

  static String _textFileOf(String out) => '$out.txt';

  Future<Process> _startSynth(TtsTooling t, String phrase, String out) async {
    String? textFile;
    if (t.engine == TtsEngine.windowsSapi) {
      textFile = _textFileOf(out);
      File(textFile).writeAsStringSync(phrase, flush: true);
    }
    final synth = await _spawn(t.piper!, synthArgs(t, out, textFile: textFile));
    if (t.engine != TtsEngine.windowsSapi) synth.stdin.write(phrase);
    await synth.stdin.close();
    return synth;
  }

  /// Drains [p]'s pipes (a full buffer would block it) and waits at most
  /// 30 s for its exit code.
  static Future<int> _await(Process p) async {
    final outSub = p.stdout.listen((_) {});
    final errSub = p.stderr.listen((_) {});
    final code = await p.exitCode.timeout(
      const Duration(seconds: 30),
      onTimeout: () {
        p.kill(ProcessSignal.sigkill);
        return -9;
      },
    );
    await outSub.cancel();
    await errSub.cancel();
    return code;
  }

  /// Strips what a voice cannot read aloud: fenced code, inline backticks,
  /// markdown furniture. Public and pure — tested on its own.
  static String speakable(String text) {
    var t = text.replaceAll(RegExp(r'```[\s\S]*?```'), ' (codice omesso) ');
    t = t.replaceAll(RegExp(r'`[^`]*`'), ' ');
    t = t.replaceAll(RegExp(r'[*_#>|]'), ' ');
    t = t.replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.length > maxSpokenChars ? '${t.substring(0, maxSpokenChars)}…' : t;
  }

  bool get isSpeaking => _player != null || _synth != null;

  /// The phrase coming out of the speakers now, or null: what the Core on
  /// the screen shows in its bubble while it talks (spec
  /// 2026-12-16-core-companion-design).
  String? get saying => _saying;
  String? _saying;
  final _sayingChanges = StreamController<String?>.broadcast();

  /// Every change of [saying]: the phrase when it starts, null when it ends
  /// or is stopped.
  Stream<String?> get sayingChanges => _sayingChanges.stream;

  void _setSaying(String? phrase) {
    if (_saying == phrase) return;
    _saying = phrase;
    if (!_sayingChanges.isClosed) _sayingChanges.add(phrase);
  }

  /// Synthesizes and plays [text]. Returns false when tooling is missing,
  /// there is nothing speakable, or the utterance was cancelled mid-flight.
  /// Never throws.
  Future<bool> speak(String text) async {
    final tooling = detect();
    if (!tooling.ready) return false;
    final phrase = speakable(text);
    if (phrase.isEmpty) return false;

    // Claim a generation SYNCHRONOUSLY, before the first await: a stop()
    // that lands while this utterance is still setting up must invalidate
    // it. (Capturing after `await stop()` left exactly that hole — the Core
    // spoke after being silenced.) Claiming also invalidates any previous
    // utterance still in flight: one voice at a time, by construction.
    final mine = ++_generation;
    await _cancelProcesses();
    final ext = audioExtension(tooling.engine);
    final wav =
        '$tmpDir/brainiac_tts_${DateTime.now().millisecondsSinceEpoch}.$ext';
    try {
      final synth = await _startSynth(tooling, phrase, wav);
      if (mine != _generation) return _abort(synth, wav);
      _synth = synth;
      final code = await _await(synth);
      _deleteQuietly(_textFileOf(wav));
      if (_synth == synth) _synth = null;
      if (code != 0 || mine != _generation) return _abort(null, wav);

      final player = await _spawn(tooling.player!, playerArgs(tooling, wav));
      if (mine != _generation) return _abort(player, wav);
      _player = player;
      _setSaying(phrase);
      unawaited(
        player.exitCode.whenComplete(() {
          if (_player == player) {
            _player = null;
            _setSaying(null);
          }
          _deleteQuietly(wav);
        }),
      );
      return true;
    } catch (_) {
      _deleteQuietly(wav);
      _deleteQuietly(_textFileOf(wav));
      return false;
    } finally {
      if (_synth != null && mine != _generation) _synth = null;
    }
  }

  /// Kills [proc] (when given), removes the temp wav, and reports failure.
  bool _abort(Process? proc, String wav) {
    if (proc != null) {
      proc.kill(ProcessSignal.sigkill);
      unawaited(proc.exitCode.catchError((_) => -1));
    }
    _deleteQuietly(wav);
    return false;
  }

  static void _deleteQuietly(String path) {
    try {
      final f = File(path);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }

  /// Silences the Core immediately — including an utterance still being
  /// synthesized, which has not reached the speakers yet.
  Future<void> stop() async {
    _generation++;
    await _cancelProcesses();
    _setSaying(null);
  }

  /// Kills whatever is running, WITHOUT claiming a generation — [speak]
  /// claims its own first, so it must not invalidate itself here.
  Future<void> _cancelProcesses() async {
    final synth = _synth;
    _synth = null;
    if (synth != null) {
      synth.kill(ProcessSignal.sigkill);
      unawaited(synth.exitCode.catchError((_) => -1));
    }
    final p = _player;
    _player = null;
    if (p != null) {
      p.kill(ProcessSignal.sigterm);
      // Reap so no zombie lingers; outcome is irrelevant.
      unawaited(p.exitCode.catchError((_) => -1));
    }
  }
}

/// Decides whether a state transition warrants speech: exactly when a NEW
/// assistant message has just landed and generation is finished. Pure — the
/// panel wiring stays one line and this logic gets real tests.
bool shouldSpeakTransition({
  required bool enabled,
  required bool wasLoading,
  required bool isLoading,
  required String? lastMessageRole,
}) {
  return enabled && wasLoading && !isLoading && lastMessageRole == 'assistant';
}
