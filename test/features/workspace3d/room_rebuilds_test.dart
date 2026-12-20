// Quanto lavora la stanza 3D per un livello della voce, un passo di
// camera, il Core che respira, un trascinamento e una stanza ferma: si
// contano le ricostruzioni e i paint (`RoomCounters`, `JarvisCore`), non i
// millisecondi. Piano «giro dei concorrenti», task 2.
//
// Prima di questo task (af85b0a4, misurato con questi stessi test):
// (1) un livello audio → 1 ricostruzione dello schermo;
// (2) un passo di camera → 1 ricostruzione, 6 targhette ricostruite,
//     2 paint degli oggetti, 1 della stanza;
// (3) 60 fotogrammi da 16 ms col Core visibile → 60 paint del Core;
// (4) un trascinamento con 5 eventi nella cella del cubo → 1 forma rifatta
//     e 1 controllo del validatore (dentro build);
// (5) stanza ferma per 5 s → 0 paint.
import 'dart:async';

import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/interaction_broker_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/project_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent_listing.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_core.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/workspace3d/data/workspace_store.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/office/workstation_parts.dart'
    show kWorkstationSize;
import 'package:brainiac_plus/features/workspace3d/providers/office_presence_provider.dart';
import 'package:brainiac_plus/features/workspace3d/providers/workspace_scene_provider.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_camera.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_counters.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_painter.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_views.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/layers.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_ops.dart';
import 'package:brainiac_plus/features/workspace3d/screens/workspace3d_screen.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../dashboard/dashboard_fakes.dart';
import 'fake_workspace_store.dart';

const _project = '/home/me/progetti/atlante';

AgentRef _ref(String id) =>
    AgentRef(kind: AgentRefKind.project, projectPath: _project, agentId: id);

SceneEntity _seat(String id, double x, double z, double rotY, AgentRef a) =>
    SceneEntity(
      id: id,
      name: id,
      components: [
        Placement(pos: Vec3(x, 0.9, z), rotY: rotY),
        Workstation(agent: a, body: BodySpec.forAgent(a)),
      ],
    );

/// Il cubo da trascinare: lontano dal Core e dalle postazioni.
const _cubePlace = Placement(pos: Vec3(-2.0, 0.25, 0));

/// L'ufficio affollato della PNG (sei postazioni), più un cubo.
WorkspaceLoad _crowded() {
  var s = WorkspaceState.empty;
  for (final e in [
    _seat('postazione-revisore', -2.8, -2.2, 0.6, _ref('revisore')),
    _seat('postazione-grafico', 0, -3.0, 0, _ref('grafico')),
    _seat('postazione-tester', 2.8, -2.2, -0.6, _ref('tester')),
    _seat('postazione-scrittore', -3.0, 1.6, 1.2, _ref('scrittore')),
    _seat(
      'generalista-atlante',
      3.0,
      1.6,
      -1.2,
      const AgentRef(kind: AgentRefKind.generalist, projectPath: _project),
    ),
    _seat(
      'generalista-rete7',
      0,
      3.0,
      3.14159,
      const AgentRef(
        kind: AgentRefKind.generalist,
        projectPath: '/home/me/progetti/rete7',
      ),
    ),
    SceneEntity(
      id: 'cubo',
      name: 'Cubo',
      components: [
        _cubePlace,
        const Shape(),
        const Finish(token: HudToken.violet),
      ],
    ),
  ]) {
    s = s.withUserOp(AddEntity(e));
  }
  return WorkspaceLoad(s);
}

const _crew = [
  ProjectAgent(id: 'grafico', name: 'Grafico', role: 'Disegna'),
  ProjectAgent(id: 'revisore', name: 'Revisore', role: 'Rilegge'),
  ProjectAgent(id: 'tester', name: 'Tester', role: 'Prova'),
  ProjectAgent(id: 'scrittore', name: 'Scrittore', role: 'Scrive'),
];

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// La stanza affollata con l'ascolto ambientale finto ([levels]) e il
  /// risparmio spento: il Core respira.
  Future<void> pumpCrowded(
    WidgetTester tester,
    StreamController<double> levels,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        ...dashboardShellOverrides(),
        extendedSettingsProvider.overrideWith(
          (ref) => FixedSettings(const ExtendedAppSettings()),
        ),
        ambientLevelProvider.overrideWith((ref) => levels.stream),
        workspaceStoreProvider.overrideWithValue(
          FakeWorkspaceStore(_crowded()),
        ),
        projectAgentsProvider.overrideWith(
          (ref, path) async => path == _project
              ? ProjectAgentListing(projectExists: true, agents: _crew)
              : ProjectAgentListing(projectExists: true),
        ),
        knowledgeGraphProvider.overrideWith(
          (ref) => KnowledgeGraphController(),
        ),
        pendingForChatProvider.overrideWithValue(const []),
        officePresenceProvider.overrideWithValue(const {}),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Workspace3dScreen()),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(find.byKey(const ValueKey('workspace3d.tag.cubo')), findsNothing);
    expect(
      find.byKey(const ValueKey('workspace3d.tag.postazione-grafico')),
      findsOneWidget,
    );
  }

  /// Smonta la stanza: niente orologi del Core lasciati accesi.
  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  Finder roomPaint() => find.byWidgetPredicate(
    (w) => w is CustomPaint && w.painter is RoomPainter,
  );

  OrbitCamera cameraOf(WidgetTester tester) =>
      (tester.widget<CustomPaint>(roomPaint()).painter! as RoomPainter).camera;

  testWidgets('un livello della voce ricostruisce solo il Core', (
    tester,
  ) async {
    final levels = StreamController<double>.broadcast();
    addTearDown(levels.close);
    await pumpCrowded(tester, levels);
    RoomCounters.reset();

    levels.add(0.6);
    await tester.pump();
    await tester.pump();
    expect(RoomCounters.screenBuilds, 0);
    expect(tester.widget<JarvisCore>(find.byType(JarvisCore)).level, 0.6);

    // L'ascolto acceso per 3 s, 50 livelli al secondo.
    for (var i = 0; i < 150; i++) {
      levels.add((i % 10) / 10);
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(RoomCounters.screenBuilds, 0);
    await unmount(tester);
  });

  testWidgets('un passo di camera ridipinge la stanza e gli oggetti, non '
      'ricostruisce lo schermo né le targhette, e le targhette seguono', (
    tester,
  ) async {
    final levels = StreamController<double>.broadcast();
    addTearDown(levels.close);
    await pumpCrowded(tester, levels);
    RoomCounters.reset();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();

    expect(RoomCounters.screenBuilds, 0);
    expect(RoomCounters.tagBuilds, 0);
    expect(RoomCounters.scenePaints, 2);
    expect(RoomCounters.roomPaints, 1);

    // Le targhette stanno sopra la testa, con la camera nuova.
    final camera = cameraOf(tester);
    expect(camera.yaw, greaterThan(0));
    final room = tester.getRect(roomPaint());
    for (final (id, x, z) in [
      ('postazione-grafico', 0.0, -3.0),
      ('postazione-tester', 2.8, -2.2),
    ]) {
      final at = camera.project(
        Vec3(x, 0.9 + kWorkstationSize.y / 2 + 0.15, z),
        room.width,
        room.height,
      )!;
      final tag = tester.getRect(find.byKey(ValueKey('workspace3d.tag.$id')));
      expect(tag.bottomCenter.dx - room.left, closeTo(at.x, 0.5), reason: id);
      expect(tag.bottomCenter.dy - room.top, closeTo(at.y, 0.5), reason: id);
    }

    // Tre frecce nello stesso fotogramma: un cambio solo.
    RoomCounters.reset();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(RoomCounters.roomPaints, 1);
    expect(RoomCounters.scenePaints, 2);
    expect(cameraOf(tester).yaw, closeTo(camera.yaw + 3 * 0.08, 1e-9));
    await unmount(tester);
  });

  testWidgets('nella stanza il Core respira a 30 fotogrammi al secondo', (
    tester,
  ) async {
    final levels = StreamController<double>.broadcast();
    addTearDown(levels.close);
    await pumpCrowded(tester, levels);
    final before = JarvisCore.debugPaints;

    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final painted = JarvisCore.debugPaints - before;
    expect(painted, lessThanOrEqualTo(31));
    expect(painted, greaterThan(20), reason: 'il Core respira ancora');
    await unmount(tester);
  });

  testWidgets('trascinare nella stessa cella non rifà la forma e controlla '
      'una volta', (tester) async {
    final levels = StreamController<double>.broadcast();
    addTearDown(levels.close);
    await pumpCrowded(tester, levels);
    final room = tester.getRect(roomPaint());
    final at = OrbitCamera.home.project(
      _cubePlace.pos,
      room.width,
      room.height,
    )!;
    final cube = room.topLeft + Offset(at.x, at.y);
    await tester.tapAt(cube);
    await tester.pump(const Duration(milliseconds: 40));
    expect(find.text('Cubo'), findsWidgets, reason: 'la barra del cubo');
    RoomCounters.reset();

    final gesture = await tester.startGesture(
      cube,
      kind: PointerDeviceKind.mouse,
    );
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(const Offset(1, 0));
      await tester.pump();
    }
    expect(RoomCounters.shapeTris, 0);
    expect(RoomCounters.checks, 1);

    // In una cella nuova: una forma e un controllo, poi niente finché si
    // resta lì, nemmeno con la voce che arriva intanto.
    // Al centro della cella mezzo metro più indietro.
    final back = OrbitCamera.home.project(
      _cubePlace.pos + const Vec3(0, 0, -0.5),
      room.width,
      room.height,
    )!;
    await gesture.moveTo(room.topLeft + Offset(back.x, back.y));
    await tester.pump();
    expect(RoomCounters.shapeTris, 1);
    expect(RoomCounters.checks, 2);
    RoomCounters.reset();
    for (var i = 0; i < 5; i++) {
      levels.add(i / 5);
      await gesture.moveBy(Offset(0, i.isEven ? -1 : 1));
      await tester.pump();
    }
    expect(RoomCounters.shapeTris, 0);
    expect(RoomCounters.checks, 0);
    expect(RoomCounters.screenBuilds, 0);
    expect(find.byKey(const ValueKey('workspace3d.selection')), findsOneWidget);
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 100));
    await unmount(tester);
  });

  // Task 8 (O2-follow): il volo verso una vista salvata passa dalla camera
  // come un trascinamento, mai da setState; finito, la stanza sta ferma.
  testWidgets('il volo verso una vista non ricostruisce lo schermo; finito, '
      'la stanza ferma non si ridipinge', (tester) async {
    final levels = StreamController<double>.broadcast();
    addTearDown(levels.close);
    await pumpCrowded(tester, levels);

    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    // L'annuncio «Vista: dall'alto.» ricostruisce una volta, al tasto.
    await tester.pump();
    RoomCounters.reset();
    final poses = <OrbitCamera>{};
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      poses.add(cameraOf(tester));
    }
    expect(RoomCounters.screenBuilds, 0);
    expect(RoomCounters.tagBuilds, 0);
    expect(poses.length, greaterThan(10), reason: 'vola, non salta');
    expect(cameraOf(tester), viewCamera(RoomView.overhead));
    expect(RoomCounters.roomPaints, greaterThan(10));

    // Dopo la navigazione leggera e l'esito che sparisce: niente più paint.
    await tester.pump(const Duration(seconds: 7));
    RoomCounters.reset();
    for (var i = 0; i < 50; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(RoomCounters.scenePaints + RoomCounters.roomPaints, 0);
    await unmount(tester);
  });

  testWidgets('una stanza ferma non si ridipinge', (tester) async {
    final levels = StreamController<double>.broadcast();
    addTearDown(levels.close);
    await pumpCrowded(tester, levels);
    RoomCounters.reset();

    for (var i = 0; i < 50; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(RoomCounters.scenePaints + RoomCounters.roomPaints, 0);
    await unmount(tester);
  });
}
