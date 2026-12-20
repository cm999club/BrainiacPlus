import 'package:brainiac_plus/core/project_recipes/catalogue.dart';
import 'package:brainiac_plus/core/project_recipes/plan_recipe.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('the slug a recipe may put in a shell command', () {
    test('lowercase, digits and underscores, starting with a letter', () {
      for (final ok in ['a', 'ledger_api', 'app2', 'a${'b' * 63}']) {
        expect(isValidRecipeSlug(ok), isTrue, reason: ok);
      }
    });

    test('anything else is refused', () {
      for (final bad in [
        '',
        'Ledger',
        '1ledger',
        '_ledger',
        'ledger-api',
        'ledger api',
        'x;touch pwn',
        r'a$(id)',
        'a`id`',
        'a&b',
        "a'b",
        'ledger\nrm',
        'ledger\n',
        'a${'b' * 64}',
      ]) {
        expect(isValidRecipeSlug(bad), isFalse, reason: bad);
      }
    });

    test('planRecipe refuses the same names', () {
      expect(
        () => planRecipe(
          recipeById('cli.python')!,
          slug: 'x;touch pwn',
          root: '/tmp',
        ),
        throwsA(isA<RecipePlanError>()),
      );
      expect(
        planRecipe(
          recipeById('cli.python')!,
          slug: 'ledger_api',
          root: '/tmp',
        ).slug,
        'ledger_api',
      );
    });
  });
}
