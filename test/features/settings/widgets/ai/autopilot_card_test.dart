import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_history_store.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_providers.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/autopilot_limits_provider.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/autopilot_card.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/gpu_energy_meter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

class _NoStore implements ChatHistoryStore {
  @override
  Future<List<AiMessage>> load() async => const [];
  @override
  Future<void> save(List<AiMessage> messages) async {}
  @override
  Future<void> clear() async {}
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<ProviderContainer> pump(
    WidgetTester tester, [
    ExtendedAppSettings settings = const ExtendedAppSettings(),
  ]) async {
    final container = ProviderContainer(
      overrides: [
        extendedSettingsProvider.overrideWith((ref) => _Seed(settings)),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: AutopilotCard())),
        ),
      ),
    );
    await tester.pump();
    return container;
  }

  testWidgets('on by default, with the ceilings in sight', (tester) async {
    await pump(tester);
    expect(find.text('Continua da solo quando si ferma'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    expect(find.text('Tetto di tempo per compito'), findsOneWidget);
    expect(find.text('Tetto di giri (segmenti da 12 passi)'), findsOneWidget);
    expect(find.text('Tetto di token generati'), findsOneWidget);
    expect(
      find.textContaining('La modalità Piano non continua mai da sola'),
      findsOneWidget,
    );
  });

  testWidgets('the switch turns it off, and says what off means', (
    tester,
  ) async {
    final c = await pump(tester);
    await tester.tap(find.byType(Switch));
    await tester.pump();
    expect(c.read(extendedSettingsProvider).autopilotEnabled, isFalse);
    expect(c.read(autopilotLimitsProvider).enabled, isFalse);
    expect(find.textContaining('Spento: si ferma come prima'), findsOneWidget);
  });

  testWidgets('a chip changes a ceiling', (tester) async {
    final c = await pump(tester);
    await tester.tap(find.text('60 min'));
    await tester.pump();
    expect(c.read(extendedSettingsProvider).autopilotMaxMinutes, 60);
    await tester.tap(find.text('12'));
    await tester.pump();
    expect(c.read(autopilotLimitsProvider).maxSegments, 12);
    await tester.tap(find.text('600K'));
    await tester.pump();
    expect(c.read(autopilotLimitsProvider).maxGeneratedTokens, 600000);
  });

  test('changing a ceiling does not rebuild the chat (and its task)', () {
    final container = ProviderContainer(
      overrides: [
        extendedSettingsProvider.overrideWith(
          (ref) => _Seed(const ExtendedAppSettings(aiBackendPreset: 'ds4')),
        ),
        chatHistoryStoreProvider.overrideWithValue(_NoStore()),
        gpuEnergyMeterProvider.overrideWithValue(
          GpuEnergyMeter(readWatts: () async => null),
        ),
      ],
    );
    addTearDown(container.dispose);
    final before = container.read(aiChatControllerProvider.notifier);
    final s = container.read(extendedSettingsProvider);
    container.read(extendedSettingsProvider.notifier).state = s.copyWith(
      autopilotMaxMinutes: 30,
    );
    expect(
      identical(container.read(aiChatControllerProvider.notifier), before),
      isTrue,
    );
  });
}
