import 'package:brainiac_plus/features/craft_apps/craft_categories.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('categorie delle app della suite', () {
    test('ogni app della suite ha una categoria, e la tabella non ha '
        'id estranei', () {
      expect(
        kCraftCategoryByApp.keys,
        unorderedEquals(craftSuite.map((app) => app.id)),
      );
    });

    test('la tabella assegna le 12 app come da catalogo', () {
      expect(kCraftCategoryByApp, {
        'photocraft': CraftCategory.images,
        'vectorcraft': CraftCategory.images,
        'lightcraft': CraftCategory.images,
        'effectcraft': CraftCategory.images,
        'gridcraft': CraftCategory.images,
        'filmcraft': CraftCategory.videoAudio,
        'soundcraft': CraftCategory.videoAudio,
        'designcraft': CraftCategory.design,
        'pdfcraft': CraftCategory.documents,
        'wordcraft': CraftCategory.documents,
        'deckcraft': CraftCategory.documents,
        'cadcraft': CraftCategory.threeD,
      });
    });

    test('craftCategoryOf legge la tabella', () {
      for (final app in craftSuite) {
        expect(
          craftCategoryOf(app),
          kCraftCategoryByApp[app.id],
          reason: app.id,
        );
      }
    });

    test('un\'app che la tabella non conosce cade in Altro', () {
      const community = CraftApp(
        id: 'solidcraft',
        name: 'SolidCraft',
        labelIt: 'Modellazione',
        repo: 'io.tangencylabs/solidcraft',
        community: true,
      );
      expect(craftCategoryOf(community), CraftCategory.other);
      expect(craftCategoryOf(craftLauncher), CraftCategory.other);
    });

    test('le etichette sono in italiano, nell\'ordine dei filtri', () {
      expect(CraftCategory.values.map((c) => c.label), [
        'Immagini',
        'Video e audio',
        'Design',
        'Documenti',
        '3D e CAD',
        'Altro',
      ]);
    });
  });
}
