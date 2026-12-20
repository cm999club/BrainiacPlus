import 'package:brainiac_plus/core/services/audio_handshake.dart';
import 'package:flutter_test/flutter_test.dart';

/// Chi entra lo decide `decideLink` (device_link_protocol_test.dart); qui
/// resta il vocabolario dei rifiuti, letto da una persona col telefono in
/// mano.
void main() {
  group('il rifiuto è leggibile da una persona', () {
    test('ogni motivo ha un messaggio, e sono distinti', () {
      final messages = {for (final r in HandshakeRefusal.values) r.message};
      expect(messages, hasLength(HandshakeRefusal.values.length));
      for (final r in HandshakeRefusal.values) {
        expect(r.message.trim(), isNotEmpty);
      }
    });

    test('il formato richiesto è scritto nel messaggio, non da indovinare', () {
      final message = HandshakeRefusal.wrongFormat.message;
      expect(message, contains('16000'));
      expect(message, contains('s16le'));
    });

    test('i rifiuti nuovi dicono dove sta il rimedio', () {
      expect(HandshakeRefusal.notListening.message, contains('Impostazioni'));
      expect(HandshakeRefusal.inviteInvalid.message, contains('QR'));
      expect(HandshakeRefusal.unknownDevice.message, contains('QR'));
    });

    test('il nome torna indietro e si rilegge', () {
      for (final r in HandshakeRefusal.values) {
        expect(HandshakeRefusal.byName(r.reply['refusal'] as String), r);
      }
      expect(HandshakeRefusal.byName('boh'), isNull);
    });
  });
}
