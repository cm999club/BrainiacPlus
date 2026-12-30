import 'dart:io';

import 'package:brainiac_plus/core/platform/tool_downloads.dart';
import 'package:brainiac_plus/core/project_recipes/catalogue.dart';
import 'package:brainiac_plus/core/project_recipes/plan_recipe.dart';
import 'package:brainiac_plus/core/project_recipes/recipe.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// The version of Blood BrainiacPlus fixes.
final bloodVersion = kToolDownloads['blood']!.version;

/// The project of `cli.blood`, checked, tested and run with the real
/// compiler at [blood].
Future<void> checkBloodProject(
  String blood, {
  Map<String, String>? environment,
}) async {
  final root = Directory.systemTemp.createTempSync('blood project ');
  addTearDown(() => root.deleteSync(recursive: true));
  final plan = planRecipe(
    recipeById('cli.blood')!,
    slug: 'saluti',
    root: root.path,
  );
  for (final MapEntry(:key, :value) in plan.files.entries) {
    File(p.join(root.path, key))
      ..createSync(recursive: true)
      ..writeAsStringSync(value.replaceAll(kToolVersionMark, bloodVersion));
  }
  Future<String> say(List<String> args) async {
    final r = await Process.run(
      blood,
      args,
      workingDirectory: root.path,
      environment: environment,
    );
    expect(r.exitCode, 0, reason: 'blood $args\n${r.stdout}\n${r.stderr}');
    return '${r.stdout}';
  }

  expect(await say(['--version']), contains(bloodVersion));
  await say(['check']);
  await say(['lint']);
  await say(['test']);
  expect((await say(['run', '--', 'greet', 'Ada'])).trim(), 'Ciao, Ada!');
  await say(['build']);
}
