import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/ai_chat_panel.dart';
import 'package:brainiac_plus/features/devices/providers/device_link_providers.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ai_assistant/chat_send_harness.dart';

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

/// Accanto alla modalità della chat c'è il dispositivo dove lavora l'agente,
/// ma solo quando c'è un telefono collegato.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<ChatHarness> pump(WidgetTester tester, {required bool linked}) async {
    tester.view.physicalSize = const Size(1400, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final h = ChatHarness.create(
      extra: [
        extendedSettingsProvider.overrideWith(
          (ref) => _Seed(
            ExtendedAppSettings(
              aiBackendPreset: 'ds4',
              linkedDevices: [
                if (linked)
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
        onlinePhonesProvider.overrideWith((ref) => const Stream.empty()),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: h.container,
        child: const MaterialApp(
          home: Scaffold(body: AiChatPanel(lockScope: true)),
        ),
      ),
    );
    await tester.pump();
    return h;
  }

  testWidgets('con un telefono collegato la chat ha il selettore', (
    tester,
  ) async {
    final h = await pump(tester, linked: true);
    expect(find.byKey(const ValueKey('device.target')), findsOneWidget);
    await tearDownPanel(tester, h);
  });

  testWidgets('senza telefoni la chat è com\'era', (tester) async {
    final h = await pump(tester, linked: false);
    expect(find.byKey(const ValueKey('device.target')), findsNothing);
    await tearDownPanel(tester, h);
  });
}
