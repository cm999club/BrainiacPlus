import 'package:brainiac_plus/core/services/engine_family.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every backend has one family: Qwen is in Ollama\'s', () {
    for (final b in LocalAiBackend.values) {
      expect(EngineFamily.of(b).backends, contains(b), reason: b.name);
      expect(
        EngineFamily.values.where((f) => f.backends.contains(b)),
        hasLength(1),
        reason: b.name,
      );
    }
    expect(EngineFamily.of(LocalAiBackend.llamacpp), EngineFamily.ollama);
  });

  test('where a backend is found: only Qwen names its family too', () {
    expect(
      [for (final b in LocalAiBackend.values) EngineFamily.placeOf(b)],
      unorderedEquals([
        'Ollama',
        'Ollama · Qwen',
        'DwarfStar (DS4)',
        'Personalizzato',
      ]),
    );
  });

  test('from an address: the place and the short name', () {
    const qwen = LocalAiPresets.llamacppBaseUrl;
    expect(EngineFamily.placeForUrl(qwen), 'Ollama · Qwen');
    expect(EngineFamily.labelForUrl(qwen), 'Ollama');
    const other = 'http://127.0.0.1:9000/v1';
    expect(EngineFamily.placeForUrl(other), LocalAiPresets.labelForUrl(other));
    expect(EngineFamily.labelForUrl(other), LocalAiPresets.labelForUrl(other));
  });
}
