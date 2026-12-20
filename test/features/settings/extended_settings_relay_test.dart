import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:flutter_test/flutter_test.dart';

/// Il punto d'incontro è acceso di default. Fino al 2026-12-09 il
/// predefinito era vuoto e ogni salvataggio lo scriveva così: dopo
/// l'aggiornamento il PC restava spento e i telefoni non arrivavano da
/// fuori casa.
void main() {
  test('senza la chiave: il nostro punto d\'incontro', () {
    expect(ExtendedAppSettings.fromJson({}).relayUrl, kDefaultRelayUrl);
  });

  test('un vuoto scritto dalle versioni di prima torna al nostro', () {
    expect(
      ExtendedAppSettings.fromJson({'relayUrl': ''}).relayUrl,
      kDefaultRelayUrl,
    );
  });

  test('spento per scelta resta spento, anche dopo un salvataggio', () {
    final off = const ExtendedAppSettings().copyWith(relayUrl: '');
    final json = off.toJson();
    expect(json['relayOff'], isTrue);
    expect(ExtendedAppSettings.fromJson(json).relayUrl, '');
  });

  test('un indirizzo scelto resta quello', () {
    final mine = const ExtendedAppSettings().copyWith(
      relayUrl: 'https://mio.example.workers.dev',
    );
    final back = ExtendedAppSettings.fromJson(mine.toJson());
    expect(back.relayUrl, 'https://mio.example.workers.dev');
    expect(mine.toJson()['relayOff'], isFalse);
  });
}
