import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A program the Lophius controller started.
abstract class LophiusRun {
  /// stdout and stderr together, line by line.
  Stream<String> get lines;
  Future<int> get exitCode;

  /// Closes its stdin: the server's sign to end, kernels included.
  Future<void> closeInput();

  /// The hard stop.
  void kill();
}

/// The machine as the Lophius controller needs it; a fake in tests.
abstract class LophiusMachine {
  /// Starts a program, with no shell. [input] goes to its stdin, which
  /// stays open; without [input] stdin is closed at once.
  Future<LophiusRun> start(
    String executable,
    List<String> args, {
    Map<String, String>? environment,
    String? workingDirectory,
    String? input,
  });

  /// The output of a short program; null when it fails or does not start.
  Future<String?> ask(String executable, List<String> args);

  Future<bool> exists(String path);

  /// Writes [text] to [path], creating its folder.
  Future<void> write(String path, String text);

  /// Adds [text] at the end of [path], creating its folder.
  Future<void> append(String path, String text);
  Future<void> createFolder(String path);

  /// Whether nothing listens on `127.0.0.1:<port>`.
  Future<bool> portFree(int port);

  /// Whether a notebook server answers on `127.0.0.1:<port>`.
  Future<bool> serverAnswers(int port);
}

/// The real machine.
class SystemLophiusMachine implements LophiusMachine {
  const SystemLophiusMachine();

  @override
  Future<LophiusRun> start(
    String executable,
    List<String> args, {
    Map<String, String>? environment,
    String? workingDirectory,
    String? input,
  }) async {
    final process = await Process.start(
      executable,
      args,
      environment: environment,
      workingDirectory: workingDirectory,
      runInShell: false,
    );
    final run = _SystemRun(process);
    if (input == null) {
      await run.closeInput();
    } else {
      process.stdin.write(input);
      unawaited(process.stdin.flush().catchError((_) {}));
    }
    return run;
  }

  @override
  Future<String?> ask(String executable, List<String> args) async {
    try {
      final process = await Process.start(executable, args);
      unawaited(process.stdin.close().catchError((_) {}));
      unawaited(process.stderr.drain<void>());
      final out = process.stdout.transform(const Utf8Decoder()).join();
      final code = await process.exitCode.timeout(
        const Duration(seconds: 20),
        onTimeout: () {
          process.kill(ProcessSignal.sigkill);
          return -1;
        },
      );
      return code == 0 ? (await out).trim() : null;
    } on Exception {
      return null;
    }
  }

  @override
  Future<bool> exists(String path) => File(path).exists();

  @override
  Future<void> write(String path, String text) async {
    final f = File(path);
    await f.parent.create(recursive: true);
    await f.writeAsString(text, flush: true);
  }

  @override
  Future<void> append(String path, String text) async {
    final f = File(path);
    await f.parent.create(recursive: true);
    await f.writeAsString(text, mode: FileMode.append);
  }

  @override
  Future<void> createFolder(String path) =>
      Directory(path).create(recursive: true);

  @override
  Future<bool> portFree(int port) async {
    try {
      final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
      await s.close();
      return true;
    } on SocketException {
      return false;
    }
  }

  @override
  Future<bool> serverAnswers(int port) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 1)
      ..findProxy = (_) => 'DIRECT';
    try {
      final request = await client.get('127.0.0.1', port, '/api');
      final response = await request.close().timeout(
        const Duration(seconds: 2),
      );
      await response.drain<void>();
      return response.statusCode == 200;
    } on Exception {
      return false;
    } finally {
      client.close(force: true);
    }
  }
}

class _SystemRun implements LophiusRun {
  _SystemRun(this._process) {
    var open = 2;
    void done() {
      if (--open == 0) unawaited(_lines.close());
    }

    for (final stream in [_process.stdout, _process.stderr]) {
      stream
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen(_lines.add, onDone: done, onError: (_) {});
    }
  }

  final Process _process;
  final _lines = StreamController<String>();

  @override
  Stream<String> get lines => _lines.stream;

  @override
  Future<int> get exitCode => _process.exitCode;

  @override
  Future<void> closeInput() async {
    try {
      await _process.stdin.close();
    } on Exception {
      // Already gone.
    }
  }

  @override
  void kill() => _process.kill(ProcessSignal.sigkill);
}
