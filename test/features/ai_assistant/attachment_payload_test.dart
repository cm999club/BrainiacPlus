import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/features/ai_assistant/models/chat_composition.dart';
import 'package:brainiac_plus/features/ai_assistant/models/unread_image.dart';
import 'package:brainiac_plus/features/ai_assistant/services/attachment_payload.dart';
import 'package:flutter_test/flutter_test.dart';

const _mb = 1024 * 1024;

ChatAttachment _image(String path) =>
    ChatAttachment(kind: AttachmentKind.image, value: path);

/// The files of a test: their sizes, their bytes (that many zeros), the
/// sides a shrink was asked for and what it answers, what a header
/// declares. No file is opened and no pixel decoded.
class _Files {
  _Files({this.sizes = const {}, this.shrunkTo = const {}, this.declared});

  /// The size of each path; a path not listed is missing.
  final Map<String, int> sizes;

  /// What a shrink to each side gives, in bytes; a side not listed: the
  /// engine could not decode the picture.
  final Map<int, int> shrunkTo;

  /// What the header says; null: not an image the engine knows.
  final ({int width, int height})? declared;

  final read = <String>[];
  final sides = <int>[];

  int? sizeOf(String path) => sizes[path];

  Uint8List? readBytes(String path) {
    read.add(path);
    final size = sizes[path];
    return size == null ? null : Uint8List(size);
  }

  Future<Uint8List?> shrink(Uint8List bytes, int maxSide) async {
    sides.add(maxSide);
    final size = shrunkTo[maxSide];
    return size == null ? null : Uint8List(size);
  }

  Future<({int width, int height})?> declaredSize(Uint8List bytes) async =>
      declared;

  Future<ImagePayload> payload(List<ChatAttachment> attachments) =>
      imagePayload(
        attachments,
        sizeOf: sizeOf,
        readBytes: readBytes,
        shrink: shrink,
        declaredSize: declaredSize,
      );
}

void main() {
  group('inlineTextAttachments', () {
    test('senza file il prompt resta intatto', () {
      expect(
        inlineTextAttachments('ciao', const [], readText: (_) => 'x'),
        'ciao',
      );
    });

    test('il contenuto di un file di testo entra nel prompt, delimitato', () {
      final prompt = inlineTextAttachments('leggi questo', const [
        ChatAttachment(kind: AttachmentKind.file, value: '/a/note.md'),
      ], readText: (path) => path == '/a/note.md' ? 'appunti veri' : null);
      expect(prompt, contains('--- FILE: /a/note.md ---'));
      expect(prompt, contains('appunti veri'));
      expect(prompt, contains('--- FINE FILE ---'));
    });

    test('file illeggibile o oltre il cap: nota onesta, mai contenuto '
        'inventato', () {
      final prompt = inlineTextAttachments('leggi', const [
        ChatAttachment(kind: AttachmentKind.file, value: '/a/bin'),
      ], readText: (_) => null);
      expect(prompt, contains('[FILE /a/bin: non leggibile'));
    });

    test('le immagini NON vengono inlineate come testo', () {
      final prompt = inlineTextAttachments('guarda', const [
        ChatAttachment(kind: AttachmentKind.image, value: '/a/x.png'),
      ], readText: (_) => 'MAI');
      expect(prompt, 'guarda');
    });
  });

  group('imagePayload', () {
    test('immagini valide diventano data URI col MIME giusto', () async {
      final files = _Files(sizes: {'/a/ok.png': 3});
      final payload = await files.payload([_image('/a/ok.png')]);
      expect(payload.uris.single, startsWith('data:image/png;base64,'));
      expect(payload.sentPaths, ['/a/ok.png']);
      expect(payload.unread, isEmpty);
    });

    test('formato ignoto, bytes illeggibili e oltre il limite restano a '
        'casa, ognuno col suo perché — chi chiama li dichiara', () async {
      final files = _Files(
        sizes: {
          '/a/ok.svg': 3,
          '/a/ok1.png': 3,
          '/a/ok2.jpg': 3,
          '/a/ok3.webp': 3,
          '/a/ok4.png': 3,
        },
      );
      final payload = await files.payload([
        _image('/a/ok.svg'),
        _image('/a/morto.png'),
        _image('/a/ok1.png'),
        _image('/a/ok2.jpg'),
        _image('/a/ok3.webp'),
        _image('/a/ok4.png'),
      ]);
      expect(payload.uris, hasLength(maxImagesPerMessage));
      expect(payload.sentPaths, ['/a/ok1.png', '/a/ok2.jpg', '/a/ok3.webp']);
      expect(payload.unread, {
        '/a/ok.svg': UnreadImageReason.format,
        '/a/morto.png': UnreadImageReason.unreadable,
        '/a/ok4.png': UnreadImageReason.tooMany,
      });
      // In the order they were attached.
      expect(payload.unread.keys, ['/a/ok.svg', '/a/morto.png', '/a/ok4.png']);
    });

    test('a small image travels as it is', () async {
      final files = _Files(sizes: {'/a/shot.jpg': 2 * _mb});
      final payload = await files.payload([_image('/a/shot.jpg')]);
      expect(payload.uris.single, startsWith('data:image/jpeg;base64,'));
      expect(payload.sentPaths, ['/a/shot.jpg']);
      expect(files.sides, isEmpty);
    });

    test('a photo over 4 MB is shrunk to a PNG at 1536 px', () async {
      final files = _Files(
        sizes: {'/a/big.jpg': 5 * _mb},
        shrunkTo: {1536: 3 * _mb},
      );
      final payload = await files.payload([_image('/a/big.jpg')]);
      expect(payload.uris.single, startsWith('data:image/png;base64,'));
      expect(files.sides, [1536]);
      expect(payload.sentPaths, ['/a/big.jpg']);
      expect(payload.unread, isEmpty);
    });

    test('when 1536 stays over 4 MB it tries 1024', () async {
      final files = _Files(
        sizes: {'/a/big.jpg': 5 * _mb},
        shrunkTo: {1536: 5 * _mb, 1024: 3 * _mb},
      );
      final payload = await files.payload([_image('/a/big.jpg')]);
      expect(files.sides, [1536, 1024]);
      expect(imageShrinkSides, [1536, 1024]);
      expect(payload.uris.single, startsWith('data:image/png;base64,'));
      expect(payload.sentPaths, ['/a/big.jpg']);
    });

    test('too big even at 1024', () async {
      final files = _Files(
        sizes: {'/a/big.jpg': 5 * _mb},
        shrunkTo: {1536: 6 * _mb, 1024: 5 * _mb},
      );
      final payload = await files.payload([_image('/a/big.jpg')]);
      expect(payload.uris, isEmpty);
      expect(payload.sentPaths, isEmpty);
      expect(payload.unread, {'/a/big.jpg': UnreadImageReason.tooLarge});
    });

    test('a 33 MB file is not even read', () async {
      final files = _Files(sizes: {'/a/huge.png': 33 * _mb});
      final payload = await files.payload([_image('/a/huge.png')]);
      expect(payload.unread, {'/a/huge.png': UnreadImageReason.tooLarge});
      expect(files.read, isEmpty);
      expect(maxSourceImageBytes, 32 * _mb);
    });

    test('a 48 MP photo is too large, not unreadable', () async {
      final files = _Files(
        sizes: {'/a/camera.jpg': 12 * _mb},
        declared: (width: 8000, height: 6000),
      );
      final payload = await files.payload([_image('/a/camera.jpg')]);
      expect(payload.unread, {'/a/camera.jpg': UnreadImageReason.tooLarge});
    });

    test('not an image the engine reads', () async {
      final files = _Files(sizes: {'/a/finto.png': 5 * _mb});
      final payload = await files.payload([_image('/a/finto.png')]);
      expect(payload.unread, {'/a/finto.png': UnreadImageReason.unreadable});
    });

    test('a missing file is unreadable', () async {
      final dir = Directory.systemTemp.createTempSync('payload_missing_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/sparita.png';
      final payload = await imagePayload([_image(path)]);
      expect(payload.unread, {path: UnreadImageReason.unreadable});
      expect(payload.uris, isEmpty);
    });

    test('a real small file is read from disk as it is', () async {
      final dir = Directory.systemTemp.createTempSync('payload_real_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/shot.png';
      File(path).writeAsBytesSync([1, 2, 3]);
      final payload = await imagePayload([_image(path)]);
      expect(payload.uris, ['data:image/png;base64,AQID']);
      expect(payload.sentPaths, [path]);
    });

    test('HEIC is a format reason', () async {
      final files = _Files(sizes: {'/a/foto.heic': 3 * _mb});
      final payload = await files.payload([_image('/a/foto.heic')]);
      expect(payload.unread, {'/a/foto.heic': UnreadImageReason.format});
      expect(files.read, isEmpty);
    });

    test('the fourth image is over the limit', () async {
      final files = _Files(
        sizes: {for (var i = 1; i <= 4; i++) '/a/$i.png': 3},
      );
      final payload = await files.payload([
        for (var i = 1; i <= 4; i++) _image('/a/$i.png'),
      ]);
      expect(payload.sentPaths, ['/a/1.png', '/a/2.png', '/a/3.png']);
      expect(payload.unread, {'/a/4.png': UnreadImageReason.tooMany});
    });

    test('files and links are not images', () async {
      final files = _Files(sizes: {'/a/note.md': 3});
      final payload = await files.payload(const [
        ChatAttachment(kind: AttachmentKind.file, value: '/a/note.md'),
        ChatAttachment(kind: AttachmentKind.link, value: 'https://x.y'),
      ]);
      expect(payload.uris, isEmpty);
      expect(payload.unread, isEmpty);
      expect(files.read, isEmpty);
    });
  });

  test('imageMime riconosce solo i formati che un modello vision accetta', () {
    expect(imageMime('/x/a.PNG'), 'image/png');
    expect(imageMime('/x/a.jpeg'), 'image/jpeg');
    expect(imageMime('/x/a.svg'), isNull);
    expect(imageMime('/x/senza_estensione'), isNull);
  });
}
