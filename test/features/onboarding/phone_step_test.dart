import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/features/devices/providers/device_link_providers.dart';
import 'package:brainiac_plus/features/onboarding/widgets/phone_step.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'wizard_test_utils.dart';

void main() {
  final phone = LinkedDevice(
    id: 'aaaa0001',
    name: 'Pixel 8',
    platform: DevicePlatform.android,
    token: 'IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo',
    pairedAt: DateTime(2026, 10, 1),
  );

  // Il telefono del sistema di prima: il PC non accetta più il suo codice.
  final legacy = LinkedDevice(
    id: 'legacy',
    name: 'telefono',
    platform: DevicePlatform.android,
    token: 'WXYZ6789',
    pairedAt: DateTime(2026, 8, 28),
    legacy: true,
  );

  Future<void> pump(WidgetTester tester, List<LinkedDevice> devices) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) => FixedSettings(ExtendedAppSettings(linkedDevices: devices)),
          ),
          // Il pannello chiede chi trasmette e dove la porta non si apre: qui
          // nessun server vero.
          streamingDeviceProvider.overrideWith((ref) => Stream.value(null)),
          linkUnboundAddressesProvider.overrideWith(
            (ref) => Stream.value(const <String, String>{}),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: PhoneStep(onNext: () {}, onBack: () {}),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('con un telefono collegato si va «Avanti»', (tester) async {
    await pump(tester, [phone]);
    expect(find.text('Avanti'), findsOneWidget);
    expect(find.text('Più tardi'), findsNothing);
  });

  testWidgets('coi soli collegamenti di prima la tappa resta da fare: «Più '
      'tardi», e la riga si vede per scollegarla', (tester) async {
    await pump(tester, [legacy]);
    expect(find.text('Più tardi'), findsOneWidget);
    expect(find.text('Avanti'), findsNothing);
    expect(find.byKey(const ValueKey('devices.row.legacy')), findsOneWidget);
  });
}
