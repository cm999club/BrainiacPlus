import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/core/services/engine_family.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_metrics_provider.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/mac_engine_section.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

class _FixedSettings extends ExtendedSettingsController {
  _FixedSettings() : super(_NullStorage()) {
    state = const ExtendedAppSettings();
  }
}

Future<void> _pump(
  WidgetTester tester, {
  required EngineFamily family,
  required bool windows,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        // The system drawn, not the one that runs the test: the install
        // button names its package manager.
        hostOsProvider.overrideWithValue(
          windows ? HostOs.windows : HostOs.macos,
        ),
        extendedSettingsProvider.overrideWith((ref) => _FixedSettings()),
        // Nessun motore risponde: è il computer appena installato.
        enginesLiveProvider.overrideWith((ref) => throw StateError('down')),
        macLlamaServerProvider.overrideWith((ref) => null),
        macMlxServerProvider.overrideWith((ref) => null),
        lmStudioServerProvider.overrideWith((ref) => null),
        systemMetricsProvider.overrideWith(
          (ref) => SystemMetricsNotifier.withoutPolling(
            SystemMetrics.initial().copyWith(totalMemoryMB: 16384),
          ),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: SingleChildScrollView(
            child: MacEngineSection(family: family, windows: windows),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('Windows: winget and the Windows words, nothing of the Mac', (
    tester,
  ) async {
    for (final family in [EngineFamily.custom, EngineFamily.ollama]) {
      await _pump(tester, family: family, windows: true);
      expect(find.textContaining('brew'), findsNothing);
      expect(find.textContaining('Homebrew'), findsNothing);
      expect(find.textContaining('Mac'), findsNothing);
      expect(find.byKey(const ValueKey('engine.mac.memory')), findsNothing);
      final custom = family == EngineFamily.custom;
      expect(
        find.textContaining('winget install llama.cpp'),
        custom ? findsOneWidget : findsNothing,
      );
      expect(
        find.byKey(const ValueKey('engine.mac.ollama.get')),
        custom ? findsNothing : findsOneWidget,
      );
    }
  });

  testWidgets('Mac: Homebrew, and the unified memory where the model is '
      'chosen', (tester) async {
    await _pump(tester, family: EngineFamily.custom, windows: false);
    expect(find.textContaining('brew install llama.cpp'), findsOneWidget);
    expect(find.textContaining('winget'), findsNothing);
    expect(find.byKey(const ValueKey('engine.mac.mlx')), findsOneWidget);
    await _pump(tester, family: EngineFamily.ollama, windows: false);
    expect(find.byKey(const ValueKey('engine.mac.memory')), findsOneWidget);
  });
}
