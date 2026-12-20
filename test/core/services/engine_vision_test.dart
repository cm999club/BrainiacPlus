import 'package:brainiac_plus/core/services/engine_vision.dart';
import 'package:flutter_test/flutter_test.dart';

/// [v] says [declared] through [evidence].
void _expectVision(
  EngineVision v, {
  required bool? declared,
  required VisionEvidence evidence,
}) {
  expect(v.declared, declared);
  expect(v.evidence, evidence);
  expect(v.readsImages, declared == true);
}

void main() {
  // Every engine says in its own words whether it reads images; one that
  // says nothing reads text only (spec 2026-11-20-images-settings).
  group('fromOllamaShow', () {
    test('vision among the capabilities: it reads images', () {
      _expectVision(
        EngineVision.fromOllamaShow({
          'capabilities': ['completion', 'vision'],
        }),
        declared: true,
        evidence: VisionEvidence.ollamaCapabilities,
      );
    });

    test('a list without vision: text only, as declared', () {
      _expectVision(
        EngineVision.fromOllamaShow({
          'capabilities': ['completion', 'tools', 'thinking'],
        }),
        declared: false,
        evidence: VisionEvidence.ollamaCapabilities,
      );
    });

    test('no list: unknown, which reads as text only', () {
      for (final json in <Object?>[{}, null, 'nope']) {
        final v = EngineVision.fromOllamaShow(json);
        _expectVision(v, declared: null, evidence: VisionEvidence.none);
        expect(v, EngineVision.unknown, reason: '$json');
      }
    });
  });

  group('fromLlamaProps', () {
    test('modalities.vision true: it reads images', () {
      _expectVision(
        EngineVision.fromLlamaProps({
          'modalities': {'vision': true, 'audio': false},
        }),
        declared: true,
        evidence: VisionEvidence.llamaProps,
      );
    });

    test('modalities.vision false: text only, as declared', () {
      _expectVision(
        EngineVision.fromLlamaProps({
          'modalities': {'vision': false},
        }),
        declared: false,
        evidence: VisionEvidence.llamaProps,
      );
    });

    test('an older server without modalities: unknown', () {
      expect(
        EngineVision.fromLlamaProps({'default_generation_settings': {}}),
        EngineVision.unknown,
      );
      expect(EngineVision.fromLlamaProps(null), EngineVision.unknown);
      expect(
        EngineVision.fromLlamaProps({
          'modalities': {'vision': 'yes'},
        }),
        EngineVision.unknown,
      );
    });
  });

  group('fromModelsList', () {
    // DS4's `/v1/models` on 2026-11-20: deepseek-v4-flash, text only.
    test('input_modalities without image: text only, as declared', () {
      _expectVision(
        EngineVision.fromModelsList({
          'data': [
            {
              'id': 'deepseek-v4-flash',
              'architecture': {
                'input_modalities': ['text'],
              },
            },
          ],
        }, model: 'deepseek-v4-flash'),
        declared: false,
        evidence: VisionEvidence.inputModalities,
      );
    });

    test('input_modalities with image: it reads images', () {
      _expectVision(
        EngineVision.fromModelsList({
          'data': [
            {
              'id': 'deepseek-v4-flash',
              'architecture': {
                'input_modalities': ['text', 'image'],
              },
            },
          ],
        }, model: 'deepseek-v4-flash'),
        declared: true,
        evidence: VisionEvidence.inputModalities,
      );
    });

    test('llama-server lists multimodal among its capabilities', () {
      _expectVision(
        EngineVision.fromModelsList({
          'models': [
            {
              'name': 'qwen3.8-27b',
              'capabilities': ['completion', 'multimodal'],
            },
          ],
          'data': [
            {'id': 'qwen3.8-27b'},
          ],
        }, model: 'qwen3.8-27b'),
        declared: true,
        evidence: VisionEvidence.llamaModels,
      );
      _expectVision(
        EngineVision.fromModelsList({
          'models': [
            {
              'model': 'qwen3.8-27b',
              'capabilities': ['completion'],
            },
          ],
        }, model: 'qwen3.8-27b'),
        declared: false,
        evidence: VisionEvidence.llamaModels,
      );
    });

    test('two entries and none is the model: unknown', () {
      expect(
        EngineVision.fromModelsList({
          'data': [
            {
              'id': 'a',
              'architecture': {
                'input_modalities': ['text', 'image'],
              },
            },
            {
              'id': 'b',
              'architecture': {
                'input_modalities': ['text'],
              },
            },
          ],
        }, model: 'c'),
        EngineVision.unknown,
      );
    });

    test('the only entry is read, whatever its id', () {
      _expectVision(
        EngineVision.fromModelsList({
          'data': [
            {
              'id': 'served-under-another-name',
              'architecture': {
                'input_modalities': ['image', 'text'],
              },
            },
          ],
        }, model: 'mine'),
        declared: true,
        evidence: VisionEvidence.inputModalities,
      );
    });

    test('a list that says nothing: unknown', () {
      for (final json in <Object?>[
        null,
        {'data': []},
        {
          'data': [
            {'id': 'x'},
          ],
        },
        {'object': 'list'},
      ]) {
        expect(
          EngineVision.fromModelsList(json, model: 'x'),
          EngineVision.unknown,
          reason: '$json',
        );
      }
    });
  });
}
