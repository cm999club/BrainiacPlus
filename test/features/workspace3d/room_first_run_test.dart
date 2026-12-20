import 'dart:async';

import 'package:brainiac_plus/core/navigation/navigation_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/project_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent_listing.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/workspace3d/data/workspace_store.dart';
import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/providers/workspace_scene_provider.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_painter.dart';
import 'package:brainiac_plus/features/workspace3d/render/scene_painter.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/layers.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_ops.dart';
import 'package:brainiac_plus/features/workspace3d/screens/workspace3d_screen.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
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

const gameplay = ProjectAgent(
  id: 'gameplay',
  name: 'Gameplay',
  role: 'Scrive le regole del gioco',
);

SceneEntity stationOf(String id, AgentRef ref) => SceneEntity(
  id: id,
  name: id,
  components: [
    const Placement(pos: Vec3(0, 0.9, 2.5)),
    Workstation(agent: ref, body: BodySpec.forAgent(ref)),
  ],
);

final cube = SceneEntity(
  id: 'cubo',
  name: 'Cubo',
  components: [
    Placement(pos: Vec3(-2.5, 0.25, 2.5)),
    Shape(),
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

  var picks = 0;

  Future<ProviderContainer> pumpRoom(
    WidgetTester tester, {
    FakeWorkspaceStore? store,
    Size size = const Size(1280, 900),
    List<ProjectAgent> team = const [gameplay],
  }) async {
    picks = 0;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        ...dashboardShellOverrides(),
        extendedSettingsProvider.overrideWith(
          (ref) =>
              FixedSettings(const ExtendedAppSettings(powerSaveEnabled: true)),
        ),
        ambientLevelProvider.overrideWith((ref) => const Stream.empty()),
        workspaceStoreProvider.overrideWithValue(store ?? FakeWorkspaceStore()),
        workspaceModelPickerProvider.overrideWithValue(() async {
          picks++;
          return null;
        }),
        projectAgentsProvider.overrideWith(
          (ref, path) async => path == rete7
              ? ProjectAgentListing(projectExists: true, agents: team)
              : ProjectAgentListing(projectExists: true),
        ),
        knowledgeGraphProvider.overrideWith(
          (ref) => KnowledgeGraphController(),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Workspace3dScreen()),
      ),
    );
    await settle(tester);
    return container;
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    final finder = find.byKey(ValueKey(key));
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await settle(tester);
    await tester.pumpAndSettle();
  }

  String status(WidgetTester tester) => tester
      .widget<Text>(find.byKey(const ValueKey('workspace3d.status')))
      .data!;

  RoomPainter painter(WidgetTester tester) => tester
      .widgetList<CustomPaint>(find.byType(CustomPaint))
      .map((c) => c.painter)
      .whereType<RoomPainter>()
      .single;

  const welcome = ValueKey('workspace3d.welcome');

  testWidgets('la stanza vuota si presenta: «Il tuo ufficio», quattro modi '
      'di cominciare e il Core', (tester) async {
    // Alta abbastanza perché la card stia sotto il Core anche col carattere
    // dei test, largo: i pulsanti vanno a capo uno per riga.
    await pumpRoom(tester, size: const Size(1280, 1100));

    expect(find.byKey(welcome), findsOneWidget);
    expect(find.text('Il tuo ufficio'), findsOneWidget);
    expect(
      find.text(
        'Qui siedono gli agenti dei tuoi progetti: metti una postazione, '
        'toccala e affidale un compito. Puoi anche arredare la stanza.',
      ),
      findsOneWidget,
    );
    expect(find.text('Disponi l\'ufficio…'), findsOneWidget);
    expect(find.text('Metti una postazione…'), findsOneWidget);
    expect(find.text('Metti una forma…'), findsOneWidget);
    expect(find.text('Importa un modello .glb…'), findsOneWidget);
    expect(find.text('Tocca il Core per parlare con BrainiacPlus'), findsOne);

    // Sotto il Core, non sopra.
    final core = tester.getRect(find.byKey(const ValueKey('workspace3d.core')));
    final card = tester.getRect(find.byKey(welcome));
    expect(card.top, greaterThan(core.center.dy));
  });

  testWidgets('«Metti una postazione…» → un agente: la postazione c\'è e '
      'si apre la sua Scheda (non la barra); Ctrl+Z riporta la card', (
    tester,
  ) async {
    final c = await pumpRoom(tester);

    await tapKey(tester, 'workspace3d.welcome.station');
    expect(find.text('Nuova postazione'), findsOneWidget);
    expect(find.text('Un agente per scrivania.'), findsOneWidget);
    await tapKey(tester, 'workspace3d.stations.project.$rete7');
    await tapKey(tester, 'workspace3d.station.project:gameplay@$rete7');

    final placed = c.read(workspaceSceneProvider).drawable.single;
    expect(placed.get<Workstation>()!.agent, sub('gameplay'));
    expect(
      find.byKey(ValueKey('workspace3d.card.${placed.id}')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('workspace3d.editbar')), findsNothing);
    expect(find.byKey(welcome), findsNothing);
    expect(
      status(tester),
      'Postazione di «Gameplay» messa: affidale un compito qui, o «Sposta» '
      'per metterla altrove.',
    );

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
    await tester.pumpAndSettle();

    expect(c.read(workspaceSceneProvider).drawable, isEmpty);
    expect(find.byKey(welcome), findsOneWidget);
    expect(find.byKey(ValueKey('workspace3d.card.${placed.id}')), findsNothing);
  });

  testWidgets('dal Catalogo una postazione apre la Scheda, e il '
      'Catalogo comincia dalle Postazioni', (tester) async {
    final c = await pumpRoom(tester);
    await tapKey(tester, 'workspace3d.catalog');
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(const ValueKey('workspace3d.catalog.tab.stations')),
          )
          .selected,
      isTrue,
    );
    await tapKey(tester, 'workspace3d.stations.project.$rete7');
    await tapKey(tester, 'workspace3d.station.project:gameplay@$rete7');
    final placed = c.read(workspaceSceneProvider).drawable.single;
    expect(
      find.byKey(ValueKey('workspace3d.card.${placed.id}')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('workspace3d.editbar')), findsNothing);
  });

  testWidgets('(b) «Metti una forma…» apre il Catalogo su Forme; il '
      'Catalogo ricorda l\'ultima scheda; «Importa» il file', (tester) async {
    await pumpRoom(tester, size: const Size(1000, 700));
    bool on(String tab) => tester
        .widget<ChoiceChip>(
          find.byKey(ValueKey('workspace3d.catalog.tab.$tab')),
        )
        .selected;
    await tapKey(tester, 'workspace3d.welcome.shape');
    expect(on('shapes'), isTrue);
    // Le cinque tessere in vista senza scorrere, con quanti progetti ci
    // siano.
    final panel = tester.getRect(
      find.byKey(const ValueKey('workspace3d.panel')),
    );
    for (final s in ['cubo', 'colonna', 'sfera', 'anello', 'tappeto']) {
      final row = find.byKey(ValueKey('workspace3d.catalog.$s'));
      expect(row, findsOneWidget, reason: s);
      expect(panel.contains(tester.getRect(row).bottomCenter), isTrue);
    }
    // Chiuso su Modelli, si riapre su Modelli.
    await tapKey(tester, 'workspace3d.catalog.tab.models');
    await tester.tap(findTooltip('Chiudi (Esc)'));
    await tester.pumpAndSettle();
    await tapKey(tester, 'workspace3d.catalog');
    expect(on('models'), isTrue);
    await tester.tap(findTooltip('Chiudi (Esc)'));
    await tester.pumpAndSettle();

    await tapKey(tester, 'workspace3d.welcome.import');
    expect(picks, 1);
  });

  testWidgets('la card misurata sta tutta sopra il fondo della stanza, '
      'anche quando va a capo', (tester) async {
    await pumpRoom(tester, size: const Size(1000, 700));
    final card = tester.getRect(find.byKey(welcome));
    final footer = tester.getRect(
      find.byKey(const ValueKey('workspace3d.home')),
    );
    expect(card.bottom, lessThanOrEqualTo(footer.top));
    for (final k in ['arrange', 'station', 'shape', 'import']) {
      final b = tester.getRect(find.byKey(ValueKey('workspace3d.welcome.$k')));
      expect(b.bottom, lessThanOrEqualTo(700), reason: k);
    }
  });

  testWidgets('un tocco o un trascinamento sulla card non sono della '
      'stanza: la camera resta, niente si sceglie', (tester) async {
    final c = await pumpRoom(tester);
    final before = painter(tester).camera;
    final card = tester.getRect(find.byKey(welcome));

    // Fra i pulsanti: il bordo interno della card.
    await tester.tapAt(card.topLeft + const Offset(6, 6));
    await tester.dragFrom(
      card.bottomLeft + const Offset(6, -6),
      const Offset(-120, 0),
    );
    final mouse = TestPointer(1, PointerDeviceKind.mouse)
      ..hover(card.topLeft + const Offset(6, 6));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, 200)));
    await settle(tester);

    expect(painter(tester).camera, before);
    expect(find.byKey(const ValueKey('workspace3d.editbar')), findsNothing);
    expect(c.read(workspaceSceneProvider).drawable, isEmpty);
  });

  testWidgets('con un oggetto, in caricamento o in sola lettura la card '
      'non c\'è', (tester) async {
    await pumpRoom(tester, store: FakeWorkspaceStore(roomWith([cube])));
    expect(find.byKey(welcome), findsNothing);

    final gate = Completer<WorkspaceLoad>();
    await pumpRoom(tester, store: _GatedLoad(gate.future));
    expect(find.byKey(welcome), findsNothing);
    gate.complete(WorkspaceLoad(WorkspaceState.empty));
    await settle(tester);
    expect(find.byKey(welcome), findsOneWidget);

    await pumpRoom(
      tester,
      store: FakeWorkspaceStore(
        WorkspaceLoad(
          WorkspaceState.empty,
          readOnlyReason: ReadOnlyReason.newerSchema,
        ),
      ),
    );
    expect(find.byKey(welcome), findsNothing);
  });

  testWidgets('per Orca la card viene prima della stanza', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpRoom(tester);
    final order = <String>[];
    // L'ordine in cui Orca li legge: quello dei figli già ordinati.
    final root = tester.getSemantics(find.byType(Workspace3dScreen));
    void walkOrdered(SemanticsNode n) {
      if (n.label.isNotEmpty) order.add(n.label);
      for (final c in n.debugListChildrenInOrder(
        DebugSemanticsDumpOrder.traversalOrder,
      )) {
        walkOrdered(c);
      }
    }

    walkOrdered(root);
    final card = order.indexWhere((l) => l.contains('Il tuo ufficio'));
    final room = order.indexWhere((l) => l.startsWith('Stanza 3D'));
    expect(card, isNonNegative);
    expect(room, isNonNegative);
    expect(card, lessThan(room));
    handle.dispose();
  });

  group('Elenco', () {
    testWidgets('vuoto: «Apri il Catalogo» apre il Catalogo', (tester) async {
      await pumpRoom(tester);
      await tapKey(tester, 'workspace3d.list');
      await tapKey(tester, 'workspace3d.list.catalog');
      expect(
        find.byKey(const ValueKey('workspace3d.catalog.tab.stations')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('workspace3d.panel')),
          matching: find.text('Catalogo'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('toccare un agente seduto apre la Scheda; «Sposta» lo '
        'sceglie per spostarlo', (tester) async {
      await pumpRoom(
        tester,
        store: FakeWorkspaceStore(
          roomWith([stationOf('postazione', sub('gameplay'))]),
        ),
      );
      await tapKey(tester, 'workspace3d.list');
      expect(find.text('Elenco: agenti e oggetti'), findsOneWidget);
      expect(findTooltip('Sposta la postazione di Gameplay'), findsOne);
      // In coda alla riga, «Scheda» a parole e «Sposta» come icona.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('workspace3d.list.card.postazione')),
          matching: find.text('Scheda'),
        ),
        findsOneWidget,
      );
      await tapKey(tester, 'workspace3d.list.card.postazione');
      expect(
        find.byKey(const ValueKey('workspace3d.card.postazione')),
        findsOneWidget,
      );
      await tapKey(tester, 'workspace3d.list');
      await tapKey(tester, 'workspace3d.list.postazione');
      expect(
        find.byKey(const ValueKey('workspace3d.card.postazione')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('workspace3d.editbar')), findsNothing);

      await tapKey(tester, 'workspace3d.list');
      await tapKey(tester, 'workspace3d.list.move.postazione');
      expect(
        find.byKey(const ValueKey('workspace3d.card.postazione')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('workspace3d.editbar')), findsOneWidget);
    });
  });

  testWidgets('la barra di una postazione seduta ha «Scheda»; quella di '
      'un cubo no', (tester) async {
    await pumpRoom(
      tester,
      store: FakeWorkspaceStore(
        roomWith([stationOf('postazione', sub('gameplay')), cube]),
      ),
    );
    await tapKey(tester, 'workspace3d.list');
    await tapKey(tester, 'workspace3d.list.cubo');
    expect(find.byKey(const ValueKey('workspace3d.edit.card')), findsNothing);

    await tapKey(tester, 'workspace3d.list');
    await tapKey(tester, 'workspace3d.list.move.postazione');
    expect(find.byKey(const ValueKey('workspace3d.edit.card')), findsOneWidget);
    await tapKey(tester, 'workspace3d.edit.card');
    expect(
      find.byKey(const ValueKey('workspace3d.card.postazione')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('workspace3d.editbar')), findsNothing);
  });

  group('«Disponi l\'ufficio…»', () {
    const team = [
      ProjectAgent(id: 'gameplay', name: 'Gameplay', role: 'Regole'),
      ProjectAgent(id: 'grafica', name: 'Grafica', role: 'Disegni'),
      ProjectAgent(id: 'suono', name: 'Suono', role: 'Musica'),
    ];

    int stations(ProviderContainer c) => c
        .read(workspaceSceneProvider)
        .scene
        .entities
        .values
        .where((e) => e.get<Workstation>() != null)
        .length;

    testWidgets('dalla card: un progetto di 3 sottoagenti → «Mettere 4 '
        'postazioni», in fantasma finché non si tocca «Metti le '
        'postazioni»; Ctrl+Z le toglie tutte', (tester) async {
      final store = FakeWorkspaceStore();
      final c = await pumpRoom(tester, store: store, team: team);

      await tapKey(tester, 'workspace3d.welcome.arrange');
      await tapKey(tester, 'workspace3d.arrange.project.$rete7');

      expect(find.byKey(const ValueKey('workspace3d.arrange')), findsOneWidget);
      expect(find.text('Mettere 4 postazioni per «rete7»?'), findsOneWidget);
      // Nella stanza ancora niente: le postazioni sono fantasmi.
      expect(stations(c), 0);
      expect(store.saved, isEmpty);
      expect(store.logged, isEmpty);
      expect(find.byKey(const ValueKey('workspace3d.welcome')), findsNothing);
      final far = tester.widget<CustomPaint>(
        find.byKey(const ValueKey('workspace3d.far')),
      );
      final input = (far.painter! as ScenePainter).input();
      expect(input.ghosts, hasLength(4));
      expect(
        input.entities.where((e) => input.ghosts.contains(e.id)),
        hasLength(4),
      );

      await tapKey(tester, 'workspace3d.arrange.confirm');
      expect(stations(c), 4);
      expect(store.saved, hasLength(1));
      expect(store.saved.single.user.ops.single, isA<GroupOp>());
      expect(find.byKey(const ValueKey('workspace3d.arrange')), findsNothing);
      expect(
        status(tester),
        'Messe 4 postazioni per «rete7»: Ctrl+Z le toglie tutte.',
      );
      // Il generalista e i tre sottoagenti, una postazione ciascuno.
      final agents = {
        for (final e in c.read(workspaceSceneProvider).scene.entities.values)
          if (e.get<Workstation>() case final w?) w.agent,
      };
      expect(agents, {
        const AgentRef(kind: AgentRefKind.generalist, projectPath: rete7),
        sub('gameplay'),
        sub('grafica'),
        sub('suono'),
      });

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(tester);
      await tester.pumpAndSettle();
      expect(stations(c), 0);
    });

    testWidgets('(c) dal Catalogo, «Tutta la squadra» di un progetto: la '
        'barra senza il selettore dei progetti; «Annulla»: niente nel '
        'registro; chi ha già una postazione resta fuori, e la barra lo '
        'dice', (tester) async {
      final store = FakeWorkspaceStore(
        roomWith([
          SceneEntity(
            id: 'postazione',
            name: 'postazione',
            components: [
              const Placement(pos: Vec3(-2.5, 0.9, 2.5)),
              Workstation(
                agent: sub('suono'),
                body: BodySpec.forAgent(sub('suono')),
              ),
            ],
          ),
        ]),
      );
      final c = await pumpRoom(tester, store: store, team: team);
      await tapKey(tester, 'workspace3d.catalog');
      await tapKey(tester, 'workspace3d.stations.project.$rete7');
      // Il generalista, Gameplay e Grafica: Suono è già seduto.
      expect(find.text('3 postazioni: prima le vedi, poi confermi'), findsOne);
      await tapKey(tester, 'workspace3d.catalog.arrange.$rete7');
      // Nessun secondo dialogo: la barra dell'anteprima, subito.
      expect(find.byKey(const ValueKey('workspace3d.panel')), findsNothing);
      expect(find.text('Mettere 3 postazioni per «rete7»?'), findsOneWidget);
      expect(
        find.text('Restano fuori: 1 ha già una postazione.'),
        findsOneWidget,
      );
      await tapKey(tester, 'workspace3d.arrange.cancel');
      expect(find.byKey(const ValueKey('workspace3d.arrange')), findsNothing);
      expect(store.saved, isEmpty);
      expect(store.logged, isEmpty);
      expect(stations(c), 1);
      expect(status(tester), 'Niente messo: l\'ufficio resta com\'era.');
    });
  });
}

/// Una lettura che finisce quando il test lo dice.
class _GatedLoad extends FakeWorkspaceStore {
  final Future<WorkspaceLoad> gate;

  _GatedLoad(this.gate);

  @override
  Future<WorkspaceLoad> load() => gate;
}
