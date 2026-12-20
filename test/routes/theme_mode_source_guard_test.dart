// Guardia: il tema del telefono scuro passa da themeModeForPlatform() nel
// MaterialApp di lib/main.dart. Se la riga si perde, la regola di themeModeFor
// resta solo nei test e il telefono torna chiaro su tema di sistema chiaro.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final source = File('lib/main.dart').readAsStringSync();
  // Il codice senza i commenti: la guardia non si accontenta di una frase.
  final code = source
      .split('\n')
      .where((line) => !line.trimLeft().startsWith('//'))
      .join('\n');

  test('il MaterialApp usa themeModeForPlatform() per themeMode', () {
    expect(
      RegExp(r'themeMode:\s*themeModeForPlatform\(\)').hasMatch(code),
      isTrue,
      reason:
          'themeMode deve venire da themeModeForPlatform(), non da una costante',
    );
  });

  test('il tema di sistema non è più scritto a mano nel MaterialApp', () {
    expect(code.contains('themeMode: ThemeMode.system'), isFalse);
  });
}
