import 'dart:async';

import 'package:brainiac_plus/core/services/ds4_binary_info.dart';
import 'package:brainiac_plus/core/services/ds4_control_service.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/local_server_control.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/ds4_providers.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/local_server_providers.dart';
import 'package:brainiac_plus/features/settings/screens/pages/engine_log_page.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_log_link_row.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_card.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_link_row.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_warning.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

// La riga «Registro del motore» da sola, come la mette chi la ospita: in
// Motore → MOTORE sotto l'instradamento, e in Sistema → DIAGNOSTICA. Legge
// lei il motore e lo script: chi la ospita non le passa niente.

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings settings) : super(_NullStorage()) {
    state = settings;
  }
}

/// Nessun processo vero: lo script risponde a `log` con [log], e conta
/// quante volte glielo si chiede; a ogni altro comando niente.
class _FakeRunner implements ProcessRunner {
  _FakeRunner({this.log = ''});

  final String log;
  var logReads = 0;

  @override
  Future<ProcessRunResult> run(
    String e,
    List<String> a, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    final isLog = a.join(' ') == 'log';
    if (isLog) logReads++;
    return ProcessRunResult(exitCode: 0, stdout: isLog ? log : '', stderr: '');
  }
}

final _row = find.byKey(const ValueKey('engine.logLink'));

/// L'avviso ambra del binario sostituito, sotto la riga.
final _replaced = find.byKey(const ValueKey('engine.logLink.replaced'));

/// Il binario di ds4 sul disco; [running] e [replaced]: se un processo lo
/// esegue, e se quel processo esegue ancora lui.
Ds4BinaryInfo _binary({bool running = false, bool replaced = false}) =>
    Ds4BinaryInfo(
      path: '/home/tester/ai/ds4/ds4-server',
      exists: true,
      sizeBytes: 9345008,
      modified: DateTime(2026, 7, 13, 2, 38),
      running: running,
      runningReplaced: replaced,
    );

/// Una coda di `ds4ctl log` con due guasti veri e un client andato via, che
/// non è un guasto del server.
const _logWithErrors =
    'srv  load_model: loading model\n'
    'ROCm model arena alloc failed for stream_span: out of memory\n'
    'srv  client stream write failed: broken pipe\n'
    'srv  refusing request: model not loaded\n';

/// La riga in una colonna di card, fra due card: dove la metterebbe una
/// scheda. [live] è la spia del motore scelto; con [probe], la spia vera,
/// che si ri-sonda da sé ogni 3 s con quella sonda.
///
/// [showProblems] come la scheda Motore: la riga dice anche [binary] (il
/// binario di ds4) e gli errori in [ds4Log] (quello che stampa `ds4ctl
/// log`); [runner] è lo script, per contare le letture del log.
Future<ProviderContainer> _pump(
  WidgetTester tester, {
  required String preset,
  bool ds4Script = false,
  bool qwenScript = false,
  Future<BackendLiveStatus> Function()? live,
  Future<bool> Function(String url)? probe,
  EdgeInsetsGeometry padding = const EdgeInsets.only(top: 16),
  bool showProblems = false,
  Ds4BinaryInfo? binary,
  _FakeRunner? runner,
}) async {
  tester.view.physicalSize = const Size(900, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        extendedSettingsProvider.overrideWith(
          (ref) => _Seed(ExtendedAppSettings(aiBackendPreset: preset)),
        ),
        // Nessun ds4ctl, binario o log veri: la pagina che la riga apre
        // li leggerebbe da questa macchina. Lo script c'è o non c'è per il
        // servizio, la sola fonte: la riga lo legge da lì
        // (ds4ControlAvailableProvider).
        ds4ControlServiceProvider.overrideWithValue(
          Ds4ControlService(
            runner: runner ?? _FakeRunner(),
            home: '/home/tester',
            isLinux: true,
            pathExists: (p) => ds4Script && p.endsWith('/ds4ctl'),
          ),
        ),
        ds4BinaryInfoProvider.overrideWithValue(binary ?? _binary()),
        localServerControlProvider.overrideWithValue(
          LocalServerControl(
            runner: _FakeRunner(),
            home: '/home/tester',
            isLinux: true,
            pathExists: (p) => qwenScript && p.endsWith('/qwenctl'),
          ),
        ),
        if (probe != null) ...[
          backendLiveProbeProvider.overrideWithValue(probe),
          backendLiveRefreshProvider.overrideWithValue(
            const Duration(seconds: 3),
          ),
        ] else
          backendLiveStatusProvider.overrideWith(
            (ref) => (live ?? () async => BackendLiveStatus.online)(),
          ),
        // The page the row opens: its log's pill reads the engines' probe,
        // every engine up, and no server is asked.
        enginesLiveProvider.overrideWith(
          (ref) async =>
              EngineLive(up: {for (final e in LocalAiBackend.values) e: true}),
        ),
      ],
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SettingsCard(
                key: ValueKey('above'),
                child: Text('la card di sopra'),
              ),
              EngineLogLinkRow(padding: padding, showProblems: showProblems),
              const SettingsCard(
                key: ValueKey('below'),
                child: Text('la card di sotto'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return ProviderScope.containerOf(tester.element(find.byType(Column).first));
}

/// Lo spazio fra la card di sopra e quella di sotto.
double _gap(WidgetTester tester) =>
    tester.getTopLeft(find.byKey(const ValueKey('below'))).dy -
    tester.getBottomLeft(find.byKey(const ValueKey('above'))).dy;

void main() {
  group('c\'è con DS4 o Qwen e il loro script', () {
    testWidgets('DS4 con ds4ctl: titolo, icona, cosa apre e com\'è il motore', (
      tester,
    ) async {
      await _pump(tester, preset: 'ds4', ds4Script: true);

      expect(_row, findsOneWidget);
      final row = tester.widget<SettingsLinkRow>(_row);
      expect(row.title, 'Registro del motore');
      expect(row.icon, AppIcons.terminal);
      expect(row.subtitle, contains('ds4'));
      expect(row.summary, 'DS4 acceso');
      // Una card sua, senza rientro: l'onda arriva al bordo.
      final card = tester.widget<SettingsCard>(
        find.ancestor(of: _row, matching: find.byType(SettingsCard)),
      );
      expect(card.padding, EdgeInsets.zero);
      expect(card.clipBehavior, Clip.antiAlias);
    });

    testWidgets('Qwen con qwenctl: dice Qwen', (tester) async {
      await _pump(tester, preset: 'llamacpp', qwenScript: true);

      final row = tester.widget<SettingsLinkRow>(_row);
      expect(row.subtitle, contains('Qwen'));
      expect(row.summary, 'Qwen acceso');
    });

    testWidgets('lo spazio sopra la riga c\'è solo con la riga', (
      tester,
    ) async {
      await _pump(tester, preset: 'ds4', ds4Script: true);
      final rowHeight = tester.getSize(find.byType(EngineLogLinkRow)).height;
      expect(rowHeight, greaterThan(16));
      expect(_gap(tester), moreOrLessEquals(rowHeight));
      // Lo stacco sta fra le due card, non dentro quella della riga.
      final card = find.ancestor(of: _row, matching: find.byType(SettingsCard));
      expect(
        tester.getTopLeft(card).dy -
            tester.getBottomLeft(find.byKey(const ValueKey('above'))).dy,
        moreOrLessEquals(16),
      );
    });
  });

  // Ollama è un demone e Personalizzato un indirizzo: non lasciano un log
  // che l'app sappia leggere. E senza lo script nemmeno DS4 e Qwen.
  group('non c\'è, e non lascia spazio', () {
    for (final (what, preset, ds4, qwen) in [
      ('Ollama, anche con gli script', 'ollama', true, true),
      ('Personalizzato, anche con gli script', 'custom', true, true),
      ('DS4 senza ds4ctl', 'ds4', false, true),
      ('Qwen senza qwenctl', 'llamacpp', true, false),
    ]) {
      testWidgets(what, (tester) async {
        await _pump(tester, preset: preset, ds4Script: ds4, qwenScript: qwen);

        expect(_row, findsNothing);
        expect(find.text('Registro del motore'), findsNothing);
        expect(tester.getSize(find.byType(EngineLogLinkRow)).height, 0);
        // Il rientro chiesto vale solo per la riga: niente buco al suo
        // posto.
        expect(_gap(tester), 0);
      });
    }
  });

  testWidgets('si mostra e sparisce col motore scelto', (tester) async {
    final container = await _pump(
      tester,
      preset: 'ollama',
      ds4Script: true,
      qwenScript: true,
    );
    expect(_row, findsNothing);

    Future<void> choose(String preset) async {
      final settings = container.read(extendedSettingsProvider);
      await container
          .read(extendedSettingsProvider.notifier)
          .setSettings(settings.copyWith(aiBackendPreset: preset));
      await tester.pump();
      await tester.pump();
    }

    await choose('ds4');
    expect(tester.widget<SettingsLinkRow>(_row).summary, 'DS4 acceso');
    await choose('llamacpp');
    expect(tester.widget<SettingsLinkRow>(_row).summary, 'Qwen acceso');
    await choose('custom');
    expect(_row, findsNothing);
  });

  group('a destra, com\'è il motore adesso', () {
    testWidgets('spento', (tester) async {
      await _pump(
        tester,
        preset: 'ds4',
        ds4Script: true,
        live: () async => BackendLiveStatus.offline,
      );
      expect(tester.widget<SettingsLinkRow>(_row).summary, 'DS4 spento');
    });

    testWidgets('mentre la sonda chiede', (tester) async {
      final probe = Completer<BackendLiveStatus>();
      await _pump(
        tester,
        preset: 'llamacpp',
        qwenScript: true,
        live: () => probe.future,
      );
      expect(tester.widget<SettingsLinkRow>(_row).summary, 'Controllo…');

      probe.complete(BackendLiveStatus.online);
      await tester.pump();
      await tester.pump();
      expect(tester.widget<SettingsLinkRow>(_row).summary, 'Qwen acceso');
    });

    testWidgets('una sonda fallita è «spento», come nella testata', (
      tester,
    ) async {
      await _pump(
        tester,
        preset: 'ds4',
        ds4Script: true,
        live: () async => throw const _ProbeFailed(),
      );
      expect(tester.widget<SettingsLinkRow>(_row).summary, 'DS4 spento');
    });

    // In Sistema la riga sta senza la testata del motore, che era la sola a
    // ripetere la sonda: la riga restava «DS4 acceso» col server fermo da un
    // pezzo, e così la pillola della pagina aperta da lì.
    testWidgets('da sola, senza la testata del motore, segue il motore che '
        'si ferma e riparte', (tester) async {
      var up = true;
      await _pump(
        tester,
        preset: 'ds4',
        ds4Script: true,
        probe: (_) async => up,
      );
      await tester.pump();
      expect(tester.widget<SettingsLinkRow>(_row).summary, 'DS4 acceso');

      up = false;
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(tester.widget<SettingsLinkRow>(_row).summary, 'DS4 spento');

      up = true;
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(tester.widget<SettingsLinkRow>(_row).summary, 'DS4 acceso');
    });
  });

  // La card «Binario ds4» stava sempre aperta sotto il motore: il binario
  // sostituito col server acceso e l'«out of memory» in fondo al log li
  // vedeva anche chi non sapeva di doverli cercare. Ora sono nella pagina,
  // e la riga della scheda Motore li dice senza aprirla.
  group('con showProblems, cosa non va in DS4', () {
    testWidgets('il binario sostituito: l\'avviso ambra sotto la riga, e la '
        'riga apre ancora la pagina', (tester) async {
      await _pump(
        tester,
        preset: 'ds4',
        ds4Script: true,
        showProblems: true,
        binary: _binary(running: true, replaced: true),
      );

      expect(_replaced, findsOneWidget);
      expect(
        find.descendant(
          of: _replaced,
          matching: find.text(_binary(running: true, replaced: true).warning!),
        ),
        findsOneWidget,
      );
      // Nella card della riga, sotto la riga, allineato al suo titolo.
      expect(
        find.ancestor(of: _replaced, matching: find.byType(SettingsCard)),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(_replaced).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(_row).dy),
      );
      expect(
        tester
            .getTopLeft(
              find.descendant(
                of: _replaced,
                matching: find.byType(SettingsWarning),
              ),
            )
            .dx,
        tester
            .getTopLeft(
              find.descendant(
                of: _row,
                matching: find.text('Registro del motore'),
              ),
            )
            .dx,
      );

      await tester.tap(_row);
      await tester.pumpAndSettle();
      expect(find.byType(EngineLogPage), findsOneWidget);
    });

    testWidgets('il binario che gira ed è quello sul disco non dice niente', (
      tester,
    ) async {
      await _pump(
        tester,
        preset: 'ds4',
        ds4Script: true,
        showProblems: true,
        binary: _binary(running: true),
      );

      expect(_replaced, findsNothing);
      expect(tester.widget<SettingsLinkRow>(_row).summary, 'DS4 acceso');
    });

    testWidgets('gli errori nella coda del log: accanto allo stato, contati '
        'come la pagina li elenca', (tester) async {
      final runner = _FakeRunner(log: _logWithErrors);
      await _pump(
        tester,
        preset: 'ds4',
        ds4Script: true,
        showProblems: true,
        runner: runner,
      );
      await tester.pump();

      expect(
        tester.widget<SettingsLinkRow>(_row).summary,
        'DS4 acceso · 2 errori nel log',
      );
      // Il log si legge una volta, all'apertura della riga.
      expect(runner.logReads, 1);
      await tester.pump(const Duration(seconds: 10));
      expect(runner.logReads, 1);
    });

    // Qwen non ha il binario né la card degli errori di ds4: la riga resta
    // quella di sempre.
    testWidgets('con Qwen niente binario né log letti', (tester) async {
      final runner = _FakeRunner(log: _logWithErrors);
      await _pump(
        tester,
        preset: 'llamacpp',
        ds4Script: true,
        qwenScript: true,
        showProblems: true,
        binary: _binary(running: true, replaced: true),
        runner: runner,
      );
      await tester.pump();

      expect(tester.widget<SettingsLinkRow>(_row).summary, 'Qwen acceso');
      expect(_replaced, findsNothing);
      expect(runner.logReads, 0);
    });

    // Senza showProblems (Sistema → DIAGNOSTICA) la riga dice solo com'è il
    // motore: nessun log letto da lì.
    testWidgets('senza showProblems, solo lo stato', (tester) async {
      final runner = _FakeRunner(log: _logWithErrors);
      await _pump(
        tester,
        preset: 'ds4',
        ds4Script: true,
        binary: _binary(running: true, replaced: true),
        runner: runner,
      );
      await tester.pump();

      expect(tester.widget<SettingsLinkRow>(_row).summary, 'DS4 acceso');
      expect(_replaced, findsNothing);
      expect(runner.logReads, 0);
    });

    // Il provider del binario non si butta via da solo: senza rileggerlo a
    // ogni apertura la riga avrebbe ridetto il binario della prima volta,
    // anche dopo una ricompilazione col server acceso.
    testWidgets('il binario si rilegge a ogni apertura della riga', (
      tester,
    ) async {
      var exe = '/home/tester/ai/ds4/ds4-server';
      final shown = ValueNotifier(true);
      addTearDown(shown.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            extendedSettingsProvider.overrideWith(
              (ref) => _Seed(const ExtendedAppSettings(aiBackendPreset: 'ds4')),
            ),
            ds4ControlServiceProvider.overrideWithValue(
              Ds4ControlService(
                runner: _FakeRunner(),
                home: '/home/tester',
                isLinux: true,
                pathExists: (p) => p.endsWith('/ds4ctl'),
              ),
            ),
            ds4BinaryReaderProvider.overrideWithValue(
              Ds4BinaryReader(
                binaryPath: '/home/tester/ai/ds4/ds4-server',
                stat: (_) => null,
                runningExePaths: () => [exe],
              ),
            ),
            backendLiveStatusProvider.overrideWith(
              (ref) async => BackendLiveStatus.online,
            ),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: ValueListenableBuilder<bool>(
                valueListenable: shown,
                builder: (context, show, _) => show
                    ? const EngineLogLinkRow(showProblems: true)
                    : const SizedBox(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(_row, findsOneWidget);
      expect(_replaced, findsNothing);

      // Si cambia scheda; intanto una build sovrascrive il binario.
      shown.value = false;
      await tester.pump();
      exe = '/home/tester/ai/ds4/ds4-server (deleted)';
      shown.value = true;
      await tester.pump();

      expect(_replaced, findsOneWidget);
    });
  });

  group('engineLogSummary', () {
    const online = AsyncData(BackendLiveStatus.online);
    test('acceso, spento, controllo', () {
      expect(engineLogSummary(LocalAiBackend.ds4, online), 'DS4 acceso');
      expect(
        engineLogSummary(
          LocalAiBackend.llamacpp,
          const AsyncData(BackendLiveStatus.offline),
        ),
        'Qwen spento',
      );
      expect(
        engineLogSummary(LocalAiBackend.ds4, const AsyncLoading()),
        'Controllo…',
      );
      expect(
        engineLogSummary(
          LocalAiBackend.ds4,
          AsyncError(Exception('no'), StackTrace.empty),
        ),
        'DS4 spento',
      );
    });

    test('gli errori nel log dopo lo stato, quanti la pagina ne elenca', () {
      expect(
        engineLogSummary(LocalAiBackend.ds4, online, logErrors: 1),
        'DS4 acceso · 1 errore nel log',
      );
      expect(
        engineLogSummary(
          LocalAiBackend.ds4,
          const AsyncData(BackendLiveStatus.offline),
          logErrors: 3,
        ),
        'DS4 spento · 3 errori nel log',
      );
      expect(
        engineLogSummary(LocalAiBackend.ds4, online, logErrors: 0),
        'DS4 acceso',
      );
    });

    // Il rinfresco ogni tre secondi della testata tiene il valore di prima;
    // una sonda nuova, dopo un cambio di motore, no: era di un altro motore.
    test('il rinfresco tiene il valore, una sonda nuova dice «Controllo…»', () {
      expect(
        engineLogSummary(
          LocalAiBackend.ds4,
          const AsyncLoading<BackendLiveStatus>().copyWithPrevious(online),
        ),
        'DS4 acceso',
      );
      expect(
        engineLogSummary(
          LocalAiBackend.llamacpp,
          const AsyncLoading<BackendLiveStatus>().copyWithPrevious(
            online,
            isRefresh: false,
          ),
        ),
        'Controllo…',
      );
    });
  });

  group('apre la pagina del registro', () {
    testWidgets('con un tocco, ed Esc torna dov\'era', (tester) async {
      await _pump(tester, preset: 'ds4', ds4Script: true);

      await tester.tap(_row);
      await tester.pumpAndSettle();
      expect(find.byType(EngineLogPage), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(EngineLogPage), findsNothing);
      expect(_row, findsOneWidget);
    });

    testWidgets('da tastiera, come un pulsante', (tester) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester, preset: 'llamacpp', qwenScript: true);

      // Un pulsante, col motore nel suo nome.
      final title = find.descendant(
        of: _row,
        matching: find.text('Registro del motore'),
      );
      final node = tester.getSemantics(title);
      expect(node, isSemantics(isButton: true, hasTapAction: true));
      expect(node.getSemanticsData().label, contains('Qwen acceso'));

      Focus.of(
        tester.element(
          find.descendant(of: _row, matching: find.text('Registro del motore')),
        ),
      ).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(EngineLogPage), findsOneWidget);
      semantics.dispose();
    });
  });
}

/// Una sonda che non arriva al server.
class _ProbeFailed implements Exception {
  const _ProbeFailed();
}
