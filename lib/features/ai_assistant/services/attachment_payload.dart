import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../../core/services/logo_raster.dart';
import '../models/chat_composition.dart';
import '../models/unread_image.dart';
import 'project_file_io.dart';

/// Cap sul contenuto inlineato di un file di testo: il prompt non deve
/// esplodere; oltre questo, il file resta un riferimento per percorso.
const int maxInlinedFileBytes = 16 * 1024;

/// Cap sul peso di UNA immagine per il modello vision (base64 ~+33%).
const int maxImageBytes = 4 * 1024 * 1024;

/// Quante immagini al massimo viaggiano in un messaggio.
const int maxImagesPerMessage = 3;

/// The longest side a photo over [maxImageBytes] is shrunk to, in turn:
/// the first PNG within the cap leaves. A phone photo used to stay home.
const List<int> imageShrinkSides = [1536, 1024];

/// A file over this is not even read: «troppo grande», whatever it holds.
const int maxSourceImageBytes = 32 * 1024 * 1024;

/// The images of one message, ready for the model that reads them.
class ImagePayload {
  const ImagePayload({
    required this.uris,
    required this.sentPaths,
    required this.unread,
  });

  /// A message without images.
  static const none = ImagePayload(uris: [], sentPaths: [], unread: {});

  /// The data URIs, in the order the images were attached.
  final List<String> uris;

  /// The file of each of [uris], in the same order.
  final List<String> sentPaths;

  /// Every image left at home, with why, in the order it was attached.
  final Map<String, UnreadImageReason> unread;
}

/// Shrinks the encoded [bytes] to a PNG whose longest side is at most
/// [maxSide]; null when they cannot be decoded.
typedef ImageShrink = Future<Uint8List?> Function(Uint8List bytes, int maxSide);

/// The size the header of [bytes] declares; null when they are not an
/// image the engine knows.
typedef ImageDeclaredSize =
    Future<({int width, int height})?> Function(Uint8List bytes);

/// [ImageShrink] on `dart:ui`, through the logo importer's decoder: PNG,
/// JPEG, WebP and GIF (first frame), capped at its 40 MP.
Future<Uint8List?> shrinkWithLogoRaster(Uint8List bytes, int maxSide) async =>
    (await LogoRaster.decode(bytes, maxSide: maxSide))?.png;

/// Il MIME di un'immagine dal percorso, o null se l'estensione non è tra
/// quelle che un modello vision OpenAI-compatibile accetta davvero.
String? imageMime(String path) {
  final dot = path.lastIndexOf('.');
  final ext = dot >= 0 ? path.substring(dot + 1).toLowerCase() : '';
  return switch (ext) {
    'png' => 'image/png',
    'jpg' || 'jpeg' => 'image/jpeg',
    'webp' => 'image/webp',
    'gif' => 'image/gif',
    _ => null,
  };
}

String imageDataUri(String mime, List<int> bytes) =>
    'data:$mime;base64,${base64Encode(bytes)}';

/// Appende al prompt il CONTENUTO dei file di testo allegati: la chat
/// semplice non ha il tool read_file, quindi senza questo un file
/// allegato è solo un nome. Ciò che non è leggibile come testo (binario,
/// troppo grande, sparito) resta un riferimento, con una nota onesta —
/// mai un contenuto inventato o troncato in silenzio.
String inlineTextAttachments(
  String prompt,
  List<ChatAttachment> attachments, {
  required String? Function(String path) readText,
}) {
  final files = attachments.where((a) => a.kind == AttachmentKind.file);
  if (files.isEmpty) return prompt;
  final buf = StringBuffer(prompt);
  for (final a in files) {
    final text = readText(a.value);
    if (text == null) {
      buf.write(
        '\n\n[FILE ${a.value}: non leggibile come testo o oltre '
        '${maxInlinedFileBytes ~/ 1024} KB — riferito solo per percorso]',
      );
    } else {
      buf.write('\n\n--- FILE: ${a.value} ---\n$text\n--- FINE FILE ---');
    }
  }
  return buf.toString();
}

/// Il lettore reale per [inlineTextAttachments]: null se il file manca,
/// supera il cap, o non è UTF-8 (binario). La decodifica stretta È il
/// rilevatore di binari.
String? readTextForInline(String path) {
  try {
    final file = File(path);
    if (!file.existsSync() || file.lengthSync() > maxInlinedFileBytes) {
      return null;
    }
    // A link into `~/.brainiac` is not an attachment, and a token inside any
    // text never reaches the prompt.
    if (isOffLimitsToReaders(path)) return null;
    return scrubForModel(utf8.decode(file.readAsBytesSync()));
  } catch (_) {
    return null;
  }
}

/// Le immagini allegate pronte per il modello vision, coi cap applicati.
/// Ciò che resta a casa finisce in [ImagePayload.unread] col suo perché
/// (formato, troppe, illeggibile, troppo grande): chi chiama lo DICE.
///
/// Per immagine, nell'ordine: un formato che nessun modello legge; oltre
/// le [maxImagesPerMessage]; un file che manca; oltre
/// [maxSourceImageBytes] senza nemmeno leggerlo; entro [maxImageBytes]
/// com'è, col suo MIME; più pesante, rimpicciolita a ogni lato di
/// [imageShrinkSides] finché un PNG sta nel cap. Un'immagine che non si
/// decodifica è troppo grande se l'intestazione dichiara più pixel di
/// quanti se ne leggono, altrimenti illeggibile.
///
/// [sizeOf] e [readBytes] leggono il disco ([File] di default: null se il
/// file manca), [shrink] e [declaredSize] le immagini (`dart:ui`).
Future<ImagePayload> imagePayload(
  List<ChatAttachment> attachments, {
  int? Function(String path)? sizeOf,
  Uint8List? Function(String path)? readBytes,
  ImageShrink shrink = shrinkWithLogoRaster,
  ImageDeclaredSize declaredSize = LogoRaster.declaredSize,
}) async {
  final size = sizeOf ?? _fileSize;
  final read = readBytes ?? _fileBytes;
  final uris = <String>[];
  final sentPaths = <String>[];
  final unread = <String, UnreadImageReason>{};
  for (final a in attachments.where((a) => a.kind == AttachmentKind.image)) {
    final path = a.value;
    final mime = imageMime(path);
    if (mime == null) {
      unread[path] = UnreadImageReason.format;
      continue;
    }
    // A link into a token folder is no picture: its bytes would ride in the
    // prompt as a data URI.
    if (isOffLimitsToReaders(path)) {
      unread[path] = UnreadImageReason.unreadable;
      continue;
    }
    if (uris.length >= maxImagesPerMessage) {
      unread[path] = UnreadImageReason.tooMany;
      continue;
    }
    final length = size(path);
    if (length == null) {
      unread[path] = UnreadImageReason.unreadable;
      continue;
    }
    if (length > maxSourceImageBytes) {
      unread[path] = UnreadImageReason.tooLarge;
      continue;
    }
    final bytes = read(path);
    if (bytes == null) {
      unread[path] = UnreadImageReason.unreadable;
      continue;
    }
    if (bytes.length <= maxImageBytes) {
      uris.add(imageDataUri(mime, bytes));
      sentPaths.add(path);
      continue;
    }
    final fitted = await _fitted(bytes, shrink, declaredSize);
    final png = fitted.png;
    if (png == null) {
      unread[path] = fitted.why!;
    } else {
      uris.add(imageDataUri('image/png', png));
      sentPaths.add(path);
    }
  }
  return ImagePayload(uris: uris, sentPaths: sentPaths, unread: unread);
}

/// [bytes] as a PNG within [maxImageBytes], shrunk to each side of
/// [imageShrinkSides] in turn; or why not. A picture that decoded but
/// stays over the cap is too large; one that never decoded is too large
/// when its header declares more pixels than the decoder takes
/// ([LogoRaster.defaultMaxPixels], a 48 MP photo), else unreadable.
Future<({Uint8List? png, UnreadImageReason? why})> _fitted(
  Uint8List bytes,
  ImageShrink shrink,
  ImageDeclaredSize declaredSize,
) async {
  var decoded = false;
  for (final side in imageShrinkSides) {
    Uint8List? png;
    try {
      png = await shrink(bytes, side);
    } catch (_) {
      png = null;
    }
    if (png == null) break;
    decoded = true;
    if (png.length <= maxImageBytes) return (png: png, why: null);
  }
  if (decoded) return (png: null, why: UnreadImageReason.tooLarge);
  ({int width, int height})? declared;
  try {
    declared = await declaredSize(bytes);
  } catch (_) {
    declared = null;
  }
  final pixels = declared == null ? 0 : declared.width * declared.height;
  return (
    png: null,
    why: pixels > LogoRaster.defaultMaxPixels
        ? UnreadImageReason.tooLarge
        : UnreadImageReason.unreadable,
  );
}

/// The size of the file at [path], or null when it is not there.
int? _fileSize(String path) {
  try {
    final file = File(path);
    return file.existsSync() ? file.lengthSync() : null;
  } catch (_) {
    return null;
  }
}

/// The bytes of the file at [path], or null when they cannot be read.
Uint8List? _fileBytes(String path) {
  try {
    return File(path).readAsBytesSync();
  } catch (_) {
    return null;
  }
}
