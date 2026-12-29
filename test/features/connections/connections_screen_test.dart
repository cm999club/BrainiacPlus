import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/whatsapp/io/openwa_container.dart';
import 'package:brainiac_plus/core/whatsapp/openwa_client.dart';
import 'package:brainiac_plus/core/whatsapp/whatsapp_desk.dart';
import 'package:brainiac_plus/core/whatsapp/whatsapp_link.dart';
import 'package:brainiac_plus/core/whatsapp/whatsapp_outbox.dart';
import 'package:brainiac_plus/core/whatsapp/whatsapp_store.dart';
import 'package:brainiac_plus/features/connections/local_services/local_services_section.dart';
import 'package:brainiac_plus/features/connections/whatsapp/whatsapp_card.dart';
import 'package:brainiac_plus/features/connections/whatsapp/whatsapp_providers.dart'
    show whatsappDeskProvider;
import 'package:brainiac_plus/features/connections/connections_screen.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/mcp_servers_section.dart';
import 'package:brainiac_plus/features/connections/gateway/gateway_clients_card.dart'
    show gatewayChmodProvider;
import 'package:brainiac_plus/features/connections/gateway/gateway_providers.dart';
import 'package:brainiac_plus/features/connections/mcpb_sidecar.dart';
import 'package:brainiac_plus/core/gateway/gateway_client.dart';
import 'package:brainiac_plus/features/connections/mcp_client_recipe.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_scrub_level.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/find_tooltip.dart';

void main() {
  group('le ricette', () {
    const bin = '/home/tizio/BrainiacPlus/build/brainiac-mcp';
    const gw = '/opt/bp/libexec/brainiac-gateway';

    List<McpClientRecipe> recipes({
      Set<String> installed = const {},
      Set<String> dirs = const {},
      String? gateway = gw,
    }) => mcpClientRecipes(
      binaryPath: bin,
      gatewayBinaryPath: gateway,
      home: '/home/tizio',
      binaryCurrent: true,
      exists: (p) => dirs.contains(p) || p == gw,
      onPath: installed.contains,
    );

    test('ogni ricetta che registra il binario porta il percorso di QUESTA '
        'installazione: un percorso assoluto trascritto a mano si sbaglia', () {
      for (final r in recipes().where(
        (r) => r.kind != RecipeKind.bundle && r.kind != RecipeKind.bridge,
      )) {
        expect(r.snippet, contains(bin), reason: r.name);
      }
    });

    test('Claude Code passa dal ponte: il comando senza token, con il file '
        'del token e senza la riserva se il binario stdio non c\'è', () {
      final code = recipes().firstWhere((r) => r.name == 'Claude Code');

      expect(code.kind, RecipeKind.bridge);
      expect(
        code.snippet,
        'claude mcp add --scope user brainiacplus -- \'$gw\' bridge '
        '--token-file \'/home/tizio/.brainiac/gateway/claude-code.token\'',
      );
      expect(code.snippet, isNot(contains('bpgw_')));
      expect(code.snippet, isNot(contains('--transport')));
      expect(code.snippet, isNot(contains('127.0.0.1')));
    });

    test('Claude Code: la ricetta dice di premere «Aggiungi Claude Code» '
        'prima, e il file del token è quello dell\'helper', () {
      final code = recipes().firstWhere((r) => r.name == 'Claude Code');
      expect(code.before, contains('Prima premi «Aggiungi Claude Code»'));
      expect(code.snippet, contains(gatewayClaudeCodeTokenPath('/home/tizio')));
    });

    test('Claude Desktop: chi ha una versione vecchia reinstalla la 1.4.1', () {
      final desktop = recipes().firstWhere((r) => r.name == 'Claude Desktop');
      expect(
        desktop.steps.join('\n'),
        contains(
          'se hai installato una versione precedente alla 1.4.1, reinstalla la 1.4.1 e riavvia Claude '
          'Desktop',
        ),
      );
    });

    test('Claude Code: la riserva solo se il binario stdio esiste', () {
      final code = recipes(
        dirs: {bin},
      ).firstWhere((r) => r.name == 'Claude Code');
      expect(code.snippet, endsWith(" --fallback '$bin'"));
    });

    test('Claude Code senza binario del gateway: nessun comando', () {
      final code = recipes(
        gateway: null,
      ).firstWhere((r) => r.name == 'Claude Code');
      expect(code.snippet, isEmpty);
    });

    test('Codex CLI e Cursor puntano ancora al binario stdio', () {
      for (final name in ['Codex CLI', 'Cursor']) {
        final r = recipes().firstWhere((r) => r.name == name);
        expect(r.kind, RecipeKind.configBlock, reason: name);
        expect(r.snippet, contains(bin), reason: name);
      }
    });

    test('Claude Desktop passa dal pacchetto: dà il .mcpb quando c\'è, e il '
        'comando per farlo quando non c\'è — mai un percorso a un file '
        'inesistente', () {
      const bundle = '/home/tizio/BrainiacPlus/build/brainiacplus.mcpb';

      final pronto = mcpClientRecipes(
        binaryPath: bin,
        home: '/home/tizio',
        bundlePath: bundle,
        exists: (_) => false,
        onPath: (_) => false,
      ).firstWhere((r) => r.name == 'Claude Desktop');
      expect(pronto.kind, RecipeKind.bundle);
      expect(pronto.snippet, bundle);

      final daFare = recipes().firstWhere((r) => r.name == 'Claude Desktop');
      expect(daFare.snippet, 'tool/mcpb/build.sh');
      expect(daFare.configPath, isNull);
    });

    test('Claude Desktop elenca i tre passi', () {
      final desktop = recipes().firstWhere((r) => r.name == 'Claude Desktop');
      expect(desktop.steps, hasLength(3));
      expect(desktop.steps[0], contains('.mcpb'));
      expect(desktop.steps[1], contains('«Aggiungi Claude Desktop»'));
      expect(desktop.steps[2], contains('Riavvia Claude Desktop'));
    });

    test('nessuna ricetta è ancora marcata «provato»: il ponte di Claude '
        'Code non ha avuto la prova dal vivo con l\'utente', () {
      final verified = recipes().where((r) => r.verified).map((r) => r.name);

      expect(verified, isEmpty);
    });

    test('un client sul PATH risulta trovato', () {
      final claude = recipes(
        installed: {'claude'},
      ).firstWhere((r) => r.name == 'Claude Code');

      expect(claude.presence, ClientPresence.found);
    });

    test('un client assente NON è un errore: non è installato qui, non è '
        'rotto', () {
      final cursor = recipes().firstWhere((r) => r.name == 'Cursor');

      expect(cursor.presence, ClientPresence.notFound);
    });

    test('la cartella di configurazione basta: Claude Desktop non mette un '
        'eseguibile sul PATH', () {
      final desktop = recipes(
        dirs: {'/home/tizio/.config/Claude'},
      ).firstWhere((r) => r.name == 'Claude Desktop');

      expect(desktop.presence, ClientPresence.found);
    });

    test('Claude Desktop porta il suo avvertimento: il blocco e\u0300 stato '
        'scritto davvero, l\'app riavviata, e al riavvio l\'app ha '
        'riscritto il file scartando mcpServers', () {
      final desktop = recipes().firstWhere((r) => r.name == 'Claude Desktop');

      expect(desktop.caveat, isNotNull);
      expect(desktop.caveat, contains('riscrive'));
      expect(desktop.caveat, contains('estensione'));
    });

    test('solo chi ha un problema misurato porta l\'avvertimento: non e\u0300 '
        'una nota di cautela messa addosso a tutti', () {
      final withCaveat = recipes()
          .where((r) => r.caveat != null)
          .map((r) => r.name);

      expect(withCaveat, ['Claude Desktop']);
    });

    test('i client da file condividono lo stesso blocco: cambia dove va, '
        'non la forma', () {
      final blocks = recipes()
          .where((r) => r.kind == RecipeKind.configBlock)
          .map((r) => r.snippet)
          .toSet();

      expect(blocks, hasLength(1));
      expect(blocks.single, contains('"mcpServers"'));
      // E ognuno dice dove va messo, altrimenti il blocco non serve.
      for (final r in recipes().where(
        (r) => r.kind == RecipeKind.configBlock,
      )) {
        expect(r.configPath, isNotNull, reason: r.name);
      }
    });
  });

  group('la pagina', () {
    late Directory root;

    setUp(() => root = Directory.systemTemp.createTempSync('connections'));
    tearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    Future<void> pump(
      WidgetTester tester, {
      String? gateway,
      List<Override> extra = const [],
      ConnectionsSection? section,
      String? assistant,
    }) async {
      // The panel, and «Server MCP» more (gateway, servers, clients), are
      // long pages: tall enough that the lazy list builds all of it.
      tester.view.physicalSize = Size(
        900,
        section == ConnectionsSection.mcpServers ? 4000 : 1600,
      );
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final page = ProviderScope(
        overrides: [
          gatewayBinaryPathProvider.overrideWithValue(
            gateway ?? '${root.path}/none/brainiac-gateway',
          ),
          // La card di WhatsApp senza docker: nessun processo nei test.
          whatsappLinkProvider.overrideWithValue(
            WhatsappLink(
              container: OpenWaContainerControl(
                runner: const SystemProcessRunner(),
                home: root.path,
                exists: (_) => false,
              ),
              store: WhatsappStore(root.path),
              clientFor: (k) => OpenWaClient(apiKey: k),
            ),
          ),
          whatsappDeskProvider.overrideWithValue(
            WhatsappDesk(
              store: WhatsappStore(root.path),
              outbox: WhatsappOutbox(root.path),
              clientFor: (k) => OpenWaClient(apiKey: k),
            ),
          ),
          // Servizi locali: nessuna porta vera nei test.
          localPortProbeProvider.overrideWithValue((_) async => false),
          ...extra,
        ],
        child: MaterialApp(
          home: ConnectionsScreen(
            projectRoot: root.path,
            home: root.path,
            section: section,
            assistant: assistant,
          ),
        ),
      );
      if (File('${root.path}/build/brainiac-mcp').existsSync()) {
        // The page reads the binary's bytes on an isolate: it is built in
        // the real-async zone, and given time to hear the answer.
        await tester.runAsync(() async {
          await tester.pumpWidget(page);
          await Future<void>.delayed(const Duration(seconds: 2));
        });
        await tester.pump();
      } else {
        await tester.pumpWidget(page);
        await tester.pump();
      }
    }

    /// A stand-in `build/brainiac-mcp`: bytes, with [marker] when given.
    void fakeBinary({String? marker}) {
      Directory('${root.path}/build').createSync(recursive: true);
      File('${root.path}/build/brainiac-mcp').writeAsBytesSync([
        ...List.filled(64, 0x07),
        ...?marker?.codeUnits,
        ...List.filled(16, 0),
      ]);
    }

    testWidgets('il pannello: tre schede, ognuna apre la sua pagina', (
      tester,
    ) async {
      await pump(tester);

      expect(find.byKey(const ValueKey('connections.hub.git')), findsOne);
      expect(
        find.byKey(const ValueKey('connections.hub.assistants')),
        findsOne,
      );
      expect(
        find.byKey(const ValueKey('connections.hub.mcpServers')),
        findsOne,
      );
      // The hub holds no recipe and no command: they live one tap down.
      expect(find.textContaining('claude mcp add'), findsNothing);
      expect(find.textContaining('su 4 trovati su questo PC'), findsOne);
      expect(find.textContaining('Client collegati al gateway: 0'), findsOne);

      await tester.ensureVisible(
        find.byKey(const ValueKey('connections.hub.assistants')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('connections.hub.assistants')),
      );
      await tester.pumpAndSettle();
      expect(find.text('ASSISTENTI AI'), findsOne);
      await tester.tap(
        find.byKey(const ValueKey('connections.assistant.Claude Code')),
      );
      await tester.pumpAndSettle();
      expect(find.text('CLAUDE CODE'), findsOne);
      expect(find.textContaining('Il gateway non c\'è'), findsWidgets);
    });

    testWidgets('a finestra larga: due colonne, il menu a sinistra apre '
        'ogni parte a destra, anche il singolo assistente', (tester) async {
      await pump(tester);
      tester.view.physicalSize = const Size(1400, 1000);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('connections.menu')), findsOne);
      // Git to start, on the right.
      expect(find.byKey(const ValueKey('connections.pane.git.')), findsOne);

      // The menu is longer than the window: it scrolls.
      final cursor = find.byKey(
        const ValueKey('connections.menu.assistant.Cursor'),
      );
      await tester.scrollUntilVisible(
        cursor,
        120,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('connections.menu')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(cursor);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('connections.pane.assistants.Cursor')),
        findsOne,
      );
      // No page was pushed: the menu is still there.
      expect(find.byKey(const ValueKey('connections.menu')), findsOne);

      await tester.tap(
        find.byKey(const ValueKey('connections.menu.mcpServers')),
      );
      await tester.pumpAndSettle();
      // One part for all of MCP: the gateway on top, the servers below.
      expect(find.byKey(const ValueKey('connections.mcp.gateway')), findsOne);
      expect(find.byKey(const ValueKey('connections.mcpServers')), findsOne);
    });

    testWidgets('a finestra larga la mappa del Core si apre a destra e il '
        'menu resta; un nodo apre la sua parte', (tester) async {
      await pump(tester);
      tester.view.physicalSize = const Size(1400, 1000);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('connections.coreMap')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('connections.pane.coreMap')), findsOne);
      expect(find.byKey(const ValueKey('connections.menu')), findsOne);

      await tester.tap(find.byKey(const ValueKey('coreMap.Claude')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('connections.pane.assistants.Claude Code')),
        findsOne,
      );
    });

    testWidgets('i server MCP in Connessioni sono la stessa sezione della '
        'pagina delle impostazioni', (tester) async {
      await pump(tester, section: ConnectionsSection.mcpServers);
      expect(find.byKey(const ValueKey('connections.mcpServers')), findsOne);
      expect(find.byType(McpServersSection), findsOne);
    });

    testWidgets('dal pannello al gateway: il server e i client', (
      tester,
    ) async {
      await pump(tester);
      await tester.tap(
        find.byKey(const ValueKey('connections.hub.mcpServers')),
      );
      await tester.pumpAndSettle();
      expect(find.text('SERVER MCP'), findsOne);
      // The gateway's state comes first, in its strip.
      expect(find.byKey(const ValueKey('connections.mcp.gateway')), findsOne);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey('connections.mcp.gateway.binary')),
            )
            .data,
        'Prima compila il server',
      );
      expect(find.text('SERVER DA CUI PRENDE STRUMENTI'), findsOne);
    });

    testWidgets('elenca gli assistenti e dà a ciascuno la sua ricetta', (
      tester,
    ) async {
      await pump(tester, section: ConnectionsSection.assistants);

      expect(find.text('Claude Code'), findsOneWidget);
      expect(find.text('Claude Desktop'), findsOneWidget);
      expect(find.text('Codex CLI'), findsOneWidget);
      expect(find.text('Cursor'), findsOneWidget);
    });

    testWidgets('binario mancante: lo dice prima delle ricette, perché '
        'senza registrerebbero un percorso che non esiste', (tester) async {
      await pump(tester, section: ConnectionsSection.mcpServers);

      // The gateway strip on top and the binary card both say it.
      expect(find.text('Prima compila il server'), findsNWidgets(2));
      expect(find.textContaining('dart compile exe'), findsOneWidget);
    });

    testWidgets('la card di Claude Code dà il comando del ponte, senza '
        'token, con i due avvisi', (tester) async {
      final gwBin = File('${root.path}/libexec/brainiac-gateway')
        ..createSync(recursive: true);
      await pump(
        tester,
        section: ConnectionsSection.assistants,
        assistant: 'Claude Code',
        gateway: gwBin.path,
      );

      expect(
        find.textContaining(
          "claude mcp add --scope user brainiacplus -- '${gwBin.path}' bridge",
        ),
        findsOneWidget,
      );
      expect(find.textContaining('bpgw_'), findsNothing);
      expect(
        find.textContaining('claude mcp remove brainiacplus'),
        findsOneWidget,
      );
      expect(find.text('Poi riavvia Claude Code.'), findsOneWidget);
      expect(find.text('http://127.0.0.1:9466/mcp'), findsNothing);
    });

    testWidgets('la card di Claude Code senza gateway dice perché non dà '
        'il comando', (tester) async {
      await pump(
        tester,
        section: ConnectionsSection.assistants,
        assistant: 'Claude Code',
        gateway: '${root.path}/nope',
      );

      expect(find.textContaining('claude mcp add --scope user'), findsNothing);
      expect(find.textContaining('Il gateway non c\'è'), findsWidgets);
    });

    testWidgets('a missing or 1.0.0 mcpb sidecar asks to rebuild', (
      tester,
    ) async {
      await pump(
        tester,
        section: ConnectionsSection.assistants,
        assistant: 'Claude Desktop',
      );
      expect(
        find.textContaining('Ricostruisci l\'estensione (versione 1.4.1)'),
        findsOneWidget,
      );

      Directory('${root.path}/build').createSync(recursive: true);
      File('${root.path}/build/brainiacplus.mcpb').writeAsStringSync('zip');
      await pump(
        tester,
        section: ConnectionsSection.assistants,
        assistant: 'Claude Desktop',
      );
      expect(
        find.textContaining('Ricostruisci l\'estensione (versione 1.4.1)'),
        findsOneWidget,
        reason: 'a bundle with no sidecar is unknown, so rebuild',
      );

      File(
        '${root.path}/build/brainiacplus.mcpb.json',
      ).writeAsStringSync('{"version": "1.0.0"}');
      await pump(
        tester,
        section: ConnectionsSection.assistants,
        assistant: 'Claude Desktop',
      );
      expect(
        find.textContaining('Ricostruisci l\'estensione (versione 1.4.1)'),
        findsOneWidget,
      );
      expect(find.textContaining('Il pacchetto da installare'), findsNothing);

      // 1.4.0 carries a brainiac-mcp of scrub level 4: old since level 5.
      File(
        '${root.path}/build/brainiacplus.mcpb.json',
      ).writeAsStringSync('{"version": "1.4.0"}');
      await pump(
        tester,
        section: ConnectionsSection.assistants,
        assistant: 'Claude Desktop',
      );
      expect(
        find.textContaining('Ricostruisci l\'estensione (versione 1.4.1)'),
        findsOneWidget,
      );

      File(
        '${root.path}/build/brainiacplus.mcpb.json',
      ).writeAsStringSync('{"version": "1.4.1"}');
      await pump(
        tester,
        section: ConnectionsSection.assistants,
        assistant: 'Claude Desktop',
      );
      expect(find.textContaining('Ricostruisci l\'estensione'), findsNothing);
      expect(find.textContaining('Il pacchetto da installare'), findsOneWidget);
    });

    testWidgets('la card del binario dice a chi serve, senza contraddirsi', (
      tester,
    ) async {
      await pump(tester, section: ConnectionsSection.mcpServers);

      expect(
        find.text(
          'Serve a Codex CLI e Cursor. Claude Code passa dal gateway, '
          'Claude Desktop dal suo pacchetto.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('ogni ricetta'), findsNothing);
      expect(
        find.text(
          'Senza, le ricette di Codex CLI e Cursor registrerebbero un '
          'percorso che non esiste.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('binario compilato: la pagina smette di chiedere di '
        'compilarlo, anche senza un file accanto', (tester) async {
      fakeBinary(marker: mcpScrubMarker);

      await pump(tester, section: ConnectionsSection.mcpServers);

      expect(find.text('Il server è compilato'), findsNWidgets(2));
      expect(find.textContaining('dart compile exe'), findsNothing);
    });

    testWidgets('a binary with no marker, or a lower level, is stale whatever '
        'the file next to it says', (tester) async {
      const ask =
          'Ricostruisci il binario: quello di prima non nasconde i segreti';
      fakeBinary();
      File(
        '${root.path}/build/brainiac-mcp.json',
      ).writeAsStringSync('{"scrub": $kMcpScrubLevel}');

      await pump(tester, section: ConnectionsSection.mcpServers);
      expect(find.textContaining(ask), findsNWidgets(2), reason: 'no answer');
      expect(find.textContaining('dart compile exe'), findsOneWidget);
      expect(find.text('Il server è compilato'), findsNothing);

      fakeBinary(marker: 'brainiac-mcp scrub=${kMcpScrubLevel - 1}');
      await tester.pumpWidget(const SizedBox());
      await pump(tester, section: ConnectionsSection.mcpServers);
      expect(find.textContaining(ask), findsNWidgets(2), reason: 'old level');

      fakeBinary(marker: 'brainiac-mcp scrub=${kMcpScrubLevel + 1}');
      await tester.pumpWidget(const SizedBox());
      await pump(tester, section: ConnectionsSection.mcpServers);
      expect(find.textContaining(ask), findsNothing, reason: 'newer is fine');
    });

    testWidgets('a stale binary is in no command: the Codex and Cursor cards '
        'ask to rebuild first', (tester) async {
      fakeBinary();
      await pump(
        tester,
        section: ConnectionsSection.assistants,
        assistant: 'Codex CLI',
      );
      expect(
        find.textContaining('"command": "${root.path}/build/brainiac-mcp"'),
        findsNothing,
      );
      expect(find.textContaining('Prima compila il server'), findsWidgets);

      fakeBinary(marker: mcpScrubMarker);
      await tester.pumpWidget(const SizedBox());
      await pump(
        tester,
        section: ConnectionsSection.assistants,
        assistant: 'Codex CLI',
      );
      expect(
        find.textContaining('"command": "${root.path}/build/brainiac-mcp"'),
        findsWidgets,
      );
    });

    group('the Claude Code command and the binary', () {
      late File gwBin;

      setUp(() {
        SharedPreferences.setMockInitialValues({});
        gwBin = File('${root.path}/libexec/brainiac-gateway')
          ..createSync(recursive: true);
      });

      Future<String> commandAfterAdd(WidgetTester tester) async {
        await pump(
          tester,
          section: ConnectionsSection.mcpServers,
          gateway: gwBin.path,
          extra: [
            gatewayHomeProvider.overrideWithValue(root.path),
            gatewayChmodProvider.overrideWithValue(
              (path, mode) async =>
                  Process.runSync('chmod', [mode, path]).exitCode == 0,
            ),
          ],
        );
        final add = find.byKey(const ValueKey('gateway.addClaudeCode'));
        // A tall window: the page is a lazy list, and the button is far
        // down once a stale binary adds its own card.
        tester.view.physicalSize = const Size(900, 5000);
        await tester.pump();
        await tester.tap(add);
        await tester.pumpAndSettle();
        final found = [
          for (final e in find.byType(EditableText).evaluate())
            (e.widget as EditableText).controller.text,
          for (final e in find.byType(Text).evaluate())
            (e.widget as Text).data ?? '',
        ].where((t) => t.contains('claude mcp add --scope user')).toList();
        // The recipe card and the one under the button: both must agree.
        expect(found, isNotEmpty);
        return found.join('\n');
      }

      testWidgets('a stale binary is no --fallback of the command the '
          'button gives', (tester) async {
        fakeBinary(marker: 'brainiac-mcp scrub=${kMcpScrubLevel - 1}');
        final text = await commandAfterAdd(tester);
        expect(text, isNot(contains('--fallback')));
      });

      testWidgets('a current binary is the --fallback', (tester) async {
        fakeBinary(marker: mcpScrubMarker);
        final text = await commandAfterAdd(tester);
        expect(text, contains("--fallback '${root.path}/build/brainiac-mcp'"));
      });
    });

    test('the compile command is the plain one: no side file', () {
      final screen = ConnectionsScreen(projectRoot: '/p', home: '/h');
      expect(screen.compileCommand, contains('dart compile exe'));
      expect(screen.compileCommand, isNot(contains('.json')));
    });

    testWidgets('«non trovato qui» non è un allarme: dice cosa si vede sul '
        'disco, non che il client sia rotto', (tester) async {
      await pump(tester, section: ConnectionsSection.assistants);

      expect(find.text('non trovato qui'), findsWidgets);
    });

    testWidgets('mcpbBundleIsCurrent compares versions numerically', (
      tester,
    ) async {
      expect(kMcpbMinVersion, '1.4.1');
      expect(mcpbVersionIsCurrent('1.2.0'), isFalse);
      expect(mcpbVersionIsCurrent('1.3.0'), isFalse);
      expect(mcpbVersionIsCurrent('1.4.0'), isFalse);
      expect(mcpbVersionIsCurrent('1.4.1'), isTrue);
      expect(mcpbVersionIsCurrent('1.10.0'), isTrue);
      expect(mcpbVersionIsCurrent('2.0'), isTrue);
      expect(mcpbVersionIsCurrent('1.0.9'), isFalse);
      expect(mcpbVersionIsCurrent('boh'), isFalse);
      expect(mcpbVersionIsCurrent(null), isFalse);
    });

    testWidgets('l\'avvertimento di Claude Desktop si vede nella pagina, '
        'non solo nei dati', (tester) async {
      await pump(
        tester,
        section: ConnectionsSection.assistants,
        assistant: 'Claude Desktop',
      );

      expect(find.textContaining('riscrive'), findsOneWidget);
    });

    testWidgets('copia il comando negli appunti', (tester) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      await pump(tester, section: ConnectionsSection.mcpServers);
      await tester.tap(findTooltip('Copia').first);
      await tester.pump();

      expect(copied, isNotEmpty);
      // La spunta torna copia dopo due secondi: senza aspettarli il test
      // finisce con un timer pendente.
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
    });
  });
}
