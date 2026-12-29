import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:brainiac_plus/core/navigation/navigation_service.dart';
import 'package:brainiac_plus/core/providers/inference_activity_provider.dart';
import 'package:brainiac_plus/core/services/inference_activity.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/workspace3d/guide/room_guide.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/interaction_broker_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/project_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent_listing.dart';
import 'package:brainiac_plus/features/voice/voice_actions.dart';
import 'package:brainiac_plus/features/voice/voice_router.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/office/office_voice.dart';
import 'package:brainiac_plus/features/dashboard/controllers/chat_overlay_request_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_core.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/workspace3d/data/rooms_index.dart';
import 'package:brainiac_plus/features/workspace3d/providers/rooms_provider.dart';
import 'package:brainiac_plus/features/workspace3d/providers/workspace_scene_provider.dart';
import 'package:brainiac_plus/features/workspace3d/providers/room_look_provider.dart';
import 'package:brainiac_plus/features/workspace3d/providers/room_quality_provider.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_camera.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_counters.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_look.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_quality.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_painter.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_views.dart';
import 'package:brainiac_plus/features/workspace3d/render/scene_painter.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/editing.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/layers.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_ops.dart';
import 'package:brainiac_plus/features/workspace3d/scene/base_room.dart';
import 'package:brainiac_plus/features/workspace3d/scene/wall_panels.dart';
import 'package:brainiac_plus/features/workspace3d/widgets/wall_panels_layer.dart';
import 'package:brainiac_plus/features/workspace3d/screens/workspace3d_screen.dart';
import 'package:brainiac_plus/features/workspace3d/widgets/room_dialog.dart'
    show RoomMenuButton;
import 'package:brainiac_plus/features/workspace3d/agent/room_proposal.dart';
import 'package:brainiac_plus/features/workspace3d/assets/asset_info.dart';
import 'package:brainiac_plus/features/workspace3d/data/personal_catalog.dart';
import 'package:brainiac_plus/features/workspace3d/data/share_file.dart';
import 'package:brainiac_plus/features/workspace3d/data/workspace_store.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/features/workspace3d/widgets/rooms_overview.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../dashboard/dashboard_fakes.dart';
import 'assets/glb_fixtures.dart';
import 'fake_live_metrics.dart';
import 'fake_workspace_store.dart';

import '../../support/find_tooltip.dart';

void main() {
  late ShellHandle shell;
  final shellCalls = <String>[];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    shellCalls.clear();
    shell = ShellHandle(
      selectTab: (t, {settingsTab}) => shellCalls.add('tab:$t'),
      goHome: () => shellCalls.add('home'),
      route: () => null,
    );
    NavigationService().attachShell(shell);
  });
  tearDown(() => NavigationService().detachShell(shell));

  /// Abbastanza larga perché le azioni stiano per intero accanto all'Isola
  /// («1 avviso», «Qualità: Piena») e la barra dell'oggetto in una riga sola,
  /// sotto i cubi che si toccano.
  const roomy = Size(1600, 1040);

  Future<ProviderContainer> pumpRoom(
    WidgetTester tester, {
    FakeWorkspaceStore? store,
    Future<PickedModel?> Function()? picker,
    List<Override> extra = const [],
    bool powerSave = true,
    Size window = const Size(1280, 800),
  }) async {
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final container = ProviderContainer(
      overrides: [
        ...dashboardShellOverrides(),
        // A risparmio: il Core non respira, e il test non aspetta un
        // ticker infinito.
        extendedSettingsProvider.overrideWith(
          (ref) =>
              FixedSettings(ExtendedAppSettings(powerSaveEnabled: powerSave)),
        ),
        ambientLevelProvider.overrideWith((ref) => const Stream.empty()),
        workspaceStoreProvider.overrideWithValue(store ?? FakeWorkspaceStore()),
        if (picker != null)
          workspaceModelPickerProvider.overrideWithValue(picker),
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
    await tester.pump();
    return container;
  }

  RoomPainter painter(WidgetTester tester) => tester
      .widgetList<CustomPaint>(find.byType(CustomPaint))
      .map((c) => c.painter)
      .whereType<RoomPainter>()
      .single;

  testWidgets('la stanza si apre col Core al centro', (tester) async {
    await pumpRoom(tester);

    expect(find.text('Workspace V.3D'), findsOneWidget);
    expect(find.byType(JarvisCore), findsOneWidget);
    expect(painter(tester).camera, OrbitCamera.home);

    // Il Core sta dove la camera proietta il centro della stanza.
    final room = tester.getRect(
      find
          .descendant(
            of: find.byType(Stack),
            matching: find.byType(CustomPaint),
          )
          .first,
    );
    final core = tester.getCenter(
      find.byKey(const ValueKey('workspace3d.core')),
    );
    final expected = OrbitCamera.home.project(
      RoomShell.core,
      room.width,
      room.height,
    )!;
    expect(core.dx - room.left, closeTo(expected.x, 0.5));
    expect(core.dy - room.top, closeTo(expected.y, 0.5));
  });

  testWidgets('per Orca il Core è un bottone a sé, col suo nome e il suo '
      'tocco: non fuso con la stanza né con le scritte della sfera', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpRoom(tester);

    final core = tester.getSemantics(
      find.byKey(const ValueKey('workspace3d.core')),
    );
    expect(
      core,
      matchesSemantics(
        isButton: true,
        hasTapAction: true,
        label: 'Apri la conversazione a tutto schermo con BrainiacPlus',
      ),
    );
    final room = tester.getSemantics(find.byType(CustomPaint).first);
    expect(room.id, isNot(core.id));
    handle.dispose();
  });

  testWidgets('le frecce girano la camera, Home la riporta', (tester) async {
    await pumpRoom(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    final moved = painter(tester).camera;
    expect(moved.yaw, greaterThan(0));
    expect(moved.pitch, greaterThan(OrbitCamera.home.pitch));

    await tester.sendKeyEvent(LogicalKeyboardKey.minus);
    await tester.pump();
    expect(painter(tester).camera.distance, greaterThan(moved.distance));

    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pump();
    expect(painter(tester).camera, OrbitCamera.home);
  });

  testWidgets('trascinare gira la stanza; «Ingresso» la rimette', (
    tester,
  ) async {
    await pumpRoom(tester);

    await tester.dragFrom(const Offset(200, 400), const Offset(-100, 0));
    await tester.pump();
    expect(painter(tester).camera.yaw, greaterThan(0));

    await tester.tap(find.byKey(const ValueKey('workspace3d.home')));
    await tester.pump();
    expect(painter(tester).camera, OrbitCamera.home);
  });

  testWidgets('toccare il Core torna alla plancia e apre la conversazione', (
    tester,
  ) async {
    final container = await pumpRoom(tester);
    final before = container.read(chatOverlayRequestProvider);

    await tester.tap(find.byKey(const ValueKey('workspace3d.core')));
    await tester.pump();

    expect(shellCalls, contains('home'));
    expect(container.read(chatOverlayRequestProvider), before + 1);
  });

  WorkspaceLoad roomWith(List<SceneEntity> entities) {
    var state = WorkspaceState.empty;
    for (final e in entities) {
      state = state.withUserOp(AddEntity(e));
    }
    return WorkspaceLoad(state);
  }

  SceneEntity cube(String id, Vec3 pos, {String name = ''}) => SceneEntity(
    id: id,
    name: name,
    components: [
      Placement(pos: pos),
      const Shape(),
    ],
  );

  Placement placeOf(ProviderContainer c, String id) =>
      c.read(workspaceSceneProvider).scene.entities[id]!.get<Placement>()!;

  Future<void> settle(WidgetTester tester) async {
    // Le modifiche passano da Future (validazione, salvataggio finto).
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  testWidgets('dal Catalogo: un cubo entra, scelto, con la sua barra', (
    tester,
  ) async {
    final store = FakeWorkspaceStore();
    final c = await pumpRoom(tester, store: store);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('workspace3d.catalog')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('workspace3d.catalog.tab.shapes')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('workspace3d.catalog.cubo')));
    await settle(tester);
    await tester.pumpAndSettle();

    final view = c.read(workspaceSceneProvider);
    expect(view.drawable.single.id, 'cubo');
    expect(find.byKey(const ValueKey('workspace3d.editbar')), findsOneWidget);
    expect(find.byKey(const ValueKey('workspace3d.selection')), findsOneWidget);
    expect(find.text('«Cubo» è nella stanza.'), findsOneWidget);
    expect(store.saved, hasLength(1));
  });

  testWidgets('dal Catalogo: un pannello va sulla parete di fondo, vivo, e '
      'ruotarlo lo porta sulla parete accanto', (tester) async {
    final store = FakeWorkspaceStore();
    final c = await pumpRoom(tester, store: store);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('workspace3d.catalog')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('workspace3d.catalog.tab.shapes')),
    );
    await tester.pumpAndSettle();
    final row = find.byKey(
      const ValueKey('workspace3d.catalog.panel.autonomy'),
    );
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await settle(tester);
    await tester.pumpAndSettle();

    const id = 'pannello-autonomy';
    expect(c.read(workspaceSceneProvider).drawable.single.id, id);
    // Appoggiato alla parete di fondo, a guardare dentro la stanza.
    final born = placeOf(c, id);
    expect(wallOfRot(born.rotY), Wall.back);
    expect(born.pos.z, closeTo(-kRoomHalf + kPanelDepth / 2 + kPanelGap, 1e-9));
    // Disegnato dallo strato dei pannelli, col widget della plancia dentro.
    expect(find.byKey(const ValueKey('workspace3d.panel.$id')), findsOneWidget);
    expect(
      tester.widget<PanelFace>(find.byType(PanelFace)).tileType,
      'autonomy',
    );
    expect(find.byKey(const ValueKey('workspace3d.editbar')), findsOneWidget);

    // «Ruota» non lo gira su se stesso: cambia parete.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await settle(tester);
    final turned = placeOf(c, id);
    expect(wallOfRot(turned.rotY), isNot(Wall.back));
    expect(
      turned.pos.x.abs(),
      closeTo(kRoomHalf - kPanelDepth / 2 - kPanelGap, 1e-9),
    );
    // Su e giù resta appoggiato alla sua parete.
    await tester.tap(find.byKey(const ValueKey('workspace3d.edit.left')));
    await settle(tester);
    expect(placeOf(c, id).pos.x, turned.pos.x);
    expect(placeOf(c, id).pos.z, isNot(turned.pos.z));
  });

  testWidgets('una proposta dell\'agente: «Proposte» la mostra, «Accetta» '
      'la mette nella stanza, spenta sparisce, tolta non c\'è più', (
    tester,
  ) async {
    final store = FakeWorkspaceStore();
    const sphere = (id: 'lampada');
    store.proposals.add(
      RoomProposal(
        id: 'pluce0001',
        rationale: 'Una luce davanti al Core',
        model: 'llamacpp · qwen',
        createdAt: DateTime.utc(2026, 12, 9, 15),
        ops: [
          AddEntity(
            SceneEntity(
              id: sphere.id,
              name: 'Lampada',
              components: const [
                Placement(pos: Vec3(0, 0.25, 3)),
                Shape(shape: ShapeKind.sphere),
              ],
            ),
          ),
        ],
      ),
    );
    final c = await pumpRoom(tester, store: store, window: roomy);
    await settle(tester);
    // Finché non accetto, la stanza è vuota.
    expect(c.read(workspaceSceneProvider).drawable, isEmpty);
    final button = find.byKey(const ValueKey('workspace3d.proposals'));
    expect(
      find.descendant(of: button, matching: find.text('1 proposta')),
      findsOneWidget,
    );
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('Una luce davanti al Core'), findsOneWidget);
    expect(find.text('Da llamacpp · qwen · 1 modifica'), findsOneWidget);
    expect(
      find.text('Nuovo oggetto «Lampada»: sfera in [0, 0.25, 3]'),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey('workspace3d.proposal.pluce0001.accept')),
    );
    await settle(tester);
    await tester.pumpAndSettle();
    expect(c.read(workspaceSceneProvider).drawable.single.id, sphere.id);
    expect(store.proposals, isEmpty);
    expect(find.text('Proposta accettata: è nella stanza.'), findsOneWidget);
    expect(find.text('Nessuna proposta in attesa.'), findsOneWidget);
    // Ora è un contributo dell'agente: si spegne e si toglie da qui.
    expect(find.text('Contributi dell\'agente'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('workspace3d.layer.pluce0001.on')),
    );
    await settle(tester);
    await tester.pumpAndSettle();
    expect(c.read(workspaceSceneProvider).drawable, isEmpty);
    expect(c.read(workspaceSceneProvider).agentLayers.single.enabled, isFalse);

    await tester.tap(
      find.byKey(const ValueKey('workspace3d.layer.pluce0001.drop')),
    );
    await settle(tester);
    await tester.pumpAndSettle();
    expect(c.read(workspaceSceneProvider).agentLayers, isEmpty);
    expect(find.text('Contributo tolto dalla stanza.'), findsOneWidget);
  });

  testWidgets('«Rifiuta» butta la proposta e la stanza non cambia; senza '
      'proposte né contributi il pulsante non c\'è', (tester) async {
    final store = FakeWorkspaceStore();
    store.proposals.add(
      RoomProposal(
        id: 'pluce0002',
        rationale: '',
        model: '',
        createdAt: DateTime.utc(2026, 12, 9, 15),
        ops: [
          AddEntity(
            SceneEntity(
              id: 'vaso',
              components: const [
                Placement(pos: Vec3(0, 0.25, 3)),
                Shape(),
              ],
            ),
          ),
        ],
      ),
    );
    final c = await pumpRoom(tester, store: store);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('workspace3d.proposals')));
    await tester.pumpAndSettle();
    expect(find.text('Dall\'agente · 1 modifica'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('workspace3d.proposal.pluce0002.reject')),
    );
    await settle(tester);
    await tester.pumpAndSettle();
    expect(store.proposals, isEmpty);
    expect(store.saved, isEmpty);
    expect(c.read(workspaceSceneProvider).drawable, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('workspace3d.proposals')), findsNothing);
  });

  testWidgets('dall\'Elenco, da tastiera: sposta, ruota, annulla, togli', (
    tester,
  ) async {
    final c = await pumpRoom(
      tester,
      store: FakeWorkspaceStore(
        roomWith([
          cube('lampada', const Vec3(2.5, 0.25, 2.5), name: 'Lampada'),
        ]),
      ),
    );
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('workspace3d.list')));
    await tester.pumpAndSettle();
    expect(find.text('Lampada'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('workspace3d.list.lampada')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('workspace3d.editbar')), findsOneWidget);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await settle(tester);
    expect(placeOf(c, 'lampada').pos.x, 2.75);
    // Le frecce senza Maiusc girano ancora la camera, non l'oggetto.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settle(tester);
    expect(placeOf(c, 'lampada').pos.x, 2.75);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await settle(tester);
    expect(placeOf(c, 'lampada').rotY, isNot(0));

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
    expect(placeOf(c, 'lampada').rotY, 0);

    await tester.tap(find.byKey(const ValueKey('workspace3d.edit.remove')));
    await settle(tester);
    await tester.pump();
    expect(c.read(workspaceSceneProvider).drawable, isEmpty);
    expect(find.byKey(const ValueKey('workspace3d.editbar')), findsNothing);
    expect(find.textContaining('Ctrl+Z per riaverlo'), findsOneWidget);
  });

  testWidgets('una mossa che non si può fare: resta e dice perché', (
    tester,
  ) async {
    final c = await pumpRoom(
      tester,
      store: FakeWorkspaceStore(
        roomWith([cube('muro', const Vec3(3.75, 0.25, 2.5))]),
      ),
    );
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('workspace3d.list')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('workspace3d.list.muro')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('workspace3d.edit.right')));
    await settle(tester);
    await tester.pump();
    expect(placeOf(c, 'muro').pos.x, 3.75);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('workspace3d.status')))
          .data,
      contains('esce dalla stanza'),
    );
  });

  testWidgets('toccare un oggetto lo sceglie, toccare il vuoto lo lascia', (
    tester,
  ) async {
    await pumpRoom(
      tester,
      store: FakeWorkspaceStore(
        roomWith([cube('dado', const Vec3(-2.5, 0.25, 2.5))]),
      ),
    );
    await settle(tester);
    final room = tester.getRect(find.byKey(const ValueKey('workspace3d.far')));
    final s = OrbitCamera.home.project(
      const Vec3(-2.5, 0.25, 2.5),
      room.width,
      room.height,
    )!;
    await tester.tapAt(room.topLeft + Offset(s.x, s.y));
    await tester.pump();
    expect(find.byKey(const ValueKey('workspace3d.editbar')), findsOneWidget);
    // In alto a sinistra c'è solo parete.
    await tester.tapAt(room.topLeft + const Offset(40, 40));
    await tester.pump();
    expect(find.byKey(const ValueKey('workspace3d.editbar')), findsNothing);
  });

  testWidgets('trascinare l\'oggetto scelto lo sposta sul pavimento', (
    tester,
  ) async {
    final c = await pumpRoom(
      tester,
      store: FakeWorkspaceStore(
        roomWith([cube('dado', const Vec3(-2.5, 0.25, 2.5))]),
      ),
    );
    await settle(tester);
    final room = tester.getRect(find.byKey(const ValueKey('workspace3d.far')));
    Offset at(Vec3 v) {
      final s = OrbitCamera.home.project(v, room.width, room.height)!;
      return room.topLeft + Offset(s.x, s.y);
    }

    await tester.tapAt(at(const Vec3(-2.5, 0.25, 2.5)));
    await tester.pump();
    final camera = painter(tester).camera;
    await tester.timedDragFrom(
      at(const Vec3(-2.5, 0.25, 2.5)),
      at(const Vec3(-1.5, 0.25, 2.5)) - at(const Vec3(-2.5, 0.25, 2.5)),
      const Duration(milliseconds: 300),
    );
    await settle(tester);
    expect(placeOf(c, 'dado').pos.x, closeTo(-1.5, 0.26));
    expect(placeOf(c, 'dado').pos.z, closeTo(2.5, 0.26));
    // La camera non si è mossa: il gesto era dell'oggetto.
    expect(painter(tester).camera, camera);
  });

  testWidgets('importare un .glb dal Catalogo lo mette nella stanza', (
    tester,
  ) async {
    final c = await pumpRoom(
      tester,
      picker: () async => (bytes: cubeGlb(side: 0.6), name: 'Vaso.glb'),
    );
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('workspace3d.catalog')));
    await tester.pumpAndSettle();
    // I modelli hanno la loro scheda.
    await tester.tap(
      find.byKey(const ValueKey('workspace3d.catalog.tab.models')),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('workspace3d.catalog.import')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('workspace3d.catalog.import')));
    await settle(tester);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await settle(tester);
    await tester.pumpAndSettle();
    final view = c.read(workspaceSceneProvider);
    expect(view.library.single.name, 'Vaso');
    expect(view.drawable.single.id, 'vaso');
    expect(view.models, hasLength(1));
    expect(find.textContaining('importato'), findsOneWidget);
  });

  testWidgets('un .glb che non va: il perché, niente nella stanza', (
    tester,
  ) async {
    final c = await pumpRoom(
      tester,
      picker: () async => (
        bytes: cubeGlb(
          extra: (j) => j['images'] = [
            {'uri': 'x.png'},
          ],
        ),
        name: 'brutto.glb',
      ),
    );
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('workspace3d.catalog')));
    await tester.pumpAndSettle();
    // I modelli hanno la loro scheda.
    await tester.tap(
      find.byKey(const ValueKey('workspace3d.catalog.tab.models')),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('workspace3d.catalog.import')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('workspace3d.catalog.import')));
    await settle(tester);
    await tester.pumpAndSettle();
    expect(c.read(workspaceSceneProvider).drawable, isEmpty);
    expect(find.textContaining('file esterno'), findsOneWidget);
  });

  testWidgets('tasti rapidi con un salvataggio lento: tre passi, e Ctrl+C no', (
    tester,
  ) async {
    final c = await pumpRoom(
      tester,
      store: _SlowStore(
        roomWith([cube('dado', const Vec3(1.5, 0.25, 2.5), name: 'Dado')]),
      ),
    );
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('workspace3d.list')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('workspace3d.list.dado')));
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(placeOf(c, 'dado').pos.x, 2.25);
    expect(find.text('Spostato.'), findsOneWidget);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
    expect(
      c.read(workspaceSceneProvider).scene.entities['dado']!.get<Finish>(),
      isNull,
    );
  });

  group('valori vivi (O6b)', () {
    SceneEntity bound(
      String id,
      Vec3 pos,
      BindingTarget target, {
      String name = '',
      double min = 0,
      double max = 100,
    }) => SceneEntity(
      id: id,
      name: name,
      components: [
        Placement(pos: pos),
        const Shape(),
        DataBinding(
          source: BindingSource.cpu,
          target: target,
          min: min,
          max: max,
        ),
      ],
    );

    List<ScenePainter> scenePainters(WidgetTester tester) => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((c) => c.painter)
        .whereType<ScenePainter>()
        .toList();

    testWidgets('la scritta viva si vede, Orca la legge, e la stanza si '
        'ricostruisce solo al cambio di secchio', (tester) async {
      final handle = tester.ensureSemantics();
      final metrics = FakeLiveMetrics(38);
      await pumpRoom(
        tester,
        store: FakeWorkspaceStore(
          roomWith([
            bound(
              'lampada',
              const Vec3(2.5, 0.25, 2.5),
              BindingTarget.labelText,
              name: 'Lampada',
            ),
          ]),
        ),
        extra: [systemMetricsProvider.overrideWith((ref) => metrics)],
      );
      await settle(tester);
      expect(find.byKey(const ValueKey('workspace3d.live.lampada')), findsOne);
      expect(find.bySemanticsLabel('CPU 40 %'), findsOneWidget);
      for (final s in scenePainters(tester)) {
        expect(s.looks['lampada']?.level, 4);
      }

      var builds = 0;
      debugOnRebuildDirtyWidget = (element, _) {
        if (element.widget is Workspace3dScreen) builds++;
      };
      addTearDown(() => debugOnRebuildDirtyWidget = null);

      // 38 → 42: sempre «CPU 40 %», livello 4. La stanza non si muove.
      metrics.cpu(42);
      await settle(tester);
      expect(builds, 0);
      expect(find.bySemanticsLabel('CPU 40 %'), findsOneWidget);

      // 42 → 47: «CPU 45 %», un secchio nuovo.
      metrics.cpu(47);
      await settle(tester);
      expect(builds, greaterThan(0));
      expect(find.bySemanticsLabel('CPU 45 %'), findsOneWidget);
      expect(find.bySemanticsLabel('CPU 40 %'), findsNothing);
      debugOnRebuildDirtyWidget = null;
      handle.dispose();
    });

    testWidgets('parole nuove nello stesso livello (CPU 6 → 8 %: «5 %» → '
        '«10 %», livello 1) non ricostruiscono la stanza né la ridisegnano', (
      tester,
    ) async {
      final metrics = FakeLiveMetrics(6);
      await pumpRoom(
        tester,
        store: FakeWorkspaceStore(
          roomWith([
            bound(
              'lampada',
              const Vec3(2.5, 0.25, 2.5),
              BindingTarget.emissive,
              name: 'Lampada',
            ),
          ]),
        ),
        extra: [systemMetricsProvider.overrideWith((ref) => metrics)],
      );
      await settle(tester);
      final before = scenePainters(tester);
      expect(before.first.looks['lampada']?.level, 1);

      var builds = 0;
      debugOnRebuildDirtyWidget = (element, _) {
        if (element.widget is Workspace3dScreen) builds++;
      };
      addTearDown(() => debugOnRebuildDirtyWidget = null);
      metrics.cpu(8);
      await settle(tester);
      expect(builds, 0);
      metrics.cpu(16);
      await settle(tester);
      expect(builds, greaterThan(0));
      expect(scenePainters(tester).first.looks['lampada']?.level, 2);
      debugOnRebuildDirtyWidget = null;
    });

    testWidgets('un mobile nascosto dal suo valore non ruba il tocco a chi '
        'gli sta dietro', (tester) async {
      final metrics = FakeLiveMetrics(38);
      const behind = Vec3(1.5, 0.25, 1.5);
      final eye = OrbitCamera.home.eye;
      final toward = (eye - behind).normalized();
      final front = behind + toward * 1.5;
      await pumpRoom(
        tester,
        store: FakeWorkspaceStore(
          roomWith([
            // Nascosta: CPU 38 su 50–100 è il livello 0.
            bound(
              'lampada',
              front,
              BindingTarget.visible,
              name: 'Lampada',
              min: 50,
            ),
            cube('dado', behind, name: 'Dado'),
          ]),
        ),
        extra: [systemMetricsProvider.overrideWith((ref) => metrics)],
      );
      await settle(tester);
      expect(
        tester
            .widget<CustomPaint>(find.byKey(const ValueKey('workspace3d.far')))
            .painter,
        isA<ScenePainter>(),
      );
      final room = tester.getRect(
        find.byKey(const ValueKey('workspace3d.far')),
      );
      final at = OrbitCamera.home.project(front, room.width, room.height)!;
      await tester.tapAt(room.topLeft + Offset(at.x, at.y));
      await settle(tester);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('workspace3d.edit.done')), findsOne);
      expect(find.text('Dado'), findsOneWidget);
      expect(find.text('Lampada'), findsNothing);
    });

    testWidgets('nell\'Elenco i mobili collegati dicono il valore, e chi è '
        'nascosto lo dice', (tester) async {
      final metrics = FakeLiveMetrics(38);
      await pumpRoom(
        tester,
        store: FakeWorkspaceStore(
          roomWith([
            bound(
              'lampada',
              const Vec3(2.5, 0.25, 2.5),
              BindingTarget.emissive,
              name: 'Lampada',
            ),
            bound(
              'spia',
              const Vec3(-2.5, 0.25, 2.5),
              BindingTarget.visible,
              name: 'Spia',
              min: 50,
            ),
            cube('dado', const Vec3(1.5, 0.25, -2.5), name: 'Dado'),
          ]),
        ),
        extra: [systemMetricsProvider.overrideWith((ref) => metrics)],
      );
      await settle(tester);
      for (final s in scenePainters(tester)) {
        expect(s.looks['spia']?.level, 0);
      }
      await tester.tap(find.byKey(const ValueKey('workspace3d.list')));
      await tester.pumpAndSettle();
      expect(find.text('cubo — CPU 40 %'), findsOneWidget);
      expect(
        find.text('cubo — CPU 40 % · nascosto ora, sotto la soglia'),
        findsOneWidget,
      );
      // Un oggetto senza collegamento resta com'era.
      expect(find.text('cubo'), findsOneWidget);

      // L'Elenco aperto segue il valore.
      metrics.cpu(47);
      await tester.pumpAndSettle();
      expect(find.text('cubo — CPU 45 %'), findsOneWidget);
    });
  });

  // O4a: l'ufficio a voce, finché la stanza è sullo schermo.
  group('voce dell\'ufficio', () {
    const rete7 = '/ws/rete7';
    const ricercaRef = AgentRef(
      kind: AgentRefKind.project,
      projectPath: rete7,
      agentId: 'ricerca',
    );
    final station = SceneEntity(
      id: 'postazione',
      name: 'postazione',
      components: [
        const Placement(pos: Vec3(0, 0.9, 2.5)),
        Workstation(agent: ricercaRef, body: BodySpec.forAgent(ricercaRef)),
      ],
    );
    List<Override> office() => [
      projectAgentsProvider.overrideWith(
        (ref, path) async => path == rete7
            ? ProjectAgentListing(
                projectExists: true,
                agents: const [
                  ProjectAgent(id: 'ricerca', name: 'Ricerca', role: 'Cerca'),
                ],
              )
            : ProjectAgentListing(projectExists: false),
      ),
      knowledgeGraphProvider.overrideWith((ref) => KnowledgeGraphController()),
      pendingForChatProvider.overrideWithValue(const []),
    ];

    Future<VoiceOutcome> speak(ProviderContainer c, String text) => routeVoice(
      text,
      read: c.read,
      confirm: (_) async => false,
      send: (_) async => fail('nessun comando dell\'ufficio va alla chat'),
    );

    List<String> officeIds(ProviderContainer c) => [
      for (final a in c.read(voiceActionRegistryProvider.notifier).all)
        if (a.id.startsWith('office.')) a.id,
    ];

    testWidgets('dopo il primo fotogramma i comandi ci sono; «chi sta '
        'lavorando» dà il riassunto, «apri la scheda di Ricerca» la apre', (
      tester,
    ) async {
      final c = await pumpRoom(
        tester,
        store: FakeWorkspaceStore(roomWith([station])),
        extra: office(),
      );
      await settle(tester);
      expect(
        officeIds(c),
        containsAll(['office.who', 'office.card.postazione']),
      );

      final who = await speak(c, 'chi sta lavorando');
      expect(who.route, VoiceRoute.command);
      expect(who.said, 'Nessuno al lavoro: 1 postazione pronta.');

      final open = await speak(c, 'apri la scheda di Ricerca');
      expect(open.route, VoiceRoute.command);
      expect(open.said, '');
      await settle(tester);
      expect(
        find.byKey(const ValueKey('workspace3d.card.postazione')),
        findsOneWidget,
      );

      final close = await speak(c, 'chiudi la scheda');
      expect(close.said, '');
      await settle(tester);
      expect(
        find.byKey(const ValueKey('workspace3d.card.postazione')),
        findsNothing,
      );
      expect(
        (await speak(c, 'chiudi la scheda')).said,
        'Nessuna scheda aperta.',
      );
    });

    testWidgets('una postazione nuova si apre a voce senza riaprire la '
        'stanza', (tester) async {
      final c = await pumpRoom(
        tester,
        store: FakeWorkspaceStore(roomWith(const [])),
        extra: office(),
      );
      await settle(tester);
      expect(officeIds(c), isNot(contains('office.card.postazione')));
      expect(
        (await speak(c, 'chi sta lavorando')).said,
        'Nell\'ufficio non c\'è nessuna postazione.',
      );

      await c
          .read(workspaceSceneProvider.notifier)
          .addEntity(station, reason: 'postazione di «Ricerca»');
      await settle(tester);
      await settle(tester);
      expect(officeIds(c), contains('office.card.postazione'));
    });

    testWidgets('con una finestra sopra la stanza la voce non apre né chiude '
        'niente qui sotto: un secondo Elenco no, la Scheda dietro no', (
      tester,
    ) async {
      final c = await pumpRoom(
        tester,
        store: FakeWorkspaceStore(roomWith([station])),
        extra: office(),
      );
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('workspace3d.list')));
      await tester.pumpAndSettle();
      expect(find.text('AGENTI'), findsOneWidget);

      final again = await speak(c, 'apri l\'elenco');
      expect(again.route, VoiceRoute.command);
      expect(again.said, officeCoveredWords);
      expect((await speak(c, 'apri il catalogo')).said, officeCoveredWords);
      expect(
        (await speak(c, 'apri la scheda di Ricerca')).said,
        officeCoveredWords,
      );
      await settle(tester);
      await tester.pumpAndSettle();
      expect(find.text('AGENTI'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('workspace3d.card.postazione')),
        findsNothing,
      );
      // Il riassunto legge soltanto: risponde anche così.
      expect(
        (await speak(c, 'chi sta lavorando')).said,
        'Nessuno al lavoro: 1 postazione pronta.',
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('AGENTI'), findsNothing);
      expect((await speak(c, 'apri la scheda di Ricerca')).said, '');
      await settle(tester);
      expect(
        find.byKey(const ValueKey('workspace3d.card.postazione')),
        findsOneWidget,
      );
    });

    testWidgets('uscendo dalla pagina i comandi dell\'ufficio se ne vanno', (
      tester,
    ) async {
      final c = await pumpRoom(
        tester,
        store: FakeWorkspaceStore(roomWith([station])),
        extra: office(),
      );
      await settle(tester);
      expect(officeIds(c), isNotEmpty);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: const MaterialApp(home: SizedBox()),
        ),
      );
      await settle(tester);
      expect(officeIds(c), isEmpty);
    });
  });

  // T1: la stanza dice cosa succede.
  group('guida, esiti e Annulla', () {
    String? status(WidgetTester tester) {
      final f = find.byKey(const ValueKey('workspace3d.status'));
      if (f.evaluate().isEmpty) return null;
      return tester.widget<Text>(f).data;
    }

    Future<ProviderContainer> pickLamp(
      WidgetTester tester, {
      FakeWorkspaceStore? store,
      List<SceneEntity>? entities,
    }) async {
      final c = await pumpRoom(
        tester,
        store:
            store ??
            FakeWorkspaceStore(
              roomWith(
                entities ??
                    [
                      cube(
                        'lampada',
                        const Vec3(2.5, 0.25, 2.5),
                        name: 'Lampada',
                      ),
                    ],
              ),
            ),
      );
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('workspace3d.list')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(
          ValueKey(
            'workspace3d.list.${(entities ?? const []).firstOrNull?.id ?? 'lampada'}',
          ),
        ),
      );
      await tester.pumpAndSettle();
      return c;
    }

    Future<void> shiftRight(WidgetTester tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await settle(tester);
    }

    testWidgets('un esito fatto si vede col suo segno e sparisce dopo 6 s', (
      tester,
    ) async {
      await pickLamp(tester);
      await shiftRight(tester);
      expect(status(tester), 'Spostato.');
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('workspace3d.status.line')),
          matching: find.byIcon(AppIcons.check),
        ),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 5));
      expect(status(tester), 'Spostato.');
      await tester.pump(const Duration(seconds: 2));
      expect(status(tester), isNull);
    });

    testWidgets('un problema resta, col segno dell\'avviso e i nomi al posto '
        'degli id', (tester) async {
      await pickLamp(
        tester,
        entities: [cube('muro', const Vec3(3.75, 0.25, 2.5), name: 'Muro')],
      );
      await tester.tap(find.byKey(const ValueKey('workspace3d.edit.right')));
      await settle(tester);
      expect(status(tester), contains('«Muro»'));
      expect(status(tester), isNot(contains('«muro»')));
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('workspace3d.status.line')),
          matching: find.byIcon(AppIcons.warning),
        ),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 30));
      expect(status(tester), contains('esce dalla stanza'));
    });

    testWidgets('il timer di un esito vecchio non toglie quello nuovo', (
      tester,
    ) async {
      await pickLamp(tester);
      await shiftRight(tester);
      expect(status(tester), 'Spostato.');
      await tester.pump(const Duration(seconds: 4));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await settle(tester);
      expect(status(tester), 'Ruotato di 15 gradi.');
      await tester.pump(const Duration(milliseconds: 3900));
      expect(status(tester), 'Ruotato di 15 gradi.');
      await tester.pump(const Duration(seconds: 3));
      expect(status(tester), isNull);
    });

    testWidgets(
      'Annulla dice cosa annulla, prima e dopo, e sceglie l\'oggetto',
      (tester) async {
        final c = await pickLamp(tester);
        await shiftRight(tester);
        expect(
          findTooltip('Annulla: spostamento di «Lampada» (Ctrl+Z)'),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('workspace3d.edit.done')));
        await tester.pump();
        expect(find.byKey(const ValueKey('workspace3d.editbar')), findsNothing);

        await tester.tap(find.byKey(const ValueKey('workspace3d.undo')));
        await settle(tester);
        expect(placeOf(c, 'lampada').pos.x, 2.5);
        expect(status(tester), 'Annullato lo spostamento di «Lampada».');
        expect(
          find.byKey(const ValueKey('workspace3d.editbar')),
          findsOneWidget,
        );
      },
    );

    testWidgets('annullare un «togli» rimette l\'oggetto e lo dice', (
      tester,
    ) async {
      final c = await pickLamp(tester);
      await tester.tap(find.byKey(const ValueKey('workspace3d.edit.remove')));
      await settle(tester);
      expect(c.read(workspaceSceneProvider).drawable, isEmpty);
      expect(
        findTooltip('Annulla: rimozione di «Lampada» (Ctrl+Z)'),
        findsOneWidget,
      );

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(tester);
      expect(c.read(workspaceSceneProvider).drawable.single.id, 'lampada');
      expect(status(tester), 'Annullato: «Lampada» è di nuovo nella stanza.');
      expect(find.byKey(const ValueKey('workspace3d.editbar')), findsOneWidget);
    });

    testWidgets('Ctrl+Z mentre una mossa si salva ancora dice la mossa, '
        'non la modifica di prima', (tester) async {
      final c = await pickLamp(
        tester,
        store: _SlowStore(
          roomWith([
            cube('lampada', const Vec3(2.5, 0.25, 2.5), name: 'Lampada'),
          ]),
        ),
      );
      // Senza aspettare il salvataggio della mossa.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(c.read(workspaceSceneProvider).drawable.single.id, 'lampada');
      expect(placeOf(c, 'lampada').pos.x, 2.5);
      expect(status(tester), 'Annullato lo spostamento di «Lampada».');
    });

    testWidgets('«Fatto» ed Esc lasciano l\'oggetto e tolgono «Scelto «X».»', (
      tester,
    ) async {
      await pickLamp(tester);
      expect(status(tester), 'Scelto «Lampada».');
      await tester.tap(find.byKey(const ValueKey('workspace3d.edit.done')));
      await tester.pump();
      expect(status(tester), isNull);

      await tester.tap(find.byKey(const ValueKey('workspace3d.list')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace3d.list.lampada')));
      await tester.pumpAndSettle();
      expect(status(tester), 'Scelto «Lampada».');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byKey(const ValueKey('workspace3d.editbar')), findsNothing);
      expect(status(tester), isNull);
    });

    testWidgets('dal Catalogo un secondo cubo dice il suo nome numerato', (
      tester,
    ) async {
      await pumpRoom(
        tester,
        store: FakeWorkspaceStore(
          roomWith([cube('cubo', const Vec3(-2.5, 0.25, 1), name: 'Cubo')]),
        ),
      );
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('workspace3d.catalog')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('workspace3d.catalog.tab.shapes')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace3d.catalog.cubo')));
      await settle(tester);
      await tester.pumpAndSettle();
      expect(status(tester), '«Cubo 2» è nella stanza.');
    });

    testWidgets('per Orca i suggerimenti stanno sui loro pulsanti, non sulla '
        'stanza', (tester) async {
      final handle = tester.ensureSemantics();
      await pickLamp(tester);
      String? tipOf(String key) =>
          tester.getSemantics(find.byKey(ValueKey(key))).tooltip;
      const color = 'Colore e luce propria · C cambia colore al volo';
      expect(tipOf('workspace3d.edit.color'), color);
      expect(tipOf('workspace3d.edit.bind'), contains('valore vivo'));
      expect(tipOf('workspace3d.home'), 'Torna all\'ingresso (Home)');
      // Nessun altro nodo lo prende come suo.
      final room = tester.getSemantics(
        find.byKey(const ValueKey('workspace3d.far')),
      );
      expect(room.tooltip, isNot(color));
      handle.dispose();
    });

    testWidgets('in sola lettura il Catalogo spento dice perché a Orca', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpRoom(
        tester,
        store: FakeWorkspaceStore(
          WorkspaceLoad(
            WorkspaceState.empty,
            readOnlyReason: ReadOnlyReason.newerSchema,
          ),
        ),
      );
      await settle(tester);
      expect(
        tester
            .getSemantics(find.byKey(const ValueKey('workspace3d.catalog')))
            .tooltip,
        'La stanza è in sola lettura: vedi gli avvisi',
      );
      handle.dispose();
    });

    testWidgets('a 1000 px la barra va a capo senza divisori appesi: ogni '
        'riga comincia con un comando', (tester) async {
      await pickLamp(
        tester,
        entities: [
          SceneEntity(
            id: 'lampada',
            name: 'Lampada della scrivania grande',
            components: const [
              Placement(pos: Vec3(2.5, 0.25, 2.5)),
              Shape(),
              DataBinding(
                source: BindingSource.cpu,
                target: BindingTarget.labelText,
              ),
            ],
          ),
        ],
      );
      tester.view.physicalSize = const Size(1000, 700);
      await tester.pumpAndSettle();
      final bar = find.byKey(const ValueKey('workspace3d.editbar'));
      // Nessun separatore da un pixel.
      expect(
        find.descendant(
          of: bar,
          matching: find.byWidgetPredicate(
            (w) => w is Container && w.constraints?.maxWidth == 1,
          ),
        ),
        findsNothing,
      );
      // Va davvero a capo: «Fatto» sta più in basso del nome.
      final name = tester.getRect(
        find.descendant(
          of: bar,
          matching: find.text('Lampada della scrivania grande'),
        ),
      );
      final done = tester.getRect(
        find.byKey(const ValueKey('workspace3d.edit.done')),
      );
      expect(done.top, greaterThan(name.bottom));
    });

    testWidgets('Ctrl+Maiusc+Z non annulla', (tester) async {
      final store = FakeWorkspaceStore(
        roomWith([
          cube('lampada', const Vec3(2.5, 0.25, 2.5), name: 'Lampada'),
        ]),
      );
      final c = await pickLamp(tester, store: store);
      await shiftRight(tester);
      expect(store.saved, hasLength(1));

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(tester);
      expect(store.saved, hasLength(1));
      expect(placeOf(c, 'lampada').pos.x, 2.75);
    });

    testWidgets('l\'intestazione dice cosa si può fare adesso', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpRoom(tester);
      await settle(tester);
      const empty =
          'Stanza vuota: metti una postazione o un oggetto dal Catalogo';
      expect(find.text(empty), findsOneWidget);
      expect(findTooltip(empty), findsOneWidget);
      expect(find.bySemanticsLabel(empty), findsOneWidget);
      handle.dispose();
    });

    testWidgets('con un oggetto scelto la guida lo nomina', (tester) async {
      await pickLamp(tester);
      expect(
        findTooltip(
          '«Lampada» scelto: trascinalo, o Maiusc e le frecce · Fatto per '
          'lasciarlo',
        ),
        findsOneWidget,
      );
    });

    testWidgets('in sola lettura la guida dice perché', (tester) async {
      await pumpRoom(
        tester,
        store: FakeWorkspaceStore(
          WorkspaceLoad(
            WorkspaceState.empty,
            readOnlyReason: ReadOnlyReason.newerSchema,
          ),
        ),
      );
      await settle(tester);
      expect(
        findTooltip(readOnlyWords(ReadOnlyReason.newerSchema)),
        findsOneWidget,
      );
    });

    FakeWorkspaceStore newerSchema() => FakeWorkspaceStore(
      WorkspaceLoad(
        WorkspaceState.empty,
        notices: const [
          'Il file delle tue modifiche: è di una versione più nuova',
        ],
        readOnlyReason: ReadOnlyReason.newerSchema,
      ),
    );

    testWidgets('in sola lettura un banner sotto l\'intestazione dice la '
        'causa per intero, e il Catalogo spento dice perché', (tester) async {
      await pumpRoom(tester, store: newerSchema());
      await settle(tester);
      final banner = find.byKey(const ValueKey('workspace3d.readonly'));
      expect(banner, findsOneWidget);
      expect(
        find.descendant(
          of: banner,
          matching: find.text(
            'La stanza è stata salvata da una versione più nuova di '
            'BrainiacPlus. Qui la mostro vuota e non salvo niente, così non '
            'si perde nulla: aggiorna l\'app per rivederla.',
          ),
        ),
        findsOneWidget,
      );
      // Il segno accanto alle parole: mai solo il colore.
      expect(
        find.descendant(of: banner, matching: find.byIcon(AppIcons.warning)),
        findsOneWidget,
      );
      expect(
        findTooltip('La stanza è in sola lettura: vedi gli avvisi'),
        findsOneWidget,
      );
    });

    testWidgets('una stanza che si salva non ha il banner', (tester) async {
      await pumpRoom(tester);
      await settle(tester);
      expect(find.byKey(const ValueKey('workspace3d.readonly')), findsNothing);
    });

    testWidgets('«N avvisi» si raggiunge con Tab e Invio apre «Avvisi», '
        'una riga per avviso col testo intero', (tester) async {
      await pumpRoom(tester, store: newerSchema(), window: roomy);
      await settle(tester);
      final chip = find.byKey(const ValueKey('workspace3d.notice'));
      expect(
        find.descendant(of: chip, matching: find.text('1 avviso')),
        findsOne,
      );
      bool chipFocused() => Focus.of(
        tester.element(
          find.descendant(of: chip, matching: find.byType(Text)).first,
        ),
      ).hasPrimaryFocus;
      for (var i = 0; i < 40 && !chipFocused(); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(chipFocused(), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Avvisi'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('workspace3d.notices.0')),
          matching: find.text(
            'Il file delle tue modifiche: è di una versione più nuova',
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets('l\'Elenco in sola lettura non invita al Catalogo', (
      tester,
    ) async {
      await pumpRoom(tester, store: newerSchema());
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('workspace3d.list')));
      await tester.pumpAndSettle();
      expect(
        find.text(
          '${readOnlyWords(ReadOnlyReason.newerSchema)} Niente è stato '
          'cancellato.',
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.textContaining('Catalogo'),
        ),
        findsNothing,
      );
    });

    testWidgets('mentre carica, il Catalogo spento dice «Carico la stanza…»', (
      tester,
    ) async {
      final gate = Completer<WorkspaceLoad>();
      await pumpRoom(tester, store: _GatedLoad(gate.future));
      // La guida dell'intestazione e il Catalogo spento.
      expect(findTooltip('Carico la stanza…'), findsNWidgets(2));
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const ValueKey('workspace3d.catalog')),
            )
            .onPressed,
        isNull,
      );
      gate.complete(WorkspaceLoad(WorkspaceState.empty));
      await settle(tester);
    });

    testWidgets('un avviso nuovo si dice una volta, anche quando torna', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final c = await pumpRoom(tester, store: _FailingLogStore());
      await settle(tester);
      tester.takeAnnouncements();
      final scene = c.read(workspaceSceneProvider.notifier);
      await scene.applyUser(AddEntity(cube('a', const Vec3(2.5, 0.25, 2.5))));
      await settle(tester);
      const notice =
          'La cronologia delle modifiche non si scrive: non hai il permesso. '
          'La stanza si salva lo stesso.';
      expect(find.text(notice), findsOneWidget);
      await scene.applyUser(AddEntity(cube('b', const Vec3(-2.5, 0.25, 2.5))));
      await settle(tester);
      expect(
        [
          for (final a in tester.takeAnnouncements())
            if (a.message.startsWith('La cronologia')) a.message,
        ],
        [notice],
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('workspace3d.notice')),
          matching: find.text('1'),
        ),
        findsOneWidget,
      );
      semantics.dispose();
    });

    testWidgets('il footer dice come si gira, «Ingresso» spiega dove torna', (
      tester,
    ) async {
      await pumpRoom(tester);
      expect(
        find.text('Trascina per girare · rotella per avvicinarti'),
        findsOneWidget,
      );
      expect(findTooltip('Torna all\'ingresso (Home)'), findsOne);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('workspace3d.home')),
          matching: find.text('Ingresso'),
        ),
        findsOne,
      );
    });

    testWidgets('Scheda aperta, poi Esc: l\'esito «Scheda aperta» se ne va', (
      tester,
    ) async {
      const rete7 = '/ws/rete7';
      const ricercaRef = AgentRef(
        kind: AgentRefKind.project,
        projectPath: rete7,
        agentId: 'ricerca',
      );
      final station = SceneEntity(
        id: 'postazione',
        name: 'postazione',
        components: [
          const Placement(pos: Vec3(0, 0.9, 2.5)),
          Workstation(agent: ricercaRef, body: BodySpec.forAgent(ricercaRef)),
        ],
      );
      await pumpRoom(
        tester,
        store: FakeWorkspaceStore(roomWith([station])),
        extra: [
          projectAgentsProvider.overrideWith(
            (ref, path) async => path == rete7
                ? ProjectAgentListing(
                    projectExists: true,
                    agents: const [
                      ProjectAgent(
                        id: 'ricerca',
                        name: 'Ricerca',
                        role: 'Cerca',
                      ),
                    ],
                  )
                : ProjectAgentListing(projectExists: false),
          ),
          knowledgeGraphProvider.overrideWith(
            (ref) => KnowledgeGraphController(),
          ),
          pendingForChatProvider.overrideWithValue(const []),
        ],
      );
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('workspace3d.list')));
      await tester.pumpAndSettle();
      // Toccare l'agente seduto apre la sua Scheda.
      await tester.tap(
        find.byKey(const ValueKey('workspace3d.list.postazione')),
      );
      await settle(tester);
      expect(
        find.byKey(const ValueKey('workspace3d.card.postazione')),
        findsOneWidget,
      );
      expect(status(tester), contains('Scheda di «Ricerca» aperta'));
      expect(
        findTooltip('Scheda di «Ricerca» aperta · Esc la chiude'),
        findsOneWidget,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(
        find.byKey(const ValueKey('workspace3d.card.postazione')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('workspace3d.status')), findsNothing);
    });
  });

  group('modificare: frecce, nomi, copie', () {
    String? status(WidgetTester tester) {
      final f = find.byKey(const ValueKey('workspace3d.status'));
      if (f.evaluate().isEmpty) return null;
      return tester.widget<Text>(f).data;
    }

    Future<void> ctrl(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(tester);
    }

    Future<ProviderContainer> pick(
      WidgetTester tester,
      List<SceneEntity> entities, {
      String? id,
      List<Override> extra = const [],
    }) async {
      final c = await pumpRoom(
        tester,
        store: FakeWorkspaceStore(roomWith(entities)),
        extra: extra,
      );
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('workspace3d.list')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(ValueKey('workspace3d.list.${id ?? entities.first.id}')),
      );
      await tester.pumpAndSettle();
      return c;
    }

    final dressed = SceneEntity(
      id: 'cubo',
      name: 'Cubo',
      components: const [
        Placement(pos: Vec3(2.5, 0.25, 2.5)),
        Shape(),
        Finish(token: HudToken.violet, emissive: 0.5),
        Label3d('Libri'),
        DataBinding(source: BindingSource.cpu, target: BindingTarget.emissive),
      ],
    );

    testWidgets('«Altro» → «Rinomina…»: stessi componenti, nome nuovo, '
        'Ctrl+Z lo riporta', (tester) async {
      final c = await pick(tester, [dressed]);
      SceneEntity now() =>
          c.read(workspaceSceneProvider).scene.entities['cubo']!;

      await tester.tap(find.byKey(const ValueKey('workspace3d.edit.more')));
      await tester.pumpAndSettle();
      expect(find.text('Rinomina…'), findsOneWidget);
      expect(find.text('Duplica'), findsOneWidget);
      // Le scorciatoie a destra, solo da vedere.
      expect(find.text('F2'), findsOneWidget);
      expect(find.text('Ctrl+D'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('workspace3d.edit.rename')));
      await tester.pumpAndSettle();

      final field = find.byKey(const ValueKey('workspace3d.rename.field'));
      expect(tester.widget<TextField>(field).controller!.text, 'Cubo');
      await tester.enterText(field, '  Libreria\t ');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('workspace3d.rename.apply')));
      await settle(tester);
      await tester.pumpAndSettle();

      expect(now().name, 'Libreria');
      expect(mapEquals(now().components, dressed.components), isTrue);
      expect(
        status(tester),
        'Ora si chiama «Libreria». Ctrl+Z la riporta com\'era.',
      );
      expect(
        findTooltip('Annulla: nome nuovo di «Libreria» (Ctrl+Z)'),
        findsOneWidget,
      );

      await ctrl(tester, LogicalKeyboardKey.keyZ);
      expect(now().name, 'Cubo');
      expect(mapEquals(now().components, dressed.components), isTrue);
      expect(
        status(tester),
        'Annullato il nome nuovo: si chiama di nuovo «Cubo».',
      );
    });

    testWidgets('F2 apre «Rinomina…»; vuoto non si conferma, Invio sì', (
      tester,
    ) async {
      final c = await pick(tester, [dressed]);
      final store = c.read(workspaceStoreProvider) as FakeWorkspaceStore;
      await tester.sendKeyEvent(LogicalKeyboardKey.f2);
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('workspace3d.rename.field'));
      expect(field, findsOneWidget);

      await tester.enterText(field, '   ');
      await tester.pump();
      final apply = find.descendant(
        of: find.byKey(const ValueKey('workspace3d.rename.apply')),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
      );
      expect(tester.widget<ButtonStyleButton>(apply).onPressed, isNull);

      await tester.enterText(field, 'Scaffale');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      await tester.pumpAndSettle();
      expect(
        c.read(workspaceSceneProvider).scene.entities['cubo']!.name,
        'Scaffale',
      );
      expect(store.saved, hasLength(1));

      // Lo stesso nome non è una modifica: «Rinomina» è spento e dice
      // perché, Invio non fa niente, Esc chiude senza chiedere.
      await tester.sendKeyEvent(LogicalKeyboardKey.f2);
      await tester.pumpAndSettle();
      expect(tester.widget<ButtonStyleButton>(apply).onPressed, isNull);
      expect(findTooltip('È già il suo nome'), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      await tester.pumpAndSettle();
      expect(field, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(store.saved, hasLength(1));
    });

    testWidgets('F2 → «Faro» scrive un rename, Ctrl+Z torna «Cubo»', (
      tester,
    ) async {
      final c = await pick(tester, [dressed]);
      final store = c.read(workspaceStoreProvider) as FakeWorkspaceStore;
      await tester.sendKeyEvent(LogicalKeyboardKey.f2);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('workspace3d.rename.field')),
        'Faro',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('workspace3d.rename.apply')));
      await settle(tester);
      await tester.pumpAndSettle();

      final op = store.saved.last.user.ops.last;
      expect(op, isA<RenameEntity>());
      expect((op as RenameEntity).entityId, 'cubo');
      expect(op.name, 'Faro');
      expect(
        findTooltip('Annulla: nome nuovo di «Faro» (Ctrl+Z)'),
        findsOneWidget,
      );

      await ctrl(tester, LogicalKeyboardKey.keyZ);
      final now = c.read(workspaceSceneProvider).scene.entities['cubo']!;
      expect(now.name, 'Cubo');
      expect(mapEquals(now.components, dressed.components), isTrue);
      expect(
        status(tester),
        'Annullato il nome nuovo: si chiama di nuovo «Cubo».',
      );
    });

    testWidgets('Ctrl+D: la copia accanto, numerata e scelta', (tester) async {
      final c = await pick(tester, [dressed]);
      await ctrl(tester, LogicalKeyboardKey.keyD);
      await tester.pumpAndSettle();

      final scene = c.read(workspaceSceneProvider).scene;
      final copy = scene.entities['cubo-2']!;
      expect(copy.name, 'Cubo 2');
      expect(copy.get<Finish>(), dressed.get<Finish>());
      expect(copy.get<Label3d>(), dressed.get<Label3d>());
      expect(copy.get<DataBinding>(), dressed.get<DataBinding>());
      final a = dressed.get<Placement>()!.pos;
      final b = copy.get<Placement>()!.pos;
      expect(b, isNot(a));
      expect((b.x - a.x).abs() + (b.z - a.z).abs(), lessThanOrEqualTo(1.0));
      expect(status(tester), 'Copia di «Cubo» messa accanto: «Cubo 2».');
      // La copia è scelta: la barra ha il suo nome.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('workspace3d.editbar')),
          matching: find.text('Cubo 2'),
        ),
        findsOneWidget,
      );

      // La copia della copia è «Cubo 3», non «Cubo 2 2».
      await ctrl(tester, LogicalKeyboardKey.keyD);
      expect(
        c.read(workspaceSceneProvider).scene.entities['cubo-3']?.name,
        'Cubo 3',
      );
    });

    testWidgets('«Duplica» dal menu «Altro» fa lo stesso', (tester) async {
      final c = await pick(tester, [dressed]);
      await tester.tap(find.byKey(const ValueKey('workspace3d.edit.more')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('workspace3d.edit.duplicate')),
      );
      await settle(tester);
      await tester.pumpAndSettle();
      expect(
        c.read(workspaceSceneProvider).scene.entities['cubo-2']?.name,
        'Cubo 2',
      );
    });

    testWidgets('una postazione non si duplica, non si rinomina, e non ha '
        '«Altro»', (tester) async {
      const rete7 = '/ws/rete7';
      const ricercaRef = AgentRef(
        kind: AgentRefKind.project,
        projectPath: rete7,
        agentId: 'ricerca',
      );
      final station = SceneEntity(
        id: 'postazione',
        name: 'postazione',
        components: [
          const Placement(pos: Vec3(0, 0.9, 2.5)),
          Workstation(agent: ricercaRef, body: BodySpec.forAgent(ricercaRef)),
        ],
      );
      final c = await pumpRoom(
        tester,
        store: FakeWorkspaceStore(roomWith([station])),
        extra: [
          projectAgentsProvider.overrideWith(
            (ref, path) async => path == rete7
                ? ProjectAgentListing(
                    projectExists: true,
                    agents: const [
                      ProjectAgent(
                        id: 'ricerca',
                        name: 'Ricerca',
                        role: 'Cerca',
                      ),
                    ],
                  )
                : ProjectAgentListing(projectExists: false),
          ),
          knowledgeGraphProvider.overrideWith(
            (ref) => KnowledgeGraphController(),
          ),
          pendingForChatProvider.overrideWithValue(const []),
        ],
      );
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('workspace3d.list')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('workspace3d.list.move.postazione')),
      );
      await settle(tester);
      expect(find.byKey(const ValueKey('workspace3d.editbar')), findsOneWidget);
      expect(find.byKey(const ValueKey('workspace3d.edit.more')), findsNothing);

      final store = c.read(workspaceStoreProvider) as FakeWorkspaceStore;
      await ctrl(tester, LogicalKeyboardKey.keyD);
      await tester.sendKeyEvent(LogicalKeyboardKey.f2);
      await tester.pumpAndSettle();
      expect(c.read(workspaceSceneProvider).scene.entities.keys.toSet(), {
        'core',
        'postazione',
      });
      expect(store.saved, isEmpty);
      expect(
        find.byKey(const ValueKey('workspace3d.rename.field')),
        findsNothing,
      );
    });

    testWidgets('con la camera girata, Maiusc+→ va a destra sullo schermo', (
      tester,
    ) async {
      final c = await pick(tester, [
        cube('lampada', const Vec3(2.5, 0.25, 2.5), name: 'Lampada'),
      ]);
      while (painter(tester).camera.yaw < 0.9) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
      }
      final cam = painter(tester).camera;
      double screenX() => cam.project(placeOf(c, 'lampada').pos, 1280, 800)!.x;
      final before = screenX();
      final was = placeOf(c, 'lampada').pos;

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await settle(tester);

      expect(screenX(), greaterThan(before));
      // Oltre i 45° il passo è sull'altro asse della griglia.
      expect(placeOf(c, 'lampada').pos.x, was.x);
      expect(placeOf(c, 'lampada').pos.z, was.z - 0.25);
    });

    testWidgets('l\'Elenco è in ordine di nome, non di id', (tester) async {
      await pumpRoom(
        tester,
        store: FakeWorkspaceStore(
          roomWith([
            cube('a', const Vec3(-2.5, 0.25, 2.5), name: 'Zeta'),
            cube('b', const Vec3(2.5, 0.25, 2.5), name: 'alfa'),
            cube('c', const Vec3(0, 0.25, 3.5), name: 'Beta'),
          ]),
        ),
      );
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('workspace3d.list')));
      await tester.pumpAndSettle();
      double y(String id) =>
          tester.getTopLeft(find.byKey(ValueKey('workspace3d.list.$id'))).dy;
      expect(y('b'), lessThan(y('c')));
      expect(y('c'), lessThan(y('a')));
    });
  });

  group('qualità della stanza', () {
    SceneEntity ball(String id, Vec3 pos) => SceneEntity(
      id: id,
      components: [
        Placement(pos: pos),
        const Shape(shape: ShapeKind.sphere, size: Vec3(0.6, 0.6, 0.6)),
      ],
    );

    String? statusText(WidgetTester tester) {
      final f = find.byKey(const ValueKey('workspace3d.status'));
      return f.evaluate().isEmpty ? null : tester.widget<Text>(f).data;
    }

    String tierLabel(WidgetTester tester) => tester
        .widget<Text>(find.byKey(const ValueKey('workspace3d.quality.now')))
        .data!;

    /// Smonta la stanza: niente orologi del Core lasciati accesi.
    Future<void> unmount(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('la GPU al lavoro: «Bilanciata», detto una volta; finito, '
        'di nuovo «Piena»', (tester) async {
      final semantics = tester.ensureSemantics();
      final meter = InferenceActivity(frame: Duration.zero);
      final c = await pumpRoom(
        tester,
        powerSave: false,
        extra: [inferenceActivityProvider.overrideWithValue(meter)],
      );
      await settle(tester);
      expect(c.read(roomQualityProvider).tier, RoomTier.full);
      expect(tierLabel(tester), 'Piena');
      tester.takeAnnouncements();
      List<String> said() => [
        for (final a in tester.takeAnnouncements())
          if (a.message.startsWith('Stanza')) a.message,
      ];

      final call = meter.begin(url: 'http://127.0.0.1:8081', model: 'q');
      await settle(tester);
      const busy = 'Stanza in «Bilanciata»: la GPU sta lavorando.';
      expect(said(), [busy]);
      expect(statusText(tester), busy);
      expect(tierLabel(tester), 'Bilanciata');
      expect(tester.widget<JarvisCore>(find.byType(JarvisCore)).maxFps, 15);

      // Due ricostruzioni dopo, niente di nuovo.
      final scene = c.read(workspaceSceneProvider.notifier);
      await scene.applyUser(AddEntity(cube('a', const Vec3(2.5, 0.25, 2.5))));
      await settle(tester);
      await scene.applyUser(AddEntity(cube('b', const Vec3(-2.5, 0.25, 2.5))));
      await settle(tester);
      expect(said(), isEmpty);

      call.end(CallEnd.ok);
      await settle(tester);
      expect(said(), ['Stanza di nuovo in «Piena».']);
      expect(tierLabel(tester), 'Piena');
      semantics.dispose();
      await unmount(tester);
    });

    testWidgets('con un\'altra pagina sopra la stanza («Esecuzioni») un '
        'cambio di livello non si dice', (tester) async {
      final semantics = tester.ensureSemantics();
      final meter = InferenceActivity(frame: Duration.zero);
      final c = await pumpRoom(
        tester,
        powerSave: false,
        extra: [inferenceActivityProvider.overrideWithValue(meter)],
      );
      await settle(tester);
      expect(c.read(roomQualityProvider).tier, RoomTier.full);
      tester.takeAnnouncements();
      unawaited(
        tester
            .state<NavigatorState>(find.byType(Navigator).first)
            .push(
              MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: Text('Esecuzioni')),
              ),
            ),
      );
      await settle(tester);
      expect(find.text('Esecuzioni'), findsOneWidget);

      final call = meter.begin(url: 'http://127.0.0.1:8081', model: 'q');
      await settle(tester);
      expect(c.read(roomQualityProvider).tier, RoomTier.balanced);
      expect([
        for (final a in tester.takeAnnouncements())
          if (a.message.startsWith('Stanza')) a.message,
      ], isEmpty);
      call.end(CallEnd.ok);
      await settle(tester);
      expect([
        for (final a in tester.takeAnnouncements())
          if (a.message.startsWith('Stanza')) a.message,
      ], isEmpty);
      semantics.dispose();
      await unmount(tester);
    });

    testWidgets('entrare non è un cambio: col risparmio la stanza è già '
        '«Bilanciata», e non lo dice', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpRoom(tester);
      await settle(tester);
      expect(tierLabel(tester), 'Bilanciata');
      expect([
        for (final a in tester.takeAnnouncements())
          if (a.message.startsWith('Stanza in')) a.message,
      ], isEmpty);
      expect(
        tester
            .widget<RoomMenuButton<RoomQualityChoice>>(
              find.byKey(const ValueKey('workspace3d.quality')),
            )
            .tooltip,
        'Qualità della stanza: Automatico (ora Bilanciata)',
      );
      semantics.dispose();
    });

    testWidgets('girare la camera: le forme di «Essenziale»; 300 ms dopo '
        'l\'ultimo movimento di nuovo quelle piene', (tester) async {
      await pumpRoom(
        tester,
        store: FakeWorkspaceStore(
          roomWith([ball('palla', const Vec3(1.5, 0.3, 1.5))]),
        ),
      );
      await settle(tester);
      await tester.pump(const Duration(milliseconds: 400));
      final before = RoomCounters.last!.entered;
      expect(before, greaterThan(0));

      final room = tester.getRect(
        find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter is RoomPainter,
        ),
      );
      final gesture = await tester.startGesture(
        room.topLeft + const Offset(120, 120),
        kind: PointerDeviceKind.mouse,
      );
      for (var i = 0; i < 4; i++) {
        await gesture.moveBy(const Offset(25, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      final light = RoomCounters.last!.entered;
      expect(light, lessThan(before));
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 200));
      expect(RoomCounters.last!.entered, light, reason: 'ancora in moto');
      await tester.pump(const Duration(milliseconds: 150));
      expect(RoomCounters.last!.entered, before);
    });

    testWidgets('una scelta salvata sconosciuta è «Automatico»', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({kRoomQualityPrefsKey: 'boh'});
      final c = await pumpRoom(tester);
      await settle(tester);
      expect(c.read(roomQualityChoiceProvider), RoomQualityChoice.auto);
    });

    testWidgets('una scelta salvata vale: «Essenziale» ferma il Core e i '
        'segni', (tester) async {
      SharedPreferences.setMockInitialValues({
        kRoomQualityPrefsKey: 'essential',
      });
      final c = await pumpRoom(tester, powerSave: false);
      await settle(tester);
      expect(c.read(roomQualityChoiceProvider), RoomQualityChoice.essential);
      expect(c.read(roomQualityProvider).tier, RoomTier.essential);
      expect(tierLabel(tester), 'Essenziale');
      final core = tester.widget<JarvisCore>(find.byType(JarvisCore));
      expect(core.reduceMotion, isTrue);
      await unmount(tester);
    });

    testWidgets('il menu «Qualità»: la scelta si dice, si salva e vale', (
      tester,
    ) async {
      final c = await pumpRoom(tester);
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('workspace3d.quality')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('workspace3d.quality.auto')),
          matching: find.byIcon(AppIcons.check),
        ),
        findsOneWidget,
      );
      for (final choice in RoomQualityChoice.values) {
        expect(
          find.byKey(ValueKey('workspace3d.quality.${choice.name}')),
          findsOneWidget,
        );
      }
      await tester.tap(
        find.byKey(const ValueKey('workspace3d.quality.essential')),
      );
      await tester.pumpAndSettle();
      expect(statusText(tester), 'Qualità: essenziale.');
      expect(tierLabel(tester), 'Essenziale');
      expect(c.read(roomQualityProvider).tier, RoomTier.essential);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(kRoomQualityPrefsKey), 'essential');

      await tester.tap(find.byKey(const ValueKey('workspace3d.quality')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace3d.quality.auto')));
      await tester.pumpAndSettle();
      expect(statusText(tester), 'Qualità: automatica, ora bilanciata.');
    });

    testWidgets('il menu «Stanze»: una stanza nuova è vuota e sua, con il '
        'suo aspetto; tornando alla principale si ritrova tutto', (
      tester,
    ) async {
      final store = FakeWorkspaceStore(
        roomWith([ball('palla', const Vec3(1.5, 0.3, 1.5))]),
      );
      final c = await pumpRoom(tester, store: store);
      await settle(tester);
      RoomPainter room() => tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((p) => p.painter)
          .whereType<RoomPainter>()
          .single;
      expect(
        c.read(workspaceSceneProvider).scene.entities.containsKey('palla'),
        isTrue,
      );
      expect(
        tester
            .widget<RoomMenuButton<String>>(
              find.byKey(const ValueKey('workspace3d.rooms')),
            )
            .tooltip,
        'Stanze: sei in «Stanza principale»',
      );

      // «Nuova stanza…»: il nome, e ci si è dentro.
      await tester.tap(find.byKey(const ValueKey('workspace3d.rooms')));
      await tester.pumpAndSettle();
      // La principale non si toglie.
      expect(
        find.byKey(const ValueKey('workspace3d.rooms.remove')),
        findsNothing,
      );
      await tester.tap(find.byKey(const ValueKey('workspace3d.rooms.new')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('workspace3d.rename.field')),
        'Sito vetrina',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('workspace3d.rename.apply')));
      await tester.pumpAndSettle();
      await settle(tester);
      final rooms = c.read(roomsProvider);
      expect(rooms.current.id, 'sito-vetrina');
      expect(rooms.current.name, 'Sito vetrina');
      expect(store.savedRooms.last.current, 'sito-vetrina');
      expect(store.rooms.keys, ['sito-vetrina']);
      expect(
        c.read(workspaceSceneProvider).scene.entities.containsKey('palla'),
        isFalse,
      );
      // Nasce col cielo: la principale resta com'era.
      expect(room().look, same(kNeonLook));

      // L'aspetto scelto qui è di questa stanza.
      await tester.tap(find.byKey(const ValueKey('workspace3d.look')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace3d.look.studio')));
      await tester.pumpAndSettle();
      await settle(tester);
      expect(room().look, same(kStudioLook));
      expect(
        c.read(roomsProvider).index.byId('sito-vetrina')!.look,
        RoomLookId.studio,
      );

      // Di ritorno nella principale: la palla e «Plancia».
      await tester.tap(find.byKey(const ValueKey('workspace3d.rooms')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace3d.rooms.main')));
      await tester.pumpAndSettle();
      await settle(tester);
      expect(c.read(roomsProvider).current.id, kMainRoomId);
      expect(
        c.read(workspaceSceneProvider).scene.entities.containsKey('palla'),
        isTrue,
      );
      expect(room().look, same(kPlanciaLook));
      expect(statusText(tester), 'Sei in «Stanza principale».');

      // Una stanza che non è la principale si toglie dall'elenco.
      await c.read(roomsProvider.notifier).open('sito-vetrina');
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('workspace3d.rooms')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace3d.rooms.remove')));
      await tester.pumpAndSettle();
      await settle(tester);
      expect(c.read(roomsProvider).index.rooms, hasLength(1));
      expect(c.read(roomsProvider).current.id, kMainRoomId);
    });

    testWidgets('«Tutte le stanze»: le mostra insieme, ognuna col suo '
        'disegno, e un clic su una ci entra', (tester) async {
      final store = FakeWorkspaceStore(
        roomWith([ball('palla', const Vec3(1.5, 0.3, 1.5))]),
      );
      final c = await pumpRoom(tester, store: store);
      await settle(tester);
      final id = await c.read(roomsProvider.notifier).create('Sito vetrina');
      expect(id, 'sito-vetrina');
      await c.read(roomsProvider.notifier).open(kMainRoomId);
      await settle(tester);
      const overview = ValueKey('workspace3d.overview');
      expect(find.byKey(overview), findsNothing);

      await tester.tap(find.byKey(const ValueKey('workspace3d.rooms')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace3d.rooms.all')));
      await tester.pumpAndSettle();
      await settle(tester);
      expect(find.byKey(overview), findsOneWidget);
      expect(find.text('Tutte le stanze · 2'), findsOneWidget);
      // Una card per stanza, ognuna col suo disegno.
      expect(find.byType(RoomMiniView), findsNWidgets(2));
      final minis = tester
          .widgetList<RoomMiniView>(find.byType(RoomMiniView))
          .toList();
      expect(minis[0].entities.map((e) => e.id), ['palla']);
      expect(minis[0].look, same(kPlanciaLook));
      expect(minis[1].entities, isEmpty);
      expect(minis[1].look, same(kNeonLook));
      expect(find.text('Sei qui'), findsOneWidget);
      expect(
        find.bySemanticsLabel(
          'Stanza principale: nessun agente · 1 oggetto. Sei qui',
        ),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(
          'Sito vetrina: nessun agente · nessun oggetto. Entra nella stanza',
        ),
        findsOneWidget,
      );

      // Esc la chiude e si resta dove si era.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(overview), findsNothing);
      expect(c.read(roomsProvider).current.id, kMainRoomId);

      // Un clic su una card entra in quella stanza.
      await tester.tap(find.byKey(const ValueKey('workspace3d.rooms')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace3d.rooms.all')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('workspace3d.overview.sito-vetrina')),
      );
      await tester.pumpAndSettle();
      await settle(tester);
      expect(find.byKey(overview), findsNothing);
      expect(c.read(roomsProvider).current.id, 'sito-vetrina');
      expect(statusText(tester), 'Sei in «Sito vetrina».');
    });

    testWidgets('uno sfondo scelto dalla persona è della stanza: arriva al '
        'pittore, e un file che non è un\'immagine si rifiuta a parole', (
      tester,
    ) async {
      final store = FakeWorkspaceStore();
      var picked = Uint8List.fromList(utf8.encode('non sono un\'immagine'));
      final c = await pumpRoom(
        tester,
        store: store,
        extra: [
          workspaceImagePickerProvider.overrideWithValue(
            () async => (bytes: picked, name: 'sfondo.png'),
          ),
        ],
      );
      await settle(tester);
      Future<void> choose() async {
        await tester.tap(find.byKey(const ValueKey('workspace3d.rooms')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('workspace3d.rooms.background')),
        );
        await tester.pumpAndSettle();
        await settle(tester);
      }

      await choose();
      expect(statusText(tester), 'Non è un\'immagine PNG, JPEG o WebP.');
      expect(c.read(roomsProvider).current.background, isNull);

      picked = Uint8List.fromList(base64Decode(_onePixelPng));
      await choose();
      final name = c.read(roomsProvider).current.background;
      expect(name, isNotNull);
      expect(store.backgrounds.keys, [name]);
      expect(statusText(tester), 'Sfondo messo in questa stanza.');
      // Decodificata (fuori dal tempo finto), arriva al pittore.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
      final painter = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((p) => p.painter)
          .whereType<RoomPainter>()
          .single;
      expect(painter.background, isNotNull);

      // «Togli lo sfondo» c'è solo adesso.
      await tester.tap(find.byKey(const ValueKey('workspace3d.rooms')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('workspace3d.rooms.nobackground')),
      );
      await tester.pumpAndSettle();
      await settle(tester);
      expect(c.read(roomsProvider).current.background, isNull);
    });

    testWidgets('il menu «Aspetto»: quattro temi, quello scelto si ricorda, '
        'si dice e arriva ai pittori; la pagina prende il colore del cielo', (
      tester,
    ) async {
      final c = await pumpRoom(
        tester,
        store: FakeWorkspaceStore(
          roomWith([ball('palla', const Vec3(1.5, 0.3, 1.5))]),
        ),
      );
      await settle(tester);
      RoomPainter room() => tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((p) => p.painter)
          .whereType<RoomPainter>()
          .single;
      Iterable<ScenePainter> scene() => tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((p) => p.painter)
          .whereType<ScenePainter>();
      expect(room().look, same(kPlanciaLook));
      expect(
        tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor,
        HudTheme.background,
      );
      expect(
        tester
            .widget<RoomMenuButton<RoomLookId>>(
              find.byKey(const ValueKey('workspace3d.look')),
            )
            .tooltip,
        'Aspetto della stanza: Plancia',
      );

      await tester.tap(find.byKey(const ValueKey('workspace3d.look')));
      await tester.pumpAndSettle();
      for (final id in RoomLookId.values) {
        expect(
          find.byKey(ValueKey('workspace3d.look.${id.name}')),
          findsOneWidget,
        );
      }
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('workspace3d.look.plancia')),
          matching: find.byIcon(AppIcons.check),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('workspace3d.look.neon')));
      await tester.pumpAndSettle();

      expect(c.read(roomLookIdProvider), RoomLookId.neon);
      expect(statusText(tester), 'Aspetto: neon cosmico.');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(kRoomLookPrefsKey), 'neon');
      expect(room().look, same(kNeonLook));
      expect(scene().map((p) => p.look), everyElement(same(kNeonLook)));
      expect(scene(), hasLength(2));
      expect(
        tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor,
        Color(kNeonLook.skyTop!),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('lotti: più oggetti in un passo', () {
    Future<void> ctrl(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(tester);
      await tester.pumpAndSettle();
    }

    Future<void> shiftTap(WidgetTester tester, Vec3 v) async {
      final room = tester.getRect(
        find.byKey(const ValueKey('workspace3d.far')),
      );
      final s = OrbitCamera.home.project(v, room.width, room.height)!;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tapAt(room.topLeft + Offset(s.x, s.y));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
    }

    String? status(WidgetTester tester) {
      final f = find.byKey(const ValueKey('workspace3d.status'));
      if (f.evaluate().isEmpty) return null;
      return tester.widget<Text>(f).data;
    }

    const a = Vec3(-2.5, 0.25, 2.5);
    const b = Vec3(-2, 0.25, 2.5);

    testWidgets('da tastiera: tre caselle dell\'Elenco, che resta aperto; la '
        'barra del gruppo cambia in diretta e dopo «Fatto (3)» dice «Duplica '
        '(3)»; l\'intestazione non dice «trascinalo»', (tester) async {
      const c3 = Vec3(2.5, 0.25, -2.5);
      await pumpRoom(
        tester,
        store: FakeWorkspaceStore(
          roomWith([
            cube('dado', a, name: 'Dado'),
            cube('cubo', b, name: 'Cubo'),
            cube('pietra', c3, name: 'Pietra'),
          ]),
        ),
      );
      await settle(tester);
      Future<void> box(String id) async {
        await tester.tap(find.byKey(ValueKey('workspace3d.list.add.$id')));
        await tester.pumpAndSettle();
      }

      await tester.tap(find.byKey(const ValueKey('workspace3d.list')));
      await tester.pumpAndSettle();
      await box('dado');
      await box('cubo');
      await box('pietra');
      // L'Elenco è ancora aperto, e dietro la stanza ha già la scelta.
      expect(find.byKey(const ValueKey('workspace3d.panel')), findsOneWidget);
      expect(find.text('Fatto (3)'), findsOneWidget);
      expect(find.byKey(const ValueKey('workspace3d.multi')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('workspace3d.list.done')));
      await settle(tester);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('workspace3d.panel')), findsNothing);
      expect(find.text('Duplica (3)'), findsOneWidget);
      expect(find.textContaining('trascinalo'), findsNothing);
      expect(status(tester), contains('3 oggetti scelti'));

      // Riaperto, i tre hanno la spunta; toglierne due lascia l'ultimo
      // scelto, da solo, con la barra solita.
      await tester.tap(find.byKey(const ValueKey('workspace3d.list')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Checkbox>(
              find.byKey(const ValueKey('workspace3d.list.add.dado')),
            )
            .value,
        isTrue,
      );
      await box('dado');
      await box('pietra');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('workspace3d.multi')), findsNothing);
      expect(find.byKey(const ValueKey('workspace3d.editbar')), findsOneWidget);
      expect(status(tester), 'Scelto «Cubo».');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('Maiusc+tocco su due cubi: la barra del gruppo con «Duplica '
        '(2)»; Ctrl+D fa 4 cubi in un lotto, Ctrl+Z torna a 2', (tester) async {
      final store = FakeWorkspaceStore(
        roomWith([
          cube('dado', a, name: 'Dado'),
          cube('cubo', b, name: 'Cubo'),
        ]),
      );
      final c = await pumpRoom(tester, store: store, window: roomy);
      await settle(tester);

      await shiftTap(tester, a);
      // Uno solo: la barra solita.
      expect(find.byKey(const ValueKey('workspace3d.editbar')), findsOneWidget);
      expect(find.byKey(const ValueKey('workspace3d.multi')), findsNothing);
      await shiftTap(tester, b);
      expect(find.byKey(const ValueKey('workspace3d.multi')), findsOneWidget);
      expect(find.byKey(const ValueKey('workspace3d.editbar')), findsNothing);
      expect(find.text('Duplica (2)'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('workspace3d.selection.dado')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('workspace3d.selection.cubo')),
        findsOneWidget,
      );

      final saved = store.saved.length;
      await ctrl(tester, LogicalKeyboardKey.keyD);
      final scene = c.read(workspaceSceneProvider).scene;
      expect(scene.entities.keys.where((id) => id != 'core'), hasLength(4));
      expect(store.saved, hasLength(saved + 1));
      expect(store.saved.last.user.ops.last, isA<GroupOp>());
      expect(
        status(tester),
        'Copiati 2 oggetti accanto: Ctrl+Z li toglie tutti.',
      );
      // Le copie alla stessa distanza fra loro, e sono la scelta.
      final pa = scene.entities['dado-2']!.get<Placement>()!.pos;
      final pb = scene.entities['cubo-2']!.get<Placement>()!.pos;
      expect(pb.x - pa.x, closeTo(b.x - a.x, 1e-9));
      expect(pb.z - pa.z, closeTo(b.z - a.z, 1e-9));
      expect(scene.entities['dado-2']!.name, 'Dado 2');
      expect(find.text('Duplica (2)'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('workspace3d.selection.dado-2')),
        findsOneWidget,
      );
      expect(
        findTooltip(
          'Annulla: «Duplica 2 oggetti» in un passo, 2 modifiche (Ctrl+Z)',
        ),
        findsOneWidget,
      );

      await ctrl(tester, LogicalKeyboardKey.keyZ);
      expect(
        c
            .read(workspaceSceneProvider)
            .scene
            .entities
            .keys
            .where((id) => id != 'core')
            .toSet(),
        {'dado', 'cubo'},
      );
      expect(
        status(tester),
        'Annullato in un passo: «Duplica 2 oggetti» (2 modifiche).',
      );
      // Le copie non ci sono più: niente barra del gruppo.
      expect(find.byKey(const ValueKey('workspace3d.multi')), findsNothing);
    });

    testWidgets('«Fatto» ed Esc lasciano la scelta; una postazione non '
        'entra nel gruppo', (tester) async {
      const ref = AgentRef(kind: AgentRefKind.generalist, projectPath: '/p');
      final station = SceneEntity(
        id: 'postazione',
        components: [
          const Placement(pos: Vec3(2.5, 0.9, 2.5)),
          Workstation(agent: ref, body: BodySpec.forAgent(ref)),
        ],
      );
      await pumpRoom(
        tester,
        store: FakeWorkspaceStore(
          roomWith([cube('dado', a), cube('cubo', b), station]),
        ),
        // Più alta: con una postazione c'è anche la riga di chi lavora.
        window: const Size(1600, 1200),
      );
      await settle(tester);
      await shiftTap(tester, a);
      await shiftTap(tester, b);
      await tester.tap(find.byKey(const ValueKey('workspace3d.multi.done')));
      await tester.pump();
      expect(find.byKey(const ValueKey('workspace3d.multi')), findsNothing);

      await shiftTap(tester, a);
      await shiftTap(tester, b);
      expect(find.byKey(const ValueKey('workspace3d.multi')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byKey(const ValueKey('workspace3d.multi')), findsNothing);

      await shiftTap(tester, const Vec3(2.5, 0.9, 2.5));
      expect(status(tester), 'Le postazioni si spostano una per volta.');
      expect(find.byKey(const ValueKey('workspace3d.multi')), findsNothing);
    });

    testWidgets('«Svuota la stanza…»: 3 cubi e 2 postazioni → restano le '
        'postazioni; Ctrl+Z rimette tutto', (tester) async {
      AgentRef sub(String id) =>
          AgentRef(kind: AgentRefKind.project, projectPath: '/p', agentId: id);
      SceneEntity seat(String id, Vec3 pos) => SceneEntity(
        id: id,
        components: [
          Placement(pos: pos),
          Workstation(agent: sub(id), body: BodySpec.forAgent(sub(id))),
        ],
      );
      final store = FakeWorkspaceStore(
        roomWith([
          cube('c1', a),
          cube('c2', b),
          cube('c3', const Vec3(2.5, 0.25, -2.5)),
          seat('s1', const Vec3(2.5, 0.9, 2.5)),
          seat('s2', const Vec3(-2.5, 0.9, -2.5)),
        ]),
      );
      final c = await pumpRoom(tester, store: store);
      await settle(tester);
      Set<String> ids() => c
          .read(workspaceSceneProvider)
          .scene
          .entities
          .keys
          .where((id) => id != 'core')
          .toSet();

      await tester.tap(find.byKey(const ValueKey('workspace3d.list')));
      await tester.pumpAndSettle();
      expect(find.text('Svuota la stanza…'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('workspace3d.list.clear')));
      await tester.pumpAndSettle();
      // Nel guscio delle conferme: una domanda, cosa toglie e fin quando
      // il Ctrl+Z la rimedia; «Svuota» rosso, il focus sulla rinuncia.
      expect(find.byKey(const ValueKey('workspace3d.clear')), findsOneWidget);
      expect(find.byKey(const ValueKey('workspace3d.panel')), findsOneWidget);
      expect(find.text('Svuotare la stanza?'), findsOneWidget);
      expect(
        find.text(
          'Tolgo 3 oggetti; le postazioni restano. Ctrl+Z li rimette tutti, '
          'finché non chiudi la stanza.',
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('workspace3d.clear.cancel')),
          matching: find.text('Annulla'),
        ),
        findsOneWidget,
      );
      // Il rosso sul bordo, le parole bianche (pieno di rosso, il bianco
      // stava a 3,76:1).
      expect(
        tester
            .widget<ButtonStyleButton>(
              find.descendant(
                of: find.byKey(const ValueKey('workspace3d.clear.confirm')),
                matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
              ),
            )
            .style
            ?.side
            ?.resolve(const {})
            ?.color,
        HudTheme.danger,
      );
      // Invio sulla rinuncia (il focus è lì): niente.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
      await tester.pumpAndSettle();
      expect(ids(), hasLength(5));
      expect(find.byKey(const ValueKey('workspace3d.clear')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('workspace3d.list')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace3d.list.clear')));
      await tester.pumpAndSettle();
      // «Annulla»: niente.
      await tester.tap(find.byKey(const ValueKey('workspace3d.clear.cancel')));
      await settle(tester);
      await tester.pumpAndSettle();
      expect(ids(), hasLength(5));

      await tester.tap(find.byKey(const ValueKey('workspace3d.list')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace3d.list.clear')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace3d.clear.confirm')));
      await settle(tester);
      await tester.pumpAndSettle();
      expect(ids(), {'s1', 's2'});
      expect(
        status(tester),
        'Tolti 3 oggetti; le postazioni restano. Ctrl+Z li rimette tutti.',
      );
      expect(store.saved.last.user.ops.last, isA<GroupOp>());

      await ctrl(tester, LogicalKeyboardKey.keyZ);
      expect(ids(), hasLength(5));

      // Senza oggetti da togliere la voce è spenta e dice perché.
      final empty = await pumpRoom(
        tester,
        store: FakeWorkspaceStore(
          roomWith([seat('s1', const Vec3(-2.5, 0.9, 2.5))]),
        ),
      );
      await settle(tester);
      expect(empty.read(workspaceSceneProvider).scene.entities, hasLength(2));
      await tester.tap(find.byKey(const ValueKey('workspace3d.list')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextButton>(
              find.descendant(
                of: find.byKey(const ValueKey('workspace3d.list.clear')),
                matching: find.bySubtype<TextButton>(),
              ),
            )
            .onPressed,
        isNull,
      );
      expect(
        findTooltip('Niente da togliere: le postazioni restano sempre'),
        findsOneWidget,
      );
    });
  });

  group('file di condivisione', () {
    String? status(WidgetTester tester) {
      final f = find.byKey(const ValueKey('workspace3d.status'));
      if (f.evaluate().isEmpty) return null;
      return tester.widget<Text>(f).data;
    }

    final glb = cubeGlb(side: 0.5);
    final glbId = sha256.convert(glb).toString();
    final vase = SceneEntity(
      id: 'vaso',
      name: 'Vaso',
      components: [
        const Placement(pos: Vec3(1, 0.25, 2.5)),
        MeshRef(glbId),
      ],
    );

    Uint8List shelf({bool brokenModel = false}) {
      final bytes = encodeShare(
        name: 'Scaffale',
        entities: [
          cube('a', const Vec3(-1, 0.25, 2.5), name: 'Mensola'),
          cube('b', const Vec3(0, 0.25, 2.5), name: 'Libro'),
          vase,
        ],
        models: {glbId: (name: 'Vaso', bytes: glb)},
      );
      if (!brokenModel) return bytes;
      final json = (jsonDecode(utf8.decode(bytes)) as Map)
          .cast<String, Object?>();
      (json['models'] as List).cast<Map<String, Object?>>().single['glb'] =
          base64Encode(cubeGlb(side: 0.7));
      return Uint8List.fromList(utf8.encode(jsonEncode(json)));
    }

    Future<void> openImport(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('workspace3d.catalog')));
      await tester.pumpAndSettle();
      // In «Il mio catalogo», accanto a «Esporta…».
      await tester.tap(
        find.byKey(const ValueKey('workspace3d.catalog.tab.mine')),
      );
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('workspace3d.catalog.share'));
      await tester.scrollUntilVisible(
        row,
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(row);
      await settle(tester);
      await tester.pumpAndSettle();
    }

    Set<String> ids(ProviderContainer c) => c
        .read(workspaceSceneProvider)
        .scene
        .entities
        .keys
        .where((id) => id != 'core')
        .toSet();

    testWidgets('«Importa una creazione…»: anteprima e domanda, niente '
        'scritto né in libreria; «Metti nella stanza» → un lotto di 3, il '
        'modello in '
        'libreria; Ctrl+Z toglie i 3 e lascia il modello', (tester) async {
      final store = FakeWorkspaceStore();
      final file = shelf();
      final c = await pumpRoom(
        tester,
        store: store,
        extra: [
          workspaceSharePickerProvider.overrideWithValue(
            () async => (bytes: file, name: 'scaffale.brainiac3d.json'),
          ),
        ],
      );
      await settle(tester);
      await openImport(tester);

      expect(find.byKey(const ValueKey('workspace3d.share')), findsOneWidget);
      expect(
        find.text('Mettere «Scaffale» nella stanza? (3 oggetti)'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('workspace3d.share.dropped')),
        findsNothing,
      );
      expect(store.saved, isEmpty);
      expect(store.assets, isEmpty);
      expect(ids(c), isEmpty);

      await tester.tap(find.byKey(const ValueKey('workspace3d.share.confirm')));
      await settle(tester);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('workspace3d.share')), findsNothing);
      final group = store.saved.last.user.ops.single as GroupOp;
      expect(group.ops, hasLength(3));
      expect(group.ops.every((o) => o is AddEntity), isTrue);
      expect(store.assets.keys, [glbId]);
      expect(ids(c), {'a', 'b', 'vaso'});
      expect(
        status(tester),
        'Messa «Scaffale» (3 oggetti) nella stanza: Ctrl+Z la toglie.',
      );

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(tester);
      await tester.pumpAndSettle();
      expect(ids(c), isEmpty);
      expect(store.assets.keys, [glbId]);
    });

    testWidgets('«Annulla» non scrive niente; un modello rovinato si elenca '
        'e resta fuori con il suo oggetto, gli altri 2 si posano', (
      tester,
    ) async {
      final store = FakeWorkspaceStore();
      var file = shelf();
      final c = await pumpRoom(
        tester,
        store: store,
        extra: [
          workspaceSharePickerProvider.overrideWithValue(
            () async => (bytes: file, name: 'scaffale.brainiac3d.json'),
          ),
        ],
      );
      await settle(tester);
      await openImport(tester);
      await tester.tap(find.byKey(const ValueKey('workspace3d.share.cancel')));
      await settle(tester);
      expect(find.byKey(const ValueKey('workspace3d.share')), findsNothing);
      expect(status(tester), 'Niente messo: la stanza resta com\'era.');
      expect(store.saved, isEmpty);
      expect(store.assets, isEmpty);

      file = shelf(brokenModel: true);
      await openImport(tester);
      expect(
        find.text('Mettere «Scaffale» nella stanza? (2 oggetti)'),
        findsOneWidget,
      );
      final dropped = find.byKey(const ValueKey('workspace3d.share.dropped'));
      expect(dropped, findsOneWidget);
      // Una riga per l'oggetto lasciato fuori, con la causa.
      expect(
        find.descendant(
          of: dropped,
          matching: find.text(
            '«Vaso» resta fuori: il suo modello è cambiato dopo '
            'l\'esportazione.',
          ),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('workspace3d.share.confirm')));
      await settle(tester);
      await tester.pumpAndSettle();
      expect(ids(c), {'a', 'b'});
      expect(store.assets, isEmpty);
    });

    testWidgets('(d) la barra prende il fuoco sulla primaria: le cifre non '
        'muovono la camera, Invio mette una volta, Esc annulla e il fuoco '
        'torna alla stanza', (tester) async {
      final semantics = tester.ensureSemantics();
      final store = FakeWorkspaceStore();
      await pumpRoom(
        tester,
        store: store,
        extra: [
          workspaceSharePickerProvider.overrideWithValue(
            () async => (bytes: shelf(), name: 'scaffale.brainiac3d.json'),
          ),
        ],
      );
      await settle(tester);
      tester.takeAnnouncements();
      await openImport(tester);
      await tester.pump();

      bool focusedIn(String key) {
        final focused = FocusManager.instance.primaryFocus?.context;
        final target = find.byKey(ValueKey(key));
        if (focused == null || target.evaluate().isEmpty) return false;
        final element = target.evaluate().single;
        var inside = identical(focused, element);
        focused.visitAncestorElements((e) {
          if (identical(e, element)) inside = true;
          return !inside;
        });
        return inside;
      }

      expect(focusedIn('workspace3d.share.confirm'), isTrue);
      expect(
        tester.takeAnnouncements().map((a) => a.message).join(' '),
        endsWith('Invio mette, Esc annulla.'),
      );
      // «Annulla» a sinistra della primaria, nella stessa riga.
      final cancel = tester.getRect(
        find.byKey(const ValueKey('workspace3d.share.cancel')),
      );
      final confirm = tester.getRect(
        find.byKey(const ValueKey('workspace3d.share.confirm')),
      );
      expect(cancel.right, lessThanOrEqualTo(confirm.left));
      expect(cancel.center.dy, closeTo(confirm.center.dy, 1));

      final camera = painter(tester).camera;
      for (final key in [
        LogicalKeyboardKey.digit2,
        LogicalKeyboardKey.digit4,
        LogicalKeyboardKey.home,
        LogicalKeyboardKey.equal,
      ]) {
        await tester.sendKeyEvent(key);
        await tester.pump();
        expect(painter(tester).camera, camera, reason: '$key');
      }
      // Le frecce muovono il fuoco fra i due pulsanti, non la camera.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(painter(tester).camera, camera);
      expect(focusedIn('workspace3d.share.cancel'), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(focusedIn('workspace3d.share.confirm'), isTrue);

      // Invio sulla primaria: una volta, un lotto.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('workspace3d.share')), findsNothing);
      expect(store.saved, hasLength(1));
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'workspace3d.room',
      );

      // Di nuovo l'anteprima, poi Esc: niente scritto, il fuoco alla stanza
      // (e Esc dopo non chiude la pagina: c'è ancora la stanza).
      await openImport(tester);
      await tester.pump();
      expect(focusedIn('workspace3d.share.confirm'), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(find.byKey(const ValueKey('workspace3d.share')), findsNothing);
      expect(store.saved, hasLength(1));
      expect(status(tester), 'Niente messo: la stanza resta com\'era.');
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'workspace3d.room',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      await tester.pump();
      expect(
        painter(tester).camera,
        isNot(camera),
        reason: 'dalla stanza le cifre tornano a muovere la camera',
      );
      semantics.dispose();
    });

    testWidgets('uno schema più nuovo si rifiuta col motivo; un file troppo '
        'grande lo dice', (tester) async {
      final json = (jsonDecode(utf8.decode(shelf())) as Map)
          .cast<String, Object?>();
      json['schemaVersion'] = 7;
      Object next = Uint8List.fromList(utf8.encode(jsonEncode(json)));
      await pumpRoom(
        tester,
        extra: [
          workspaceSharePickerProvider.overrideWithValue(() async {
            final n = next;
            if (n is Exception) throw n;
            return (bytes: n as Uint8List, name: 'nuovo.brainiac3d.json');
          }),
        ],
      );
      await settle(tester);
      await openImport(tester);
      expect(find.byKey(const ValueKey('workspace3d.share')), findsNothing);
      expect(
        status(tester),
        'Questa creazione è stata salvata da una versione più nuova di '
        'BrainiacPlus (schema 7): aggiorna l\'app per aprirla.',
      );

      next = FormatException(shareTooBigWords(60 * 1048576));
      await openImport(tester);
      expect(
        status(tester),
        'Il file è troppo grande (60,0 MB, al massimo 48).',
      );
    });

    testWidgets('«Esporta…» di una voce di «Il mio catalogo»: il file con '
        'l\'oggetto e il suo modello', (tester) async {
      final store = FakeWorkspaceStore()
        ..assets[glbId] = glb
        ..assetInfos.add(AssetInfo(id: glbId, name: 'Vaso', triangles: 12))
        ..nextCatalog = CatalogLoad([
          CatalogItem(
            id: 'vaso',
            name: 'Vaso blu',
            savedAt: DateTime.utc(2026, 11, 12),
            entity: SceneEntity(
              id: 'vaso',
              name: 'Vaso blu',
              components: vase.components.values,
            ),
          ),
        ]);
      final written = <({String name, Uint8List bytes})>[];
      await pumpRoom(
        tester,
        store: store,
        extra: [
          workspaceShareSaverProvider.overrideWithValue((name, bytes) async {
            written.add((name: name, bytes: bytes));
            return '/home/x/$name';
          }),
        ],
      );
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('workspace3d.catalog')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('workspace3d.catalog.tab.mine')),
      );
      await tester.pumpAndSettle();
      final menu = find.byKey(
        const ValueKey('workspace3d.catalog.mine.menu.vaso'),
      );
      await tester.ensureVisible(menu);
      await tester.pumpAndSettle();
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('workspace3d.catalog.mine.vaso.export')),
      );
      await settle(tester);
      await tester.pumpAndSettle();

      expect(written.single.name, 'vaso-blu.brainiac3d.json');
      final read = decodeShare(written.single.bytes);
      expect(read.name, 'Vaso blu');
      expect(read.entities.single.get<MeshRef>()!.assetId, glbId);
      expect(read.models[glbId]!.bytes, glb);
      expect(
        status(tester),
        'Esportata «Vaso blu» in vaso-blu.brainiac3d.json: si apre con '
        '«Importa una creazione…».',
      );
    });
  });

  // Task 8 (O2-follow): le viste salvate della stanza, coi tasti 1-4, dal
  // menu «Vista» e a voce; il volo si ferma al primo gesto della persona.
  group('viste salvate', () {
    const rete7 = '/ws/rete7';
    AgentRef sub(String id) =>
        AgentRef(kind: AgentRefKind.project, projectPath: rete7, agentId: id);
    SceneEntity seat(String id, Vec3 pos) => SceneEntity(
      id: id,
      name: id,
      components: [
        Placement(pos: pos),
        Workstation(agent: sub(id), body: BodySpec.forAgent(sub(id))),
      ],
    );
    // In ordine di posto: dal fondo verso chi guarda, poi da sinistra.
    final gameplay = seat('gameplay', const Vec3(-2.5, 0.9, -2.5));
    final ricerca = seat('ricerca', const Vec3(2.5, 0.9, 2.5));
    List<Override> office() => [
      projectAgentsProvider.overrideWith(
        (ref, path) async => path == rete7
            ? ProjectAgentListing(
                projectExists: true,
                agents: const [
                  ProjectAgent(id: 'ricerca', name: 'Ricerca', role: 'Cerca'),
                  ProjectAgent(id: 'gameplay', name: 'Gameplay', role: 'Gioca'),
                ],
              )
            : ProjectAgentListing(projectExists: false),
      ),
      knowledgeGraphProvider.overrideWith((ref) => KnowledgeGraphController()),
      pendingForChatProvider.overrideWithValue(const []),
    ];

    final overhead = viewCamera(RoomView.overhead);

    String? status(WidgetTester tester) {
      final f = find.byKey(const ValueKey('workspace3d.status'));
      if (f.evaluate().isEmpty) return null;
      return tester.widget<Text>(f).data;
    }

    Future<void> unmount(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('2 con «riduci movimento»: un fotogramma e la camera è '
        'Dall\'alto, detto una volta', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final semantics = tester.ensureSemantics();
      await pumpRoom(tester, powerSave: false);
      tester.takeAnnouncements();

      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      await tester.pump();
      expect(painter(tester).camera, overhead);
      expect(status(tester), 'Vista: dall\'alto.');
      expect(
        [
          for (final a in tester.takeAnnouncements())
            if (a.message.startsWith('Vista')) a.message,
        ],
        ['Vista: dall\'alto.'],
      );
      semantics.dispose();
      await unmount(tester);
    });

    testWidgets('senza: un volo breve che arriva; una freccia a metà lo '
        'ferma', (tester) async {
      await pumpRoom(tester, powerSave: false);

      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      final mid = painter(tester).camera;
      expect(mid, isNot(OrbitCamera.home));
      expect(mid, isNot(overhead));
      await tester.pump(const Duration(milliseconds: 400));
      expect(painter(tester).camera, overhead);

      // Di nuovo a Ingresso, e a metà strada una freccia.
      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      final stopped = painter(tester).camera;
      await tester.pump(const Duration(milliseconds: 400));
      expect(painter(tester).camera, stopped);
      expect(painter(tester).camera, isNot(OrbitCamera.home));
      expect(painter(tester).camera.beyondOrbit, isFalse);

      // Home resta istantaneo, e ferma un volo in corso.
      await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.home);
      await tester.pump();
      expect(painter(tester).camera, OrbitCamera.home);
      await tester.pump(const Duration(milliseconds: 400));
      expect(painter(tester).camera, OrbitCamera.home);
      await unmount(tester);
    });

    testWidgets('Maiusc+2 e Ctrl+2 non sono viste', (tester) async {
      await pumpRoom(tester);
      for (final mod in [
        LogicalKeyboardKey.shiftLeft,
        LogicalKeyboardKey.controlLeft,
      ]) {
        await tester.sendKeyDownEvent(mod);
        await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
        await tester.sendKeyUpEvent(mod);
        await tester.pump();
        expect(painter(tester).camera, OrbitCamera.home, reason: '$mod');
      }
      expect(status(tester), isNull);
    });

    testWidgets('4 gira le postazioni in ordine di posto; il tastierino '
        'numerico vale uguale', (tester) async {
      await pumpRoom(
        tester,
        store: FakeWorkspaceStore(roomWith([ricerca, gameplay])),
        extra: office(),
      );
      await settle(tester);
      final first = stationCamera(gameplay.get<Placement>()!);
      final second = stationCamera(ricerca.get<Placement>()!);

      await tester.sendKeyEvent(LogicalKeyboardKey.digit4);
      await tester.pump();
      expect(painter(tester).camera, first);
      expect(status(tester), 'Vista: postazione di Gameplay.');
      await tester.sendKeyEvent(LogicalKeyboardKey.numpad4);
      await tester.pump();
      expect(painter(tester).camera, second);
      expect(status(tester), 'Vista: postazione di Ricerca.');
      await tester.sendKeyEvent(LogicalKeyboardKey.digit4);
      await tester.pump();
      expect(painter(tester).camera, first);

      await tester.sendKeyEvent(LogicalKeyboardKey.numpad3);
      await tester.pump();
      expect(painter(tester).camera, viewCamera(RoomView.core));
      expect(status(tester), 'Vista: il Core.');
    });

    testWidgets('4 a stanza vuota lo dice e non muove niente', (tester) async {
      await pumpRoom(tester);
      await settle(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit4);
      await tester.pump();
      expect(painter(tester).camera, OrbitCamera.home);
      expect(status(tester), 'Nessuna postazione nella stanza.');
    });

    testWidgets('con la Scheda aperta (il fuoco su di lei, fuori dal modulo '
        'delle domande) le cifre muovono ancora la vista', (tester) async {
      await pumpRoom(
        tester,
        store: FakeWorkspaceStore(roomWith([ricerca, gameplay])),
        extra: office(),
      );
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('workspace3d.list')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace3d.list.ricerca')));
      await settle(tester);
      expect(
        find.byKey(const ValueKey('workspace3d.card.ricerca')),
        findsOneWidget,
      );
      final focused = FocusManager.instance.primaryFocus?.context;
      var inCard = false;
      focused?.visitAncestorElements((e) {
        if (e.widget.key == const ValueKey('workspace3d.card.ricerca')) {
          inCard = true;
          return false;
        }
        return true;
      });
      expect(inCard, isTrue, reason: 'la Scheda si prende il fuoco');

      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      await tester.pump();
      expect(painter(tester).camera, viewCamera(RoomView.overhead));
      expect(
        find.byKey(const ValueKey('workspace3d.card.ricerca')),
        findsOneWidget,
        reason: 'la Scheda resta aperta',
      );
    });

    testWidgets('il menu «Vista» elenca le viste e le postazioni per nome', (
      tester,
    ) async {
      await pumpRoom(
        tester,
        store: FakeWorkspaceStore(roomWith([ricerca, gameplay])),
        extra: office(),
      );
      await settle(tester);
      expect(findTooltip('Viste della stanza (tasti 1-4)'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('workspace3d.views')));
      await tester.pumpAndSettle();
      for (final (key, words) in const [
        ('entrance', 'Ingresso'),
        ('overhead', 'Dall\'alto'),
        ('core', 'Core'),
        ('station.gameplay', 'Postazione di Gameplay'),
        ('station.ricerca', 'Postazione di Ricerca'),
        ('next', 'Postazione successiva'),
      ]) {
        expect(
          find.descendant(
            of: find.byKey(ValueKey('workspace3d.views.$key')),
            matching: find.text(words),
          ),
          findsOneWidget,
          reason: words,
        );
      }
      // In ordine di posto, come il tasto 4.
      expect(
        tester.getTopLeft(find.text('Postazione di Gameplay')).dy,
        lessThan(tester.getTopLeft(find.text('Postazione di Ricerca')).dy),
      );
      await tester.tap(find.text('Postazione di Ricerca'));
      await tester.pumpAndSettle();
      expect(painter(tester).camera, stationCamera(ricerca.get<Placement>()!));
      expect(status(tester), 'Vista: postazione di Ricerca.');

      await tester.tap(find.byKey(const ValueKey('workspace3d.views')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('workspace3d.views.overhead')),
      );
      await tester.pumpAndSettle();
      expect(painter(tester).camera, overhead);
    });

    testWidgets('a voce: «vai alla postazione di Gameplay», «vista '
        'dall\'alto»', (tester) async {
      final c = await pumpRoom(
        tester,
        store: FakeWorkspaceStore(roomWith([ricerca, gameplay])),
        extra: office(),
      );
      await settle(tester);
      Future<VoiceOutcome> speak(String text) => routeVoice(
        text,
        read: c.read,
        confirm: (_) async => false,
        send: (_) async => fail('una vista non va alla chat'),
      );

      final go = await speak('vai alla postazione di Gameplay');
      expect(go.route, VoiceRoute.command);
      expect(go.said, '');
      await tester.pump();
      expect(painter(tester).camera, stationCamera(gameplay.get<Placement>()!));
      expect(status(tester), 'Vista: postazione di Gameplay.');

      expect((await speak('vista dall\'alto')).said, '');
      await tester.pump();
      expect(painter(tester).camera, overhead);
    });

    testWidgets('l\'etichetta della stanza e il suggerimento in fondo dicono '
        'i tasti', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpRoom(tester);
      expect(
        find.bySemanticsLabel(
          RegExp('Tasti 1-4 per le viste: $kViewKeysWords'),
        ),
        findsOneWidget,
      );
      expect(
        find.text('Trascina per girare · rotella per avvicinarti'),
        findsOneWidget,
      );
      semantics.dispose();
    });
  });

  // Piano 2026-11-13, task 6: i menu della stanza si aprono sopra le barre,
  // dicono la scelta di adesso con la spunta viola, e i tasti della stanza
  // non passano attraverso un menu aperto.
  group('menu e barre (task 6)', () {
    const rete7 = '/ws/rete7';
    AgentRef sub(String id) =>
        AgentRef(kind: AgentRefKind.project, projectPath: rete7, agentId: id);
    List<Override> office(List<String> ids) => [
      projectAgentsProvider.overrideWith(
        (ref, path) async => path == rete7
            ? ProjectAgentListing(
                projectExists: true,
                agents: [
                  for (final id in ids)
                    ProjectAgent(id: id, name: id, role: 'Lavora'),
                ],
              )
            : ProjectAgentListing(projectExists: false),
      ),
      knowledgeGraphProvider.overrideWith((ref) => KnowledgeGraphController()),
      pendingForChatProvider.overrideWithValue(const []),
    ];

    Future<void> resize(WidgetTester tester, Size size) async {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
    }

    /// Il fondo della voce più bassa di un menu aperto, più l'imbottitura
    /// del menu (8 px).
    double menuBottom(WidgetTester tester, Iterable<String> keys) =>
        [
          for (final k in keys)
            if (find.byKey(ValueKey(k)).evaluate().isNotEmpty)
              tester.getRect(find.byKey(ValueKey(k))).bottom,
        ].reduce(math.max) +
        8;

    bool checkedIn(WidgetTester tester, String key) => find
        .descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byIcon(AppIcons.check),
        )
        .evaluate()
        .isNotEmpty;

    testWidgets('(e) a 520 px la testata sta nella riga: «Catalogo» ed '
        '«Elenco» col segno e il nome nel suggerimento', (tester) async {
      await pumpRoom(
        tester,
        store: FakeWorkspaceStore(
          roomWith([cube('cubo', const Vec3(1.5, 0.25, 1.5), name: 'Cubo')]),
        ),
      );
      await resize(tester, const Size(520, 800));
      await settle(tester);
      expect(tester.takeException(), isNull);
      final catalog = find.byKey(const ValueKey('workspace3d.catalog'));
      final list = find.byKey(const ValueKey('workspace3d.list'));
      expect(tester.widget<IconButton>(catalog).tooltip, 'Catalogo');
      expect(tester.widget<IconButton>(list).tooltip, 'Elenco');
      expect(tester.getRect(list).right, lessThanOrEqualTo(520));
      await tester.tap(list);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('workspace3d.panel')), findsOneWidget);
    });

    for (final size in const [Size(1440, 900), Size(1000, 700)]) {
      testWidgets('(a, e) a ${size.width.toInt()}: «Altro» si apre sopra la '
          'barra di modifica, «Vista» sopra il piede; la testata non va in '
          'overflow', (tester) async {
        await pumpRoom(
          tester,
          store: FakeWorkspaceStore(
            roomWith([cube('cubo', const Vec3(1.5, 0.25, 1.5), name: 'Cubo')]),
          ),
        );
        await resize(tester, size);
        await settle(tester);
        await tester.tap(find.byKey(const ValueKey('workspace3d.list')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('workspace3d.list.cubo')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final bar = tester.getRect(
          find.byKey(const ValueKey('workspace3d.editbar')),
        );
        await tester.tap(find.byKey(const ValueKey('workspace3d.edit.more')));
        await tester.pumpAndSettle();
        const altro = [
          'workspace3d.edit.rename',
          'workspace3d.edit.label',
          'workspace3d.edit.duplicate',
          'workspace3d.edit.save',
        ];
        expect(menuBottom(tester, altro), lessThanOrEqualTo(bar.top));
        expect(
          tester.getRect(find.byKey(ValueKey(altro.first))).top,
          greaterThanOrEqualTo(0),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('workspace3d.edit.rename')),
          findsNothing,
        );
        // Esc ha chiuso il menu, non la pagina né la scelta.
        expect(find.byKey(const ValueKey('workspace3d.editbar')), findsOne);

        final views = tester.getRect(
          find.byKey(const ValueKey('workspace3d.views')),
        );
        await tester.tap(find.byKey(const ValueKey('workspace3d.views')));
        await tester.pumpAndSettle();
        expect(
          menuBottom(tester, const [
            'workspace3d.views.entrance',
            'workspace3d.views.next',
          ]),
          lessThanOrEqualTo(views.top),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
      });
    }

    testWidgets('(b) «Vista» dopo il 2: «Dall\'alto» con la spunta; dopo un '
        'trascinamento nessuna; con il menu aperto il 2 non muove la camera', (
      tester,
    ) async {
      await pumpRoom(tester);
      await settle(tester);
      // All'apertura la camera è all'Ingresso.
      await tester.tap(find.byKey(const ValueKey('workspace3d.views')));
      await tester.pumpAndSettle();
      expect(checkedIn(tester, 'workspace3d.views.entrance'), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace3d.views')));
      await tester.pumpAndSettle();
      expect(checkedIn(tester, 'workspace3d.views.overhead'), isTrue);
      expect(checkedIn(tester, 'workspace3d.views.entrance'), isFalse);
      // La scelta di adesso si dice a Orca, la scorciatoia no.
      final handle = tester.ensureSemantics();
      expect(find.bySemanticsLabel('Dall\'alto, scelta'), findsOneWidget);
      handle.dispose();

      // Con il menu aperto, le cifre sono del menu: la camera resta.
      final camera = painter(tester).camera;
      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      await tester.pumpAndSettle();
      expect(painter(tester).camera, camera);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      await tester.dragFrom(const Offset(300, 400), const Offset(-80, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace3d.views')));
      await tester.pumpAndSettle();
      for (final v in RoomView.values) {
        expect(checkedIn(tester, 'workspace3d.views.${v.name}'), isFalse);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      // «Ingresso» riporta la spunta all'Ingresso.
      await tester.tap(find.byKey(const ValueKey('workspace3d.home')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace3d.views')));
      await tester.pumpAndSettle();
      expect(checkedIn(tester, 'workspace3d.views.entrance'), isTrue);
    });

    testWidgets('(b) con 12 postazioni a 1000 × 700 il menu «Vista» sta nella '
        'finestra e scorre; la postazione raggiunta ha la spunta', (
      tester,
    ) async {
      final ids = [for (var i = 0; i < 12; i++) 'agente-$i'];
      // I posti di «Disponi l'ufficio»: dodici che il validatore accetta.
      final places = officeSeats(ids.length);
      final seats = [
        for (final (i, id) in ids.indexed)
          SceneEntity(
            id: id,
            name: id,
            components: [
              places[i],
              Workstation(agent: sub(id), body: BodySpec.forAgent(sub(id))),
            ],
          ),
      ];
      await pumpRoom(
        tester,
        store: FakeWorkspaceStore(roomWith(seats)),
        extra: office(ids),
      );
      await resize(tester, const Size(1000, 700));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('workspace3d.views')));
      await tester.pumpAndSettle();
      final first = tester.getRect(
        find.byKey(const ValueKey('workspace3d.views.entrance')),
      );
      expect(first.top, greaterThanOrEqualTo(0));
      // Al più il 60 % della finestra: le ultime voci si raggiungono
      // scorrendo.
      final views = tester.getRect(
        find.byKey(const ValueKey('workspace3d.views')),
      );
      final list = tester.getRect(
        find
            .ancestor(
              of: find.byKey(const ValueKey('workspace3d.views.entrance')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(list.height, lessThanOrEqualTo(700 * 0.6));
      expect(list.bottom, lessThanOrEqualTo(views.top));
      final next = find.byKey(const ValueKey('workspace3d.views.next'));
      // «Postazione successiva» è in fondo, fuori dalla vista: si scorre.
      expect(tester.getRect(next).top, greaterThan(list.bottom));
      await tester.scrollUntilVisible(
        next,
        80,
        scrollable: find
            .ancestor(
              of: find.byKey(const ValueKey('workspace3d.views.entrance')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(tester.getRect(next).bottom, lessThanOrEqualTo(views.top));
      await tester.tap(
        find.byKey(const ValueKey('workspace3d.views.station.agente-5')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace3d.views')));
      await tester.pumpAndSettle();
      final row = find.byKey(
        const ValueKey('workspace3d.views.station.agente-5'),
      );
      await tester.scrollUntilVisible(
        row,
        80,
        scrollable: find
            .ancestor(of: row, matching: find.byType(Scrollable))
            .first,
      );
      expect(checkedIn(tester, 'workspace3d.views.station.agente-5'), isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets(
      '(c) «Qualità: Piena»; scelta «Bilanciata»: un solo annuncio '
      '«Qualità: bilanciata.», la spunta è viola e non il verde di «finito»',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpRoom(tester, powerSave: false, window: roomy);
        await settle(tester);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('workspace3d.quality')),
            matching: find.text('Qualità: '),
          ),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('workspace3d.quality')));
        await tester.pumpAndSettle();
        final check = tester.widget<Icon>(
          find.descendant(
            of: find.byKey(const ValueKey('workspace3d.quality.auto')),
            matching: find.byIcon(AppIcons.check),
          ),
        );
        expect(check.color, isNot(HudTheme.ok));
        expect(check.color, HudTheme.violetSoft);
        // Le spiegazioni parlano di animazioni, non di «segni vivi».
        expect(find.textContaining('segni vivi'), findsNothing);
        expect(find.textContaining('animazioni a 30 fotogrammi'), findsOne);
        // «· scelta» solo per Orca.
        expect(find.textContaining('· scelta'), findsNothing);
        expect(
          find.bySemanticsLabel(RegExp('^Automatico, scelta')),
          findsOneWidget,
        );

        tester.takeAnnouncements();
        await tester.tap(
          find.byKey(const ValueKey('workspace3d.quality.balanced')),
        );
        await tester.pumpAndSettle();
        expect(
          [
            for (final a in tester.takeAnnouncements())
              if (a.message.startsWith('Qualità')) a.message,
          ],
          ['Qualità: bilanciata.'],
        );
        semantics.dispose();
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
      },
    );
  });
}

class _SlowStore extends FakeWorkspaceStore {
  _SlowStore(super.load);

  @override
  Future<void> save(WorkspaceState state) async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await super.save(state);
  }
}

/// Una lettura che finisce quando il test lo dice.
class _GatedLoad extends FakeWorkspaceStore {
  final Future<WorkspaceLoad> gate;

  _GatedLoad(this.gate);

  @override
  Future<WorkspaceLoad> load() => gate;
}

/// La stanza si salva, la cronologia no.
class _FailingLogStore extends FakeWorkspaceStore {
  @override
  Future<void> log({
    required int seq,
    required String author,
    required String reason,
    required Map<String, Object?> event,
  }) async => throw const FileSystemException(
    'Cannot write',
    '/x',
    OSError('Permission denied', 13),
  );
}

/// Un PNG di un pixel.
const _onePixelPng =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA'
    '60e6kgAAAABJRU5ErkJggg==';
