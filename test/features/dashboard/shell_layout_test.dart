import 'package:brainiac_plus/features/dashboard/controllers/gpu_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/dashboard_top_bar.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_presence_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_state.dart';
import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/find_tooltip.dart';

void main() {
  Future<void> pumpBar(WidgetTester tester, {List<Override> extra = const []}) {
    return tester.pumpWidget(
      ProviderScope(
        overrides: [
          // Niente timer reali: il provider GPU ne fa partire uno da 2s.
          gpuMetricsProvider.overrideWith(
            (ref) => GpuMetricsNotifier.withoutPolling(
              ref.read(gpuMetricsServiceProvider),
            ),
          ),
          jarvisPresenceProvider.overrideWithValue(
            const JarvisPresence(
              mood: JarvisMood.idle,
              line: 'In ascolto',
              queued: 0,
              running: 0,
            ),
          ),
          ...extra,
        ],
        child: MaterialApp(
          home: Scaffold(
            body: DashboardTopBar(onOpenChats: () {}, onOpenAgents: () {}),
          ),
        ),
      ),
    );
  }

  testWidgets('la riga alta tiene solo ciò che si guarda stando qui: il '
      'menu, la chat e la macchina — le destinazioni sono passate nella '
      'sidebar, che vale anche sulle pagine senza questa riga', (tester) async {
    await pumpBar(tester);
    await tester.pump();

    expect(findTooltip('Apri il menu'), findsOneWidget);
    expect(findTooltip('Le tue conversazioni (Ctrl+L)'), findsOneWidget);
    // Tre icone senza etichetta e un ingranaggio in meno: non sono
    // scomparse, hanno un nome scritto nella sidebar.
    expect(findTooltip('Grafo della conoscenza'), findsNothing);
    expect(findTooltip('Registro attività'), findsNothing);
    expect(findTooltip('Personalizza plancia'), findsNothing);
    expect(findTooltip('Impostazioni'), findsNothing);
  });

  testWidgets('le vitali stanno su una riga sola, e una GPU che il kernel '
      'non espone dice «—», non zero', (tester) async {
    await pumpBar(tester);
    await tester.pump();

    expect(find.text('CPU'), findsOneWidget);
    expect(find.text('RAM'), findsOneWidget);
    expect(find.text('GPU'), findsOneWidget);
    expect(find.text('SSD'), findsOneWidget);
    expect(find.text('—'), findsOneWidget);
    // Each number opens its detail (the hover card replaced the tooltip,
    // the label stays for screen readers), and the vitals detach from
    // right here.
    expect(find.bySemanticsLabel(RegExp(r'^Dettaglio CPU')), findsOneWidget);
    expect(findTooltip('Stacca i vitali in una finestra'), findsOneWidget);
  });

  testWidgets('senza agenti al lavoro il chip non grida un numero', (
    tester,
  ) async {
    await pumpBar(tester);
    await tester.pump();

    expect(findTooltip('Nessun agente al lavoro'), findsOneWidget);
    // Idle: no spinning ring pretending something runs.
    expect(
      find.descendant(
        of: findTooltip('Nessun agente al lavoro'),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsNothing,
    );
  });

  testWidgets('a 600px i vitali ci sono: la soglia scende da 760 a 560, '
      'perche\u0300 le quattro icone senza etichetta che occupavano la riga '
      'sono passate nella sidebar', (tester) async {
    tester.view.physicalSize = const Size(600, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await pumpBar(tester);
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('CPU'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'^Dettaglio CPU')), findsOneWidget);
  });

  testWidgets('a 320px i vitali cedono il passo, ma la strada verso i '
      'dettagli di sistema NON si perde piu\u0300 con loro: resta '
      'l\'hamburger', (tester) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await pumpBar(tester);
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('CPU'), findsNothing);
    // Prima qui non restava nulla: ne\u0301 i numeri ne\u0301 un modo di
    // arrivare al loro dettaglio. Adesso resta il menu, dove CPU, RAM,
    // GPU e SSD hanno una riga con un nome.
    expect(findTooltip('Apri il menu'), findsOneWidget);
    expect(findTooltip('Le tue conversazioni (Ctrl+L)'), findsOneWidget);
    // Niente più menu «Altro»: non ha più niente da contenere.
    expect(findTooltip('Altro'), findsNothing);
  });

  testWidgets('the brand opens the bar: full lockup on a wide window, the '
      'mark alone when the vitals need the space, no overflow at 320 px', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;

    tester.view.physicalSize = const Size(1400, 800);
    await pumpBar(tester);
    await tester.pump();
    expect(findTooltip('Torna alla plancia'), findsOneWidget);
    expect(find.text('BRAINIAC'), findsOneWidget);

    tester.view.physicalSize = const Size(900, 800);
    await pumpBar(tester);
    await tester.pump();
    expect(findTooltip('Torna alla plancia'), findsOneWidget);
    expect(find.text('BRAINIAC'), findsNothing);

    tester.view.physicalSize = const Size(320, 800);
    await pumpBar(tester);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('senza telefoni collegati la riga alta non ha il selettore del '
      'dispositivo', (tester) async {
    await pumpBar(tester);
    await tester.pump();
    expect(find.byKey(const ValueKey('device.target')), findsNothing);
  });

  testWidgets('con un telefono collegato la riga alta ha il selettore del '
      'dispositivo', (tester) async {
    await pumpBar(
      tester,
      extra: [
        extendedSettingsProvider.overrideWith(
          (ref) => _Seed(
            ExtendedAppSettings(
              linkedDevices: [
                LinkedDevice(
                  id: 'a1',
                  name: 'Pixel',
                  platform: DevicePlatform.android,
                  token: 't',
                  pairedAt: DateTime(2026, 11, 5),
                ),
              ],
            ),
          ),
        ),
      ],
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('device.target')), findsOneWidget);
  });
}

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}
