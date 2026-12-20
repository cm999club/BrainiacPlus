/// Le immagini delle texture di un modello, decodificate con `dart:ui`:
/// l'unico pezzo del lettore dei modelli che non è Dart puro.
library;

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'model_finish.dart';

/// Il lato più lungo di una texture decodificata: i colori finiscono sui
/// vertici, di più non si vedrebbe.
const int kTextureSide = 256;

/// Decodifica [images] (PNG o JPEG) rimpicciolite a [kTextureSide], per
/// posto nella lista. Un'immagine che non si legge manca dal risultato: il
/// pezzo che la usa resta col suo colore base.
Future<Map<int, TexturePixels>> decodeModelTextures(
  List<Uint8List> images,
) async {
  final out = <int, TexturePixels>{};
  for (final (i, bytes) in images.indexed) {
    ui.Codec? codec;
    ui.Image? image;
    try {
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      final w = descriptor.width, h = descriptor.height;
      if (w <= 0 || h <= 0) {
        descriptor.dispose();
        buffer.dispose();
        continue;
      }
      final wide = w >= h;
      codec = await descriptor.instantiateCodec(
        targetWidth: wide && w > kTextureSide ? kTextureSide : null,
        targetHeight: !wide && h > kTextureSide ? kTextureSide : null,
      );
      image = (await codec.getNextFrame()).image;
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data != null) {
        out[i] = TexturePixels(
          image.width,
          image.height,
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
      }
      descriptor.dispose();
      buffer.dispose();
    } on Object {
      // Non è un'immagine che si legge: il pezzo resta senza texture.
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }
  return out;
}
