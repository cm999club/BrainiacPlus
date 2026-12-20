import 'dart:io';

import 'package:brainiac_plus/core/services/device_link/link_identity.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('link_id_'));
  tearDown(() => dir.delete(recursive: true));

  test(
    'la prima volta crea certificato e chiave, la chiave solo per sé',
    () async {
      final identity = await loadOrCreateLinkIdentity(dir: dir.path);
      expect(identity, isNotNull);
      expect(File('${dir.path}/cert.pem').existsSync(), isTrue);
      final mode = File('${dir.path}/key.pem').statSync().modeString();
      expect(mode, 'rw-------');
      expect(identity!.fingerprint, matches(RegExp(r'^[A-Za-z0-9_-]{43}$')));
    },
  );

  test(
    'le volte dopo ricarica la stessa identità: i QR vecchi valgono',
    () async {
      final first = await loadOrCreateLinkIdentity(dir: dir.path);
      final again = await loadOrCreateLinkIdentity(dir: dir.path);
      expect(again!.fingerprint, first!.fingerprint);
    },
  );

  test('l\'impronta è quella che openssl calcola sul certificato', () async {
    final identity = await loadOrCreateLinkIdentity(dir: dir.path);
    final out = await Process.run('/usr/bin/openssl', [
      'x509',
      '-in',
      '${dir.path}/cert.pem',
      '-noout',
      '-fingerprint',
      '-sha256',
    ]);
    final hex = out.stdout
        .toString()
        .split('=')
        .last
        .trim()
        .replaceAll(':', '')
        .toLowerCase();
    final bytes = [
      for (var i = 0; i < hex.length; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ];
    expect(certFingerprint(identity!.certDer).length, 43);
    expect(identity.fingerprint, certFingerprintFromDigest(bytes));
  });

  test('senza openssl: null, mai un ripiego', () async {
    final identity = await loadOrCreateLinkIdentity(
      dir: dir.path,
      openssl: '/nessuno/openssl',
    );
    expect(identity, isNull);
  });

  test('un PEM rotto non è un certificato', () {
    expect(derFromPem('niente'), isNull);
    expect(
      derFromPem('-----BEGIN CERTIFICATE-----\n!!\n-----END CERTIFICATE-----'),
      isNull,
    );
  });
}
