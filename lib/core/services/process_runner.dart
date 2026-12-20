import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Result of running an external process: exit code plus captured streams.
class ProcessRunResult {
  final int exitCode;
  final String stdout;
  final String stderr;

  const ProcessRunResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
  });

  /// Un esito riuscito con questo output. Per i chiamanti che simulano un
  /// comando (test, doppi) senza doversi ricordare che 0 vuol dire bene.
  const ProcessRunResult.ok(String output)
    : exitCode = 0,
      stdout = output,
      stderr = '';

  /// Un esito fallito, col codice che il sistema avrebbe dato.
  const ProcessRunResult.failed(String output, {this.exitCode = 1})
    : stdout = '',
      stderr = output;

  /// True solo se il processo è uscito con 0.
  bool get ok => exitCode == 0;

  /// Combined output, stdout first, trimmed — handy for surfacing a script's
  /// message regardless of which stream it wrote to.
  String get combined {
    final out = stdout.trim();
    final err = stderr.trim();
    if (out.isEmpty) return err;
    if (err.isEmpty) return out;
    return '$out\n$err';
  }
}

/// Thin, injectable wrapper over [Process.run].
///
/// Exists so callers (e.g. [Ds4ControlService]) can be unit-tested without
/// spawning real processes: tests inject a fake runner, production uses
/// [SystemProcessRunner].
abstract class ProcessRunner {
  /// Runs [executable] with [args]. [environment] adds variables to the
  /// app's own (it never replaces them): `QWEN_MODEL` for qwenctl, from a
  /// fixed enum, never free text.
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  });
}

/// Real runner backed by `dart:io`. Runs with `runInShell: false` and an
/// explicit argument list, so nothing in [args] is ever interpreted by a
/// shell — no globbing, no injection.
class SystemProcessRunner implements ProcessRunner {
  const SystemProcessRunner();

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    var future = Process.run(
      executable,
      args,
      runInShell: false,
      environment: environment,
    );
    if (timeout != null) {
      future = future.timeout(timeout);
    }
    final result = await future;
    return ProcessRunResult(
      exitCode: result.exitCode,
      stdout: result.stdout?.toString() ?? '',
      stderr: result.stderr?.toString() ?? '',
    );
  }
}

/// How [KillOnTimeoutProcessRunner] starts a process; tests hand it a fake.
typedef ProcessStarter =
    Future<Process> Function(
      String executable,
      List<String> arguments, {
      Map<String, String>? environment,
    });

/// A process [KillOnTimeoutProcessRunner] could not kill when its time ran
/// out, still running after [KillOnTimeoutProcessRunner.refusedKillGrace]:
/// it runs as another user now (a password helper is root once the
/// password is typed, and the user's kill(2) is refused), and goes on
/// whatever the app does. Not a timeout that stopped it: the caller must
/// not say «annullato».
class ProcessOutlivedKillException extends TimeoutException {
  ProcessOutlivedKillException(String executable, Duration grace)
    : super('$executable è ancora in corso e non si lascia fermare', grace);
}

/// A runner that does not leave a process behind when it gives up on it:
/// [SystemProcessRunner]'s timeout abandons the future and the process goes
/// on (a renderer stuck on a huge SVG keeps the CPU, and each retry starts
/// another). This one starts the process itself (`runInShell: false`, an
/// argument list) and kills it (SIGKILL) when [run]'s timeout fires, then
/// throws the same [TimeoutException].
///
/// A kill can be refused: the process ended meanwhile, or it now runs as
/// another user (a password helper is root once the password is typed, and
/// the command it runs will run whatever the app does). Then its real end
/// is the answer: it is waited for, at most [refusedKillGrace], and its
/// result returned; still running after that, [ProcessOutlivedKillException].
class KillOnTimeoutProcessRunner implements ProcessRunner {
  final ProcessStarter start;

  /// How long a process whose kill was refused is waited for, after its
  /// timeout: long enough for `systemctl stop` of a unit unloading a model
  /// (systemd's own limit is 90 s).
  final Duration refusedKillGrace;

  /// Whether bytes that are not UTF-8 become U+FFFD instead of throwing out
  /// of [run] (and as an uncaught error): for output that may be binary,
  /// such as a file read through `git show`.
  final bool allowMalformed;

  const KillOnTimeoutProcessRunner({
    this.start = _startProcess,
    this.refusedKillGrace = const Duration(minutes: 2),
    this.allowMalformed = false,
  });

  static Future<Process> _startProcess(
    String executable,
    List<String> args, {
    Map<String, String>? environment,
  }) => Process.start(
    executable,
    args,
    runInShell: false,
    environment: environment,
  );

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    final process = await start(executable, args, environment: environment);
    // Read both streams as they come, or a chatty process blocks on a full
    // pipe and never exits.
    final Converter<List<int>, String> decoder = allowMalformed
        ? const Utf8Decoder(allowMalformed: true)
        : systemEncoding.decoder;
    final out = process.stdout.transform(decoder).join();
    final err = process.stderr.transform(decoder).join();
    void abandonStreams() {
      unawaited(out.then((_) {}, onError: (_) {}));
      unawaited(err.then((_) {}, onError: (_) {}));
    }

    int code;
    try {
      code = timeout == null
          ? await process.exitCode
          : await process.exitCode.timeout(timeout);
    } on TimeoutException {
      if (process.kill(ProcessSignal.sigkill)) {
        abandonStreams();
        rethrow;
      }
      // Refused: ended meanwhile, or another user's now. Its end decides.
      try {
        code = await process.exitCode.timeout(refusedKillGrace);
      } on TimeoutException {
        abandonStreams();
        throw ProcessOutlivedKillException(executable, refusedKillGrace);
      }
    }
    return ProcessRunResult(
      exitCode: code,
      stdout: await out,
      stderr: await err,
    );
  }
}
