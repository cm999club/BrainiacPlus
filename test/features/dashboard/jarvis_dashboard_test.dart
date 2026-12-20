import 'dart:convert';

import 'package:brainiac_plus/core/services/gpu_metrics_service.dart';
import 'package:brainiac_plus/features/dashboard/board/board_controller.dart';
import 'package:brainiac_plus/features/dashboard/board/tile_frame.dart';
import 'package:brainiac_plus/features/dashboard/board/tile_registry.dart';
import 'package:brainiac_plus/features/dashboard/controllers/gpu_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/ambient_ear.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_ring_gauge.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_core.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_dashboard.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_presence_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_state.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'dashboard_fakes.dart';

class _StaticMetrics extends SystemMetricsNotifier {
  _StaticMetrics(this._value);
  final SystemMetrics _value;
  @override
  SystemMetrics get state => _value;
}

/// A quiet machine: one per cent of everything.
final SystemMetrics _quiet = SystemMetrics(
  cpuUsage: 1,
  memoryUsage: 1,
  diskUsage: 1,
  totalMemoryMB: 1000,
  usedMemoryMB: 10,
  freeMemoryMB: 990,
  totalDiskGB: 100,
  usedDiskGB: 1,
  freeDiskGB: 99,
  lastUpdate: DateTime(2026),
);

/// Takes the board down and lets its timers and tickers run out.
Future<void> _drain(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(minutes: 3));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('la plancia mostra il Core col suo umore; le vitali sono '
      'salite nella riga alta (DashboardTopBar) e non occupano più il '
      'centro', (tester) async {
    final metrics = SystemMetrics(
      cpuUsage: 42,
      memoryUsage: 63,
      diskUsage: 28,
      totalMemoryMB: 128000,
      usedMemoryMB: 80000,
      freeMemoryMB: 48000,
      totalDiskGB: 3600,
      usedDiskGB: 1000,
      freeDiskGB: 2600,
      lastUpdate: DateTime(2026),
    );

    tester.view.physicalSize = const Size(1000, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...boardOverrides(),
          sphereCoreSettings(),
          systemMetricsProvider.overrideWith((ref) => _StaticMetrics(metrics)),
          // No GPU in this test: point the reader at a missing sysfs root.
          gpuMetricsServiceProvider.overrideWithValue(
            GpuMetricsService(drmRoot: '/nonexistent-drm'),
          ),
          // Presence is unit-tested on its own; the dashboard test only
          // needs A presence, not the queue/settings/probe behind it.
          jarvisPresenceProvider.overrideWithValue(
            const JarvisPresence(
              mood: JarvisMood.idle,
              line: 'Pronto · Ollama online',
              queued: 0,
              running: 0,
            ),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: JarvisDashboard())),
      ),
    );
    await tester.pump();

    expect(find.byType(HudRingGauge), findsNothing);
    // The status ribbon folded into the Core: its mood is the tile's title.
    expect(find.text('Core online'), findsOneWidget);

    await _drain(tester);
  });

  testWidgets('il Core è un pulsante: aprirlo porta al focus mode', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...boardOverrides(),
          sphereCoreSettings(),
          systemMetricsProvider.overrideWith((ref) => _StaticMetrics(_quiet)),
          gpuMetricsServiceProvider.overrideWithValue(
            GpuMetricsService(drmRoot: '/nonexistent-drm'),
          ),
          jarvisPresenceProvider.overrideWithValue(
            const JarvisPresence(
              mood: JarvisMood.idle,
              line: 'In ascolto',
              queued: 0,
              running: 0,
            ),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: JarvisDashboard())),
      ),
    );
    await tester.pump();

    // Non basta che sia disegnato: deve essere annunciato come pulsante,
    // altrimenti nessuno scopre che si può cliccare.
    final core = find.ancestor(
      of: find.byType(JarvisCore),
      matching: find.byType(Semantics),
    );
    expect(core, findsWidgets);
    expect(
      find.ancestor(
        of: find.byType(JarvisCore),
        matching: find.byType(GestureDetector),
      ),
      findsWidgets,
    );

    await _drain(tester);
  });

  testWidgets('a 560px la plancia regge la riga di presenza più lunga, e la '
      'dice una volta sola', (tester) async {
    // Ha già ripagato: ha beccato l'overflow da 87 pixel del selettore di
    // autonomia appena aggiunto, prima che finisse in mano all'utente.
    // Larghezza e stato che lo producono: l'etichetta più lunga
    // dell'orecchio su una finestra stretta.
    tester.view.physicalSize = const Size(560, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    const line =
        'Pronto · DwarfStar (DS4) online · una riga di presenza '
        'lunga come quelle vere';
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...boardOverrides(),
          sphereCoreSettings(),
          systemMetricsProvider.overrideWith((ref) => _StaticMetrics(_quiet)),
          gpuMetricsServiceProvider.overrideWithValue(
            GpuMetricsService(drmRoot: '/nonexistent-drm'),
          ),
          ambientListeningProvider.overrideWith(
            (ref) => _UnavailableAmbient(ref),
          ),
          jarvisPresenceProvider.overrideWithValue(
            const JarvisPresence(
              mood: JarvisMood.thinking,
              line: line,
              queued: 0,
              running: 0,
            ),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: JarvisDashboard())),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    // La frase sta accanto al Core, e in un posto solo: il vecchio nastro
    // ne teneva una seconda copia, troncata, 300px sopra la stessa frase.
    expect(find.text(line), findsOneWidget);

    await _drain(tester);
  });

  testWidgets('a 1080px il Core su una corsia sola tiene «Core al lavoro» '
      'intero: l\'orecchio lascia la sua etichetta prima', (tester) async {
    // A 3 corsie la riga è piena (Core 1 + Riepilogo 2), quindi nessuno si
    // allarga e il Core è largo una corsia, 336px: la larghezza che ha
    // accanto a «Ultimo progetto».
    SharedPreferences.setMockInitialValues({
      BoardController.storageKey: jsonEncode({
        'version': 2,
        // Written by this build: no tile type is added on load.
        'known': [for (final t in builtInTileTypes) t.id],
        'tiles': [
          {
            'id': 'core',
            'type': 'core',
            'span': {'w': 1, 'h': 3},
          },
          {
            'id': 'recap',
            'type': 'recap',
            'span': {'w': 2, 'h': 2},
          },
        ],
      }),
    });
    tester.view.physicalSize = const Size(1080, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...boardOverrides(),
          sphereCoreSettings(),
          systemMetricsProvider.overrideWith((ref) => _StaticMetrics(_quiet)),
          gpuMetricsServiceProvider.overrideWithValue(
            GpuMetricsService(drmRoot: '/nonexistent-drm'),
          ),
          ambientListeningProvider.overrideWith(
            (ref) => _UnavailableAmbient(ref),
          ),
          jarvisPresenceProvider.overrideWithValue(
            const JarvisPresence(
              mood: JarvisMood.thinking,
              line: 'Sto lavorando: 3 agenti',
              queued: 0,
              running: 3,
            ),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: JarvisDashboard())),
      ),
    );
    await tester.pump();

    expect(tester.getSize(find.byKey(const ValueKey('tile.core'))).width, 336);
    final title = find.descendant(
      of: find.byKey(const ValueKey('tile.core')),
      matching: find.byKey(TileFrame.titleKey),
    );
    expect(tester.widget<Text>(title).data, 'Core al lavoro');
    expect(
      tester.renderObject<RenderParagraph>(title).didExceedMaxLines,
      isFalse,
    );
    expect(tester.widget<AmbientEar>(find.byType(AmbientEar)).compact, isTrue);

    await _drain(tester);
  });
}

/// Orecchio acceso senza microfono: è lo stato con l'etichetta più lunga,
/// quella che faceva sforare la riga.
class _UnavailableAmbient extends AmbientListeningController {
  _UnavailableAmbient(super.ref) {
    state = AmbientState.unavailable;
  }

  @override
  Future<void> sync({
    required bool enabled,
    required bool micUsable,
    String? deviceId,
  }) async {}
}
