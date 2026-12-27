import 'dart:io';

import 'package:brainiac_plus/core/web_images/io/web_image_fetch.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('this computer and its network are never read', () async {
    for (final url in [
      'http://localhost:5104/a.jpg',
      'http://127.0.0.1/a.jpg',
      'http://192.168.1.1/',
      'http://10.0.0.2/',
      'http://172.20.0.1/',
      'http://169.254.169.254/latest/meta-data',
      'http://[::1]/',
      'http://[::ffff:127.0.0.1]/',
      'http://[fd00::1]/',
      'http://printer.local/',
      'file:///etc/passwd',
      'ftp://a.example/x.jpg',
    ]) {
      await expectLater(
        refusePrivate(Uri.parse(url)),
        throwsA(isA<RefusedAddress>()),
        reason: url,
      );
    }
    await refusePrivate(Uri.parse('https://93.184.216.34/a.jpg'));
  });

  test('refused before a connection is opened', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var asked = 0;
    server.listen((r) {
      asked++;
      r.response.close();
    });
    await expectLater(
      webImageGet(Uri.parse('http://127.0.0.1:${server.port}/'), maxBytes: 100),
      throwsA(isA<RefusedAddress>()),
    );
    expect(asked, 0);
  });

  test('172.32 and 100.128 are public again', () {
    for (final (ip, private) in [
      ('172.32.0.1', false),
      ('100.64.0.1', true),
      ('100.128.0.1', false),
      ('0.0.0.0', true),
      ('2606:4700::1111', false),
      ('fe80::1', true),
    ]) {
      expect(isPrivateAddress(InternetAddress(ip)), private, reason: ip);
    }
  });

  test('waits only when the server asks for a moment', () {
    Duration? pause(int status, String? after) =>
        shortPause(status, after, most: const Duration(seconds: 30));
    expect(pause(429, '1'), const Duration(seconds: 1));
    expect(pause(503, '0'), const Duration(seconds: 1));
    expect(pause(429, '30'), const Duration(seconds: 30));
    expect(pause(429, '60152'), isNull);
    expect(pause(429, null), isNull);
    expect(pause(403, '1'), isNull);
  });
}
