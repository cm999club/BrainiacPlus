import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/project_recipes/recipe.dart';
import '../../../core/services/toolchain_probe.dart';
import 'project_architect.dart';

/// The [recipes] whose every requirement passes on this machine: the same
/// check the wizard's «Piano» step runs (`probe.check(tool, min: min)`), so
/// the minimum version counts too. The probe caches per `id@min`, so asking
/// again for what «Piano» will ask costs no extra process.
Future<List<Recipe>> buildableRecipes(
  ToolchainProbe probe,
  Iterable<Recipe> recipes,
) async {
  final out = <Recipe>[];
  for (final r in recipes) {
    var ok = true;
    for (final req in r.requires) {
      if (!(await probe.check(req.tool, min: req.min)).ok) {
        ok = false;
        break;
      }
    }
    if (ok) out.add(r);
  }
  return out;
}

/// What the model may be offered: the visible recipes that can be built
/// here, requirement by requirement. Invalidated by «Ricontrolla».
final buildableRecipesProvider = FutureProvider<List<Recipe>>(
  (ref) => buildableRecipes(ref.watch(toolchainProbeProvider), offeredRecipes),
);
