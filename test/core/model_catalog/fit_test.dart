import 'package:brainiac_plus/core/model_catalog/figures.dart';
import 'package:brainiac_plus/core/model_catalog/fit.dart';
import 'package:brainiac_plus/core/model_catalog/image_catalog.dart';
import 'package:brainiac_plus/core/model_catalog/machine_profile.dart';
import 'package:brainiac_plus/core/model_catalog/model_catalog_entry.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'machine_fixtures.dart';

ModelCatalogEntry _e(String id) => catalogEntryById(id)!;

/// A reader that runs only on [accels], for the accelerator rules.
ModelCatalogEntry _only(Set<Accel> accels, {double? minCudaCompute}) =>
    ModelCatalogEntry(
      id: 'synthetic',
      title: 'Synthetic',
      job: ImageJob.readImages,
      runtime: ModelRuntime.ollama,
      tier: ModelTier.light,
      purpose: ModelPurpose.general,
      ollamaTag: 'synthetic:4b',
      downloadBytes: 3 * gib,
      weightsBytes: 3 * gib,
      peakVramBytes: 4 * gib,
      cpuViable: true,
      accels: accels,
      minCudaCompute: minCudaCompute,
      licence: const ModelLicence('MIT'),
      sources: const ['https://ollama.com/library/synthetic'],
      checkedOn: imageCatalogCheckedOn,
    );

void main() {
  // (entry, machine, moment, label, fit)
  final table = <(String, String, MachineProfile, GpuNow?, String, Fit)>[
    (
      'qwen3-vl-4b',
      'DS4 at 22',
      r9700,
      nowDs4At22,
      'Ci sta adesso accanto a DS4',
      Fit.fitsNow,
    ),
    (
      'qwen3-vl-8b',
      'DS4 at 22',
      r9700,
      nowDs4At22,
      'Adesso lento: in parte sulla CPU',
      Fit.slowNow,
    ),
    (
      'gemma4-12b',
      'DS4 at 22',
      r9700,
      nowDs4At22,
      'Adesso lento: in parte sulla CPU',
      Fit.slowNow,
    ),
    (
      'gemma4-26b',
      'DS4 at 22',
      r9700,
      nowDs4At22,
      'Ci sta a motore fermo',
      Fit.fitsWhenStopped,
    ),
    (
      'z-image-turbo',
      'DS4 at 22',
      r9700,
      nowDs4At22,
      'Ci sta a motore fermo',
      Fit.fitsWhenStopped,
    ),
    (
      'sd15',
      'DS4 at 22',
      r9700,
      nowDs4At22,
      'Ci sta adesso accanto a DS4',
      Fit.fitsNow,
    ),
    (
      'qwen3-vl-4b',
      'DS4 at 29',
      r9700,
      nowDs4At29,
      'Adesso lento: in parte sulla CPU',
      Fit.slowNow,
    ),
    (
      'sd15',
      'DS4 at 29',
      r9700,
      nowDs4At29,
      'Ci sta a motore fermo',
      Fit.fitsWhenStopped,
    ),
    (
      'qwen3-vl-4b',
      'Qwen at 24',
      r9700,
      nowQwenAt24,
      'Ci sta adesso accanto a Qwen',
      Fit.fitsNow,
    ),
    (
      'gemma4-12b',
      'Qwen at 24',
      r9700,
      nowQwenAt24,
      'Adesso lento: in parte sulla CPU',
      Fit.slowNow,
    ),
    // Its own bytes already in the GPU count as room.
    (
      'qwen3-vl-4b',
      'Qwen at 24 with the reader loaded',
      r9700,
      nowQwenAt24WithReader,
      'Ci sta adesso accanto a Qwen',
      Fit.fitsNow,
    ),
    (
      'glm-ocr-q8',
      'Qwen at 24 with the reader loaded',
      r9700,
      nowQwenAt24WithReader,
      'Adesso lento: in parte sulla CPU',
      Fit.slowNow,
    ),
    // Never «accanto a» itself.
    (
      'gemma4-12b',
      'gemma4:12b loaded',
      r9700,
      nowGemmaLoaded,
      'Ci sta adesso',
      Fit.fitsNow,
    ),
    (
      'qwen3-vl-4b',
      'gemma4:12b loaded',
      r9700,
      nowGemmaLoaded,
      'Ci sta adesso accanto a gemma4:12b',
      Fit.fitsNow,
    ),
    ('gemma4-26b', 'free', r9700, nowFree, 'Ci sta adesso', Fit.fitsNow),
    ('qwen-image-2512', 'free', r9700, nowFree, 'Ci sta adesso', Fit.fitsNow),
    ('qwen3-vl-4b', 'unread', r9700, null, 'Ci sta nella GPU', Fit.fitsGpu),
    (
      'qwen3-vl-4b',
      'NVIDIA 8 GB',
      nvidia8,
      nowNvidia8,
      'Ci sta adesso',
      Fit.fitsNow,
    ),
    (
      'qwen3-vl-8b',
      'NVIDIA 8 GB',
      nvidia8,
      nowNvidia8,
      'Lento: in parte sulla CPU',
      Fit.slow,
    ),
    (
      'z-image-turbo',
      'NVIDIA 8 GB',
      nvidia8,
      nowNvidia8,
      'Lento: in parte sulla CPU',
      Fit.slow,
    ),
    ('gemma4-26b', 'no GPU', noGpu, null, 'Gira sulla CPU, lento', Fit.cpuOnly),
    (
      'z-image-turbo',
      'no GPU',
      noGpu,
      null,
      'Serve una scheda video',
      Fit.needsGpu,
    ),
    // An iGPU works in the shared RAM: it fits, slowly; ComfyUI wants a
    // real card.
    (
      'qwen3-vl-4b',
      'iGPU only',
      apuOnly,
      null,
      'Gira sulla GPU integrata, più lento',
      Fit.slow,
    ),
    (
      'z-image-turbo',
      'iGPU only',
      apuOnly,
      null,
      'Serve una scheda video dedicata',
      Fit.needsGpu,
    ),
    // A 2 GB card runs what fits in it.
    (
      'qwen3-vl-4b',
      '2 GB card',
      small2gb,
      null,
      'Lento: in parte sulla CPU',
      Fit.slow,
    ),
  ];

  for (final (id, moment, profile, now, label, fit) in table) {
    test('$id, $moment: «$label»', () {
      final v = fitOf(_e(id), profile, now, software: ollamaOn);
      expect(v.label, label);
      expect(v.fit, fit);
      expect(v.listed, isTrue);
    });
  }

  test('a model that fits at rest names who holds the GPU', () {
    final v = fitOf(_e('gemma4-26b'), r9700, nowDs4At22, software: ollamaOn);
    expect(v.holder?.label, 'DS4');
    expect(v.holder?.kind, HolderKind.ds4);
  });

  test('no GPU for a recipe: not suitable', () {
    final v = fitOf(_e('z-image-turbo'), noGpu, null);
    expect(v.suitable, isFalse);
    expect(v.reason, 'Serve una scheda video');
    expect(v.tone, FitTone.off);
  });

  test('tones and the inline label', () {
    final fits = fitOf(_e('qwen3-vl-4b'), r9700, nowFree, software: ollamaOn);
    expect(fits.tone, FitTone.ok);
    expect(fits.inline, 'ci sta adesso');
    expect(fits.reason, isNull);
    final slow = fitOf(_e('qwen3-vl-8b'), r9700, nowDs4At22);
    expect(slow.tone, FitTone.slow);
    expect(slow.suitable, isTrue);
    final rest = fitOf(_e('gemma4-26b'), r9700, nowDs4At22);
    expect(rest.tone, FitTone.slow);
  });

  test('on Android the catalog is not listed at all', () {
    for (final e in imageCatalog) {
      final v = fitOf(e, pixel, null);
      expect(v.listed, isFalse, reason: e.id);
      expect(v.suitable, isFalse, reason: e.id);
    }
  });

  group('not for this user or this machine', () {
    test('Llama 3.2 Vision: the licence leaves out the EU', () {
      final v = fitOf(_e('llama3.2-vision-11b'), r9700, nowFree);
      expect(v.suitable, isFalse);
      expect(v.fit, Fit.notFor);
      expect(v.reason, "La licenza non vale per chi vive nell'UE");
      expect(v.label, "La licenza non vale per chi vive nell'UE");
    });

    test('outside the EU the licence lets it through', () {
      final v = fitOf(
        _e('llama3.2-vision-11b'),
        r9700,
        nowFree,
        euResident: false,
      );
      expect(v.suitable, isTrue);
    });

    test('a gated repository needs an account the app does not use', () {
      final v = fitOf(_e('flux3-image-klein'), r9700, nowFree);
      expect(v.label, 'Serve un account Hugging Face: la app non ne usa');
      expect(v.suitable, isFalse);
      // Once installed by hand it is rated like any other.
      final installed = fitOf(
        _e('flux3-image-klein'),
        r9700,
        nowFree,
        installed: true,
      );
      expect(installed.suitable, isTrue);
    });

    test('Qwen in Ollama is the same weights as Qwen in llama.cpp', () {
      final ds4 = fitOf(_e('qwen3.8-27b'), r9700, nowFree, software: ollamaOn);
      expect(
        ds4.label,
        'È lo stesso Qwen di llama.cpp: due copie degli stessi pesi non '
        'servono',
      );
      expect(ds4.suitable, isFalse);
      final ollama = fitOf(
        _e('qwen3.8-27b'),
        r9700,
        nowFree,
        software: const SoftwareFacts(
          ollamaUp: true,
          ollamaVersion: '0.40.15',
          chatEngine: LocalAiBackend.ollama,
        ),
      );
      expect(ollama.label, 'Ci sta adesso');
    });

    test('MLX only: for a Mac', () {
      final onR9700 = fitOf(_only({Accel.metal}), r9700, nowFree);
      expect(onR9700.reason, 'Solo per Mac (MLX)');
      expect(onR9700.suitable, isFalse);
      final onMac = fitOf(_only({Accel.metal}), macM3, null);
      expect(onMac.suitable, isTrue);
      expect(onMac.label, 'Ci sta nella GPU');
    });

    test('nvfp4-style kernels: for recent NVIDIA cards only', () {
      final entry = _only({Accel.cuda}, minCudaCompute: 10.0);
      for (final profile in [nvidia8, r9700]) {
        final v = fitOf(entry, profile, null);
        expect(v.reason, 'Solo per schede NVIDIA recenti');
        expect(v.suitable, isFalse);
      }
    });
  });

  group('software: the fit stays, the action waits', () {
    test('Ollama too old', () {
      final v = fitOf(
        _e('qwen3-vl-4b'),
        r9700,
        nowFree,
        software: const SoftwareFacts(ollamaUp: true, ollamaVersion: '0.11.4'),
      );
      expect(v.downloadBlocker, 'Serve Ollama 0.12.7 o più nuovo (hai 0.11.4)');
      expect(v.label, 'Ci sta adesso');
    });

    test('Ollama off', () {
      final v = fitOf(_e('qwen3-vl-4b'), r9700, nowFree);
      // Neutral: how Ollama starts depends on this machine's service,
      // which the settings layer says (review F1 / K2).
      expect(v.downloadBlocker, 'Ollama è spento');
    });

    test('Ollama on and new enough', () {
      final v = fitOf(_e('qwen3-vl-4b'), r9700, nowFree, software: ollamaOn);
      expect(v.downloadBlocker, isNull);
      expect(v.useBlocker, isNull);
    });

    test('ComfyUI off: downloads allowed, using waits', () {
      final v = fitOf(_e('flux1-dev-q6k-gguf'), r9700, nowFree);
      expect(v.useBlocker, 'ComfyUI è spento');
      expect(v.downloadBlocker, isNull);
    });

    test('a GGUF recipe without ComfyUI-GGUF', () {
      final v = fitOf(
        _e('flux1-dev-q6k-gguf'),
        r9700,
        nowFree,
        software: const SoftwareFacts(
          comfy: ComfyFacts(
            nodes: {'CheckpointLoaderSimple', 'DualCLIPLoader', 'VAELoader'},
            torchRocm: true,
          ),
        ),
      );
      expect(v.useBlocker, 'Serve il nodo ComfyUI-GGUF');
    });

    test('another node missing', () {
      final v = fitOf(
        _e('z-image-turbo'),
        r9700,
        nowFree,
        software: const SoftwareFacts(
          comfy: ComfyFacts(
            nodes: {'UNETLoader', 'VAELoader'},
            torchRocm: true,
          ),
        ),
      );
      expect(v.useBlocker, 'Questo ComfyUI non ha il nodo CLIPLoader');
    });

    test('a ComfyUI whose torch is not built for ROCm, on AMD', () {
      final v = fitOf(
        _e('flux1-dev-q6k-gguf'),
        r9700,
        nowFree,
        software: const SoftwareFacts(
          comfy: ComfyFacts(
            nodes: {
              'CheckpointLoaderSimple',
              'UnetLoaderGGUF',
              'UNETLoader',
              'CLIPLoader',
              'DualCLIPLoader',
              'VAELoader',
              'LoraLoaderModelOnly',
            },
            torchRocm: false,
            torchCuda: true,
          ),
        ),
      );
      expect(v.useBlocker, 'ComfyUI non usa la GPU AMD');
    });
  });

  test('a measured size replaces the estimate', () {
    final v = fitOf(
      _e('qwen3-vl-4b'),
      r9700,
      nowDs4At22,
      software: ollamaOn,
      measuredVramBytes: 7516192768,
    );
    expect(v.label, 'Adesso lento: in parte sulla CPU');
    expect(v.measured, isTrue);
    expect(v.needBytes, 7516192768);
    final estimated = fitOf(_e('qwen3-vl-4b'), r9700, nowDs4At22);
    expect(estimated.measured, isFalse);
    expect(estimated.needBytes, _e('qwen3-vl-4b').peakVramBytes);
  });

  test('compareVersions reads dotted numbers and ignores a suffix', () {
    expect(compareVersions('0.40.15', '0.12.7'), greaterThan(0));
    expect(compareVersions('0.11.4', '0.12.7'), lessThan(0));
    expect(compareVersions('0.40.17-rc2', '0.40.16'), greaterThan(0));
    expect(compareVersions('0.44.0', '0.41.0'), greaterThan(0));
    expect(compareVersions('0.12.7', '0.12.7'), 0);
  });

  group('diskVerdict', () {
    test('no room for 19 GB', () {
      expect(
        diskVerdict(missingBytes: 20354848448, freeBytes: 12884901888),
        "Non c'è spazio: servono 19 GB, sul disco ne restano 12.",
      );
    });

    test('no room for 3,1 GB', () {
      expect(
        diskVerdict(missingBytes: 3300000000, freeBytes: 1073741824),
        "Non c'è spazio: servono 3,1 GB, sul disco ne restano 1,0.",
      );
    });

    test('room enough', () {
      expect(
        diskVerdict(missingBytes: 3300000000, freeBytes: 1870 * gib),
        isNull,
      );
    });

    test('the bytes would fit, the 2 GB margin would not: it is named', () {
      // qwen3-vl:4b with 4,5 GB free: «servono 3,1, ne restano 4,5» alone
      // read as a contradiction under a refusal.
      expect(
        diskVerdict(missingBytes: 3336619180, freeBytes: (4.5 * gib).round()),
        "Non c'è spazio: servono 3,1 GB più 2 di margine, sul disco ne "
        'restano 4,5.',
      );
      // gemma4:26b with 18,9 GB free: the free figure is rounded down, or
      // «17 più 2» would seem to fit in «19».
      expect(
        diskVerdict(missingBytes: 18731025629, freeBytes: (18.9 * gib).round()),
        "Non c'è spazio: servono 17 GB più 2 di margine, sul disco ne "
        'restano 18.',
      );
    });

    test('a size not known: only the margin is asked', () {
      expect(diskVerdict(missingBytes: 0, freeBytes: 3 * gib), isNull);
      expect(
        diskVerdict(missingBytes: 0, freeBytes: gib),
        "Non c'è spazio: sul disco restano 1,0 GB, meno dei 2 di margine.",
      );
    });

    test('the free space is rounded down', () {
      expect(
        diskVerdict(missingBytes: 20354848448, freeBytes: (12.9 * gib).round()),
        "Non c'è spazio: servono 19 GB, sul disco ne restano 12.",
      );
    });

    test('free space unknown: no verdict', () {
      expect(diskVerdict(missingBytes: 3300000000, freeBytes: null), isNull);
    });
  });

  test('fit words only, never a ranking word', () {
    final profiles = [r9700, nvidia8, noGpu, apuOnly, macM3, pixel];
    final moments = <GpuNow?>[
      null,
      nowFree,
      nowDs4At22,
      nowDs4At29,
      nowQwenAt24,
      nowGemmaLoaded,
    ];
    for (final e in imageCatalog) {
      for (final p in profiles) {
        for (final now in moments) {
          final v = fitOf(e, p, now);
          expect(v.label, isNot(contains('Ideale')));
          expect(v.label, isNot(contains('migliore')));
        }
      }
    }
  });

  test('the room each moment leaves', () {
    expect(nowDs4At22.roomBytes, 7408818586);
    expect(nowQwenAt24.roomBytes, 6506204365);
    expect(nowDs4At29.roomBytes, 0);
    expect(nowDs4At22.marginBytes, 2 * gib);
    expect(nowQwenAt24.marginBytes, gib);
  });

  test('DS4 keeps room for its growth up to the highest it was seen at', () {
    const growing = GpuNow(
      totalBytes: 34208743424,
      usedBytes: 24652441190,
      holder: GpuHolder(
        kind: HolderKind.ds4,
        label: 'DS4',
        bytes: 23837068493,
        peakBytes: 25769803776,
      ),
    );
    expect(growing.growthBytes, 25769803776 - 23837068493);
    expect(
      growing.roomBytes,
      34208743424 - 24652441190 - 2 * gib - (25769803776 - 23837068493),
    );
  });
}
