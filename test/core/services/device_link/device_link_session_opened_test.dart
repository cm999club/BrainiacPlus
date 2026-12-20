import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/device_link/device_link_server.dart';
import 'package:brainiac_plus/core/services/device_link/link_identity.dart';
import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tls_support.dart';

/// Chi spinge eventi ai telefoni deve sapere quando una sessione dati si
/// apre: mentre il telefono era via la chat del PC è andata avanti, e
/// nessun evento gliel'ha detto. Il server lo annuncia dopo il `{"ok":true}`
/// e dà il modo di scrivere solo a quella sessione.

final _phone = LinkedDevice(
  id: '7f3a9c1e',
  name: 'telefono di Genna',
  platform: DevicePlatform.android,
  token: 'IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo',
  pairedAt: DateTime(2026, 11, 22),
);
final _tablet = LinkedDevice(
  id: 'aa11bb22',
  name: 'tablet',
  platform: DevicePlatform.android,
  token: 'tablet-token-0123456789-abcdefghijklmnopqrstu',
  pairedAt: DateTime(2026, 11, 22),
);

/// Un telefono finto con una sessione dati: tutto quello che riceve.
class _Phone {
  _Phone(this.ws) {
    ws.listen((m) {
      if (m is String) messages.add(jsonDecode(m) as Map<String, dynamic>);
    }, onDone: () {});
  }

  final WebSocket ws;
  final messages = <Map<String, dynamic>>[];

  Iterable<Map<String, dynamic>> get events =>
      messages.where((m) => m.containsKey('event'));

  static Future<_Phone> open(
    int port,
    LinkIdentity tls,
    LinkedDevice device,
  ) async {
    final phone = _Phone(await connectPinned(port, tls));
    phone.ws.add(
      jsonEncode({
        'v': 2,
        'type': 'session',
        'deviceId': device.id,
        'token': device.token,
      }),
    );
    await _settle();
    return phone;
  }
}

Future<void> _settle([int ms = 60]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  late LinkIdentity tls;
  late DeviceLinkServer server;
  late List<LinkSessionOpened> opened;
  late StreamSubscription<LinkSessionOpened> sub;

  setUpAll(() async => tls = await testLinkIdentity());

  setUp(() async {
    server = DeviceLinkServer(
      bindAddresses: [InternetAddress.loopbackIPv4],
      devices: () => [_phone, _tablet],
      invite: () => null,
      onPaired: (_) async {},
      onRequest: (_, _, _) async => const {},
      security: tls.context(),
      port: 0,
    );
    opened = [];
    sub = server.sessionOpened.listen(opened.add);
    await server.open();
  });
  tearDown(() async {
    await sub.cancel();
    await server.dispose();
  });

  test('una sessione accettata lo dice col suo dispositivo, e quello che le '
      'si scrive arriva dopo il suo {"ok":true}', () async {
    // Come farà chi spinge lo stato: scrive appena sente l'apertura.
    await sub.cancel();
    sub = server.sessionOpened.listen((s) {
      opened.add(s);
      s.send('focus.changed', {'project': '/work/rete7', 'sessionId': 's2'});
    });

    final phone = await _Phone.open(server.boundPort!, tls, _phone);

    expect(opened.map((s) => s.deviceId), [_phone.id]);
    expect(phone.messages, [
      {'ok': true},
      {
        'event': 'focus.changed',
        'data': {'project': '/work/rete7', 'sessionId': 's2'},
      },
    ]);
    await phone.ws.close();
  });

  test('scrivere alla sessione appena aperta non disturba le altre', () async {
    final tablet = await _Phone.open(server.boundPort!, tls, _tablet);
    final phone = await _Phone.open(server.boundPort!, tls, _phone);
    expect(opened.map((s) => s.deviceId), [_tablet.id, _phone.id]);

    opened.last.send('busy', {'running': true});
    await _settle();

    expect(phone.events, [
      {
        'event': 'busy',
        'data': {'running': true},
      },
    ]);
    expect(tablet.events, isEmpty);
    await phone.ws.close();
    await tablet.ws.close();
  });

  test('chiusa la sessione, scriverle non fa niente', () async {
    final phone = await _Phone.open(server.boundPort!, tls, _phone);
    final tablet = await _Phone.open(server.boundPort!, tls, _tablet);
    await phone.ws.close();
    await _settle();
    expect(server.sessionCount, 1);

    expect(() => opened.first.send('busy', {'running': true}), returnsNormally);
    await _settle();
    expect(tablet.events, isEmpty);
    await tablet.ws.close();
  });

  test('una sessione che prende il posto della più vecchia dello stesso '
      'telefono lo dice anche lei: il numero delle sessioni non cresce, '
      'ma il telefono è appena tornato', () async {
    final first = await _Phone.open(server.boundPort!, tls, _phone);
    final second = await _Phone.open(server.boundPort!, tls, _phone);
    final third = await _Phone.open(server.boundPort!, tls, _phone);
    expect(server.sessionCount, 2);
    expect(opened, hasLength(3));

    opened.last.send('busy', {'running': false});
    await _settle();
    expect(third.events.single['data'], {'running': false});
    expect(second.events, isEmpty);
    expect(first.events, isEmpty);
    await second.ws.close();
    await third.ws.close();
  });
}
