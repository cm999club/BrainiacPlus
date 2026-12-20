import 'dart:io';

import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/window/app_title_bar.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/ai_assistant/research/notebooklm_client.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_settings.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/screens/pages/mcp_servers_page.dart';
import 'package:brainiac_plus/features/settings/screens/pages/settings_subpage.dart';
import 'package:brainiac_plus/features/settings/screens/tabs/tools_tab.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/collapsible_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/mcp_servers_section.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_card.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_link_row.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../support/find_tooltip.dart';

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings seed) : super(_NullStorage()) {
    state = seed;
  }
}

/// Le impostazioni del vault in memoria, spento.
class _VaultOff implements VaultSettingsStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String value) async {}
}

/// Ogni server acceso risulta collegato con tre strumenti, o fra i
/// fallimenti se è in [failing]: niente processi veri, e niente rotella di
/// «Connessione…» che un pumpAndSettle aspetterebbe per sempre.
class _StubRegistry implements McpRegistry {
  _StubRegistry(this.counts, {this.failing = const {}});

  final Map<String, int> counts;
  final Map<String, String> failing;

  @override
  Map<String, int> get toolCountByServer => counts;

  @override
  Map<String, ({int shown, int total})> get toolStatsByServer => {
    for (final e in counts.entries) e.key: (shown: e.value, total: e.value),
  };

  @override
  Map<String, String> get failures => failing;

  @override
  List<String> get connectedServers => counts.keys.toList();

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _files = McpServerConfig(name: 'files', command: 'npx', args: ['fs']);
const _git = McpServerConfig(
  name: 'git',
  command: 'uvx',
  args: ['mcp-git'],
  enabled: false,
  trusted: true,
);

const _title = 'Server MCP';
const _subtitle = 'Strumenti per l\'agente, da server Model Context Protocol';

/// I server accesi in [failing] non partono; [onConnect] sente ogni volta che
/// la connessione nasce o si ricollega.
List<Override> _overrides(
  _Seed seed, {
  Set<String> failing = const {},
  void Function()? onConnect,
}) => [
  extendedSettingsProvider.overrideWith((ref) => seed),
  // Né `nlm` (l'account Google dell'utente) né SearXNG veri: «Ricerca» li
  // sonda appena nasce.
  notebookLmClientProvider.overrideWithValue(
    NotebookLmClient(run: (_, _) async => ProcessResult(1, 0, '[]', '')),
  ),
  searxngProbeProvider.overrideWithValue((_) async => false),
  vaultSupportedProvider.overrideWithValue(false),
  vaultSettingsStoreProvider.overrideWithValue(_VaultOff()),
  mcpConnectionProvider.overrideWith((ref) async {
    onConnect?.call();
    final servers = ref.watch(
      extendedSettingsProvider.select((s) => s.mcpServers),
    );
    return _StubRegistry(
      {
        for (final s in servers)
          if (s.enabled && !failing.contains(s.name)) s.name: 3,
      },
      failing: {
        for (final s in servers)
          if (s.enabled && failing.contains(s.name))
            s.name: 'ProcessException: comando non trovato',
      },
    );
  }),
];

/// La shell dell'app per quel che conta qui: collega i server MCP all'avvio
/// e tiene viva la connessione ascoltandola, come `DashboardScreen`. Nell'app
/// le impostazioni stanno sempre dentro di lei.
class _Shell extends ConsumerWidget {
  const _Shell({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(mcpConnectionProvider, (_, _) {});
    return child;
  }
}

/// La scheda Strumenti intera, alta abbastanza da costruire la riga dei
/// server MCP senza scorrere; dentro la shell con [shell], come nell'app.
Future<_Seed> _pumpTab(
  WidgetTester tester, {
  List<McpServerConfig> servers = const [],
  Set<String> failing = const {},
  bool shell = false,
}) async {
  tester.view.physicalSize = const Size(1280, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final seed = _Seed(ExtendedAppSettings(mcpServers: servers));
  const tab = Scaffold(body: ToolsTab());
  await tester.pumpWidget(
    ProviderScope(
      overrides: _overrides(seed, failing: failing),
      child: MaterialApp(home: shell ? const _Shell(child: tab) : tab),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  return seed;
}

/// La riga sola, in una card come nella scheda.
Future<_Seed> _pumpRow(
  WidgetTester tester, {
  List<McpServerConfig> servers = const [],
  void Function()? onConnect,
}) async {
  final seed = _Seed(ExtendedAppSettings(mcpServers: servers));
  await tester.pumpWidget(
    ProviderScope(
      overrides: _overrides(seed, onConnect: onConnect),
      child: const MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 712,
              child: SettingsCard(
                padding: EdgeInsets.zero,
                child: McpServersLinkRow(),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return seed;
}

/// Lo stato di una connessione finita, con [failing] fra i fallimenti.
AsyncValue<McpRegistry> _connected({Set<String> failing = const {}}) =>
    AsyncData<McpRegistry>(
      _StubRegistry(const {}, failing: {for (final n in failing) n: 'no'}),
    );

Finder get _row => find.byKey(const ValueKey('Server MCP'));

/// La riga della scheda apre la pagina.
Future<void> _openPage(WidgetTester tester) async {
  await tester.tap(_row);
  await tester.pumpAndSettle();
  expect(find.byType(McpServersPage), findsOneWidget);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('il riassunto', () {
    test('nessun server', () {
      expect(mcpServersSummary(const []), 'Nessun server');
    });

    // Le parole della pagina: «Attiva <nome>» è l'interruttore, «Disattivato»
    // la pillola di uno spento. «Acceso» lo dice la riga accanto, «Registro
    // del motore», di un motore che risponde davvero.
    test('un server, attivo o spento', () {
      expect(mcpServersSummary(const [_files]), '1 server · 1 attivo');
      expect(mcpServersSummary(const [_git]), '1 server · nessuno attivo');
    });

    test('più server: quanti sono e quanti attivi', () {
      expect(
        mcpServersSummary([_files, _git, _files.copyWith(name: 'web')]),
        '3 server · 2 attivi',
      );
      expect(
        mcpServersSummary([
          _git,
          _git.copyWith(name: 'b'),
          _git.copyWith(name: 'c'),
        ]),
        '3 server · nessuno attivo',
      );
      expect(
        mcpServersSummary([_files, _files.copyWith(name: 'web')]),
        '2 server · 2 attivi',
      );
    });

    // Attivo è l'interruttore del server: uno spento non conta, anche se
    // fidato; uno attivo conta anche se non fidato (chiede prima di agire,
    // ma è attivo).
    test('spento non conta, anche fidato; non fidato attivo conta', () {
      expect(_git.trusted, isTrue);
      expect(_git.enabled, isFalse);
      expect(_files.trusted, isFalse);
      expect(_files.enabled, isTrue);
      expect(mcpServersSummary(const [_files, _git]), '2 server · 1 attivo');
    });

    // Prima un server attivo che non partiva era «1 acceso», e la pagina lo
    // segnava in rosso «Non disponibile».
    test('quanti di quelli attivi non rispondono', () {
      expect(
        mcpServersSummary(const [_files], unavailable: 1),
        '1 server · 1 attivo, 1 non disponibile',
      );
      expect(
        mcpServersSummary([
          _files,
          _files.copyWith(name: 'web'),
          _files.copyWith(name: 'db'),
        ], unavailable: 2),
        '3 server · 3 attivi, 2 non disponibili',
      );
      expect(
        mcpServersSummary(const [_files, _git], unavailable: 0),
        '2 server · 1 attivo',
      );
    });

    // Un conto sbagliato non fa dire più guasti che server attivi.
    test('mai più non disponibili che attivi', () {
      expect(
        mcpServersSummary(const [_files, _git], unavailable: 5),
        '2 server · 1 attivo, 1 non disponibile',
      );
      expect(
        mcpServersSummary(const [_git], unavailable: 1),
        '1 server · nessuno attivo',
      );
    });
  });

  // La regola della pillola «Non disponibile» della pagina, letta dalla
  // stessa connessione.
  group('i server attivi che non rispondono', () {
    final web = _files.copyWith(name: 'web');

    test('finita la connessione: quelli attivi fra i fallimenti', () {
      expect(
        mcpServersUnavailable([
          _files,
          web,
          _git,
        ], _connected(failing: {'files'})),
        1,
      );
      expect(
        mcpServersUnavailable([
          _files,
          web,
        ], _connected(failing: {'files', 'web'})),
        2,
      );
      expect(mcpServersUnavailable([_files, web], _connected()), 0);
    });

    // Il registro tiene i fallimenti fino al prossimo collegamento: un
    // server spento o tolto nel frattempo non conta.
    test('un fallimento di un server spento o tolto non conta', () {
      expect(
        mcpServersUnavailable([_files, _git], _connected(failing: {'git'})),
        0,
      );
      expect(mcpServersUnavailable([_files], _connected(failing: {'old'})), 0);
    });

    // Mentre si collega la pagina dice «Connessione…», non un guasto.
    test('mentre si collega, nessuno', () {
      expect(
        mcpServersUnavailable([_files], const AsyncLoading<McpRegistry>()),
        0,
      );
    });

    test('una connessione fallita per intero: tutti quelli attivi', () {
      final failed = AsyncError<McpRegistry>(
        StateError('registro rotto'),
        StackTrace.empty,
      );
      expect(mcpServersUnavailable([_files, web, _git], failed), 2);
      expect(mcpServersUnavailable([_git], failed), 0);
    });
  });

  // La sezione in linea della scheda Strumenti è diventata questa riga:
  // la stessa chiave, la stessa icona, lo stesso titolo e la stessa frase.
  testWidgets('nella scheda Strumenti la riga «Server MCP», con la chiave, '
      'l\'icona e la frase che aveva la sezione', (tester) async {
    await _pumpTab(tester, servers: const [_files, _git]);

    expect(tester.widget(_row), isA<McpServersLinkRow>());
    final link = tester.widget<SettingsLinkRow>(
      find.descendant(of: _row, matching: find.byType(SettingsLinkRow)),
    );
    expect(link.icon, AppIcons.plug);
    expect(link.title, _title);
    expect(link.subtitle, _subtitle);
    expect(link.summary, '2 server · 1 attivo');
    expect(find.text('2 server · 1 attivo'), findsOneWidget);
    // La sezione non è più in linea.
    expect(find.byType(McpServersSection), findsNothing);
    expect(
      find.widgetWithText(CollapsibleSection, _title),
      findsNothing,
      reason: 'non più una sezione della scheda',
    );
  });

  testWidgets('la riga si annuncia come pulsante, col riassunto', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pumpRow(tester, servers: const [_files]);

    final node = tester.getSemantics(find.text(_title));
    expect(node, isSemantics(isButton: true, hasTapAction: true));
    expect(node.getSemanticsData().label, contains('1 server · 1 attivo'));
    semantics.dispose();
  });

  // Il riassunto legge la lista delle impostazioni: cambia appena cambia
  // lei, da qualunque parte.
  testWidgets('il riassunto segue i server, dal vivo', (tester) async {
    final seed = await _pumpRow(tester);
    expect(find.text('Nessun server'), findsOneWidget);

    await seed.setSettings(seed.state.copyWith(mcpServers: const [_git]));
    await tester.pump();
    expect(find.text('1 server · nessuno attivo'), findsOneWidget);

    await seed.setSettings(
      seed.state.copyWith(mcpServers: [_git.copyWith(enabled: true), _files]),
    );
    await tester.pump();
    expect(find.text('2 server · 2 attivi'), findsOneWidget);

    // La fiducia tolta non spegne niente.
    await seed.setSettings(
      seed.state.copyWith(
        mcpServers: [_git.copyWith(enabled: true, trusted: false), _files],
      ),
    );
    await tester.pump();
    expect(find.text('2 server · 2 attivi'), findsOneWidget);
  });

  // Nell'app la riga sta sempre dentro la shell, che collega i server
  // all'avvio: la riga ne legge l'esito, e dice quello che la pagina segna
  // in rosso. Prima un server che non partiva era «1 acceso».
  testWidgets('dentro la shell la riga dice quanti server attivi non '
      'rispondono, come la pagina', (tester) async {
    await _pumpTab(
      tester,
      servers: [
        _files,
        _files.copyWith(name: 'web'),
        _git,
      ],
      failing: {'files'},
      shell: true,
    );

    expect(find.text('3 server · 2 attivi, 1 non disponibile'), findsOneWidget);

    await _openPage(tester);
    // La pagina, dalla stessa connessione: «files» non parte, «web» sì,
    // «git» è spento.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('files')),
        matching: find.text('Non disponibile'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('web')),
        matching: find.text('3 strumenti'),
      ),
      findsOneWidget,
    );
    expect(find.text('Non disponibile'), findsOneWidget);
    expect(find.text('Disattivato'), findsOneWidget);
  });

  // Spento nella pagina, il server che non partiva esce dal conto al
  // ritorno: fra i fallimenti del registro può restare, ma non è più attivo.
  testWidgets('dentro la shell un server che non parte, spento, esce dal '
      'conto', (tester) async {
    final seed = await _pumpTab(
      tester,
      servers: const [_files],
      failing: {'files'},
      shell: true,
    );
    expect(find.text('1 server · 1 attivo, 1 non disponibile'), findsOneWidget);

    await seed.setSettings(
      seed.state.copyWith(mcpServers: [_files.copyWith(enabled: false)]),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('1 server · nessuno attivo'), findsOneWidget);
  });

  // La connessione la tiene viva la shell: la riga da sola la legge solo se
  // c'è già, e così non avvia nessun server (sono processi veri, con i
  // permessi dell'utente).
  testWidgets('fuori dalla shell la riga non avvia la connessione ai server', (
    tester,
  ) async {
    var connections = 0;
    await _pumpRow(
      tester,
      servers: const [_files],
      onConnect: () => connections++,
    );
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('1 server · 1 attivo'), findsOneWidget);
    expect(connections, 0);
    expect(
      ProviderScope.containerOf(
        tester.element(find.byType(McpServersLinkRow)),
      ).exists(mcpConnectionProvider),
      isFalse,
    );
  });

  testWidgets('un tocco apre la pagina: il titolo, la frase e la sezione '
      'intera, sempre aperta', (tester) async {
    await _pumpTab(tester, servers: const [_files, _git]);
    await _openPage(tester);

    expect(find.byType(SettingsSubpage), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AppTitleBar),
        matching: find.text(_title),
      ),
      findsOneWidget,
    );
    expect(find.text(_subtitle), findsOneWidget);
    // La sezione intera, una volta, in una card senza la sua testata: né
    // chiusa né da aprire.
    expect(find.byType(McpServersSection), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('mcp.page.servers')),
        matching: find.byType(McpServersSection),
      ),
      findsOneWidget,
    );
    expect(find.byType(CollapsibleSection), findsNothing);
    expect(
      find.textContaining('gira come programma locale').hitTestable(),
      findsOneWidget,
    );
    expect(find.text('files'), findsOneWidget);
    expect(find.text('git'), findsOneWidget);
    expect(find.text('Aggiungi server MCP'), findsOneWidget);
  });

  testWidgets('Esc torna alla scheda', (tester) async {
    await _pumpTab(tester, servers: const [_files]);
    await _openPage(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.byType(McpServersPage), findsNothing);
    expect(find.byType(ToolsTab), findsOneWidget);
    expect(find.text('1 server · 1 attivo'), findsOneWidget);
  });

  testWidgets('«Indietro» torna alla scheda', (tester) async {
    await _pumpTab(tester, servers: const [_files]);
    await _openPage(tester);

    await tester.tap(findTooltip('Indietro (Esc)'));
    await tester.pumpAndSettle();

    expect(find.byType(McpServersPage), findsNothing);
    expect(find.byType(ToolsTab), findsOneWidget);
  });

  // Dalla tastiera: la riga col fuoco si apre con Invio o con Spazio.
  for (final (key, name) in [
    (LogicalKeyboardKey.enter, 'Invio'),
    (LogicalKeyboardKey.space, 'Spazio'),
  ]) {
    testWidgets('la riga col fuoco si apre con $name', (tester) async {
      await _pumpTab(tester, servers: const [_files]);

      Focus.of(tester.element(find.text(_title))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();

      expect(find.byType(McpServersPage), findsOneWidget);
    });
  }

  group('la sezione funziona nella pagina', () {
    // Attivato nella pagina, contato nella scheda al ritorno.
    testWidgets('l\'interruttore di un server cambia l\'impostazione e il '
        'riassunto', (tester) async {
      final seed = await _pumpTab(tester, servers: const [_files, _git]);
      expect(find.text('2 server · 1 attivo'), findsOneWidget);
      await _openPage(tester);

      await tester.tap(
        find
            .descendant(
              of: find.byKey(const ValueKey('git')),
              matching: find.byType(Switch),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(
        seed.state.mcpServers.singleWhere((s) => s.name == 'git').enabled,
        isTrue,
      );
      // Collegato, come gli altri accesi.
      expect(find.text('3 strumenti'), findsNWidgets(2));

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('2 server · 2 attivi'), findsOneWidget);
    });

    // La SnackBar di «Togli» e il suo «Annulla» stanno sulla pagina.
    testWidgets('«Togli» con «Annulla»', (tester) async {
      final seed = await _pumpTab(tester, servers: const [_files, _git]);
      await _openPage(tester);

      await tester.tap(findTooltip('Togli files'));
      await tester.pumpAndSettle();
      expect(seed.state.mcpServers.map((s) => s.name), ['git']);
      expect(find.text('Server «files» tolto.'), findsOneWidget);

      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();
      expect(seed.state.mcpServers.map((s) => s.name), ['files', 'git']);
    });

    testWidgets('«Aggiungi server MCP» apre il modulo', (tester) async {
      await _pumpTab(tester);
      await _openPage(tester);
      expect(
        find.text(
          'Nessun server configurato: l\'agente ha solo i suoi '
          'strumenti.',
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Aggiungi server MCP'));
      await tester.pumpAndSettle();

      expect(find.byType(McpServerDialog), findsOneWidget);
    });
  });
}
