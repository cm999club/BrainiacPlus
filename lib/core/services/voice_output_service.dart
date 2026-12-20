import 'dart:async';
import 'dart:io';

import 'voice_input_service.dart' show ProcessSpawner, voiceOffLinuxHint;
import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// What text-to-speech found on this machine. Same philosophy as the input
/// side: CLI-first, local-first — piper synthesizes, PipeWire plays, no
/// audio (or text) ever leaves the computer.
class TtsTooling {
  /// Absolute path of the piper binary, or null.
  final String? piper;

  /// Absolute path of the voice model (.onnx), or null.
  final String? voice;

  /// Absolute path of the wav player, or null.
  final String? player;

  /// The system the hint speaks for; null is this machine. Tests set it.
  final HostOs? os;

  const TtsTooling({this.piper, this.voice, this.player, this.os});

  bool get ready => piper != null && voice != null && player != null;

  /// Verbatim UI copy for whatever is missing — silence must never be
  /// a mystery.
  String get missingHint {
    if (ready) return '';
    final off = voiceOffLinuxHint(os, 'La voce del Core');
    if (off != null) return off;
    final missing = <String>[
      if (piper == null) 'piper (binario in ~/ai/piper/piper/piper)',
      if (voice == null) 'una voce (~/ai/piper/voices/it_IT-paola-medium.onnx)',
      if (player == null) 'un riproduttore audio (pw-play)',
    ];
    return 'Per la voce del Core manca: ${missing.join('; ')}.';
  }
}

/// Speaks assistant replies with a local neural voice (piper). One utterance
/// at a time: speaking again stops the previous one — the Core does not talk
/// over itself.
class VoiceOutputService {
  final ProcessSpawner _spawn;
  final String home;
  final String tmpDir;

  VoiceOutputService({ProcessSpawner? spawn, String? home, String? tmpDir})
    : _spawn = spawn ?? Process.start,
      home = home ?? (userHomeDir() ?? ''),
      tmpDir = tmpDir ?? Directory.systemTemp.path;

  Process? _player;

  /// The piper process while it synthesizes. Tracked because stop() used to
  /// only know about the player: muting DURING synthesis was a no-op, and
  /// two fast calls produced two voices at once — the first one unkillable.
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
  ];

  List<String> get voiceCandidates => [
    '$home/ai/piper/voices/it_IT-paola-medium.onnx',
    '$home/ai/piper/voices/it_IT-riccardo-x_low.onnx',
  ];

  static const playerCandidates = [
    '/usr/bin/pw-play',
    '/usr/bin/paplay',
    '/usr/bin/aplay',
  ];

  TtsTooling detect() {
    String? first(Iterable<String> paths) {
      for (final p in paths) {
        if (File(p).existsSync()) return p;
      }
      return null;
    }

    return TtsTooling(
      piper: first(piperCandidates),
      voice: first(voiceCandidates),
      player: first(playerCandidates),
    );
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
    final wav =
        '$tmpDir/brainiac_tts_${DateTime.now().millisecondsSinceEpoch}.wav';
    try {
      final synth = await _spawn(tooling.piper!, [
        '--model',
        tooling.voice!,
        '--output_file',
        wav,
      ]);
      if (mine != _generation) return _abort(synth, wav);
      _synth = synth;

      synth.stdin.write(phrase);
      await synth.stdin.close();
      // Drain pipes so piper can't block on full buffers.
      final outSub = synth.stdout.listen((_) {});
      final errSub = synth.stderr.listen((_) {});
      final code = await synth.exitCode.timeout(
        const Duration(seconds: 30),
        onTimeout: () {
          synth.kill(ProcessSignal.sigkill);
          return -9;
        },
      );
      await outSub.cancel();
      await errSub.cancel();
      if (_synth == synth) _synth = null;
      if (code != 0 || mine != _generation) return _abort(null, wav);

      final player = await _spawn(tooling.player!, [wav]);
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
