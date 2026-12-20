import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A program the Heretic controller started: its output line by line
/// (stdout and stderr together, in the order they arrive), its end, and a
/// way to stop it.
abstract class HereticRun {
  /// The process id, written next to the job so a later launch of the app
  /// sees a search that outlived it.
  int get pid;
  Stream<String> get lines;
  Future<int> get exitCode;

  /// SIGINT first: Heretic stops between trials and keeps its checkpoint,
  /// like Ctrl+C at the keyboard. [kill] is the hard stop.
  void interrupt();
  void kill();
}

/// Starts programs for the controller; a fake in tests.
abstract class HereticLauncher {
  Future<HereticRun> start(
    String executable,
    List<String> args, {
    String? workingDirectory,
    Map<String, String>? environment,
  });

  /// Whether [path] is a file.
  Future<bool> exists(String path);

  /// Text of the file at [path]; null when there is none.
  Future<String?> read(String path);

  /// Writes [text] to [path], creating its folder; replaces the file.
  Future<void> write(String path, String text);

  /// Adds [text] at the end of [path].
  Future<void> append(String path, String text);

  /// The names in the folder [path]; empty when there is none.
  Future<List<String>> list(String path);

  /// The command line of the live process [pid], its arguments joined by
  /// spaces; null when there is no such process.
  Future<String?> commandLine(int pid);

  /// Sends SIGINT to [pid]: Heretic ends its trial and keeps its
  /// checkpoint.
  bool interrupt(int pid);
}

/// The real launcher: `dart:io`, no shell, stdin closed at once (Heretic
/// has nobody to ask, and stops at its first question).
class SystemHereticLauncher implements HereticLauncher {
  const SystemHereticLauncher();

  @override
  Future<HereticRun> start(
    String executable,
    List<String> args, {
    String? workingDirectory,
    Map<String, String>? environment,
  }) async {
    final process = await Process.start(
      executable,
      args,
      workingDirectory: workingDirectory,
      environment: environment,
      runInShell: false,
    );
    unawaited(process.stdin.close());
    return _SystemRun(process);
  }

  @override
  Future<bool> exists(String path) => File(path).exists();

  @override
  Future<String?> read(String path) async {
    final f = File(path);
    try {
      if (!await f.exists()) return null;
      return await f.readAsString();
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<void> write(String path, String text) async {
    final f = File(path);
    await f.parent.create(recursive: true);
    final tmp = File('$path.tmp');
    await tmp.writeAsString(text, flush: true);
    await tmp.rename(path);
  }

  @override
  Future<void> append(String path, String text) async {
    final f = File(path);
    await f.parent.create(recursive: true);
    await f.writeAsString(text, mode: FileMode.append, flush: true);
  }

  @override
  Future<List<String>> list(String path) async {
    final d = Directory(path);
    if (!await d.exists()) return const [];
    return [
      await for (final e in d.list(followLinks: false))
        e.uri.pathSegments.where((s) => s.isNotEmpty).last,
    ];
  }

  @override
  Future<String?> commandLine(int pid) async {
    try {
      final bytes = await File('/proc/$pid/cmdline').readAsBytes();
      if (bytes.isEmpty) return null;
      return utf8
          .decode(bytes, allowMalformed: true)
          .split('\u0000')
          .where((a) => a.isNotEmpty)
          .join(' ');
    } on FileSystemException {
      return null;
    }
  }

  @override
  bool interrupt(int pid) => Process.killPid(pid, ProcessSignal.sigint);
}

class _SystemRun implements HereticRun {
  @override
  int get pid => _process.pid;

  _SystemRun(this._process) {
    var open = 2;
    void done() {
      if (--open == 0) _lines.close();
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
  void interrupt() => _process.kill(ProcessSignal.sigint);

  @override
  void kill() => _process.kill(ProcessSignal.sigkill);
}
