import 'package:brainiac_plus/core/services/device_pairing.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:flutter_test/flutter_test.dart';

final _device = LinkedDevice(
  id: '7f3a9c1e',
  name: 'telefono di Genna',
  platform: DevicePlatform.android,
  token: 'IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo',
  pairedAt: DateTime(2026, 8, 28),
);

void main() {
  group('scelta del microfono', () {
    test('per difetto è quello locale', () {
      // Appaiare un telefono non deve togliere in silenzio il microfono
      // della scrivania: passare al telefono è una cosa che si sceglie.
      expect(const ExtendedAppSettings().micSource, MicSource.local);
    });

    test('la scelta sopravvive al salvataggio', () {
      const s = ExtendedAppSettings(micSource: MicSource.phone);
      expect(
        ExtendedAppSettings.fromJson(s.toJson()).micSource,
        MicSource.phone,
      );
    });

    test('impostazioni salvate prima non diventano telefono per sbaglio', () {
      expect(ExtendedAppSettings.fromJson(const {}).micSource, MicSource.local);
    });

    test('un valore sconosciuto ricade sul locale', () {
      expect(
        ExtendedAppSettings.fromJson(const {
          'micSource': 'satellite',
        }).micSource,
        MicSource.local,
      );
    });

    test('ogni sorgente ha un\'etichetta, e sono distinte', () {
      final labels = {for (final s in MicSource.values) s.label};
      expect(labels, hasLength(MicSource.values.length));
    });
  });

  group('quando si ascolta davvero dalla rete', () {
    test('servono entrambe le cose: la scelta e un telefono appaiato', () {
      expect(shouldUseNetworkMic(MicSource.phone, [_device]), isTrue);
    });

    test('telefono scelto ma disappaiato: si torna al microfono locale', () {
      // Altrimenti resterebbe in ascolto su un ricevitore che rifiuta ogni
      // connessione: un orecchio acceso e sordo.
      expect(shouldUseNetworkMic(MicSource.phone, const []), isFalse);
    });

    test('un telefono appaiato ma non scelto non prende il posto del '
        'microfono locale', () {
      expect(shouldUseNetworkMic(MicSource.local, [_device]), isFalse);
    });

    test('un collegamento di prima non basta: il PC rifiuta il suo codice, e '
        'l\'orecchio resterebbe acceso e sordo', () {
      final legacy = LinkedDevice(
        id: 'legacy',
        name: 'telefono',
        platform: DevicePlatform.android,
        token: 'WXYZ6789',
        pairedAt: DateTime(2026, 8, 28),
        legacy: true,
      );
      expect(shouldUseNetworkMic(MicSource.phone, [legacy]), isFalse);
      expect(shouldUseNetworkMic(MicSource.phone, [legacy, _device]), isTrue);
    });
  });

  group('dispositivi collegati nelle impostazioni', () {
    test(
      'il vecchio pairedDevice diventa un legacy che conserva il codice',
      () {
        final settings = ExtendedAppSettings.fromJson({
          'pairedDevice': {
            'name': 'telefono',
            'code': 'abcd-2345',
            'pairedAt': '2026-08-28T10:00:00.000',
          },
        });
        expect(settings.linkedDevices, hasLength(1));
        final legacy = settings.linkedDevices.single;
        expect(legacy.legacy, isTrue);
        expect(legacy.token, 'ABCD2345');
        expect(legacy.platform, DevicePlatform.android);
      },
    );

    test('la lista vince sul vecchio campo', () {
      final settings = ExtendedAppSettings.fromJson({
        'pairedDevice': {'name': 'telefono', 'code': 'ABCD2345'},
        'linkedDevices': [_device.toJson()],
      });
      expect(settings.linkedDevices.map((d) => d.id), ['7f3a9c1e']);
    });

    test('andata e ritorno, senza riscrivere il vecchio campo', () {
      final json = ExtendedAppSettings(linkedDevices: [_device]).toJson();
      expect(json.containsKey('pairedDevice'), isFalse);
      final back = ExtendedAppSettings.fromJson(json);
      expect(back.linkedDevices.single.token, _device.token);
    });

    test('nessun dispositivo: lista vuota', () {
      expect(ExtendedAppSettings.fromJson({}).linkedDevices, isEmpty);
    });
  });
}
