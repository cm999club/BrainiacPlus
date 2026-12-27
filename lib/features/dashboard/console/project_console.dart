import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/shell_service.dart';
import '../../../core/services/agent_command_feed.dart';
import '../../../core/services/project_kind.dart' show shellQuote;
import '../../terminal/services/command_guard.dart';
import '../controllers/project_run_controller.dart';
import '../services/project_runner.dart';
import 'console_log.dart';

/// Who a line of the console is from.
enum ConsoleSource {
  /// «Avvia»: the server, the app.
  service,

  /// A build, a test, a script, a command typed in the console.
  command,

  /// The packages of the project.
  packages,

  /// A program of the computer (Node, Flutter…).
  sdk,

  /// The agent's commands.
  agent,
}

/// One thing the project ran besides its service.
class ConsoleTask {
  final int id;
  final String title;
  final ConsoleSource source;
  final ProjectRunState run;

  /// What was typed or picked, as the person knows it. Null for what the
  /// console made by itself.
  final String? command;

  /// Runs the same thing once more; null when it is not a plain command (a
  /// package is changed from its own tab, which asks first).
  final Future<RunOutcome> Function()? again;

  const ConsoleTask({
    required this.id,
    required this.title,
    required this.source,
    required this.run,
    this.command,
    this.again,
  });

  ConsoleTask withRun(ProjectRunState run) => ConsoleTask(
    id: id,
    title: title,
    source: source,
    run: run,
    command: command,
    again: again,
  );
}

class ProjectConsoleState {
  /// In the order they started.
  final List<ConsoleTask> tasks;

  const ProjectConsoleState([this.tasks = const []]);

  bool get running => tasks.any((t) => t.run.running);

  /// Two installs in the same folder break each other's files.
  bool get changingPackages =>
      tasks.any((t) => t.run.running && t.source == ConsoleSource.packages);
}

/// Everything a project runs besides «Avvia» ([projectRunProvider]): each
/// command has its own process and its own log, so a test does not erase the
/// server's output, and the server goes on while packages are installed.
class ProjectConsoleController extends StateNotifier<ProjectConsoleState> {
  ProjectConsoleController(
    this.projectPath, {
    ShellService Function()? shell,
    AgentCommandFeed? feed,
    String? Function(String command)? refusal,
    this.onBusy,
  }) : _shell = shell ?? ShellService.new,
       _refusal = refusal ?? _guard,
       super(const ProjectConsoleState()) {
    _agent = (feed ?? AgentCommandFeed.instance).stream
        .where((c) => c.root == projectPath)
        .listen(_agentRan);
  }

  final String projectPath;
  final ShellService Function() _shell;

  /// Why a command is not run; null when it may.
  final String? Function(String command) _refusal;

  static String? _guard(String command) {
    final risk = CommandGuard().assess(command);
    return risk.isDangerous ? risk.reason ?? '' : null;
  }

  /// Told when something starts and when nothing is left running.
  final void Function(bool busy)? onBusy;

  late final StreamSubscription<AgentCommand> _agent;
  final Map<int, ProjectRunController> _runs = {};
  int _lastId = 0;

  /// What was typed here, the newest last, each once. In memory only: a
  /// command can hold a password.
  final List<String> typed = [];

  void remember(String command) {
    typed
      ..remove(command)
      ..add(command);
    if (typed.length > 50) typed.removeAt(0);
  }

  /// The finished ones kept in sight; older ones go.
  static const maxFinished = 8;

  /// Runs [command] in the project's folder and answers when it ends. A
  /// command that would destroy something is refused, and the console says
  /// why: nothing else stands between a script of the project and the disk.
  Future<RunOutcome> run(
    String title,
    String command, {
    ConsoleSource source = ConsoleSource.command,
    bool inProject = true,
  }) {
    final refusal = _refusal(command);
    if (refusal != null) {
      _addFinished(
        title,
        source,
        '\$ $command\n$refusal\n',
        RunOutcome.unstartable,
      );
      return Future.value(RunOutcome.unstartable);
    }
    return _run(
      title,
      // Grouped: «cd X && a; b» would run b in the wrong folder when the
      // project's is gone. On its own line, a comment typed at the end does
      // not eat the closing brace.
      ProjectRunner.forConsole(
        projectPath,
        inProject ? 'cd ${shellQuote(projectPath)} && {\n$command\n}' : command,
      ),
      source,
      echo: command,
      again: source == ConsoleSource.command
          ? () => run(title, command, inProject: inProject)
          : null,
    );
  }

  /// Runs a command already made by `ProjectRunner`, folder included.
  Future<RunOutcome> runReady(String title, String command) => _run(
    title,
    command,
    ConsoleSource.command,
    again: () => runReady(title, command),
  );

  Future<RunOutcome> _run(
    String title,
    String command,
    ConsoleSource source, {
    String? echo,
    Future<RunOutcome> Function()? again,
  }) async {
    final id = ++_lastId;
    final run = ProjectRunController(shell: _shell(), label: title);
    _runs[id] = run;
    _set([
      ...state.tasks,
      ConsoleTask(
        id: id,
        title: title,
        source: source,
        run: run.state,
        command: echo,
        again: again,
      ),
    ]);
    onBusy?.call(true);
    final remove = run.addListener(
      (s) => _update(id, s),
      fireImmediately: false,
    );
    await run.start(command, echo: echo);
    if (!mounted) return RunOutcome.stopped;
    final outcome = run.state.outcome;
    remove();
    _runs.remove(id)?.dispose();
    if (!state.running) onBusy?.call(false);
    return outcome;
  }

  /// Work that is not a command of ours (apt, behind its password window):
  /// the console shows [command] and then how it ended.
  Future<RunOutcome> job(
    String title,
    String command,
    ConsoleSource source,
    Future<(bool, String)> Function() body,
  ) async {
    final id = ++_lastId;
    final log = ConsoleLogBuffer()..append('\$ $command\n');
    final started = DateTime.now();
    ProjectRunState at(RunOutcome outcome, String output) => ProjectRunState(
      output: output,
      log: log.snapshot(),
      running: outcome == RunOutcome.running,
      outcome: outcome,
      command: command,
      startedAt: started,
      endedAt: outcome == RunOutcome.running ? null : DateTime.now(),
    );
    _set([
      ...state.tasks,
      ConsoleTask(
        id: id,
        title: title,
        source: source,
        run: at(RunOutcome.running, '\$ $command\n'),
      ),
    ]);
    onBusy?.call(true);
    final (ok, message) = await body();
    if (!mounted) return RunOutcome.stopped;
    log.append('$message\n');
    final outcome = ok ? RunOutcome.succeeded : RunOutcome.failed;
    _update(id, at(outcome, '\$ $command\n$message\n'));
    if (!state.running) onBusy?.call(false);
    return outcome;
  }

  void _agentRan(AgentCommand c) {
    final command = c.command.trim();
    if (command.isEmpty) return;
    _addFinished(
      command.split('\n').first,
      ConsoleSource.agent,
      '\$ $command\n${c.output}\n',
      c.ok ? RunOutcome.succeeded : RunOutcome.failed,
    );
  }

  void _addFinished(
    String title,
    ConsoleSource source,
    String output,
    RunOutcome outcome,
  ) {
    if (!mounted) return;
    final log = ConsoleLogBuffer()..append(output);
    final now = DateTime.now();
    _set([
      ...state.tasks,
      ConsoleTask(
        id: ++_lastId,
        title: title,
        source: source,
        run: ProjectRunState(
          output: output,
          log: log.snapshot(),
          outcome: outcome,
          startedAt: now,
          endedAt: now,
        ),
      ),
    ]);
  }

  void _update(int id, ProjectRunState run) {
    if (!mounted) return;
    _set([for (final t in state.tasks) t.id == id ? t.withRun(run) : t]);
  }

  void _set(List<ConsoleTask> tasks) {
    var extra = tasks.where((t) => !t.run.running).length - maxFinished;
    state = ProjectConsoleState(
      List.unmodifiable([
        for (final t in tasks)
          if (t.run.running || extra-- <= 0) t,
      ]),
    );
  }

  /// True when [id] is a command that can be stopped (an apt behind its
  /// password window cannot).
  bool canStop(int id) => _runs.containsKey(id);

  void stop(int id) => _runs[id]?.stop();

  bool get changingPackages => state.changingPackages;

  /// Takes a finished task out of the list.
  void remove(int id) => _set([
    for (final t in state.tasks)
      if (t.id != id || t.run.running) t,
  ]);

  void clearFinished() => _set([
    for (final t in state.tasks)
      if (t.run.running) t,
  ]);

  @override
  void dispose() {
    _agent.cancel();
    for (final run in _runs.values) {
      run.dispose();
    }
    _runs.clear();
    super.dispose();
  }
}

/// The console of a project. It outlives its page while something runs: an
/// install cut in half leaves the project without its packages.
final projectConsoleProvider = StateNotifierProvider.autoDispose
    .family<ProjectConsoleController, ProjectConsoleState, String>((ref, path) {
      KeepAliveLink? link;
      return ProjectConsoleController(
        path,
        onBusy: (busy) {
          if (busy) {
            link ??= ref.keepAlive();
          } else {
            link?.close();
            link = null;
          }
        },
      );
    });
