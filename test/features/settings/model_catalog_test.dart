import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/model_suggestions_service.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/settings/services/model_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

OllamaModelInfo catalogEntry(String name) => OllamaModelInfo(
  name: name,
  displayName: name,
  description: 'catalog',
  sizeGB: 4,
  vramRequiredMB: 4000,
  tags: const ['chat'],
  rating: ModelRecommendationRating.good,
  reason: 'fits',
);

OllamaModel serverModel(String name, {int bytes = 14325115392}) => OllamaModel(
  name: name,
  sizeBytes: bytes,
  modifiedAt: DateTime(2026, 7, 10),
);

void main() {
  group('ModelCatalog.mergeWithInstalled', () {
    test('models reported by the server but absent from the catalog are '
        'prepended as installed entries', () {
      final merged = ModelCatalog.mergeWithInstalled(
        [catalogEntry('mistral:7b')],
        [serverModel('bartowski/Mistral-Small-24B-Instruct-2501-GGUF:Q4_K_M')],
      );

      expect(
        merged.first.name,
        'bartowski/Mistral-Small-24B-Instruct-2501-GGUF:Q4_K_M',
      );
      expect(merged.first.tags, contains('installed'));
      expect(merged.first.sizeGB, closeTo(13.34, 0.01));
      expect(merged.map((m) => m.name), contains('mistral:7b'));
    });

    test('server models already in the catalog are not duplicated', () {
      final merged = ModelCatalog.mergeWithInstalled(
        [catalogEntry('mistral:7b')],
        [serverModel('mistral:7b')],
      );

      expect(merged.where((m) => m.name == 'mistral:7b'), hasLength(1));
    });

    test('empty server list leaves the catalog untouched', () {
      final catalog = [catalogEntry('a'), catalogEntry('b')];
      final merged = ModelCatalog.mergeWithInstalled(catalog, const []);

      expect(merged.map((m) => m.name), ['a', 'b']);
    });

    test('installedNames exposes the set of server-reported names', () {
      final names = ModelCatalog.installedNames([
        serverModel('x'),
        serverModel('y'),
      ]);
      expect(names, {'x', 'y'});
    });

    test('an installed model with unknown size (e.g. DS4, whose /v1/models '
        'reports no size field) synthesizes honest nulls, not 0/0.0', () {
      final merged = ModelCatalog.mergeWithInstalled(const [], [
        OllamaModel(
          name: 'deepseek-v4-flash',
          modifiedAt: DateTime(2026, 7, 24),
        ),
      ]);

      expect(merged.first.sizeGB, isNull);
      expect(merged.first.vramRequiredMB, isNull);
    });

    test(
      'an installed model with a known size still divides to GB (unchanged)',
      () {
        final merged = ModelCatalog.mergeWithInstalled(const [], [
          serverModel('mistral:7b', bytes: 2147483648),
        ]);

        expect(merged.first.sizeGB, 2.0);
        // VRAM is still unknown for any auto-detected model regardless of size.
        expect(merged.first.vramRequiredMB, isNull);
      },
    );

    test('ogni modello Ollama del catalogo, una volta scaricato, è una riga '
        'sola e risulta installato: Ollama elenca «mistral-large» come '
        '«mistral-large:latest», e la tendina lo mostrava due volte', () {
      final catalog = ModelSuggestionsService()
          .getAllModels()
          .where((m) => m.availableFor(LocalAiBackend.ollama))
          .toList();
      for (final m in catalog) {
        // Il nome con cui `ollama list` lo riporta dopo il pull.
        final listed = m.name.contains(':') ? m.name : '${m.name}:latest';
        final installed = [serverModel(listed)];

        final merged = ModelCatalog.mergeWithInstalled(catalog, installed);

        expect(merged, hasLength(catalog.length), reason: m.name);
        expect(
          ModelCatalog.installedNames(installed),
          contains(m.name),
          reason: m.name,
        );
      }
    });
  });

  group('ModelCatalog.isInstalled', () {
    test('Ollama sottintende :latest — «qwen3» e «qwen3:latest» sono lo '
        'stesso modello', () {
      final installed = {'qwen3:latest', 'qwen2.5-coder:32b-instruct-q4_K_M'};

      expect(ModelCatalog.isInstalled('qwen3', installed), isTrue);
      expect(ModelCatalog.isInstalled('qwen3:latest', installed), isTrue);
      expect(
        ModelCatalog.isInstalled(
          'qwen2.5-coder:32b-instruct-q4_K_M',
          installed,
        ),
        isTrue,
      );
      expect(ModelCatalog.isInstalled('qwen2.5-coder', installed), isFalse);
    });
  });

  group('ModelCatalog.missingFromServer', () {
    test('il modello salvato che il server non ha: le risposte falliscono, '
        'e la pagina mostrava il nome senza dirlo', () {
      expect(
        ModelCatalog.missingFromServer(
          'bartowski/Mistral-Small-24B-Instruct-2501-GGUF:Q4_K_M',
          [serverModel('qwen3:32b')],
        ),
        isTrue,
      );
    });

    test('un elenco vuoto non prova niente: è anche quello che si legge '
        'quando il server non risponde', () {
      expect(ModelCatalog.missingFromServer('qwen3:32b', const []), isFalse);
    });

    test('nessun modello salvato non è un modello mancante', () {
      expect(
        ModelCatalog.missingFromServer(null, [serverModel('qwen3:32b')]),
        isFalse,
      );
      expect(
        ModelCatalog.missingFromServer('  ', [serverModel('qwen3:32b')]),
        isFalse,
      );
    });

    test('installato: niente da segnalare', () {
      expect(
        ModelCatalog.missingFromServer('qwen3', [serverModel('qwen3:latest')]),
        isFalse,
      );
    });
  });

  // Il pallino della scheda AI e la nota della testata leggono la stessa
  // regola: prima stava solo nella testata, e il pallino diceva «attivo»
  // mentre la testata diceva che il modello di riserva mancava.
  group('ModelCatalog.fallbackMissing', () {
    LocalAiTarget target(String preset, {String? model, String? endpoint}) =>
        LocalAiPresets.resolve(
          presetId: preset,
          customEndpoint: endpoint,
          ollamaModel: model,
        );

    test('nessun modello di riserva: Ollama riceverebbe il nome del modello '
        'primario, che non ha', () {
      expect(
        ModelCatalog.fallbackMissing(target('ds4'), [serverModel('qwen3:32b')]),
        isTrue,
      );
      expect(
        ModelCatalog.fallbackMissing(target('llamacpp', model: ' '), const []),
        isTrue,
      );
    });

    test('il modello di riserva è installato: niente da segnalare', () {
      expect(
        ModelCatalog.fallbackMissing(target('ds4', model: 'qwen3:32b'), [
          serverModel('qwen3:32b'),
        ]),
        isFalse,
      );
    });

    test('il modello di riserva non è nell\'elenco di Ollama: manca', () {
      expect(
        ModelCatalog.fallbackMissing(target('llamacpp', model: 'missing:1b'), [
          serverModel('qwen3:32b'),
        ]),
        isTrue,
      );
    });

    test('un elenco vuoto non prova niente', () {
      expect(
        ModelCatalog.fallbackMissing(
          target('ds4', model: 'qwen3:32b'),
          const [],
        ),
        isFalse,
      );
    });

    test('Ollama ha DS4 come riserva, e Personalizzato nessuna: la regola '
        'non li riguarda', () {
      expect(
        ModelCatalog.fallbackMissing(target('ollama', model: 'qwen3:32b'), [
          serverModel('other:1b'),
        ]),
        isFalse,
      );
      expect(
        ModelCatalog.fallbackMissing(
          target('custom', endpoint: 'http://10.0.0.5:8000'),
          [serverModel('other:1b')],
        ),
        isFalse,
      );
    });
  });
}
