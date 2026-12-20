import 'package:brainiac_plus/core/services/device_link/relay/relay_protocol.dart';
import 'package:brainiac_plus/features/devices/providers/device_link_providers.dart';
import 'package:brainiac_plus/features/devices/providers/relay_providers.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

/// `link.info`: le strade che il PC dice a un telefono già collegato.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  const room = 'AbCdEfGhIjKlMnOpQrStUv';
  final info = FutureProvider((ref) => linkInfoOf(ref));

  ProviderContainer container(String url) => ProviderContainer(
    overrides: [
      extendedSettingsProvider.overrideWith(
        (ref) => _Seed(const ExtendedAppSettings().copyWith(relayUrl: url)),
      ),
      relayCredentialsProvider.overrideWith(
        (ref) async => const RelayCredentials(room: room, hostKey: 'k'),
      ),
    ],
  );

  test('acceso: base e stanza', () async {
    final c = container('https://relay.example.workers.dev');
    addTearDown(c.dispose);
    expect(await c.read(info.future), {
      'relay': {'base': 'https://relay.example.workers.dev', 'room': room},
    });
  });

  test('spento: relay null, ma la chiave c\'è', () async {
    final c = container('');
    addTearDown(c.dispose);
    expect(await c.read(info.future), {'relay': null});
  });
}
