import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/mcp/mcp_server_card.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/mcp_servers_section.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_action.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_text.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_warning.dart';
import 'package:brainiac_plus/features/settings/widgets/status_pill.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/find_tooltip.dart';

/// A registry whose connection outcome the test dictates, so the UI can be
/// driven through connected / failed / empty without launching processes.
class _StubRegistry implements McpRegistry {
  _StubRegistry({
    this.counts = const {},
    this.fails = const {},
    this.totals = const {},
  });

  /// Tools the model sees, per connected server (after its allowlist).
  final Map<String, int> counts;
  final Map<String, String> fails;

  /// Tools a server offers before its allowlist. A server missing here
  /// offers exactly what the model sees, as one without an allowlist does.
  final Map<String, int> totals;

  @override
  Map<String, int> get toolCountByServer => counts;

  @override
  Map<String, ({int shown, int total})> get toolStatsByServer => {
    for (final e in counts.entries)
      e.key: (shown: e.value, total: totals[e.key] ?? e.value),
  };

  @override
  Map<String, String> get failures => fails;

  @override
  List<String> get connectedServers => counts.keys.toList();

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// I Roboto che Flutter porta con sé (`flutter precache`), o null. Il
/// carattere di prova di flutter_test, Ahem, fa ogni lettera larga quanto il
/// corpo: una misura di larghezze su un telefono vale solo coi caratteri veri.
List<File>? _robotoFiles() {
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root == null) return null;
  final files = [
    for (final weight in const ['Regular', 'Medium', 'Bold'])
      File('$root/bin/cache/artifacts/material_fonts/Roboto-$weight.ttf'),
  ];
  return files.every((f) => f.existsSync()) ? files : null;
}

final List<File>? _roboto = _robotoFiles();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  setUpAll(() async {
    final files = _roboto;
    if (files == null) return;
    final loader = FontLoader('Roboto');
    for (final file in files) {
      loader.addFont(
        Future.value(ByteData.sublistView(file.readAsBytesSync())),
      );
    }
    await loader.load();
  });

  /// Senza un registro dato, ogni server risulta collegato: la rotella di
  /// «Connessione…» gira finché il server non risponde, e un pumpAndSettle
  /// la aspetterebbe per sempre.
  Future<ProviderContainer> pump(
    WidgetTester tester, {
    required List<McpServerConfig> servers,
    McpRegistry? registry,
    bool settle = true,
    // Alta: le card dei server sono più alte delle righe di prima, e un
    // tocco fuori dalla superficie di prova non arriva a nessuno.
    Size surface = const Size(900, 2400),
  }) async {
    tester.view.physicalSize = surface;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        mcpConnectionProvider.overrideWith(
          (ref) async =>
              registry ??
              _StubRegistry(counts: {for (final s in servers) s.name: 0}),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container
        .read(extendedSettingsProvider.notifier)
        .setSettings(ExtendedAppSettings(mcpServers: servers));

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: McpServersSection()),
          ),
        ),
      ),
    );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      // Il registro arriva in un microtask: due frame bastano a mostrarlo.
      await tester.pump();
      await tester.pump();
    }
    return container;
  }

  StatusPill pillOf(WidgetTester tester) =>
      tester.widget<StatusPill>(find.byType(StatusPill));

  testWidgets('the trust note is always shown — it is a security boundary', (
    tester,
  ) async {
    await pump(tester, servers: const []);

    expect(find.textContaining('gira come programma locale'), findsOneWidget);
  });

  testWidgets('with no servers the agent is described as built-in only', (
    tester,
  ) async {
    await pump(tester, servers: const []);

    expect(find.textContaining('solo i suoi strumenti'), findsOneWidget);
    expect(find.text('Aggiungi server MCP'), findsOneWidget);
  });

  // Bianco al 45% era circa 4,3:1 sulla card: la stessa riga d'aiuto delle
  // altre card, e si legge.
  testWidgets('the empty-state line passes 4.5:1 on the card', (tester) async {
    await pump(tester, servers: const []);

    final card = Color.alphaBlend(
      HudTheme.panel.withValues(alpha: 0.5),
      HudTheme.background,
    );
    final color = tester
        .widget<Text>(find.textContaining('solo i suoi strumenti'))
        .style!
        .color!;
    final lt = Color.alphaBlend(color, card).computeLuminance();
    final lc = card.computeLuminance();
    expect((lt + 0.05) / (lc + 0.05), greaterThanOrEqualTo(4.5));
  });

  // Era un OutlinedButton del tema, col testo corallo, fra pulsanti che
  // passano tutti da SettingsAction.
  testWidgets('«Aggiungi server MCP» pesa come le altre azioni', (
    tester,
  ) async {
    await pump(tester, servers: const []);

    final add = find.widgetWithText(SettingsAction, 'Aggiungi server MCP');
    expect(add, findsOneWidget);
    expect(tester.widget<SettingsAction>(add).weight, ActionWeight.secondary);
  });

  testWidgets('a connected server shows its tool count', (tester) async {
    await pump(
      tester,
      servers: const [
        McpServerConfig(name: 'files', command: 'npx', args: ['fs-server']),
      ],
      registry: _StubRegistry(counts: const {'files': 3}),
    );

    expect(find.text('files'), findsOneWidget);
    expect(find.text('npx fs-server'), findsOneWidget);
    expect(pillOf(tester).label, '3 strumenti');
    expect(pillOf(tester).tone, StatusTone.ok);
  });

  testWidgets('a failed server shows WHY, not just that it is missing', (
    tester,
  ) async {
    // A silently absent integration is the hard bug to diagnose; the reason
    // is the whole reason to render the row.
    await pump(
      tester,
      servers: const [McpServerConfig(name: 'git', command: 'uvx')],
      registry: _StubRegistry(fails: const {'git': 'command not found: uvx'}),
    );

    // La pillola rossa di tutte le impostazioni, non un pallino e una
    // scritta minuscola tutti suoi; il motivo resta sotto, da leggere.
    expect(pillOf(tester).label, 'Non disponibile');
    expect(pillOf(tester).tone, StatusTone.error);
    expect(find.textContaining('command not found'), findsOneWidget);
    expect(
      tester.getTopLeft(find.textContaining('command not found')).dy,
      greaterThan(tester.getBottomLeft(find.byType(StatusPill)).dy),
    );
    // Il motivo è il testo da leggere: nel rosso che si legge, non in
    // quello al 80% che stava sotto 3,5:1 sulla card.
    expect(
      tester
          .widget<Text>(find.textContaining('command not found'))
          .style!
          .color,
      SettingsText.errorColor,
    );
  });

  // connectAll registra ogni server acceso o fra i fallimenti o fra i
  // collegati: un server che non compare in nessuno dei due è solo il
  // registro a metà di una riconnessione. Diceva in rosso, e in inglese,
  // «not connected», e mandava a cercare un guasto che non c'era.
  testWidgets('a server the registry has no record of yet is connecting, '
      'not failed', (tester) async {
    await pump(
      tester,
      servers: const [McpServerConfig(name: 'files', command: 'npx')],
      registry: _StubRegistry(),
      settle: false,
    );

    expect(find.textContaining('not connected'), findsNothing);
    expect(pillOf(tester).label, 'Connessione…');
    expect(pillOf(tester).tone, StatusTone.busy);
  });

  testWidgets('a disabled server is labelled disabled and never queried', (
    tester,
  ) async {
    await pump(
      tester,
      servers: const [
        McpServerConfig(name: 'off', command: 'x', enabled: false),
      ],
      registry: _StubRegistry(fails: const {'off': 'should not be consulted'}),
    );

    expect(pillOf(tester).label, 'Disattivato');
    expect(pillOf(tester).tone, StatusTone.idle);
    expect(find.textContaining('should not be consulted'), findsNothing);
  });

  // Con un'allowlist il modello vede solo una parte del server: «4
  // strumenti» taceva gli altri 157, e un'allowlist che non trova nessun
  // nome si leggeva «0 strumenti», verde come un server sano ma vuoto.
  group('a server with an allowlist', () {
    const pdf = McpServerConfig(
      name: 'pdfcraft',
      command: '/usr/bin/flatpak',
      args: ['run', 'ai.storyteller.pdfcraft', 'mcp'],
      allowedTools: ['doc_open', 'doc_info', 'doc_save', 'command_run'],
      timeoutSeconds: 120,
      hint: 'File: usa percorsi assoluti dentro /home/me/sviluppo.',
    );

    testWidgets('reads «4 di 161 strumenti»', (tester) async {
      await pump(
        tester,
        servers: const [pdf],
        registry: _StubRegistry(
          counts: const {'pdfcraft': 4},
          totals: const {'pdfcraft': 161},
        ),
      );

      expect(pillOf(tester).label, '4 di 161 strumenti');
      expect(pillOf(tester).tone, StatusTone.ok);
    });

    testWidgets('agrees with a server of one tool', (tester) async {
      await pump(
        tester,
        servers: const [pdf],
        registry: _StubRegistry(counts: const {'pdfcraft': 1}),
      );

      expect(pillOf(tester).label, '1 di 1 strumento');
    });

    testWidgets('that matches no tool is a warning, not zero tools', (
      tester,
    ) async {
      await pump(
        tester,
        servers: const [pdf],
        registry: _StubRegistry(
          counts: const {'pdfcraft': 0},
          totals: const {'pdfcraft': 161},
        ),
      );

      expect(pillOf(tester).label, 'Nessuno strumento ammesso');
      expect(pillOf(tester).tone, StatusTone.warning);
      expect(find.text('0 di 161 strumenti'), findsNothing);
    });

    // Un server che non offre nessuno strumento: l'allowlist non c'entra,
    // e dire che «non corrisponde» mandava a correggerla per niente.
    testWidgets('on a server that offers no tool reads as without one', (
      tester,
    ) async {
      await pump(
        tester,
        servers: const [pdf],
        registry: _StubRegistry(
          counts: const {'pdfcraft': 0},
          totals: const {'pdfcraft': 0},
        ),
      );

      expect(pillOf(tester).label, '0 strumenti');
      expect(find.textContaining('non corrisponde'), findsNothing);
      expect(find.text('Nessuno strumento ammesso'), findsNothing);
    });

    // `allowedTools: []` scritto apposta: non «ogni strumento», ma nessuno,
    // e la riga lo dice invece di uno zero silenzioso.
    testWidgets('that is empty on purpose is the same warning', (tester) async {
      await pump(
        tester,
        servers: [pdf.copyWith(allowedTools: const [])],
        registry: _StubRegistry(
          counts: const {'pdfcraft': 0},
          totals: const {'pdfcraft': 161},
        ),
      );

      expect(pillOf(tester).label, 'Nessuno strumento ammesso');
      expect(pillOf(tester).tone, StatusTone.warning);
    });

    // La pillola non va a capo e non si accorcia: con la spiegazione dentro
    // era la più lunga che le impostazioni abbiano mai mostrato (344 px con
    // Roboto), e la riga sforava nelle finestre strette. Il perché sta sotto
    // la riga, in ambra e non nel rosso di un guasto.
    testWidgets('explains why under the row, in amber, not in the pill', (
      tester,
    ) async {
      await pump(
        tester,
        servers: const [pdf],
        registry: _StubRegistry(
          counts: const {'pdfcraft': 0},
          totals: const {'pdfcraft': 161},
        ),
      );

      final why = find.textContaining('non corrisponde');
      expect(why, findsOneWidget);
      expect(
        find.descendant(of: find.byType(SettingsWarning), matching: why),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(why).dy,
        greaterThan(tester.getBottomLeft(find.byType(StatusPill)).dy),
      );
      expect(pillOf(tester).label, isNot(contains('non corrisponde')));
    });

    // Il caso per cui la pillola è stata accorciata: la riga con
    // l'avvertimento deve entrare in una finestra stretta senza «RenderFlex
    // overflowed». Sulla superficie di prova da 800 px entrava anche con
    // l'etichetta lunga, e il test passava senza vedere il difetto. Coi
    // Roboto veri: con Ahem le lettere sono larghe quanto il corpo e la
    // misura non dice niente.
    testWidgets(
      'with nothing allowed, the row fits a 360 px window and keeps the '
      'name on one line',
      skip: _roboto == null,
      (tester) async {
        await pump(
          tester,
          surface: const Size(360, 800),
          servers: const [pdf],
          registry: _StubRegistry(
            counts: const {'pdfcraft': 0},
            totals: const {'pdfcraft': 161},
          ),
        );

        expect(tester.takeException(), isNull);
        // Il nome non si spezza lettera per lettera: sta in una riga (15 px,
        // una riga è alta 21).
        expect(tester.getSize(find.text('pdfcraft')).height, lessThan(26));
      },
    );

    testWidgets('is still connecting while the registry has no record of it', (
      tester,
    ) async {
      await pump(
        tester,
        servers: const [pdf],
        registry: _StubRegistry(),
        settle: false,
      );

      expect(pillOf(tester).label, 'Connessione…');
      expect(pillOf(tester).tone, StatusTone.busy);
    });

    testWidgets('that failed still says why', (tester) async {
      await pump(
        tester,
        servers: const [pdf],
        registry: _StubRegistry(
          fails: const {'pdfcraft': 'flatpak: app not installed'},
        ),
      );

      expect(pillOf(tester).label, 'Non disponibile');
      expect(find.textContaining('app not installed'), findsOneWidget);
    });

    // Lo switch e la fiducia ricostruivano il server campo per campo, e
    // dimenticavano allowlist, timeout e suggerimento: al collegamento dopo
    // il modello riceveva tutti i 161 strumenti.
    testWidgets('trusting it keeps allowlist, timeout and hint', (
      tester,
    ) async {
      final container = await pump(
        tester,
        servers: const [pdf],
        registry: _StubRegistry(
          counts: const {'pdfcraft': 4},
          totals: const {'pdfcraft': 161},
        ),
      );

      await tester.tap(_inCards(find.textContaining('Non fidato')));
      await tester.pumpAndSettle();

      final saved = container.read(extendedSettingsProvider).mcpServers.single;
      expect(saved.trusted, isTrue);
      expect(saved.allowedTools, pdf.allowedTools);
      expect(saved.timeoutSeconds, 120);
      expect(saved.hint, pdf.hint);
    });

    testWidgets('switching it off keeps allowlist, timeout and hint', (
      tester,
    ) async {
      final container = await pump(
        tester,
        servers: const [pdf],
        registry: _StubRegistry(
          counts: const {'pdfcraft': 4},
          totals: const {'pdfcraft': 161},
        ),
      );

      await tester.tap(find.byType(Switch).first);
      await tester.pumpAndSettle();

      final saved = container.read(extendedSettingsProvider).mcpServers.single;
      expect(saved.enabled, isFalse);
      expect(saved.allowedTools, pdf.allowedTools);
      expect(saved.timeoutSeconds, 120);
      expect(saved.hint, pdf.hint);
    });
  });

  testWidgets('removing a server persists the shorter list', (tester) async {
    final container = await pump(
      tester,
      servers: const [
        McpServerConfig(name: 'keep', command: 'a'),
        McpServerConfig(name: 'drop', command: 'b'),
      ],
    );

    await tester.tap(findTooltip('Togli drop'));
    await tester.pumpAndSettle();

    expect(
      container
          .read(extendedSettingsProvider)
          .mcpServers
          .map((s) => s.name)
          .toList(),
      ['keep'],
    );
  });

  // Il cestino accanto all'interruttore cancellava comando, argomenti ed
  // env scritti a mano, e salvava subito: un clic sbagliato e via.
  group('removing a server can be undone', () {
    const files = McpServerConfig(
      name: 'files',
      command: 'npx',
      args: ['fs-server'],
      env: {'API_KEY': 'scritta-a-mano'},
    );

    testWidgets('the SnackBar names the server and «Annulla» restores it', (
      tester,
    ) async {
      final container = await pump(tester, servers: const [files]);

      await tester.tap(findTooltip('Togli files'));
      // Fino a fine entrata: a metà animazione «Annulla» è fuori schermo.
      await tester.pumpAndSettle();

      expect(container.read(extendedSettingsProvider).mcpServers, isEmpty);
      expect(find.text('Server «files» tolto.'), findsOneWidget);

      await tester.tap(find.text('Annulla'));
      await tester.pump();

      final restored = container.read(extendedSettingsProvider).mcpServers;
      expect(restored, hasLength(1));
      expect(restored.single.env, {'API_KEY': 'scritta-a-mano'});
    });

    testWidgets('undo puts it back in its place', (tester) async {
      final container = await pump(
        tester,
        servers: const [
          McpServerConfig(name: 'a', command: 'a'),
          files,
          McpServerConfig(name: 'z', command: 'z'),
        ],
      );

      await tester.tap(findTooltip('Togli files'));
      // Fino a fine entrata: a metà animazione «Annulla» è fuori schermo.
      await tester.pumpAndSettle();
      await tester.tap(find.text('Annulla'));
      await tester.pump();

      expect(
        container
            .read(extendedSettingsProvider)
            .mcpServers
            .map((s) => s.name)
            .toList(),
        ['a', 'files', 'z'],
      );
    });

    // Con un'azione, Flutter tiene la SnackBar finché non la si tocca: il
    // solo modo di toglierla era «Annulla», cioè rimettere il server, e un
    // «Annulla» toccato minuti dopo rimetteva la lista di allora,
    // cancellando un server aggiunto nel frattempo.
    testWidgets('the undo goes away on its own after a few seconds', (
      tester,
    ) async {
      final container = await pump(tester, servers: const [files]);

      await tester.tap(findTooltip('Togli files'));
      await tester.pumpAndSettle();
      expect(find.text('Annulla'), findsOneWidget);

      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();

      expect(find.text('Server «files» tolto.'), findsNothing);
      expect(find.text('Annulla'), findsNothing);
      expect(container.read(extendedSettingsProvider).mcpServers, isEmpty);
    });

    // La SnackBar vive nello ScaffoldMessenger dell'app e sopravvive a un
    // cambio di scheda: l'annullamento non può dipendere dalla sezione.
    testWidgets('undo still works after the section is gone', (tester) async {
      final container = ProviderContainer(
        overrides: [
          mcpConnectionProvider.overrideWith(
            (ref) async => _StubRegistry(counts: const {'files': 0}),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(extendedSettingsProvider.notifier)
          .setSettings(const ExtendedAppSettings(mcpServers: [files]));
      final shown = ValueNotifier(true);
      addTearDown(shown.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: ValueListenableBuilder<bool>(
                valueListenable: shown,
                builder: (_, on, _) => on
                    ? const SingleChildScrollView(child: McpServersSection())
                    : const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(findTooltip('Togli files'));
      // Fino a fine entrata: a metà animazione «Annulla» è fuori schermo.
      await tester.pumpAndSettle();
      shown.value = false;
      await tester.pump();
      expect(find.byType(McpServersSection), findsNothing);

      await tester.tap(find.text('Annulla'));
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(container.read(extendedSettingsProvider).mcpServers, hasLength(1));
    });

    // Due cestini di fila: la seconda SnackBar sostituiva la prima e il suo
    // «Annulla» rimetteva la lista com'era alla seconda rimozione, quindi
    // senza il primo server, comando ed env scritti a mano compresi.
    testWidgets('two removals in a row, one «Annulla» brings both back', (
      tester,
    ) async {
      final container = await pump(
        tester,
        servers: const [
          files,
          McpServerConfig(name: 'broken', command: 'b'),
        ],
      );

      await tester.tap(findTooltip('Togli files'));
      await tester.pumpAndSettle();
      await tester.tap(findTooltip('Togli broken'));
      // Fino a fine entrata: a metà animazione «Annulla» è fuori schermo.
      await tester.pumpAndSettle();

      expect(container.read(extendedSettingsProvider).mcpServers, isEmpty);
      expect(find.text('2 server tolti.'), findsOneWidget);

      await tester.tap(find.text('Annulla'));
      await tester.pump();

      final restored = container.read(extendedSettingsProvider).mcpServers;
      expect(restored.map((s) => s.name).toList(), ['files', 'broken']);
      expect(restored.first.command, 'npx');
      expect(restored.first.args, ['fs-server']);
      expect(restored.first.env, {'API_KEY': 'scritta-a-mano'});
    });

    // L'«Annulla» salvava la lista fotografata al momento del cestino: una
    // fiducia tolta a un altro server mentre la SnackBar era in vista
    // tornava com'era.
    testWidgets('«Annulla» keeps what changed on the other servers meanwhile', (
      tester,
    ) async {
      final container = await pump(
        tester,
        servers: const [
          McpServerConfig(name: 'a', command: 'a'),
          McpServerConfig(name: 'b', command: 'b', trusted: true),
        ],
      );

      await tester.tap(findTooltip('Togli a'));
      await tester.pumpAndSettle();
      await tester.tap(_inCards(find.textContaining('Fidato:')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Annulla'));
      await tester.pump();

      final now = container.read(extendedSettingsProvider).mcpServers;
      expect(now.map((s) => s.name).toList(), ['a', 'b']);
      expect(now.last.trusted, isFalse);
    });

    // Una SnackBar sparita da sola chiude il conto: il cestino successivo
    // offre di rimettere solo il suo server.
    testWidgets('after the SnackBar times out, the next undo restores only '
        'the next removal', (tester) async {
      final container = await pump(
        tester,
        servers: const [
          McpServerConfig(name: 'a', command: 'a'),
          McpServerConfig(name: 'b', command: 'b'),
        ],
      );

      await tester.tap(findTooltip('Togli a'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(find.text('Annulla'), findsNothing);

      await tester.tap(findTooltip('Togli b'));
      await tester.pumpAndSettle();
      expect(find.text('Server «b» tolto.'), findsOneWidget);
      await tester.tap(find.text('Annulla'));
      await tester.pump();

      expect(
        container
            .read(extendedSettingsProvider)
            .mcpServers
            .map((s) => s.name)
            .toList(),
        ['b'],
      );
    });

    // Con un lettore di schermo una SnackBar che sparisce da sola dopo
    // quattro secondi non si raggiunge: «Annulla» deve restare.
    testWidgets('with a screen reader the undo stays until it is used', (
      tester,
    ) async {
      final container = ProviderContainer(
        overrides: [
          mcpConnectionProvider.overrideWith(
            (ref) async => _StubRegistry(counts: const {'files': 0}),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(extendedSettingsProvider.notifier)
          .setSettings(const ExtendedAppSettings(mcpServers: [files]));

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(accessibleNavigation: true),
                child: const Scaffold(
                  body: SingleChildScrollView(child: McpServersSection()),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(findTooltip('Togli files'));
      await tester.pumpAndSettle();

      expect(tester.widget<SnackBar>(find.byType(SnackBar)).persist, isTrue);
    });
  });

  // Le righe non avevano chiave: tolto il primo server, il suo elemento
  // passava al secondo, e il fuoco della tastiera restava sul cestino del
  // server successivo, pronto a toglierlo con un altro Invio.
  testWidgets('removing a row by keyboard does not hand focus to the next '
      "server's trash button", (tester) async {
    await pump(
      tester,
      servers: const [
        McpServerConfig(name: 'files', command: 'a'),
        McpServerConfig(name: 'broken', command: 'b'),
      ],
    );
    Finder trashIcon(String name) => find.descendant(
      of: findTooltip('Togli $name'),
      matching: find.byType(Icon),
    );

    Focus.of(tester.element(trashIcon('files'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('files')), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('broken')),
        matching: find.text('broken'),
      ),
      findsOneWidget,
    );
    expect(Focus.of(tester.element(trashIcon('broken'))).hasFocus, isFalse);
  });

  testWidgets('toggling a server off persists without losing its config', (
    tester,
  ) async {
    final container = await pump(
      tester,
      servers: const [
        McpServerConfig(name: 'git', command: 'uvx', args: ['mcp-server-git']),
      ],
    );

    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();

    final saved = container.read(extendedSettingsProvider).mcpServers.single;
    expect(saved.enabled, isFalse);
    // Parking an integration must not discard how to start it again.
    expect(saved.args, ['mcp-server-git']);
  });

  // I due interruttori ricostruivano il server a mano coi soli sei campi di
  // allora: fidarsi di un server della suite gli cancellava l'allowlist, e
  // il modello si ritrovava tutti i suoi strumenti.
  testWidgets('switch and trust keep the allowlist, the timeout and the hint', (
    tester,
  ) async {
    final container = await pump(
      tester,
      servers: const [
        McpServerConfig(
          name: 'gridcraft',
          command: '/usr/bin/flatpak',
          args: ['run', 'ai.storyteller.gridcraft', 'mcp'],
          allowedTools: ['list_commands', 'execute_command'],
          timeoutSeconds: 120,
          hint: 'File: usa percorsi assoluti.',
        ),
      ],
    );

    await tester.tap(_inCards(find.textContaining('Non fidato')));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();

    final saved = container.read(extendedSettingsProvider).mcpServers.single;
    expect(saved.trusted, isTrue);
    expect(saved.enabled, isFalse);
    expect(saved.allowedTools, ['list_commands', 'execute_command']);
    expect(saved.timeoutSeconds, 120);
    expect(saved.hint, 'File: usa percorsi assoluti.');
  });

  // Lo switch e la casella della fiducia non avevano nome, e toccare la
  // frase accanto alla casella non faceva niente.
  group('i controlli di un server hanno un nome', () {
    const git = McpServerConfig(
      name: 'git',
      command: 'uvx',
      args: ['mcp-server-git'],
    );

    testWidgets('lo switch si annuncia come «Attiva git»', (tester) async {
      final handle = tester.ensureSemantics();
      await pump(tester, servers: const [git]);

      // La riga intera è un nodo: il nome del server, poi la frase.
      final node = tester.getSemantics(find.byType(Switch).first);
      expect(node.label, startsWith('Attiva git'));
      expect(node, isSemantics(hasToggledState: true, isToggled: true));
      handle.dispose();
    });

    // La casella si chiamava con la frase del suo stato: con due server le
    // due caselle si chiamavano uguali, e il nome cambiava a ogni clic.
    testWidgets('la casella della fiducia si chiama col suo server e lo '
        'stato lo dice la spunta', (tester) async {
      final handle = tester.ensureSemantics();
      await pump(
        tester,
        servers: const [
          McpServerConfig(name: 'files', command: 'a', trusted: true),
          McpServerConfig(name: 'broken', command: 'b'),
        ],
      );

      // Un interruttore col nome del suo server: con due server i due nomi
      // sono diversi, e il nome non cambia a ogni clic.
      for (final (name, trusted) in [('files', true), ('broken', false)]) {
        final label = RegExp('^Fidati di $name');
        expect(find.bySemanticsLabel(label), findsOneWidget);
        expect(
          tester.getSemantics(find.bySemanticsLabel(label)),
          isSemantics(hasToggledState: true, isToggled: trusted),
        );
      }
      handle.dispose();
    });

    testWidgets('toccare la frase della fiducia la cambia', (tester) async {
      final container = await pump(tester, servers: const [git]);

      await tester.tap(_inCards(find.textContaining('Non fidato')));
      await tester.pumpAndSettle();

      expect(
        container.read(extendedSettingsProvider).mcpServers.single.trusted,
        isTrue,
      );
      expect(find.textContaining('Fidato:'), findsOneWidget);
    });

    testWidgets('la casella «su richiesta» si chiama col suo server e '
        'toccarla la cambia', (tester) async {
      final handle = tester.ensureSemantics();
      final container = await pump(tester, servers: const [git]);
      expect(
        tester.getSemantics(
          find.bySemanticsLabel(RegExp('^Strumenti di git su richiesta')),
        ),
        isSemantics(hasToggledState: true, isToggled: false),
      );

      await tester.tap(find.textContaining('Sempre in vista'));
      await tester.pumpAndSettle();

      final saved = container.read(extendedSettingsProvider).mcpServers.single;
      expect(saved.onDemand, isTrue);
      // Il resto del server non cambia: la fiducia è un'altra decisione.
      expect(saved.trusted, isFalse);
      expect(find.textContaining('Su richiesta:'), findsOneWidget);
      handle.dispose();
    });
  });

  group('McpServerDialog', () {
    /// Opens the dialog and returns a holder the test reads AFTER submitting —
    /// the dialog's result only exists once its async callback resolves, so a
    /// value returned here would always be null.
    Future<List<McpServerConfig?>> open(
      WidgetTester tester, {
      Set<String> existing = const {},
      bool own = true,
    }) async {
      final result = <McpServerConfig?>[];
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () async {
                    result.add(
                      await showDialog<McpServerConfig>(
                        context: context,
                        builder: (_) =>
                            McpServerDialog(existingNames: existing),
                      ),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      if (own) {
        await tester.tap(find.byKey(const ValueKey('mcp.form.own')));
        await tester.pumpAndSettle();
      }
      return result;
    }

    testWidgets('name and command are both required', (tester) async {
      await open(tester);

      await tester.tap(find.text('Aggiungi'));
      await tester.pumpAndSettle();

      // Sotto ognuno dei due campi vuoti.
      expect(find.textContaining('Servono sia il nome'), findsNWidgets(2));
    });

    testWidgets('a duplicate name is refused — it would share a namespace', (
      tester,
    ) async {
      await open(tester, existing: {'files'});

      await tester.enterText(
        find.byKey(const ValueKey('mcp.form.name')),
        'files',
      );
      await tester.enterText(
        find.byKey(const ValueKey('mcp.form.command')),
        'npx',
      );
      await tester.tap(find.text('Aggiungi'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Esiste già'), findsOneWidget);
    });

    testWidgets('args split per LINE and env values may contain "="', (
      tester,
    ) async {
      // Both are real failure modes of the obvious implementation: splitting
      // args on whitespace corrupts paths, and splitting env on every "="
      // truncates tokens.
      final result = await open(tester);

      await tester.enterText(
        find.byKey(const ValueKey('mcp.form.name')),
        'files',
      );
      await tester.enterText(
        find.byKey(const ValueKey('mcp.form.command')),
        'npx',
      );
      await tester.enterText(
        find.byKey(const ValueKey('mcp.form.args')),
        '-y\n/home/me/My Projects',
      );
      await tester.enterText(
        find.byKey(const ValueKey('mcp.form.env.0.key')),
        'API_KEY=a=b=c',
      );
      await tester.tap(find.text('Aggiungi'));
      await tester.pumpAndSettle();

      final created = result.single!;
      expect(created.name, 'files');
      expect(created.args, ['-y', '/home/me/My Projects']);
      expect(created.env, {'API_KEY': 'a=b=c'});
    });

    testWidgets('the Playwright template fills a pinned, isolated, untrusted '
        'browser server', (tester) async {
      final result = await open(tester, own: false);

      await tester.tap(find.byKey(const ValueKey('mcp.template.playwright')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Aggiungi'));
      await tester.pumpAndSettle();

      final created = result.single!;
      expect(created.name, 'browser');
      expect(created.command, 'npx');
      expect(created.args, contains('@playwright/mcp@0.0.88'));
      expect(created.args, containsAll(['--headless', '--isolated']));
      // Gli strumenti WebMCP di una pagina finivano nella lettura (verifica
      // di DEV B+, F1-FENCE-2): spenti anche qui.
      expect(created.args, contains('--no-webmcp'));
      // Template or not, every call still asks until the user trusts it.
      expect(created.trusted, isFalse);
    });
  });
}

/// [finder] inside the servers' cards: the gallery of ready-made servers
/// under them has notes with the same words.
Finder _inCards(Finder finder) =>
    find.descendant(of: find.byType(McpServerCard), matching: finder);
