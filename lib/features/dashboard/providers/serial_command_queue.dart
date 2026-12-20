import 'dart:async';

import '../services/project_git_service.dart' show CommandRunner;

/// Runs shell commands one at a time, in the order they were asked.
///
/// A project card that measures or inspects its folder (`du`, `git`) would
/// otherwise start one process per card, all at once, on a workstation whose
/// disk and GPU are already busy. Here a command starts only when the one
/// before it has finished, however it ended: a failure goes to whoever asked
/// for that command and to nobody else, and the next one still runs.
///
/// A command that is already waiting or running is not queued again: [run]
/// hands back the future it already has, so a repeated «Rileggi» while `du`
/// is still going starts no second `du`. Once a command has finished it is
/// forgotten, and asking for it again runs it again.
class SerialCommandQueue {
  SerialCommandQueue(CommandRunner run) : _run = run;

  final CommandRunner _run;

  /// The commands waiting or running, by their text.
  final Map<String, Future<String>> _pending = {};

  /// Completes when the last command queued so far has settled, in success or
  /// in failure: the next one chains after it.
  Future<void> _tail = Future<void>.value();

  /// The output of [command] (whatever the runner returns), once its turn has
  /// come and it has finished.
  ///
  /// Nothing starts inside this call: the runner is called a turn later, so a
  /// widget that asks from its `build` spawns no process there.
  Future<String> run(String command) => runJob(command, () => _run(command));

  /// Like [run], for a job that is not a shell line (the git facts of a
  /// card, through SafeGit): [key] names it in the line, [job] runs in its
  /// turn.
  Future<String> runJob(String key, Future<String> Function() job) {
    final command = key;
    final pending = _pending[command];
    if (pending != null) return pending;

    final result = _tail.then((_) => job());
    _pending[command] = result;
    // Both outcomes leave the line: this command is no longer pending and the
    // next may go. The error stays with `result`; the chain never carries it.
    // (A block body, not `=> _pending.remove(…)`: that would hand `result`
    // itself back to `then`, which adopts a returned future, failure and all.)
    void settle() {
      _pending.remove(command);
    }

    _tail = result.then<void>((_) => settle(), onError: (Object _) => settle());
    return result;
  }
}
