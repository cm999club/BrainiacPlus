import 'package:brainiac_plus/features/ai_assistant/services/composition_dispatch.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SeedSettings extends ExtendedSettingsController {
  _SeedSettings(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<ComposerGate> gate({required bool online}) async {
    final container = ProviderContainer(
      overrides: [
        extendedSettingsProvider.overrideWith(
          (ref) =>
              _SeedSettings(const ExtendedAppSettings(aiBackendPreset: 'ds4')),
        ),
        llmAvailabilityProvider.overrideWith((ref) async => online),
        llmAvailabilityRefreshProvider.overrideWithValue(
          const Duration(days: 1),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(llmAvailabilityProvider.future);
    return container.read(composerGateProvider);
  }

  test('model offline: nothing can be composed or sent — on the dashboard '
      'as in the chat', () async {
    final g = await gate(online: false);
    expect(g.canCompose, isFalse);
    expect(g.canSend, isFalse);
  });

  test('model online and idle: compose and send', () async {
    final g = await gate(online: true);
    expect(g.canCompose, isTrue);
    expect(g.canSend, isTrue);
  });
}
