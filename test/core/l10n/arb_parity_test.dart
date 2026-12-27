import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Ogni lingua ha tutte le chiavi dell'italiano (la sorgente), nessuna in
/// più, nessuna vuota, e gli stessi segnaposto `{nome}`: una traduzione
/// che perde `{version}` non si vede finché qualcuno non apre la pagina.
void main() {
  Map<String, dynamic> arb(String locale) =>
      jsonDecode(File('lib/l10n/app_$locale.arb').readAsStringSync())
          as Map<String, dynamic>;

  Map<String, String> messages(Map<String, dynamic> raw) => {
    for (final e in raw.entries)
      if (!e.key.startsWith('@')) e.key: e.value as String,
  };

  final sourceArb = arb('it');
  final source = messages(sourceArb);

  // I segnaposto dichiarati nella sorgente (`@chiave.placeholders`): una
  // frase plurale o con `select` ha parole fra graffe che non lo sono.
  Set<String> declared(String key) {
    final meta = sourceArb['@$key'] as Map<String, dynamic>?;
    final placeholders = meta?['placeholders'] as Map<String, dynamic>?;
    return placeholders?.keys.toSet() ?? const {};
  }

  test('every placeholder in app_it.arb is declared', () {
    for (final key in source.keys) {
      final used = RegExp(
        r'\{(\w+)\}',
      ).allMatches(source[key]!).map((m) => m.group(1)!).toSet();
      final names = declared(key);
      if (names.isEmpty) {
        expect(used, isEmpty, reason: key);
      }
    }
  });

  // `jsonDecode` tiene l'ultima di due chiavi uguali, in silenzio: la pagina
  // che usava la prima cambia testo. Le chiavi si contano sul file.
  for (final locale in ['it', 'en', 'es', 'pt', 'zh']) {
    test('app_$locale.arb has no key twice', () {
      final keys = RegExp(r'^ {0,2}"([^"]+)":', multiLine: true)
          .allMatches(File('lib/l10n/app_$locale.arb').readAsStringSync())
          .map((m) => m.group(1)!)
          .toList();
      final seen = <String>{};
      expect(keys.where((k) => !seen.add(k)), isEmpty);
      expect(seen, arb(locale).keys.toSet());
    });
  }

  for (final locale in ['en', 'es', 'pt', 'zh']) {
    test('app_$locale.arb matches app_it.arb', () {
      final target = messages(arb(locale));
      expect(target.keys.toSet(), source.keys.toSet());
      for (final key in source.keys) {
        expect(target[key]!.trim(), isNotEmpty, reason: '$locale: $key');
        for (final name in declared(key)) {
          expect(
            target[key],
            contains('{$name'),
            reason: '$locale: $key loses {$name}',
          );
        }
      }
    });
  }
}
