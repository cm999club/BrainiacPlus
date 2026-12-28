import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';
import 'package:brainiac_plus/core/services/spoken_words.dart';

/// Spawns a long-lived process the caller can stop — recording needs
/// start/stop, not run-to-completion (which is what ProcessRunner does).
/// Injectable so tests never touch a real microphone.
typedef ProcessSpawner =
    Future<Process> Function(String executable, List<String> args);

/// What the voice pipeline found on this machine. Voice is CLI-first by
/// design (pubspec is locked, and Flutter STT plugins don't support Linux):
/// PipeWire records, whisper.cpp transcribes — both invoked as processes.
class VoiceTooling {
  /// Absolute path of the recorder, or null when none is installed.
  final String? recorder;

  /// Absolute path of Handy (cjpais/Handy), the preferred speech engine
  /// (spec 2026-11-05, D11): ~0.5 s per sentence here, Italian right.
  final String? handy;

  /// Absolute path of whisper.cpp's CLI, or null when not installed: the
  /// fallback engine.
  final String? whisper;

  /// The whisper model, or null.
  final String? model;

  /// The script [whisper] runs, when that is the Python of the voice kit
  /// the app installs (`~/ai/voice`, core/setup); null for whisper-cli.
  final String? script;

  /// The system the hint speaks for; null is this machine. Tests set it.
  final HostOs? os;

  const VoiceTooling({
    this.recorder,
    this.handy,
    this.whisper,
    this.model,
    this.script,
    this.os,
  });

  bool get _whisperReady => whisper != null && model != null;

  bool get ready => recorder != null && (handy != null || _whisperReady);

  /// Which engine transcribes: Handy when installed, else whisper.cpp.
  String get engine => handy != null
      ? 'Handy'
      : _whisperReady
      ? 'whisper.cpp'
      : '';

  /// What is missing for listening, in Italian; empty when [ready]. The
  /// app installs it by itself: the hint says where, not how to compile.
  String get missingHint {
    if (ready) return '';
    final missing = <String>[
      if (recorder == null) 'il registratore del microfono',
      if (handy == null && !_whisperReady)
        'whisper, che trasforma la voce in testo',
    ];
    return 'Per l\'ascolto manca: ${missing.join(' e ')}. $kVoiceInstallHint';
  }
}

/// Where the voice is installed with a click.
const kVoiceInstallHint =
    'Si installa con un clic da Impostazioni → Voce, senza terminale.';

enum VoiceCaptureState { idle, recording, transcribing }

/// Why a capture ended without anyone stopping it.
enum VoiceCaptureEnd {
  /// It reached [VoiceInputService.maxRecording].
  limit,

  /// The recorder went away: device unplugged, PipeWire restarted, killed.
  lost,
}

/// An audio capture source the system offers.
class AudioSource {
  /// PipeWire/Pulse node name — what `pw-record --target` takes.
  final String id;

  /// Human name from the audio server.
  final String label;

  /// True for `.monitor` sources: these capture what the SPEAKERS play, not
  /// a microphone. Recording one when the user expects their voice is both
  /// useless and a privacy surprise, so they are never chosen implicitly.
  final bool isMonitor;

  const AudioSource({
    required this.id,
    required this.label,
    required this.isMonitor,
  });
}

/// What the machine can actually hear right now.
enum MicHealth {
  /// At least one real (non-monitor) capture source exists.
  ok,

  /// The audio server only offers monitors — no microphone is connected, or
  /// its card profile is off.
  onlyMonitors,

  /// No sources at all, or the audio server did not answer.
  none,
}

/// The verdict plus the sources it was drawn from.
class MicDiagnosis {
  final MicHealth health;
  final List<AudioSource> sources;

  const MicDiagnosis({required this.health, required this.sources});

  List<AudioSource> get realInputs =>
      sources.where((s) => !s.isMonitor).toList();

  /// The source to record from when the user has not pinned one.
  ///
  /// Deliberately not "the system default": plugging in a headset does not
  /// necessarily move PipeWire's default away from an HDMI monitor, so
  /// deferring to it can record the speakers while a perfectly good
  /// microphone sits unused. Naming a real input explicitly is what makes
  /// "collega le cuffie e parla" work without a trip to the settings.
  ///
  /// Prefers a headset over a built-in mic: if someone connected one, that
  /// is the one they intend to talk into.
  AudioSource? get preferred {
    final real = realInputs;
    if (real.isEmpty) return null;
    return real.firstWhere(_looksLikeHeadset, orElse: () => real.first);
  }

  static bool _looksLikeHeadset(AudioSource source) {
    final id = source.id.toLowerCase();
    return id.contains('headset') ||
        id.contains('headphone') ||
        id.contains('usb') ||
        id.contains('bluez');
  }

  /// Exactly what is wrong and what to do about it — shown verbatim.
  String get explanation => switch (health) {
    MicHealth.ok => '',
    MicHealth.onlyMonitors =>
      'Nessun microfono collegato: il sistema espone solo sorgenti "monitor" '
          '(ciò che esce dalle casse). Collega un microfono, poi riprova — '
          'oppure scegli esplicitamente una sorgente dal menu del microfono.',
    MicHealth.none =>
      'Il server audio non espone sorgenti di cattura. Verifica che PipeWire '
          'sia attivo (systemctl --user status pipewire).',
  };
}

/// Records from the default mic and transcribes locally: Handy when it is
/// installed (D11), whisper.cpp otherwise.
/// The transcript goes to the composer for review — voice never auto-sends:
/// the user stays the last gate before the model.
class VoiceInputService {
  final ProcessSpawner _spawn;
  final String home;

  /// Where the temporary WAV lands; injectable for tests.
  final String tmpDir;

  VoiceInputService({
    ProcessSpawner? spawn,
    String? home,
    String? tmpDir,
    List<String>? handyCandidates,
    HostOs? os,
    bool Function(String path)? isFile,
  }) : _spawn = spawn ?? Process.start,
       os = os ?? hostOsFrom(Platform.operatingSystem),
       _isFile = isFile ?? ((p) => File(p).existsSync()),
       home = home ?? (userHomeDir() ?? ''),
       tmpDir = tmpDir ?? Directory.systemTemp.path,
       _handyCandidates = handyCandidates;

  final List<String>? _handyCandidates;

  /// The system this runs on; injectable so the Mac branches are tested.
  final HostOs os;
  final bool Function(String path) _isFile;

  /// Where Handy may be installed; injectable so tests choose the engine.
  List<String> get handyCandidates =>
      _handyCandidates ??
      ['/usr/bin/handy', '/usr/local/bin/handy', '$home/.local/bin/handy'];

  Process? _recording;
  String? _wavPath;

  /// Set synchronously by [startRecording] before its first await, so two
  /// fast taps cannot spawn two recorders (the second would orphan the
  /// first, leaving the mic open and a WAV growing in /tmp forever).
  bool _starting = false;

  /// A capture nobody stops would grow without bound. Real speech is short;
  /// this is the safety net, not the UX.
  static const Duration maxRecording = Duration(minutes: 5);
  Timer? _watchdog;

  /// Told when the microphone closed on its own. The recording waits for
  /// [stopAndTranscribe] or [cancel]. Without this the screen kept saying
  /// «Sto ascoltando» over a microphone closed minutes before.
  void Function(VoiceCaptureEnd end)? onCaptureEnded;

  /// Recorder candidates in preference order (PipeWire first: it is the
  /// stack every current desktop runs).
  static const recorderCandidates = [
    '/usr/bin/pw-record',
    '/usr/bin/parecord',
    '/usr/bin/arecord',
  ];

  /// On a Mac ffmpeg records through AVFoundation: Homebrew's, on Apple
  /// Silicon first, then Intel.
  static const macRecorderCandidates = [
    '/opt/homebrew/bin/ffmpeg',
    '/usr/local/bin/ffmpeg',
  ];

  /// The recorder the voice kit brings where the system has none.
  String get kitRecorder =>
      '$home/ai/voice/bin/ffmpeg${os == HostOs.windows ? '.exe' : ''}';

  /// The voice kit's Python and its script (core/setup).
  String get kitPython => os == HostOs.windows
      ? '$home/ai/voice/venv/Scripts/python.exe'
      : '$home/ai/voice/venv/bin/python';
  String get kitScript => '$home/ai/voice/transcribe.py';

  /// whisper.cpp CLI candidates relative to [home].
  List<String> get whisperCandidates => [
    '$home/ai/whisper.cpp/build/bin/whisper-cli',
    '$home/ai/whisper.cpp/build/bin/main',
    '/usr/local/bin/whisper-cli',
    if (os == HostOs.macos) '/opt/homebrew/bin/whisper-cli',
  ];

  List<String> get modelCandidates => [
    '$home/ai/whisper.cpp/models/ggml-small.bin',
    '$home/ai/whisper.cpp/models/ggml-base.bin',
  ];

  /// Probes the machine. Cheap sync checks — call freely.
  VoiceTooling detect() {
    String? first(Iterable<String> paths) {
      for (final p in paths) {
        if (_isFile(p)) return p;
      }
      return null;
    }

    // whisper-cli first: someone built it for this machine.
    final cli = first(whisperCandidates);
    final kit = cli == null && _isFile(kitPython) && _isFile(kitScript);
    return VoiceTooling(
      os: os,
      recorder: first(switch (os) {
        HostOs.macos => [...macRecorderCandidates, kitRecorder],
        HostOs.windows => [kitRecorder],
        _ => recorderCandidates,
      }),
      // Handy's command line is the Linux package's: not looked for on a
      // Mac or on Windows.
      handy: os == HostOs.macos || os == HostOs.windows
          ? null
          : first(handyCandidates),
      whisper: cli ?? (kit ? kitPython : null),
      script: kit ? kitScript : null,
      model: first(modelCandidates),
    );
  }

  /// The recorder invocation: 16 kHz mono WAV, whisper's native diet.
  /// [deviceId] pins a specific source; null lets the server choose.
  static List<String> recorderArgs(
    String recorder,
    String wavPath, {
    String? deviceId,
  }) {
    if (recorder.endsWith('ffmpeg.exe')) {
      // DirectShow has no default microphone: [startRecording] names one.
      // «q» on stdin makes ffmpeg close the WAV.
      return [
        '-hide_banner',
        '-loglevel',
        'error',
        '-f',
        'dshow',
        '-audio_buffer_size',
        '50',
        '-i',
        'audio=${deviceId ?? ''}',
        '-ar',
        '16000',
        '-ac',
        '1',
        '-y',
        wavPath,
      ];
    }
    if (recorder.endsWith('ffmpeg')) {
      // AVFoundation takes «video:audio»: no video, the default microphone
      // or the one picked by its index. SIGINT makes ffmpeg close the WAV.
      return [
        '-hide_banner',
        '-loglevel',
        'error',
        '-f',
        'avfoundation',
        '-i',
        ':${deviceId ?? 'default'}',
        '-ar',
        '16000',
        '-ac',
        '1',
        '-y',
        wavPath,
      ];
    }
    if (recorder.endsWith('pw-record')) {
      return [
        if (deviceId != null) ...['--target', deviceId],
        '--rate',
        '16000',
        '--channels',
        '1',
        wavPath,
      ];
    }
    if (recorder.endsWith('parecord')) {
      return [
        if (deviceId != null) '--device=$deviceId',
        '--rate=16000',
        '--channels=1',
        '--file-format=wav',
        wavPath,
      ];
    }
    // arecord
    return [
      if (deviceId != null) ...['-D', deviceId],
      '-r',
      '16000',
      '-c',
      '1',
      '-f',
      'S16_LE',
      wavPath,
    ];
  }

  /// Parses `pactl list short sources`. Pure — the line format is the
  /// contract, so it gets its own test instead of a live audio server.
  static List<AudioSource> parseSources(String pactlShortOutput) {
    final out = <AudioSource>[];
    for (final line in pactlShortOutput.split('\n')) {
      final cols = line.split('\t');
      if (cols.length < 2) continue;
      final id = cols[1].trim();
      if (id.isEmpty) continue;
      out.add(
        AudioSource(
          id: id,
          label: _prettySourceName(id),
          isMonitor: id.endsWith('.monitor'),
        ),
      );
    }
    return out;
  }

  /// Turns a node name into something a human can pick from a menu.
  static String _prettySourceName(String id) {
    if (id.endsWith('.monitor')) {
      return 'Audio di sistema (monitor)';
    }
    if (id.contains('usb')) return 'Microfono USB';
    if (id.contains('bluez') || id.contains('bluetooth')) {
      return 'Microfono Bluetooth';
    }
    if (id.contains('analog')) return 'Microfono analogico';
    return id;
  }

  /// Parses the audio half of `ffmpeg -f avfoundation -list_devices true`
  /// (it prints on stderr): the lines «[…] [0] MacBook Pro Microphone» after
  /// «AVFoundation audio devices:». The id is the index ffmpeg takes.
  static List<AudioSource> parseAvfoundationAudio(String ffmpegStderr) {
    final out = <AudioSource>[];
    var inAudio = false;
    final entry = RegExp(r'\]\s*\[(\d+)\]\s+(.+)$');
    for (final line in ffmpegStderr.split('\n')) {
      if (line.contains('AVFoundation audio devices')) {
        inAudio = true;
        continue;
      }
      if (line.contains('AVFoundation video devices')) inAudio = false;
      if (!inAudio) continue;
      final m = entry.firstMatch(line.trimRight());
      if (m == null) continue;
      out.add(
        AudioSource(
          id: m.group(1)!,
          label: m.group(2)!.trim(),
          isMonitor: false,
        ),
      );
    }
    return out;
  }

  /// Parses `ffmpeg -f dshow -list_devices true` (on stderr): each
  /// «"Microfono (Realtek)" (audio)» with, on the next line, its alternative
  /// name, which is unique and has no accents to lose. That is the id.
  static List<AudioSource> parseDshowAudio(String ffmpegStderr) {
    final out = <AudioSource>[];
    final entry = RegExp(r'"(.+)"\s+\(([^)]*)\)\s*$');
    final alternative = RegExp(r'Alternative name\s+"(.+)"');
    String? label;
    for (final raw in ffmpegStderr.split('\n')) {
      final line = raw.trimRight();
      final alt = alternative.firstMatch(line);
      if (alt != null) {
        if (label != null) {
          out.add(
            AudioSource(id: alt.group(1)!, label: label, isMonitor: false),
          );
        }
        label = null;
        continue;
      }
      final m = entry.firstMatch(line);
      if (m != null) label = m.group(2)!.contains('audio') ? m.group(1) : null;
    }
    return out;
  }

  /// What ffmpeg can record from: AVFoundation on a Mac, DirectShow on
  /// Windows.
  Future<MicDiagnosis> _diagnoseFfmpeg() async {
    final windows = os == HostOs.windows;
    final ffmpeg = detect().recorder;
    if (ffmpeg == null) {
      return const MicDiagnosis(health: MicHealth.none, sources: []);
    }
    try {
      final proc = await _spawn(ffmpeg, [
        '-hide_banner',
        '-f',
        windows ? 'dshow' : 'avfoundation',
        '-list_devices',
        'true',
        '-i',
        windows ? 'dummy' : '',
      ]);
      unawaited(proc.stdout.drain<void>());
      final text = await proc.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .join();
      await proc.exitCode.timeout(
        const Duration(seconds: 4),
        onTimeout: () => -9,
      );
      final sources = windows
          ? parseDshowAudio(text)
          : parseAvfoundationAudio(text);
      return MicDiagnosis(
        health: sources.isEmpty ? MicHealth.none : MicHealth.ok,
        sources: sources,
      );
    } catch (_) {
      return const MicDiagnosis(health: MicHealth.none, sources: []);
    }
  }

  /// Asks the audio server what it can hear. Never throws.
  Future<MicDiagnosis> diagnose() async {
    if (os == HostOs.macos || os == HostOs.windows) return _diagnoseFfmpeg();
    try {
      final proc = await _spawn('/usr/bin/pactl', ['list', 'short', 'sources']);
      final text = await proc.stdout.transform(utf8.decoder).join();
      unawaited(proc.stderr.drain<void>());
      await proc.exitCode.timeout(
        const Duration(seconds: 4),
        onTimeout: () => -9,
      );
      final sources = parseSources(text);
      if (sources.isEmpty) {
        return const MicDiagnosis(health: MicHealth.none, sources: []);
      }
      final health = sources.any((s) => !s.isMonitor)
          ? MicHealth.ok
          : MicHealth.onlyMonitors;
      return MicDiagnosis(health: health, sources: sources);
    } catch (_) {
      return const MicDiagnosis(health: MicHealth.none, sources: []);
    }
  }

  /// The language whisper is told to expect when nothing else is chosen.
  ///
  /// NOT `auto`. Whisper decides the language from the opening moments of
  /// the clip, and a spoken sentence gives it very little to go on: on a
  /// five-second sample from this machine it picked Norwegian Nynorsk with
  /// 0.70 confidence. When it lands on Spanish — acoustically the closest
  /// neighbour to Italian — it transcribes Italian speech into Spanish
  /// words, the model dutifully answers in Spanish, and the Italian voice
  /// reads that answer aloud. The wrong-sounding voice is the last link in
  /// a chain that broke at the first.
  static const String defaultLanguage = 'it';

  /// whisper.cpp invocation: transcript on stdout, no timestamps.
  static List<String> whisperArgs(
    String model,
    String wavPath, {
    String language = defaultLanguage,
    String? script,
  }) => [
    ?script,
    '-m', model,
    '-f', wavPath,
    '-l', language,
    '-nt', // no timestamps
    '--no-prints', // banner off: stdout is ONLY the transcript
  ];

  bool get isRecording => _recording != null;

  /// Starts capturing on [deviceId] (null = the server's default).
  /// Returns false when no recorder exists.
  Future<bool> startRecording({String? deviceId}) async {
    if (_recording != null || _starting) return true;
    final tooling = detect();
    final recorder = tooling.recorder;
    if (recorder == null) return false;
    _starting = true;
    final wav =
        '$tmpDir/brainiac_voice_${DateTime.now().millisecondsSinceEpoch}.wav';
    try {
      var device = deviceId;
      if (os == HostOs.windows && device == null) {
        device = (await diagnose()).preferred?.id;
        if (device == null) return false;
      }
      final proc = await _spawn(
        recorder,
        recorderArgs(recorder, wav, deviceId: device),
      );
      _recording = proc;
      _wavPath = wav;
      var end = VoiceCaptureEnd.lost;
      _watchdog = Timer(maxRecording, () {
        end = VoiceCaptureEnd.limit;
        unawaited(_closeRecorder(proc, windows: os == HostOs.windows));
      });
      unawaited(
        proc.exitCode.then((_) {
          // Stopped or cancelled by someone: not ours to tell.
          if (!identical(_recording, proc)) return;
          _watchdog?.cancel();
          _watchdog = null;
          final tell = onCaptureEnded;
          tell == null ? unawaited(cancel()) : tell(end);
        }),
      );
      return true;
    } catch (_) {
      return false;
    } finally {
      _starting = false;
    }
  }

  /// SIGINT lets the recorder finalize the WAV header, then make sure.
  /// Windows has no SIGINT for another process: ffmpeg stops at a «q».
  static Future<void> _closeRecorder(
    Process recorder, {
    bool windows = false,
  }) async {
    if (windows) {
      try {
        recorder.stdin.write('q');
        await recorder.stdin.flush();
      } catch (_) {
        // Already gone: its exit code is enough.
      }
    } else {
      recorder.kill(ProcessSignal.sigint);
    }
    await recorder.exitCode.timeout(
      const Duration(seconds: 3),
      onTimeout: () {
        recorder.kill(ProcessSignal.sigkill);
        return -9;
      },
    );
  }

  /// Kills a capture in flight and cleans up, without transcribing — for
  /// teardown (the controller's dispose), so closing the app never leaves
  /// pw-record holding the microphone.
  Future<void> cancel() async {
    _watchdog?.cancel();
    _watchdog = null;
    final rec = _recording;
    final wav = _wavPath;
    _recording = null;
    _wavPath = null;
    if (rec == null) return;
    rec.kill(ProcessSignal.sigkill);
    unawaited(rec.exitCode.catchError((_) => -1));
    _deleteQuietly(wav);
  }

  static void _deleteQuietly(String? path) {
    if (path == null) return;
    try {
      final f = File(path);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }

  /// Stops the capture and transcribes it. Returns the transcript, or null
  /// with the reason left to [VoiceTooling.missingHint] / empty audio.
  Future<String?> stopAndTranscribe({String language = defaultLanguage}) async {
    _watchdog?.cancel();
    _watchdog = null;
    final rec = _recording;
    final wav = _wavPath;
    _recording = null;
    _wavPath = null;
    if (rec == null || wav == null) return null;

    await _closeRecorder(rec, windows: os == HostOs.windows);

    final tooling = detect();
    // Clean up here too: this early return used to leak the recording.
    if (tooling.engine.isEmpty) {
      _deleteQuietly(wav);
      return null;
    }
    try {
      return await transcribeFile(wav, language: language);
    } finally {
      _deleteQuietly(wav);
    }
  }

  /// Transcribes an existing WAV. Used by push-to-talk (via
  /// [stopAndTranscribe]) and by ambient listening, which produces its own
  /// files: one whisper invocation, one place it can go wrong.
  ///
  /// The caller owns the file — this never deletes it.
  ///
  /// Only what someone said: a noise the engine wrote down («[Musica]») is
  /// null, like silence ([spokenWords]).
  Future<String?> transcribeFile(
    String wav, {
    String language = defaultLanguage,
  }) async {
    final text = await _transcribe(wav, language);
    return text == null ? null : spokenWords(text);
  }

  Future<String?> _transcribe(String wav, String language) async {
    final tooling = detect();
    lastFailure = null;
    // Handy first (D11); whisper.cpp when Handy is missing or fails.
    final handy = tooling.handy;
    if (handy != null) {
      final text = await _runForText(handy, handyArgs(wav), parseHandyJson);
      if (text != null) return text;
    }
    if (tooling.whisper == null || tooling.model == null) return null;
    return _runForText(
      tooling.whisper!,
      whisperArgs(
        tooling.model!,
        wav,
        language: language,
        script: tooling.script,
      ),
      (out) {
        final t = out.trim();
        return t.isEmpty ? null : t;
      },
    );
  }

  /// Why the last transcription gave nothing, when an engine failed (its
  /// name and the tail of its stderr); null when it simply heard nothing.
  /// A broken engine must not look like silence (review P5, I8).
  String? lastFailure;

  /// Handy's headless transcription: the selected model, JSON on stdout.
  static List<String> handyArgs(String wavPath) => ['-f', wavPath, '--json'];

  /// The transcript in Handy's `--json` output; null when there is none.
  static String? parseHandyJson(String stdout) {
    final start = stdout.indexOf('{');
    final end = stdout.lastIndexOf('}');
    if (start < 0 || end <= start) return null;
    try {
      final json = jsonDecode(stdout.substring(start, end + 1));
      final text = json is Map ? json['text'] : null;
      if (text is! String) return null;
      final t = text.trim();
      return t.isEmpty ? null : t;
    } catch (_) {
      return null;
    }
  }

  /// Runs [exe] and reads its stdout through [read]; null on any failure.
  Future<String?> _runForText(
    String exe,
    List<String> args,
    String? Function(String stdout) read,
  ) async {
    try {
      final proc = await _spawn(exe, args);
      final engine = exe.endsWith('handy') ? 'Handy' : 'whisper.cpp';
      // UTF-8, not fromCharCodes: the transcript is Italian — "perché" and
      // every accent would come back mangled from a latin1 read. And the
      // streams are AWAITED, not cancelled on exitCode: exitCode resolves
      // before the pipes drain, which silently dropped short transcripts.
      final stdoutText = proc.stdout.transform(utf8.decoder).join();
      final stderrText = proc.stderr.transform(utf8.decoder).join();
      final code = await proc.exitCode.timeout(
        const Duration(minutes: 2),
        onTimeout: () {
          proc.kill(ProcessSignal.sigkill);
          return -9;
        },
      );
      final text = await stdoutText;
      final err = await stderrText;
      if (code != 0) {
        final tail = err
            .trim()
            .split('\n')
            .where((l) => l.trim().isNotEmpty)
            .toList();
        final last = tail.isEmpty
            ? ''
            : tail.sublist((tail.length - 2).clamp(0, tail.length)).join(' · ');
        lastFailure =
            '$engine non ha trascritto (uscita $code)'
            '${last.isEmpty ? '' : ': $last'}.';
        return null;
      }
      return read(text);
    } catch (_) {
      return null;
    }
  }
}
