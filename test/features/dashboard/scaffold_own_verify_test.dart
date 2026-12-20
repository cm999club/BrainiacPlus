import 'dart:io';

import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/project_recipes/catalogue.dart';
import 'package:brainiac_plus/core/project_recipes/plan_recipe.dart';
import 'package:flutter_test/flutter_test.dart';

/// A freshly scaffolded project must pass its own verify: the agent's QA
/// gate runs it before `done`, and a red gate on an untouched skeleton
/// blamed every first build on the agent.
void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('ownverify'));
  tearDown(() => root.deleteSync(recursive: true));

  RecipePlan legacyPlan(ProjectKind kind) => planRecipe(
    recipeById('legacy.${kind.name}')!,
    slug: 'demo',
    root: root.path,
  );

  bool has(String tool) =>
      Process.runSync('bash', ['-c', 'command -v $tool']).exitCode == 0;

  Future<ProcessResult> scaffoldAndVerify(ProjectKind kind) async {
    final plan = legacyPlan(kind);
    for (final e in plan.files.entries) {
      File('${plan.targetPath}/${e.key}')
        ..createSync(recursive: true)
        ..writeAsStringSync(e.value);
    }
    final verify = verifyCommandForKind(kind, plan.targetPath)!;
    return Process.run('bash', ['-c', verify]);
  }

  test('node: a fresh project passes npm test', () async {
    final r = await scaffoldAndVerify(ProjectKind.node);
    expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
  }, skip: has('node') ? false : 'node not installed');

  test(
    'python: a fresh project passes its tests, with or without pytest',
    () async {
      final r = await scaffoldAndVerify(ProjectKind.python);
      expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
    },
    skip: has('python3') ? false : 'python3 not installed',
  );

  test('python: a failing test still fails the verify', () async {
    final plan = legacyPlan(ProjectKind.python);
    for (final e in plan.files.entries) {
      File('${plan.targetPath}/${e.key}')
        ..createSync(recursive: true)
        ..writeAsStringSync(e.value);
    }
    File('${plan.targetPath}/tests/test_broken.py').writeAsStringSync(
      'import unittest\n\n\nclass B(unittest.TestCase):\n'
      '    def test_no(self):\n        self.assertEqual(1, 2)\n',
    );
    final r = await Process.run('bash', [
      '-c',
      verifyCommandForKind(ProjectKind.python, plan.targetPath)!,
    ]);
    expect(r.exitCode, isNot(0));
  }, skip: has('python3') ? false : 'python3 not installed');
}
