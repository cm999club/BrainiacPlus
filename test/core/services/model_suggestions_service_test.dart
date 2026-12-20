import 'package:brainiac_plus/core/services/hardware_detection_service.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/model_suggestions_service.dart';
import 'package:flutter_test/flutter_test.dart';

OllamaModelInfo _entry({
  Set<LocalAiBackend>? backends,
  String name = 'x',
  int? vramMB = 1024,
  ModelRecommendationRating rating = ModelRecommendationRating.good,
}) => OllamaModelInfo(
  name: name,
  displayName: name.toUpperCase(),
  description: 'test entry',
  sizeGB: 1,
  vramRequiredMB: vramMB,
  tags: const [],
  rating: rating,
  reason: 'test',
  backends: backends,
);

void main() {
  group('OllamaModelInfo.availableFor', () {
    test('backends: null (unscoped) is available for every backend', () {
      final entry = _entry();
      expect(entry.availableFor(LocalAiBackend.ollama), isTrue);
      expect(entry.availableFor(LocalAiBackend.ds4), isTrue);
      expect(entry.availableFor(LocalAiBackend.custom), isTrue);
    });

    test('backends: {ds4} is available only for ds4', () {
      final entry = _entry(backends: {LocalAiBackend.ds4});
      expect(entry.availableFor(LocalAiBackend.ds4), isTrue);
      expect(entry.availableFor(LocalAiBackend.ollama), isFalse);
      expect(entry.availableFor(LocalAiBackend.custom), isFalse);
    });
  });

  group('ModelSuggestionsService catalog', () {
    final service = ModelSuggestionsService();

    test('getAllModels includes the three new DS4-scoped entries with honest '
        'null size/VRAM (no fabricated numbers)', () {
      final all = service.getAllModels();
      for (final name in ['deepseek-v4-flash', 'deepseek-v4-pro', 'glm-5.2']) {
        final entry = all.firstWhere(
          (m) => m.name == name,
          orElse: () => throw StateError('missing catalog entry: $name'),
        );
        expect(entry.sizeGB, isNull, reason: '$name sizeGB');
        expect(entry.vramRequiredMB, isNull, reason: '$name vramRequiredMB');
        expect(entry.backends, {LocalAiBackend.ds4}, reason: '$name backends');
      }
    });

    test(
      'existing (pre-DS4) entries default to available on every backend',
      () {
        final all = service.getAllModels();
        final mistral = all.firstWhere((m) => m.name == 'mistral:latest');
        expect(mistral.backends, isNull);
        expect(mistral.availableFor(LocalAiBackend.ollama), isTrue);
        expect(mistral.availableFor(LocalAiBackend.ds4), isTrue);
        expect(mistral.availableFor(LocalAiBackend.custom), isTrue);
        // Le dimensioni della libreria Ollama: prima 2,7 GB per un modello
        // da 4,4.
        expect(mistral.sizeGB, 4.4);
        expect(mistral.vramRequiredMB, 5120);
      },
    );

    test('nessun modello chiede meno memoria di quanto pesa: prima Mistral '
        '7B diceva 2 GB di RAM per 2,7 GB di file, e Llama 3.1 8B 3 GB '
        'per 4,7', () {
      for (final m in service.getAllModels()) {
        final size = m.sizeGB;
        final vram = m.vramRequiredMB;
        if (size == null || vram == null) continue;
        expect(
          vram,
          greaterThanOrEqualTo((size * 1024 * 0.93).round()),
          reason: '${m.name}: $vram MB per $size GB',
        );
      }
    });

    test('i modelli quantizzati a 4 bit non si dicono fp16, e nessuno è '
        '«installed» per decreto del catalogo', () {
      final all = service.getAllModels();
      OllamaModelInfo entry(String name) =>
          all.firstWhere((m) => m.name == name);
      expect(entry('qwen2.5-coder:14b').isQuantized, isTrue);
      expect(entry('qwen2.5-coder:14b').quantization, 'q4_K_M');
      expect(entry('codellama:13b').isQuantized, isTrue);
      expect(entry('codellama:13b').quantization, 'q4_0');
      for (final m in all) {
        expect(m.tags, isNot(contains('installed')), reason: m.name);
      }
    });

    test('getAllModelsRated rates a null-VRAM entry "good" with an honest '
        'reason, independent of the actual hardware detected', () async {
      final rated = await service.getAllModelsRated();
      final glm = rated.firstWhere((m) => m.name == 'glm-5.2');
      expect(glm.rating, ModelRecommendationRating.good);
      expect(glm.reason, contains('non dichiara'));
      expect(glm.sizeGB, isNull);
      expect(glm.vramRequiredMB, isNull);
      expect(glm.backends, {LocalAiBackend.ds4});
    });

    test(
      'getAllModelsRated preserves the DS4 backend scope through rating',
      () async {
        final rated = await service.getAllModelsRated();
        final names = rated.map((m) => m.name).toSet();
        expect(
          names,
          containsAll(['deepseek-v4-flash', 'deepseek-v4-pro', 'glm-5.2']),
        );
        for (final m in rated.where(
          (m) => [
            'deepseek-v4-flash',
            'deepseek-v4-pro',
            'glm-5.2',
          ].contains(m.name),
        )) {
          expect(m.backends, {LocalAiBackend.ds4});
        }
      },
    );
  });

  group('quanto sta comodo un modello', () {
    // Questa macchina: 121 GB di RAM, R9700 da 32 GB.
    final workstation = HardwareInfo(
      totalMemoryMB: 121 * 1024,
      cpuCores: 32,
      cpuModel: 'Ryzen 9 9950X3D',
      osName: 'linux',
      osVersion: '7.0',
      hasGpu: true,
      gpuMemoryMB: 32 * 1024,
    );
    final laptop = HardwareInfo(
      totalMemoryMB: 16 * 1024,
      cpuCores: 8,
      cpuModel: 'i7',
      osName: 'linux',
      osVersion: '7.0',
    );

    test('con una GPU il metro è la sua memoria: ci sta tutto, veloce', () {
      final (rating, reason) = ModelSuggestionsService.rateFit(
        16384,
        workstation,
      );
      expect(rating, ModelRecommendationRating.optimal);
      expect(reason, contains('GPU'));
    });

    test('un modello minuscolo non è «ideale» per una GPU da 32 GB: '
        'prima TinyLLaMA era il primo consiglio, «Perfect fit for your '
        '84GB»', () {
      final (rating, reason) = ModelSuggestionsService.rateFit(
        512,
        workstation,
      );
      expect(rating, ModelRecommendationRating.good);
      expect(reason, contains('Piccolo'));
    });

    test('oltre la VRAM ma nella RAM: gira, in parte sulla CPU', () {
      final (rating, reason) = ModelSuggestionsService.rateFit(
        40 * 1024,
        workstation,
      );
      expect(rating, ModelRecommendationRating.acceptable);
      expect(reason, contains('CPU'));
    });

    test('oltre la memoria: sconsigliato, e dice quanto serve', () {
      final (rating, reason) = ModelSuggestionsService.rateFit(
        200 * 1024,
        workstation,
      );
      expect(rating, ModelRecommendationRating.unsuitable);
      expect(reason, contains('200'));
    });

    test('senza GPU il metro resta la RAM', () {
      expect(
        ModelSuggestionsService.rateFit(4096, laptop).$1,
        ModelRecommendationRating.optimal,
      );
      expect(
        ModelSuggestionsService.rateFit(14 * 1024, laptop).$1,
        ModelRecommendationRating.minimal,
      );
    });

    test('a parità di voto viene prima il modello più capace che ci sta', () {
      final ordered = ModelSuggestionsService.byFit([
        _entry(name: 'tiny', vramMB: 512),
        _entry(
          name: 'big',
          vramMB: 16384,
          rating: ModelRecommendationRating.optimal,
        ),
        _entry(
          name: 'medium',
          vramMB: 8192,
          rating: ModelRecommendationRating.optimal,
        ),
      ]);

      expect(ordered.map((m) => m.name), ['big', 'medium', 'tiny']);
    });

    group('i modelli grandi del catalogo, sulla GPU da 32 GB', () {
      OllamaModelInfo entry(String name) =>
          ModelSuggestionsService().getAllModels().firstWhere(
            (m) => m.name == name,
            orElse: () => throw StateError('manca dal catalogo: $name'),
          );
      ModelRecommendationRating fit(String name) =>
          ModelSuggestionsService.rateFit(
            entry(name).vramRequiredMB!,
            workstation,
          ).$1;

      test('Llama 3.1 70B supera la GPU: prima era «Ideale — Sta tutto '
          'nella GPU» con 24 GB per un modello da 43', () {
        expect(fit('llama3.1:70b'), ModelRecommendationRating.acceptable);
      });

      test('Mistral Large usa il tag che Ollama conosce: «mistral:large» '
          'risponde 404', () {
        final names = ModelSuggestionsService().getAllModels().map(
          (m) => m.name,
        );
        expect(names, isNot(contains('mistral:large')));
        expect(names, contains('mistral-large:latest'));
        expect(
          fit('mistral-large:latest'),
          ModelRecommendationRating.acceptable,
        );
      });

      test('Llama 3.1 405B è sconsigliato, come dice la sua descrizione', () {
        expect(fit('llama3.1:405b'), ModelRecommendationRating.unsuitable);
      });

      test('i primi tre consigli stanno nella GPU', () {
        final rated = ModelSuggestionsService().getAllModels().map((m) {
          final rating = m.vramRequiredMB == null
              ? ModelRecommendationRating.good
              : ModelSuggestionsService.rateFit(
                  m.vramRequiredMB!,
                  workstation,
                ).$1;
          return _entry(name: m.name, vramMB: m.vramRequiredMB, rating: rating);
        }).toList();

        final top = ModelSuggestionsService.byFit(
          rated,
        ).take(3).map((m) => m.name);

        expect(top, isNot(contains('llama3.1:70b')));
        expect(top, isNot(contains('mistral-large:latest')));
      });
    });

    test('etichette in italiano, senza emoji', () {
      for (final r in ModelRecommendationRating.values) {
        final label = _entry(rating: r).ratingIcon;
        expect(label, matches(RegExp(r'^[A-Za-zÀ-ÿ ]+$')), reason: '$r');
      }
      expect(
        _entry(rating: ModelRecommendationRating.optimal).ratingIcon,
        'Ideale',
      );
    });
  });
}
