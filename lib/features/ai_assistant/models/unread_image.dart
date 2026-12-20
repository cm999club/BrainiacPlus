/// Why an attached image did not reach a model (spec
/// 2026-11-20-images-settings, phase 3): the chat says it under the image,
/// and the model is told the same in a note.
///
/// Pure Dart. A message keeps the reason, never the words: the label is
/// computed when it is shown, so a change of copy never rewrites history.
library;

/// One reason per image left at home.
enum UnreadImageReason {
  /// Nobody reads images: no reader is set, and the chat engine does not
  /// declare that it reads them.
  noReader,

  /// The reader set in Ollama declares text only.
  readerTextOnly,

  /// Not a format a model reads (HEIC, TIFF, BMP, SVG…).
  format,

  /// Past the images one message carries.
  tooMany,

  /// Missing, unreadable, or not an image the engine can decode.
  unreadable,

  /// Too big to send, even shrunk; or too big to be read at all.
  tooLarge,
}

/// What the chat writes under an image that stayed at home, for [path]:
/// «Immagine non letta: formato HEIC». The cap of [UnreadImageReason.tooMany]
/// is `maxImagesPerMessage` of the payload (a test keeps them equal).
String unreadImageLabel(UnreadImageReason reason, String path) =>
    switch (reason) {
      UnreadImageReason.noReader => 'Immagine non letta: nessun lettore',
      UnreadImageReason.readerTextOnly =>
        'Immagine non letta: il lettore legge solo testo',
      UnreadImageReason.format =>
        'Immagine non letta: formato ${_extension(path) ?? 'sconosciuto'}',
      UnreadImageReason.tooMany =>
        'Immagine non letta: oltre le 3 per messaggio',
      UnreadImageReason.unreadable => 'Immagine non letta: file illeggibile',
      UnreadImageReason.tooLarge => 'Immagine non letta: troppo grande',
    };

/// The extension of the file name in [path], in capitals («HEIC»); null
/// when the name has none (a dot in a folder name does not count).
String? _extension(String path) {
  final name = path.substring(path.lastIndexOf('/') + 1);
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return null;
  return name.substring(dot + 1).toUpperCase();
}
