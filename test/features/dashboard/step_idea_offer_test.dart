import 'dart:async';

import 'package:brainiac_plus/core/project_recipes/app_type.dart';
import 'package:brainiac_plus/core/project_recipes/recipe.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:brainiac_plus/features/dashboard/providers/last_creation.dart';
import 'package:brainiac_plus/features/dashboard/services/buildable_recipes.dart';
import 'package:brainiac_plus/features/dashboard/services/project_architect.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/step_idea.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/step_plan.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeProbe extends ToolchainProbe {
  Map<String, String?> have;
  Completer<void>? gate;
  _FakeProbe(this.have);

  @override
  void clear() {}

  @override
  Future<ToolCheck> check(String id, {String? min}) async {
    await gate?.future;
    if (!have.containsKey(id)) return ToolCheck(id, ToolState.missing);
    final found = have[id];
    if (min != null && found != null && compareVersions(found, min) < 0) {
      return ToolCheck(id, ToolState.tooOld, found: found, need: min);
    }
    return ToolCheck(id, ToolState.ok, found: found);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// Everything every recipe could ask for, except what the test removes.
  Map<String, String?> machine({
    Iterable<String> without = const [],
    Map<String, String?> overrides = const {},
  }) {
    final tools = <String>{
      for (final r in offeredRecipes)
        for (final q in r.requires) q.tool,
    };
    return {
      for (final t in tools)
        if (!without.contains(t)) t: '99.0.0',
      ...overrides,
    };
  }

  Future<(ProviderContainer, List<List<Recipe>?>)> open(
    WidgetTester tester,
    _FakeProbe probe,
  ) async {
    final seen = <List<Recipe>?>[];
    final container = ProviderContainer(
      overrides: [
        toolchainProbeProvider.overrideWithValue(probe),
        modelBusyProvider.overrideWithValue(false),
        lastCreationProvider.overrideWith((ref) async => null),
        llmAvailabilityProvider.overrideWith((ref) async => true),
      ],
    );
    addTearDown(container.dispose);
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: StepIdea(
              onNext: (_) {},
              proposer: (intent, {recipes, pinned, cancel}) async {
                seen.add(recipes);
                return const ProposeOutcome.failed(ProposeFailure.noAnswer);
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (container, seen);
  }

  Future<void> ask(WidgetTester tester) async {
    await tester.enterText(find.byKey(const ValueKey('np.intent')), 'un\'app');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('np.primary')));
    await tester.pumpAndSettle();
  }

  testWidgets('the model is offered only recipes whose tools are here', (
    tester,
  ) async {
    // No uv, an old node, no bun: the stacks that need them must not be
    // offered, whatever the single «main tool» of their kind says.
    final probe = _FakeProbe(
      machine(without: ['uv', 'bun'], overrides: {'node': '18.0.0'}),
    );
    final (_, seen) = await open(tester, probe);
    await ask(tester);

    expect(seen, hasLength(1));
    final offered = seen.single!;
    expect(offered, isNotEmpty);
    for (final r in offered) {
      for (final q in r.requires) {
        expect(
          q.tool == 'uv' || q.tool == 'bun',
          isFalse,
          reason: '${r.id} needs ${q.tool}',
        );
        if (q.tool == 'node') {
          expect(
            compareVersions('18.0.0', q.min ?? '0'),
            greaterThanOrEqualTo(0),
            reason: '${r.id} needs node ${q.min}',
          );
        }
      }
    }
    expect(
      offered.length,
      lessThan(offeredRecipes.length),
      reason: 'some recipe was dropped',
    );
  });

  testWidgets('a machine with everything is offered the whole catalogue', (
    tester,
  ) async {
    final (_, seen) = await open(tester, _FakeProbe(machine()));
    await ask(tester);
    expect(seen.single!.map((r) => r.id), offeredRecipes.map((r) => r.id));
  });

  testWidgets('the probe not answered yet: no filter (documented choice)', (
    tester,
  ) async {
    final probe = _FakeProbe({})..gate = Completer<void>();
    final (_, seen) = await open(tester, probe);
    await ask(tester);
    expect(seen.single!.map((r) => r.id), offeredRecipes.map((r) => r.id));
    probe.gate!.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('«Ricontrolla» re-asks: tools installed since are offered', (
    tester,
  ) async {
    final probe = _FakeProbe(machine(without: ['uv']));
    final (container, seen) = await open(tester, probe);
    await ask(tester);
    final before = seen.last!.length;

    probe.have = machine();
    // What the plan step's «Ricontrolla» does.
    container.read(toolchainProbeProvider).clear();
    container.invalidate(recipeToolsProvider);
    container.invalidate(buildableRecipesProvider);
    await tester.pumpAndSettle();
    await ask(tester);

    expect(seen.last!.length, greaterThan(before));
  });

  test('a type left without recipes falls back to «Altro»', () {
    final withoutWeb = [
      for (final r in offeredRecipes)
        if (r.type != AppType.web) r,
    ];
    final p = parseProposal(
      '{"type":"web","name":"x"}',
      intent: 'un sito',
      recipes: withoutWeb,
    );
    expect(p, isNotNull);
    expect(p!.type, isNot(AppType.web));
  });
}
