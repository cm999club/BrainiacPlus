import 'package:brainiac_plus/core/services/device_link/device_link_server.dart';
import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/features/devices/providers/device_link_providers.dart';
import 'package:brainiac_plus/features/devices/providers/phone_screen_providers.dart';
import 'package:brainiac_plus/features/devices/widgets/linked_devices_panel.dart';
import 'package:brainiac_plus/features/devices/widgets/phone_screen_preview.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

/// 1×1, valid PNG.
const _png =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

final _phone = LinkedDevice(
  id: 'aaaa0001',
  name: 'Pixel di prova',
  platform: DevicePlatform.android,
  token: 'IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo',
  pairedAt: DateTime(2026, 11, 2),
  lastSeenAt: DateTime(2026, 12, 3, 20),
);

Future<List<String>> _pump(
  WidgetTester tester, {
  required bool online,
  bool showScreens = true,
  Object? screenError,
}) async {
  tester.view.physicalSize = const Size(1000, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final asked = <String>[];
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        extendedSettingsProvider.overrideWith(
          (ref) => _Seed(ExtendedAppSettings(linkedDevices: [_phone])),
        ),
        streamingDeviceProvider.overrideWith((ref) => Stream.value(null)),
        linkUnboundAddressesProvider.overrideWith(
          (ref) => Stream.value(const {}),
        ),
        onlinePhonesProvider.overrideWith(
          (ref) => Stream.value(online ? {_phone.id} : <String>{}),
        ),
        linkClockProvider.overrideWithValue(() => DateTime(2026, 12, 3, 21)),
        phoneAskProvider.overrideWithValue(
          (id) => (method, params) async {
            asked.add('$id $method');
            if (method == 'phone.info') {
              return {
                'platform': 'android',
                'files': 12,
                'details': {
                  'manufacturer': 'google',
                  'model': 'Pixel 8',
                  'android': '15',
                  'sdk': '35',
                  'screen': '1080×2400',
                },
              };
            }
            if (screenError != null) throw screenError;
            return {'png': _png, 'width': 1, 'height': 2};
          },
        ),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: LinkedDevicesPanel(showScreens: showScreens),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return asked;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('an online phone: its screen and its details', (tester) async {
    final asked = await _pump(tester, online: true);
    expect(
      asked,
      containsAll(['aaaa0001 phone.screen', 'aaaa0001 phone.info']),
    );
    expect(
      find.byKey(const ValueKey('devices.screen.image.aaaa0001')),
      findsOne,
    );
    expect(find.text('Android · in linea'), findsOne);
    expect(find.text('Google Pixel 8'), findsOne);
    expect(find.text('Android 15 · API 35'), findsOne);
    expect(find.text('1080×2400'), findsOne);
    expect(find.text('02/11/2026'), findsOne);
    expect(find.text('Aggiornato alle 21:00:00'), findsOne);
    // Permessi e scollegamento restano quelli di prima.
    expect(find.byKey(const ValueKey('devices.agent.aaaa0001')), findsOne);
    expect(find.byKey(const ValueKey('devices.unlink.aaaa0001')), findsOne);
    expect(tester.takeException(), isNull);
  });

  testWidgets('live asks again on its own, until switched off', (tester) async {
    final asked = await _pump(tester, online: true);
    final before = asked.where((a) => a.endsWith('screen')).length;
    await tester.tap(
      find.byKey(const ValueKey('devices.screen.live.aaaa0001')),
    );
    await tester.pump();
    await tester.pump(kPhoneScreenLiveEvery);
    await tester.pump();
    expect(
      asked.where((a) => a.endsWith('screen')).length,
      greaterThanOrEqualTo(before + 2),
    );
    await tester.tap(
      find.byKey(const ValueKey('devices.screen.live.aaaa0001')),
    );
    await tester.pump();
    final after = asked.length;
    await tester.pump(kPhoneScreenLiveEvery * 2);
    expect(asked.length, after);
    // La pagina chiusa: niente timer che resta vivo.
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('offline: no request, it says how to see the screen', (
    tester,
  ) async {
    final asked = await _pump(tester, online: false);
    expect(asked, isEmpty);
    expect(find.textContaining('ultimo contatto'), findsOne);
    expect(
      find.text(
        'Apri BrainiacPlus sul telefono per vedere qui il suo schermo.',
      ),
      findsOne,
    );
    expect(find.textContaining('arrivano quando il telefono'), findsOne);
    final refresh = tester.widget<IconButton>(
      find.byKey(const ValueKey('devices.screen.refresh.aaaa0001')),
    );
    expect(refresh.onPressed, isNull);
  });

  testWidgets('an old app on the phone: update it', (tester) async {
    await _pump(
      tester,
      online: true,
      screenError: const SessionRequestError('unknownMethod', 'x'),
    );
    expect(find.textContaining('aggiorna BrainiacPlus sul telefono'), findsOne);
  });

  testWidgets('the first-run panel stays a list', (tester) async {
    await _pump(tester, online: true, showScreens: false);
    expect(find.byType(PhoneScreenPreview), findsNothing);
    expect(find.byKey(const ValueKey('devices.row.aaaa0001')), findsOne);
  });

  test('clockOf pads every part', () {
    expect(clockOf(DateTime(2026, 1, 2, 3, 4, 5)), '03:04:05');
  });
}
