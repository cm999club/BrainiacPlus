/// A scripted stand-in for Heretic's launcher: files in memory, runs that
/// replay output lines (from the fixtures of test/core/heretic).
library;

import 'dart:async';

import 'package:brainiac_plus/core/heretic/io/heretic_process.dart';

/// One scripted run.
class FakeHereticRun implements HereticRun {
  FakeHereticRun(List<String> lines, int code, {Completer<void>? hold}) {
    () async {
      for (final l in lines) {
        _lines.add(l);
      }
      if (hold != null) await hold.future;
      await _lines.close();
      _exit.complete(_interrupted ? 1 : code);
    }();
  }

  final _lines = StreamController<String>();
  final _exit = Completer<int>();
  bool _interrupted = false;

  @override
  int get pid => 4242;
  int signals = 0;

  @override
  Stream<String> get lines => _lines.stream;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  void interrupt() {
    _interrupted = true;
    signals++;
  }

  @override
  void kill() => signals++;
}

/// Files in memory, runs scripted: each start takes the next script, and
/// may write to a file (Heretic writing its journal).
class FakeHereticLauncher implements HereticLauncher {
  final files = <String, String>{};
  final started = <({String exe, Map<String, String>? env, String? cwd})>[];
  final scripts =
      <
        ({
          List<String> lines,
          int code,
          void Function()? effect,
          Completer<void>? hold,
        })
      >[];
  FakeHereticRun? last;

  @override
  Future<HereticRun> start(
    String executable,
    List<String> args, {
    String? workingDirectory,
    Map<String, String>? environment,
  }) async {
    started.add((exe: executable, env: environment, cwd: workingDirectory));
    final s = scripts.removeAt(0);
    s.effect?.call();
    return last = FakeHereticRun(s.lines, s.code, hold: s.hold);
  }

  @override
  Future<bool> exists(String path) async =>
      files.containsKey(path) || files.keys.any((k) => k.startsWith('$path/'));

  @override
  Future<String?> read(String path) async => files[path];

  @override
  Future<void> write(String path, String text) async => files[path] = text;

  @override
  Future<void> append(String path, String text) async =>
      files[path] = (files[path] ?? '') + text;

  /// Live processes: pid → command line.
  final processes = <int, String>{};
  final interrupted = <int>[];

  @override
  Future<String?> commandLine(int pid) async => processes[pid];

  @override
  bool interrupt(int pid) {
    interrupted.add(pid);
    return true;
  }

  @override
  Future<List<String>> list(String path) async {
    final names = <String>{};
    for (final k in files.keys) {
      if (k.startsWith('$path/')) {
        names.add(k.substring(path.length + 1).split('/').first);
      }
    }
    return names.toList();
  }
}
