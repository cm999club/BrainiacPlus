import 'package:brainiac_plus/core/theme/brand.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('markBytes decodifica a un PNG reale, non a byte spezzati', () {
    // Guardia contro una modifica futura a brand.dart che tronchi la
    // stringa base64 concatenata su più righe — succederebbe in
    // silenzio (base64Decode non lancia su un troncamento che lascia
    // comunque una lunghezza multipla di 4) e la finestra Linux
    // userebbe l'icona di icon.png generata da QUESTI byte.
    final bytes = Brand.markBytes;

    expect(bytes.length, greaterThan(1000));
    // Firma PNG: 8 byte fissi all'inizio di ogni file .png valido.
    const pngSignature = [137, 80, 78, 71, 13, 10, 26, 10];
    expect(bytes.take(8).toList(), pngSignature);
  });
}
