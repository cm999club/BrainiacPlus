import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// L'app vera monta il cruscotto intero e non si prova in un widget test:
/// questa guardia tiene in `lib/main.dart` le righe che portano la lingua
/// scelta all'interfaccia. Senza, la scelta si salva e niente cambia.
void main() {
  test('main.dart wires the chosen language into the MaterialApp', () {
    final source = File('lib/main.dart').readAsStringSync();
    for (final wiring in [
      'ref.watch(appLanguageProvider).locale',
      'locale: locale,',
      'supportedLocales: AppLanguage.supportedLocales',
      'AppLocalizations.delegate',
      '...GlobalMaterialLocalizations.delegates',
      'resolveSystemLocale(systemLocales)',
    ]) {
      expect(source, contains(wiring), reason: wiring);
    }
  });
}
