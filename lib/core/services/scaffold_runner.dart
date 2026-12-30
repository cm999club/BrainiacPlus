import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../platform/host_os_kind.dart';
import '../project_recipes/plan_recipe.dart';
import '../project_recipes/recipe.dart' show kToolVersionMark;
import 'tool_env.dart';

/// Turned on for every scaffold step: no usage pings from the generators,
/// no funding/audit banners, Go never downloads another toolchain.
const scaffoldQuietEnv = <String, String>{
  'DO_NOT_TRACK': '1',
  'NEXT_TELEMETRY_DISABLED': '1',
  'ASTRO_TELEMETRY_DISABLED': '1',
  'BUN_AGENT_RULE_DISABLED': '1',
  'GOTOOLCHAIN': 'local',
  'npm_config_fund': 'false',
  'npm_config_audit': 'false',
  'npm_config_update_notifier': 'false',
};

typedef ProcessStarter =
    Future<Process> Function(
      String executable,
      List<String> arguments, {
      required String workingDirectory,
      required Map<String, String> environment,
    });

/// Stops a running scaffold. Shared by the UI's «Interrompi» and the runner.
class ScaffoldCancel {
  bool _cancelled = false;
  final _listeners = <void Function()>[];

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final l in List.of(_listeners)) {
      l();
    }
  }

  void _onCancel(void Function() l) => _listeners.add(l);
  void _off(void Function() l) => _listeners.remove(l);
}

class ScaffoldOutcome {
  final bool ok;
  final bool cancelled;

  /// Index of the step that failed, or -1 (a preflight refusal, the files).
  final int failedStep;
  final int? exitCode;
  final String message;

  const ScaffoldOutcome._(
    this.ok,
    this.message, {
    this.cancelled = false,
    this.failedStep = -1,
    this.exitCode,
  });

  const ScaffoldOutcome.ok() : this._(true, '');
}

/// Runs a [RecipePlan]: each step as an argv list (never a shell) under
/// `setsid`, so it leads its own process group and «Interrompi» stops the
/// whole tree — npx, npm and flutter all spawn children that a plain kill
/// of one pid would leave behind. Stdin is closed (a scaffolder that turns
/// interactive gets EOF instead of hanging), every step has a timeout, the
/// environment is [toolEnv] plus [scaffoldQuietEnv]. Then the recipe's
/// files are written.
///
/// `setsid` is a Linux program. macOS has none: there the step is started
/// by the system's perl (`POSIX::setsid`, then `exec`), which gives the same
/// own process group; without perl it starts directly and only its own pid
/// is stopped. On Windows the step goes through the shell (`npx` and
/// `flutter` are `.cmd` files there) and «Interrompi» is `taskkill /T`.
class ScaffoldRunner {
  final ProcessStarter _start;
  final Map<String, String> _env;
  final Duration killGrace;

  /// The system the steps run on; tests pass another one.
  final HostOs os;

  /// Whether macOS has the perl that stands in for `setsid`.
  final bool Function(String path) _exists;

  /// Defence in depth on each rendered step (CommandGuard in the app):
  /// returns a reason to refuse, or null.
  final String? Function(String command)? guard;

  ScaffoldRunner({
    ProcessStarter? start,
    Map<String, String>? environment,
    this.killGrace = const Duration(seconds: 5),
    this.guard,
    HostOs? os,
    bool Function(String path)? exists,
  }) : os = os ?? hostOsFrom(Platform.operatingSystem),
       _exists = exists ?? ((p) => File(p).existsSync()),
       _start = start ?? _defaultStart,
       _env = {...toolEnv(base: environment), ...scaffoldQuietEnv};

  static Future<Process> _defaultStart(
    String executable,
    List<String> arguments, {
    required String workingDirectory,
    required Map<String, String> environment,
  }) => Process.start(
    executable,
    arguments,
    workingDirectory: workingDirectory,
    environment: environment,
    // Windows: `npx`, `npm` and `flutter` are .cmd files, which only the
    // shell starts. Elsewhere never a shell.
    runInShell: Platform.isWindows,
  );

  /// macOS's perl, the stand-in for `setsid` there.
  static const macPerl = '/usr/bin/perl';

  /// How [argv] is started on [os]: the executable, its arguments, and
  /// whether the step leads its own process group (so the whole tree can be
  /// stopped at once).
  ({String executable, List<String> arguments, bool ownGroup}) startOf(
    List<String> argv,
  ) => switch (os) {
    HostOs.linux ||
    HostOs.android ||
    HostOs.other => (executable: 'setsid', arguments: argv, ownGroup: true),
    HostOs.macos when _exists(macPerl) => (
      executable: macPerl,
      arguments: [
        '-MPOSIX',
        '-e',
        r'POSIX::setsid(); exec { $ARGV[0] } @ARGV or exit 127;',
        '--',
        ...argv,
      ],
      ownGroup: true,
    ),
    _ => (executable: argv.first, arguments: argv.sublist(1), ownGroup: false),
  };

  Future<ScaffoldOutcome> run(
    RecipePlan plan, {
    void Function(int step, String line)? onOutput,
    void Function(int step)? onStepStart,
    ScaffoldCancel? cancel,
  }) async {
    final target = Directory(plan.targetPath);
    if (target.existsSync() && target.listSync().isNotEmpty) {
      return ScaffoldOutcome._(
        false,
        'La cartella ${plan.targetPath} esiste già e non è vuota.',
      );
    }
    // A step that reads the recipe's files (`cargo fetch`) needs them there.
    final (:version, :problem) = await _pinnedVersion(plan, cancel);
    if (problem != null) return problem;
    if (plan.recipe.filesFirst) {
      final failed = _writeFiles(plan, version);
      if (failed != null) return failed;
    }
    for (var i = 0; i < plan.steps.length; i++) {
      if (cancel?.isCancelled ?? false) {
        return ScaffoldOutcome._(false, 'Interrotto.', cancelled: true);
      }
      final step = plan.steps[i];
      final refused = guard?.call(step.display);
      if (refused != null) {
        return ScaffoldOutcome._(
          false,
          'Comando rifiutato (${step.display}): $refused',
          failedStep: i,
        );
      }
      if (step.cwd == plan.targetPath) target.createSync(recursive: true);
      onStepStart?.call(i);
      final outcome = await _runStep(i, step, onOutput, cancel);
      if (!outcome.ok) return outcome;
    }
    // A generator that ran in the parent folder must have made the project
    // folder. If it isn't there, it scaffolded somewhere else (create-vite
    // with an absolute path did, exiting 0): stop instead of filling an
    // empty folder and calling it a project.
    final generated = plan.steps.any((s) => s.cwd != plan.targetPath);
    if (generated && !target.existsSync()) {
      return ScaffoldOutcome._(
        false,
        'Il generatore è finito senza creare ${plan.targetPath}.',
      );
    }
    final pruned = _removeLeftovers(plan);
    if (pruned != null) return pruned;
    if (!plan.recipe.filesFirst) {
      final failed = _writeFiles(plan, version);
      if (failed != null) return failed;
    }
    return const ScaffoldOutcome.ok();
  }

  /// Ciò che un generatore lascia e il progetto non deve tenere: lo zip di
  /// Spring Initializr, una volta estratto. Percorsi già validati dentro la
  /// cartella da planRecipe. Null when done, else the outcome to return.
  ScaffoldOutcome? _removeLeftovers(RecipePlan plan) {
    try {
      for (final rel in plan.removeAfter) {
        final f = File('${plan.targetPath}/$rel');
        if (f.existsSync()) f.deleteSync();
      }
    } on FileSystemException catch (e) {
      return ScaffoldOutcome._(false, 'Non riesco a scrivere i file: $e');
    }
    return null;
  }

  /// The version of [Recipe.pinsTool] on this computer, asked of the tool
  /// itself; a [problem] when it does not say one, because a project with no
  /// version would stop working at the next.
  Future<({String version, ScaffoldOutcome? problem})> _pinnedVersion(
    RecipePlan plan,
    ScaffoldCancel? cancel,
  ) async {
    final tool = plan.recipe.pinsTool;
    if (tool == null) return (version: '', problem: null);
    final said = StringBuffer();
    final asked = await _runStep(
      -1,
      PlannedStep(
        [tool, '--version'],
        p.dirname(plan.targetPath),
        const Duration(minutes: 1),
        false,
      ),
      (_, line) => said.writeln(line),
      cancel,
    );
    if (!asked.ok) return (version: '', problem: asked);
    final v = RegExp(r'\d+\.\d+\.\d+').firstMatch('$said')?.group(0);
    return v == null
        ? (
            version: '',
            problem: ScaffoldOutcome._(
              false,
              'Non riesco a leggere la versione di $tool.',
            ),
          )
        : (version: v, problem: null);
  }

  /// Writes the recipe's files into the project folder. Null when done,
  /// else the outcome to return.
  ScaffoldOutcome? _writeFiles(RecipePlan plan, String version) {
    try {
      Directory(plan.targetPath).createSync(recursive: true);
      for (final e in plan.files.entries) {
        File('${plan.targetPath}/${e.key}')
          ..createSync(recursive: true)
          ..writeAsStringSync(
            plan.recipe.pinsTool == null
                ? e.value
                : e.value.replaceAll(kToolVersionMark, version),
          );
      }
    } on FileSystemException catch (e) {
      return ScaffoldOutcome._(false, 'Non riesco a scrivere i file: $e');
    }
    return null;
  }

  Future<ScaffoldOutcome> _runStep(
    int index,
    PlannedStep step,
    void Function(int step, String line)? onOutput,
    ScaffoldCancel? cancel,
  ) async {
    final Process process;
    final launch = startOf(step.argv);
    try {
      process = await _start(
        launch.executable,
        launch.arguments,
        workingDirectory: step.cwd,
        environment: _env,
      );
    } on ProcessException catch (e) {
      return ScaffoldOutcome._(
        false,
        'Non riesco ad avviare ${step.argv.first}: ${e.message}',
        failedStep: index,
      );
    }
    unawaited(process.stdin.close().catchError((_) {}));

    final done = <Future<void>>[
      for (final stream in [process.stdout, process.stderr])
        stream
            .transform(const Utf8Decoder(allowMalformed: true))
            .transform(const LineSplitter())
            .forEach((line) => onOutput?.call(index, line))
            .catchError((_) {}),
    ];

    var killedFor = '';
    void stopGroup(String why) {
      if (killedFor.isNotEmpty) return;
      killedFor = why;
      _killGroup(process.pid, ownGroup: launch.ownGroup);
    }

    void onCancel() => stopGroup('cancel');
    cancel?._onCancel(onCancel);
    final timer = Timer(step.timeout, () => stopGroup('timeout'));
    final code = await process.exitCode;
    timer.cancel();
    cancel?._off(onCancel);
    await Future.wait(
      done,
    ).timeout(const Duration(seconds: 2), onTimeout: () => const []);

    if (killedFor == 'cancel') {
      return ScaffoldOutcome._(
        false,
        'Interrotto durante: ${step.display}',
        cancelled: true,
        failedStep: index,
      );
    }
    if (killedFor == 'timeout') {
      return ScaffoldOutcome._(
        false,
        'Troppo lento (oltre ${step.timeout.inMinutes} min): ${step.display}',
        failedStep: index,
      );
    }
    if (code != 0) {
      return ScaffoldOutcome._(
        false,
        'Si è fermato a: ${step.display} (exit $code)',
        failedStep: index,
        exitCode: code,
      );
    }
    return const ScaffoldOutcome.ok();
  }

  /// SIGTERM to the whole group, SIGKILL after [killGrace] if anything is
  /// still there. Under setsid the step's pid is its group id. Without a
  /// group of its own only the step's pid is signalled; on Windows
  /// `taskkill /T` takes the tree.
  void _killGroup(int pgid, {required bool ownGroup}) {
    if (os == HostOs.windows) {
      Process.run('taskkill', ['/PID', '$pgid', '/T', '/F']).ignore();
      return;
    }
    if (os == HostOs.macos) {
      // kill(2) with a negative pid signals the group: no `kill` program,
      // whose options differ on macOS.
      final target = ownGroup ? -pgid : pgid;
      Process.killPid(target, ProcessSignal.sigterm);
      Timer(killGrace, () => Process.killPid(target, ProcessSignal.sigkill));
      return;
    }
    Process.run('kill', ['-TERM', '--', '-$pgid']).ignore();
    Timer(killGrace, () {
      Process.run('kill', ['-KILL', '--', '-$pgid']).ignore();
    });
  }
}
