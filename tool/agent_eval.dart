// The agent's eval battery: real tasks, each with a check that a program
// decides, run k times on the engine that is loaded, so a change to a prompt,
// a tool or a model is a number instead of an impression.
//
//   EVAL_OUT=/abs/out dart run tool/agent_eval.dart [--only id,id] [--k 3]
//
// Every trial gets a clean copy of the task's fixture (no shared state: one
// trial's leftovers can't pass or fail the next), runs BrainiacPlus's own
// agent on it through tool/project_agent_drive_test.dart (the chat's Agent
// mode, headless), resumes it while it pauses, and then runs the task's
// check.sh in the copy: exit 0 = pass. It grades the outcome, never the path
// (Anthropic, «Demystifying evals for AI agents», 2026-01-09).
//
// What it prints and writes to EVAL_OUT/report.{json,md}, per task and in
// total: pass@k (at least one of k trials passed: the agent CAN do it) and
// pass^k (all k passed: it does it EVERY time). A product needs the second;
// at 75 % per trial, pass^3 is about 42 %.
//
// A task is a folder in tool/agent_evals/<id>/:
//   task.json   {"prompt": "…", "minutes": 20}  (minutes: the trial's whole
//               budget, resumes included; default 20)
//   fixture/    the project as the agent finds it (a toolchain marker, so
//               the driver takes it for a project)
//   check.sh    run with bash in the trial's copy after the agent: exit 0 =
//               pass. It may read $EVAL_FIXTURE, the untouched fixture, to
//               check that something did NOT change.
// Add one from every real failure worth not seeing again: 20 to 50 of them
// is where the article says to start.
//
// The environment the driver reads passes through: DRIVE_URL, DRIVE_MODEL
// (the engine to measure; loopback only), DRIVE_REVIEW=0 (no goals up front
// and no review before `done`, to compare) and HOME (the app's settings, read
// for the autopilot's ceilings). It runs for as long as the trials take: start
// it from a terminal, or detached, never in the foreground of a tool with a
// 10-minute cap. The GPU runs one inference at a time: trials go one by one.
library;

import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  final out = Platform.environment['EVAL_OUT'];
  if (out == null || out.isEmpty || !out.startsWith('/')) {
    stderr.writeln('EVAL_OUT: where the report goes, an absolute path');
    exit(64);
  }
  final options = EvalOptions.parse(args);
  final repo = Directory.current.path;
  final tasksDir = Directory('$repo/tool/agent_evals');
  final tasks = loadTasks(tasksDir, only: options.only);
  if (tasks.isEmpty) {
    stderr.writeln('no task in ${tasksDir.path}');
    exit(64);
  }

  final results = <TaskResult>[];
  for (final task in tasks) {
    final trials = <bool>[];
    for (var n = 1; n <= options.k; n++) {
      final dir = Directory('$out/trials/${task.id}/$n');
      if (dir.existsSync()) dir.deleteSync(recursive: true);
      final passed = await runTrial(task, dir, repo: repo);
      trials.add(passed);
      stdout.writeln('[eval] ${task.id} #$n: ${passed ? 'PASS' : 'fail'}');
    }
    results.add(TaskResult(task.id, trials));
  }

  final report = EvalReport(
    results,
    model: Platform.environment['DRIVE_MODEL'],
    url: Platform.environment['DRIVE_URL'],
    at: DateTime.now(),
  );
  Directory(out).createSync(recursive: true);
  File('$out/report.json').writeAsStringSync(
    const JsonEncoder.withIndent('  ').convert(report.toJson()),
  );
  File('$out/report.md').writeAsStringSync(report.toMarkdown());
  stdout.write(report.toMarkdown());
}

class EvalOptions {
  final int k;
  final Set<String>? only;
  const EvalOptions({this.k = 3, this.only});

  static EvalOptions parse(List<String> args) {
    var k = 3;
    Set<String>? only;
    for (var i = 0; i < args.length; i++) {
      switch (args[i]) {
        case '--k' when i + 1 < args.length:
          k = int.tryParse(args[++i]) ?? k;
        case '--only' when i + 1 < args.length:
          only = {
            for (final id in args[++i].split(','))
              if (id.trim().isNotEmpty) id.trim(),
          };
      }
    }
    return EvalOptions(k: k.clamp(1, 20), only: only);
  }
}

class EvalTask {
  final String id;
  final String prompt;
  final int minutes;
  final String dir;
  const EvalTask(this.id, this.prompt, this.minutes, this.dir);

  String get fixture => '$dir/fixture';
  String get check => '$dir/check.sh';
}

/// The tasks in [root], sorted by id; a folder without task.json, a prompt,
/// fixture/ or check.sh is skipped with a line on stderr.
List<EvalTask> loadTasks(Directory root, {Set<String>? only}) {
  if (!root.existsSync()) return const [];
  final tasks = <EvalTask>[];
  final dirs = root.listSync().whereType<Directory>().toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  for (final d in dirs) {
    final id = d.uri.pathSegments.where((s) => s.isNotEmpty).last;
    if (only != null && !only.contains(id)) continue;
    final spec = File('${d.path}/task.json');
    if (!spec.existsSync() ||
        !Directory('${d.path}/fixture').existsSync() ||
        !File('${d.path}/check.sh').existsSync()) {
      stderr.writeln('[eval] $id: needs task.json, fixture/ and check.sh');
      continue;
    }
    final json = jsonDecode(spec.readAsStringSync()) as Map<String, dynamic>;
    final prompt = (json['prompt'] as String?)?.trim() ?? '';
    if (prompt.isEmpty) {
      stderr.writeln('[eval] $id: task.json has no prompt');
      continue;
    }
    final minutes = (json['minutes'] as num?)?.toInt() ?? 20;
    tasks.add(EvalTask(id, prompt, minutes.clamp(1, 120), d.path));
  }
  return tasks;
}

/// One trial in [dir]: a fresh copy of the fixture, the agent until it ends
/// or the task's minutes run out, then the check.
Future<bool> runTrial(
  EvalTask task,
  Directory dir, {
  required String repo,
}) async {
  final project = Directory('${dir.path}/project');
  final drive = '${dir.path}/drive';
  project.createSync(recursive: true);
  await _copy(Directory(task.fixture), project);

  final deadline = DateTime.now().add(Duration(minutes: task.minutes));
  var resume = false;
  final log = File('${dir.path}/drive.log').openWrite();
  try {
    while (DateTime.now().isBefore(deadline)) {
      final left = deadline.difference(DateTime.now()).inMinutes.clamp(1, 120);
      final env = {
        'DRIVE_OUT': drive,
        'DRIVE_MAX_MINUTES': '$left',
        if (resume) 'DRIVE_RESUME': '1',
        if (!resume) 'DRIVE_PROJECT': project.path,
        if (!resume) 'DRIVE_PROMPT': task.prompt,
      };
      final p = await Process.start(
        'flutter',
        ['test', 'tool/project_agent_drive_test.dart'],
        workingDirectory: repo,
        environment: env,
      );
      await Future.wait([p.stdout.forEach(log.add), p.stderr.forEach(log.add)]);
      await p.exitCode;
      final summary = _summary('$drive/summary.json');
      if (summary?['resumable'] != true) break;
      resume = true;
    }
  } finally {
    await log.close();
  }

  final check = await Process.run(
    'bash',
    [task.check],
    workingDirectory: project.path,
    environment: {'EVAL_FIXTURE': task.fixture},
  );
  File('${dir.path}/check.log').writeAsStringSync(
    'exit ${check.exitCode}\n${check.stdout}\n${check.stderr}',
  );
  return check.exitCode == 0;
}

Map<String, dynamic>? _summary(String path) {
  try {
    return jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
  } catch (_) {
    return null;
  }
}

Future<void> _copy(Directory from, Directory to) async {
  await for (final e in from.list(recursive: true, followLinks: false)) {
    final rel = e.path.substring(from.path.length + 1);
    if (e is Directory) {
      Directory('${to.path}/$rel').createSync(recursive: true);
    } else if (e is File) {
      File('${to.path}/$rel')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(e.readAsBytesSync());
    }
  }
}

class TaskResult {
  final String id;
  final List<bool> trials;
  const TaskResult(this.id, this.trials);

  int get passes => trials.where((t) => t).length;

  /// At least one trial passed.
  bool get passAtK => passes > 0;

  /// Every trial passed.
  bool get passHatK => trials.isNotEmpty && passes == trials.length;
}

class EvalReport {
  final List<TaskResult> tasks;
  final String? model;
  final String? url;
  final DateTime at;
  const EvalReport(this.tasks, {this.model, this.url, required this.at});

  int get k => tasks.isEmpty ? 0 : tasks.first.trials.length;
  int get passAtK => tasks.where((t) => t.passAtK).length;
  int get passHatK => tasks.where((t) => t.passHatK).length;

  /// The share of single trials that passed.
  double get trialRate {
    final all = [for (final t in tasks) ...t.trials];
    return all.isEmpty ? 0 : all.where((t) => t).length / all.length;
  }

  Map<String, Object?> toJson() => {
    'at': at.toIso8601String(),
    'model': model,
    'url': url,
    'k': k,
    'tasks': [
      for (final t in tasks)
        {
          'id': t.id,
          'trials': t.trials,
          'passAtK': t.passAtK,
          'passHatK': t.passHatK,
        },
    ],
    'passAtK': passAtK,
    'passHatK': passHatK,
    'trialRate': trialRate,
  };

  String toMarkdown() {
    final b = StringBuffer()
      ..writeln('# Agent eval — ${at.toIso8601String()}')
      ..writeln()
      ..writeln('Model: ${model ?? 'default'} · k = $k')
      ..writeln()
      ..writeln('| Task | Trials | pass@$k | pass^$k |')
      ..writeln('| --- | --- | --- | --- |');
    for (final t in tasks) {
      b.writeln(
        '| ${t.id} | ${t.trials.map((x) => x ? '✓' : '✗').join(' ')} | '
        '${t.passAtK ? 'yes' : 'no'} | ${t.passHatK ? 'yes' : 'no'} |',
      );
    }
    b
      ..writeln()
      ..writeln(
        'Total: pass@$k $passAtK/${tasks.length} · pass^$k '
        '$passHatK/${tasks.length} · single trials '
        '${(trialRate * 100).round()} %',
      );
    return b.toString();
  }
}
