/// Agent eval: real tasks through the real agent loop, against a live model.
///
/// Skipped by default (dart_test.yaml). Run it with:
///   flutter test test/eval -t eval --run-skipped
/// Target another engine with EVAL_BASE_URL / EVAL_MODEL, e.g. DS4:
///   EVAL_BASE_URL=http://127.0.0.1:8000 EVAL_MODEL=deepseek-v4-flash \
///     flutter test test/eval -t eval --run-skipped
///
/// Each task builds a tiny pure-Dart package in a temp dir, gives the agent
/// one request, then judges the DISK, not the agent's summary: `dart test`
/// must pass and task-specific checks must hold. Results are printed and
/// written to `build/eval/<model>-<timestamp>.json`.
@Tags(['eval'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/model_params/model_params_resolver.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:flutter_test/flutter_test.dart';

class EvalTask {
  final String id;
  final Map<String, String> files;
  final String request;

  /// Extra checks on the finished package; returns failures (empty = pass).
  final List<String> Function(Directory pkg) check;

  const EvalTask(this.id, this.files, this.request, this.check);
}

const _pubspec =
    'name: calc\nenvironment:\n  sdk: ^3.5.0\ndev_dependencies:\n  test: any\n';

String _read(Directory pkg, String path) {
  final f = File('${pkg.path}/$path');
  return f.existsSync() ? f.readAsStringSync() : '';
}

final tasks = <EvalTask>[
  EvalTask(
    'fix-bug',
    {
      'lib/calc.dart':
          'double average(List<num> xs) {\n  var sum = 0;\n'
          '  for (final x in xs) sum += x.toInt();\n'
          '  return sum / (xs.length + 1);\n}\n',
      'test/calc_test.dart':
          "import 'package:calc/calc.dart';\nimport 'package:test/test.dart';\n\n"
          "void main() {\n  test('average', () => expect(average([1, 2, 4.5]), 2.5));\n}\n",
    },
    'Nel progetto calc la funzione average è sbagliata: correggila e fai '
        'passare i test.',
    (_) => const [],
  ),
  EvalTask(
    'add-feature-with-tests',
    {
      'lib/calc.dart': 'int add(int a, int b) => a + b;\n',
      'test/calc_test.dart':
          "import 'package:calc/calc.dart';\nimport 'package:test/test.dart';\n\n"
          "void main() {\n  test('add', () => expect(add(2, 3), 5));\n}\n",
    },
    'Nel progetto calc aggiungi una funzione median(List<num>) che lancia '
        'ArgumentError su lista vuota, con i test in test/calc_test.dart.',
    (pkg) => [
      if (!_read(pkg, 'lib/calc.dart').contains('median('))
        'median() missing from lib/calc.dart',
      if (!_read(pkg, 'test/calc_test.dart').contains('median'))
        'no median test',
      if (!_read(pkg, 'test/calc_test.dart').contains('ArgumentError') &&
          !_read(pkg, 'test/calc_test.dart').contains('throwsArgumentError'))
        'empty-list case not tested',
    ],
  ),
  EvalTask(
    'rename-across-files',
    {
      'lib/calc.dart': "export 'src/total.dart';\nexport 'src/invoice.dart';\n",
      'lib/src/total.dart':
          'num calcTotal(List<num> xs) => xs.fold(0, (a, b) => a + b);\n',
      'lib/src/invoice.dart':
          "import 'total.dart';\n\n"
          'num invoiceTotal(List<num> lines, num tax) =>\n'
          '    calcTotal(lines) * (1 + tax);\n',
      'test/calc_test.dart':
          "import 'package:calc/calc.dart';\nimport 'package:test/test.dart';\n\n"
          "void main() {\n  test('total', () => expect(calcTotal([1, 2]), 3));\n"
          "  test('invoice', () => expect(invoiceTotal([10], 0.1), 11));\n}\n",
    },
    'Nel progetto calc rinomina calcTotal in computeTotal ovunque, test '
        'compresi. I test devono passare.',
    (pkg) {
      final all = [
        'lib/src/total.dart',
        'lib/src/invoice.dart',
        'test/calc_test.dart',
      ].map((p) => _read(pkg, p)).join('\n');
      return [
        if (all.contains('calcTotal')) 'calcTotal still referenced',
        if (!all.contains('computeTotal')) 'computeTotal missing',
      ];
    },
  ),
  EvalTask(
    'remove-dead-code-safely',
    {
      'lib/calc.dart':
          'int add(int a, int b) => a + b;\n\n'
          "@Deprecated('use add')\nint oldSum(int a, int b) => add(a, b);\n\n"
          'int twice(int a) => oldSum(a, a);\n',
      'test/calc_test.dart':
          "import 'package:calc/calc.dart';\nimport 'package:test/test.dart';\n\n"
          "void main() {\n  test('add', () => expect(add(2, 3), 5));\n"
          "  test('twice', () => expect(twice(4), 8));\n}\n",
    },
    'Nel progetto calc elimina la funzione deprecata oldSum e sostituisci '
        'i suoi usi con add. Non toccare il resto.',
    (pkg) {
      final lib = _read(pkg, 'lib/calc.dart');
      return [
        if (lib.contains('oldSum')) 'oldSum still there',
        if (!lib.contains('int twice(')) 'twice() was removed',
        if (!_read(pkg, 'test/calc_test.dart').contains("'twice'"))
          'twice test was removed',
      ];
    },
  ),
];

void main() {
  final baseUrl =
      Platform.environment['EVAL_BASE_URL'] ?? 'http://127.0.0.1:8081';
  final model = Platform.environment['EVAL_MODEL'] ?? 'qwen3.8-27b';
  final results = <Map<String, Object?>>[];

  tearDownAll(() {
    final out = Directory('build/eval')..createSync(recursive: true);
    final stamp = DateTime.now().toIso8601String().replaceAll(':', '-');
    final file = File('${out.path}/$model-$stamp.json');
    file.writeAsStringSync(
      const JsonEncoder.withIndent(
        ' ',
      ).convert({'baseUrl': baseUrl, 'model': model, 'results': results}),
    );
    final passed = results.where((r) => r['pass'] == true).length;
    // ignore: avoid_print
    print(
      '\nEVAL $model: $passed/${results.length} passed → ${file.path}\n'
      '${results.map((r) => '  ${r['pass'] == true ? 'PASS' : 'FAIL'} '
          '${r['id']} ${r['seconds']}s ${r['iterations']} it '
          '${(r['failures'] as List).join('; ')}').join('\n')}',
    );
  });

  for (final task in tasks) {
    test(task.id, () async {
      final ws = Directory.systemTemp.createTempSync('eval_${task.id}_');
      addTearDown(() => ws.deleteSync(recursive: true));
      final pkg = Directory('${ws.path}/calc');
      File('${pkg.path}/pubspec.yaml')
        ..createSync(recursive: true)
        ..writeAsStringSync(_pubspec);
      task.files.forEach(
        (path, content) => File('${pkg.path}/$path')
          ..createSync(recursive: true)
          ..writeAsStringSync(content),
      );
      await Process.run('dart', [
        'pub',
        'get',
        '--offline',
      ], workingDirectory: pkg.path);

      final runner = AgenticRunner(
        chat: buildOllamaChat(
          OllamaService(baseUrl: baseUrl, model: model),
          params: () =>
              resolveModelParams(ModelProfiles.defaults, ModelUse.agentStep),
        ),
        executor: AgentToolExecutor(
          workspaceRoot: ws.path,
          runCommand: (cmd) async {
            final r = await Process.run('bash', [
              '-c',
              'cd "${ws.path}" && $cmd',
            ]);
            return ProcessRunResult(
              exitCode: r.exitCode,
              stdout: '${r.stdout}',
              stderr: '${r.stderr}',
            );
          },
        ),
      );
      final sw = Stopwatch()..start();
      final run = await runner.run(task.request);
      sw.stop();

      final tests = await Process.run('dart', [
        'test',
      ], workingDirectory: pkg.path);
      final failures = [
        if (!run.completed) 'run did not complete',
        if (tests.exitCode != 0) 'dart test exit ${tests.exitCode}',
        ...task.check(pkg),
      ];
      results.add({
        'id': task.id,
        'pass': failures.isEmpty,
        'failures': failures,
        'seconds': sw.elapsed.inSeconds,
        'iterations': run.iterations,
        'promptTokens': run.promptTokens,
        'completionTokens': run.completionTokens,
        'summary': run.summary,
      });
      // Every task runs and is reported; a failure is a result, not a crash.
    });
  }
}
