// Il chip della presenza dell'ufficio nella testata della plancia: c'è solo
// quando qualcuno ti aspetta, si è fermato o lavora; non si ricostruisce al
// ritmo dei token; il tocco apre la stanza sulla Scheda di quell'agente.
// Piano «i dialoghi della stanza», task 7.
import 'dart:math' as math;

import 'package:brainiac_plus/core/navigation/navigation_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/project_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/agent_runs_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent_listing.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/dashboard_top_bar.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/workspace3d/data/workspace_store.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/office/presence.dart';
import 'package:brainiac_plus/features/workspace3d/providers/office_presence_provider.dart';
import 'package:brainiac_plus/features/workspace3d/providers/workspace_scene_provider.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_counters.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/scene/layers.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_ops.dart';
import 'package:brainiac_plus/features/workspace3d/screens/workspace3d_screen.dart';
import 'package:brainiac_plus/features/workspace3d/widgets/room_panels.dart'
    show CatalogTab;
import 'package:brainiac_plus/features/workspace3d/widgets/office_presence_chip.dart';
import 'package:brainiac_plus/routes/app_routes.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../dashboard/dashboard_fakes.dart';
import 'fake_workspace_store.dart';

import '../../support/find_tooltip.dart';

const rete7 = '/ws/rete7';

AgentRef sub(String id) =>
    AgentRef(kind: AgentRefKind.project, projectPath: rete7, agentId: id);

final listings = {
  rete7: ProjectAgentListing(
    projectExists: true,
    agents: const [
      ProjectAgent(id: 'gameplay', name: 'Gameplay'),
      ProjectAgent(id: 'grafico', name: 'Grafico'),
    ],
  ),
};

final fakePresence = StateProvider<Map<AgentRef, AgentPresence>>(
  (ref) => const {},
);

AgentPresence working({int step = 1, String? phase}) =>
    AgentPresence(PresenceKind.working, step: step, phase: phase, taskId: 'w');

const waiting = AgentPresence(
  PresenceKind.needsYou,
  taskId: 'n',
  line: 'Quale database?',
);

SceneEntity stationOf(
  String id,
  AgentRef ref, {
  Vec3 pos = const Vec3(0, 0.9, 2.5),
}) => SceneEntity(
  id: id,
  name: id,
  components: [
    Placement(pos: pos),
    Workstation(agent: ref, body: BodySpec.forAgent(ref)),
  ],
);

WorkspaceLoad roomWith(List<SceneEntity> entities) {
  var state = WorkspaceState.empty;
  for (final e in entities) {
    state = state.withUserOp(AddEntity(e));
  }
  return WorkspaceLoad(state);
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

/// Gli annunci a Orca, raccolti dal messaggero finto.
List<String> hearAnnouncements(WidgetTester tester) {
  final heard = <String>[];
  tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(
    SystemChannels.accessibility,
    (message) async {
      final m = message! as Map;
      if (m['type'] == 'announce') {
        heard.add((m['data'] as Map)['message'] as String);
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger
        .setMockDecodedMessageHandler<Object?>(
          SystemChannels.accessibility,
          null,
        ),
  );
  return heard;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final chip = find.byKey(const ValueKey('dashboard.office'));

  Future<ProviderContainer> pumpChip(
    WidgetTester tester, {
    Map<AgentRef, AgentPresence> presence = const {},
    List<RouteSettings>? pushed,
  }) async {
    final c = ProviderContainer(
      overrides: [
        officePresenceProvider.overrideWith((ref) => ref.watch(fakePresence)),
        projectAgentsProvider.overrideWith(
          (ref, path) async =>
              listings[path] ?? ProjectAgentListing(projectExists: false),
        ),
      ],
    );
    addTearDown(c.dispose);
    c.read(fakePresence.notifier).state = presence;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          home: const Scaffold(body: Center(child: OfficePresenceChip())),
          onGenerateRoute: (settings) {
            pushed?.add(settings);
            return MaterialPageRoute(
              settings: settings,
              builder: (_) => const Scaffold(body: Text('stanza')),
            );
          },
        ),
      ),
    );
    await settle(tester);
    return c;
  }

  testWidgets('in pace il chip non c\'è; con qualcuno al lavoro sì, col '
      'nome e lo stato a parole e col segno', (tester) async {
    final c = await pumpChip(tester);
    expect(chip, findsNothing);

    c.read(fakePresence.notifier).state = {sub('gameplay'): working()};
    await settle(tester);
    expect(chip, findsOneWidget);
    expect(
      find.descendant(of: chip, matching: find.text('Gameplay')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: chip, matching: find.text('al lavoro')),
      findsOneWidget,
    );
    expect(findTooltip('Apri la sua Scheda nell\'ufficio'), findsOneWidget);
    final semantics = tester.getSemantics(chip);
    expect(semantics.label, 'Gameplay al lavoro');
    expect(semantics.flagsCollection.isButton, isTrue);

    c.read(fakePresence.notifier).state = {
      sub('gameplay'): working(),
      sub('grafico'): waiting,
    };
    await settle(tester);
    expect(
      find.descendant(of: chip, matching: find.text('Grafico')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: chip, matching: find.text('ti aspetta')),
      findsOneWidget,
    );
  });

  testWidgets('le fasi e i passi non lo ricostruiscono; un passaggio si '
      'dice una volta, la prima lettura no', (tester) async {
    final heard = hearAnnouncements(tester);
    final c = await pumpChip(tester, presence: {sub('gameplay'): working()});
    expect(chip, findsOneWidget);
    expect(heard, isEmpty);
    RoomCounters.reset();
    const phases = ['legge', 'pensa', 'scrive', 'usa run'];
    for (var i = 0; i < 12; i++) {
      c.read(fakePresence.notifier).state = {
        sub('gameplay'): working(step: i + 1, phase: phases[i % 4]),
      };
      await tester.pump();
    }
    await settle(tester);
    expect(RoomCounters.officeChipBuilds, 0);
    expect(heard, isEmpty);

    c.read(fakePresence.notifier).state = {
      sub('gameplay'): working(step: 20),
      sub('grafico'): waiting,
    };
    await settle(tester);
    expect(RoomCounters.officeChipBuilds, 1);
    expect(heard, ['Grafico ti aspetta.']);
  });

  testWidgets('con un\'altra pagina sopra il chip tace: lì parla la '
      'pagina', (tester) async {
    final heard = hearAnnouncements(tester);
    final c = await pumpChip(tester, presence: {sub('gameplay'): working()});
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    nav.pushNamed('/altrove');
    await tester.pumpAndSettle();
    c.read(fakePresence.notifier).state = {sub('grafico'): waiting};
    await settle(tester);
    expect(heard, isEmpty);
  });

  testWidgets('il tocco apre la stanza con l\'agente come argomento', (
    tester,
  ) async {
    final pushed = <RouteSettings>[];
    await pumpChip(
      tester,
      presence: {sub('gameplay'): working(), sub('grafico'): waiting},
      pushed: pushed,
    );
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(pushed.single.name, AppRoutes.workspace3d);
    expect(pushed.single.arguments, sub('grafico'));
    expect(find.text('stanza'), findsOneWidget);
  });

  group('la stanza aperta su un agente', () {
    late ShellHandle shell;

    setUp(() {
      shell = ShellHandle(
        selectTab: (t, {settingsTab}) {},
        goHome: () {},
        route: () => null,
      );
      NavigationService().attachShell(shell);
    });
    tearDown(() => NavigationService().detachShell(shell));

    Future<ProviderContainer> pumpRoomFromChip(
      WidgetTester tester, {
      required List<SceneEntity> entities,
      required Map<AgentRef, AgentPresence> presence,
      bool roomAlreadyRead = false,
    }) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final q = memAgentQueue();
      final c = ProviderContainer(
        overrides: [
          ...dashboardShellOverrides(),
          extendedSettingsProvider.overrideWith(
            (ref) => FixedSettings(
              const ExtendedAppSettings(powerSaveEnabled: true),
            ),
          ),
          ambientLevelProvider.overrideWith((ref) => const Stream.empty()),
          workspaceStoreProvider.overrideWithValue(
            FakeWorkspaceStore(roomWith(entities)),
          ),
          workspaceRandomProvider.overrideWithValue(math.Random(7)),
          projectAgentsProvider.overrideWith(
            (ref, path) async =>
                listings[path] ?? ProjectAgentListing(projectExists: false),
          ),
          backgroundAgentQueueProvider.overrideWith((ref) => q),
          agentRunsProvider.overrideWithValue(const []),
          knowledgeGraphProvider.overrideWith(
            (ref) => KnowledgeGraphController(),
          ),
          officePresenceProvider.overrideWith((ref) => ref.watch(fakePresence)),
        ],
      );
      addTearDown(c.dispose);
      c.read(fakePresence.notifier).state = presence;
      final routes = AppRoutes.getRoutes();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            home: const Scaffold(body: Center(child: OfficePresenceChip())),
            routes: {AppRoutes.workspace3d: routes[AppRoutes.workspace3d]!},
          ),
        ),
      );
      await agentQueueRestored(q);
      if (roomAlreadyRead) {
        // La stanza è stata aperta prima: il provider è già letto, e la
        // prima notizia arriva dentro initState.
        c.listen(workspaceSceneProvider, (_, _) {});
        await tester.runAsync(
          () => c.read(workspaceSceneProvider.notifier).ready,
        );
      }
      await settle(tester);
      await tester.tap(chip);
      for (var i = 0; i < 10; i++) {
        await settle(tester);
      }
      await tester.pumpAndSettle();
      return c;
    }

    String status(WidgetTester tester) => tester
        .widget<Text>(find.byKey(const ValueKey('workspace3d.status')))
        .data!;

    testWidgets('con la sua postazione: la sua Scheda è aperta', (
      tester,
    ) async {
      await pumpRoomFromChip(
        tester,
        entities: [
          stationOf('postazione-gameplay', sub('gameplay')),
          stationOf(
            'postazione-grafico',
            sub('grafico'),
            pos: const Vec3(2.8, 0.9, -2.2),
          ),
        ],
        presence: {sub('grafico'): waiting},
      );
      expect(find.byType(Workspace3dScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('workspace3d.card')), findsOneWidget);
      expect(status(tester), contains('«Grafico»'));
    });

    testWidgets('con la stanza già letta: la Scheda si apre una volta, e '
        'una modifica dopo non la riapre', (tester) async {
      final c = await pumpRoomFromChip(
        tester,
        entities: [
          stationOf('postazione-gameplay', sub('gameplay')),
          stationOf(
            'postazione-grafico',
            sub('grafico'),
            pos: const Vec3(2.8, 0.9, -2.2),
          ),
        ],
        presence: {sub('grafico'): waiting},
        roomAlreadyRead: true,
      );
      expect(find.byKey(const ValueKey('workspace3d.card')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('workspace3d.card')), findsNothing);
      await tester.runAsync(
        () => c
            .read(workspaceSceneProvider.notifier)
            .applyUser(const RemoveEntity('postazione-gameplay')),
      );
      for (var i = 0; i < 4; i++) {
        await settle(tester);
      }
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('workspace3d.card')), findsNothing);
    });

    testWidgets('senza postazione: lo dice e resta all\'ingresso', (
      tester,
    ) async {
      await pumpRoomFromChip(
        tester,
        entities: [stationOf('postazione-gameplay', sub('gameplay'))],
        presence: {sub('grafico'): waiting},
      );
      expect(find.byKey(const ValueKey('workspace3d.card')), findsNothing);
      expect(
        status(tester),
        'Grafico non ha una postazione: mettila dal Catalogo, scheda '
        '«Postazioni».',
      );
      // La scheda che nomina c'è davvero, con quel nome.
      expect(CatalogTab.stations.label, 'Postazioni');
    });
  });

  testWidgets('nella testata della plancia, a 1000 px, senza overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = ProviderContainer(
      overrides: [
        ...dashboardShellOverrides(),
        officePresenceProvider.overrideWith((ref) => ref.watch(fakePresence)),
        projectAgentsProvider.overrideWith(
          (ref, path) async =>
              listings[path] ?? ProjectAgentListing(projectExists: false),
        ),
      ],
    );
    addTearDown(c.dispose);
    c.read(fakePresence.notifier).state = {
      sub('gameplay'): working(),
      sub('grafico'): waiting,
    };
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          home: Scaffold(
            body: DashboardTopBar(onOpenChats: () {}, onOpenAgents: () {}),
          ),
        ),
      ),
    );
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(chip, findsOneWidget);
    final bar = tester.getRect(find.byType(DashboardTopBar));
    final at = tester.getRect(chip);
    expect(at.right, lessThanOrEqualTo(bar.right));
    expect(at.bottom, lessThanOrEqualTo(bar.bottom));
  });
}
