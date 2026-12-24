import 'dart:async';

import 'package:brainiac_plus/core/navigation/navigation_service.dart';
import 'package:brainiac_plus/core/services/gpu_metrics_service.dart';
import 'package:brainiac_plus/core/widgets/app_sidebar.dart';
import 'package:brainiac_plus/core/window/window_chrome.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_view_providers.dart';
import 'package:brainiac_plus/features/automation/services/automation_run_state.dart';
import 'package:brainiac_plus/features/dashboard/controllers/gpu_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/machine_history_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_metrics_provider.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/routes/app_routes.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../features/automation/automation_test_harness.dart';

import '../../support/find_tooltip.dart';

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

class _FixedSettings extends ExtendedSettingsController {
  _FixedSettings() : super(_NullStorage()) {
    state = const ExtendedAppSettings(aiBackendPreset: 'llamacpp');
  }
}

/// Conta le rotte vive, per distinguere «il foglio si è chiuso» da «il
/// foglio è ancora lì sotto».
class _RouteSpy extends NavigatorObserver {
  final List<Route<dynamic>> live = [];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      live.add(route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      live.remove(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      live.remove(route);
}

void main() {
  late _RouteSpy spy;
  late ShellHandle shell;
  final shellCalls = <String>[];

  setUp(() {
    spy = _RouteSpy();
    shellCalls.clear();
    shell = ShellHandle(
      selectTab: (t, {settingsTab}) => shellCalls.add('tab:$t'),
      goHome: () => shellCalls.add('home'),
      route: () => null,
    );
    NavigationService().attachShell(shell);
  });
  tearDown(() => NavigationService().detachShell(shell));

  /// Una pagina con un bottone che apre la sidebar, come la aprirebbe
  /// l'hamburger. Le rotte di destinazione sono segnaposto: qui conta che
  /// la navigazione parta e che il foglio esca di scena, non cosa c'è
  /// dall'altra parte.
  Future<void> pumpHost(
    WidgetTester tester, {
    bool pushedPage = false,
    Size size = const Size(1000, 900),
    double textScale = 1.0,
    SystemMetrics? metrics,
    GpuMetrics? gpu,
    MachineHistory history = const MachineHistory(),
  }) async {
    // Una finestra desktop vera: a 800x600 (il default del tester) la
    // sidebar scorre, che è corretto ma rende ogni find una prova sullo
    // scorrimento invece che sul contenuto. Il caso corto ha un test suo.
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          extendedSettingsProvider.overrideWith((ref) => _FixedSettings()),
          backendStatusProvider.overrideWith(
            (ref) async => (primary: true, fallback: null),
          ),
          // I valori della macchina accanto alle righe: fissi, e nessuna
          // lettura vera di /proc o sysfs dentro un widget test.
          systemMetricsProvider.overrideWith(
            (ref) => SystemMetricsNotifier.withoutPolling(
              metrics ?? SystemMetrics.initial(),
            ),
          ),
          gpuMetricsProvider.overrideWith(
            (ref) => GpuMetricsNotifier.withoutPolling(
              GpuMetricsService(drmRoot: '/nonexistent-drm'),
              initial: gpu,
            ),
          ),
          machineHistoryProvider.overrideWith(
            (ref) => MachineHistoryNotifier(history),
          ),
        ],
        child: MaterialApp(
          builder: (context, child) => MediaQuery.withClampedTextScaling(
            minScaleFactor: textScale,
            maxScaleFactor: textScale,
            child: child!,
          ),
          navigatorObservers: [spy],
          routes: {
            AppRoutes.packages: (_) => const Scaffold(body: Text('pacchetti')),
            AppRoutes.cpuDetail: (_) => const Scaffold(body: Text('cpu')),
            AppRoutes.workspace3d: (_) =>
                const Scaffold(body: Text('stanza 3d')),
          },
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showAppSidebar(context),
                child: const Text('apri'),
              ),
            ),
          ),
        ),
      ),
    );
    if (pushedPage) {
      // Una pagina spinta sopra il guscio: il caso in cui il Drawer del
      // guscio sarebbe stato un no-op silenzioso.
      await tester.tap(find.text('apri'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pacchetti'));
      await tester.pumpAndSettle();
      expect(find.text('pacchetti'), findsOneWidget);
    }
  }

  Future<void> open(WidgetTester tester) async {
    await tester.tap(find.text('apri'));
    await tester.pumpAndSettle();
  }

  testWidgets('tre gruppi con un nome scritto accanto a ogni riga: la '
      'sidebar si legge, non si indovina da un glifo', (tester) async {
    await pumpHost(tester);
    await open(tester);

    expect(find.text('DESTINAZIONI'), findsOneWidget);
    expect(find.text('MACCHINA'), findsOneWidget);
    expect(find.text('FUNZIONI'), findsOneWidget);
    expect(find.text('Grafo della conoscenza'), findsOneWidget);
    expect(find.text('Storico esecuzioni'), findsOneWidget);
    // Registrata nelle rotte e senza una sola porta nell'interfaccia
    // prima di questa riga.
    expect(find.text('Pacchetti'), findsOneWidget);
    // Stava sepolta in una scheda delle impostazioni.
    expect(find.text('Connessioni'), findsOneWidget);
    // Il piede della vecchia sidebar della chat, dove viveva nascosto
    // sotto i 900px: oggi una porta per ogni scheda delle impostazioni
    // («Impostazioni» apriva Generali, che oggi è Sistema).
    for (final label in [
      'Agente',
      'Strumenti',
      'Voce',
      'Telefoni',
      'Sistema',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    // Tagliate perché doppioni, non per far spazio a caso: il marchio
    // porta alla plancia da ogni intestazione, e il chip degli agenti
    // sta sempre nella riga alta e mostra pure quanti ne girano.
    expect(find.text('Plancia'), findsNothing);
    expect(find.text('Agenti in background'), findsNothing);
    // Onesta solo da quando le scorciatoie valgono su tutta la shell.
    expect(find.text('Scorciatoie da tastiera'), findsOneWidget);
  });

  testWidgets('i quattro dettagli di sistema hanno una porta: sotto i '
      '760px la riga alta non mostrava i vitali, e con essi non c\'era '
      'nessun modo di arrivarci', (tester) async {
    await pumpHost(tester);
    await open(tester);

    expect(find.text('Processore'), findsOneWidget);
    expect(find.text('Memoria'), findsOneWidget);
    expect(find.text('Scheda grafica'), findsOneWidget);
    expect(find.text('Disco'), findsOneWidget);

    await tester.tap(find.text('Processore'));
    await tester.pumpAndSettle();
    expect(find.text('cpu'), findsOneWidget);
  });

  testWidgets('MACCHINA dice già com\'è messa la macchina: il numero '
      'accanto a ogni riga, e «—» per la GPU che non espone il carico, '
      'mai uno zero inventato', (tester) async {
    await pumpHost(
      tester,
      metrics: SystemMetrics(
        cpuUsage: 37,
        memoryUsage: 92,
        diskUsage: 63,
        totalMemoryMB: 1000,
        usedMemoryMB: 920,
        freeMemoryMB: 80,
        totalDiskGB: 0,
        usedDiskGB: 0,
        freeDiskGB: 0,
        lastUpdate: DateTime(2026),
      ),
      gpu: const GpuMetrics(cardId: 'card1'),
      history: const MachineHistory(cpu: [20, 30, 37], ram: [90, 91, 92]),
    );
    await open(tester);

    expect(find.text('37%'), findsOneWidget);
    expect(find.text('92%'), findsOneWidget);
    expect(find.text('63%'), findsOneWidget);
    expect(find.text('—'), findsOneWidget);
    // Sopra il 90 la memoria si colora: avvisa prima del numero.
    final ram = tester.widget<Text>(find.text('92%'));
    expect(ram.style?.color, HudTheme.danger);
    // E a voce, non solo a colore.
    expect(
      find.bySemanticsLabel(RegExp('in uso 92 per cento')),
      findsOneWidget,
    );
  });

  testWidgets('prima della prima lettura i numeri sono «—», non 0%', (
    tester,
  ) async {
    await pumpHost(tester);
    await open(tester);

    expect(find.text('0%'), findsNothing);
    expect(find.text('—'), findsNWidgets(4));
  });

  testWidgets('una FUNZIONE: il foglio si chiude e quello che apre resta — '
      'se restasse aperta, la sidebar coprirebbe ciò che hai chiesto', (
    tester,
  ) async {
    await pumpHost(tester);
    await open(tester);

    await tester.tap(find.text('Cartelle dei progetti'));
    await tester.pumpAndSettle();

    // La sidebar non è più lì, il foglio sì. Il titolo del foglio è
    // proprio «Cartelle dei progetti», quindi la sidebar si riconosce
    // dalle sue etichette di gruppo, non dalla riga che l'ha aperto.
    expect(find.text('DESTINAZIONI'), findsNothing);
    expect(find.text('FUNZIONI'), findsNothing);
    expect(find.byType(BottomSheet), findsOneWidget);
  });

  testWidgets('una DESTINAZIONE: la pagina è sopra il guscio e il foglio '
      'NON è più nello stack — altrimenti «Indietro» riporterebbe nella '
      'sidebar invece che indietro', (tester) async {
    await pumpHost(tester);
    await open(tester);

    final before = spy.live.length;
    await tester.tap(find.text('Pacchetti'));
    await tester.pumpAndSettle();

    expect(find.text('pacchetti'), findsOneWidget);
    // Una rotta è entrata, una è uscita: il totale non cresce.
    expect(spy.live.length, before);
  });

  testWidgets('«Workspace V.3D» fra le destinazioni apre la stanza 3D, '
      'accanto alla plancia e non al suo posto', (tester) async {
    await pumpHost(tester);
    await open(tester);

    final row = find.byKey(const ValueKey('workspace3d.sidebar.row'));
    expect(row, findsOneWidget);
    expect(find.text('Workspace V.3D'), findsOneWidget);
    // Il nome non dice cosa c'è dentro: lo dice il suggerimento, e la riga
    // resta alta come le altre.
    expect(
      findTooltip('La stanza 3D e l\'ufficio degli agenti'),
      findsOneWidget,
    );
    final graph = find.ancestor(
      of: find.text('Grafo della conoscenza'),
      matching: find.byType(InkWell),
    );
    expect(
      tester.getSize(find.descendant(of: row, matching: find.byType(InkWell))),
      tester.getSize(graph),
    );

    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.text('stanza 3d'), findsOneWidget);
    expect(find.text('DESTINAZIONI'), findsNothing);
  });

  testWidgets('Esc chiude il foglio', (tester) async {
    await pumpHost(tester);
    await open(tester);
    expect(find.text('DESTINAZIONI'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.text('DESTINAZIONI'), findsNothing);
    expect(find.text('apri'), findsOneWidget);
  });

  testWidgets('aperta sopra una pagina spinta: si apre davvero (un Drawer '
      'del guscio qui non farebbe nulla, in silenzio)', (tester) async {
    await pumpHost(tester, pushedPage: true);

    // L'hamburger della pagina spinta vive in PageNavCluster; qui si
    // chiama l'apritore direttamente, che è ciò che quel bottone fa.
    final context = tester.element(find.text('pacchetti'));
    // Il foglio risponde quando si chiude: qui resta aperto.
    unawaited(showAppSidebar(context));
    await tester.pumpAndSettle();

    expect(find.text('DESTINAZIONI'), findsOneWidget);
    // La pagina è ancora sotto: il foglio copre, non sostituisce.
    expect(find.text('pacchetti'), findsOneWidget);
  });

  testWidgets('«Sistema» da una pagina spinta chiede al guscio di '
      'cambiare scheda, e non lascia il foglio nello stack', (tester) async {
    await pumpHost(tester, pushedPage: true);
    unawaited(showAppSidebar(tester.element(find.text('pacchetti'))));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Sistema'));
    await tester.pumpAndSettle();

    expect(shellCalls, contains('tab:${NavigationService.tabSettings}'));
    expect(find.text('DESTINAZIONI'), findsNothing);
  });

  testWidgets('finestra bassa: il piede resta in vista invece di finire '
      'sotto la piega — il pallino di salute del backend e\u0300 lo stato '
      'che vuoi sempre sotto gli occhi', (tester) async {
    await pumpHost(tester, size: const Size(1000, 520));
    await open(tester);

    // La lista scorre...
    final position = tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byType(AppSidebar),
            matching: find.byType(Scrollable),
          ),
        )
        .position;
    expect(position.maxScrollExtent, greaterThan(0));
    expect(find.text('DESTINAZIONI'), findsOneWidget);
    // ...il piede no: e\u0300 fuori dalla lista.
    expect(find.text('Voce'), findsOneWidget);
    expect(find.text('Sistema'), findsOneWidget);
  });

  testWidgets(
    'entra tutta in una finestra vera, senza scorrere: la barra '
    'del titolo e\u0300 disegnata dall\'app e il sistema puo\u0300 ingrandire '
    'i caratteri, quindi di una finestra da 819 restano ~722 px',
    (tester) async {
      // 722 e\u0300 il fondo dell'intervallo misurato sull'app vera (722-763)
      // per una finestra da 819: la header bar GTK e\u0300 client-side, quindi
      // sta DENTRO quei pixel.
      await pumpHost(tester, size: const Size(1000, 722));
      await open(tester);

      final position = tester
          .state<ScrollableState>(
            find.descendant(
              of: find.byType(AppSidebar),
              matching: find.byType(Scrollable),
            ),
          )
          .position;

      expect(
        position.maxScrollExtent,
        0.0,
        reason:
            'la lista deborda di ${position.maxScrollExtent} px: le ultime '
            'righe di FUNZIONI tornerebbero sotto la piega, dove per '
            'l\'utente non esistono',
      );
      // E le due che prima sparivano si vedono davvero.
      expect(find.text('Cartelle dei progetti'), findsOneWidget);
      expect(find.text('Scorciatoie da tastiera'), findsOneWidget);
    },
  );

  testWidgets('regge anche i caratteri ingranditi di sistema (1.15), che '
      'e\u0300 quello che faceva perdere due righe', (tester) async {
    await pumpHost(tester, size: const Size(1000, 722), textScale: 1.15);
    await open(tester);

    // Trovarla non basta: per find.text una riga tagliata a metà dalla
    // piega è ancora «in scena». Misurato: con una riga in più la lista
    // debordava di 22 px e il solo find passava lo stesso.
    final position = tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byType(AppSidebar),
            matching: find.byType(Scrollable),
          ),
        )
        .position;
    expect(
      position.maxScrollExtent,
      0.0,
      reason: 'a 1.15 la lista deborda di ${position.maxScrollExtent} px',
    );
    expect(find.text('Scorciatoie da tastiera'), findsOneWidget);
  });

  // La riga «Automazioni» (spec automazioni 2026-11-03 §7): c'è solo con
  // l'area accesa, e dice lo stato accanto al nome. Le due strade si
  // provano passando `tabEnabled`, qualunque cosa dica il flag.
  group('Automazioni', () {
    /// Martedì 3 novembre 2026, 07:00, come il banco delle automazioni.
    final now = DateTime(2026, 11, 3, 7);

    List<Override> quiet() => [
      extendedSettingsProvider.overrideWith((ref) => _FixedSettings()),
      backendStatusProvider.overrideWith(
        (ref) async => (primary: true, fallback: null),
      ),
      systemMetricsProvider.overrideWith(
        (ref) => SystemMetricsNotifier.withoutPolling(SystemMetrics.initial()),
      ),
      gpuMetricsProvider.overrideWith(
        (ref) => GpuMetricsNotifier.withoutPolling(
          GpuMetricsService(drmRoot: '/nonexistent-drm'),
        ),
      ),
      machineHistoryProvider.overrideWith((ref) => MachineHistoryNotifier()),
    ];

    /// Il riassunto [summary] alle 07:00, senza database.
    List<Override> summaryOf(AutomationsSummary summary) => [
      automationsSummaryProvider.overrideWithValue(summary),
      automationClockProvider.overrideWith(
        (ref) => AutomationClock(now: () => now, ticking: false),
      ),
    ];

    /// La sidebar da sola, larga [width] come il foglio vero (300).
    Future<void> pumpSidebar(
      WidgetTester tester, {
      required bool on,
      List<Override> overrides = const [],
      Widget Function(Widget child)? scope,
      double width = 300,
      Size window = const Size(1000, 900),
      double textScale = 1.0,
    }) async {
      tester.view.physicalSize = window;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final app = MaterialApp(
        builder: (context, child) => MediaQuery.withClampedTextScaling(
          minScaleFactor: textScale,
          maxScaleFactor: textScale,
          child: child!,
        ),
        home: Scaffold(
          body: Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: width,
              height: double.infinity,
              child: Material(
                color: HudTheme.panel,
                child: SafeArea(child: AppSidebar(tabEnabled: (_) => on)),
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(
        scope?.call(app) ??
            ProviderScope(overrides: [...quiet(), ...overrides], child: app),
      );
      await tester.pumpAndSettle();
    }

    Finder readout() => find.byKey(const ValueKey('auto.sidebar.readout'));

    testWidgets('accesa: la prima delle destinazioni, con quante sono attive '
        'e quando parte la prossima, lette dalle automazioni vere', (
      tester,
    ) async {
      final bench = await AutomationTestBench.open();
      addTearDown(bench.close);
      await bench.seed([
        automation('a1'),
        automation('a2', name: 'Guardia del disco', cron: '0 20 * * *'),
      ]);
      await pumpSidebar(
        tester,
        on: true,
        scope: (child) => bench.scope(extra: quiet(), child: child),
      );

      expect(find.text('Automazioni'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Automazioni')).dy,
        lessThan(tester.getTopLeft(find.text('Grafo della conoscenza')).dy),
      );
      expect(
        tester.getTopLeft(find.text('Automazioni')).dy,
        greaterThan(tester.getTopLeft(find.text('DESTINAZIONI')).dy),
      );
      // A voce dice tutto, qualunque variante ci stia sulla riga.
      expect(
        find.bySemanticsLabel(
          RegExp(
            'Automazioni.*2 attive, prossima oggi alle 08:00',
            dotAll: true,
          ),
        ),
        findsOneWidget,
      );
      expect(tester.widget<Text>(readout()).data, endsWith('08:00'));
      expect(find.byKey(const ValueKey('auto.sidebar.dot')), findsNothing);
    });

    testWidgets('la lettura si accorcia per stare sulla riga, il nome no', (
      tester,
    ) async {
      final summary = AutomationsSummary(
        active: 2,
        nextRun: DateTime(2026, 11, 3, 8),
        needsFix: 0,
      );
      await pumpSidebar(
        tester,
        on: true,
        width: 900,
        overrides: summaryOf(summary),
      );
      expect(tester.widget<Text>(readout()).data, '2 attive · prossima 08:00');

      await pumpSidebar(tester, on: true, overrides: summaryOf(summary));
      expect([
        '2 attive · prossima 08:00',
        '2 attive · 08:00',
        '08:00',
      ], contains(tester.widget<Text>(readout()).data));
      // Il nome resta intero: è la lettura che cede.
      final name = tester.renderObject<RenderParagraph>(
        find.text('Automazioni'),
      );
      expect(name.didExceedMaxLines, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('da sistemare: il pallino rosso, sempre con la parola', (
      tester,
    ) async {
      await pumpSidebar(
        tester,
        on: true,
        overrides: summaryOf(
          AutomationsSummary(
            active: 2,
            nextRun: DateTime(2026, 11, 3, 8),
            needsFix: 1,
          ),
        ),
      );

      // Sulla riga, la più lunga che ci sta: sempre la parola, e l'ora
      // della prossima se entra.
      expect(tester.widget<Text>(readout()).data, startsWith('1 da sistemare'));
      final dot = tester.widget<Container>(
        find.byKey(const ValueKey('auto.sidebar.dot')),
      );
      expect((dot.decoration! as BoxDecoration).color, HudTheme.danger);
      // A voce non c'è larghezza che tenga: tutta la storia.
      expect(
        find.bySemanticsLabel(
          RegExp(
            'Automazioni.*1 da sistemare; 2 attive, prossima oggi alle 08:00',
            dotAll: true,
          ),
        ),
        findsOneWidget,
      );
      // La parola è bianca: il tono sta sul pallino.
      final color = tester.widget<Text>(readout()).style!.color!;
      expect((color.r, color.g, color.b), (1.0, 1.0, 1.0));

      // Con lo spazio, tutto anche sulla riga.
      await pumpSidebar(
        tester,
        on: true,
        width: 900,
        overrides: summaryOf(
          AutomationsSummary(
            active: 2,
            nextRun: DateTime(2026, 11, 3, 8),
            needsFix: 1,
          ),
        ),
      );
      expect(
        tester.widget<Text>(readout()).data,
        '1 da sistemare · 2 attive · 08:00',
      );
    });

    testWidgets('ferme da un blocco globale: pallino ambra e «ferme», non '
        '«attive»', (tester) async {
      await pumpSidebar(
        tester,
        on: true,
        overrides: summaryOf(
          const AutomationsSummary(active: 2, nextRun: null, needsFix: 0),
        ),
      );

      expect(tester.widget<Text>(readout()).data, '2 ferme');
      final dot = tester.widget<Container>(
        find.byKey(const ValueKey('auto.sidebar.dot')),
      );
      expect((dot.decoration! as BoxDecoration).color, HudTheme.amber);
    });

    testWidgets('niente da dire: solo il nome', (tester) async {
      await pumpSidebar(
        tester,
        on: true,
        overrides: summaryOf(
          const AutomationsSummary(active: 0, nextRun: null, needsFix: 0),
        ),
      );

      expect(find.text('Automazioni'), findsOneWidget);
      expect(readout(), findsNothing);
    });

    testWidgets('spenta: la riga non c\'è, e niente delle automazioni si '
        'legge', (tester) async {
      await pumpSidebar(
        tester,
        on: false,
        overrides: [
          automationsSummaryProvider.overrideWith(
            (ref) => throw StateError('letto con l\'area spenta'),
          ),
        ],
      );

      expect(find.text('Automazioni'), findsNothing);
      expect(find.byKey(const ValueKey('auto.sidebar.row')), findsNothing);
      expect(find.text('Grafo della conoscenza'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('un tocco porta la shell alla scheda delle automazioni', (
      tester,
    ) async {
      await pumpSidebar(
        tester,
        on: true,
        overrides: summaryOf(
          const AutomationsSummary(active: 0, nextRun: null, needsFix: 0),
        ),
      );

      await tester.tap(find.text('Automazioni'));
      await tester.pumpAndSettle();
      expect(shellCalls, ['tab:${NavigationService.tabAutomation}']);
    });

    testWidgets('con la riga in più la lista entra ancora in una finestra '
        'vera, anche a caratteri 1.15', (tester) async {
      for (final scale in [1.0, 1.15]) {
        await pumpSidebar(
          tester,
          on: true,
          window: const Size(1000, 722),
          textScale: scale,
          overrides: summaryOf(
            AutomationsSummary(
              active: 2,
              nextRun: DateTime(2026, 11, 3, 8),
              needsFix: 1,
            ),
          ),
        );
        final position = tester
            .state<ScrollableState>(
              find.descendant(
                of: find.byType(AppSidebar),
                matching: find.byType(Scrollable),
              ),
            )
            .position;
        expect(
          position.maxScrollExtent,
          0.0,
          reason: 'a $scale la lista deborda di ${position.maxScrollExtent} px',
        );
      }
    });
  });

  group('sidebarAutomationsReadout', () {
    final now = DateTime(2026, 11, 3, 7);

    SidebarAutomationsReadout? read(int active, DateTime? next, int fix) =>
        sidebarAutomationsReadout(
          AutomationsSummary(active: active, nextRun: next, needsFix: fix),
          now,
        );

    test('le varianti vanno dalla più lunga alla più corta, l\'ora sempre', () {
      expect(read(1, DateTime(2026, 11, 3, 8), 0)?.variants, [
        '1 attiva · prossima 08:00',
        '1 attiva · 08:00',
        '08:00',
      ]);
      expect(
        read(2, DateTime(2026, 11, 3, 20), 0)?.spoken,
        '2 attive, prossima oggi alle 20:00',
      );
    });

    test('quando, in breve: tra poco, domani, il giorno della settimana, la '
        'data', () {
      expect(
        read(1, DateTime(2026, 11, 3, 7, 25), 0)?.variants.last,
        'tra 25 min',
      );
      expect(
        read(1, DateTime(2026, 11, 4, 8), 0)?.variants.last,
        'domani 08:00',
      );
      // Martedì 3: lunedì 9 è fra sei giorni.
      expect(read(1, DateTime(2026, 11, 9, 9), 0)?.variants.last, 'lun 09:00');
      expect(read(1, DateTime(2026, 11, 20, 9), 0)?.variants.last, '20/11');
    });

    test('la cosa più urgente viene prima: da sistemare, poi ferme, poi '
        'attive', () {
      final stopped = read(1, null, 0)!;
      expect(stopped.variants, ['1 ferma']);
      expect(stopped.tone, HudTheme.amber);

      expect(read(2, DateTime(2026, 11, 3, 8), 0)!.tone, isNull);
      expect(read(0, null, 0), isNull);
    });

    test('da sistemare non nasconde le attive né la prossima: il pallino e '
        'la parola prima, il resto dopo, e a voce tutto', () {
      // Prima diceva solo «2 da sistemare»: con tre attive e la prossima
      // alle 08:00, la riga taceva proprio quando un'ultima esecuzione era
      // andata male.
      final fix = read(3, DateTime(2026, 11, 3, 8), 2)!;
      expect(fix.variants, [
        '2 da sistemare · 3 attive · 08:00',
        '2 da sistemare · 08:00',
        '2 da sistemare',
      ]);
      expect(fix.spoken, '2 da sistemare; 3 attive, prossima oggi alle 08:00');
      expect(fix.tone, HudTheme.danger);

      // Ferme da un blocco globale: lo dice anche qui.
      final stopped = read(2, null, 1)!;
      expect(stopped.variants, ['1 da sistemare · 2 ferme', '1 da sistemare']);
      expect(
        stopped.spoken,
        '1 da sistemare; 2 ferme: le pianificazioni sono bloccate',
      );
      expect(stopped.tone, HudTheme.danger);

      // Solo quelle da sistemare, che però ripartono: quando.
      final onlyFix = read(0, DateTime(2026, 11, 4, 8), 1)!;
      expect(onlyFix.variants, [
        '1 da sistemare · domani 08:00',
        '1 da sistemare',
      ]);
      expect(onlyFix.spoken, '1 da sistemare; prossima domani alle 08:00');

      final alone = read(0, null, 1)!;
      expect(alone.variants, ['1 da sistemare']);
      expect(alone.spoken, '1 da sistemare');
    });
  });

  for (final (platform, gap) in [
    (TargetPlatform.macOS, 24.0),
    (TargetPlatform.linux, 0.0),
  ]) {
    testWidgets('${platform.name}: sopra la prima voce ci sono $gap px per i '
        'pulsanti della finestra', (tester) async {
      final before = WindowChrome.instance;
      WindowChrome.instance = WindowChrome(platform: platform)
        ..state.value = const WindowChromeState(custom: true, maximized: false);
      addTearDown(() => WindowChrome.instance = before);

      await pumpHost(tester);
      await tester.tap(find.text('apri'));
      await tester.pumpAndSettle();

      expect(tester.getTopLeft(find.byType(AppSidebar)).dy, gap);
    });
  }
}
