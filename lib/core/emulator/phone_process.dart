import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// How long an ordinary adb call may take before the panel stops waiting.
const kAdbTimeout = Duration(seconds: 20);

/// A screen capture: a PNG takes a moment, and one still running after this
/// long is one the next tick should replace.
const kScreencapTimeout = Duration(seconds: 10);

/// A command typed in the shell box: the longest one the panel waits for.
const kShellTimeout = Duration(seconds: 30);

/// Install, pull and push copy bytes, so they can run far longer than an
/// ordinary call. The panel waits for them this long, not [kAdbTimeout].
const kTransferTimeout = Duration(minutes: 10);

/// The most text a shell line may print that is kept; the rest is cut and the
/// cut is said at the end.
const kShellOutputCap = 64 * 1024;

/// The exit code of a call stopped at its timeout (as the `timeout` tool).
const kTimeoutExitCode = 124;

String _describe(Duration d) => d.inMilliseconds % 1000 == 0
    ? '${d.inSeconds} s'
    : '${d.inMilliseconds} ms';

/// The answer of a call that did not finish in [timeout]: exit code
/// [kTimeoutExitCode] and a line of stderr the panel can show.
ProcessResult timedOutResult(Duration timeout) => ProcessResult(
  0,
  kTimeoutExitCode,
  '',
  'adb non ha risposto entro ${_describe(timeout)}.',
);

/// Runs [call] and answers [timedOutResult] when it has not finished in
/// [timeout]. The panel waits for every adb answer through this, so one hung
/// call cannot hold its busy flag forever. A call that throws still throws.
Future<ProcessResult> withAdbTimeout(
  Future<ProcessResult> Function() call, {
  Duration timeout = kAdbTimeout,
}) {
  final answer = Completer<ProcessResult>();
  final timer = Timer(timeout, () {
    if (!answer.isCompleted) answer.complete(timedOutResult(timeout));
  });
  call().then(
    (r) {
      timer.cancel();
      if (!answer.isCompleted) answer.complete(r);
    },
    onError: (Object e, StackTrace s) {
      timer.cancel();
      if (!answer.isCompleted) answer.completeError(e, s);
    },
  );
  return answer.future;
}

/// Collects one stream. With a [max] it keeps the head and counts the rest.
class _Capture {
  _Capture(this.max);

  final int? max;
  final _bytes = BytesBuilder(copy: false);
  int _cut = 0;

  void add(List<int> chunk) {
    final m = max;
    if (m == null) {
      _bytes.add(chunk);
      return;
    }
    final room = m - _bytes.length;
    if (room >= chunk.length) {
      _bytes.add(chunk);
      return;
    }
    if (room > 0) _bytes.add(chunk.sublist(0, room));
    _cut += chunk.length - (room > 0 ? room : 0);
  }

  Object decode({required bool binary}) {
    final bytes = _bytes.takeBytes();
    if (binary) return Uint8List.fromList(bytes);
    final text = utf8.decode(bytes, allowMalformed: true);
    return _cut == 0
        ? text
        : '$text\n[output troncato: $_cut byte non mostrati]';
  }
}

/// Runs [exe] with [args] and stops it (SIGKILL) when it runs past [timeout]:
/// the answer is then [timedOutResult], with the output read so far. With
/// [maxBytes] the text output keeps its head and says how much was cut. With
/// [binary] the output is returned as bytes and never cut (a PNG).
Future<ProcessResult> runCapped(
  String exe,
  List<String> args, {
  required Duration timeout,
  int? maxBytes,
  bool binary = false,
}) async {
  final process = await Process.start(exe, args);
  final out = _Capture(binary ? null : maxBytes);
  final err = _Capture(binary ? null : maxBytes);
  final drained = Future.wait<void>([
    process.stdout.forEach(out.add),
    process.stderr.forEach(err.add),
  ]);
  try {
    final code = await process.exitCode.timeout(timeout);
    await drained;
    return ProcessResult(
      process.pid,
      code,
      out.decode(binary: binary),
      err.decode(binary: binary),
    );
  } on TimeoutException {
    process.kill(ProcessSignal.sigkill);
    unawaited(drained.then<void>((_) {}, onError: (Object _) {}));
    return ProcessResult(
      process.pid,
      kTimeoutExitCode,
      out.decode(binary: binary),
      timedOutResult(timeout).stderr,
    );
  }
}
