import 'dart:ui' show Color;

import 'package:brainiac_plus/features/craft_apps/craft_colors.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('colore delle app della suite', () {
    test('la tabella ha i valori di catalogo, una voce per app', () {
      expect(kCraftCatalogueColours, {
        'photocraft': 0xFF2F7BF5,
        'vectorcraft': 0xFFE8573F,
        'filmcraft': 0xFF8B5CF6,
        'lightcraft': 0xFFF2A516,
        'pdfcraft': 0xFFE8204F,
        'effectcraft': 0xFFE0368F,
        'designcraft': 0xFF7BB51C,
        'wordcraft': 0xFF3F5FE0,
        'soundcraft': 0xFF1FA5C9,
        'deckcraft': 0xFFF07A1E,
        'cadcraft': 0xFF3EA6E8,
        'gridcraft': 0xFF1F9D55,
      });
    });

    test('le chiavi della tabella sono esattamente le app della suite', () {
      expect(
        kCraftCatalogueColours.keys,
        unorderedEquals(craftSuite.map((app) => app.id)),
      );
    });

    test(
      'ogni app della suite ha un colore suo, non l\'accento di riserva',
      () {
        final colors = <Color>{};
        for (final app in craftSuite) {
          final color = craftAppColor(app);
          expect(
            color,
            Color(kCraftCatalogueColours[app.id]!),
            reason: '${app.id} prende il colore dalla tabella',
          );
          // Il valore letterale dell'accento HUD (F4634E), non la costante che
          // il codice usa: se qualcuno la cambiasse, questo test lo direbbe.
          expect(color, isNot(const Color(0xFFF4634E)));
          colors.add(color);
        }
        expect(colors, hasLength(craftSuite.length), reason: 'tutti diversi');
      },
    );

    test('il colore dal catalogo del Launcher vince sulla tabella', () {
      const fromLauncher = CraftApp(
        id: 'photocraft',
        name: 'PhotoCraft',
        labelIt: 'Fotoritocco',
        repo: 'storytold/photocraft',
        color: 0xFF010203,
      );
      expect(craftAppColor(fromLauncher), const Color(0xFF010203));
    });

    test('senza colore né voce in tabella vale l\'accento dell\'HUD', () {
      const unknown = CraftApp(
        id: 'futurecraft',
        name: 'FutureCraft',
        labelIt: 'Prova',
        repo: 'storytold/futurecraft',
      );
      expect(craftAppColor(unknown), const Color(0xFFF4634E));
    });

    test('un colore del Launcher anche per un\'app fuori tabella', () {
      const unknown = CraftApp(
        id: 'futurecraft',
        name: 'FutureCraft',
        labelIt: 'Prova',
        repo: 'storytold/futurecraft',
        color: 0xFF112233,
      );
      expect(craftAppColor(unknown), const Color(0xFF112233));
    });
  });
}
