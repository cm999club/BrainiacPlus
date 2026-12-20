import 'package:brainiac_plus/core/project_recipes/app_type.dart';
import 'package:brainiac_plus/core/project_recipes/catalogue.dart';
import 'package:brainiac_plus/core/project_recipes/creative_recipes.dart';
import 'package:brainiac_plus/core/project_recipes/recipe.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:flutter_test/flutter_test.dart';

RecipeContext ctx({String description = '', List<String>? craftApps}) =>
    RecipeContext(
      slug: 'bar',
      name: 'Bar',
      description: description,
      dir: '/r/bar',
      craftApps: craftApps,
    );

void main() {
  const ids = [
    'creative.brand',
    'creative.video',
    'creative.photo',
    'creative.docs',
    'creative.cad',
    'creative.custom',
  ];

  test('six creative recipes, in order', () {
    expect(creativeRecipes.map((r) => r.id).toList(), ids);
    for (final id in ids) {
      expect(recipeById(id), isNotNull, reason: id);
    }
  });

  test('labels and apps as the spec says', () {
    final byId = {for (final r in creativeRecipes) r.id: r};
    expect(byId['creative.brand']!.label, 'Identità visiva');
    expect(byId['creative.brand']!.craftApps, [
      'vectorcraft',
      'photocraft',
      'designcraft',
    ]);
    expect(byId['creative.video']!.label, 'Video');
    expect(byId['creative.video']!.craftApps, [
      'filmcraft',
      'soundcraft',
      'effectcraft',
    ]);
    expect(byId['creative.photo']!.label, 'Fotografia');
    expect(byId['creative.photo']!.craftApps, ['lightcraft', 'photocraft']);
    expect(byId['creative.docs']!.label, 'Documenti e presentazioni');
    expect(byId['creative.docs']!.craftApps, [
      'wordcraft',
      'deckcraft',
      'pdfcraft',
      'gridcraft',
    ]);
    expect(byId['creative.cad']!.label, 'Disegno tecnico');
    expect(byId['creative.cad']!.craftApps, ['cadcraft']);
    expect(byId['creative.custom']!.label, 'Scegli tu le app');
    expect(byId['creative.custom']!.craftApps, isEmpty);
  });

  test('every craftApps id is an app of the suite', () {
    for (final r in creativeRecipes) {
      for (final id in r.craftApps) {
        final app = craftAppById(id);
        expect(app, isNotNull, reason: '${r.id}: $id');
        expect(app!.kind, CraftAppKind.app, reason: '${r.id}: $id');
      }
    }
  });

  test('only the first is recommended, and it is the type default', () {
    expect(recipesFor(AppType.creative).first.id, 'creative.brand');
    expect(defaultRecipeFor(AppType.creative)!.id, 'creative.brand');
    expect(creativeRecipes.where((r) => r.recommended).map((r) => r.id), [
      'creative.brand',
    ]);
  });

  test('files only: no steps, no tools, nothing to run', () {
    for (final r in creativeRecipes) {
      expect(r.type, AppType.creative, reason: r.id);
      expect(r.kind, ProjectKind.generic, reason: r.id);
      expect(r.shape, RunShape.none, reason: r.id);
      expect(r.steps, isEmpty, reason: r.id);
      expect(r.requires, isEmpty, reason: r.id);
      expect(r.verified, isTrue, reason: r.id);
      expect(r.run, isNull, reason: r.id);
      expect(r.build, isNull, reason: r.id);
      expect(r.test, isNull, reason: r.id);
      expect(r.verify, isNull, reason: r.id);
    }
  });

  test('agent notes and suggestions, exact', () {
    for (final r in creativeRecipes) {
      expect(
        r.agentNotes,
        'Progetto creativo: i file sorgente stanno in assets/<app>/, i file '
        'finiti in exports/. Lavora con le app collegate (strumenti '
        'mcp__<app>__*), percorsi assoluti dentro il progetto.',
        reason: r.id,
      );
      expect(r.suggestions, [
        'Scrivi il brief con me',
        'Apri le app del progetto',
        'Prepara la prima bozza',
      ], reason: r.id);
    }
  });

  test('creative.brand writes a folder per app, exports and the brief', () {
    final files = recipeById('creative.brand')!.files(ctx());
    expect(
      files.keys,
      containsAll([
        'README.md',
        'brief.md',
        'assets/vectorcraft/.gitkeep',
        'assets/photocraft/.gitkeep',
        'assets/designcraft/.gitkeep',
        'exports/.gitkeep',
        '.gitignore',
      ]),
    );
    expect(files['.gitignore'], contains('*.tmp'));
    expect(files['.gitignore'], contains('.~lock*'));
    expect(
      files['brief.md'],
      '# Brief\n\nCosa deve venire fuori, per chi, entro quando.\n',
    );
  });

  test('brief.md is the description when one is given', () {
    final files = recipeById(
      'creative.brand',
    )!.files(ctx(description: 'Un logo per il bar di Gino'));
    expect(files['brief.md'], 'Un logo per il bar di Gino\n');
  });

  test('the README names the apps only when there are some', () {
    final none = recipeById('creative.custom')!.files(ctx())['README.md']!;
    expect(none, isNot(contains('ArtCraft')));
    final some = recipeById('creative.brand')!.files(ctx())['README.md']!;
    expect(some, contains('`vectorcraft`, `photocraft`, `designcraft`'));
  });

  test('creative.custom has no assets folder of its own', () {
    final files = recipeById('creative.custom')!.files(ctx());
    expect(files.keys.where((k) => k.startsWith('assets/')), isEmpty);
    expect(files.keys, containsAll(['brief.md', 'exports/.gitkeep']));
  });

  test('the assets folders follow the apps chosen, not the preset', () {
    final custom = recipeById(
      'creative.custom',
    )!.files(ctx(craftApps: ['filmcraft']));
    expect(custom.keys, contains('assets/filmcraft/.gitkeep'));
    final brand = recipeById(
      'creative.brand',
    )!.files(ctx(craftApps: ['vectorcraft']));
    expect(brand.keys, contains('assets/vectorcraft/.gitkeep'));
    expect(brand.keys, isNot(contains('assets/photocraft/.gitkeep')));
    expect(brand.keys, isNot(contains('assets/designcraft/.gitkeep')));
  });

  test('non-creative recipes link no app by default', () {
    for (final r in recipeCatalogue) {
      if (r.type == AppType.creative) continue;
      expect(r.craftApps, isEmpty, reason: r.id);
    }
  });
}
