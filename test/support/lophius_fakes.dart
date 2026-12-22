/// A scripted stand-in for the machine Lophius runs on: files in memory,
/// programs that say what the test wants, a server that comes up when told.
library;

import 'dart:async';

import 'package:brainiac_plus/core/lophius/io/lophius_process.dart';
import 'package:brainiac_plus/core/lophius/lophius.dart';

class FakeLophiusRun implements LophiusRun {
  final _lines = StreamController<String>();
  final _exit = Completer<int>();
  bool inputClosed = false;
  bool killed = false;

  /// Ends as soon as its stdin closes, as the real server does.
  bool obeys = true;

  void say(String line) => _lines.add(line);

  void end(int code) {
    if (_exit.isCompleted) return;
    unawaited(_lines.close());
    _exit.complete(code);
  }

  @override
  Stream<String> get lines => _lines.stream;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  Future<void> closeInput() async {
    inputClosed = true;
    if (obeys) end(0);
  }

  @override
  void kill() {
    killed = true;
    end(-9);
  }
}

typedef LophiusStart = ({
  String executable,
  List<String> args,
  Map<String, String>? environment,
  String? input,
});

class FakeLophiusMachine implements LophiusMachine {
  final files = <String, String>{};
  final folders = <String>{};

  /// The Pythons of the machine and the version each answers.
  final pythons = <String, String>{};

  /// What the environment's Python says of Lophius; null: not installed.
  String? installed;
  final starts = <LophiusStart>[];

  /// What a short program (an installation step) prints and answers.
  final steps = <({List<String> says, int code})>[];

  /// The notebook server of the last [start] with an input.
  FakeLophiusRun? server;
  bool serverUp = true;
  bool free = true;

  /// Runs once every step of the installation went through.
  void Function()? onSteps;

  @override
  Future<LophiusRun> start(
    String executable,
    List<String> args, {
    Map<String, String>? environment,
    String? workingDirectory,
    String? input,
  }) async {
    starts.add((
      executable: executable,
      args: args,
      environment: environment,
      input: input,
    ));
    final run = FakeLophiusRun();
    if (input != null) return server = run;
    final step = steps.isEmpty
        ? (says: const <String>[], code: 0)
        : steps.removeAt(0);
    step.says.forEach(run.say);
    run.end(step.code);
    if (steps.isEmpty) onSteps?.call();
    return run;
  }

  @override
  Future<String?> ask(String executable, List<String> args) async =>
      args == lophiusVersionProbe ? pythons[executable] : installed;

  @override
  Future<bool> exists(String path) async =>
      files.containsKey(path) || pythons.containsKey(path);

  @override
  Future<void> write(String path, String text) async => files[path] = text;

  @override
  Future<void> append(String path, String text) async =>
      files[path] = (files[path] ?? '') + text;

  @override
  Future<void> createFolder(String path) async => folders.add(path);

  @override
  Future<bool> portFree(int port) async => free;

  @override
  Future<bool> serverAnswers(int port) async => serverUp && server != null;
}
