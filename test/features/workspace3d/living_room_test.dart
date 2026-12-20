import 'package:brainiac_plus/core/navigation/navigation_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/project_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent_listing.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_metrics_provider.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/workspace3d/data/workspace_store.dart';
import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/office/presence.dart';
import 'package:brainiac_plus/features/workspace3d/office/status_tint.dart';
import 'package:brainiac_plus/features/workspace3d/providers/office_presence_provider.dart';
import 'package:brainiac_plus/features/workspace3d/providers/workspace_scene_provider.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_painter.dart';
import 'package:brainiac_plus/features/workspace3d/render/scene_painter.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/layers.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_ops.dart';
import 'package:brainiac_plus/features/workspace3d/screens/workspace3d_screen.dart';
import 'package:brainiac_plus/features/workspace3d/widgets/office_live_layer.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../dashboard/dashboard_fakes.dart';
import 'fake_live_metrics.dart';
import 'fake_workspace_store.dart';

/// La stanza viva: le tinte di stato, l'overlay animato col suo Ticker
/// condizionato e la misura del costo. Si contano i ridisegni dei pittori
/// della stanza fotogramma per fotogramma, col Core che respira accanto
/// (risparmio spento): a riposo devono essere zero.
const rete7 = '/ws/rete7';

const gameplay = AgentRef(
  kind: AgentRefKind.project,
  projectPath: rete7,
  agentId: 'gameplay',
);

const working = AgentPresence(PresenceKind.working, step: 2, taskId: 't1');

final listings = {
  rete7: ProjectAgentListing(
    projectExists: true,
    agents: const [
      ProjectAgent(id: 'gameplay', name: 'Gameplay', role: 'Regole'),
    ],
  ),
};

WorkspaceLoad office() {
  var state = WorkspaceState.empty;
  for (final e in [
    SceneEntity(
      id: 'postazione',
      name: 'postazione',
      components: [
        const Placement(pos: Vec3(0, 0.9, 2.5)),
        Workstation(agent: gameplay, body: BodySpec.forAgent(gameplay)),
      ],
    ),
    SceneEntity(
      id: 'cubo',
      components: const [
        Placement(pos: Vec3(2.5, 0.25, -2.5)),
        Shape(),
      ],
    ),
  ]) {
    state = state.withUserOp(AddEntity(e));
  }
  return WorkspaceLoad(state);
}

/// Il presente dell'ufficio, cambiato dal test.
final presenceNow = StateProvider<Map<AgentRef, AgentPresence>>((_) => {});

/// I ridisegni di ogni pittore della stanza.
class Paints {
  int scene = 0, room = 0, live = 0, other = 0;
}

Future<Paints> countPaints(Future<void> Function() body) async {
  final p = Paints();
  debugOnProfilePaint = (o) {
    if (o is! RenderCustomPaint) return;
    switch (o.painter) {
      case ScenePainter():
        p.scene++;
      case RoomPainter():
        p.room++;
      case OfficeLivePainter():
        p.live++;
      default:
        p.other++;
    }
  };
  try {
    await body();
  } finally {
    debugOnProfilePaint = null;
  }
  return p;
}

void main() {
  late ShellHandle shell;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    shell = ShellHandle(
      selectTab: (t, {settingsTab}) {},
      goHome: () {},
      route: () => null,
    );
    NavigationService().attachShell(shell);
  });
  tearDown(() => NavigationService().detachShell(shell));

  Future<ProviderContainer> pumpRoom(
    WidgetTester tester, {
    bool powerSave = false,
    WorkspaceLoad? load,
    List<Override> extra = const [],
  }) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        ...dashboardShellOverrides(),
        extendedSettingsProvider.overrideWith(
          (ref) =>
              FixedSettings(ExtendedAppSettings(powerSaveEnabled: powerSave)),
        ),
        ambientLevelProvider.overrideWith((ref) => const Stream.empty()),
        workspaceStoreProvider.overrideWithValue(
          FakeWorkspaceStore(load ?? office()),
        ),
        projectAgentsProvider.overrideWith(
          (ref, path) async =>
              listings[path] ?? ProjectAgentListing(projectExists: false),
        ),
        officePresenceProvider.overrideWith((ref) => ref.watch(presenceNow)),
        ...extra,
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Workspace3dScreen()),
      ),
    );
    // Il Core respira: niente pumpAndSettle, fotogrammi contati.
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    return container;
  }

  /// Un secondo di fotogrammi da 50 ms.
  Future<void> aSecond(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  List<ScenePainter> scenePainters(WidgetTester tester) => tester
      .widgetList<CustomPaint>(find.byType(CustomPaint))
      .map((c) => c.painter)
      .whereType<ScenePainter>()
      .toList();

  testWidgets('a riposo la stanza non si ridisegna mai, col Core che '
      'respira accanto', (tester) async {
    await pumpRoom(tester);
    expect(find.byType(OfficeLiveLayer), findsOneWidget);
    expect(find.byKey(const ValueKey('workspace3d.tag.postazione')), findsOne);

    final p = await countPaints(() => aSecond(tester));
    expect(p.scene, 0, reason: 'pittori della scena');
    expect(p.room, 0, reason: 'guscio della stanza');
    expect(p.live, 0, reason: 'overlay');
    // I fotogrammi ci sono stati: il Core li ha dipinti.
    expect(p.other, greaterThan(0));
    for (final s in scenePainters(tester)) {
      expect(s.tints, isEmpty);
    }
  });

  testWidgets('al lavoro: il corpo si tinge, l\'overlay gira e la stanza '
      'sotto resta ferma', (tester) async {
    final c = await pumpRoom(tester);

    final change = await countPaints(() async {
      c.read(presenceNow.notifier).state = {gameplay: working};
      await tester.pump();
    });
    // Un cambio di stato ridisegna la scena una volta (due pittori).
    expect(change.scene, 2);
    for (final s in scenePainters(tester)) {
      expect(s.tints, {'postazione': StatusTint.working});
    }

    final p = await countPaints(() => aSecond(tester));
    expect(p.scene, 0);
    expect(p.room, 0);
    // ~30 fotogrammi al secondo, mai uno per vsync: venti passi da 50 ms.
    expect(p.live, inInclusiveRange(15, 20));

    // Finito: l'anello si spegne e il Ticker si ferma.
    c.read(presenceNow.notifier).state = {
      gameplay: const AgentPresence(PresenceKind.done, taskId: 't1'),
    };
    await tester.pump();
    for (final s in scenePainters(tester)) {
      expect(s.tints, {'postazione': StatusTint.done});
    }
    final after = await countPaints(() => aSecond(tester));
    expect(after.scene + after.room + after.live, 0);
  });

  testWidgets('«Serve te» tinge d\'ambra e accende l\'anello', (tester) async {
    final c = await pumpRoom(tester);
    c.read(presenceNow.notifier).state = {
      gameplay: const AgentPresence(
        PresenceKind.needsYou,
        line: 'Mi serve: ok',
      ),
    };
    await tester.pump();
    for (final s in scenePainters(tester)) {
      expect(s.tints, {'postazione': StatusTint.needsYou});
    }
    final p = await countPaints(() => aSecond(tester));
    expect(p.live, greaterThan(0));
    expect(p.scene, 0);
  });

  testWidgets('col risparmio energetico i segni ci sono ma stanno fermi', (
    tester,
  ) async {
    final c = await pumpRoom(tester, powerSave: true);
    c.read(presenceNow.notifier).state = {gameplay: working};
    await tester.pump();
    expect(
      find.descendant(
        of: find.byType(OfficeLiveLayer),
        matching: find.byType(CustomPaint),
      ),
      findsOneWidget,
    );
    final p = await countPaints(() => aSecond(tester));
    expect(p.live, 0);
    expect(p.scene, 0);
    // Niente Core che respira, niente overlay: nessun fotogramma in attesa.
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('a riposo con un mobile collegato alla CPU: zero ridisegni '
      'finché il secchio non cambia, poi uno', (tester) async {
    final metrics = FakeLiveMetrics(38);
    var state = office().state;
    state = state.withUserOp(
      AddEntity(
        SceneEntity(
          id: 'lampada',
          components: const [
            Placement(pos: Vec3(-2.5, 0.25, -2.5)),
            Shape(),
            DataBinding(
              source: BindingSource.cpu,
              target: BindingTarget.emissive,
            ),
          ],
        ),
      ),
    );
    await pumpRoom(
      tester,
      load: WorkspaceLoad(state),
      extra: [systemMetricsProvider.overrideWith((ref) => metrics)],
    );
    for (final s in scenePainters(tester)) {
      expect(s.looks['lampada']?.level, 4);
    }

    // Misure dello stesso secchio (40 %): la stanza resta ferma.
    final same = await countPaints(() async {
      for (final v in [39.0, 41.0, 42.0, 40.0]) {
        metrics.cpu(v);
        await tester.pump(const Duration(milliseconds: 50));
      }
      await aSecond(tester);
    });
    expect(same.scene, 0);
    expect(same.room, 0);
    expect(same.other, greaterThan(0));

    // Un secchio nuovo: la scena si ridisegna una volta (due pittori).
    final next = await countPaints(() async {
      metrics.cpu(63);
      await tester.pump();
    });
    expect(next.scene, 2);
    for (final s in scenePainters(tester)) {
      expect(s.looks['lampada']?.level, 6);
    }
    final after = await countPaints(() => aSecond(tester));
    expect(after.scene, 0);
  });
}
