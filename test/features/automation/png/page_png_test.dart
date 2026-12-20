// Le PNG della pagina «Automazioni» (B1): l'intestazione, il banner, le
// sezioni, e la riga della barra laterale, sui font veri. Si disegnano solo
// con AUTOMATIONS_PNG=<cartella>:
//
//   AUTOMATIONS_PNG=/tmp/png flutter test --no-pub \
//       test/features/automation/png/page_png_test.dart
//
// Come su Linux, la piattaforma vera: lì il tema è compatto (ogni bottone
// di Material 8 px più basso) e senza lo spazio per il dito di Android. Con
// il default dei test le PNG mostravano bottoni più alti di quelli veri.
import 'package:brainiac_plus/core/services/gpu_metrics_service.dart';
import 'package:brainiac_plus/core/widgets/app_sidebar.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/screens/automation_main_screen.dart';
import 'package:brainiac_plus/features/automation/services/automation_gate.dart';
import 'package:brainiac_plus/features/dashboard/controllers/gpu_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/machine_history_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/models/autonomy_level.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../automation_png.dart';
import '../automation_test_harness.dart';

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

class _FixedSettings extends ExtendedSettingsController {
  _FixedSettings(ExtendedAppSettings initial) : super(_NullStorage()) {
    state = initial;
  }
}

/// Una settimana vera: pianificate, una a mano, una in pausa, una senza
/// istruzione e una con l'ultima esecuzione fallita.
final _week = <Automation>[
  automation(
    'a1',
    name: 'Controllo mattutino dei progetti',
    prompt:
        'Controlla i progetti nel workspace e dimmi quali hanno test rossi o '
        'modifiche non committate.',
  ),
  automation(
    'a2',
    name: 'Guardia dello spazio su disco',
    cron: '0 20 * * *',
    prompt: 'Controlla lo spazio libero e dimmi cosa lo occupa.',
  ),
  automation(
    'a3',
    name: 'Riepilogo della settimana',
    cron: '0 18 * * 5',
    prompt: 'Riassumi i commit della settimana, progetto per progetto.',
  ),
  automation(
    'a4',
    name: 'Prova a mano',
    cron: null,
    prompt: 'Rispondi solo con: test automazione ok',
  ),
  automation(
    'a5',
    name: 'Dipendenze da aggiornare',
    cron: '0 9 * * 1',
    active: false,
  ),
  automation('a6', name: 'Promemoria senza istruzione', prompt: null),
];

List<Override> _settings(ExtendedAppSettings settings) => [
  extendedSettingsProvider.overrideWith((ref) => _FixedSettings(settings)),
];

/// La barra laterale ferma: niente letture vere della macchina.
List<Override> _quietMachine() => [
  backendStatusProvider.overrideWith(
    (ref) async => (primary: true, fallback: null),
  ),
  systemMetricsProvider.overrideWith(
    (ref) => SystemMetricsNotifier.withoutPolling(
      SystemMetrics(
        cpuUsage: 12,
        memoryUsage: 41,
        diskUsage: 63,
        totalMemoryMB: 32000,
        usedMemoryMB: 13000,
        freeMemoryMB: 19000,
        totalDiskGB: 0,
        usedDiskGB: 0,
        freeDiskGB: 0,
        lastUpdate: DateTime(2026, 11, 3, 7),
      ),
    ),
  ),
  gpuMetricsProvider.overrideWith(
    (ref) => GpuMetricsNotifier.withoutPolling(
      GpuMetricsService(drmRoot: '/nonexistent-drm'),
    ),
  ),
  machineHistoryProvider.overrideWith(
    (ref) => MachineHistoryNotifier(
      const MachineHistory(cpu: [10, 14, 12, 18, 12], ram: [40, 41, 41]),
    ),
  ),
];

/// Le PNG come le vede l'utente: su Linux.
final _linux = TargetPlatformVariant.only(TargetPlatform.linux);

const _onDemand = AutomationGate(
  featureEnabled: true,
  autonomyAllows: false,
  switchOn: true,
);

void main() {
  late AutomationTestBench bench;

  setUpAll(loadDashboardPngFonts);
  setUp(() async => bench = await AutomationTestBench.open());
  tearDown(() => bench.close());

  for (final size in automationPngSizes) {
    final w = size.width.toInt();

    testWidgets(
      'pagina con una settimana di automazioni a $w',
      (tester) async {
        await bench.seed(
          _week,
          logs: [runLog('a2', hour: 3, error: 'Non è partita.')],
        );
        await drawAutomationPng(
          tester,
          bench: bench,
          name: 'page-list',
          size: size,
          home: const AutomationMainScreen(),
          extra: _settings(const ExtendedAppSettings()),
        );
      },
      skip: automationPngDir == null,
      variant: _linux,
    );

    testWidgets(
      'pagina vuota a $w',
      (tester) async {
        await drawAutomationPng(
          tester,
          bench: bench,
          name: 'page-empty',
          size: size,
          home: const AutomationMainScreen(),
          extra: _settings(const ExtendedAppSettings()),
        );
      },
      skip: automationPngDir == null,
      variant: _linux,
    );

    testWidgets(
      'pagina ferma dall\'autonomia a $w',
      (tester) async {
        await bench.seed(_week.take(3).toList());
        await drawAutomationPng(
          tester,
          bench: bench,
          name: 'page-autonomy',
          size: size,
          gate: _onDemand,
          home: const AutomationMainScreen(),
          extra: _settings(
            const ExtendedAppSettings(autonomyLevel: AutonomyLevel.onDemand),
          ),
        );
      },
      skip: automationPngDir == null,
      variant: _linux,
    );
  }

  // «Parti da un modello» sotto la lista: a 1440×900 sta sotto la piega, e
  // «Già tra le tue» non si vedeva in nessuna PNG della pagina. Due modelli
  // sono già fra le automazioni, due no: le schede dicono quali.
  for (final size in const [Size(1440, 900), Size(1100, 760)]) {
    testWidgets(
      'pagina scorsa fino ai modelli, due già fra le tue, a '
      '${size.width.toInt()}',
      (tester) async {
        await bench.seed(_week.take(2).toList());
        await drawAutomationPng(
          tester,
          bench: bench,
          name: 'page-models',
          size: size,
          home: const AutomationMainScreen(),
          extra: _settings(const ExtendedAppSettings()),
          prepare: (tester) async {
            await Scrollable.ensureVisible(
              tester.element(find.text('Parti da un modello')),
            );
          },
        );
      },
      skip: automationPngDir == null,
      variant: _linux,
    );
  }

  testWidgets(
    'pagina con i due blocchi insieme a 1100',
    (tester) async {
      await bench.seed(_week.take(2).toList());
      await drawAutomationPng(
        tester,
        bench: bench,
        name: 'page-both-blocks',
        size: const Size(1100, 760),
        gate: const AutomationGate(
          featureEnabled: true,
          autonomyAllows: false,
          switchOn: false,
        ),
        home: const AutomationMainScreen(),
        extra: _settings(
          const ExtendedAppSettings(
            autonomyLevel: AutonomyLevel.onDemand,
            automationEnabled: false,
          ),
        ),
      );
    },
    skip: automationPngDir == null,
    variant: _linux,
  );

  // I caratteri di sistema grandi: il primario resta sulla prima riga del
  // titolo, il banner e le scelte vanno a capo invece di debordare.
  for (final size in const [Size(1100, 760), Size(560, 900)]) {
    testWidgets(
      'pagina coi caratteri a ×1,5 a ${size.width.toInt()}',
      (tester) async {
        await bench.seed(_week.take(2).toList());
        await drawAutomationPng(
          tester,
          bench: bench,
          name: 'page-textscale',
          size: size,
          gate: _onDemand,
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.5)),
              child: const AutomationMainScreen(),
            ),
          ),
          extra: _settings(
            const ExtendedAppSettings(autonomyLevel: AutonomyLevel.onDemand),
          ),
        );
      },
      skip: automationPngDir == null,
      variant: _linux,
    );
  }

  // Il fuoco da tastiera si vede: l'anello viola tenue e il velo, sul
  // primario e su una scelta dell'autonomia.
  for (final (name, label) in [
    ('focus-primary', 'Nuova automazione'),
    ('focus-autonomy', 'Assistito'),
  ]) {
    testWidgets(
      'pagina con il fuoco su «$label»',
      (tester) async {
        await bench.seed(_week.take(2).toList());
        await drawAutomationPng(
          tester,
          bench: bench,
          name: 'page-$name',
          size: const Size(1100, 760),
          gate: _onDemand,
          home: const AutomationMainScreen(),
          extra: _settings(
            const ExtendedAppSettings(autonomyLevel: AutonomyLevel.onDemand),
          ),
          prepare: (tester) async {
            FocusManager.instance.highlightStrategy =
                FocusHighlightStrategy.alwaysTraditional;
            addTearDown(
              () => FocusManager.instance.highlightStrategy =
                  FocusHighlightStrategy.automatic,
            );
            Focus.of(tester.element(find.text(label))).requestFocus();
          },
        );
      },
      skip: automationPngDir == null,
      variant: _linux,
    );
  }

  for (final (name, seed) in [
    ('sidebar-active', _week.take(3).toList()),
    ('sidebar-needs-fix', _week),
  ]) {
    testWidgets(
      'barra laterale con la riga «Automazioni»: $name',
      (tester) async {
        await bench.seed(seed);
        await drawAutomationPng(
          tester,
          bench: bench,
          name: name,
          size: const Size(560, 760),
          home: Scaffold(
            backgroundColor: HudTheme.background,
            body: Align(
              alignment: Alignment.centerLeft,
              child: SizedBox(
                width: 300,
                height: double.infinity,
                child: Material(
                  color: HudTheme.panel,
                  borderRadius: const BorderRadius.horizontal(
                    right: Radius.circular(18),
                  ),
                  child: SafeArea(child: AppSidebar(tabEnabled: (_) => true)),
                ),
              ),
            ),
          ),
          extra: [
            ..._settings(const ExtendedAppSettings()),
            ..._quietMachine(),
          ],
        );
      },
      skip: automationPngDir == null,
      variant: _linux,
    );
  }
}
