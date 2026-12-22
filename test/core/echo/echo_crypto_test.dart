import 'dart:convert';
import 'dart:typed_data';

import 'package:brainiac_plus/core/echo/echo_crypto.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _hex(String text) {
  final t = text.replaceAll(RegExp(r'[\s:]'), '');
  return Uint8List.fromList([
    for (var i = 0; i < t.length; i += 2)
      int.parse(t.substring(i, i + 2), radix: 16),
  ]);
}

/// The published vectors: a mistake here would be a link that looks
/// encrypted and is not, so nothing is compared with our own output.
void main() {
  test('X25519, RFC 7748 §5.2, and two keys against OpenSSL', () {
    expect(
      x25519(
        _hex(
          'a546e36bf0527c9d3b16154b82465edd62144c0ac1fc5a18506a2244ba449ac4',
        ),
        _hex(
          'e6db6867583030db3594c1a424b15f7c726624ec26b3353b10a903a6d0ab1c4c',
        ),
      ),
      _hex('c3da55379de9c6908e94ea4df28d084f32eccf03491c71f754b4075577a28552'),
    );
    final alice = _hex(
      '77076d0a7318a57d3c16c17251b26645df4c2f92ebc0992ac177fba51db92c2a',
    );
    final bob = _hex(
      '5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb',
    );
    expect(
      x25519Public(alice),
      _hex('f8a9535a2d2ff605e8e144d54f4ef5c62313a2055dbb21fddd3fd9c299eb015d'),
    );
    final shared = _hex(
      'ec555394277877e3ef665c2af39d396d8572f112cc8ce2af0972cb6a3989406d',
    );
    expect(x25519(alice, x25519Public(bob)), shared);
    expect(x25519(bob, x25519Public(alice)), shared);
  });

  test('X25519, a thousand times (RFC 7748 §5.2)', () {
    var k = Uint8List(32)..[0] = 9;
    var u = k;
    for (var i = 0; i < 1000; i++) {
      (k, u) = (x25519(k, u), k);
      if (i == 0) {
        expect(
          k,
          _hex(
            '422c8e7a6227d7bca1350b3e2bb7279f7897b87bb6854b783c60e80311ae3079',
          ),
        );
      }
    }
    expect(
      k,
      _hex('684cf59ba83309552800ef566f2f4d3c1c3887c49360e3875f2eb94d99532c51'),
    );
  });

  test('ChaCha20, RFC 8439 §2.3.2', () {
    expect(
      chacha20Block(
        Uint8List.fromList(List.generate(32, (i) => i)),
        _hex('000000090000004a00000000'),
        1,
      ),
      _hex(
        '10f1e7e4d13b5915500fdd1fa32071c4c7d1f4c733c068030422aa9ac3d46c4e'
        'd2826446079faa0914c2d705d98b02a2b5129cd1de164eb9cbd083e8a2503c4e',
      ),
    );
  });

  test('Poly1305, RFC 8439 §2.5.2', () {
    expect(
      poly1305(
        _hex(
          '85d6be7857556d337f4452fe42d506a80103808afb0db2fd4abff6af4149f51b',
        ),
        ascii.encode('Cryptographic Forum Research Group'),
      ),
      _hex('a8061dc1305136c6c22b8baf0c0127a9'),
    );
  });

  test('ChaCha20-Poly1305, RFC 8439 §2.8.2, and a changed byte', () {
    final key = _hex(
      '808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f',
    );
    final nonce = _hex('070000004041424344454647');
    final ad = _hex('50515253c0c1c2c3c4c5c6c7');
    final plain = ascii.encode(
      "Ladies and Gentlemen of the class of '99: If I could offer you only "
      'one tip for the future, sunscreen would be it.',
    );
    final sealed = chachaPolySeal(key, nonce, plain, ad: ad);
    expect(sealed.sublist(0, 16), _hex('d31a8d34648e60db7b86afbc53ef7ec2'));
    expect(
      sealed.sublist(sealed.length - 16),
      _hex('1ae10b594f09e26a7e902ecbd0600691'),
    );
    expect(chachaPolyOpen(key, nonce, sealed, ad: ad), plain);
    for (final at in [0, sealed.length - 1]) {
      final bad = Uint8List.fromList(sealed)..[at] ^= 1;
      expect(chachaPolyOpen(key, nonce, bad, ad: ad), isNull);
    }
    expect(chachaPolyOpen(key, nonce, sealed), isNull);
    expect(chachaPolyOpen(key, nonce, Uint8List(5)), isNull);
  });

  test('a key is 32 bytes of base64', () {
    expect(
      echoKeyFromText(' ${base64.encode(Uint8List(32))}\n'),
      hasLength(32),
    );
    expect(echoKeyFromText('c2hvcnQ='), isNull);
    expect(echoKeyFromText('not base64!'), isNull);
  });
}
