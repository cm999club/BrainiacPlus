import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/gateway/gateway_client.dart';
import 'package:brainiac_plus/core/gateway/gateway_process.dart';
import 'package:brainiac_plus/features/connections/gateway/gateway_bridge_command.dart';
import 'package:brainiac_plus/features/connections/gateway/gateway_clients_card.dart';
import 'package:brainiac_plus/features/connections/gateway/gateway_providers.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/find_tooltip.dart';

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings s, [this.saveGate])
    : super(ExtendedSettingsStorage()) {
    state = s;
  }

  /// Se c'è, il salvataggio aspetta: tiene «in corso» il primo tocco.
  final Future<void>? saveGate;
  int saves = 0;

  @override
  Future<void> setSettings(ExtendedAppSettings settings) async {
    saves++;
    await saveGate;
    return super.setSettings(settings);
  }
}

GatewayClient _client(
  String id, {
  GatewayClientKind kind = GatewayClientKind.claudeCode,
  GatewayPermissions permissions = const GatewayPermissions(),
}) => GatewayClient(
  id: id,
  name: kind == GatewayClientKind.claudeDesktop
      ? 'Claude Desktop'
      : 'Claude Code',
  kind: kind,
  tokenSha256: gatewayTokenSha256('bpgw_segreto_$id'),
  createdAt: DateTime(2026, 11, 20),
  permissions: permissions,
);

void main() {
  late Directory home;
  late String gwBin;
  late String mcpBin;
  late List<(String, String)> chmods;
  late ProviderContainer container;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    home = Directory.systemTemp.createTempSync('gwcard_test_');
    gwBin = '${home.path}/gw/brainiac-gateway';
    File(gwBin)
      ..createSync(recursive: true)
      ..writeAsStringSync('#!/bin/sh\n');
    mcpBin = '${home.path}/build/brainiac-mcp';
    chmods = [];
  });
  tearDown(() => home.deleteSync(recursive: true));

  Future<void> pump(
    WidgetTester tester, {
    List<GatewayClient> clients = const [],
    GatewayState state = const GatewayStopped(),
    List<String>? closeLog,
    Future<bool> Function(String, String)? chmod,
    Future<void>? saveGate,
    String? gatewayBinary,
    bool withFallback = false,
    bool orphanClosed = true,
    bool legacyRevoked = false,
    bool desktopLegacyRevoked = false,
    String? homePath,
  }) async {
    // Un albero di un giro prima (i test che montano più volte): i provider
    // `autoDispose` del giro prima si chiudono, nessun timer resta in giro.
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    container = ProviderContainer(
      overrides: [
        extendedSettingsProvider.overrideWith(
          (ref) => _Seed(
            ExtendedAppSettings(
              gatewayClients: clients,
              gatewayLegacyRevoked: legacyRevoked,
              gatewayDesktopLegacyRevoked: desktopLegacyRevoked,
            ),
            saveGate,
          ),
        ),
        gatewayStateProvider.overrideWith((ref) => Stream.value(state)),
        gatewayHomeProvider.overrideWithValue(homePath ?? home.path),
        gatewayBinaryPathProvider.overrideWithValue(gatewayBinary ?? gwBin),
        gatewayChmodProvider.overrideWithValue(
          chmod ??
              (path, mode) async {
                chmods.add((path, mode));
                // Sincrono: un processo asincrono non si completa nella zona
                // finta.
                return Process.runSync('chmod', [mode, path]).exitCode == 0;
              },
        ),
        gatewayOrphanCloserProvider.overrideWithValue(() async {
          closeLog?.add('close');
          return orphanClosed;
        }),
        gatewayEnsureRunningProvider.overrideWithValue(() async {
          closeLog?.add('ensure');
        }),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: GatewayClientsCard(
                fallbackBinaryPath: withFallback ? mcpBin : null,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  List<GatewayClient> saved() =>
      container.read(extendedSettingsProvider).gatewayClients;

  String shownCommand(WidgetTester tester) =>
      tester.widget<SelectableText>(find.byType(SelectableText)).data!;

  File codeTokenFile() => File(gatewayClaudeCodeTokenPath(home.path));

  testWidgets('the Claude Code command never contains the token', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('gateway.addClaudeCode')));
    await tester.pumpAndSettle();

    final shown = shownCommand(tester);
    final file = codeTokenFile();
    final token = file.readAsStringSync().trim();
    expect(token, startsWith('bpgw_'));
    expect(shown, isNot(contains(token)));
    expect(shown, isNot(contains('bpgw_')));
    expect(
      shown,
      'claude mcp add --scope user brainiacplus -- '
      "'$gwBin' bridge --token-file '${file.path}'",
    );
    // Il file è 0600 nella cartella 0700, e dice il token del registro.
    expect(file.statSync().mode & 0x1ff, 384);
    expect(file.parent.statSync().mode & 0x1ff, 448);
    expect(saved().single.kind, GatewayClientKind.claudeCode);
    expect(saved().single.tokenSha256, gatewayTokenSha256(token));
    expect(jsonOf(saved()), isNot(contains(token)));

    await tester.tap(find.byKey(const ValueKey('gateway.done')));
    await tester.pumpAndSettle();
    expect(find.byType(SelectableText), findsNothing);
  });

  testWidgets('paths with a quote are single-quoted and escaped', (
    tester,
  ) async {
    final odd = '${home.path}/it\'s here/brainiac-gateway';
    File(odd)
      ..createSync(recursive: true)
      ..writeAsStringSync('x');
    await pump(tester, gatewayBinary: odd);
    await tester.tap(find.byKey(const ValueKey('gateway.addClaudeCode')));
    await tester.pumpAndSettle();
    expect(shownCommand(tester), contains("'${home.path}/it'\\''s here/"));
  });

  testWidgets('the fallback is added only when that binary exists', (
    tester,
  ) async {
    await pump(tester, withFallback: true);
    await tester.tap(find.byKey(const ValueKey('gateway.addClaudeCode')));
    await tester.pumpAndSettle();
    expect(shownCommand(tester), isNot(contains('--fallback')));

    File(mcpBin)
      ..createSync(recursive: true)
      ..writeAsStringSync('x');
    await pump(tester, withFallback: true);
    await tester.tap(find.byKey(const ValueKey('gateway.addClaudeCode')));
    await tester.pumpAndSettle();
    expect(shownCommand(tester), endsWith(" --fallback '$mcpBin'"));
  });

  testWidgets('adding Claude Code twice keeps one client', (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('gateway.addClaudeCode')));
    await tester.pumpAndSettle();
    final first = codeTokenFile().readAsStringSync();
    await tester.tap(find.byKey(const ValueKey('gateway.done')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('gateway.addClaudeCode')));
    await tester.pumpAndSettle();

    final second = codeTokenFile().readAsStringSync();
    expect(second, isNot(first));
    expect(saved(), hasLength(1));
    expect(saved().single.tokenSha256, gatewayTokenSha256(second.trim()));
  });

  testWidgets('the old registration and the restart are explained', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('gateway.addClaudeCode')));
    await tester.pumpAndSettle();

    expect(find.text(kBridgeBeforeCommand), findsOneWidget);
    expect(
      kBridgeBeforeCommand,
      contains('Prima premi «Aggiungi Claude Code»'),
    );
    expect(kBridgeBeforeCommand, contains('claude mcp remove brainiacplus'));
    expect(find.text('Poi riavvia Claude Code.'), findsOneWidget);
  });

  testWidgets('the card does not claim the token is shown once', (
    tester,
  ) async {
    await pump(tester);
    expect(find.textContaining('una volta sola'), findsNothing);
    expect(find.textContaining('~/.brainiac/gateway'), findsOneWidget);
  });

  test('the removal step names the folder of a local registration', () {
    expect(kBridgeBeforeCommand, contains('in ogni cartella'));
    expect(kBridgeBeforeCommand, contains('claude mcp list'));
  });

  testWidgets('without HOME nothing is written and the reason is shown', (
    tester,
  ) async {
    await pump(tester, homePath: '');
    await tester.tap(find.byKey(const ValueKey('gateway.addClaudeCode')));
    await tester.pumpAndSettle();
    expect(find.textContaining('HOME non è impostata'), findsOneWidget);
    expect(saved(), isEmpty);
    expect(codeTokenFile().existsSync(), isFalse);

    await tester.tap(find.byKey(const ValueKey('gateway.addClaudeDesktop')));
    await tester.pumpAndSettle();
    expect(find.textContaining('HOME non è impostata'), findsOneWidget);
    expect(saved(), isEmpty);
  });

  testWidgets('the legacy-revoked notice shows and «Ho capito» clears it', (
    tester,
  ) async {
    await pump(tester, legacyRevoked: true);
    expect(find.byKey(const ValueKey('gateway.legacyNotice')), findsOneWidget);
    expect(
      find.textContaining('HTTP con il token nel comando'),
      findsOneWidget,
    );
    expect(
      find.textContaining('claude mcp remove brainiacplus -s user'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('gateway.legacyNoticeDone')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('gateway.legacyNotice')), findsNothing);
    expect(
      container.read(extendedSettingsProvider).gatewayLegacyRevoked,
      isFalse,
    );
  });

  testWidgets('the Desktop notice shows apart, once, «Ho capito» clears it', (
    tester,
  ) async {
    await pump(tester, legacyRevoked: true, desktopLegacyRevoked: true);
    expect(find.byKey(const ValueKey('gateway.legacyNotice')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('gateway.desktopLegacyNotice')),
      findsOneWidget,
    );
    expect(find.textContaining('estensione 1.4.1'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('gateway.desktopLegacyNoticeDone')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('gateway.desktopLegacyNotice')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('gateway.legacyNotice')), findsOneWidget);
    expect(
      container.read(extendedSettingsProvider).gatewayDesktopLegacyRevoked,
      isFalse,
    );
  });

  testWidgets('no gateway binary: a reason, no command, no client', (
    tester,
  ) async {
    await pump(tester, gatewayBinary: '${home.path}/missing/brainiac-gateway');
    await tester.tap(find.byKey(const ValueKey('gateway.addClaudeCode')));
    await tester.pumpAndSettle();

    expect(find.byType(SelectableText), findsNothing);
    expect(find.textContaining('Il gateway non c\'è'), findsOneWidget);
    expect(saved(), isEmpty);
    expect(codeTokenFile().existsSync(), isFalse);
  });

  testWidgets('leaving the page forgets the command', (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('gateway.addClaudeCode')));
    await tester.pumpAndSettle();
    expect(find.byType(SelectableText), findsOneWidget);

    // L'app resta: si lascia solo la pagina.
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const SizedBox()),
    );
    await tester.pump();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: GatewayClientsCard()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SelectableText), findsNothing);
  });

  testWidgets('revoking Claude Code clears the command and the token file', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('gateway.addClaudeCode')));
    await tester.pumpAndSettle();
    expect(codeTokenFile().existsSync(), isTrue);

    await tester.tap(
      find.byKey(ValueKey('gateway.revoke.${saved().single.id}')),
    );
    await tester.pumpAndSettle();
    expect(saved(), isEmpty);
    expect(find.byType(SelectableText), findsNothing);
    expect(codeTokenFile().existsSync(), isFalse);
  });

  testWidgets('leaving the page mid-add does not wedge the add buttons', (
    tester,
  ) async {
    final gate = Completer<void>();
    await pump(tester, saveGate: gate.future);
    await tester.tap(find.byKey(const ValueKey('gateway.addClaudeCode')));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    gate.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: GatewayClientsCard()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('gateway.addClaudeDesktop')));
    await tester.pumpAndSettle();
    expect(File(gatewayClaudeDesktopTokenPath(home.path)).existsSync(), isTrue);
  });

  testWidgets(
    'adding Claude Desktop writes claude-desktop.token 0600 in 0700 folder, never desktop.token',
    (tester) async {
      await pump(tester);
      await tester.tap(find.byKey(const ValueKey('gateway.addClaudeDesktop')));
      await tester.pumpAndSettle();

      final file = File(gatewayClaudeDesktopTokenPath(home.path));
      expect(file.existsSync(), isTrue);
      final token = file.readAsStringSync().trim();
      expect(token, startsWith('bpgw_'));
      expect(file.path, endsWith('/claude-desktop.token'));
      expect(file.statSync().mode & 0x1ff, 384); // 0600
      expect(file.parent.statSync().mode & 0x1ff, 448); // 0700
      expect(File('${file.parent.path}/desktop.token').existsSync(), isFalse);
      expect(File('${file.path}.tmp').existsSync(), isFalse);
      expect(saved().single.kind, GatewayClientKind.claudeDesktop);
      expect(saved().single.tokenSha256, gatewayTokenSha256(token));
      expect(find.textContaining('bpgw_'), findsNothing);
      expect(chmods.map((c) => c.$2), containsAll(['700', '600']));
      expect(find.text('Riavvia Claude Desktop per usarlo.'), findsOneWidget);
    },
  );

  testWidgets('revoke removes the row and the Desktop file', (tester) async {
    await pump(
      tester,
      clients: [
        _client('code1'),
        _client('desk1', kind: GatewayClientKind.claudeDesktop),
      ],
    );
    final file = File(gatewayClaudeDesktopTokenPath(home.path))
      ..createSync(recursive: true)
      ..writeAsStringSync('bpgw_x');

    await tester.tap(find.byKey(const ValueKey('gateway.revoke.code1')));
    await tester.pumpAndSettle();
    expect(saved().map((c) => c.id), ['desk1']);
    expect(file.existsSync(), isTrue);

    await tester.tap(find.byKey(const ValueKey('gateway.revoke.desk1')));
    await tester.pumpAndSettle();
    expect(saved(), isEmpty);
    expect(file.existsSync(), isFalse);
    expect(find.byKey(const ValueKey('gateway.revoke.desk1')), findsNothing);
  });

  testWidgets('permission switches start off and persist when toggled', (
    tester,
  ) async {
    await pump(tester, clients: [_client('c1')]);
    final sw = find.byKey(
      const ValueKey('gateway.permission.socialPublish.c1'),
    );
    expect(tester.widget<Switch>(sw).value, isFalse);
    // «Può far lavorare l'agente» torna con `chat_send`: finché non c'è, niente
    // interruttore che prometta ciò che non fa.
    expect(
      find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith(
              'gateway.permission.runAgent.',
            ),
      ),
      findsNothing,
    );
    await tester.tap(sw);
    await tester.pumpAndSettle();
    expect(saved().single.permissions.socialPublish, isTrue);
    expect(saved().single.permissions.runAgent, isFalse);
    expect(tester.widget<Switch>(sw).value, isTrue);
  });

  group('state lines', () {
    final cases = <String, (GatewayState, String)>{
      'running': (const GatewayRunning(), 'Acceso'),
      'stopped': (const GatewayStopped(), 'Spento'),
      'crashed': (
        const GatewayCrashed('Il gateway è uscito (codice 2): listen: boom', 1),
        'Si è fermato e riparte da solo (tentativo 1).',
      ),
      'given up': (
        const GatewayGivenUp('Il gateway è uscito (codice 2): listen: boom'),
        'Si è fermato e non riparte da solo. I dettagli sono in '
            '~/.brainiac/logs/gateway.log.',
      ),
      'version': (
        const GatewayGivenUp(
          'Il gateway non è della stessa versione dell\'app',
          canRetry: false,
        ),
        'Il gateway non è della stessa versione dell\'app: riavvia '
            'BrainiacPlus dopo averlo aggiornato.',
      ),
      'busy': (const GatewayPortBusy(false), 'Porta 9466 occupata'),
      'missing': (
        const GatewayMissing('/x/brainiac-gateway'),
        'Gateway non trovato nel bundle',
      ),
    };
    for (final e in cases.entries) {
      testWidgets(e.key, (tester) async {
        await pump(tester, state: e.value.$1);
        expect(find.text(e.value.$2), findsOneWidget);
        expect(find.textContaining('boom'), findsNothing);
        expect(find.byKey(const ValueKey('gateway.closeOrphan')), findsNothing);
      });
    }
  });

  testWidgets('the final give-up is red, a restart wait is amber', (
    tester,
  ) async {
    Color? stateColor() => tester
        .widget<Text>(find.byKey(const ValueKey('gateway.state')))
        .style
        ?.color;
    await pump(tester, state: const GatewayGivenUp('x'));
    expect(stateColor(), HudTheme.danger);
    await pump(tester, state: const GatewayCrashed('x', 1));
    expect(stateColor(), HudTheme.amber);
  });

  testWidgets('a version mismatch offers no Riprova', (tester) async {
    await pump(
      tester,
      state: const GatewayGivenUp('versione', canRetry: false),
    );
    expect(find.byKey(const ValueKey('gateway.retry')), findsNothing);
  });

  testWidgets('a listener of another uid shows the warning and no orphan '
      'button', (tester) async {
    await pump(tester, state: const GatewayPortBusy(false, foreignUid: 472));
    expect(
      find.text(
        'La porta 9466 è di un altro utente del computer (uid 472): il '
        'gateway non parte. I client collegati non mandano il loro token a '
        'una porta non nostra.',
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('gateway.closeOrphan')), findsNothing);
  });

  testWidgets('the orphan closer says when it did not manage', (tester) async {
    final log = <String>[];
    await pump(
      tester,
      state: const GatewayPortBusy(true),
      closeLog: log,
      orphanClosed: false,
    );
    await tester.tap(find.byKey(const ValueKey('gateway.closeOrphan')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Non sono riuscito a chiudere'), findsOneWidget);
  });

  testWidgets('the switch and the revoke button name their client', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pump(
      tester,
      clients: [
        _client('c1'),
        _client('d1', kind: GatewayClientKind.claudeDesktop),
      ],
    );
    expect(
      find.bySemanticsLabel('Può pubblicare sui social: Claude Code'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('Può pubblicare sui social: Claude Desktop'),
      findsOneWidget,
    );
    expect(findTooltip('Revoca Claude Code'), findsOneWidget);
    expect(findTooltip('Revoca Claude Desktop'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('close orphan appears only when the busy port is ours', (
    tester,
  ) async {
    final log = <String>[];
    await pump(tester, state: const GatewayPortBusy(true), closeLog: log);
    expect(find.text('Porta 9466 occupata'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('gateway.closeOrphan')));
    await tester.pumpAndSettle();
    expect(log, ['close', 'ensure']);
  });

  for (final state in <GatewayState>[
    const GatewayGivenUp('Troppi crash'),
    const GatewayPortBusy(false),
  ]) {
    testWidgets('Riprova on ${state.runtimeType} calls ensureRunning', (
      tester,
    ) async {
      final log = <String>[];
      await pump(tester, state: state, closeLog: log);
      expect(find.byKey(const ValueKey('gateway.closeOrphan')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('gateway.retry')));
      await tester.pumpAndSettle();
      expect(log, ['ensure']);
    });
  }

  testWidgets('Riprova is absent when it would not help', (tester) async {
    for (final state in <GatewayState>[
      const GatewayRunning(),
      const GatewayStopped(),
      const GatewayCrashed('x', 1),
      const GatewayPortBusy(true),
      const GatewayMissing('/x'),
    ]) {
      await pump(tester, state: state);
      expect(
        find.byKey(const ValueKey('gateway.retry')),
        findsNothing,
        reason: '${state.runtimeType}',
      );
    }
  });

  for (final failing in ['700', '600']) {
    testWidgets('a failed chmod $failing leaves no token file behind', (
      tester,
    ) async {
      await pump(tester, chmod: (path, mode) async => mode != failing);
      await tester.tap(find.byKey(const ValueKey('gateway.addClaudeDesktop')));
      await tester.pumpAndSettle();

      final file = File(gatewayClaudeDesktopTokenPath(home.path));
      expect(file.existsSync(), isFalse);
      expect(File('${file.path}.tmp').existsSync(), isFalse);
      expect(saved(), isEmpty);
      expect(
        find.textContaining('Non sono riuscito a scrivere il token'),
        findsOneWidget,
      );
      expect(find.textContaining('bpgw_'), findsNothing);
    });
  }

  testWidgets('a double tap on Claude Desktop writes and saves once', (
    tester,
  ) async {
    final gate = Completer<void>();
    await pump(tester, saveGate: gate.future);
    final btn = find.byKey(const ValueKey('gateway.addClaudeDesktop'));
    await tester.tap(btn);
    await tester.pump();
    await tester.tap(btn); // il primo è ancora in salvataggio
    await tester.pump();
    gate.complete();
    await tester.pumpAndSettle();

    final token = File(
      gatewayClaudeDesktopTokenPath(home.path),
    ).readAsStringSync().trim();
    expect(saved(), hasLength(1));
    expect(saved().single.tokenSha256, gatewayTokenSha256(token));
    expect(chmods.map((c) => c.$2), ['700', '600'], reason: 'one write only');
  });

  testWidgets('a double tap on Claude Code adds one row', (tester) async {
    final gate = Completer<void>();
    await pump(tester, saveGate: gate.future);
    final btn = find.byKey(const ValueKey('gateway.addClaudeCode'));
    await tester.tap(btn);
    await tester.pump();
    await tester.tap(btn); // il primo è ancora in salvataggio
    await tester.pump();
    gate.complete();
    await tester.pumpAndSettle();
    expect(saved(), hasLength(1));
    expect(
      (container.read(extendedSettingsProvider.notifier) as _Seed).saves,
      1,
      reason: 'the second tap must not start another save',
    );
  });

  testWidgets('icon buttons carry Italian tooltips', (tester) async {
    await pump(tester, clients: [_client('c1')]);
    expect(findTooltip('Revoca Claude Code'), findsOneWidget);
  });
}

String jsonOf(List<GatewayClient> c) =>
    [for (final x in c) x.toJson()].toString();
