import 'dart:async';
import 'dart:io';

/// Spawns a capture process. Injected so no test opens a microphone.
typedef PcmSpawner =
    Future<Process> Function(String executable, List<String> args);

/// Where raw microphone audio comes from.
///
/// The listening pipeline downstream of this — voice detection, wake word,
/// transcription, the Core reacting to your voice — does not care whether
/// the bytes came from a microphone on this desk or from a phone in another
/// room. Making that a seam rather than an assumption is what lets a second
/// source exist at all, and it makes the whole pipeline testable without
/// any microphone.
///
/// Every source must produce **16 kHz, mono, signed 16-bit little-endian**.
/// Chunk sizes are free — the listener reframes them — but the format is
/// not: at any other rate the voice detector reads noise.
abstract class AudioSource {
  /// Raw PCM as it arrives. Closing the stream means the source ended on
  /// its own, which the listener treats as a source that died.
  Stream<List<int>> get frames;

  /// True when the source is running.
  bool get isOpen;

  /// What to call this in the interface. Shown next to the listening
  /// indicator: "in ascolto" without saying from where would be the same
  /// dishonesty as an indicator over a microphone that is not there.
  String get label;

  /// Starts capturing. False when it could not — a missing recorder, a
  /// refused connection — never an exception the caller has to guess at.
  Future<bool> open();

  Future<void> close();
}

/// One recorder process seen on the system: what it is, and whether its
/// parent is still a running instance of this app.
typedef RecorderProcess = ({int pid, String commandLine, bool parentIsApp});

/// The signature that makes a pw-record ours rather than the user's own
/// recording. Narrow on purpose: killing someone else's capture because it
/// happened to be pw-record would be unforgivable.
const recorderSignature = ['--raw', '--rate', '16000', '--format', 's16'];

/// Picks the recorders left behind by a dead instance of this app.
///
/// Signals turned out not to be enough: a Flutter desktop app killed with
/// SIGTERM does not reliably reach a Dart handler, and the recorder gets
/// re-parented to the user's systemd and keeps holding the microphone —
/// observed, twice, with the parent PID proving it. This decides from facts
/// on the system instead of hoping a handler ran.
List<int> orphanedRecorders(Iterable<RecorderProcess> processes) => [
  for (final proc in processes)
    if (!proc.parentIsApp && _isOurRecorder(proc.commandLine)) proc.pid,
];

bool _isOurRecorder(String commandLine) =>
    recorderSignature.every(commandLine.contains);

/// The local microphone, captured with pw-record.
class ProcessAudioSource implements AudioSource {
  final PcmSpawner _spawn;

  /// PipeWire node to record from; null means the server's default.
  final String? deviceId;

  final String recorder;

  /// Shown in the interface. Defaults to the plain description because most
  /// of the time there is only one local microphone and naming its PipeWire
  /// node would be noise.
  @override
  final String label;

  ProcessAudioSource({
    PcmSpawner? spawn,
    this.deviceId,
    this.recorder = '/usr/bin/pw-record',
    this.label = 'microfono locale',
  }) : _spawn = spawn ?? Process.start;

  Process? _process;

  /// Recreated by [open] after a close: the listener stops and restarts the
  /// same source (ear off → on, microphone gone → back), and a closed
  /// broadcast controller would end every new subscription on the spot —
  /// the ear would say «nessun microfono» until the app restarted.
  var _frames = StreamController<List<int>>.broadcast();
  StreamSubscription<List<int>>? _sub;

  @override
  Stream<List<int>> get frames => _frames.stream;

  @override
  bool get isOpen => _process != null;

  /// The exact invocation. Kept as a named list so the format this source
  /// promises is visible in one place rather than spread through a call.
  List<String> get arguments => [
    '--raw',
    if (deviceId != null) ...['--target', deviceId!],
    '--rate',
    '16000',
    '--channels',
    '1',
    '--format',
    's16',
    '-',
  ];

  @override
  Future<bool> open() async {
    if (_process != null) return true;
    if (_frames.isClosed) _frames = StreamController<List<int>>.broadcast();
    try {
      final proc = await _spawn(recorder, arguments);
      _process = proc;
      _sub = proc.stdout.listen(
        _frames.add,
        // A recorder that ends by itself — killed, unplugged, PipeWire
        // restarted — closes the stream, and the listener stops claiming to
        // hear anything.
        onError: (_) => _endedOnItsOwn(),
        onDone: _endedOnItsOwn,
      );
      return true;
    } catch (_) {
      _process = null;
      return false;
    }
  }

  void _endedOnItsOwn() {
    if (_process == null) return; // a close() we asked for
    _process = null;
    unawaited(_sub?.cancel());
    _sub = null;
    if (!_frames.isClosed) _frames.close();
  }

  @override
  Future<void> close() async {
    final proc = _process;
    _process = null;
    await _sub?.cancel();
    _sub = null;
    proc?.kill(ProcessSignal.sigint);
    if (!_frames.isClosed) await _frames.close();
  }
}
