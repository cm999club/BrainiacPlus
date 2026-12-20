import 'dart:math';

import 'package:brainiac_plus/core/services/device_link/link_identity.dart';
import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:flutter_test/flutter_test.dart';

/// [deviceTokensMatch] decide due cose di sicurezza: se un flusso porta il
/// token di un telefono collegato (device_link_protocol) e se il
/// certificato del computer è quello fissato nel QR (phone_audio_sender).
/// Qui la si prova da sola, senza passare dal protocollo.
void main() {
  final token = generateDeviceToken(random: Random(7));
  final other = generateDeviceToken(random: Random(8));
  final fingerprint = certFingerprint([1, 2, 3, 4]);

  /// [s] con il carattere in [index] cambiato in uno diverso dello stesso
  /// alfabeto base64url.
  String flip(String s, int index) {
    final c = s[index] == 'A' ? 'B' : 'A';
    return s.replaceRange(index, index + 1, c);
  }

  group('deviceTokensMatch', () {
    test('i token veri sono 43 caratteri base64url, senza padding', () {
      expect(token, matches(RegExp(r'^[A-Za-z0-9_-]{43}$')));
      expect(fingerprint, matches(RegExp(r'^[A-Za-z0-9_-]{43}$')));
    });

    test('uguali: sì, anche se sono due stringhe distinte', () {
      expect(deviceTokensMatch(token, token), isTrue);
      expect(
        deviceTokensMatch(token, String.fromCharCodes(token.runes)),
        isTrue,
      );
      expect(deviceTokensMatch('a', 'a'), isTrue);
    });

    test('due token generati diversi: no', () {
      expect(token, isNot(other));
      expect(deviceTokensMatch(token, other), isFalse);
    });

    test('vuoto non combacia mai, nemmeno con vuoto', () {
      expect(deviceTokensMatch('', ''), isFalse);
      expect(deviceTokensMatch('', token), isFalse);
      expect(deviceTokensMatch(token, ''), isFalse);
      expect(deviceTokensMatch('', 'x'), isFalse);
      expect(deviceTokensMatch('x', ''), isFalse);
    });

    test('un prefisso non basta, in nessuna delle due direzioni', () {
      expect(deviceTokensMatch('a', 'ab'), isFalse);
      expect(deviceTokensMatch('ab', 'a'), isFalse);
      final short = token.substring(0, 42);
      expect(deviceTokensMatch(short, token), isFalse);
      expect(deviceTokensMatch(token, short), isFalse);
      expect(deviceTokensMatch(token, '${token}A'), isFalse);
      expect(deviceTokensMatch('${token}A', token), isFalse);
    });

    test('un solo carattere diverso, all\'inizio, a metà o in fondo: no', () {
      for (final i in [0, 21, 42]) {
        final changed = flip(token, i);
        expect(changed.length, token.length);
        expect(deviceTokensMatch(token, changed), isFalse, reason: 'indice $i');
        expect(deviceTokensMatch(changed, token), isFalse, reason: 'indice $i');
      }
    });

    test('distingue le maiuscole: base64url le usa come entropia', () {
      expect(deviceTokensMatch('abc', 'ABC'), isFalse);
      expect(deviceTokensMatch(token, token.toLowerCase()), isFalse);
      expect(deviceTokensMatch(token, token.toUpperCase()), isFalse);
    });

    test('impronte: la stessa sì, quella di un altro certificato no', () {
      expect(
        deviceTokensMatch(fingerprint, certFingerprint([1, 2, 3, 4])),
        isTrue,
      );
      expect(
        deviceTokensMatch(fingerprint, certFingerprint([1, 2, 3, 5])),
        isFalse,
      );
      // Un token di dispositivo ha la stessa forma, ma non è un'impronta.
      expect(deviceTokensMatch(fingerprint, token), isFalse);
    });

    test('caratteri non ASCII: confronto per unità di codice, niente '
        'normalizzazione', () {
      expect(deviceTokensMatch('città', 'città'), isTrue);
      expect(deviceTokensMatch('città', 'citta'), isFalse);
      // «à» composta contro «a» + accento combinante: diverse anche a vista.
      expect(deviceTokensMatch('città', 'città'), isFalse);
      expect(deviceTokensMatch('🔑', '🔑'), isTrue);
      // U+1F511 e U+1F512 hanno lo stesso surrogato alto: decide il basso.
      expect(deviceTokensMatch('🔑', '🔒'), isFalse);
      // Il solo surrogato alto, isolato, è un prefisso di un'unità: no.
      expect(deviceTokensMatch('🔑', '\u{1F511}'.substring(0, 1)), isFalse);
    });
  });
}
