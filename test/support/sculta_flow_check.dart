import 'dart:io';

import 'package:brainiac_plus/core/project_recipes/catalogue.dart';
import 'package:brainiac_plus/core/project_recipes/plan_recipe.dart';
import 'package:flutter_test/flutter_test.dart';

/// Writes a real `creative.3d` project in a folder with a space in its name
/// and runs its check with this machine's Node: npm brings Sculta, Sculta
/// builds the scene in strict mode, the runner looks for Blender. It uses
/// the network, so only the per-system workflows run it.
Future<void> checkScultaFlow() async {
  final root = Directory.systemTemp.createTempSync('sculta flow ');
  addTearDown(() {
    try {
      root.deleteSync(recursive: true);
    } on FileSystemException {
      // Still held for a moment (Windows).
    }
  });
  final plan = planRecipe(
    recipeById('creative.3d')!,
    slug: 'prova',
    root: root.path,
  );
  for (final e in plan.files.entries) {
    File('${plan.targetPath}/${e.key}')
      ..createSync(recursive: true)
      ..writeAsStringSync(e.value);
  }
  final command = plan.command(plan.recipe.verify)!.split(' ');
  final r = await Process.run(
    command.first,
    command.skip(1).toList(),
    workingDirectory: plan.targetPath,
  );
  expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
  expect('${r.stdout}', contains('Blender'));
  final glb = File('${plan.targetPath}/build/scena.glb').readAsBytesSync();
  expect(String.fromCharCodes(glb.take(4)), 'glTF');
}
