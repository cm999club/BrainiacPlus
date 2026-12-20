import 'package:brainiac_plus/core/model_catalog/image_catalog.dart';
import 'package:brainiac_plus/core/model_catalog/model_catalog_entry.dart';
import 'package:brainiac_plus/core/services/model_brand.dart';
import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:flutter_test/flutter_test.dart';

/// The catalog is written by hand, so these rules keep it honest: every
/// file pinned and verifiable, no gated download, no MLX tag on a machine
/// that cannot run it, the exclusions the design decided.
void main() {
  test('the catalog is not empty and has readers and recipes', () {
    expect(readerEntries, isNotEmpty);
    expect(recipeEntries, isNotEmpty);
  });

  test('every entry has https sources and its check date: the catalog\'s, '
      'or a later day for an entry added since', () {
    final day = RegExp(r'^\d{4}-\d{2}-\d{2}$');
    final catalogDay = DateTime.parse(imageCatalogCheckedOn);
    for (final e in imageCatalog) {
      expect(e.sources, isNotEmpty, reason: e.id);
      for (final s in e.sources) {
        expect(Uri.parse(s).scheme, 'https', reason: '${e.id}: $s');
      }
      expect(day.hasMatch(e.checkedOn), isTrue, reason: e.id);
      expect(
        DateTime.parse(e.checkedOn).isBefore(catalogDay),
        isFalse,
        reason: e.id,
      );
    }
  });

  test('Wan 2.2 TI2V 5B makes video from text, with the files of '
      "ComfyUI's own workflow, checked on the day it came in", () {
    final wan = catalogEntryById('wan22-ti2v-5b')!;
    expect(wan.runtime, ModelRuntime.comfyui);
    expect(wan.job, ImageJob.makeImages);
    expect(wan.purpose, ModelPurpose.textToVideo);
    expect(
      [for (final f in wan.files) '${f.folder}/${f.path}'],
      [
        'diffusion_models/wan22/wan2.2_ti2v_5B_fp16.safetensors',
        'text_encoders/umt5_xxl_fp8_e4m3fn_scaled.safetensors',
        'vae/wan2.2_vae.safetensors',
      ],
    );
    expect(wan.checkedOn, '2026-11-23');
  });

  test('every entry names its licence', () {
    for (final e in imageCatalog) {
      expect(e.licence.name.trim(), isNotEmpty, reason: e.id);
    }
  });

  test('every file is pinned', () {
    final revision = RegExp(r'^[0-9a-f]{40}$');
    final sha256 = RegExp(r'^[0-9a-f]{64}$');
    for (final e in imageCatalog) {
      for (final f in e.files) {
        final why = '${e.id}: ${f.repoPath}';
        expect(revision.hasMatch(f.revision), isTrue, reason: why);
        expect(sha256.hasMatch(f.sha256), isTrue, reason: why);
        expect(f.bytes, greaterThan(0), reason: why);
        expect(f.url.host, 'huggingface.co', reason: why);
        expect(f.url.path, contains('/resolve/${f.revision}/'), reason: why);
      }
    }
  });

  test('only .safetensors or .gguf, in a known folder, never ..', () {
    for (final e in imageCatalog) {
      for (final f in e.files) {
        final why = '${e.id}: ${f.folder}/${f.path}';
        final ext = allowedModelExtensions.where(f.path.endsWith).toList();
        expect(ext, hasLength(1), reason: why);
        expect(f.repoPath.endsWith(ext.single), isTrue, reason: why);
        expect(allowedModelFolders.contains(f.folder), isTrue, reason: why);
        for (final p in [f.path, f.repoPath]) {
          expect(p.split('/'), isNot(contains('..')), reason: why);
          expect(p.startsWith('/'), isFalse, reason: why);
        }
      }
    }
  });

  test('no gated download', () {
    for (final e in imageCatalog) {
      if (e.licence.gated) expect(e.files, isEmpty, reason: e.id);
    }
  });

  test('a shared file is the same file wherever it appears', () {
    final byKey = <String, ModelFile>{};
    for (final e in imageCatalog) {
      for (final f in e.files) {
        final key = f.sharedKey;
        if (key == null) continue;
        final first = byKey.putIfAbsent(key, () => f);
        expect(f.sha256, first.sha256, reason: '$key in ${e.id}');
        expect(f.bytes, first.bytes, reason: '$key in ${e.id}');
      }
    }
    expect(byKey.keys, containsAll(['qwen_3_4b', 'flux_ae']));
  });

  test('Ollama readers carry a tag and no files, and no cloud, MLX, nvfp4 or '
      'mxfp8 tag', () {
    for (final e in imageCatalog.where(
      (e) => e.runtime == ModelRuntime.ollama,
    )) {
      expect(e.ollamaTag, isNotNull, reason: e.id);
      expect(e.files, isEmpty, reason: e.id);
      final tag = e.ollamaTag!;
      expect(e.isCloud, isFalse, reason: tag);
      for (final variant in ['mlx', 'nvfp4', 'mxfp8']) {
        expect(tag.toLowerCase(), isNot(contains(variant)), reason: tag);
      }
      expect(e.downloadBytes, greaterThan(0), reason: e.id);
      expect(e.downloadBytes, e.weightsBytes, reason: e.id);
    }
  });

  test('a recipe downloads what its files weigh', () {
    for (final e in recipeEntries.where((e) => e.files.isNotEmpty)) {
      final sum = e.files.fold<int>(0, (n, f) => n + f.bytes);
      expect(e.downloadBytes, sum, reason: e.id);
      expect(e.weightsBytes, sum, reason: e.id);
    }
  });

  test('ids are unique', () {
    final ids = imageCatalog.map((e) => e.id).toList();
    expect(ids.toSet(), hasLength(ids.length));
  });

  test('the exclusions', () {
    expect(catalogEntryById('llama3.2-vision-11b')!.licence.euExcluded, isTrue);
    expect(catalogEntryById('flux3-image-klein')!.licence.gated, isTrue);
    expect(
      catalogEntryById('flux1-dev-q6k-gguf')!.licence.use,
      LicenceUse.nonCommercial,
    );
    expect(
      catalogEntryById('qwen3.8-27b')!.sameWeightsAs,
      'llamacpp:qwen3.8-27b',
    );
    expect(catalogEntryById('qwen2.5vl-7b')!.suggest, isFalse);
    expect(catalogEntryById('minicpm-v-8b')!.suggest, isFalse);
  });

  test('no projector and no ComfyUI text generator in the catalog', () {
    for (final e in imageCatalog) {
      expect(e.runtime, isNot(ModelRuntime.llamacppProjector), reason: e.id);
      expect(e.id, isNot(contains('mmproj')));
    }
    for (final e in readerEntries) {
      expect(e.runtime, ModelRuntime.ollama, reason: e.id);
    }
  });

  group('catalogEntryForTag', () {
    test('finds a reader by its tag', () {
      expect(catalogEntryForTag('glm-ocr:q8_0')!.id, 'glm-ocr-q8');
      expect(catalogEntryForTag('qwen3-vl:4b')!.id, 'qwen3-vl-4b');
    });

    test('a doubled tag is no model', () {
      expect(catalogEntryForTag('qwen3-vl:4b:latest'), isNull);
      expect(catalogEntryForTag('foo'), isNull);
    });

    test('a name without a tag is the :latest of it', () {
      const untagged = ModelCatalogEntry(
        id: 'foo',
        title: 'Foo',
        job: ImageJob.readImages,
        runtime: ModelRuntime.ollama,
        tier: ModelTier.light,
        purpose: ModelPurpose.general,
        ollamaTag: 'foo',
        downloadBytes: 1,
        weightsBytes: 1,
        peakVramBytes: 1,
        licence: ModelLicence('MIT'),
        sources: ['https://ollama.com/library/foo'],
        checkedOn: '2026-11-20',
      );
      const tagged = ModelCatalogEntry(
        id: 'bar',
        title: 'Bar',
        job: ImageJob.readImages,
        runtime: ModelRuntime.ollama,
        tier: ModelTier.light,
        purpose: ModelPurpose.general,
        ollamaTag: 'bar:latest',
        downloadBytes: 1,
        weightsBytes: 1,
        peakVramBytes: 1,
        licence: ModelLicence('MIT'),
        sources: ['https://ollama.com/library/bar'],
        checkedOn: '2026-11-20',
      );
      const list = [untagged, tagged];
      expect(catalogEntryForTag('foo', entries: list)!.id, 'foo');
      expect(catalogEntryForTag('foo:latest', entries: list)!.id, 'foo');
      expect(catalogEntryForTag('bar', entries: list)!.id, 'bar');
      expect(catalogEntryForTag('bar:latest', entries: list)!.id, 'bar');
      expect(catalogEntryForTag('foo:7b', entries: list), isNull);
    });
  });

  // The user wants a logo wherever a model is named (CLAUDE.md «Loghi dei
  // modelli»): a recipe's row reads its maker by its name (final review
  // F2).
  test('every recipe names its maker, and the logo rule knows it', () {
    const expected = {
      'sd15': ModelMaker.stabilityAi,
      'sdxl-base-1.0': ModelMaker.stabilityAi,
      'flux1-dev-q6k-gguf': ModelMaker.blackForestLabs,
      'z-image-turbo': ModelMaker.tongyi,
      'flux2-klein-4b': ModelMaker.blackForestLabs,
      'qwen-image-2512': ModelMaker.qwen,
      'wan22-ti2v-5b': ModelMaker.wan,
      'flux3-image-klein': ModelMaker.blackForestLabs,
    };
    for (final e in recipeEntries) {
      expect(e.maker, isNotNull, reason: e.id);
      final brand = modelBrandOf(e.maker);
      expect(brand, isNotNull, reason: '${e.id}: ${e.maker}');
      expect(brand!.maker, expected[e.id], reason: '${e.id}: ${e.maker}');
    }
    expect(
      {for (final e in recipeEntries) e.id},
      expected.keys.toSet(),
      reason: 'a recipe added: name its maker here too',
    );
  });

  test('readers read and recipes run in ComfyUI', () {
    for (final e in readerEntries) {
      expect(e.job, ImageJob.readImages, reason: e.id);
    }
    for (final e in recipeEntries) {
      expect(e.runtime, ModelRuntime.comfyui, reason: e.id);
      expect(e.job, ImageJob.makeImages, reason: e.id);
      expect(e.cpuViable, isFalse, reason: e.id);
    }
  });
}
