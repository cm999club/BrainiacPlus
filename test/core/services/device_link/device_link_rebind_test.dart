import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/services/device_link/device_link_server.dart';
import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:flutter_test/flutter_test.dart';

/// La porta fissa (la 9465 in produzione) quando gli indirizzi cambiano: il
/// provider smaltisce il server vecchio senza aspettarlo e apre subito il
/// nuovo. Qui una porta fissa vera, non 0, e indirizzi che si sovrappongono:
/// tutto 127.0.0.0/8 è loopback.

final _phone = LinkedDevice(
  id: '7f3a9c1e',
  name: 'telefono di Genna',
  platform: DevicePlatform.android,
  token: 'IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo',
  pairedAt: DateTime(2026, 11, 22),
);

Future<int> _freePort() async {
  final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = s.port;
  await s.close();
  return port;
}

DeviceLinkServer _server(List<String> addresses, int port) => DeviceLinkServer(
  bindAddresses: [for (final a in addresses) InternetAddress(a)],
  devices: () => [_phone],
  invite: () => null,
  onPaired: (_) async {},
  desktopName: 'workstation',
  port: port,
);

void main() {
  late int port;

  setUp(() async => port = await _freePort());

  test('il server nuovo binda tutti i suoi indirizzi, anche quello che il '
      'vecchio sta ancora chiudendo', () async {
    final old = _server(['127.0.0.1', '127.0.0.2'], port);
    addTearDown(old.dispose);
    expect(await old.open(), isTrue);
    expect(old.boundAddresses, ['127.0.0.1', '127.0.0.2']);

    // Come il provider: smaltito senza aspettarlo, e il nuovo apre subito.
    unawaited(old.dispose());
    final fresh = _server(['127.0.0.2', '127.0.0.3'], port);
    addTearDown(fresh.dispose);
    expect(await fresh.open(), isTrue);
    expect(fresh.boundAddresses, unorderedEquals(['127.0.0.2', '127.0.0.3']));
    expect(fresh.unboundAddresses, isEmpty);
  });

  test('un indirizzo liberato poco dopo: il bind riprova da solo', () async {
    final squatter = await ServerSocket.bind('127.0.0.3', port);
    Timer(const Duration(milliseconds: 100), squatter.close);
    final fresh = _server(['127.0.0.3'], port);
    addTearDown(fresh.dispose);
    expect(await fresh.open(), isTrue);
    expect(fresh.boundAddresses, ['127.0.0.3']);
  });

  test('un indirizzo che resta occupato: lo dice, e un open() dopo lo '
      'prende invece di fermarsi agli altri', () async {
    final squatter = await ServerSocket.bind('127.0.0.3', port);
    final fresh = _server(['127.0.0.1', '127.0.0.3'], port);
    addTearDown(fresh.dispose);
    expect(await fresh.open(), isTrue);
    expect(fresh.boundAddresses, ['127.0.0.1']);
    expect(fresh.unboundAddresses.keys, ['127.0.0.3']);
    expect(fresh.unboundAddresses['127.0.0.3'], contains('$port'));

    await squatter.close();
    expect(await fresh.open(), isTrue);
    expect(fresh.boundAddresses, unorderedEquals(['127.0.0.1', '127.0.0.3']));
    expect(fresh.unboundAddresses, isEmpty);
  });

  test('chi ascolta sa quando la porta perde o ritrova un indirizzo', () async {
    final squatter = await ServerSocket.bind('127.0.0.3', port);
    final fresh = _server(['127.0.0.1', '127.0.0.3'], port);
    addTearDown(fresh.dispose);
    final seen = <Map<String, String>>[];
    final sub = fresh.portChanges.listen(
      (_) => seen.add(Map.of(fresh.unboundAddresses)),
    );
    addTearDown(sub.cancel);
    await fresh.open();
    await squatter.close();
    await fresh.open();
    await fresh.close();
    await Future<void>.delayed(Duration.zero);
    expect(seen.map((m) => m.keys.toList()), [
      ['127.0.0.3'],
      <String>[],
      <String>[],
    ]);
  });

  test('due open() insieme non si contendono gli indirizzi', () async {
    final fresh = _server(['127.0.0.1', '127.0.0.2'], port);
    addTearDown(fresh.dispose);
    expect(await Future.wait([fresh.open(), fresh.open()]), [true, true]);
    expect(fresh.boundAddresses, unorderedEquals(['127.0.0.1', '127.0.0.2']));
    expect(fresh.unboundAddresses, isEmpty);
  });

  test('chiuso mentre riprova un indirizzo: non lo prende più dopo', () async {
    final squatter = await ServerSocket.bind('127.0.0.3', port);
    final fresh = _server(['127.0.0.1', '127.0.0.3'], port);
    addTearDown(fresh.dispose);
    final opening = fresh.open();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    await fresh.close();
    await squatter.close();
    expect(await opening, isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 700));
    expect(fresh.isOpen, isFalse);
    expect(fresh.boundAddresses, isEmpty);
  });
}
