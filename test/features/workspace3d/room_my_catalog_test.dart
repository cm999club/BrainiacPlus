// «Il mio catalogo» nella stanza (piano 2026-11-12, task 7): si salva un
// oggetto dalla barra («Altro» → «Salva in «Il mio catalogo»…»), si ritrova nel
// Catalogo dopo Postazioni, si rinomina e si toglie da lì, e rimetterlo è
// un'aggiunta sola, controllata come ogni altra. Una postazione mai.
import 'dart:io';

import 'package:brainiac_plus/core/navigation/navigation_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/project_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent_listing.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/workspace3d/data/personal_catalog.dart';
import 'package:brainiac_plus/features/workspace3d/data/workspace_store.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/providers/personal_catalog_provider.dart';
import 'package:brainiac_plus/features/workspace3d/providers/workspace_scene_provider.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_camera.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/layers.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_ops.dart';
import 'package:brainiac_plus/features/workspace3d/screens/workspace3d_screen.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../dashboard/dashboard_fakes.dart';
import 'fake_workspace_store.dart';

import '../../support/find_tooltip.dart';

const rete7 = '/ws/rete7';

const ricercaRef = AgentRef(
  kind: AgentRefKind.project,
  projectPath: rete7,
  agentId: 'ricerca',
);

final violetCube = SceneEntity(
  id: 'cubo',
  name: 'Cubo',
  components: const [
    Placement(pos: Vec3(-2.5, 0.25, 2.5)),
    Shape(),
    Finish(token: HudToken.violet, emissive: 0.5),
    Label3d('Libri'),
  ],
);

final station = SceneEntity(
  id: 'postazione',
  name: 'postazione',
  components: [
    const Placement(pos: Vec3(0, 0.9, 2.5)),
    Workstation(agent: ricercaRef, body: BodySpec.forAgent(ricercaRef)),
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

CatalogItem saved(String id, String name, List<SceneComponent> parts) =>
    CatalogItem(
      id: id,
      name: name,
      savedAt: DateTime.utc(2026, 11, 12),
      entity: SceneEntity(id: id, name: name, components: parts),
    );

void main() {
  test('un nome solo per il catalogo della persona: «Il mio catalogo», mai '
      '«tuo catalogo» negli avvisi, negli esiti o nei suggerimenti', () {
    final found = <String>[];
    for (final f
        in Directory('lib/features/workspace3d')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart'))) {
      for (final (i, line) in f.readAsLinesSync().indexed) {
        if (line.trimLeft().startsWith('//')) continue;
        if (RegExp(r'\btuo catalogo\b', caseSensitive: false).hasMatch(line)) {
          found.add('${f.path}:${i + 1}: ${line.trim()}');
        }
      }
    }
    expect(found, isEmpty);
  });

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
    WidgetTester tester,
    List<SceneEntity> entities, {
    CatalogLoad catalog = const CatalogLoad([]),
  }) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = FakeWorkspaceStore(roomWith(entities))..nextCatalog = catalog;
    final container = ProviderContainer(
      overrides: [
        ...dashboardShellOverrides(),
        extendedSettingsProvider.overrideWith(
          (ref) =>
              FixedSettings(const ExtendedAppSettings(powerSaveEnabled: true)),
        ),
        ambientLevelProvider.overrideWith((ref) => const Stream.empty()),
        workspaceStoreProvider.overrideWithValue(store),
        projectAgentsProvider.overrideWith(
          (ref, path) async => path == rete7
              ? ProjectAgentListing(
                  projectExists: true,
                  agents: const [
                    ProjectAgent(id: 'ricerca', name: 'Ricerca', role: 'Cerca'),
                  ],
                )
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

  Future<void> choose(WidgetTester tester, String id) async {
    await tapKey(tester, 'workspace3d.list');
    await tapKey(tester, 'workspace3d.list.$id');
  }

  String? status(WidgetTester tester) {
    final f = find.byKey(const ValueKey('workspace3d.status'));
    if (f.evaluate().isEmpty) return null;
    return tester.widget<Text>(f).data;
  }

  FakeWorkspaceStore storeOf(ProviderContainer c) =>
      c.read(workspaceStoreProvider) as FakeWorkspaceStore;

  Future<void> closePanel(WidgetTester tester) async {
    await tester.tap(findTooltip('Chiudi (Esc)').last);
    await tester.pumpAndSettle();
  }

  testWidgets('il catalogo si legge alla prima apertura del Catalogo, non '
      'all\'avvio; vuoto dice come si riempie', (tester) async {
    final c = await pumpRoom(tester, []);
    expect(storeOf(c).loadCatalogCalls, 0);

    await tapKey(tester, 'workspace3d.catalog');
    expect(storeOf(c).loadCatalogCalls, 1);
    // Una scheda sua, la terza: dopo Postazioni e Forme, prima di Modelli
    // (in ordine di lettura: le schede vanno a capo col carattere grande).
    Offset at(String tab) =>
        tester.getTopLeft(find.byKey(ValueKey('workspace3d.catalog.tab.$tab')));
    bool before(Offset a, Offset b) =>
        a.dy < b.dy || (a.dy == b.dy && a.dx < b.dx);
    expect(before(at('shapes'), at('mine')), isTrue);
    expect(before(at('mine'), at('models')), isTrue);
    await tapKey(tester, 'workspace3d.catalog.tab.mine');
    // La voce del menu «Altro» come la vede la persona, poi la nota.
    expect(
      find.text(
        'Salva qui un oggetto dalla barra: «Altro», poi «Salva in «Il mio '
        'catalogo»…».',
      ),
      findsOneWidget,
    );
    // «Importa una creazione…» sta qui, accanto alle creazioni.
    expect(
      find.byKey(const ValueKey('workspace3d.catalog.share')),
      findsOneWidget,
    );

    await closePanel(tester);
    await tapKey(tester, 'workspace3d.catalog');
    expect(storeOf(c).loadCatalogCalls, 1);
    // Riaperto, sull'ultima scheda vista.
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(const ValueKey('workspace3d.catalog.tab.mine')),
          )
          .selected,
      isTrue,
    );
  });

  testWidgets('salvo un cubo viola con scritta, lo tolgo, lo rimetto dal '
      'Catalogo: stessi pezzi, una sola aggiunta, Ctrl+Z la toglie', (
    tester,
  ) async {
    final c = await pumpRoom(tester, [violetCube]);
    await choose(tester, 'cubo');

    await tapKey(tester, 'workspace3d.edit.more');
    expect(find.text('Salva in «Il mio catalogo»…'), findsOneWidget);
    await tapKey(tester, 'workspace3d.edit.save');
    final field = find.byKey(const ValueKey('workspace3d.rename.field'));
    expect(tester.widget<TextField>(field).controller!.text, 'Cubo');
    await tester.enterText(field, 'Libreria viola');
    await tapKey(tester, 'workspace3d.rename.apply');

    expect(
      status(tester),
      'Salvato in «Il mio catalogo» come «Libreria viola».',
    );
    final item = c.read(personalCatalogProvider).items.single;
    expect(item.id, 'libreria-viola');
    expect(storeOf(c).savedCatalogs.single.single, item);
    // Salvare non cambia la stanza.
    expect(storeOf(c).logged, isEmpty);

    await tapKey(tester, 'workspace3d.edit.remove');
    expect(
      c.read(workspaceSceneProvider).scene.entities.containsKey('cubo'),
      isFalse,
    );
    final before = storeOf(c).logged.length;

    await tapKey(tester, 'workspace3d.catalog');
    await tapKey(tester, 'workspace3d.catalog.tab.mine');
    final row = find.byKey(
      const ValueKey('workspace3d.catalog.mine.libreria-viola'),
    );
    expect(row, findsOneWidget);
    expect(
      find.descendant(
        of: row,
        matching: find.text('cubo · viola, luce propria 50 % · «Libri»'),
      ),
      findsOneWidget,
    );
    await tapKey(tester, 'workspace3d.catalog.mine.libreria-viola');

    final scene = c.read(workspaceSceneProvider).scene;
    final placed = scene.entities['libreria-viola']!;
    expect(placed.name, 'Libreria viola');
    expect(
      placed.get<Finish>(),
      const Finish(token: HudToken.violet, emissive: 0.5),
    );
    expect(placed.get<Label3d>(), const Label3d('Libri'));
    expect(placed.get<Shape>(), const Shape());
    expect(storeOf(c).logged.length, before + 1);
    expect((storeOf(c).logged.last['event']! as Map)['op'], 'add');
    expect(
      status(tester),
      '«Libreria viola» da «Il mio catalogo»: è nella stanza.',
    );
    // Scelto per la barra.
    expect(find.byKey(const ValueKey('workspace3d.editbar')), findsOneWidget);

    // Una seconda volta si numera come ogni aggiunta.
    await tapKey(tester, 'workspace3d.edit.done');
    await tapKey(tester, 'workspace3d.catalog');
    await tapKey(tester, 'workspace3d.catalog.mine.libreria-viola');
    expect(
      c.read(workspaceSceneProvider).scene.entities['libreria-viola-2']?.name,
      'Libreria viola 2',
    );

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
    expect(
      c
          .read(workspaceSceneProvider)
          .scene
          .entities
          .containsKey('libreria-viola-2'),
      isFalse,
    );
  });

  testWidgets('una postazione non ha «Salva in «Il mio catalogo»»', (
    tester,
  ) async {
    await pumpRoom(tester, [station]);
    await settle(tester);
    await tapKey(tester, 'workspace3d.list');
    await tapKey(tester, 'workspace3d.list.move.postazione');
    expect(find.byKey(const ValueKey('workspace3d.editbar')), findsOneWidget);
    expect(find.byKey(const ValueKey('workspace3d.edit.more')), findsNothing);
    expect(find.byKey(const ValueKey('workspace3d.edit.save')), findsNothing);
  });

  testWidgets('pieno: lo dice subito, senza chiedere il nome', (tester) async {
    final c = await pumpRoom(
      tester,
      [violetCube],
      catalog: CatalogLoad([
        for (var i = 0; i < kCatalogMax; i++)
          saved('c$i', 'C $i', const [Shape()]),
      ]),
    );
    await choose(tester, 'cubo');
    await tapKey(tester, 'workspace3d.edit.more');
    await tapKey(tester, 'workspace3d.edit.save');
    expect(
      find.byKey(const ValueKey('workspace3d.rename.field')),
      findsNothing,
    );
    expect(status(tester), '«Il mio catalogo» è pieno (64): togline uno.');
    expect(storeOf(c).savedCatalogs, isEmpty);
  });

  testWidgets('dal Catalogo: «Rinomina…» e «Togli da «Il mio catalogo»» '
      '(segno rosso, dopo un filo), poi «Rimetti»', (tester) async {
    final c = await pumpRoom(
      tester,
      [],
      catalog: CatalogLoad([
        saved('libreria', 'Libreria', const [Shape()]),
        saved('lampada', 'Lampada', const [
          Shape(shape: ShapeKind.cylinder),
          DataBinding(
            source: BindingSource.cpu,
            target: BindingTarget.emissive,
          ),
        ]),
      ]),
    );
    await tapKey(tester, 'workspace3d.catalog');
    await tapKey(tester, 'workspace3d.catalog.tab.mine');
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('workspace3d.catalog.mine.lampada')),
        matching: find.text('colonna — CPU · si illumina'),
      ),
      findsOneWidget,
    );

    await tapKey(tester, 'workspace3d.catalog.mine.menu.libreria');
    await tapKey(tester, 'workspace3d.catalog.mine.rename.libreria');
    await tester.enterText(
      find.byKey(const ValueKey('workspace3d.rename.field')),
      'Scaffale',
    );
    await tapKey(tester, 'workspace3d.rename.apply');
    expect(c.read(personalCatalogProvider).items.first.name, 'Scaffale');
    expect(
      find.byKey(const ValueKey('workspace3d.catalog.mine.said')),
      findsOneWidget,
    );
    expect(find.text('Ora si chiama «Scaffale».'), findsOneWidget);

    await tapKey(tester, 'workspace3d.catalog.mine.menu.libreria');
    // «Togli» in fondo, dopo un filo, in rosso; il nome proprio fra «».
    final remove = find.byKey(
      const ValueKey('workspace3d.catalog.mine.remove.libreria'),
    );
    expect(find.byType(PopupMenuDivider), findsOneWidget);
    expect(
      tester.getTopLeft(find.byType(PopupMenuDivider)).dy,
      lessThan(tester.getTopLeft(remove).dy),
    );
    final words = find.descendant(
      of: remove,
      matching: find.text('Togli da «Il mio catalogo»'),
    );
    // Il rosso sul segno, le parole bianche.
    expect(tester.widget<Text>(words).style?.color, Colors.white);
    expect(
      tester
          .widget<Icon>(
            find.descendant(of: remove, matching: find.byType(Icon)),
          )
          .color,
      HudTheme.danger,
    );
    await tapKey(tester, 'workspace3d.catalog.mine.remove.libreria');
    expect(c.read(personalCatalogProvider).items.map((i) => i.id), ['lampada']);
    expect(find.text('«Scaffale» tolto da «Il mio catalogo».'), findsOneWidget);
    await tapKey(tester, 'workspace3d.catalog.mine.undo');
    expect(c.read(personalCatalogProvider).items.map((i) => i.id), [
      'libreria',
      'lampada',
    ]);
    expect(storeOf(c).nextCatalog.items.first.name, 'Scaffale');
  });

  testWidgets('un modello che non è più nella libreria è spento e dice '
      'perché', (tester) async {
    await pumpRoom(
      tester,
      [],
      catalog: CatalogLoad([
        saved('statua', 'Statua', [MeshRef('a' * 64)]),
      ]),
    );
    await tapKey(tester, 'workspace3d.catalog');
    await tapKey(tester, 'workspace3d.catalog.tab.mine');
    final row = find.byKey(const ValueKey('workspace3d.catalog.mine.statua'));
    expect(tester.widget<ListTile>(row).onTap, isNull);
    expect(
      find.descendant(
        of: row,
        matching: find.text('Il modello non è più nella libreria'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('gli avvisi del catalogo si sommano a quelli della stanza', (
    tester,
  ) async {
    await pumpRoom(
      tester,
      [],
      catalog: const CatalogLoad(
        [],
        notices: [
          '«Il mio catalogo» era rovinato (x): l\'ho messo da parte come '
              'catalog.json.bad-1. Riparte vuoto.',
        ],
      ),
    );
    expect(find.byKey(const ValueKey('workspace3d.notice')), findsNothing);
    await tapKey(tester, 'workspace3d.catalog');
    await closePanel(tester);
    final chip = find.byKey(const ValueKey('workspace3d.notice'));
    expect(
      find.descendant(of: chip, matching: find.text('1 avviso')),
      findsOne,
    );
    // Detto una volta, come un problema: resta sotto la stanza.
    expect(status(tester), startsWith('«Il mio catalogo» era rovinato'));
    await tapKey(tester, 'workspace3d.notice');
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('workspace3d.notices.0')),
        matching: find.textContaining('«Il mio catalogo» era rovinato'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('tre cubi colorati che si toccano: «Salva come arredo…» li '
      'unisce in una voce del catalogo, la stanza non cambia; rimesso è un '
      'oggetto solo, senza «Colore…», e Ctrl+Z lo toglie', (tester) async {
    SceneEntity cube(String id, Vec3 at, HudToken token) => SceneEntity(
      id: id,
      name: id,
      components: [
        Placement(pos: at),
        const Shape(),
        Finish(token: token),
      ],
    );
    // In fondo alla stanza: la barra dell'oggetto scelto sta in basso.
    const spots = [
      Vec3(-3, 0.25, -2.5),
      Vec3(-2.5, 0.25, -2.5),
      Vec3(-2, 0.25, -2.5),
    ];
    final c = await pumpRoom(tester, [
      cube('viola', spots[0], HudToken.violet),
      cube('ambra', spots[1], HudToken.amber),
      cube('verde', spots[2], HudToken.ok),
    ]);
    for (final v in spots) {
      final room = tester.getRect(
        find.byKey(const ValueKey('workspace3d.far')),
      );
      // Il centro della faccia di sopra: il raggio non passa da un vicino.
      final top = v + const Vec3(0, 0.25, 0);
      final s = OrbitCamera.home.project(top, room.width, room.height)!;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tapAt(room.topLeft + Offset(s.x, s.y));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
    }
    expect(find.byKey(const ValueKey('workspace3d.multi')), findsOneWidget);
    expect(find.text('Salva come arredo…'), findsOneWidget);

    await tapKey(tester, 'workspace3d.multi.save');
    final field = find.byKey(const ValueKey('workspace3d.rename.field'));
    // Il nome proposto è quello della prima forma (in ordine di id), che
    // la persona ha chiamato «ambra»; qui lo cambia.
    expect(tester.widget<TextField>(field).controller!.text, 'ambra');
    await tester.enterText(field, 'Arredo');
    await tester.pump();
    await tapKey(tester, 'workspace3d.rename.apply');

    expect(
      status(tester),
      'Salvato in «Il mio catalogo» come «Arredo»: rimettilo dal Catalogo.',
    );
    final item = c.read(personalCatalogProvider).items.single;
    final furniture = item.entity.get<Furniture>()!;
    // In ordine di id: ambra, verde, viola.
    expect(
      [for (final p in furniture.parts) p.token],
      [HudToken.amber, HudToken.ok, HudToken.violet],
    );
    expect(furniture.size, const Vec3(1.5, 0.5, 0.5));
    // Salvare non cambia la stanza.
    expect(storeOf(c).logged, isEmpty);

    await tapKey(tester, 'workspace3d.multi.done');
    for (final id in ['viola', 'ambra', 'verde']) {
      await choose(tester, id);
      await tapKey(tester, 'workspace3d.edit.remove');
    }
    expect(
      c
          .read(workspaceSceneProvider)
          .scene
          .entities
          .keys
          .where((id) => id != 'core'),
      isEmpty,
    );
    final before = storeOf(c).logged.length;

    await tapKey(tester, 'workspace3d.catalog');
    await tapKey(tester, 'workspace3d.catalog.tab.mine');
    final row = find.byKey(const ValueKey('workspace3d.catalog.mine.arredo'));
    expect(
      find.descendant(of: row, matching: find.text('arredo · 3 forme')),
      findsOneWidget,
    );
    await tapKey(tester, 'workspace3d.catalog.mine.arredo');

    final scene = c.read(workspaceSceneProvider).scene;
    expect(scene.entities.keys.where((id) => id != 'core').toList(), [
      'arredo',
    ]);
    expect(scene.entities['arredo']!.get<Furniture>(), furniture);
    expect(storeOf(c).logged.length, before + 1);
    expect((storeOf(c).logged.last['event']! as Map)['op'], 'add');
    // La barra dell'arredo: niente «Colore…», i colori sono delle forme.
    expect(find.byKey(const ValueKey('workspace3d.editbar')), findsOneWidget);
    expect(find.text('Colore…'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await settle(tester);
    expect(status(tester), 'Un arredo tiene i colori delle sue forme.');
    expect(storeOf(c).logged.length, before + 1);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
    expect(
      c.read(workspaceSceneProvider).scene.entities.containsKey('arredo'),
      isFalse,
    );
  });

  testWidgets('forme che non si toccano: «Salva come arredo…» dice perché, '
      'senza chiedere il nome', (tester) async {
    final c = await pumpRoom(tester, [
      SceneEntity(
        id: 'a',
        components: const [
          Placement(pos: Vec3(-3, 0.25, -2.5)),
          Shape(),
        ],
      ),
      SceneEntity(
        id: 'b',
        components: const [
          Placement(pos: Vec3(-2, 0.25, -2.5)),
          Shape(),
        ],
      ),
    ]);
    // Il centro della faccia di sopra, in fondo alla stanza.
    for (final v in const [Vec3(-3, 0.5, -2.5), Vec3(-2, 0.5, -2.5)]) {
      final room = tester.getRect(
        find.byKey(const ValueKey('workspace3d.far')),
      );
      final s = OrbitCamera.home.project(v, room.width, room.height)!;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tapAt(room.topLeft + Offset(s.x, s.y));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
    }
    expect(find.byKey(const ValueKey('workspace3d.multi')), findsOneWidget);
    await tapKey(tester, 'workspace3d.multi.save');
    expect(
      find.byKey(const ValueKey('workspace3d.rename.field')),
      findsNothing,
    );
    expect(status(tester), 'Le forme devono toccarsi.');
    expect(c.read(personalCatalogProvider).items, isEmpty);
  });
}
