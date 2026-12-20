import 'package:brainiac_plus/core/project_recipes/catalogue.dart';
import 'package:brainiac_plus/core/project_recipes/recipe.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:brainiac_plus/features/dashboard/services/buildable_recipes.dart';
import 'package:brainiac_plus/features/dashboard/services/project_architect.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// A probe whose answers are a table: tool -> version found (null = no
/// version asked/known, present).
class _FakeProbe extends ToolchainProbe {
  final Map<String, String?> have;
  int calls = 0;
  _FakeProbe(this.have);

  @override
  Future<ToolCheck> check(String id, {String? min}) async {
    calls++;
    if (!have.containsKey(id)) return ToolCheck(id, ToolState.missing);
    final found = have[id];
    if (min != null && found != null && compareVersions(found, min) < 0) {
      return ToolCheck(id, ToolState.tooOld, found: found, need: min);
    }
    return ToolCheck(id, ToolState.ok, found: found);
  }
}

Recipe _recipe(String id, List<ToolReq> requires) => Recipe(
  id: id,
  type: recipeCatalogue.first.type,
  kind: recipeCatalogue.first.kind,
  label: id,
  blurb: id,
  requires: requires,
  steps: const [],
  files: (_) => const {},
);

void main() {
  test('a recipe is offered only if every requirement passes', () async {
    final probe = _FakeProbe({'python3': null, 'node': '18.0.0'});
    final recipes = [
      _recipe('needs-uv', const [ToolReq('uv'), ToolReq('python3')]),
      _recipe('needs-node22', const [ToolReq('node', min: '22')]),
      _recipe('plain', const [ToolReq('python3')]),
      _recipe('none', const []),
    ];
    final ok = await buildableRecipes(probe, recipes);
    expect([for (final r in ok) r.id], ['plain', 'none']);
  });

  test('a new enough version stays', () async {
    final probe = _FakeProbe({'node': '22.4.0'});
    final ok = await buildableRecipes(probe, [
      _recipe('n22', const [ToolReq('node', min: '22')]),
    ]);
    expect(ok, hasLength(1));
  });

  test('the provider filters the catalogue through the shared probe', () async {
    final probe = _FakeProbe({});
    final c = ProviderContainer(
      overrides: [toolchainProbeProvider.overrideWithValue(probe)],
    );
    addTearDown(c.dispose);
    final ok = await c.read(buildableRecipesProvider.future);
    expect(ok.every((r) => r.requires.isEmpty), isTrue);
    expect(ok.length, lessThan(offeredRecipes.length));
  });

  test('invalidating re-asks the probe', () async {
    final probe = _FakeProbe({});
    final c = ProviderContainer(
      overrides: [toolchainProbeProvider.overrideWithValue(probe)],
    );
    addTearDown(c.dispose);
    await c.read(buildableRecipesProvider.future);
    final first = probe.calls;
    c.invalidate(buildableRecipesProvider);
    await c.read(buildableRecipesProvider.future);
    expect(probe.calls, greaterThan(first));
  });
}
