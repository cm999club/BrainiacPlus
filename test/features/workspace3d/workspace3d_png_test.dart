// PNG della stanza su richiesta, per guardarla senza aprire l'app:
//
//   WORKSPACE3D_PNG=<cartella> flutter test \
//     test/features/workspace3d/workspace3d_png_test.dart
//
// Senza la variabile il test non fa niente.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/agent_renames_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/interaction_broker_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/project_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/autopilot_meter.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent_listing.dart';
import 'package:brainiac_plus/features/ai_assistant/models/task_event.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ask_tool.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/file_checkpoint.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_metrics_provider.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/voice/voice_router.dart';
import 'package:brainiac_plus/features/workspace3d/assets/glb_reader.dart';
import 'package:brainiac_plus/features/workspace3d/assets/texture_decode.dart';
import 'package:brainiac_plus/features/workspace3d/data/personal_catalog.dart';
import 'package:brainiac_plus/features/workspace3d/data/rooms_index.dart';
import 'package:brainiac_plus/features/workspace3d/data/share_file.dart';
import 'package:brainiac_plus/features/workspace3d/scene/editing.dart'
    show officeSeats;
import 'package:brainiac_plus/features/workspace3d/providers/rooms_provider.dart';
import 'package:brainiac_plus/features/workspace3d/data/workspace_store.dart';
import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/office/presence.dart';
import 'package:brainiac_plus/features/workspace3d/providers/office_presence_provider.dart';
import 'package:brainiac_plus/features/workspace3d/providers/room_look_provider.dart';
import 'package:brainiac_plus/features/workspace3d/providers/workspace_scene_provider.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_camera.dart'
    show OrbitCamera;
import 'package:brainiac_plus/features/workspace3d/render/room_look.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_painter.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_quality.dart'
    show RoomQualityChoice, kLightNavHold;
import 'package:brainiac_plus/features/workspace3d/render/room_views.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/layers.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_ops.dart';
import 'package:brainiac_plus/features/workspace3d/scene/wall_panels.dart';
import 'package:brainiac_plus/features/workspace3d/providers/room_agent_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/services/room_tool.dart';
import 'package:brainiac_plus/features/workspace3d/screens/workspace3d_screen.dart';
import 'package:brainiac_plus/features/workspace3d/widgets/room_dialog.dart'
    show RoomMenuButton;
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../dashboard/dashboard_fakes.dart';
import '../dashboard/dashboard_png.dart';
import 'assets/glb_fixtures.dart';
import 'fake_live_metrics.dart';
import 'fake_workspace_store.dart';

void main() {
  final dir = Platform.environment['WORKSPACE3D_PNG'];

  // Una volta per il file: caricati dentro un secondo testWidgets, i font
  // aspettano un futuro che il tempo finto non completa mai.
  setUpAll(() async {
    if (dir != null) await loadDashboardPngFonts();
  });

  testWidgets('PNG della stanza', (tester) async {
    if (dir == null) return;
    SharedPreferences.setMockInitialValues({});
    const frame = ValueKey('workspace3d.png');
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final container = ProviderContainer(
      overrides: [
        ...dashboardShellOverrides(),
        ambientLevelProvider.overrideWith((ref) => const Stream.empty()),
        workspaceStoreProvider.overrideWithValue(
          FakeWorkspaceStore(WorkspaceLoad(_furnished())),
        ),
        // Un modello «importato»: un cubo verde acqua dal file.
        workspaceModelPickerProvider.overrideWithValue(
          () async => (
            bytes: cubeGlb(side: 0.7, color: const [0.2, 0.8, 0.7, 1]),
            name: 'Cubo_importato.glb',
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: RepaintBoundary(
          key: frame,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            darkTheme: AppTheme.darkTheme,
            themeMode: ThemeMode.dark,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: const Workspace3dScreen(),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));

    Future<void> shot(String name) async {
      // La stanza ferma: un passo di camera va sullo schermo al fotogramma
      // dopo, e il pieno dettaglio torna `kLightNavHold` più tardi (la
      // navigazione leggera non va in foto).
      await tester.pump();
      await tester.pump(kLightNavHold + const Duration(milliseconds: 100));
      await tester.runAsync(() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(frame),
        );
        final image = await boundary.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File(
          p.join(dir, 'workspace3d-$name.png'),
        ).writeAsBytesSync(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }

    await shot('home');

    // Catalogo → Importa: il modello entra, scelto, con la sua barra.
    await tester.tap(find.byKey(const ValueKey('workspace3d.catalog')));
    await tester.pumpAndSettle();
    await shot('catalogo');
    // I modelli hanno la loro scheda.
    await tester.tap(
      find.byKey(const ValueKey('workspace3d.catalog.tab.models')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('workspace3d.catalog.import')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    await shot('modifica');
    await tester.tap(find.byKey(const ValueKey('workspace3d.edit.done')));
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await shot('girata');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 3));
  });

  // Le stanze d'esempio: tre progetti ipotetici, ognuno con la sua stanza,
  // il suo aspetto, il suo sfondo e la sua squadra; i corpi sono i modelli
  // `.glb` di `WORKSPACE3D_AVATARS` (scaricati a parte, mai nel repository)
  // quando il lettore li accetta.
  testWidgets('PNG delle stanze d\'esempio', (tester) async {
    final avatarDir = Platform.environment['WORKSPACE3D_AVATARS'];
    if (dir == null || avatarDir == null) return;
    SharedPreferences.setMockInitialValues({});
    const frame = ValueKey('workspace3d.png');
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final store = FakeWorkspaceStore();
    // Gli avatar che il lettore accetta, per nome di file.
    final avatars = <String, String>{};
    final report = StringBuffer();
    for (final file
        in Directory(avatarDir).listSync().whereType<File>().toList()
          ..sort((a, b) => a.path.compareTo(b.path))) {
      if (!file.path.endsWith('.glb')) continue;
      final name = p.basename(file.path);
      try {
        final bytes = file.readAsBytesSync();
        // Come lo store vero: lettura, texture decodificate, rifinitura.
        final raw = readGlbRaw(bytes);
        final textures = await tester.runAsync(
          () => decodeModelTextures(raw.images),
        );
        store.prepared[sha256.convert(bytes).toString()] = finishModel(
          raw,
          textures: textures ?? const {},
        );
        final read = await store.importAsset(bytes, name);
        avatars[name] = read.info.id;
        final m = read.model;
        report.writeln(
          '$name: letto, ${m.triangles} triangoli'
          '${m.simplified ? ' (da ${m.sourceTriangles})' : ''}, '
          '${m.size.x.toStringAsFixed(2)} × ${m.size.y.toStringAsFixed(2)} × '
          '${m.size.z.toStringAsFixed(2)} m, '
          '${raw.images.length} texture (${textures?.length ?? 0} lette), '
          '${m.parts.where((q) => q.colors != null).length}/${m.parts.length} '
          'pezzi coi colori sui vertici',
        );
      } catch (e) {
        report.writeln('$name: rifiutato ($e)');
      }
    }
    File(p.join(dir, 'avatar-prova.txt')).writeAsStringSync('$report');

    WorkspaceState team(String project, List<(String, String?)> agents) {
      final seats = officeSeats(agents.length);
      var s = WorkspaceState.empty;
      for (final (i, (id, avatar)) in agents.indexed) {
        final agent = AgentRef(
          kind: AgentRefKind.project,
          projectPath: project,
          agentId: id,
        );
        s = s.withUserOp(
          AddEntity(
            SceneEntity(
              id: 'postazione-$id',
              name: id,
              components: [
                seats[i],
                Workstation(
                  agent: agent,
                  body: BodySpec.forAgent(
                    agent,
                  ).withAvatar(avatar == null ? null : avatars[avatar]),
                  desk: DeskStyle.values[i % DeskStyle.values.length],
                ),
              ],
            ),
          ),
        );
      }
      return s;
    }

    final backgrounds = <String, String>{};
    for (final file in Directory(avatarDir).listSync().whereType<File>()) {
      if (!file.path.endsWith('.png') && !file.path.endsWith('.jpg')) continue;
      backgrounds[p.basenameWithoutExtension(file.path)] = await store
          .importBackground(file.readAsBytesSync());
    }

    // Alle pareti della prima stanza i widget della plancia, vivi.
    WorkspaceState withPanels(WorkspaceState s) {
      const panels = [
        ('projects', Wall.back, -1.2),
        ('recap', Wall.back, 1.2),
        ('autonomy', Wall.left, 0.0),
        ('quickActions', Wall.right, 0.0),
      ];
      for (final (type, wall, along) in panels) {
        const panel = WallPanel('x', width: 2.0);
        s = s.withUserOp(
          AddEntity(
            SceneEntity(
              id: 'pannello-${type.toLowerCase()}',
              components: [
                hugWall(
                  Placement(
                    pos: wall == Wall.back
                        ? Vec3(along, 2.1, 0)
                        : Vec3(0, 2.1, along),
                  ),
                  panel,
                  wall: wall,
                ),
                WallPanel(type, width: 2.0),
              ],
            ),
          ),
        );
      }
      return s;
    }

    store.room(
      'app',
      WorkspaceLoad(
        withPanels(
          team('/home/u/progetti/BrainiacPlus', const [
            ('architetto', 'RobotExpressive.glb'),
            ('revisore', 'BrainStem.glb'),
            ('tester', 'RiggedFigure.glb'),
            ('grafico', 'Soldier.glb'),
            ('documentalista', null),
          ]),
        ),
      ),
    );
    store.room(
      'sito',
      WorkspaceLoad(
        team('/home/u/progetti/sito-vetrina', const [
          ('copywriter', 'CesiumMan.glb'),
          ('seo', 'RobotExpressive.glb'),
          ('frontend', 'Michelle.glb'),
        ]),
      ),
    );
    store.room(
      'video',
      WorkspaceLoad(
        team('/home/u/progetti/spot-video', const [
          ('regista', 'BrainStem.glb'),
          ('montatore', 'Xbot.glb'),
          ('doppiatore', 'Soldier.glb'),
          ('colorist', 'RiggedFigure.glb'),
        ]),
      ),
    );
    store.nextRooms = RoomsLoad(
      RoomsIndex([
        RoomInfo.main,
        const RoomInfo(
          id: 'app',
          name: 'BrainiacPlus',
          projectPath: '/home/u/progetti/BrainiacPlus',
          look: RoomLookId.neon,
        ),
        RoomInfo(
          id: 'sito',
          name: 'Sito vetrina',
          projectPath: '/home/u/progetti/sito-vetrina',
          look: RoomLookId.studio,
          background: backgrounds['sfondo-tramonto'],
        ),
        RoomInfo(
          id: 'video',
          name: 'Spot video',
          projectPath: '/home/u/progetti/spot-video',
          look: RoomLookId.notte,
          background: backgrounds['sfondo-aurora'],
        ),
      ], current: 'app'),
      exists: true,
    );

    final container = ProviderContainer(
      overrides: [
        ...dashboardShellOverrides(),
        ambientLevelProvider.overrideWith((ref) => const Stream.empty()),
        workspaceStoreProvider.overrideWithValue(store),
        knowledgeGraphProvider.overrideWith(
          (ref) => KnowledgeGraphController(),
        ),
        pendingForChatProvider.overrideWithValue(const []),
        // I progetti ipotetici «esistono», con la squadra delle postazioni.
        projectAgentsProvider.overrideWith(
          (ref, path) async => ProjectAgentListing(
            projectExists: true,
            agents: [
              for (final room in store.rooms.values)
                for (final e in resolve(room.next.state).entities.values)
                  if (e.get<Workstation>()?.agent case final a?
                      when a.projectPath == path && a.agentId != null)
                    ProjectAgent(
                      id: a.agentId!,
                      name:
                          a.agentId![0].toUpperCase() + a.agentId!.substring(1),
                      role: 'Agente del progetto',
                    ),
            ],
          ),
        ),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: RepaintBoundary(
          key: frame,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            darkTheme: AppTheme.darkTheme,
            themeMode: ThemeMode.dark,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: const Workspace3dScreen(),
          ),
        ),
      ),
    );
    Future<void> shot(String name) async {
      // Lo sfondo si decodifica fuori dal tempo finto.
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump(kLightNavHold + const Duration(milliseconds: 100));
      await tester.runAsync(() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(frame),
        );
        final image = await boundary.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File(
          p.join(dir, 'workspace3d-stanza-$name.png'),
        ).writeAsBytesSync(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }

    await tester.pump(const Duration(milliseconds: 400));
    await shot('app');
    // L'agente propone dal suo strumento, la persona rivede e accetta.
    final desk = container.read(
      Provider<RoomDesk>((ref) => ProviderRoomDesk(ref)),
    );
    final proposed = await tester.runAsync(
      () => desk.propose(
        opsJson:
            '[{"op":"add","id":"lampada","name":"Lampada","shape":"cylinder",'
            '"size":[0.25,1.1,0.25],"pos":[-0.9,0.55,3.3],"color":"amber",'
            '"glow":0.8,"label":"Luce"},'
            '{"op":"add","id":"pianta","name":"Pianta","shape":"sphere",'
            '"size":[0.6,0.6,0.6],"pos":[0.9,0.3,3.3],"color":"ok"}]',
        rationale: 'Una luce e una pianta davanti al Core, per l\'ingresso',
        model: 'llamacpp · qwen3.8-27b',
      ),
    );
    expect(proposed!.ok, isTrue, reason: proposed.text);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('workspace3d.proposals')));
    await tester.pumpAndSettle();
    await shot('proposte');
    await tester.tap(find.widgetWithText(FilledButton, 'Accetta'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await shot('accettata');
    for (final id in ['sito', 'video']) {
      await container.read(roomsProvider.notifier).open(id);
      await tester.pump();
      await shot(id);
    }
    // Il menu delle stanze, aperto.
    await tester.tap(find.byKey(const ValueKey('workspace3d.rooms')));
    await tester.pumpAndSettle();
    await shot('menu');
    // «Tutte le stanze»: le quattro insieme.
    await tester.tap(find.byKey(const ValueKey('workspace3d.rooms.all')));
    await tester.pumpAndSettle();
    await shot('tutte');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 3));
    container.dispose();
  });

  testWidgets('PNG dei temi della stanza', (tester) async {
    if (dir == null) return;
    SharedPreferences.setMockInitialValues({});
    const frame = ValueKey('workspace3d.png');
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    for (final (label, state) in [
      ('stanza', _furnished()),
      ('ufficio', _office()),
    ]) {
      final container = ProviderContainer(
        overrides: [
          ...dashboardShellOverrides(),
          ambientLevelProvider.overrideWith((ref) => const Stream.empty()),
          workspaceStoreProvider.overrideWithValue(
            FakeWorkspaceStore(WorkspaceLoad(state)),
          ),
          knowledgeGraphProvider.overrideWith(
            (ref) => KnowledgeGraphController(),
          ),
          pendingForChatProvider.overrideWithValue(const []),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: RepaintBoundary(
            key: frame,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              darkTheme: AppTheme.darkTheme,
              themeMode: ThemeMode.dark,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: const Workspace3dScreen(),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      for (final id in RoomLookId.values) {
        await container.read(legacyRoomLookProvider.notifier).choose(id);
        await tester.pump();
        await tester.pump(kLightNavHold + const Duration(milliseconds: 100));
        await tester.runAsync(() async {
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(frame),
          );
          final image = await boundary.toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          File(
            p.join(dir, 'workspace3d-tema-$label-${id.name}.png'),
          ).writeAsBytesSync(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 3));
      container.dispose();
    }
  });

  testWidgets('PNG dell\'ufficio: tre postazioni diverse', (tester) async {
    if (dir == null) return;
    SharedPreferences.setMockInitialValues({});
    const frame = ValueKey('workspace3d.png');
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final container = ProviderContainer(
      overrides: [
        ...dashboardShellOverrides(),
        ambientLevelProvider.overrideWith((ref) => const Stream.empty()),
        workspaceStoreProvider.overrideWithValue(
          FakeWorkspaceStore(WorkspaceLoad(_office())),
        ),
        // Il progetto della foto, con i suoi due sottoagenti: le postazioni
        // risultano sedute, non «Non trovato».
        projectAgentsProvider.overrideWith(
          (ref, path) async => path == _officeProject
              ? ProjectAgentListing(
                  projectExists: true,
                  agents: const [
                    ProjectAgent(
                      id: 'grafico',
                      name: 'Grafico',
                      role: 'Disegna icone e schermate',
                      folders: ['assets'],
                    ),
                    ProjectAgent(
                      id: 'revisore',
                      name: 'Revisore',
                      role: 'Rilegge il codice e propone correzioni',
                      folders: ['lib', 'test'],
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
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: RepaintBoundary(
          key: frame,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            darkTheme: AppTheme.darkTheme,
            themeMode: ThemeMode.dark,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: const Workspace3dScreen(),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    // Tutte e tre nella stanza: una foto senza postazioni non prova niente.
    expect(
      container
          .read(workspaceSceneProvider)
          .drawable
          .where((e) => e.get<Workstation>() != null),
      hasLength(3),
    );

    Future<void> shot(String name) async {
      // La stanza ferma: un passo di camera va sullo schermo al fotogramma
      // dopo, e il pieno dettaglio torna `kLightNavHold` più tardi (la
      // navigazione leggera non va in foto).
      await tester.pump();
      await tester.pump(kLightNavHold + const Duration(milliseconds: 100));
      await tester.runAsync(() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(frame),
        );
        final image = await boundary.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File(
          p.join(dir, 'workspace3d-$name.png'),
        ).writeAsBytesSync(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }

    await shot('ufficio');
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    }
    await shot('ufficio-girata');

    // La Scheda del revisore, aperta dalla striscia «Ufficio».
    await tester.tap(
      find.byKey(const ValueKey('workspace3d.office.postazione-revisore')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('workspace3d.card')), findsOneWidget);
    await shot('ufficio-scheda');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 3));
  });

  testWidgets('PNG del primo ingresso e delle creazioni', (tester) async {
    if (dir == null) return;
    SharedPreferences.setMockInitialValues({});
    const frame = ValueKey('workspace3d.png');
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final written = <String>[];

    Future<void> resize(Size size) async {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
    }

    /// Una stanza nuova, con il suo contenitore: quella di prima si smonta.
    Future<ProviderContainer> room(
      FakeWorkspaceStore store, {
      List<Override> extra = const [],
    }) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 3));
      final container = ProviderContainer(
        overrides: [
          ...dashboardShellOverrides(),
          ambientLevelProvider.overrideWith((ref) => const Stream.empty()),
          workspaceStoreProvider.overrideWithValue(store),
          // La stessa squadra anche per rete7, il progetto che «Disponi
          // l'ufficio…» trova nella lista dei progetti.
          projectAgentsProvider.overrideWith(
            (ref, path) async => path == _officeProject || path == '/ws/rete7'
                ? ProjectAgentListing(projectExists: true, agents: _crew)
                : ProjectAgentListing(projectExists: true),
          ),
          knowledgeGraphProvider.overrideWith(
            (ref) => KnowledgeGraphController(),
          ),
          pendingForChatProvider.overrideWithValue(const []),
          ...extra,
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: RepaintBoundary(
            key: frame,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              darkTheme: AppTheme.darkTheme,
              themeMode: ThemeMode.dark,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: const Workspace3dScreen(),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      return container;
    }

    Future<void> shot(String name) async {
      // La stanza ferma: un passo di camera va sullo schermo al fotogramma
      // dopo, e il pieno dettaglio torna `kLightNavHold` più tardi (la
      // navigazione leggera non va in foto).
      await tester.pump();
      await tester.pump(kLightNavHold + const Duration(milliseconds: 100));
      final path = p.join(dir, 'workspace3d-$name.png');
      await tester.runAsync(() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(frame),
        );
        final image = await boundary.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File(path).writeAsBytesSync(bytes!.buffer.asUint8List());
        image.dispose();
      });
      written.add(path);
    }

    Future<void> tapKey(String key) async {
      final finder = find.byKey(ValueKey(key));
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pumpAndSettle();
    }

    Future<void> escape() async {
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }

    // 1. Il primo ingresso: la stanza vuota con la card di benvenuto.
    await resize(const Size(1440, 900));
    await room(FakeWorkspaceStore());
    expect(find.byKey(const ValueKey('workspace3d.welcome')), findsOneWidget);
    await shot('primo-1440');
    await resize(const Size(1000, 700));
    await shot('primo-1000');

    // «Disponi l'ufficio…»: la squadra di rete7 in fantasma e la domanda;
    // poi confermata.
    await resize(const Size(1440, 900));
    await tapKey('workspace3d.welcome.arrange');
    await tapKey('workspace3d.arrange.project./ws/rete7');
    expect(find.byKey(const ValueKey('workspace3d.arrange')), findsOneWidget);
    await shot('disponi-anteprima');
    await tapKey('workspace3d.arrange.confirm');
    expect(find.byKey(const ValueKey('workspace3d.arrange')), findsNothing);
    await shot('disponi-messo');

    // 2. Le creazioni: un cubo con «Libri», una lampada col valore vivo,
    // una postazione; «Il mio catalogo» con due elementi.
    await resize(const Size(1440, 900));
    final made = FakeWorkspaceStore(_creations())
      ..nextCatalog = CatalogLoad([
        _saved('scaffale', 'Scaffale dei libri', const [
          Placement(pos: Vec3(0, 0.25, 2.5)),
          Shape(size: Vec3(1.2, 0.5, 0.4)),
          Finish(token: HudToken.violet, emissive: 0.25),
          Label3d('Libri'),
        ]),
        _saved('lampada-cpu', 'Lampada della CPU', const [
          Placement(pos: Vec3(0, 0.7, 2.5)),
          Shape(shape: ShapeKind.cylinder, size: Vec3(0.3, 1.4, 0.3)),
          Finish(token: HudToken.accent),
          DataBinding(
            source: BindingSource.cpu,
            target: BindingTarget.labelText,
          ),
        ]),
      ]);
    await room(
      made,
      extra: [systemMetricsProvider.overrideWith((ref) => FakeLiveMetrics(38))],
    );
    await tapKey('workspace3d.catalog');
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    await tapKey('workspace3d.catalog.tab.mine');
    expect(
      find.byKey(const ValueKey('workspace3d.catalog.mine.scaffale')),
      findsOneWidget,
    );
    await shot('catalogo-nuovo');
    await escape();

    // La barra a gruppi col menu «Altro» aperto su un cubo.
    await tapKey('workspace3d.list');
    await tapKey('workspace3d.list.cubo');
    await tapKey('workspace3d.edit.more');
    expect(find.byKey(const ValueKey('workspace3d.edit.label')), findsOne);
    await shot('altro');
    await escape();

    await tapKey('workspace3d.edit.color');
    await tapKey('workspace3d.color.violet');
    await shot('colore');
    await tapKey('workspace3d.color.cancel');
    await tapKey('workspace3d.edit.done');

    // Le scritte: «Libri» sul cubo, il valore vivo sulla lampada.
    expect(find.byKey(const ValueKey('workspace3d.label.cubo')), findsOne);
    expect(find.byKey(const ValueKey('workspace3d.live.lampada')), findsOne);
    await shot('scritta');

    // Due oggetti scelti insieme (Maiusc+tocco): la barra del gruppo e i
    // due contorni; poi l'Elenco con «Svuota la stanza…» in basso.
    final roomRect = tester.getRect(
      find.byKey(const ValueKey('workspace3d.far')),
    );
    for (final v in const [Vec3(-2.4, 0.25, 1.8), Vec3(2.4, 0.7, 1.8)]) {
      final at = OrbitCamera.home.project(v, roomRect.width, roomRect.height)!;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tapAt(roomRect.topLeft + Offset(at.x, at.y));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
    }
    expect(find.byKey(const ValueKey('workspace3d.multi')), findsOneWidget);
    await shot('gruppo');
    await escape();
    await tapKey('workspace3d.list');
    expect(find.byKey(const ValueKey('workspace3d.list.clear')), findsOne);
    await shot('elenco-svuota');
    await escape();

    // La Scheda a 1000 × 700, con una bozza e «Affida» in vista.
    await resize(const Size(1000, 700));
    await tapKey('workspace3d.office.postazione-revisore');
    await tester.enterText(
      find.byKey(const ValueKey('workspace3d.card.prompt')),
      'Rileggi lib/ e proponi tre correzioni',
    );
    await tester.pumpAndSettle();
    final give = tester.getRect(
      find.byKey(const ValueKey('workspace3d.card.give')),
    );
    expect(
      (Offset.zero & const Size(1000, 700)).contains(give.bottomRight),
      isTrue,
    );
    await shot('scheda-1000');

    // 3. Sola lettura: il banner e il pannello «Avvisi» aperto.
    await resize(const Size(1440, 900));
    await room(
      FakeWorkspaceStore(
        WorkspaceLoad(
          WorkspaceState.empty,
          notices: const [
            'Il file delle tue modifiche: è di una versione più nuova '
                '(schema 2, questa app legge fino a 1).',
            'La cronologia delle modifiche non si scrive: il disco è pieno. '
                'La stanza si salva lo stesso. (3 volte)',
          ],
          readOnlyReason: ReadOnlyReason.newerSchema,
        ),
      ),
    );
    expect(find.byKey(const ValueKey('workspace3d.readonly')), findsOneWidget);
    await tapKey('workspace3d.notice');
    expect(find.text('Avvisi'), findsOneWidget);
    await shot('sola-lettura');
    await escape();

    // 4. L'ufficio affollato: sei postazioni, due «Generalista», una ferma
    // col motore spento; la striscia in ordine di urgenza.
    await room(
      FakeWorkspaceStore(_crowded()),
      extra: [
        officePresenceProvider.overrideWithValue({
          _ref('revisore'): const AgentPresence(
            PresenceKind.failed,
            line:
                'ClientException with SocketException: Connection refused '
                '(OS Error: Connection refused, errno = 111), address = '
                '127.0.0.1, port = 52314, '
                'uri=http://127.0.0.1:8081/v1/chat/completions',
          ),
          _ref('grafico'): const AgentPresence(
            PresenceKind.working,
            step: 12,
            phase: 'scrive',
          ),
          _ref('tester'): const AgentPresence(
            PresenceKind.queued,
            queuePosition: 1,
          ),
          _ref('scrittore'): const AgentPresence(
            PresenceKind.needsYou,
            line: 'Uso Postgres o SQLite?',
          ),
          const AgentRef(
            kind: AgentRefKind.generalist,
            projectPath: _officeProject,
          ): const AgentPresence(
            PresenceKind.done,
          ),
        }),
      ],
    );
    expect(
      find.descendant(
        of: find.byKey(
          const ValueKey('workspace3d.office.generalista-atlante'),
        ),
        matching: find.text('Generalista · atlante'),
      ),
      findsOneWidget,
    );
    await shot('ufficio-affollato');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 3));

    // Le tredici foto ci sono, e non sono vuote.
    expect(written, hasLength(13));
    for (final path in written) {
      expect(File(path).lengthSync(), greaterThan(10 * 1024), reason: path);
    }
  });

  testWidgets('PNG del giro dei concorrenti', (tester) async {
    if (dir == null) return;
    SharedPreferences.setMockInitialValues({});
    const frame = ValueKey('workspace3d.png');
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final written = <String>[];

    Future<void> resize(Size size) async {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
    }

    // Il contenitore della stanza sullo schermo: si chiude con lei, così
    // nessun orologio (la qualità ricontrolla ogni secondo finché aspetta)
    // resta acceso dopo la sua foto.
    ProviderContainer? live;
    void closeLive() {
      live?.dispose();
      live = null;
    }

    addTearDown(closeLive);

    /// Una stanza nuova, con il suo contenitore: quella di prima si smonta.
    /// [powerSave] mette «Automatico» su «Bilanciata», come sul portatile.
    Future<ProviderContainer> room(
      FakeWorkspaceStore store, {
      List<Override> extra = const [],
      bool powerSave = false,
    }) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 3));
      closeLive();
      final container = ProviderContainer(
        overrides: [
          ...dashboardShellOverrides(),
          extendedSettingsProvider.overrideWith(
            (ref) =>
                FixedSettings(ExtendedAppSettings(powerSaveEnabled: powerSave)),
          ),
          ambientLevelProvider.overrideWith((ref) => const Stream.empty()),
          workspaceStoreProvider.overrideWithValue(store),
          // rete7 con tre sottoagenti: «Disponi l'ufficio…» ne mette 4.
          projectAgentsProvider.overrideWith(
            (ref, path) async => switch (path) {
              _officeProject => ProjectAgentListing(
                projectExists: true,
                agents: _crew,
              ),
              '/ws/rete7' => ProjectAgentListing(
                projectExists: true,
                agents: _crew.take(3).toList(),
              ),
              _ => ProjectAgentListing(projectExists: true),
            },
          ),
          knowledgeGraphProvider.overrideWith(
            (ref) => KnowledgeGraphController(),
          ),
          pendingForChatProvider.overrideWithValue(const []),
          ...extra,
        ],
      );
      live = container;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: RepaintBoundary(
            key: frame,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              darkTheme: AppTheme.darkTheme,
              themeMode: ThemeMode.dark,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: const Workspace3dScreen(),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      return container;
    }

    /// [still] falso: la foto subito, a metà del gesto (la navigazione
    /// leggera è proprio quello che si vuole vedere).
    Future<void> shot(String name, {bool still = true}) async {
      await tester.pump();
      if (still) {
        await tester.pump(kLightNavHold + const Duration(milliseconds: 100));
      }
      final path = p.join(dir, 'workspace3d-$name.png');
      await tester.runAsync(() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(frame),
        );
        final image = await boundary.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File(path).writeAsBytesSync(bytes!.buffer.asUint8List());
        image.dispose();
      });
      written.add(path);
    }

    Future<void> tapKey(String key) async {
      final finder = find.byKey(ValueKey(key));
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pumpAndSettle();
    }

    Future<void> escape() async {
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }

    Future<void> shiftTap(Vec3 v) async {
      final rect = tester.getRect(
        find.byKey(const ValueKey('workspace3d.far')),
      );
      final at = OrbitCamera.home.project(v, rect.width, rect.height)!;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tapAt(rect.topLeft + Offset(at.x, at.y));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
    }

    // 1. La qualità: il menu aperto sull'ufficio affollato, col risparmio
    // («Automatico (ora Bilanciata)»); poi «Essenziale».
    await resize(const Size(1440, 900));
    await room(FakeWorkspaceStore(_crowded()), powerSave: true);
    expect(
      tester
          .widget<RoomMenuButton<RoomQualityChoice>>(
            find.byKey(const ValueKey('workspace3d.quality')),
          )
          .tooltip,
      'Qualità della stanza: Automatico (ora Bilanciata)',
    );
    await tester.tap(find.byKey(const ValueKey('workspace3d.quality')));
    await tester.pumpAndSettle();
    // La scelta di adesso ha la spunta viola; «· scelta» solo per Orca.
    expect(find.text('Automatico'), findsOneWidget);
    await shot('qualita-menu');
    await tapKey('workspace3d.quality.essential');
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('workspace3d.quality.now')))
          .data,
      'Essenziale',
    );
    await shot('qualita-essenziale');

    // Di nuovo «Automatico», e a metà di un'orbita col topo: le forme
    // leggere finché il gesto dura.
    await tester.tap(find.byKey(const ValueKey('workspace3d.quality')));
    await tester.pumpAndSettle();
    await tapKey('workspace3d.quality.auto');
    final far = tester.getRect(find.byKey(const ValueKey('workspace3d.far')));
    final gesture = await tester.startGesture(
      far.topLeft + const Offset(160, 160),
      kind: PointerDeviceKind.mouse,
    );
    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(const Offset(30, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await shot('navigazione-leggera', still: false);
    await gesture.up();
    await tester.pump(kLightNavHold + const Duration(milliseconds: 100));

    // 2. Un file scritto da una versione più nuova, con un'op che questa
    // non conosce: la lettura vera del negozio, su una cartella di prova.
    final future = await tester.runAsync(() async {
      final home = Directory.systemTemp.createTempSync('w3d-png-');
      try {
        final root = Directory(p.join(home.path, '.brainiac', 'workspace3d'))
          ..createSync(recursive: true);
        File(p.join(root.path, 'user.json')).writeAsStringSync(
          File(
            'test/features/workspace3d/fixtures/user_future_op.json',
          ).readAsStringSync(),
        );
        return await WorkspaceStore(home: home.path).load();
      } finally {
        home.deleteSync(recursive: true);
      }
    });
    expect(future!.readOnlyReason, ReadOnlyReason.newerOp);
    await room(FakeWorkspaceStore(future));
    expect(find.byKey(const ValueKey('workspace3d.readonly')), findsOneWidget);
    await tapKey('workspace3d.notice');
    expect(find.textContaining('«teleport»'), findsOneWidget);
    await shot('sola-lettura-op');
    await escape();

    // 3. Tre cubi colorati che si toccano, scelti insieme: «Duplica (3)» e
    // «Salva come arredo…».
    const spots = [
      Vec3(-3, 0.25, -2.5),
      Vec3(-2.5, 0.25, -2.5),
      Vec3(-2, 0.25, -2.5),
    ];
    final cubes = await room(
      FakeWorkspaceStore(
        _load([
          _cube('viola', spots[0], HudToken.violet),
          _cube('ambra', spots[1], HudToken.amber),
          _cube('verde', spots[2], HudToken.ok),
        ]),
      ),
    );
    // Il centro della faccia di sopra: il raggio non passa da un vicino.
    for (final v in spots) {
      await shiftTap(v + const Vec3(0, 0.25, 0));
    }
    expect(find.byKey(const ValueKey('workspace3d.multi')), findsOneWidget);
    expect(find.text('Duplica (3)'), findsOneWidget);
    expect(find.text('Salva come arredo…'), findsOneWidget);
    await shot('selezione-multipla');

    // L'arredo: salvato, rimesso dal Catalogo, e la sua riga in «Il mio
    // catalogo».
    await tapKey('workspace3d.multi.save');
    // Il nome proposto è quello della prima forma, se la persona l'ha
    // chiamata (qui sì): la foto vuole «Arredo».
    await tester.enterText(
      find.byKey(const ValueKey('workspace3d.rename.field')),
      'Arredo',
    );
    await tester.pump();
    await tapKey('workspace3d.rename.apply');
    await tapKey('workspace3d.multi.done');
    await tapKey('workspace3d.catalog');
    await tapKey('workspace3d.catalog.tab.mine');
    await tapKey('workspace3d.catalog.mine.arredo');
    // Rimesso davanti, al centro: lo si sposta a destra (Maiusc+→), fuori
    // dal pannello del Catalogo che la foto apre.
    double arredoX() => cubes
        .read(workspaceSceneProvider)
        .scene
        .entities['arredo']!
        .get<Placement>()!
        .pos
        .x;
    for (var i = 0; i < 16 && arredoX() < 2.5; i++) {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(arredoX(), greaterThanOrEqualTo(2.5));
    await tapKey('workspace3d.edit.done');
    await tapKey('workspace3d.catalog');
    await tapKey('workspace3d.catalog.tab.mine');
    final mine = find.byKey(const ValueKey('workspace3d.catalog.mine.arredo'));
    await tester.ensureVisible(mine);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: mine, matching: find.text('arredo · 3 forme')),
      findsOneWidget,
    );
    await shot('arredo');
    await escape();

    // «Svuota la stanza…»: il dialogo dice quanti oggetti.
    await tapKey('workspace3d.list');
    await tapKey('workspace3d.list.clear');
    expect(find.textContaining('Tolgo 4 oggetti'), findsOneWidget);
    await shot('svuota-conferma');
    await tapKey('workspace3d.clear.cancel');

    // «Disponi l'ufficio…» dal Catalogo: 4 postazioni in fantasma e
    // «Metti le postazioni». Il nome non è `disponi-anteprima`: quella foto è del test
    // del primo ingresso (5 postazioni dalla card di benvenuto).
    await tapKey('workspace3d.catalog');
    await tapKey('workspace3d.catalog.tab.stations');
    await tapKey('workspace3d.stations.project./ws/rete7');
    await tapKey('workspace3d.catalog.arrange./ws/rete7');
    expect(find.text('Mettere 4 postazioni per «rete7»?'), findsOneWidget);
    await shot('disponi-anteprima-4');
    await tapKey('workspace3d.arrange.cancel');

    // 4. «Importa una creazione…»: l'anteprima, col modello rovinato
    // lasciato fuori e detto. Gli oggetti in fondo a destra del Core: la
    // barra della domanda copre il davanti della stanza.
    final glb = cubeGlb(side: 0.5);
    final glbId = sha256.convert(glb).toString();
    final shelf =
        (jsonDecode(
                  utf8.decode(
                    encodeShare(
                      name: 'Scaffale',
                      entities: [
                        _cube(
                          'a',
                          const Vec3(1, 0.25, -2.5),
                          HudToken.violet,
                          name: 'Mensola',
                        ),
                        _cube(
                          'b',
                          const Vec3(1.75, 0.25, -2.5),
                          HudToken.amber,
                          name: 'Libro',
                        ),
                        SceneEntity(
                          id: 'vaso',
                          name: 'Vaso',
                          components: [
                            const Placement(pos: Vec3(2.5, 0.25, -2.5)),
                            MeshRef(glbId),
                          ],
                        ),
                      ],
                      models: {glbId: (name: 'Vaso', bytes: glb)},
                    ),
                  ),
                )
                as Map)
            .cast<String, Object?>();
    // I byte del modello non sono più quelli dell'impronta.
    (shelf['models'] as List).cast<Map<String, Object?>>().single['glb'] =
        base64Encode(cubeGlb(side: 0.7));
    final file = Uint8List.fromList(utf8.encode(jsonEncode(shelf)));
    await room(
      FakeWorkspaceStore(WorkspaceLoad(_furnished())),
      extra: [
        workspaceSharePickerProvider.overrideWithValue(
          () async => (bytes: file, name: 'scaffale.brainiac3d.json'),
        ),
      ],
    );
    await tapKey('workspace3d.catalog');
    await tapKey('workspace3d.catalog.tab.mine');
    await tapKey('workspace3d.catalog.share');
    expect(find.byKey(const ValueKey('workspace3d.share')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('workspace3d.share.dropped')),
      findsOneWidget,
    );
    await shot('importa-anteprima');
    await tapKey('workspace3d.share.cancel');

    // 5. L'ufficio onesto: «Grafico» al lavoro con un compito che aspetta
    // la persona («Serve te · al lavoro»), «Revisore» ha finito, «Tester» è
    // in coda; la Scheda di «Grafico» con «Lascia stare».
    final hold = Completer<AgentRunResult>();
    final queue = memAgentQueue(
      run:
          (
            task, {
            required onStep,
            required shouldContinue,
            required signal,
            required onTeamProgress,
          }) async {
            if (task.prompt == 'Disegna le icone') return hold.future;
            if (task.prompt == 'Scegli il database') {
              return const AgentRunResult(
                steps: [],
                completed: false,
                iterations: 1,
                askText: '⏸ Mi fermo. Mi serve: uso Postgres o SQLite?',
                resume: SuspendedRun(
                  conversation: [AgentTurn('system', 's')],
                  request: 0,
                ),
              );
            }
            return const AgentRunResult(
              steps: [],
              completed: true,
              iterations: 1,
            );
          },
    );
    await room(
      FakeWorkspaceStore(_crowded()),
      extra: [backgroundAgentQueueProvider.overrideWith((ref) => queue)],
    );
    await agentQueueRestored(queue);
    queue
      ..enqueue('Rileggi lib/', agent: _ref('revisore'))
      ..enqueue('Scegli il database', agent: _ref('grafico'))
      ..enqueue('Disegna le icone', agent: _ref('grafico'))
      ..enqueue('Lancia i test', agent: _ref('tester'));
    // Gli annunci e la permanenza della fase hanno i loro tempi.
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    final tag = find.byKey(
      const ValueKey('workspace3d.tag.postazione-grafico'),
    );
    expect(
      find.descendant(of: tag, matching: find.text('Serve te · al lavoro')),
      findsOneWidget,
    );
    await tapKey('workspace3d.office.postazione-grafico');
    expect(find.byKey(const ValueKey('workspace3d.card.letgo')), findsOne);
    await shot('ufficio-serve-te');
    await escape();
    hold.complete(
      const AgentRunResult(steps: [], completed: true, iterations: 1),
    );
    await tester.pump(const Duration(seconds: 3));

    // 6. A 1000 × 700, nessuno al lavoro: le targhette «Pronto» e il Core
    // che dice «PRONTO», leggibile: nessuna targhetta ci sta sopra (quella
    // di «generalista-rete7», davanti al Core, scende sotto le parole).
    await resize(const Size(1000, 700));
    await room(FakeWorkspaceStore(_crowded()));
    // Le targhette aspettano la lettura dei sottoagenti.
    await tester.pumpAndSettle();
    expect(find.text('Pronto'), findsWidgets);
    expect(find.text('PRONTO'), findsOneWidget);
    final word = tester.getRect(find.text('PRONTO'));
    final tags = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('workspace3d.tag.'),
    );
    expect(tags, findsWidgets);
    for (final e in tags.evaluate()) {
      final rect = tester.getRect(find.byWidget(e.widget));
      expect(rect.overlaps(word), isFalse, reason: '${e.widget.key}');
    }
    await shot('pronta-1000');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 3));
    closeLive();

    // Le undici foto ci sono, e non sono vuote.
    expect(written, hasLength(11));
    for (final path in written) {
      expect(File(path).lengthSync(), greaterThan(10 * 1024), reason: path);
    }
  });

  testWidgets('PNG delle domande, della linea del tempo e delle viste', (
    tester,
  ) async {
    if (dir == null) return;
    SharedPreferences.setMockInitialValues({});
    const frame = ValueKey('workspace3d.png');
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final written = <String>[];

    Future<void> resize(Size size) async {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
    }

    // Il contenitore della stanza sullo schermo: si chiude con lei, così
    // nessun orologio resta acceso dopo la sua foto.
    ProviderContainer? live;
    void closeLive() {
      live?.dispose();
      live = null;
    }

    addTearDown(closeLive);

    /// Una stanza nuova, col suo contenitore e, se c'è, la sua coda dei
    /// compiti: quella di prima si smonta.
    Future<ProviderContainer> room(
      WorkspaceLoad load, {
      BackgroundAgentQueue? queue,
    }) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 3));
      closeLive();
      final container = ProviderContainer(
        overrides: [
          ...dashboardShellOverrides(),
          extendedSettingsProvider.overrideWith(
            (ref) => FixedSettings(const ExtendedAppSettings()),
          ),
          ambientLevelProvider.overrideWith((ref) => const Stream.empty()),
          workspaceStoreProvider.overrideWithValue(FakeWorkspaceStore(load)),
          projectAgentsProvider.overrideWith(
            (ref, path) async => path == _officeProject
                ? ProjectAgentListing(projectExists: true, agents: _crew)
                : ProjectAgentListing(projectExists: true),
          ),
          knowledgeGraphProvider.overrideWith(
            (ref) => KnowledgeGraphController(),
          ),
          pendingForChatProvider.overrideWithValue(const []),
          if (queue != null)
            backgroundAgentQueueProvider.overrideWith((ref) => queue),
        ],
      );
      live = container;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: RepaintBoundary(
            key: frame,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              darkTheme: AppTheme.darkTheme,
              themeMode: ThemeMode.dark,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: const Workspace3dScreen(),
            ),
          ),
        ),
      );
      if (queue != null) await agentQueueRestored(queue);
      await tester.pump(const Duration(milliseconds: 400));
      // Le targhette e la Scheda aspettano la lettura dei sottoagenti.
      await tester.pumpAndSettle();
      return container;
    }

    Future<void> shot(String name) async {
      await tester.pump();
      await tester.pump(kLightNavHold + const Duration(milliseconds: 100));
      final path = p.join(dir, 'workspace3d-$name.png');
      await tester.runAsync(() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(frame),
        );
        final image = await boundary.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File(path).writeAsBytesSync(bytes!.buffer.asUint8List());
        image.dispose();
      });
      written.add(path);
    }

    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pumpAndSettle();
    }

    Future<void> tapKey(String key) async {
      final finder = find.byKey(ValueKey(key));
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await settle();
    }

    Future<void> tapText(String text) async {
      final finder = find.text(text).last;
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await settle();
    }

    /// Scorre la Scheda finché [key] sta in fondo alla sua parte visibile:
    /// sopra resta in vista quello che lo precede.
    Future<void> reveal(String key) async {
      await Scrollable.ensureVisible(
        tester.element(find.byKey(ValueKey(key))),
        alignment: 1,
      );
      await tester.pumpAndSettle();
    }

    /// Gli annunci e la permanenza della fase hanno i loro tempi.
    Future<void> letAnnouncementsGo() async {
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    OrbitCamera camera() => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((c) => c.painter)
        .whereType<RoomPainter>()
        .single
        .camera;

    VoidCallback? pressed(String key) =>
        tester.widget<ButtonStyleButton>(find.byKey(ValueKey(key))).onPressed;

    /// Una coda i cui compiti chiedono [ask] al primo giro, con la run
    /// sospesa in memoria: «Rispondi e riprendi» si può premere.
    BackgroundAgentQueue asking(InteractionRequest ask) {
      late BackgroundAgentQueue q;
      return q = memAgentQueue(
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async {
              q.takeResume(task.id);
              return AgentRunResult(
                steps: const [],
                completed: false,
                iterations: 1,
                askText: askedLine(ask),
                pendingAsk: ask,
                resume: const SuspendedRun(
                  conversation: [AgentTurn('system', 's')],
                  request: 0,
                ),
              );
            },
      );
    }

    // 1. Le domande nella Scheda di «Grafico»: due, la prima scelta (e la
    // seconda, che senza scelta lascerebbe spento «Rispondi e riprendi»).
    await resize(const Size(1440, 900));
    final twoAsk = asking(_twoQuestions);
    await room(_crowded(), queue: twoAsk);
    twoAsk.enqueue('Prepara il salvataggio', agent: _ref('grafico'));
    await letAnnouncementsGo();
    await tapKey('workspace3d.office.postazione-grafico');
    expect(
      find.byKey(const ValueKey('workspace3d.card.questions')),
      findsOneWidget,
    );
    expect(pressed('workspace3d.card.resume'), isNull);
    await tapText('Postgres');
    expect(pressed('workspace3d.card.resume'), isNull);
    await tapText('Fly');
    expect(pressed('workspace3d.card.resume'), isNotNull);
    expect(find.byKey(const ValueKey('workspace3d.card.decide')), findsOne);
    expect(find.byKey(const ValueKey('workspace3d.card.letgo')), findsOne);
    // «Lascia stare» sta sopra, col compito: lo si porta in vista.
    await reveal('workspace3d.card.letgo');
    await shot('domande-scheda');

    // 2. Dopo un riavvio senza la run salvata: le stesse domande in sola
    // lettura, il perché e «Ricomincia».
    await room(
      _crowded(),
      queue: memAgentQueue(
        seed: [
          BackgroundTask(
            id: 'bgtask:1',
            prompt: 'Prepara il salvataggio',
            projectPath: _officeProject,
            planMode: true,
            status: TaskStatus.needsInput,
            createdAt: kBoardNow,
            agent: _ref('grafico'),
            summary: askedLine(_twoQuestions),
            pendingAskJson: _twoQuestions.toJson(),
          ),
        ],
      ),
    );
    await tapKey('workspace3d.office.postazione-grafico');
    expect(
      find.text('La conversazione non era salvata: puoi solo ricominciare.'),
      findsOneWidget,
    );
    expect(find.text('Ricomincia'), findsOneWidget);
    expect(find.byKey(const ValueKey('workspace3d.card.resume')), findsNothing);
    await reveal('workspace3d.card.retry');
    await shot('domande-dopo-riavvio');

    // 3. Una domanda sola, scelta a voce: la Scheda dice che riprendere resta
    // un clic, e niente è ripartito.
    final oneAsk = asking(_oneQuestion);
    final voiced = await room(_crowded(), queue: oneAsk);
    oneAsk.enqueue('Prepara il salvataggio', agent: _ref('grafico'));
    await letAnnouncementsGo();
    await tapKey('workspace3d.office.postazione-grafico');
    final out = await routeVoice(
      'postgres',
      read: voiced.read,
      confirm: (_) async => false,
      send: (_) async {},
    );
    await settle();
    expect(out.route, VoiceRoute.card);
    expect(
      find.text(
        'Scelto a voce: «Postgres». Per riprendere, clicca Rispondi e '
        'riprendi.',
      ),
      findsOneWidget,
    );
    expect(oneAsk.state.tasks.single.status, TaskStatus.needsInput);
    await shot('domande-voce');

    // 4. La linea del tempo di un compito ripreso una volta, e i tetti
    // dell'autopilota coi token che il motore non riporta.
    DateTime at(int s) => kBoardNow.toUtc().add(Duration(seconds: s));
    BackgroundTask finished(List<TaskEvent> events, {AutopilotMeter? meter}) =>
        BackgroundTask(
          id: 'bgtask:1',
          prompt: 'Disegna le icone della barra',
          projectPath: _officeProject,
          planMode: true,
          status: TaskStatus.completed,
          createdAt: kBoardNow,
          finishedAt: kBoardNow.add(const Duration(hours: 1)),
          stepCount: 6,
          agent: _ref('grafico'),
          summary: 'Tre icone in assets/, la barra le usa.',
          events: events,
          meter: meter,
        );
    await room(
      _crowded(),
      queue: memAgentQueue(
        seed: [
          finished(
            [
              TaskEvent(TaskEventKind.given, at(0)),
              TaskEvent(TaskEventKind.started, at(5)),
              TaskEvent(
                TaskEventKind.asked,
                at(65),
                text: 'Icone piene o a contorno?',
                steps: 4,
              ),
              TaskEvent(TaskEventKind.answered, at(3600), text: 'A contorno'),
              TaskEvent(TaskEventKind.started, at(3602)),
              TaskEvent(
                TaskEventKind.ended,
                at(3700),
                status: 'completed',
                steps: 2,
              ),
            ],
            meter: AutopilotMeter(
              segments: 2,
              maxSegments: 8,
              activeSeconds: 160,
              maxMinutes: 90,
              generatedTokens: null,
              maxGeneratedTokens: 300000,
              segmentSteps: 2,
              maxSegmentSteps: 12,
              at: at(3700),
            ),
          ),
        ],
      ),
    );
    await tapKey('workspace3d.office.postazione-grafico');
    expect(find.text('Hai affidato'), findsOneWidget);
    expect(find.text('Finito'), findsWidgets);
    expect(find.text('Token: il motore non li riporta'), findsOneWidget);
    await reveal('workspace3d.card.meter');
    await shot('linea-del-tempo');

    // L'orologio del computer tornato indietro: il tratto non si conta, e
    // la Scheda lo dice.
    await room(
      _crowded(),
      queue: memAgentQueue(
        seed: [
          finished([
            TaskEvent(TaskEventKind.given, at(0)),
            TaskEvent(TaskEventKind.started, at(100)),
            TaskEvent(TaskEventKind.ended, at(40), status: 'completed'),
          ]),
        ],
      ),
    );
    await tapKey('workspace3d.office.postazione-grafico');
    expect(
      find.text(
        'L\'orologio del computer è cambiato: un tratto non è contato.',
      ),
      findsOneWidget,
    );
    await shot('linea-del-tempo-orologio');

    // 5. Il menu «Vista» con le tre postazioni dell'ufficio.
    await room(WorkspaceLoad(_office()));
    await tester.tap(find.byKey(const ValueKey('workspace3d.views')));
    await tester.pumpAndSettle();
    expect(find.text('Dall\'alto'), findsOneWidget);
    expect(find.text('Postazione successiva'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith(
              'workspace3d.views.station.',
            ),
      ),
      findsNWidgets(3),
    );
    await shot('viste-menu');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    // 6. L'ufficio affollato dall'alto (tasto 2): sei postazioni e il Core
    // ridotto; poi a 1000 × 700.
    await room(_crowded());
    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await settle();
    expect(camera(), viewCamera(RoomView.overhead));
    await shot('vista-dall-alto');
    await resize(const Size(1000, 700));
    expect(camera(), viewCamera(RoomView.overhead));
    await shot('vista-dall-alto-1000');

    // 7. La postazione di «Grafico», dietro il Core: dal menu, il Core
    // resta a lato e non le passa davanti.
    await resize(const Size(1440, 900));
    final crowded = await room(_crowded());
    await tester.tap(find.byKey(const ValueKey('workspace3d.views')));
    await tester.pumpAndSettle();
    await tapKey('workspace3d.views.station.postazione-grafico');
    final seat = crowded
        .read(workspaceSceneProvider)
        .scene
        .entities['postazione-grafico']!
        .get<Placement>()!;
    expect(camera(), stationCamera(seat));
    await shot('vista-postazione');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 3));
    closeLive();

    // Le nove foto ci sono, e non sono vuote.
    expect(written, hasLength(9));
    for (final path in written) {
      expect(File(path).lengthSync(), greaterThan(10 * 1024), reason: path);
    }
  });

  // I dialoghi, i menu e le barre della stanza dopo il giro dei dialoghi
  // (piano 2026-11-13, task 8): ognuno a 1440 × 900 e a 1000 × 700 (col
  // suffisso «-1000»), per vedere che niente si taglia e nessuna azione
  // finisce sotto la piega.
  testWidgets('PNG dei dialoghi della stanza', (tester) async {
    if (dir == null) return;
    SharedPreferences.setMockInitialValues({});
    const frame = ValueKey('workspace3d.png');
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final written = <String>[];

    // Il contenitore della stanza sullo schermo: si chiude con lei, così
    // nessun orologio resta acceso dopo la sua foto.
    ProviderContainer? live;
    void closeLive() {
      live?.dispose();
      live = null;
    }

    addTearDown(closeLive);

    /// Una stanza nuova, col suo contenitore: quella di prima si smonta.
    /// [crew] è la squadra del progetto della foto; rete7 ne ha tre.
    Future<ProviderContainer> room(
      FakeWorkspaceStore store, {
      List<Override> extra = const [],
      List<ProjectAgent> crew = _crew,
      BackgroundAgentQueue? queue,
    }) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 3));
      closeLive();
      final container = ProviderContainer(
        overrides: [
          ...dashboardShellOverrides(),
          extendedSettingsProvider.overrideWith(
            (ref) => FixedSettings(const ExtendedAppSettings()),
          ),
          ambientLevelProvider.overrideWith((ref) => const Stream.empty()),
          workspaceStoreProvider.overrideWithValue(store),
          workspaceRandomProvider.overrideWithValue(math.Random(7)),
          systemMetricsProvider.overrideWith((ref) => FakeLiveMetrics(38)),
          projectAgentsProvider.overrideWith(
            (ref, path) async => switch (path) {
              _officeProject => ProjectAgentListing(
                projectExists: true,
                agents: crew,
              ),
              '/ws/rete7' => ProjectAgentListing(
                projectExists: true,
                agents: _crew.take(3).toList(),
              ),
              _ => ProjectAgentListing(projectExists: true),
            },
          ),
          knowledgeGraphProvider.overrideWith(
            (ref) => KnowledgeGraphController(),
          ),
          pendingForChatProvider.overrideWithValue(const []),
          if (queue != null)
            backgroundAgentQueueProvider.overrideWith((ref) => queue),
          ...extra,
        ],
      );
      live = container;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: RepaintBoundary(
            key: frame,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              darkTheme: AppTheme.darkTheme,
              themeMode: ThemeMode.dark,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: const Workspace3dScreen(),
            ),
          ),
        ),
      );
      if (queue != null) await agentQueueRestored(queue);
      await tester.pump(const Duration(milliseconds: 400));
      // Le targhette e la Scheda aspettano la lettura dei sottoagenti.
      await tester.pumpAndSettle();
      return container;
    }

    var suffix = '';
    var window = Size.zero;

    Future<void> shot(String name) async {
      await tester.pump();
      await tester.pump(kLightNavHold + const Duration(milliseconds: 100));
      // Niente testo che trabocca e il dialogo sullo schermo, azioni comprese.
      expect(tester.takeException(), isNull, reason: name);
      final screen = Offset.zero & window;
      for (final key in const ['workspace3d.panel', 'discard-confirm']) {
        for (final e in find.byKey(ValueKey(key)).evaluate()) {
          final r = tester.getRect(find.byWidget(e.widget));
          expect(screen.contains(r.topLeft), isTrue, reason: '$name: $key');
          expect(
            screen.contains(r.bottomRight - const Offset(1, 1)),
            isTrue,
            reason: '$name: $key',
          );
        }
      }
      final path = p.join(dir, 'workspace3d-dlg-$name$suffix.png');
      await tester.runAsync(() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(frame),
        );
        final image = await boundary.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File(path).writeAsBytesSync(bytes!.buffer.asUint8List());
        image.dispose();
      });
      written.add(path);
    }

    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pumpAndSettle();
    }

    Future<void> tapKey(String key) async {
      final finder = find.byKey(ValueKey(key));
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await settle();
    }

    Future<void> escape() async {
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle();
    }

    Future<void> open(String key) async {
      await tester.tap(find.byKey(ValueKey(key)));
      await settle();
    }

    /// Gli annunci e la permanenza della fase hanno i loro tempi.
    Future<void> letAnnouncementsGo() async {
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    final importFile = _shelfShare();

    for (final size in const [Size(1440, 900), Size(1000, 700)]) {
      window = size;
      suffix = size.width == 1440 ? '' : '-1000';
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();

      // 1. La stanza delle creazioni: Catalogo, Elenco, gli editor, i menu,
      // le barre e il banner del nome cambiato.
      // La squadra si legge a ogni giro: dopo la rinomina «Revisore» non
      // c'è più, c'è «Critico».
      final team = [..._crew];
      final made = await room(FakeWorkspaceStore(_dialogRoom()), crew: team);

      // Il Catalogo a schede: le cinque forme, poi le postazioni con
      // «Tutta la squadra» di un progetto aperto.
      await open('workspace3d.catalog');
      await tapKey('workspace3d.catalog.tab.shapes');
      expect(find.byKey(const ValueKey('workspace3d.catalog.cubo')), findsOne);
      await shot('catalogo-forme');
      await tapKey('workspace3d.catalog.tab.stations');
      await tapKey('workspace3d.stations.project./ws/rete7');
      expect(
        find.byKey(const ValueKey('workspace3d.catalog.arrange./ws/rete7')),
        findsOneWidget,
      );
      await shot('catalogo-postazioni');
      await escape();

      // L'Elenco con tre oggetti scelti insieme: resta aperto, «Fatto (3)»
      // e «Svuota la stanza…» in basso.
      await open('workspace3d.list');
      for (final id in const ['cubo', 'lampada', 'globo']) {
        await tapKey('workspace3d.list.add.$id');
      }
      expect(find.byKey(const ValueKey('workspace3d.panel')), findsOneWidget);
      expect(find.text('Fatto (3)'), findsOneWidget);
      expect(find.byKey(const ValueKey('workspace3d.list.clear')), findsOne);
      await shot('elenco-scelta');
      await tapKey('workspace3d.list.done');
      await escape();
      expect(find.byKey(const ValueKey('workspace3d.multi')), findsNothing);

      // «Svuota la stanza…»: la domanda col rosso solo su «Svuota».
      await open('workspace3d.list');
      await tapKey('workspace3d.list.clear');
      expect(find.byKey(const ValueKey('workspace3d.clear')), findsOneWidget);
      await shot('svuota');
      await tapKey('workspace3d.clear.cancel');
      await escape();
      expect(find.byKey(const ValueKey('workspace3d.panel')), findsNothing);

      // «Valore vivo…» su un oggetto senza collegamento: «Si illumina» già
      // scelto e «Collega» spento finché non c'è un valore.
      await open('workspace3d.list');
      await tapKey('workspace3d.list.globo');
      await tapKey('workspace3d.edit.bind');
      expect(
        find.byKey(const ValueKey('workspace3d.bind.unlink')),
        findsNothing,
      );
      await shot('valore-vivo');
      await tapKey('workspace3d.bind.cancel');
      await tapKey('workspace3d.edit.done');

      // Su un oggetto collegato: «Scollega» a sinistra, in rosso.
      await open('workspace3d.list');
      await tapKey('workspace3d.list.lampada');
      await tapKey('workspace3d.edit.bind');
      expect(find.byKey(const ValueKey('workspace3d.bind.unlink')), findsOne);
      await shot('valore-vivo-collegato');
      await tapKey('workspace3d.bind.cancel');

      // «Colore…» con un altro colore scelto: viola pieno e testo bianco.
      await tapKey('workspace3d.edit.color');
      await tapKey('workspace3d.color.violet');
      await shot('colore');
      await tapKey('workspace3d.color.cancel');
      await tapKey('workspace3d.edit.done');

      // Il menu «Altro» sul cubo, sopra la barra; poi «Scritta…».
      await open('workspace3d.list');
      await tapKey('workspace3d.list.cubo');
      await open('workspace3d.edit.more');
      expect(find.byKey(const ValueKey('workspace3d.edit.label')), findsOne);
      await shot('menu-altro');
      await tapKey('workspace3d.edit.label');
      expect(
        find.byKey(const ValueKey('workspace3d.labeleditor.remove')),
        findsOneWidget,
      );
      await shot('scritta');
      await tapKey('workspace3d.labeleditor.cancel');
      await tapKey('workspace3d.edit.done');

      // «Corpo…» di una postazione, dalla Scheda («Sposta» e la barra):
      // l'anteprima a sinistra; con una scelta fatta, Esc chiede.
      await tapKey('workspace3d.office.postazione-revisore');
      await tapKey('workspace3d.card.move');
      await tapKey('workspace3d.edit.body');
      expect(find.byKey(const ValueKey('workspace3d.body.preview')), findsOne);
      await shot('corpo');
      await tapKey('workspace3d.body.head.visor');
      await escape();
      expect(find.text('Scartare le modifiche?'), findsOneWidget);
      await shot('scartare');
      await tapKey('discard-cancel');
      expect(find.byKey(const ValueKey('workspace3d.body.preview')), findsOne);
      await tapKey('workspace3d.body.cancel');
      await tapKey('workspace3d.edit.done');

      // Il menu della qualità, con la scelta di adesso spuntata in viola.
      await open('workspace3d.quality');
      expect(find.text('Automatico'), findsOneWidget);
      await shot('menu-qualita');
      await escape();

      // «Tutta la squadra» di rete7: le postazioni in fantasma e la barra
      // della domanda, «Annulla» poi «Metti le postazioni».
      await open('workspace3d.catalog');
      await tapKey('workspace3d.catalog.tab.stations');
      final arrange = find.byKey(
        const ValueKey('workspace3d.catalog.arrange./ws/rete7'),
      );
      if (arrange.evaluate().isEmpty) {
        await tapKey('workspace3d.stations.project./ws/rete7');
      }
      await tapKey('workspace3d.catalog.arrange./ws/rete7');
      expect(find.byKey(const ValueKey('workspace3d.arrange')), findsOneWidget);
      await shot('barra-disponi');
      await tapKey('workspace3d.arrange.cancel');

      // Il sottoagente «Revisore» rinominato «Critico»: il banner sopra la
      // striscia, «Non spostarla» e «Sposta la postazione».
      team
        ..removeWhere((a) => a.id == 'revisore')
        ..add(_critic);
      made.invalidate(projectAgentsProvider);
      made
          .read(agentRenamesProvider.notifier)
          .record(
            const AgentRename(
              _officeProject,
              'revisore',
              'critico',
              'Critico',
              fromName: 'Revisore',
            ),
          );
      await letAnnouncementsGo();
      await settle();
      expect(
        find.byKey(const ValueKey('workspace3d.rename.postazione-revisore')),
        findsOneWidget,
      );
      await shot('banner-nome');

      // 2. «Salva in «Il mio catalogo»…» col disco pieno: l'errore resta nel
      // dialogo, col nome scritto.
      await room(
        _CatalogDiskFull(
          _load([_cube('cubo', const Vec3(-2, 0.25, 1.5), HudToken.violet)]),
        ),
      );
      await open('workspace3d.list');
      await tapKey('workspace3d.list.cubo');
      await open('workspace3d.edit.more');
      await tapKey('workspace3d.edit.save');
      await tapKey('workspace3d.rename.apply');
      expect(find.byKey(const ValueKey('workspace3d.panel')), findsOneWidget);
      expect(find.textContaining('Non riesco a salvare'), findsOneWidget);
      await shot('rinomina-errore');
      await tapKey('workspace3d.rename.cancel');

      // 3. Gli «Avvisi», in parole semplici col rimedio.
      await room(
        FakeWorkspaceStore(
          WorkspaceLoad(
            _dialogRoom().state,
            notices: const [
              'Il file del modello «Vaso» è cambiato o è rovinato: l\'ho '
                  'lasciato fuori. Reimportalo dal Catalogo.',
              'La cronologia delle modifiche non si scrive: il disco è pieno. '
                  'La stanza si salva lo stesso. (3 volte)',
            ],
          ),
        ),
      );
      await open('workspace3d.notice');
      expect(find.byKey(const ValueKey('workspace3d.notices.copy')), findsOne);
      await shot('avvisi');
      await escape();

      // 4. Le conferme della Scheda: «Ferma» su chi lavora, «Rimetti i
      // file» (14) su chi ha finito, «Lascia stare» su chi aspetta con un
      // compito lunghissimo; e «Sottoagenti».
      final hold = Completer<AgentRunResult>();
      late BackgroundAgentQueue q;
      q = memAgentQueue(
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) async {
              if (task.prompt == 'Rileggi lib/ e proponi tre correzioni') {
                return hold.future;
              }
              if (task.prompt.startsWith('Rifai tutto')) {
                q.takeResume(task.id);
                return const AgentRunResult(
                  steps: [],
                  completed: false,
                  iterations: 1,
                  askText: '⏸ Mi fermo. Mi serve: quale motore fisico?',
                  resume: SuspendedRun(
                    conversation: [AgentTurn('system', 's')],
                    request: 0,
                  ),
                );
              }
              return const AgentRunResult(
                steps: [],
                completed: true,
                iterations: 1,
              );
            },
      );
      final checkpoint = _PngCheckpoint([
        for (var i = 0; i < 14; i++) '$_officeProject/lib/schermata_$i.dart',
      ]);
      await room(
        FakeWorkspaceStore(_crowded()),
        queue: q,
        extra: [
          backgroundUndoProvider.overrideWith((ref, id) async => checkpoint),
        ],
      );
      q
        ..enqueue(
          'Rifai tutto il sistema di fisica ' * 63,
          agent: _ref('scrittore'),
        )
        ..enqueue('Rifai il menu', planMode: false, agent: _ref('grafico'))
        ..enqueue(
          'Rileggi lib/ e proponi tre correzioni',
          planMode: false,
          agent: _ref('revisore'),
        );
      await letAnnouncementsGo();
      expect(
        q.state.tasks.map((t) => t.status),
        containsAll([
          TaskStatus.needsInput,
          TaskStatus.completed,
          TaskStatus.running,
        ]),
      );

      await tapKey('workspace3d.office.postazione-revisore');
      await tapKey('workspace3d.card.cancel');
      expect(find.text('Fermare «Revisore»?'), findsOneWidget);
      await shot('ferma');
      await tapKey('workspace3d.card.cancel.keep');
      await escape();

      await tapKey('workspace3d.office.postazione-grafico');
      await tapKey('workspace3d.card.undo');
      expect(find.text('e altri 4'), findsOneWidget);
      await shot('rimetti-file');
      await tapKey('workspace3d.card.undo.keep');
      await tapKey('workspace3d.card.editAgents');
      expect(find.text('Sottoagenti di «atlante»'), findsOneWidget);
      await shot('sottoagenti');
      await escape();
      await escape();

      await tapKey('workspace3d.office.postazione-scrittore');
      await tapKey('workspace3d.card.letgo');
      expect(find.text('Lasciare stare il compito?'), findsOneWidget);
      await shot('lascia-stare');
      await tapKey('workspace3d.card.letgo.keep');
      await escape();
      hold.complete(
        const AgentRunResult(steps: [], completed: true, iterations: 1),
      );
      await tester.pump(const Duration(seconds: 3));

      // 5. Il menu «Vista» con dodici postazioni: sta nella finestra e
      // scorre.
      await room(FakeWorkspaceStore(_twelve()), crew: _crewOf12);
      await open('workspace3d.views');
      expect(
        find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith(
                'workspace3d.views.station.',
              ),
          skipOffstage: false,
        ),
        findsNWidgets(12),
      );
      await shot('menu-vista');
      await escape();

      // 6. «Importa una creazione…»: l'anteprima con la barra della domanda
      // e il modello rovinato lasciato fuori, detto in una riga.
      await room(
        FakeWorkspaceStore(WorkspaceLoad(_furnished())),
        extra: [
          workspaceSharePickerProvider.overrideWithValue(
            () async => (bytes: importFile, name: 'scaffale.brainiac3d.json'),
          ),
        ],
      );
      await open('workspace3d.catalog');
      await tapKey('workspace3d.catalog.tab.mine');
      await tapKey('workspace3d.catalog.share');
      expect(find.byKey(const ValueKey('workspace3d.share')), findsOneWidget);
      await shot('barra-importa');
      await tapKey('workspace3d.share.cancel');
    }

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 3));
    closeLive();

    // Ventidue foto per due finestre, e nessuna vuota.
    expect(written, hasLength(44));
    for (final path in written) {
      expect(File(path).lengthSync(), greaterThan(10 * 1024), reason: path);
    }
  });
}

/// «Il mio catalogo» che non si scrive (il disco è pieno): il «no» del
/// salvataggio arriva dentro il dialogo del nome.
class _CatalogDiskFull extends FakeWorkspaceStore {
  _CatalogDiskFull(super.load);

  @override
  Future<void> saveCatalog(List<CatalogItem> items) async =>
      throw const FileSystemException(
        'Cannot write',
        '/home/me/.brainiac/workspace3d/catalog.json',
        OSError('No space left on device', 28),
      );
}

/// Un punto di ripristino finto coi suoi [files]: mai sul disco.
class _PngCheckpoint extends FileCheckpoint {
  _PngCheckpoint(this.files) : super(id: 'png', store: Directory.systemTemp);

  final List<String> files;

  @override
  int get length => files.length;

  @override
  List<String> get paths => files;

  @override
  Future<List<String>> restore({void Function(String path)? onRestored}) async {
    for (final path in files) {
      onRestored?.call(path);
    }
    return files;
  }
}

/// Il sottoagente «Revisore» col nome nuovo: il banner della rinomina lo
/// trova nella squadra.
const _critic = ProjectAgent(
  id: 'critico',
  name: 'Critico',
  role: 'Rilegge il codice e propone correzioni',
);

/// La stanza dei dialoghi: un cubo con la scritta, una lampada collegata
/// alla CPU, un globo da collegare e due postazioni.
WorkspaceLoad _dialogRoom() => _load([
  SceneEntity(
    id: 'cubo',
    name: 'Cubo',
    components: [
      Placement(pos: Vec3(-2.4, 0.25, 1.8), rotY: 0.3),
      Shape(),
      Finish(token: HudToken.violet, emissive: 0.25),
      Label3d('Libri'),
    ],
  ),
  SceneEntity(
    id: 'lampada',
    name: 'Lampada',
    components: [
      Placement(pos: Vec3(2.4, 0.7, 1.8)),
      Shape(shape: ShapeKind.cylinder, size: Vec3(0.3, 1.4, 0.3)),
      Finish(token: HudToken.accent, emissive: 0.5),
      DataBinding(source: BindingSource.cpu, target: BindingTarget.emissive),
    ],
  ),
  SceneEntity(
    id: 'globo',
    name: 'Globo',
    components: [
      Placement(pos: Vec3(0, 0.45, 2.6)),
      Shape(shape: ShapeKind.sphere, size: Vec3(0.9, 0.9, 0.9)),
      Finish(token: HudToken.indigo),
    ],
  ),
  _seat(
    'postazione-revisore',
    const Vec3(-2.6, 0, -2.2),
    0.6,
    _ref('revisore'),
  ),
  _seat('postazione-grafico', const Vec3(2.6, 0, -2.2), -0.6, _ref('grafico')),
]);

/// Dodici sottoagenti, uno col nome lungo: il menu «Vista» lo accorcia.
final _crewOf12 = [
  ..._crew,
  for (final (id, name) in const [
    ('analista', 'Analista'),
    ('architetto', 'Architetto'),
    ('traduttore', 'Traduttore'),
    ('musicista', 'Musicista'),
    ('contabile', 'Contabile'),
    ('giurista', 'Giurista'),
    ('ricercatore', 'Ricercatore'),
    ('coordinatore', 'Coordinatore della documentazione tecnica e dei rilasci'),
  ])
    ProjectAgent(id: id, name: name),
];

/// Dodici postazioni sul bordo di una griglia 4 × 4, il Core nel mezzo
/// libero: la stanza è di 8 m per lato.
WorkspaceLoad _twelve() {
  const steps = [-3.0, -1.0, 1.0, 3.0];
  final spots = [
    for (final z in steps)
      for (final x in steps)
        if (x.abs() > 2 || z.abs() > 2) Vec3(x, 0, z),
  ];
  return _load([
    for (final (i, agent) in _crewOf12.indexed)
      _seat(
        'postazione-${agent.id}',
        spots[i],
        math.atan2(-spots[i].x, -spots[i].z),
        _ref(agent.id),
      ),
  ]);
}

/// Il file di «Importa una creazione…»: «Scaffale» con due cubi e un vaso
/// il cui modello non è più quello dell'impronta (resta fuori, e si dice).
Uint8List _shelfShare() {
  final glb = cubeGlb(side: 0.5);
  final glbId = sha256.convert(glb).toString();
  final shelf =
      (jsonDecode(
                utf8.decode(
                  encodeShare(
                    name: 'Scaffale',
                    entities: [
                      _cube(
                        'a',
                        const Vec3(1, 0.25, -2.5),
                        HudToken.violet,
                        name: 'Mensola',
                      ),
                      _cube(
                        'b',
                        const Vec3(1.75, 0.25, -2.5),
                        HudToken.amber,
                        name: 'Libro',
                      ),
                      SceneEntity(
                        id: 'vaso',
                        name: 'Vaso',
                        components: [
                          const Placement(pos: Vec3(2.5, 0.25, -2.5)),
                          MeshRef(glbId),
                        ],
                      ),
                    ],
                    models: {glbId: (name: 'Vaso', bytes: glb)},
                  ),
                ),
              )
              as Map)
          .cast<String, Object?>();
  (shelf['models'] as List).cast<Map<String, Object?>>().single['glb'] =
      base64Encode(cubeGlb(side: 0.7));
  return Uint8List.fromList(utf8.encode(jsonEncode(shelf)));
}

/// Due domande di «Grafico»: la prima senza «Altro…».
const _twoQuestions = InteractionRequest(
  id: 'ask-1-100',
  kind: InteractionKind.question,
  title: 'Dove salvo le partite?',
  questions: [
    InteractionQuestion(
      header: 'Database',
      question: 'Dove salvo le partite?',
      options: [
        InteractionOption(
          label: 'Postgres',
          description: 'Un server: più giocatori insieme',
        ),
        InteractionOption(
          label: 'SQLite',
          description: 'Un file accanto al gioco',
        ),
      ],
      allowText: false,
    ),
    InteractionQuestion(
      header: 'Pubblica',
      question: 'Dove pubblico la prova?',
      options: [
        InteractionOption(label: 'Fly'),
        InteractionOption(label: 'Render'),
      ],
    ),
  ],
);

/// Una domanda sola: la voce può sceglierne l'opzione.
const _oneQuestion = InteractionRequest(
  id: 'ask-2-200',
  kind: InteractionKind.question,
  title: 'Dove salvo le partite?',
  questions: [
    InteractionQuestion(
      header: 'Database',
      question: 'Dove salvo le partite?',
      options: [
        InteractionOption(label: 'Postgres'),
        InteractionOption(label: 'SQLite'),
      ],
    ),
  ],
);

/// Un cubo di mezzo metro, del colore [token].
SceneEntity _cube(String id, Vec3 at, HudToken token, {String? name}) =>
    SceneEntity(
      id: id,
      name: name ?? id,
      components: [
        Placement(pos: at),
        const Shape(),
        Finish(token: token),
      ],
    );

AgentRef _ref(String id) => AgentRef(
  kind: AgentRefKind.project,
  projectPath: _officeProject,
  agentId: id,
);

/// La squadra del progetto della foto.
const _crew = [
  ProjectAgent(
    id: 'grafico',
    name: 'Grafico',
    role: 'Disegna icone e schermate',
    folders: ['assets'],
  ),
  ProjectAgent(
    id: 'revisore',
    name: 'Revisore',
    role: 'Rilegge il codice e propone correzioni',
    folders: ['lib', 'test'],
  ),
  ProjectAgent(id: 'tester', name: 'Tester', role: 'Scrive e lancia i test'),
  ProjectAgent(
    id: 'scrittore',
    name: 'Scrittore',
    role: 'Scrive la documentazione',
  ),
];

CatalogItem _saved(String id, String name, List<SceneComponent> parts) =>
    CatalogItem(
      id: id,
      name: name,
      savedAt: DateTime.utc(2026, 11, 12),
      entity: SceneEntity(id: id, name: name, components: parts),
    );

SceneEntity _seat(String id, Vec3 xz, double rotY, AgentRef agent) =>
    SceneEntity(
      id: id,
      name: id,
      components: [
        Placement(pos: Vec3(xz.x, 0.9, xz.z), rotY: rotY),
        Workstation(agent: agent, body: BodySpec.forAgent(agent)),
      ],
    );

WorkspaceLoad _load(List<SceneEntity> entities) {
  var s = WorkspaceState.empty;
  for (final e in entities) {
    s = s.withUserOp(AddEntity(e));
  }
  return WorkspaceLoad(s);
}

/// Le creazioni della persona: un cubo con una scritta, una lampada che
/// dice la CPU, e una postazione per la Scheda.
WorkspaceLoad _creations() => _load([
  SceneEntity(
    id: 'cubo',
    name: 'Cubo',
    components: [
      Placement(pos: Vec3(-2.4, 0.25, 1.8), rotY: 0.3),
      Shape(),
      Finish(token: HudToken.violet, emissive: 0.25),
      Label3d('Libri'),
    ],
  ),
  SceneEntity(
    id: 'lampada',
    name: 'Lampada',
    components: [
      Placement(pos: Vec3(2.4, 0.7, 1.8)),
      Shape(shape: ShapeKind.cylinder, size: Vec3(0.3, 1.4, 0.3)),
      Finish(token: HudToken.accent, emissive: 0.5),
      DataBinding(source: BindingSource.cpu, target: BindingTarget.labelText),
    ],
  ),
  _seat(
    'postazione-revisore',
    const Vec3(-2.5, 0, -2.0),
    0.6,
    _ref('revisore'),
  ),
]);

/// Sei postazioni: quattro sottoagenti e due «Generalista» di progetti
/// diversi, così la targhetta dice anche il progetto.
WorkspaceLoad _crowded() => _load([
  _seat(
    'postazione-revisore',
    const Vec3(-2.8, 0, -2.2),
    0.6,
    _ref('revisore'),
  ),
  _seat('postazione-grafico', const Vec3(0, 0, -3.0), 0, _ref('grafico')),
  _seat('postazione-tester', const Vec3(2.8, 0, -2.2), -0.6, _ref('tester')),
  _seat(
    'postazione-scrittore',
    const Vec3(-3.0, 0, 1.6),
    1.2,
    _ref('scrittore'),
  ),
  _seat(
    'generalista-atlante',
    const Vec3(3.0, 0, 1.6),
    -1.2,
    const AgentRef(kind: AgentRefKind.generalist, projectPath: _officeProject),
  ),
  _seat(
    'generalista-rete7',
    const Vec3(0, 0, 3.0),
    math.pi,
    const AgentRef(
      kind: AgentRefKind.generalist,
      projectPath: '/home/me/progetti/rete7',
    ),
  ),
]);

const _officeProject = '/home/me/progetti/atlante';

/// Tre postazioni con corpi e scrivanie diversi, intorno al Core.
WorkspaceState _office() {
  const project = _officeProject;
  SceneEntity seat(
    String id,
    Vec3 xz,
    double rotY,
    AgentRef agent,
    BodySpec body,
    DeskStyle desk,
  ) => SceneEntity(
    id: id,
    name: id,
    components: [
      Placement(pos: Vec3(xz.x, 0.9, xz.z), rotY: rotY),
      Workstation(agent: agent, body: body, desk: desk),
    ],
  );
  var s = WorkspaceState.empty;
  for (final entity in [
    seat(
      'postazione-revisore',
      const Vec3(-2.5, 0, -2.0),
      0.6,
      const AgentRef(
        kind: AgentRefKind.project,
        projectPath: project,
        agentId: 'revisore',
      ),
      const BodySpec(
        primary: HudToken.indigo,
        secondary: HudToken.violetSoft,
        accent: HudToken.accent,
        accessories: {BodyAccessory.glasses, BodyAccessory.scarf},
      ),
      DeskStyle.classic,
    ),
    seat(
      'postazione-grafico',
      const Vec3(2.6, 0, 1.8),
      -math.pi / 2,
      const AgentRef(
        kind: AgentRefKind.project,
        projectPath: project,
        agentId: 'grafico',
      ),
      const BodySpec(
        archetype: BodyArchetype.robot,
        head: BodyHead.visor,
        primary: HudToken.violet,
        secondary: HudToken.indigo,
        accessories: {BodyAccessory.antenna},
        stature: 0.9,
      ),
      DeskStyle.console,
    ),
    seat(
      'postazione-generalista',
      const Vec3(2.5, 0, -2.0),
      -0.6,
      const AgentRef(kind: AgentRefKind.generalist, projectPath: project),
      const BodySpec(
        archetype: BodyArchetype.drone,
        head: BodyHead.cube,
        primary: HudToken.accent,
        secondary: HudToken.violet,
        accent: HudToken.violetSoft,
        accessories: {BodyAccessory.headphones},
        stature: 0.85,
      ),
      DeskStyle.floating,
    ),
  ]) {
    s = s.withUserOp(AddEntity(entity));
  }
  return s;
}

/// Una stanza arredata a mano, per vedere tutte le forme insieme.
WorkspaceState _furnished() {
  SceneEntity e(
    String id,
    Vec3 pos,
    Shape shape,
    HudToken token, {
    double emissive = 0,
    double rotY = 0,
  }) => SceneEntity(
    id: id,
    components: [
      Placement(pos: pos, rotY: rotY),
      shape,
      Finish(token: token, emissive: emissive),
    ],
  );
  var s = WorkspaceState.empty;
  for (final entity in [
    e(
      'scrivania',
      const Vec3(-2.6, 0.4, -2.6),
      const Shape(size: Vec3(1.6, 0.8, 0.8)),
      HudToken.violet,
      rotY: 0.3,
    ),
    e(
      'lampada',
      const Vec3(2.8, 0.7, -2.8),
      const Shape(shape: ShapeKind.cylinder, size: Vec3(0.3, 1.4, 0.3)),
      HudToken.amber,
      emissive: 0.5,
    ),
    e(
      'globo',
      const Vec3(2.6, 0.45, 2.2),
      const Shape(shape: ShapeKind.sphere, size: Vec3(0.9, 0.9, 0.9)),
      HudToken.indigo,
    ),
    e(
      'anello',
      const Vec3(-2.6, 1.6, 1.5),
      const Shape(shape: ShapeKind.torus, size: Vec3(1.0, 0.2, 1.0)),
      HudToken.accent,
      emissive: 0.3,
    ),
    e(
      'tappeto',
      const Vec3(0, 0.005, 2.4),
      const Shape(shape: ShapeKind.plane, size: Vec3(2.4, 0, 1.4)),
      HudToken.violetSoft,
    ),
  ]) {
    s = s.withUserOp(AddEntity(entity));
  }
  return s;
}
