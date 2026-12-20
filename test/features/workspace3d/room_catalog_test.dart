import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/project_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent_listing.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart'
    show WorkspaceProject;
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/workspace3d/assets/asset_info.dart';
import 'package:brainiac_plus/features/workspace3d/data/workspace_store.dart';
import 'package:brainiac_plus/features/workspace3d/guide/room_guide.dart';
import 'package:brainiac_plus/features/workspace3d/live/live_readings.dart';
import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/providers/live_bindings_provider.dart';
import 'package:brainiac_plus/features/workspace3d/providers/office_roster_provider.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/validator.dart';
import 'package:brainiac_plus/features/workspace3d/widgets/room_panels.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../dashboard/dashboard_fakes.dart';

import '../../support/find_tooltip.dart';

/// Un modello della libreria con [triangles] triangoli.
AssetInfo model(String c, String name, int triangles) => AssetInfo(
  id: c * 64,
  name: name,
  triangles: triangles,
  size: const Vec3(1, 1, 1),
);

/// Quello che Orca sente, da quando lo si chiama.
List<String> listenToOrca(WidgetTester tester) {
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

/// La chiave del widget che ha il focus, risalendo fino a una che inizia
/// con [prefix].
String? focusedKey(String prefix) {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return null;
  String? found;
  context.visitAncestorElements((e) {
    final key = e.widget.key;
    if (key is ValueKey<String> && key.value.startsWith(prefix)) {
      found = key.value;
      return false;
    }
    return true;
  });
  return found;
}

void main() {
  /// Le schede che il Catalogo ha detto di aver aperto.
  late List<CatalogTab> tabs;

  /// Apre il Catalogo con [usage] e [library] e restituisce cosa si sceglie.
  Future<List<CatalogChoice?>> openCatalog(
    WidgetTester tester, {
    RoomUsage usage = (objects: 0, stations: 0, triangles: 0),
    List<AssetInfo> library = const [],
    Size size = const Size(1280, 900),
    CatalogTab tab = CatalogTab.stations,
    List<WorkspaceProject> projects = kFakeProjects,
    List<ProjectAgent> team = const [],
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tabs = [];
    final picks = <CatalogChoice?>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          workspaceProjectsProvider.overrideWith((ref) async => projects),
          projectAgentsProvider.overrideWith(
            (ref, path) async =>
                ProjectAgentListing(projectExists: true, agents: team),
          ),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => picks.add(
                await showCatalog(
                  context,
                  library: library,
                  usage: usage,
                  tab: tab,
                  onTab: tabs.add,
                ),
              ),
              child: const Text('apri'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('apri'));
    await tester.pumpAndSettle();
    return picks;
  }

  ListTile tile(WidgetTester tester, String key) =>
      tester.widget<ListTile>(find.byKey(ValueKey(key)));

  double top(WidgetTester tester, Finder f) => tester.getTopLeft(f).dy;

  bool selected(WidgetTester tester, CatalogTab t) => tester
      .widget<ChoiceChip>(
        find.byKey(ValueKey('workspace3d.catalog.tab.${t.name}')),
      )
      .selected;

  testWidgets('si apre su Postazioni: quattro schede in cima, una nota '
      'breve, e la riga dell\'uso solo quando serve', (tester) async {
    await openCatalog(
      tester,
      usage: (objects: 9, stations: 3, triangles: 12000),
    );

    for (final t in CatalogTab.values) {
      expect(
        find.byKey(ValueKey('workspace3d.catalog.tab.${t.name}')),
        findsOneWidget,
        reason: t.name,
      );
    }
    expect(find.text('Postazioni'), findsOneWidget);
    expect(find.text('Forme'), findsOneWidget);
    expect(find.text('Il mio catalogo'), findsOneWidget);
    expect(find.text('Modelli'), findsOneWidget);
    expect(selected(tester, CatalogTab.stations), isTrue);
    expect(selected(tester, CatalogTab.shapes), isFalse);
    // La scelta ha la spunta al posto del segno e le parole bianche.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('workspace3d.catalog.tab.stations')),
        matching: find.byIcon(AppIcons.check),
      ),
      findsOneWidget,
    );

    expect(find.text(kStationsTabNote), findsOneWidget);
    expect(
      top(
        tester,
        find.byKey(const ValueKey('workspace3d.catalog.tab.stations')),
      ),
      lessThan(top(tester, find.text(kStationsTabNote))),
    );
    // Sotto l'80 % dei tetti la riga dell'uso sta solo in Modelli.
    expect(find.byKey(const ValueKey('workspace3d.usage')), findsNothing);
    // Le forme e i modelli stanno nelle loro schede.
    expect(
      find.byKey(const ValueKey('workspace3d.catalog.cubo')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('workspace3d.catalog.import')),
      findsNothing,
    );
    // «Rileggi i sottoagenti» è un'icona nella riga delle schede.
    expect(
      find.byKey(const ValueKey('workspace3d.stations.reload')),
      findsOneWidget,
    );
    expect(find.text('Rileggi i sottoagenti'), findsNothing);
    // Il focus parte dal primo progetto, non da «Rileggi».
    expect(
      focusedKey('workspace3d.stations.'),
      'workspace3d.stations.project./ws/rete7',
    );
    // Due progetti: chiusi, e senza «Tutta la squadra» finché non si apre.
    expect(find.text('Tutta la squadra'), findsNothing);
    expect(find.text('Apri per scegliere un agente'), findsNothing);
  });

  testWidgets('(a) a 1000 × 700 la scheda Forme: cinque tessere in vista '
      'senza scorrere, e una tocca mette la forma', (tester) async {
    final picks = await openCatalog(
      tester,
      size: const Size(1000, 700),
      tab: CatalogTab.shapes,
    );
    expect(selected(tester, CatalogTab.shapes), isTrue);
    final panel = tester.getRect(
      find.byKey(const ValueKey('workspace3d.panel')),
    );
    for (final s in CatalogShape.values) {
      final f = find.byKey(ValueKey('workspace3d.catalog.${s.id}'));
      expect(f, findsOneWidget, reason: s.id);
      final r = tester.getRect(f);
      expect(panel.contains(r.topLeft), isTrue, reason: s.id);
      expect(panel.contains(r.bottomRight), isTrue, reason: s.id);
      // Una tessera: l'icona sopra il nome.
      expect(
        top(tester, find.descendant(of: f, matching: find.byIcon(s.icon))),
        lessThan(
          top(tester, find.descendant(of: f, matching: find.text(s.label))),
        ),
        reason: s.id,
      );
    }
    // La nota delle forme non c'è più, e nemmeno la riga dell'uso.
    expect(find.textContaining('valore vivo dell\'app'), findsNothing);
    expect(find.byKey(const ValueKey('workspace3d.usage')), findsNothing);
    // Il focus parte dalla prima tessera.
    expect(focusedKey('workspace3d.catalog.'), 'workspace3d.catalog.cubo');

    await tester.tap(find.byKey(const ValueKey('workspace3d.catalog.sfera')));
    await tester.pumpAndSettle();
    expect((picks.single! as PickShape).shape, CatalogShape.sphere);
  });

  testWidgets('ogni forma ha la sua icona', (tester) async {
    await openCatalog(tester, tab: CatalogTab.shapes);
    IconData? iconOf(String id) => tester
        .widget<Icon>(
          find.descendant(
            of: find.byKey(ValueKey('workspace3d.catalog.$id')),
            matching: find.byType(Icon),
          ),
        )
        .icon;
    expect(iconOf('cubo'), AppIcons.shapeBox);
    expect(iconOf('colonna'), AppIcons.shapeCylinder);
    expect(iconOf('sfera'), AppIcons.shapeSphere);
    expect(iconOf('anello'), AppIcons.shapeTorus);
    expect(iconOf('tappeto'), AppIcons.shapeRug);
  });

  testWidgets('le frecce passano da una scheda all\'altra quando una ha il '
      'focus, e Orca sente quale', (tester) async {
    final heard = listenToOrca(tester);
    await openCatalog(tester);
    await tester.tap(
      find.byKey(const ValueKey('workspace3d.catalog.tab.shapes')),
    );
    await tester.pumpAndSettle();
    expect(tabs, [CatalogTab.shapes]);
    expect(heard.last, chosenWords('Forme'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    // Sull'ultima la freccia a destra non fa niente.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(tabs, [
      CatalogTab.shapes,
      CatalogTab.mine,
      CatalogTab.models,
      CatalogTab.mine,
    ]);
    expect(selected(tester, CatalogTab.mine), isTrue);
    expect(
      focusedKey('workspace3d.catalog.tab.'),
      'workspace3d.catalog.tab.mine',
    );
    expect(heard.last, chosenWords('Il mio catalogo'));
    // «Il mio catalogo» ha «Importa una creazione…».
    expect(find.byKey(const ValueKey('workspace3d.catalog.share')), findsOne);
  });

  testWidgets('(d) la riga dell\'uso: in Modelli sempre, nelle altre schede '
      'solo oltre l\'80 % di un tetto', (tester) async {
    Future<void> close() async {
      await tester.tap(findTooltip('Chiudi (Esc)'));
      await tester.pumpAndSettle();
    }

    await openCatalog(tester, tab: CatalogTab.shapes);
    expect(find.byKey(const ValueKey('workspace3d.usage')), findsNothing);
    await close();

    await openCatalog(
      tester,
      tab: CatalogTab.shapes,
      usage: (objects: 60, stations: 0, triangles: 0),
    );
    expect(
      find.text(
        'Postazioni 0 di 12 · oggetti 60 di 64 · triangoli 0 di 40 000',
      ),
      findsOneWidget,
    );
    await close();

    await openCatalog(tester, tab: CatalogTab.models);
    expect(find.byKey(const ValueKey('workspace3d.usage')), findsOneWidget);
  });

  testWidgets('un modello che non ci sta è spento e dice quanti triangoli '
      'restano; quello che ci sta si sceglie', (tester) async {
    final big = model('a', 'Libreria grande', 9000);
    final small = model('b', 'Vaso', 800);
    final picks = await openCatalog(
      tester,
      usage: (objects: 4, stations: 0, triangles: 32000),
      library: [big, small],
      tab: CatalogTab.models,
    );
    // I limiti di un modello stanno nel suggerimento, non in una riga.
    expect(findTooltip(kGlbLimits), findsOneWidget);
    expect(find.text('Importa un modello .glb…'), findsOneWidget);

    final off = tile(tester, 'workspace3d.catalog.asset.${big.id}');
    expect(off.onTap, isNull);
    expect(off.enabled, isFalse);
    expect(find.text('Ha 9 000 triangoli, ne restano 8 000'), findsOneWidget);

    final on = tile(tester, 'workspace3d.catalog.asset.${small.id}');
    expect(on.onTap, isNotNull);
    expect(find.text('800 triangoli'), findsOneWidget);

    await tester.ensureVisible(
      find.byKey(ValueKey('workspace3d.catalog.asset.${small.id}')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(ValueKey('workspace3d.catalog.asset.${small.id}')),
    );
    await tester.pumpAndSettle();
    expect((picks.single! as PickAsset).asset, small);
  });

  testWidgets('(c) un progetto solo è aperto, e la sua prima riga è «Tutta '
      'la squadra», col focus: niente secondo dialogo', (tester) async {
    final picks = await openCatalog(
      tester,
      projects: [kFakeProjects.first],
      team: const [
        ProjectAgent(id: 'gameplay', name: 'Gameplay', role: 'Regole'),
      ],
    );
    final all = find.byKey(
      const ValueKey('workspace3d.catalog.arrange./ws/rete7'),
    );
    expect(all, findsOneWidget);
    expect(find.text('Tutta la squadra'), findsOneWidget);
    expect(find.text(wholeTeamWords(2)), findsOneWidget);
    expect(
      top(tester, all),
      lessThan(
        top(
          tester,
          find.byKey(
            const ValueKey('workspace3d.station.project:gameplay@/ws/rete7'),
          ),
        ),
      ),
    );
    expect(
      focusedKey('workspace3d.catalog.arrange'),
      'workspace3d.catalog.arrange./ws/rete7',
    );

    await tester.tap(all);
    await tester.pumpAndSettle();
    final pick = picks.single! as PickArrange;
    expect(pick.project, (name: 'rete7', path: '/ws/rete7'));
  });

  testWidgets('il Catalogo è alto al massimo lo schermo meno 80 px, e non '
      'salta cambiando scheda', (tester) async {
    await openCatalog(
      tester,
      size: const Size(1000, 600),
      library: [for (final c in 'abcdefgh'.split('')) model(c, 'M $c', 10)],
      tab: CatalogTab.models,
    );
    final panel = tester.getRect(
      find.byKey(const ValueKey('workspace3d.panel')),
    );
    expect(panel.height, lessThanOrEqualTo(600 - 80 + 0.5));
    await tester.tap(
      find.byKey(const ValueKey('workspace3d.catalog.tab.shapes')),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byKey(const ValueKey('workspace3d.panel'))),
      panel,
    );
  });

  group('Elenco', () {
    /// Le scelte dell'Elenco, una per tocco di casella.
    late List<Set<String>> live;

    Future<List<ListPick?>> openList(
      WidgetTester tester, {
      ReadOnlyReason? readOnly,
      List<SceneEntity> entities = const [],
      Set<String> picked = const {},
      Size size = const Size(1280, 900),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      live = [];
      final picks = <ListPick?>[];
      await tester.pumpWidget(
        ProviderScope(
          // Niente stanza vera dietro l'Elenco: le righe leggono valori vivi
          // e roster, qui vuoti.
          overrides: [
            bindingLooksProvider.overrideWithValue(BindingLooks.empty),
            officeRosterProvider.overrideWithValue(const []),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () async => picks.add(
                  await showEntityList(
                    context,
                    entities: entities,
                    readOnly: readOnly,
                    picked: picked,
                    onPicked: live.add,
                  ),
                ),
                child: const Text('apri'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('apri'));
      await tester.pumpAndSettle();
      return picks;
    }

    SceneEntity thing(String id, {String? name, String? label}) => SceneEntity(
      id: id,
      name: name ?? id,
      components: [
        const Placement(pos: Vec3(0, 0.25, 0)),
        const Shape(),
        if (label != null) Label3d(label),
      ],
    );

    testWidgets('vuoto, invita al Catalogo con un pulsante', (tester) async {
      final picks = await openList(tester);
      expect(find.text('Elenco: agenti e oggetti'), findsOneWidget);
      expect(
        find.text(
          'Ancora niente qui. Metti una postazione per un agente, o un '
          'oggetto, dal Catalogo.',
        ),
        findsOneWidget,
      );
      // Niente da svuotare né da scegliere: la riga delle azioni non c'è.
      expect(
        find.byKey(const ValueKey('workspace3d.list.clear')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('workspace3d.list.done')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('workspace3d.list.catalog')));
      await tester.pumpAndSettle();
      expect(picks.single, (id: '', action: ListAction.catalog));
    });

    testWidgets('in sola lettura niente invito, e la causa vera', (
      tester,
    ) async {
      await openList(tester, readOnly: ReadOnlyReason.symlink);
      expect(
        find.byKey(const ValueKey('workspace3d.list.readonly')),
        findsOneWidget,
      );
      expect(
        find.text(
          '${readOnlyWords(ReadOnlyReason.symlink)} Niente è stato cancellato.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Non riesco a leggere'), findsNothing);
      expect(
        find.byKey(const ValueKey('workspace3d.list.catalog')),
        findsNothing,
      );
    });

    testWidgets('tre caselle: l\'Elenco resta aperto, la scelta cambia in '
        'diretta e Orca la sente; «Fatto (3)» chiude', (tester) async {
      final heard = listenToOrca(tester);
      final picks = await openList(
        tester,
        entities: [
          thing('a', name: 'Alfa'),
          thing('b'),
          thing('c'),
          thing('d'),
        ],
      );
      final box = find.byKey(const ValueKey('workspace3d.list.add.a'));
      expect(box, findsOneWidget);
      final semantics = tester.ensureSemantics();
      expect(
        find.bySemanticsLabel('Scegli «Alfa» insieme ad altri'),
        findsOneWidget,
      );
      semantics.dispose();
      for (final id in ['a', 'b', 'c']) {
        await tester.tap(find.byKey(ValueKey('workspace3d.list.add.$id')));
        await tester.pumpAndSettle();
      }
      expect(find.byKey(const ValueKey('workspace3d.panel')), findsOneWidget);
      expect(live.last, {'a', 'b', 'c'});
      expect(live, hasLength(3));
      expect(heard.last, 'Aggiunto «c»: 3 scelti.');
      expect(
        tester
            .widget<Checkbox>(
              find.byKey(const ValueKey('workspace3d.list.add.b')),
            )
            .value,
        isTrue,
      );
      expect(find.text('Fatto (3)'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('workspace3d.list.add.b')));
      await tester.pumpAndSettle();
      expect(live.last, {'a', 'c'});
      expect(heard.last, 'Tolto «b»: 2 scelti.');
      expect(find.text('Fatto (2)'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('workspace3d.list.done')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('workspace3d.panel')), findsNothing);
      expect(picks.single, isNull);
    });

    testWidgets('una riga toccata sceglie solo quell\'oggetto e chiude', (
      tester,
    ) async {
      final picks = await openList(
        tester,
        entities: [thing('a'), thing('b')],
        picked: {'a'},
      );
      expect(
        tester
            .widget<Checkbox>(
              find.byKey(const ValueKey('workspace3d.list.add.a')),
            )
            .value,
        isTrue,
      );
      expect(find.text('Fatto (1)'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('workspace3d.list.b')));
      await tester.pumpAndSettle();
      expect(picks.single, (id: 'b', action: ListAction.select));
      expect(live, isEmpty);
    });

    testWidgets('oltre 8 righe c\'è il filtro, col focus: cerca nei nomi e '
        'nelle scritte', (tester) async {
      await openList(
        tester,
        size: const Size(1000, 700),
        entities: [
          thing('cubo', name: 'Cubo'),
          thing('cubo-2', name: 'Cubo 2'),
          thing('libro', name: 'Libro', label: 'Cubo dei libri'),
          for (var i = 0; i < 7; i++) thing('sfera-$i', name: 'Sfera $i'),
        ],
      );
      final filter = find.byKey(const ValueKey('workspace3d.list.filter'));
      expect(filter, findsOneWidget);
      expect(focusedKey('workspace3d.list.filter'), 'workspace3d.list.filter');
      await tester.enterText(filter, 'cubo');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('workspace3d.list.cubo')), findsOne);
      expect(find.byKey(const ValueKey('workspace3d.list.cubo-2')), findsOne);
      expect(find.byKey(const ValueKey('workspace3d.list.libro')), findsOne);
      expect(
        find.byKey(const ValueKey('workspace3d.list.sfera-0')),
        findsNothing,
      );

      await tester.enterText(filter, 'zzz');
      await tester.pumpAndSettle();
      expect(find.text('Nessuna riga con «zzz».'), findsOneWidget);
    });

    testWidgets('fino a 8 righe niente filtro; «Svuota la stanza…» è in basso '
        'a sinistra, col segno rosso, e non è il primo posto del Tab', (
      tester,
    ) async {
      await openList(tester, entities: [thing('a'), thing('b')]);
      expect(
        find.byKey(const ValueKey('workspace3d.list.filter')),
        findsNothing,
      );
      final clear = find.byKey(const ValueKey('workspace3d.list.clear'));
      expect(clear, findsOneWidget);
      expect(find.text('Svuota la stanza…'), findsOneWidget);
      final button = tester.widget<TextButton>(
        find.descendant(of: clear, matching: find.bySubtype<TextButton>()),
      );
      expect(button.onPressed, isNotNull);
      // Il rosso sul segno, le parole bianche (il rosso sul pannello stava a
      // 3,77:1).
      expect(
        button.style?.foregroundColor?.resolve(const {}),
        isNot(HudTheme.danger),
      );
      expect(
        tester
            .widget<Icon>(
              find.descendant(of: clear, matching: find.byType(Icon)),
            )
            .color,
        HudTheme.danger,
      );
      // In basso, sotto le righe, e a sinistra.
      final panel = tester.getRect(
        find.byKey(const ValueKey('workspace3d.panel')),
      );
      final at = tester.getRect(clear);
      expect(
        at.top,
        greaterThan(
          tester
              .getRect(find.byKey(const ValueKey('workspace3d.list.b')))
              .bottom,
        ),
      );
      expect(at.left - panel.left, lessThan(40));
      // Il primo posto è la prima riga.
      expect(focusedKey('workspace3d.list.'), 'workspace3d.list.a');
    });

    testWidgets('senza niente da togliere «Svuota» è spento e dice perché', (
      tester,
    ) async {
      await openList(
        tester,
        entities: [
          SceneEntity(
            id: 'postazione',
            components: [
              const Placement(pos: Vec3(0, 0.9, 0)),
              Workstation(
                agent: const AgentRef(
                  kind: AgentRefKind.generalist,
                  projectPath: '/p',
                ),
                body: BodySpec.forAgent(
                  const AgentRef(
                    kind: AgentRefKind.generalist,
                    projectPath: '/p',
                  ),
                ),
              ),
            ],
          ),
        ],
      );
      final clear = find.byKey(const ValueKey('workspace3d.list.clear'));
      expect(
        tester
            .widget<TextButton>(
              find.descendant(
                of: clear,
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
      // Una postazione non ha la casella: si sposta una per volta.
      expect(
        find.byKey(const ValueKey('workspace3d.list.add.postazione')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('workspace3d.list.reload')),
        findsOneWidget,
      );
    });
  });
}
