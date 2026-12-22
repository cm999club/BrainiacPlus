import 'dart:math' as math;

import 'package:brainiac_plus/core/navigation/navigation_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/agent_renames_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/project_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent_listing.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/workspace3d/data/workspace_store.dart';
import 'package:brainiac_plus/features/workspace3d/guide/room_guide.dart';
import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_words.dart';
import 'package:brainiac_plus/features/workspace3d/office/presence.dart';
import 'package:brainiac_plus/features/workspace3d/providers/office_presence_provider.dart';
import 'package:brainiac_plus/features/workspace3d/providers/workspace_scene_provider.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/layers.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_ops.dart';
import 'package:brainiac_plus/features/workspace3d/screens/workspace3d_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../dashboard/dashboard_fakes.dart';
import 'fake_workspace_store.dart';

import '../../support/find_tooltip.dart';

/// I progetti finti della plancia (`kFakeProjects`).
const rete7 = '/ws/rete7';
const australo = '/ws/arborurbano';

AgentRef sub(String id, [String path = rete7]) =>
    AgentRef(kind: AgentRefKind.project, projectPath: path, agentId: id);

const gameplay = ProjectAgent(
  id: 'gameplay',
  name: 'Gameplay',
  role: 'Scrive le regole del gioco',
);
const rotto = ProjectAgent(
  id: 'rotto',
  name: '',
  readable: false,
  problems: ['intestazione non leggibile'],
);

/// I sottoagenti in più di rete7 per un test (rinomine: il nome nuovo c'è,
/// quello vecchio no). Vuoto a ogni test.
final rete7Extra = <ProjectAgent>[];

Map<String, ProjectAgentListing> get listings => {
  rete7: ProjectAgentListing(
    projectExists: true,
    agents: [gameplay, rotto, ...rete7Extra],
  ),
  australo: ProjectAgentListing(projectExists: true),
};

ProjectAgent agentNamed(String id, String name) =>
    ProjectAgent(id: id, name: name, role: 'r');

SceneEntity stationOf(
  String id,
  AgentRef ref, {
  Vec3 pos = const Vec3(0, 0.9, 2.5),
  BodySpec? body,
}) => SceneEntity(
  id: id,
  name: id,
  components: [
    Placement(pos: pos),
    Workstation(agent: ref, body: body ?? BodySpec.forAgent(ref)),
  ],
);

WorkspaceLoad roomWith(List<SceneEntity> entities) {
  var state = WorkspaceState.empty;
  for (final e in entities) {
    state = state.withUserOp(AddEntity(e));
  }
  return WorkspaceLoad(state);
}

void main() {
  late ShellHandle shell;
  final reads = <String>[];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    reads.clear();
    rete7Extra.clear();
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
    FakeWorkspaceStore? store,
    int seed = 7,
    List<Override> extra = const [],
  }) async {
    tester.view.physicalSize = const Size(1280, 900);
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
        workspaceRandomProvider.overrideWithValue(math.Random(seed)),
        // Una postazione messa apre la Scheda, che legge il curriculum: in
        // memoria, mai dal file della macchina.
        knowledgeGraphProvider.overrideWith(
          (ref) => KnowledgeGraphController(),
        ),
        projectAgentsProvider.overrideWith((ref, path) async {
          reads.add(path);
          return listings[path] ?? ProjectAgentListing(projectExists: false);
        }),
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
    await settle(tester);
    return container;
  }

  Workstation stationIn(ProviderContainer c, String id) =>
      c.read(workspaceSceneProvider).scene.entities[id]!.get<Workstation>()!;

  Future<void> tapKey(WidgetTester tester, String key) async {
    final finder = find.byKey(ValueKey(key));
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await settle(tester);
    await tester.pumpAndSettle();
  }

  ListTile tile(WidgetTester tester, String key) =>
      tester.widget<ListTile>(find.byKey(ValueKey(key)));

  String status(WidgetTester tester) => tester
      .widget<Text>(find.byKey(const ValueKey('workspace3d.status')))
      .data!;

  testWidgets('Catalogo → Postazioni: il progetto si legge solo aperto, '
      'l\'illeggibile è grigio col perché, la posa mette il corpo di '
      'partenza e chi è seduto resta segnato', (tester) async {
    final store = FakeWorkspaceStore();
    final c = await pumpRoom(tester, store: store);
    expect(reads, isEmpty);

    await tapKey(tester, 'workspace3d.catalog');
    expect(find.text(kStationsTabNote), findsOneWidget);
    // Chiuso, il progetto non si legge.
    expect(reads, isEmpty);
    await tapKey(tester, 'workspace3d.stations.project.$rete7');
    expect(reads, [rete7]);

    expect(find.text('Generalista'), findsOneWidget);
    expect(find.text('Scrive le regole del gioco'), findsOneWidget);
    final broken = tile(tester, 'workspace3d.station.project:rotto@$rete7');
    expect(broken.enabled, isFalse);
    expect(
      find.text('Non si legge: intestazione non leggibile'),
      findsOneWidget,
    );

    await tapKey(tester, 'workspace3d.station.project:gameplay@$rete7');
    final view = c.read(workspaceSceneProvider);
    final placed = view.drawable.single;
    expect(placed.id, 'postazione');
    expect(placed.name, 'Gameplay');
    expect(
      placed.get<Workstation>(),
      Workstation(
        agent: sub('gameplay'),
        body: BodySpec.forAgent(sub('gameplay')),
      ),
    );
    expect(store.logged.last['author'], 'user');
    expect(
      status(tester),
      'Postazione di «Gameplay» messa: affidale un compito qui, o «Sposta» '
      'per metterla altrove.',
    );
    // Si apre la sua Scheda; «Sposta» porta alla barra, dove il corpo si
    // cambia.
    expect(
      find.byKey(const ValueKey('workspace3d.card.postazione')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('workspace3d.editbar')), findsNothing);
    await tapKey(tester, 'workspace3d.card.move');
    expect(find.byKey(const ValueKey('workspace3d.edit.body')), findsOneWidget);
    expect(find.byKey(const ValueKey('workspace3d.edit.color')), findsNothing);

    await tapKey(tester, 'workspace3d.catalog');
    await tapKey(tester, 'workspace3d.stations.project.$rete7');
    final again = tile(tester, 'workspace3d.station.project:gameplay@$rete7');
    expect(again.enabled, isFalse);
    expect(find.text('Ha già una postazione'), findsOneWidget);

    // «Rileggi» rilegge i sottoagenti.
    final before = reads.length;
    await tapKey(tester, 'workspace3d.stations.reload');
    expect(reads.length, greaterThan(before));
  });

  testWidgets('il generalista si posa come «Generalista di <progetto>»', (
    tester,
  ) async {
    final c = await pumpRoom(tester);
    await tapKey(tester, 'workspace3d.catalog');
    await tapKey(tester, 'workspace3d.stations.project.$australo');
    await tapKey(tester, 'workspace3d.station.project@$australo');
    final placed = c.read(workspaceSceneProvider).drawable.single;
    expect(placed.name, 'Generalista di arborurbano');
    expect(
      placed.get<Workstation>()!.agent,
      const AgentRef(kind: AgentRefKind.generalist, projectPath: australo),
    );
  });

  testWidgets('Elenco: gli agenti col loro stato; «Corpo…» a scelte chiuse, '
      'al massimo due accessori, applicato come modifica della persona', (
    tester,
  ) async {
    final store = FakeWorkspaceStore(
      roomWith([
        stationOf('postazione', sub('gameplay'), body: const BodySpec()),
      ]),
    );
    final c = await pumpRoom(tester, store: store);

    await tapKey(tester, 'workspace3d.list');
    expect(find.text('AGENTI'), findsOneWidget);
    // Nell'Elenco (la targhetta e il gettone sotto il dialogo hanno il loro).
    expect(
      find.descendant(of: find.byType(Dialog), matching: find.text('Gameplay')),
      findsOneWidget,
    );
    expect(find.text('rete7 · Al suo posto'), findsOneWidget);
    // «Sposta» la sceglie per la barra, dove c'è «Corpo…».
    await tapKey(tester, 'workspace3d.list.move.postazione');

    await tapKey(tester, 'workspace3d.edit.body');
    expect(find.text('Corpo di «Gameplay»'), findsOneWidget);
    await tapKey(tester, 'workspace3d.body.archetype.robot');
    await tapKey(tester, 'workspace3d.body.head.visor');
    await tapKey(tester, 'workspace3d.body.primary.violetSoft');
    await tapKey(tester, 'workspace3d.body.accessory.headphones');
    await tapKey(tester, 'workspace3d.body.accessory.antenna');
    // Due scelti: il terzo non si può.
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(const ValueKey('workspace3d.body.accessory.glasses')),
          )
          .onSelected,
      isNull,
    );
    // Occhiali e sciarpa: spenti tutti e due, col perché.
    expect(findTooltip('Al massimo due: togline uno'), findsNWidgets(2));
    await tapKey(tester, 'workspace3d.body.stature.0.9');
    await tapKey(tester, 'workspace3d.body.desk.console');
    final preview = tester.getSemantics(
      find.byKey(const ValueKey('workspace3d.body.preview')),
    );
    expect(preview.label, contains('Robot, testa a visiera'));
    await tapKey(tester, 'workspace3d.body.apply');

    final now = stationIn(c, 'postazione');
    expect(now.agent, sub('gameplay'));
    expect(now.desk, DeskStyle.console);
    expect(
      now.body,
      const BodySpec(
        archetype: BodyArchetype.robot,
        head: BodyHead.visor,
        primary: HudToken.violetSoft,
        accessories: {BodyAccessory.headphones, BodyAccessory.antenna},
        stature: 0.9,
      ),
    );
    expect(store.logged.last['author'], 'user');
    expect(status(tester), 'Corpo cambiato. Ctrl+Z la riporta com\'era.');

    // «C» su una postazione non le mette un colore: lo dice.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await settle(tester);
    await tester.pump();
    expect(
      c
          .read(workspaceSceneProvider)
          .scene
          .entities['postazione']!
          .get<Finish>(),
      isNull,
    );
    expect(status(tester), contains('«Corpo…»'));
  });

  testWidgets('«Casuale» sceglie dal seme e non tocca la scrivania; '
      '«Annulla» non cambia niente', (tester) async {
    final store = FakeWorkspaceStore(
      roomWith([
        stationOf('postazione', sub('gameplay'), body: const BodySpec()),
      ]),
    );
    final c = await pumpRoom(tester, store: store, seed: 11);
    await tapKey(tester, 'workspace3d.list');
    // «Sposta» la sceglie per la barra, dove c'è «Corpo…».
    await tapKey(tester, 'workspace3d.list.move.postazione');

    await tapKey(tester, 'workspace3d.edit.body');
    await tapKey(tester, 'workspace3d.body.archetype.drone');
    await tapKey(tester, 'workspace3d.body.cancel');
    expect(store.saved, isEmpty);
    expect(stationIn(c, 'postazione').body, const BodySpec());

    await tapKey(tester, 'workspace3d.edit.body');
    await tapKey(tester, 'workspace3d.body.random');
    await tapKey(tester, 'workspace3d.body.apply');
    final r = math.Random(11);
    final body = BodySpec.fromSeed(r.nextInt(1 << 32));
    expect(stationIn(c, 'postazione').body, body);
    // La scrivania resta la sua: «Casuale» cambia solo il corpo.
    expect(stationIn(c, 'postazione').desk, DeskStyle.classic);
    expect(bodyWords(body, DeskStyle.classic), isNotEmpty);
  });

  testWidgets('«Casuale» poi «Com\'era»: «Applica» non scrive niente e la '
      'stanza non dice niente', (tester) async {
    final store = FakeWorkspaceStore(
      roomWith([
        stationOf('postazione', sub('gameplay'), body: const BodySpec()),
      ]),
    );
    final c = await pumpRoom(tester, store: store, seed: 11);
    await tapKey(tester, 'workspace3d.list');
    await tapKey(tester, 'workspace3d.list.move.postazione');
    final logged = store.logged.length;
    final before = find.byKey(const ValueKey('workspace3d.status'));
    final saidBefore = before.evaluate().isEmpty ? null : status(tester);

    await tapKey(tester, 'workspace3d.edit.body');
    await tapKey(tester, 'workspace3d.body.random');
    await tapKey(tester, 'workspace3d.body.undo');
    await tapKey(tester, 'workspace3d.body.apply');
    expect(store.logged.length, logged);
    expect(stationIn(c, 'postazione').body, const BodySpec());
    final after = find.byKey(const ValueKey('workspace3d.status'));
    expect(after.evaluate().isEmpty ? null : status(tester), saidBefore);
  });

  testWidgets('un\'orfana: dice perché; «Ricollega a…» tiene il corpo', (
    tester,
  ) async {
    final lost = BodySpec.forAgent(sub('sparito'));
    final c = await pumpRoom(
      tester,
      store: FakeWorkspaceStore(
        roomWith([stationOf('postazione', sub('sparito'))]),
      ),
    );
    await tapKey(tester, 'workspace3d.list');
    expect(
      find.text(
        'rete7 · Non trovato: .brainiac/agents/sparito.md non c\'è più '
        '(rinominato o cancellato)',
      ),
      findsOneWidget,
    );
    await tapKey(tester, 'workspace3d.list.postazione');
    expect(find.byKey(const ValueKey('workspace3d.edit.problem')), findsOne);

    await tapKey(tester, 'workspace3d.edit.relink');
    expect(find.text('Ricollega la postazione di «sparito»'), findsOneWidget);
    expect(
      find.text('Ora è di «sparito»: scegli chi si siede qui.'),
      findsOneWidget,
    );
    await tapKey(tester, 'workspace3d.stations.project.$rete7');
    await tapKey(tester, 'workspace3d.station.project:gameplay@$rete7');

    final now = stationIn(c, 'postazione');
    expect(now.agent, sub('gameplay'));
    expect(now.body, lost);
    expect(
      status(tester),
      'Ricollegata a «Gameplay». Ctrl+Z la riporta a «sparito».',
    );
    expect(find.byKey(const ValueKey('workspace3d.edit.relink')), findsNothing);
  });

  testWidgets('rinomina: il banner sopra la striscia sposta la postazione '
      'come una modifica della persona, col suo corpo; Ctrl+Z la riporta', (
    tester,
  ) async {
    final store = FakeWorkspaceStore(
      roomWith([stationOf('postazione', sub('ricerca'))]),
    );
    rete7Extra.add(agentNamed('analisi', 'Analisi'));
    final c = await pumpRoom(tester, store: store);
    const banner = ValueKey('workspace3d.rename.postazione');
    expect(find.byKey(banner), findsNothing);

    c
        .read(agentRenamesProvider.notifier)
        .record(const AgentRename(rete7, 'ricerca', 'analisi', 'Analisi'));
    await settle(tester);
    expect(find.byKey(banner), findsOneWidget);
    expect(
      find.text(
        'Il sottoagente «ricerca» ora si chiama «Analisi». Sposto anche la '
        'postazione?',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'I compiti in coda per «ricerca» non lo seguono: si fermano senza '
        'lavorare. I lavori di prima restano col vecchio nome.',
      ),
      findsOneWidget,
    );
    // L'arrivo si dice: Orca non legge le regioni vive.
    await tester.pump(const Duration(milliseconds: 50));
    expect(status(tester), contains('ora si chiama «Analisi»'));

    final body = stationIn(c, 'postazione').body;
    await tapKey(tester, 'workspace3d.rename.move.postazione');
    final now = stationIn(c, 'postazione');
    expect(now.agent, sub('analisi'));
    expect(now.body, body);
    expect(store.logged.last['author'], 'user');
    expect(store.logged.last['reason'], 'segue il rinomina');
    expect(find.byKey(banner), findsNothing);
    expect(c.read(agentRenamesProvider), isEmpty);
    expect(status(tester), 'La postazione ora è di «Analisi».');

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
    expect(stationIn(c, 'postazione').agent, sub('ricerca'));
  });

  testWidgets('rinomina: «No» toglie il banner e non tocca la stanza; con '
      'un\'altra postazione già sul nome nuovo il pulsante è spento e dice '
      'perché', (tester) async {
    final store = FakeWorkspaceStore(
      roomWith([
        stationOf('postazione', sub('ricerca')),
        stationOf('postazione-2', sub('analisi'), pos: const Vec3(3, 0.9, 2.5)),
        stationOf('postazione-3', sub('test'), pos: const Vec3(-3, 0.9, 2.5)),
      ]),
    );
    rete7Extra.addAll([
      agentNamed('analisi', 'Analisi'),
      agentNamed('verifica', 'Verifica'),
    ]);
    final c = await pumpRoom(tester, store: store);
    c.read(agentRenamesProvider.notifier)
      ..record(const AgentRename(rete7, 'ricerca', 'analisi', 'Analisi'))
      ..record(const AgentRename(rete7, 'test', 'verifica', 'Verifica'));
    await settle(tester);

    final move = tester.widget<ButtonStyleButton>(
      find.byKey(const ValueKey('workspace3d.rename.move.postazione')),
    );
    expect(move.onPressed, isNull);
    // Spento, ma con le stesse parole: il perché è una riga ambra sotto la
    // domanda, non l'etichetta del pulsante.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('workspace3d.rename.move.postazione')),
        matching: find.text('Sposta la postazione'),
      ),
      findsOneWidget,
    );
    final why = find.byKey(
      const ValueKey('workspace3d.rename.blocked.postazione'),
    );
    expect(
      tester.widget<Text>(why).data,
      'C\'è già una postazione per «Analisi»: togli prima quella',
    );
    expect(tester.widget<Text>(why).style?.color, HudTheme.amber);
    final question = tester.getRect(
      find.descendant(
        of: find.byKey(const ValueKey('workspace3d.rename.postazione')),
        matching: find.textContaining('Il sottoagente «ricerca» ora si chiama'),
      ),
    );
    expect(tester.getRect(why).top, greaterThan(question.top));
    // «Non spostarla» a sinistra della primaria, come nei dialoghi.
    expect(
      tester
          .getRect(
            find.byKey(const ValueKey('workspace3d.rename.no.postazione')),
          )
          .right,
      lessThanOrEqualTo(
        tester
            .getRect(
              find.byKey(const ValueKey('workspace3d.rename.move.postazione')),
            )
            .left,
      ),
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('workspace3d.rename.no.postazione')),
        matching: find.text('Non spostarla'),
      ),
      findsOneWidget,
    );

    final logged = store.logged.length;
    await tapKey(tester, 'workspace3d.rename.no.postazione-3');
    expect(
      find.byKey(const ValueKey('workspace3d.rename.postazione-3')),
      findsNothing,
    );
    expect(stationIn(c, 'postazione-3').agent, sub('test'));
    expect(store.logged.length, logged);
    expect(c.read(agentRenamesProvider), [
      const AgentRename(rete7, 'ricerca', 'analisi', 'Analisi'),
    ]);
    expect(c.read(workspaceSceneProvider).drawable, hasLength(3));
  });

  testWidgets('rinomina: il sottoagente nuovo cancellato prima di '
      'rispondere toglie il banner; il vecchio che torna anche', (
    tester,
  ) async {
    final store = FakeWorkspaceStore(
      roomWith([stationOf('postazione', sub('ricerca'))]),
    );
    rete7Extra.add(agentNamed('analisi', 'Analisi'));
    final c = await pumpRoom(tester, store: store);
    c
        .read(agentRenamesProvider.notifier)
        .record(const AgentRename(rete7, 'ricerca', 'analisi', 'Analisi'));
    await settle(tester);
    const banner = ValueKey('workspace3d.rename.postazione');
    expect(find.byKey(banner), findsOneWidget);

    // «Analisi» cancellato (il pannello rilegge la squadra): niente più
    // offerta, e la postazione resta a «ricerca».
    rete7Extra.clear();
    c.invalidate(projectAgentsProvider(rete7));
    await settle(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(banner), findsNothing);
    expect(stationIn(c, 'postazione').agent, sub('ricerca'));

    // Di nuovo «Analisi», e poi torna anche «ricerca» (un file ripristinato):
    // la postazione è di nuovo seduta, nessuno la sposta.
    rete7Extra.add(agentNamed('analisi', 'Analisi'));
    c.invalidate(projectAgentsProvider(rete7));
    await settle(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(banner), findsOneWidget);
    rete7Extra.add(agentNamed('ricerca', 'Ricerca'));
    c.invalidate(projectAgentsProvider(rete7));
    await settle(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(banner), findsNothing);
    expect(stationIn(c, 'postazione').agent, sub('ricerca'));
  });

  testWidgets('rinomina: un compito del vecchio id ancora in coda tiene '
      'spento «Sposta» e dice perché, col nome che la persona conosce', (
    tester,
  ) async {
    final store = FakeWorkspaceStore(
      roomWith([stationOf('postazione', sub('ricerca-web'))]),
    );
    rete7Extra.add(agentNamed('analisi', 'Analisi'));
    final c = await pumpRoom(
      tester,
      store: store,
      extra: [
        officePresenceProvider.overrideWithValue({
          sub('ricerca-web'): const AgentPresence(
            PresenceKind.queued,
            queuePosition: 1,
            taskId: 't1',
          ),
        }),
      ],
    );
    c
        .read(agentRenamesProvider.notifier)
        .record(
          const AgentRename(
            rete7,
            'ricerca-web',
            'analisi',
            'Analisi',
            fromName: 'Ricerca web',
          ),
        );
    await settle(tester);
    expect(
      find.text(
        'Il sottoagente «Ricerca web» ora si chiama «Analisi». Sposto anche '
        'la postazione?',
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('workspace3d.rename.postazione')),
        matching: find.textContaining('ricerca-web'),
      ),
      findsNothing,
    );
    final move = tester.widget<ButtonStyleButton>(
      find.byKey(const ValueKey('workspace3d.rename.move.postazione')),
    );
    expect(move.onPressed, isNull);
    expect(
      find.text(
        '«Ricerca web» ha ancora un compito in coda: aspetta che finisca, o '
        'fermalo dalla sua Scheda',
      ),
      findsOneWidget,
    );

    await tapKey(tester, 'workspace3d.rename.no.postazione');
    expect(status(tester), 'La postazione resta a «Ricerca web».');
    expect(stationIn(c, 'postazione').agent, sub('ricerca-web'));
  });

  testWidgets('rinomina: dopo «No» il fuoco va al banner che resta, poi al '
      'gettone della postazione nella striscia', (tester) async {
    final store = FakeWorkspaceStore(
      roomWith([
        stationOf('postazione', sub('ricerca')),
        stationOf('postazione-3', sub('test'), pos: const Vec3(-3, 0.9, 2.5)),
      ]),
    );
    rete7Extra.addAll([
      agentNamed('analisi', 'Analisi'),
      agentNamed('verifica', 'Verifica'),
    ]);
    final c = await pumpRoom(tester, store: store);
    c.read(agentRenamesProvider.notifier)
      ..record(const AgentRename(rete7, 'ricerca', 'analisi', 'Analisi'))
      ..record(const AgentRename(rete7, 'test', 'verifica', 'Verifica'));
    await settle(tester);

    bool focusedIn(String key) {
      final focused = FocusManager.instance.primaryFocus?.context;
      if (focused == null) return false;
      final target = find.byKey(ValueKey(key));
      if (target.evaluate().isEmpty) return false;
      final element = target.evaluate().single;
      var inside = identical(focused, element);
      focused.visitAncestorElements((e) {
        if (identical(e, element)) inside = true;
        return !inside;
      });
      return inside;
    }

    // Da tastiera: il fuoco sul «No» del primo banner, e Invio.
    Focus.of(
      tester.element(
        find.descendant(
          of: find.byKey(const ValueKey('workspace3d.rename.no.postazione')),
          matching: find.byType(Text),
        ),
      ),
    ).requestFocus();
    await tester.pump();
    expect(focusedIn('workspace3d.rename.no.postazione'), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('workspace3d.rename.postazione')),
      findsNothing,
    );
    expect(focusedIn('workspace3d.rename.no.postazione-3'), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    await tester.pumpAndSettle();
    expect(c.read(agentRenamesProvider), isEmpty);
    expect(focusedIn('workspace3d.office.postazione-3'), isTrue);
  });

  testWidgets('rinomina: la Scheda aperta finisce sopra i banner, che vanno '
      'a capo: «No» e «Sposta» restano cliccabili', (tester) async {
    for (final size in const [Size(1280, 900), Size(1000, 700)]) {
      final store = FakeWorkspaceStore(
        roomWith([
          stationOf('postazione', sub('ricerca')),
          stationOf(
            'postazione-2',
            sub('analisi'),
            pos: const Vec3(3, 0.9, 2.5),
          ),
          stationOf('postazione-3', sub('test'), pos: const Vec3(-3, 0.9, 2.5)),
        ]),
      );
      rete7Extra
        ..clear()
        ..addAll([
          agentNamed('analisi', 'Analisi'),
          agentNamed('verifica', 'Verifica'),
        ]);
      final c = await pumpRoom(tester, store: store);
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      c.read(agentRenamesProvider.notifier)
        ..record(const AgentRename(rete7, 'ricerca', 'analisi', 'Analisi'))
        ..record(const AgentRename(rete7, 'test', 'verifica', 'Verifica'));
      await settle(tester);
      await tapKey(tester, 'workspace3d.office.postazione-2');
      expect(
        find.byKey(const ValueKey('workspace3d.card.postazione-2')),
        findsOneWidget,
      );
      final card = tester.getRect(
        find.byKey(const ValueKey('workspace3d.card.postazione-2')),
      );
      for (final id in ['postazione', 'postazione-3']) {
        final banner = tester.getRect(
          find.byKey(ValueKey('workspace3d.rename.$id')),
        );
        expect(card.bottom, lessThanOrEqualTo(banner.top), reason: '$size');
      }
      // «No» si clicca con la Scheda aperta.
      await tester.tap(
        find.byKey(const ValueKey('workspace3d.rename.no.postazione-3')),
      );
      await settle(tester);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('workspace3d.rename.postazione-3')),
        findsNothing,
        reason: '$size',
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    }
  });

  testWidgets('un\'orfana: «Togli» la toglie', (tester) async {
    final c = await pumpRoom(
      tester,
      store: FakeWorkspaceStore(
        roomWith([stationOf('postazione', sub('sparito'))]),
      ),
    );
    await tapKey(tester, 'workspace3d.list');
    await tapKey(tester, 'workspace3d.list.postazione');
    await tapKey(tester, 'workspace3d.edit.orphanRemove');
    expect(
      c.read(workspaceSceneProvider).scene.entities,
      isNot(contains('postazione')),
    );
  });
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}
