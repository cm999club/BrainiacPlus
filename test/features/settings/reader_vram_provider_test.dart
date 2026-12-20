// How much memory each image reader really takes on this machine (spec
// 2026-11-20-images-settings, «Modello dei dati»): Ollama's own figure for a
// loaded reader (`/api/ps` size, with its context), the largest seen, kept
// across restarts. It replaces the catalog's estimate on the reader rows.
import 'dart:convert';

import 'package:brainiac_plus/core/services/ollama_admin.dart';
import 'package:brainiac_plus/features/settings/providers/reader_vram_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A model as Ollama lists it: [vision] or text only, loaded with [total]
/// bytes of which [gpu] on the GPU, or not loaded.
OllamaInstalledModel _model(
  String name, {
  bool vision = true,
  int? total,
  int? gpu,
}) => OllamaInstalledModel(
  name: name,
  sizeBytes: 8021618941,
  capabilities: ['completion', if (vision) 'vision'],
  loadedVramBytes: gpu,
  loadedTotalBytes: total,
);

Future<ReaderVram> _loaded(ProviderContainer c) async {
  final notifier = c.read(readerVramProvider.notifier);
  await notifier.loaded;
  return notifier;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a loaded reader is measured, and the measure is saved', () async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final vram = await _loaded(c);

    vram.record([_model('gemma4:12b', total: 10737418240, gpu: 10737418240)]);

    expect(c.read(readerVramProvider), {
      'gemma4:12b': const ReaderMeasure(
        totalBytes: 10737418240,
        gpuBytes: 10737418240,
      ),
    });
    await vram.saved;
    final prefs = await SharedPreferences.getInstance();
    expect(jsonDecode(prefs.getString(kReaderVramPrefsKey)!), {
      'gemma4:12b': {'total': 10737418240, 'gpu': 10737418240},
    });
    expect(kReaderVramPrefsKey, 'image_reader_vram_v1');
  });

  test(
    'the largest seen stays: a smaller load later does not shrink it',
    () async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final vram = await _loaded(c);

      vram.record([_model('gemma4:12b', total: 10737418240, gpu: 10737418240)]);
      vram.record([_model('gemma4:12b', total: 9663676416, gpu: 9663676416)]);
      expect(
        c.read(readerVramProvider)['gemma4:12b'],
        const ReaderMeasure(totalBytes: 10737418240, gpuBytes: 10737418240),
      );

      // A larger one, half on the CPU beside DS4: its own GPU share with it.
      vram.record([_model('gemma4:12b', total: 11811160064, gpu: 5368709120)]);
      expect(
        c.read(readerVramProvider)['gemma4:12b'],
        const ReaderMeasure(totalBytes: 11811160064, gpuBytes: 5368709120),
      );
    },
  );

  test('a text-only model and an unloaded one are not measured', () async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final vram = await _loaded(c);

    vram.record([
      _model('qwen3:32b', vision: false, total: 21474836480, gpu: 21474836480),
      _model('qwen3-vl:4b'),
      _model('glm-ocr:q8_0', total: 0, gpu: 0),
    ]);
    vram.record(null);

    expect(c.read(readerVramProvider), isEmpty);
    await vram.saved;
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(kReaderVramPrefsKey), isNull);
  });

  test('a new start reads the saved measures back', () async {
    final first = ProviderContainer();
    final vram = await _loaded(first);
    vram.record([_model('qwen3-vl:4b', total: 7516192768, gpu: 5368709120)]);
    await vram.saved;
    first.dispose();

    final second = ProviderContainer();
    addTearDown(second.dispose);
    await _loaded(second);
    expect(second.read(readerVramProvider), {
      'qwen3-vl:4b': const ReaderMeasure(
        totalBytes: 7516192768,
        gpuBytes: 5368709120,
      ),
    });
  });

  test('a corrupt entry is no measure, and nothing throws', () async {
    SharedPreferences.setMockInitialValues({kReaderVramPrefsKey: '{not json'});
    final c = ProviderContainer();
    addTearDown(c.dispose);
    await _loaded(c);
    expect(c.read(readerVramProvider), isEmpty);

    SharedPreferences.setMockInitialValues({
      kReaderVramPrefsKey: jsonEncode({
        'gemma4:12b': {'total': 'many', 'gpu': 1},
        'qwen3-vl:4b': {'total': 7516192768, 'gpu': 7516192768},
      }),
    });
    final again = ProviderContainer();
    addTearDown(again.dispose);
    await _loaded(again);
    expect(again.read(readerVramProvider), {
      'qwen3-vl:4b': const ReaderMeasure(
        totalBytes: 7516192768,
        gpuBytes: 7516192768,
      ),
    });
  });

  test('the measures outlive the page that took them', () async {
    expect(
      readerVramProvider,
      isA<NotifierProvider<ReaderVram, Map<String, ReaderMeasure>>>(),
    );
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final vram = await _loaded(c);
    vram.record([_model('gemma4:12b', total: 10737418240, gpu: 10737418240)]);
    // Nobody listens: an autoDispose provider would have let go by now.
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(c.read(readerVramProvider), hasLength(1));
  });
}
