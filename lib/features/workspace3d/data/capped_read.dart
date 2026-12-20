/// Lettura di un file con un tetto ai byte.
///
/// Un file che qualcun altro può scrivere (un comando `run` di un agente,
/// un file scelto dalla persona) può pesare quanto vuole, e può crescere
/// tra un controllo della lunghezza e la lettura. Qui non si guarda la
/// lunghezza dichiarata: si legge al massimo un byte oltre il tetto,
/// qualunque cosa sia il file nel momento in cui lo si legge.
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// Il file pesa più di [maxBytes]. È una [FormatException]: chi già mette
/// da parte un file rovinato tratta così anche un file troppo grande. Il
/// messaggio è «più di N MB», da mettere fra parentesi dopo «è troppo
/// grande».
class FileTooLargeException extends FormatException {
  final int maxBytes;

  FileTooLargeException(this.maxBytes)
    : super('più di ${_describeBytes(maxBytes)}');
}

String _describeBytes(int bytes) => bytes >= 1048576 && bytes % 1048576 == 0
    ? '${bytes ~/ 1048576} MB'
    : '$bytes byte';

/// Quanto si chiede al file per volta: un file piccolo non costa un buffer
/// grande quanto il tetto.
const int _chunk = 1024 * 1024;

/// I byte di [file], al massimo [maxBytes]; oltre è un
/// [FileTooLargeException]. Sincrona, per chi legge già in modo sincrono.
/// Gli errori del file system ([FileSystemException]) passano così come
/// sono.
Uint8List readCappedSync(File file, int maxBytes) {
  RangeError.checkNotNegative(maxBytes, 'maxBytes');
  final raf = file.openSync();
  try {
    final out = BytesBuilder(copy: false);
    while (out.length <= maxBytes) {
      final chunk = raf.readSync(math.min(_chunk, maxBytes + 1 - out.length));
      if (chunk.isEmpty) break;
      out.add(chunk);
    }
    if (out.length > maxBytes) throw FileTooLargeException(maxBytes);
    return out.takeBytes();
  } finally {
    raf.closeSync();
  }
}

/// Come [readCappedSync], senza fermare l'isolate.
Future<Uint8List> readCapped(File file, int maxBytes) async {
  RangeError.checkNotNegative(maxBytes, 'maxBytes');
  final raf = await file.open();
  try {
    final out = BytesBuilder(copy: false);
    while (out.length <= maxBytes) {
      final chunk = await raf.read(math.min(_chunk, maxBytes + 1 - out.length));
      if (chunk.isEmpty) break;
      out.add(chunk);
    }
    if (out.length > maxBytes) throw FileTooLargeException(maxBytes);
    return out.takeBytes();
  } finally {
    await raf.close();
  }
}
