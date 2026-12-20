// Scaffolds catalogue recipes for real and runs each one's own verify.
//
//   dart run tool/recipe_smoke.dart                 # every visible recipe
//   dart run tool/recipe_smoke.dart --only api.fastapi
//   dart run tool/recipe_smoke.dart --dir /tmp/smoke --keep
//
// A recipe earns `verified: true` in catalogue.dart only after this goes
// green for it — paste the output in the commit that flips the flag. It
// downloads (npm, PyPI, pub), so it never runs inside `flutter test`.
import 'dart:io';

import 'package:brainiac_plus/core/project_recipes/catalogue.dart';
import 'package:brainiac_plus/core/project_recipes/plan_recipe.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/scaffold_runner.dart';
import 'package:brainiac_plus/core/services/tool_env.dart';

Future<void> main(List<String> args) async {
  String? only;
  String? dir;
  var keep = false;
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--only':
        only = args[++i];
      case '--dir':
        dir = args[++i];
      case '--keep':
        keep = true;
    }
  }
  final root = dir == null
      ? Directory.systemTemp.createTempSync('recipe_smoke')
      : (Directory(dir)..createSync(recursive: true));
  final recipes = [
    for (final r in recipeCatalogue)
      if (only == null ? !r.hidden : r.id == only) r,
  ];
  if (recipes.isEmpty) {
    stderr.writeln('Nessuna ricetta con id «$only».');
    exit(2);
  }

  final results = <String, String>{};
  var failures = 0;
  for (final r in recipes) {
    final slug = 'smoke_${r.id.replaceAll(RegExp(r'[^a-z0-9]'), '_')}';
    stdout.writeln('\n== ${r.id} → ${root.path}/$slug');
    final watch = Stopwatch()..start();
    final plan = planRecipe(
      r,
      slug: slug,
      root: root.path,
      description: 'smoke test',
      port: r.needsPort ? 5199 : null,
    );
    final outcome = await ScaffoldRunner().run(
      plan,
      onStepStart: (i) => stdout.writeln('  \$ ${plan.steps[i].display}'),
    );
    if (!outcome.ok) {
      results[r.id] = 'SCAFFOLD FAIL: ${outcome.message}';
      failures++;
      continue;
    }
    // The wizard writes .brainiac/ (rules, manifest) after scaffolding: it
    // is what makes a folder without a toolchain a project.
    Directory('${plan.targetPath}/.brainiac').createSync(recursive: true);
    final kind = detectProjectKind(plan.targetPath);
    if (kind != r.kind) {
      results[r.id] = 'KIND: detected ${kind.name}, expected ${r.kind.name}';
      failures++;
      continue;
    }
    final verify = r.verify == null
        ? verifyCommandForKind(r.kind, plan.targetPath)
        : 'cd ${shellQuote(plan.targetPath)} && ${plan.command(r.verify)}';
    if (verify == null) {
      results[r.id] = 'OK (no verify) in ${watch.elapsed.inSeconds}s';
      continue;
    }
    stdout.writeln('  verify: $verify');
    final v = await Process.run(
      'bash',
      ['-c', verify],
      environment: {...toolEnv(), ...scaffoldQuietEnv},
    );
    if (v.exitCode != 0) {
      results[r.id] = 'VERIFY FAIL (exit ${v.exitCode})';
      stdout.writeln('${v.stdout}\n${v.stderr}');
      failures++;
    } else {
      results[r.id] = 'OK in ${watch.elapsed.inSeconds}s';
    }
  }

  stdout.writeln('\n== Risultato');
  results.forEach((id, r) => stdout.writeln('  $id: $r'));
  if (!keep && dir == null) root.deleteSync(recursive: true);
  exit(failures == 0 ? 0 : 1);
}
