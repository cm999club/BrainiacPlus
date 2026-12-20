// Why an attached image did not reach a model, in the chat's words (spec
// 2026-11-20-images-settings, phase 3): one reason per image, its label
// computed when it is shown, so a change of copy never rewrites history.
import 'package:brainiac_plus/features/ai_assistant/models/unread_image.dart';
import 'package:brainiac_plus/features/ai_assistant/services/attachment_payload.dart'
    show maxImagesPerMessage;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every reason has its words', () {
    expect(
      unreadImageLabel(UnreadImageReason.noReader, '/a/x.png'),
      'Immagine non letta: nessun lettore',
    );
    expect(
      unreadImageLabel(UnreadImageReason.readerTextOnly, '/a/x.png'),
      'Immagine non letta: il lettore legge solo testo',
    );
    expect(
      unreadImageLabel(UnreadImageReason.format, '/a/x.heic'),
      'Immagine non letta: formato HEIC',
    );
    expect(
      unreadImageLabel(UnreadImageReason.tooMany, '/a/x.png'),
      'Immagine non letta: oltre le 3 per messaggio',
    );
    expect(
      unreadImageLabel(UnreadImageReason.unreadable, '/a/x.png'),
      'Immagine non letta: file illeggibile',
    );
    expect(
      unreadImageLabel(UnreadImageReason.tooLarge, '/a/x.png'),
      'Immagine non letta: troppo grande',
    );
  });

  test('the format names the extension in capitals', () {
    expect(
      unreadImageLabel(UnreadImageReason.format, '/a/scan.tiff'),
      'Immagine non letta: formato TIFF',
    );
    expect(
      unreadImageLabel(UnreadImageReason.format, '/a/foto.Heic'),
      'Immagine non letta: formato HEIC',
    );
  });

  test('no extension: «formato sconosciuto»', () {
    for (final path in ['/a/senza_estensione', '/a.b/file', '/a/x.', '']) {
      expect(
        unreadImageLabel(UnreadImageReason.format, path),
        'Immagine non letta: formato sconosciuto',
        reason: path,
      );
    }
  });

  test('the cap the label names is the one the payload applies', () {
    expect(
      unreadImageLabel(UnreadImageReason.tooMany, '/a/x.png'),
      contains('oltre le $maxImagesPerMessage per messaggio'),
    );
  });
}
