import 'package:brainiac_plus/features/dashboard/services/project_architect.dart';
import 'package:flutter_test/flutter_test.dart';

/// The JSON extraction under [parseProposal]: local models wrap, preface
/// and decorate their answers, and none of it may change what is read.
void main() {
  ProjectProposal? parse(String raw) =>
      parseProposal(raw, intent: 'x', recipes: offeredRecipes);

  group('estrazione JSON: robusta oltre la prima parentesi', () {
    test('un array dentro l\'oggetto non chiude prima del tempo', () {
      // Una regex «fino alla prima }» si romperebbe qui.
      final p = parse(
        '{"recipe": "api.fastapi", "features": ["a", "b {non un oggetto}"]}',
      );
      expect(p!.features, ['a', 'b {non un oggetto}']);
    });

    test('il recinto ```json si toglie', () {
      final p = parse('```json\n{"name": "app", "recipe": "api.fastapi"}\n```');
      expect(p!.name, 'app');
      expect(p.recipe.id, 'api.fastapi');
    });

    test('del testo prima e dopo il JSON non confonde l\'estrazione', () {
      final p = parse(
        'Ecco il piano:\n{"name": "app", "recipe": "web.vite-react"}\nFatto.',
      );
      expect(p!.recipe.id, 'web.vite-react');
    });

    test('nessun JSON leggibile è null, non un piano vuoto', () {
      expect(parse('mi dispiace, non ho capito'), isNull);
      expect(parse('{rotto'), isNull);
    });

    test('una graffa civetta VALIDA come JSON non inganna l\'estrazione', () {
      // {"nota": "formato"} è JSON valido di suo: preso alla cieca come
      // «il» risultato, darebbe una proposta vuota e sbagliata invece di
      // arrivare all'oggetto vero subito dopo.
      final p = parse(
        'Nota: {"nota": "formato"} {"name": "app", "recipe": "api.fastapi"}',
      );
      expect(p!.name, 'app');
      expect(p.recipeWasDefaulted, isFalse);
    });
  });
}
