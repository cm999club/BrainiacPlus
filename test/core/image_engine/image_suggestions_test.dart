import 'dart:io';

import 'package:brainiac_plus/core/image_engine/comfy_templates.dart';
import 'package:brainiac_plus/core/image_engine/hf_hub.dart';
import 'package:brainiac_plus/core/image_engine/hugging_bay.dart';
import 'package:brainiac_plus/core/image_engine/image_functions.dart';
import 'package:brainiac_plus/core/image_engine/image_suggestions.dart';
import 'package:brainiac_plus/core/model_catalog/figures.dart';
import 'package:brainiac_plus/core/model_catalog/fit.dart';
import 'package:brainiac_plus/core/model_catalog/image_catalog.dart';
import 'package:brainiac_plus/core/model_catalog/machine_profile.dart';
import 'package:brainiac_plus/core/model_catalog/model_catalog_entry.dart';
import 'package:flutter_test/flutter_test.dart';

import '../model_catalog/machine_fixtures.dart';

/// Hugging Face as it answered on 2026-11-23, trimmed: the files in
/// `test/fixtures/image_engine/`.
String _fixture(String name) =>
    File('test/fixtures/image_engine/$name').readAsStringSync();

int _gib(double n) => (n * gib).round();

ComfyTemplate _template(
  String name, {
  List<String> models = const [],
  int usage = 0,
  String? minComfy,
}) => ComfyTemplate(
  name: name,
  title: name,
  category: 'Image',
  tags: const ['Text to Image'],
  models: models,
  usage: usage,
  minComfy: minComfy,
);

/// A suggestion that needs [needGib] (or [peak] bytes) at its peak.
ImageSuggestion _s(
  String id, {
  ImageFunction function = ImageFunction.textToImage,
  ComfyTemplate? template,
  ModelCatalogEntry? recipe,
  GgufVariant? variant,
  HfRepoSummary? hf,
  HbArtifact? hb,
  int? downloadBytes,
  double needGib = 6,
  int? peak,
  ModelLicence licence = const ModelLicence('apache-2.0'),
}) => ImageSuggestion(
  id: id,
  kind: variant == null ? SuggestionKind.pipeline : SuggestionKind.variant,
  function: function,
  title: id,
  sources: const {SuggestionSource.comfy},
  template: template,
  recipe: recipe,
  variant: variant,
  hf: hf,
  hb: hb,
  downloadBytes: downloadBytes,
  peakVramBytes: peak ?? _gib(needGib),
  licence: licence,
);

/// [s] rated on this machine; by default with DS4 holding 22 GB, which
/// leaves 6,9 GB of room.
(ImageSuggestion, FitVerdict) _rated(
  ImageSuggestion s, {
  MachineProfile profile = r9700,
  GpuNow? now = nowDs4At22,
}) => (s, fitOf(entryOf(s), profile, now));

List<String> _ids(List<(ImageSuggestion, FitVerdict)> ranked) => [
  for (final (s, _) in ranked) s.id,
];

/// ComfyUI 0.46.0 on the R9700's ROCm, with the given loader nodes.
SoftwareFacts _comfy({Set<String> nodes = const {}}) => SoftwareFacts(
  comfy: ComfyFacts(version: '0.46.0', torchRocm: true, nodes: nodes),
);

void main() {
  test('the sources name themselves', () {
    expect(
      {for (final s in SuggestionSource.values) s: s.label},
      {
        SuggestionSource.catalog: 'Catalogo della app',
        SuggestionSource.comfy: 'ComfyUI',
        SuggestionSource.huggingFace: 'Hugging Face',
        SuggestionSource.unsloth: 'unsloth',
        SuggestionSource.huggingBay: 'Hugging Bay',
      },
    );
  });

  test('fitRank is the order of the suggestions: now, slow now, at rest, '
      'slow, CPU, then the unsuitable', () {
    expect(Fit.values, [
      Fit.fitsNow,
      Fit.fitsGpu,
      Fit.slowNow,
      Fit.fitsWhenStopped,
      Fit.slow,
      Fit.cpuOnly,
      Fit.tooBig,
      Fit.needsGpu,
      Fit.notFor,
    ]);
    expect(
      [for (final f in Fit.values) fitRank(f)],
      [0, 0, 1, 2, 3, 4, 5, 5, 5],
    );
  });

  group('templatePeakVram (§15)', () {
    test('Z-Image Turbo: 11,5 + 0,3 = 11,8, plus 1,5 = 13,3 GB', () {
      final need = templatePeakVram([
        (folder: 'diffusion_models', bytes: _gib(11.5)),
        (folder: 'text_encoders', bytes: _gib(7.5)),
        (folder: 'vae', bytes: _gib(0.3)),
      ], video: false);
      expect(need / gib, closeTo(13.3, 1e-6));
      expect(vramGb(need), '13,3');
    });

    test('Wan 2.2 5B: max(10,6, 9,3 + 1,3) + 1,5 + 3 = 15,1 GB', () {
      final need = templatePeakVram([
        (folder: 'diffusion_models', bytes: _gib(9.3)),
        (folder: 'text_encoders', bytes: _gib(10.6)),
        (folder: 'vae', bytes: _gib(1.3)),
      ], video: true);
      expect(need / gib, closeTo(15.1, 1e-6));
      expect(vramGb(need), '15,1');
    });

    test('the biggest text encoder counts, not their sum', () {
      final need = templatePeakVram([
        (folder: 'unet', bytes: _gib(6)),
        (folder: 'clip', bytes: _gib(9.1)),
        (folder: 'text_encoders', bytes: _gib(0.2)),
        (folder: 'vae', bytes: _gib(0.3)),
      ], video: false);
      expect(need / gib, closeTo(9.1 + 1.5, 1e-6));
    });

    test('checkpoints, LoRA, upscalers and ControlNet join the sum', () {
      final need = templatePeakVram([
        (folder: 'checkpoints', bytes: _gib(2)),
        (folder: 'unet', bytes: _gib(4)),
        (folder: 'loras', bytes: _gib(0.5)),
        (folder: 'upscale_models', bytes: _gib(0.1)),
        (folder: 'controlnet', bytes: _gib(1.2)),
        (folder: 'vae', bytes: _gib(0.2)),
      ], video: false);
      expect(need / gib, closeTo(8 + 1.5, 1e-6));
    });

    test('vision and audio encoders and the other folders are not in it', () {
      final need = templatePeakVram([
        (folder: 'diffusion_models', bytes: _gib(4)),
        (folder: 'clip_vision', bytes: _gib(1.2)),
        (folder: 'audio_encoders', bytes: _gib(0.6)),
        (folder: 'detection', bytes: _gib(0.3)),
        (folder: 'somewhere_else', bytes: _gib(5)),
      ], video: false);
      expect(need / gib, closeTo(4 + 1.5, 1e-6));
    });
  });

  group('normalizedName', () {
    test('lowercase, letters and digits only (the examples of §12.3)', () {
      expect(normalizedName('Wan2.2-TI2V-5B'), 'wan22ti2v5b');
      expect(normalizedName('wan2.2_ti2v_5B_fp16'), 'wan22ti2v5bfp16');
      expect(
        normalizedName('Tongyi-MAI/Z-Image-Turbo'),
        'tongyimaizimageturbo',
      );
      expect(normalizedName('--'), '');
    });
  });

  group('ggufVariantsFor: the two proofs of §12.3', () {
    final unsloth = HfHubClient.parseList(
      _fixture('hf_list_unsloth_t2i.json'),
    )!;
    final fileRepo = HfHubClient.parseRepo(
      _fixture('hf_repo_z_image_turbo.json'),
    )!;
    final zImageTurboTree = HfHubClient.parseTree(
      _fixture('hf_tree_unsloth_z_image_gguf.json'),
    )!;
    // Z-Image (not Turbo): its name is in the file's, its base is not in
    // the file's repository.
    const zImageTree = [
      HfFileInfo(path: 'z-image-Q8_0.gguf', bytes: 7224707136),
      HfFileInfo(path: 'z-image-Q6_K.gguf', bytes: 6102927936),
    ];
    final trees = {
      'unsloth/Z-Image-Turbo-GGUF': zImageTurboTree,
      'unsloth/Z-Image-GGUF': zImageTree,
    };
    const bf16 = 'z_image_turbo_bf16.safetensors';

    HfRepoSummary linked(
      String id, {
      bool gated = false,
      bool private = false,
    }) => HfRepoSummary(
      id: id,
      gated: gated,
      private: private,
      baseModels: const ['Tongyi-MAI/Z-Image-Turbo'],
    );

    test('Z-Image Turbo: its four quantizations, biggest first', () {
      expect(fileRepo.baseModels, ['Tongyi-MAI/Z-Image-Turbo']);
      // Reversed, Z-Image's repository comes before Z-Image Turbo's.
      final variants = ggufVariantsFor(
        fileName: bf16,
        fileRepoBaseModels: fileRepo.baseModels,
        unslothRepos: unsloth.reversed.toList(),
        ggufFiles: trees,
      );
      expect([for (final v in variants) v.quant], quantOrder);
      expect(
        [for (final v in variants) v.path],
        [
          'z-image-turbo-Q8_0.gguf',
          'z-image-turbo-Q6_K.gguf',
          'z-image-turbo-Q5_K_M.gguf',
          'z-image-turbo-Q4_K_M.gguf',
        ],
      );
      expect(
        [for (final v in variants) v.bytes],
        [7224707136, 5387973696, 4619474496, 3850130496],
      );
      expect(
        {for (final v in variants) v.repo},
        {'unsloth/Z-Image-Turbo-GGUF'},
      );
      expect(
        {for (final v in variants) v.baseModel},
        {'Tongyi-MAI/Z-Image-Turbo'},
      );
    });

    test('without the base in the file\'s repository, none', () {
      expect(
        ggufVariantsFor(
          fileName: bf16,
          fileRepoBaseModels: const [],
          unslothRepos: unsloth,
          ggufFiles: trees,
        ),
        isEmpty,
      );
      expect(
        ggufVariantsFor(
          fileName: bf16,
          fileRepoBaseModels: const ['Qwen/Qwen-Image-2512'],
          unslothRepos: unsloth,
          ggufFiles: trees,
        ),
        isEmpty,
      );
    });

    test('a name that matches is not enough: Z-Image is not its base', () {
      final zImage = unsloth.singleWhere((r) => r.id == 'unsloth/Z-Image-GGUF');
      expect(zImage.baseModels, ['Tongyi-MAI/Z-Image']);
      expect(
        ggufVariantsFor(
          fileName: bf16,
          fileRepoBaseModels: fileRepo.baseModels,
          unslothRepos: [zImage],
          ggufFiles: trees,
        ),
        isEmpty,
      );
    });

    test('with the base but a name that does not match, none', () {
      expect(
        ggufVariantsFor(
          fileName: 'qwen_image_2512.safetensors',
          fileRepoBaseModels: const ['Tongyi-MAI/Z-Image-Turbo'],
          unslothRepos: unsloth,
          ggufFiles: trees,
        ),
        isEmpty,
      );
    });

    test('the name is matched without the extension', () {
      // «turbos» is in «zimageturbosafetensors», not in «zimageturbo».
      expect(
        ggufVariantsFor(
          fileName: 'z_image_turbo.safetensors',
          fileRepoBaseModels: const ['Org/Turbo-S'],
          unslothRepos: const [
            HfRepoSummary(
              id: 'unsloth/Turbo-S-GGUF',
              baseModels: ['Org/Turbo-S'],
            ),
          ],
          ggufFiles: {'unsloth/Turbo-S-GGUF': zImageTurboTree},
        ),
        isEmpty,
      );
    });

    test('a base with no letters or digits in its name matches nothing', () {
      expect(
        ggufVariantsFor(
          fileName: bf16,
          fileRepoBaseModels: const ['Org/__'],
          unslothRepos: const [
            HfRepoSummary(id: 'unsloth/Any-GGUF', baseModels: ['Org/__']),
          ],
          ggufFiles: {'unsloth/Any-GGUF': zImageTurboTree},
        ),
        isEmpty,
      );
    });

    test('a quantization is named whole: Q6_K_XL is no Q6_K, IQ4_K_M no '
        'Q4_K_M', () {
      final variants = ggufVariantsFor(
        fileName: bf16,
        fileRepoBaseModels: fileRepo.baseModels,
        unslothRepos: [linked('unsloth/Z-Image-Turbo-GGUF')],
        ggufFiles: const {
          'unsloth/Z-Image-Turbo-GGUF': [
            HfFileInfo(path: 'z-image-turbo-Q6_K_XL.gguf', bytes: 6718506816),
            HfFileInfo(path: 'z-image-turbo-IQ4_K_M.gguf', bytes: 3700000000),
            HfFileInfo(path: 'z-image-turbo-Q4_K_S.gguf', bytes: 3906357056),
            HfFileInfo(path: 'z-image-turbo-Q4_K_M.gguf', bytes: 3850130496),
          ],
        },
      );
      expect([for (final v in variants) v.quant], ['Q4_K_M']);
      expect(variants.single.path, 'z-image-turbo-Q4_K_M.gguf');
      expect(variants.single.bytes, 3850130496);
    });

    test('the most specific base wins: Z-Image-Turbo, not Z-Image inside '
        'it, whatever the order', () {
      final zImage = unsloth.singleWhere((r) => r.id == 'unsloth/Z-Image-GGUF');
      final turbo = unsloth.singleWhere(
        (r) => r.id == 'unsloth/Z-Image-Turbo-GGUF',
      );
      // A file repository naming both bases: both pass both proofs.
      const bothBases = ['Tongyi-MAI/Z-Image', 'Tongyi-MAI/Z-Image-Turbo'];
      for (final repos in [
        [zImage, turbo],
        [turbo, zImage],
      ]) {
        final variants = ggufVariantsFor(
          fileName: bf16,
          fileRepoBaseModels: bothBases,
          unslothRepos: repos,
          ggufFiles: trees,
        );
        final why = '${[for (final r in repos) r.id]}';
        expect(
          [for (final v in variants) v.path],
          [
            'z-image-turbo-Q8_0.gguf',
            'z-image-turbo-Q6_K.gguf',
            'z-image-turbo-Q5_K_M.gguf',
            'z-image-turbo-Q4_K_M.gguf',
          ],
          reason: why,
        );
        expect(
          {for (final v in variants) v.baseModel},
          {'Tongyi-MAI/Z-Image-Turbo'},
          reason: why,
        );
      }
    });

    test('the most specific repository\'s files or none: never a less '
        'specific one\'s', () {
      final zImage = unsloth.singleWhere((r) => r.id == 'unsloth/Z-Image-GGUF');
      final turbo = unsloth.singleWhere(
        (r) => r.id == 'unsloth/Z-Image-Turbo-GGUF',
      );
      const bothBases = ['Tongyi-MAI/Z-Image', 'Tongyi-MAI/Z-Image-Turbo'];
      for (final files in [
        // Turbo's files not read.
        {'unsloth/Z-Image-GGUF': zImageTree},
        // Turbo's files without any of the four.
        {
          'unsloth/Z-Image-GGUF': zImageTree,
          'unsloth/Z-Image-Turbo-GGUF': const [
            HfFileInfo(path: 'z-image-turbo-Q2_K.gguf', bytes: 2311895616),
          ],
        },
      ]) {
        expect(
          ggufVariantsFor(
            fileName: bf16,
            fileRepoBaseModels: bothBases,
            unslothRepos: [zImage, turbo],
            ggufFiles: files,
          ),
          isEmpty,
          reason: '${files.keys}',
        );
      }
    });

    test('one repository of unsloth: at the same base, the first listed', () {
      final variants = ggufVariantsFor(
        fileName: bf16,
        fileRepoBaseModels: fileRepo.baseModels,
        unslothRepos: [
          linked('unsloth/Z-Image-Turbo-GGUF'),
          linked('unsloth/Z-Image-Turbo-GGUF-v2'),
        ],
        ggufFiles: {
          'unsloth/Z-Image-Turbo-GGUF': zImageTurboTree,
          'unsloth/Z-Image-Turbo-GGUF-v2': zImageTurboTree,
        },
      );
      expect(variants, hasLength(4));
      expect(
        {for (final v in variants) v.repo},
        {'unsloth/Z-Image-Turbo-GGUF'},
      );
    });

    test('a gated or private repository, or one never listed, gives none', () {
      for (final repo in [
        linked('unsloth/Z-Image-Turbo-GGUF', gated: true),
        linked('unsloth/Z-Image-Turbo-GGUF', private: true),
      ]) {
        expect(
          ggufVariantsFor(
            fileName: bf16,
            fileRepoBaseModels: fileRepo.baseModels,
            unslothRepos: [repo],
            ggufFiles: trees,
          ),
          isEmpty,
          reason: 'gated ${repo.gated}, private ${repo.private}',
        );
      }
      expect(
        ggufVariantsFor(
          fileName: bf16,
          fileRepoBaseModels: fileRepo.baseModels,
          unslothRepos: unsloth,
          ggufFiles: const {},
        ),
        isEmpty,
      );
    });

    group('linkedUnslothRepos: the one link rule', () {
      // unsloth/Qwen-Image-2512-GGUF's four, read on 2026-11-24.
      const qwenTree = [
        HfFileInfo(path: 'qwen-image-2512-Q4_K_M.gguf', bytes: 13299575328),
        HfFileInfo(path: 'qwen-image-2512-Q5_K_M.gguf', bytes: 15395441184),
        HfFileInfo(path: 'qwen-image-2512-Q6_K.gguf', bytes: 17948936736),
        HfFileInfo(path: 'qwen-image-2512-Q8_0.gguf', bytes: 22354590240),
      ];
      final allTrees = {...trees, 'unsloth/Qwen-Image-2512-GGUF': qwenTree};
      List<String> ids(List<HfRepoSummary> repos) => [
        for (final r in repos) r.id,
      ];

      test('it agrees with ggufVariantsFor on the fixtures', () {
        final cases = [
          (bf16, fileRepo.baseModels, ['unsloth/Z-Image-Turbo-GGUF']),
          (
            'qwen_image_2512_bf16.safetensors',
            const ['Qwen/Qwen-Image-2512'],
            ['unsloth/Qwen-Image-2512-GGUF'],
          ),
          (bf16, const <String>[], <String>[]),
          ('qwen_image_2512_bf16.safetensors', fileRepo.baseModels, <String>[]),
        ];
        for (final (fileName, bases, expected) in cases) {
          for (final repos in [unsloth, unsloth.reversed.toList()]) {
            final linked = linkedUnslothRepos(
              fileName: fileName,
              fileRepoBaseModels: bases,
              unslothRepos: repos,
            );
            final variants = ggufVariantsFor(
              fileName: fileName,
              fileRepoBaseModels: bases,
              unslothRepos: repos,
              ggufFiles: allTrees,
            );
            final why = '$fileName $bases';
            expect(ids(linked), expected, reason: why);
            expect(
              {for (final v in variants) v.repo},
              {if (linked.isNotEmpty) linked.first.id},
              reason: why,
            );
            expect(variants, hasLength(linked.isEmpty ? 0 : 4), reason: why);
          }
        }
      });

      test('a file repository naming Z-Image and Z-Image-Turbo links the '
          'Turbo repository first, even listed after', () {
        final zImage = unsloth.singleWhere(
          (r) => r.id == 'unsloth/Z-Image-GGUF',
        );
        final turbo = unsloth.singleWhere(
          (r) => r.id == 'unsloth/Z-Image-Turbo-GGUF',
        );
        const bothBases = ['Tongyi-MAI/Z-Image', 'Tongyi-MAI/Z-Image-Turbo'];
        for (final repos in [
          [zImage, turbo],
          [turbo, zImage],
        ]) {
          expect(
            ids(
              linkedUnslothRepos(
                fileName: bf16,
                fileRepoBaseModels: bothBases,
                unslothRepos: repos,
              ),
            ),
            ['unsloth/Z-Image-Turbo-GGUF', 'unsloth/Z-Image-GGUF'],
          );
        }
        // A repository naming both bases counts by the more specific one.
        const both = HfRepoSummary(
          id: 'unsloth/Both-GGUF',
          baseModels: bothBases,
        );
        expect(
          ids(
            linkedUnslothRepos(
              fileName: bf16,
              fileRepoBaseModels: bothBases,
              unslothRepos: [zImage, both],
            ),
          ),
          ['unsloth/Both-GGUF', 'unsloth/Z-Image-GGUF'],
        );
        expect(
          {
            for (final v in ggufVariantsFor(
              fileName: bf16,
              fileRepoBaseModels: bothBases,
              unslothRepos: [zImage, both],
              ggufFiles: {...trees, 'unsloth/Both-GGUF': zImageTurboTree},
            ))
              v.baseModel,
          },
          {'Tongyi-MAI/Z-Image-Turbo'},
        );
        // Z-Image's own file: only its repository's base is in its name.
        expect(
          ids(
            linkedUnslothRepos(
              fileName: 'z_image_bf16.safetensors',
              fileRepoBaseModels: bothBases,
              unslothRepos: [turbo, zImage],
            ),
          ),
          ['unsloth/Z-Image-GGUF'],
        );
      });

      test('gated and private repositories are left out', () {
        expect(
          ids(
            linkedUnslothRepos(
              fileName: bf16,
              fileRepoBaseModels: fileRepo.baseModels,
              unslothRepos: [
                linked('unsloth/A-GGUF', gated: true),
                linked('unsloth/B-GGUF', private: true),
                linked('unsloth/C-GGUF'),
              ],
            ),
          ),
          ['unsloth/C-GGUF'],
        );
      });

      test('no link without both proofs', () {
        final zImage = unsloth.singleWhere(
          (r) => r.id == 'unsloth/Z-Image-GGUF',
        );
        // The name matches, the base is not the file repository's.
        expect(
          linkedUnslothRepos(
            fileName: bf16,
            fileRepoBaseModels: fileRepo.baseModels,
            unslothRepos: [zImage],
          ),
          isEmpty,
        );
        // The base is the file repository's, the name does not match.
        expect(
          linkedUnslothRepos(
            fileName: 'qwen_image_2512.safetensors',
            fileRepoBaseModels: fileRepo.baseModels,
            unslothRepos: unsloth,
          ),
          isEmpty,
        );
        // No base at all, and a base whose name is no letter or digit.
        expect(
          linkedUnslothRepos(
            fileName: bf16,
            fileRepoBaseModels: const [],
            unslothRepos: unsloth,
          ),
          isEmpty,
        );
        expect(
          linkedUnslothRepos(
            fileName: bf16,
            fileRepoBaseModels: const ['Org/__'],
            unslothRepos: const [
              HfRepoSummary(id: 'unsloth/Any-GGUF', baseModels: ['Org/__']),
            ],
          ),
          isEmpty,
        );
      });
    });
  });

  group('pickQuant (§12.3)', () {
    final variants = [
      for (final f in HfHubClient.parseTree(
        _fixture('hf_tree_unsloth_z_image_gguf.json'),
      )!)
        for (final quant in quantOrder)
          if (f.path == 'z-image-turbo-$quant.gguf')
            GgufVariant(
              repo: 'unsloth/Z-Image-Turbo-GGUF',
              path: f.path,
              quant: quant,
              bytes: f.bytes,
              baseModel: 'Tongyi-MAI/Z-Image-Turbo',
            ),
    ];
    // Q8_0 8,7 GB, Q6_K 7,0, Q5_K_M 6,3, Q4_K_M 5,6.
    int need(GgufVariant v) => v.bytes + 2 * gib;

    test('the biggest that fits now, whatever the order given', () {
      // The tree lists them smallest first.
      expect(
        [for (final v in variants) v.quant],
        ['Q4_K_M', 'Q5_K_M', 'Q6_K', 'Q8_0'],
      );
      final picked = pickQuant(
        variants,
        needOf: need,
        roomNow: 16 * gib,
        vram: 32 * gib,
      );
      expect(picked?.quant, 'Q8_0');
    });

    test('Q6_K when Q8_0 does not fit now and Q6_K does', () {
      final picked = pickQuant(
        variants,
        needOf: need,
        roomNow: 8 * gib,
        vram: 32 * gib,
      );
      expect(picked?.quant, 'Q6_K');
    });

    test('none fits now: the biggest that fits at rest', () {
      expect(
        pickQuant(variants, needOf: need, roomNow: gib, vram: 32 * gib)?.quant,
        'Q8_0',
      );
      // 0,90 of 8 GB is 7,2: Q8_0 needs 8,7, Q6_K 7,0.
      expect(
        pickQuant(variants, needOf: need, roomNow: gib, vram: 8 * gib)?.quant,
        'Q6_K',
      );
    });

    test('none fits the GPU: null', () {
      expect(
        pickQuant(variants, needOf: need, roomNow: gib, vram: 6 * gib),
        isNull,
      );
      expect(
        pickQuant(const [], needOf: need, roomNow: gib, vram: 32 * gib),
        isNull,
      );
    });

    test('«fits at rest» is the rule of fitOf, to the byte', () {
      final vram = r9700.gpu!.vramBytes;
      final edge = (gpuFitShare * vram).floor();
      final v = variants.first;
      // DS4 at 29,8 GB leaves no room now.
      final room = nowDs4At29.roomBytes;
      expect(room, 0);

      expect(
        pickQuant([v], needOf: (_) => edge, roomNow: room, vram: vram),
        same(v),
      );
      expect(
        fitOf(
          entryOf(_s('edge', variant: v, peak: edge)),
          r9700,
          nowDs4At29,
        ).fit,
        Fit.fitsWhenStopped,
      );

      expect(
        pickQuant([v], needOf: (_) => edge + 1, roomNow: room, vram: vram),
        isNull,
      );
      expect(
        fitOf(
          entryOf(_s('over', variant: v, peak: edge + 1)),
          r9700,
          nowDs4At29,
        ).fit,
        Fit.slow,
      );
    });
  });

  group('popularity (§12.4)', () {
    test('the formula, with nothing below zero', () {
      expect(popularity(), 0);
      // 1 + 0,5·2 + 0,5·3 + 0,3·4.
      expect(
        popularity(
          hfDownloads: 9,
          hfLikes: 99,
          hbStars: 999,
          templateUsage: 9999,
        ),
        closeTo(4.7, 1e-9),
      );
      expect(popularity(hfDownloads: -5, hfLikes: -1), 0);
    });

    test('10 M downloads and 1050 likes: above 1 M and 2476, below the same '
        'with 340 stars', () {
      final zImage = popularity(hfDownloads: 10000000, hfLikes: 1050);
      expect(
        zImage,
        greaterThan(popularity(hfDownloads: 1000000, hfLikes: 2476)),
      );
      expect(
        zImage,
        lessThan(
          popularity(hfDownloads: 10000000, hfLikes: 1050, hbStars: 340),
        ),
      );
    });
  });

  group('licenceOf', () {
    test('apache-2.0 has no chip', () {
      expect(licenceOf('apache-2.0').chip, isNull);
    });

    test('other reads «licenza con condizioni»', () {
      expect(licenceOf('other').chip, 'licenza con condizioni');
    });

    test('cc-by-nc-4.0 reads «non commerciale»', () {
      expect(licenceOf('cc-by-nc-4.0').chip, 'non commerciale');
    });

    test('apache-2.0, mit and bsd are free', () {
      for (final id in [
        'apache-2.0',
        'Apache-2.0',
        'mit',
        'bsd',
        'bsd-2-clause',
        'bsd-3-clause',
      ]) {
        expect(licenceOf(id).use, LicenceUse.free, reason: id);
        expect(licenceOf(id).chip, isNull, reason: id);
      }
    });

    test('an OpenRAIL id reads «licenza con condizioni»: its use has '
        'limits', () {
      for (final id in [
        'openrail',
        'openrail++',
        'OpenRAIL++',
        'creativeml-openrail-m',
        'bigscience-openrail-m',
        'bigcode-openrail-m',
      ]) {
        expect(licenceOf(id).use, LicenceUse.conditional, reason: id);
        expect(licenceOf(id).chip, 'licenza con condizioni', reason: id);
      }
    });

    test('never against the catalog: SD 1.5 and SDXL as Hugging Face tags '
        'them', () {
      ModelLicence catalog(String id) =>
          imageCatalog.singleWhere((e) => e.id == id).licence;
      // The `license:` tags of the two repositories, read on 2026-11-24:
      // Comfy-Org/stable-diffusion-1.5 and
      // stabilityai/stable-diffusion-xl-base-1.0.
      expect(licenceOf('creativeml-openrail-m').chip, catalog('sd15').chip);
      expect(licenceOf('openrail++').chip, catalog('sdxl-base-1.0').chip);
    });

    test('cc-by-nc* is non-commercial', () {
      for (final id in ['cc-by-nc-4.0', 'cc-by-nc-sa-4.0', 'cc-by-nc-nd-4.0']) {
        expect(licenceOf(id).use, LicenceUse.nonCommercial, reason: id);
      }
    });

    test('other, unknown and the rest of the ids have conditions', () {
      for (final id in ['other', 'unknown', 'llama3.1', 'cc-by-4.0']) {
        expect(licenceOf(id).use, LicenceUse.conditional, reason: id);
      }
    });

    // No id at all is a licence the app never read: said as such, never
    // «licenza con condizioni», a fact nobody gave (final review F4).
    test('no id: «licenza non letta»', () {
      for (final id in [null, '', ' ']) {
        expect(licenceOf(id).use, LicenceUse.unknown, reason: '«$id»');
        expect(licenceOf(id).chip, 'licenza non letta', reason: '«$id»');
      }
    });

    test('its name, the chip\'s tooltip: the id, or «sconosciuta»', () {
      expect(licenceOf('cc-by-nc-4.0').name, 'cc-by-nc-4.0');
      expect(licenceOf(null).name, 'sconosciuta');
      expect(licenceOf(' ').name, 'sconosciuta');
    });
  });

  // What a row says of running, from ComfyUI's facts of now (final review
  // F6): never the snapshot's verdict, which may be older.
  group('useBlockerOf', () {
    const gguf = GgufVariant(
      repo: 'unsloth/Z-Image-Turbo-GGUF',
      path: 'z-image-turbo-Q6_K.gguf',
      quant: 'Q6_K',
      bytes: 7408779264,
      baseModel: 'Tongyi-MAI/Z-Image-Turbo',
    );
    ComfyFacts comfy({
      Set<String> nodes = const {},
      String version = '0.46.0',
    }) => ComfyFacts(version: version, torchRocm: true, nodes: nodes);

    test('a GGUF version needs ComfyUI-GGUF\'s loader', () {
      final v = _s('gguf:x', variant: gguf);
      expect(useBlockerOf(v, r9700, comfy()), 'Serve il nodo ComfyUI-GGUF');
      expect(
        useBlockerOf(v, r9700, comfy(nodes: const {'UnetLoaderGGUF'})),
        isNull,
      );
    });

    test('a workflow too new for this ComfyUI says so; a full model runs', () {
      final newer = _s('comfy:x', template: _template('x', minComfy: '0.48.0'));
      expect(
        useBlockerOf(newer, r9700, comfy()),
        'Serve ComfyUI 0.48.0 o più nuovo (hai 0.46.0)',
      );
      expect(useBlockerOf(_s('comfy:y'), r9700, comfy()), isNull);
    });
  });

  group('entryOf', () {
    test('a synthetic ComfyUI entry with the suggestion\'s facts', () {
      final s = ImageSuggestion(
        id: 'comfy:image_z_image_turbo',
        kind: SuggestionKind.pipeline,
        function: ImageFunction.textToImage,
        title: 'Z-Image Turbo',
        maker: 'Tongyi-MAI',
        sources: const {SuggestionSource.comfy, SuggestionSource.huggingFace},
        template: _template('image_z_image_turbo', minComfy: '0.3.70'),
        downloadBytes: 20826156244,
        peakVramBytes: _gib(13.3),
        licence: licenceOf('apache-2.0'),
      );
      final e = entryOf(s);
      expect(e.id, 'comfy:image_z_image_turbo');
      expect(e.title, 'Z-Image Turbo');
      expect(e.maker, 'Tongyi-MAI');
      expect(e.runtime, ModelRuntime.comfyui);
      expect(e.job, ImageJob.makeImages);
      expect(e.tier, ModelTier.balanced);
      expect(e.purpose, ModelPurpose.textToImage);
      expect(e.files, isEmpty);
      expect(e.peakVramBytes, _gib(13.3));
      expect(e.downloadBytes, 20826156244);
      expect(e.minComfy, '0.3.70');
      expect(e.licence.name, 'apache-2.0');
      expect(e.licence.chip, isNull);
    });

    test('its purpose follows the function', () {
      const purposes = {
        ImageFunction.textToImage: ModelPurpose.textToImage,
        ImageFunction.editImage: ModelPurpose.editing,
        ImageFunction.textToVideo: ModelPurpose.textToVideo,
        ImageFunction.imageToVideo: ModelPurpose.general,
        ImageFunction.upscaleImage: ModelPurpose.general,
        ImageFunction.audio: ModelPurpose.general,
        ImageFunction.other: ModelPurpose.general,
      };
      for (final MapEntry(key: function, value: purpose) in purposes.entries) {
        expect(
          entryOf(_s('x', function: function)).purpose,
          purpose,
          reason: function.name,
        );
      }
    });

    test('fitOf reads the workflow\'s ComfyUI version', () {
      final verdict = fitOf(
        entryOf(_s('x', template: _template('x', minComfy: '0.99.0'))),
        r9700,
        nowFree,
        software: _comfy(),
      );
      expect(verdict.fit, Fit.fitsNow);
      expect(
        verdict.useBlocker,
        'Serve ComfyUI 0.99.0 o più nuovo (hai 0.46.0)',
      );
    });

    test('a GGUF version of unsloth needs ComfyUI-GGUF', () {
      const v = GgufVariant(
        repo: 'unsloth/Z-Image-Turbo-GGUF',
        path: 'z-image-turbo-Q6_K.gguf',
        quant: 'Q6_K',
        bytes: 5387973696,
        baseModel: 'Tongyi-MAI/Z-Image-Turbo',
      );
      final e = entryOf(_s('gguf', variant: v));
      expect(
        fitOf(
          e,
          r9700,
          nowFree,
          software: _comfy(nodes: {'UNETLoader', 'CLIPLoader', 'VAELoader'}),
        ).useBlocker,
        'Serve il nodo ComfyUI-GGUF',
      );
      expect(
        fitOf(
          e,
          r9700,
          nowFree,
          software: _comfy(
            nodes: {'UnetLoaderGGUF', 'UNETLoader', 'CLIPLoader', 'VAELoader'},
          ),
        ).useBlocker,
        isNull,
      );
    });

    test('a pipeline\'s row that offers its GGUF version keeps its own '
        'loaders (ruling R32)', () {
      const v = GgufVariant(
        repo: 'unsloth/Z-Image-Turbo-GGUF',
        path: 'z-image-turbo-Q8_0.gguf',
        quant: 'Q8_0',
        bytes: 7224707136,
        baseModel: 'Tongyi-MAI/Z-Image-Turbo',
      );
      final recipe = catalogEntryById('z-image-turbo')!;
      final row = ImageSuggestion(
        id: 'recipe:z-image-turbo',
        kind: SuggestionKind.pipeline,
        function: ImageFunction.textToImage,
        title: recipe.title,
        sources: const {SuggestionSource.catalog, SuggestionSource.unsloth},
        recipe: recipe,
        variant: v,
        peakVramBytes: recipe.peakVramBytes,
        licence: recipe.licence,
      );
      final e = entryOf(row);
      expect(e.comfyNodes, recipe.comfyNodes);
      expect(
        fitOf(
          e,
          r9700,
          nowFree,
          software: _comfy(nodes: {'UNETLoader', 'CLIPLoader', 'VAELoader'}),
        ).useBlocker,
        isNull,
      );
    });

    test('a recipe of the catalog keeps its loaders and its ComfyUI', () {
      const recipe = ModelCatalogEntry(
        id: 'flux-gguf',
        title: 'FLUX GGUF',
        job: ImageJob.makeImages,
        runtime: ModelRuntime.comfyui,
        tier: ModelTier.best,
        purpose: ModelPurpose.textToImage,
        downloadBytes: 0,
        weightsBytes: 0,
        peakVramBytes: 0,
        minComfy: '0.41.0',
        comfyNodes: {'UnetLoaderGGUF', 'DualCLIPLoader', 'VAELoader'},
        licence: ModelLicence('Apache-2.0'),
        sources: [],
        checkedOn: '',
      );
      final e = entryOf(_s('catalog:flux-gguf', recipe: recipe));
      expect(e.minComfy, '0.41.0');
      expect(e.comfyNodes, recipe.comfyNodes);
      expect(
        fitOf(e, r9700, nowFree, software: _comfy()).useBlocker,
        'Serve il nodo ComfyUI-GGUF',
      );
    });

    test('a gated repository is unsuitable, with the reason of §12.4', () {
      final verdict = fitOf(
        entryOf(_s('x', hf: const HfRepoSummary(id: 'Org/x', gated: true))),
        r9700,
        nowFree,
      );
      expect(verdict.suitable, isFalse);
      expect(
        verdict.reason,
        'Serve un account Hugging Face: la app non ne usa',
      );
      expect(verdict.reason, HfHubClient.gatedReason);

      final fromHb = fitOf(
        entryOf(_s('y', hb: const HbArtifact(repo: 'Org/y', gated: true))),
        r9700,
        nowFree,
      );
      expect(fromHb.reason, HfHubClient.gatedReason);
    });
  });

  group('rankSuggestions (§12.4)', () {
    const popular = HfRepoSummary(
      id: 'Comfy-Org/Popular',
      downloads: 10000000,
      likes: 1050,
    );

    test('«Ci sta adesso» with few downloads comes before «Ci sta a motore '
        'fermo» with many', () {
      final quiet = _s('quiet', needGib: 6);
      final famous = _s('famous', needGib: 13.3, hf: popular);
      final ranked = rankSuggestions([
        _rated(famous),
        _rated(quiet),
      ], readyIds: const {});
      expect(_ids(ranked), ['quiet', 'famous']);
      expect(ranked.first.$2.fit, Fit.fitsNow);
      expect(ranked.last.$2.label, 'Ci sta a motore fermo');
    });

    test('by fit class: now, at rest, slow, then the unsuitable', () {
      final ranked = rankSuggestions([
        _rated(_s('huge', needGib: 95, hf: popular)),
        _rated(_s('slow', needGib: 40)),
        _rated(_s('rest', needGib: 13.3)),
        _rated(_s('now', needGib: 6)),
      ], readyIds: const {});
      expect(_ids(ranked), ['now', 'rest', 'slow', 'huge']);
      expect(
        [for (final (_, v) in ranked) v.fit],
        [Fit.fitsNow, Fit.fitsWhenStopped, Fit.slow, Fit.tooBig],
      );
    });

    test('at the same fit, the more popular first, then the lighter '
        'download, an unknown size last', () {
      final ranked = rankSuggestions([
        _rated(_s('unknown')),
        _rated(_s('heavy', downloadBytes: _gib(9))),
        _rated(
          _s(
            'liked',
            hf: const HfRepoSummary(
              id: 'Org/liked',
              downloads: 1000000,
              likes: 2476,
            ),
          ),
        ),
        _rated(_s('light', downloadBytes: _gib(5))),
        _rated(_s('downloaded', hf: popular)),
      ], readyIds: const {});
      expect(_ids(ranked), [
        'downloaded',
        'liked',
        'light',
        'heavy',
        'unknown',
      ]);
    });

    test('Hugging Bay\'s stars and the workflow\'s usage count too', () {
      final ranked = rankSuggestions([
        _rated(_s('none')),
        _rated(_s('used', template: _template('used', usage: 100))),
        _rated(_s('starred', hb: const HbArtifact(repo: 'Org/s', stars: 340))),
      ], readyIds: const {});
      expect(_ids(ranked), ['starred', 'used', 'none']);
    });

    test('two of one family: the first keeps its place, the other goes', () {
      final ranked = rankSuggestions([
        _rated(
          _s(
            'wan-5b',
            template: _template('video_wan2_2_5B', models: ['Wan2.2']),
          ),
        ),
        _rated(
          _s(
            'wan-14b',
            template: _template('video_wan2_2_14B', models: ['Wan2.2']),
            hf: popular,
          ),
        ),
        _rated(_s('other')),
      ], readyIds: const {});
      expect(_ids(ranked), ['wan-14b', 'other']);
    });

    test('the catalog\'s recipe and ComfyUI\'s workflow of one model are one '
        'family', () {
      const recipe = ModelCatalogEntry(
        id: 'z-image-turbo',
        title: 'Z-Image Turbo',
        job: ImageJob.makeImages,
        runtime: ModelRuntime.comfyui,
        tier: ModelTier.balanced,
        purpose: ModelPurpose.textToImage,
        downloadBytes: 0,
        weightsBytes: 0,
        peakVramBytes: 0,
        licence: ModelLicence('Apache-2.0'),
        sources: [],
        checkedOn: '',
      );
      final fromCatalog = _s('catalog:z-image-turbo', recipe: recipe);
      final fromComfy = _s(
        'comfy:image_z_image_turbo',
        template: _template('image_z_image_turbo', models: ['Z-Image-Turbo']),
        hf: popular,
      );
      expect(fromCatalog.familyKey, fromComfy.familyKey);
      expect(
        _ids(
          rankSuggestions([
            _rated(fromCatalog),
            _rated(fromComfy),
          ], readyIds: const {}),
        ),
        ['comfy:image_z_image_turbo'],
      );
    });

    test('ready ones are dropped, and leave their family to the next', () {
      final ranked = rankSuggestions(
        [
          _rated(
            _s(
              'wan-5b',
              template: _template('video_wan2_2_5B', models: ['Wan2.2']),
              hf: popular,
            ),
          ),
          _rated(
            _s(
              'wan-14b',
              template: _template('video_wan2_2_14B', models: ['Wan2.2']),
            ),
          ),
          _rated(_s('zeta')),
        ],
        readyIds: const {'wan-5b'},
      );
      expect(_ids(ranked), ['wan-14b', 'zeta']);
    });

    test('the unsuitable go last, however popular', () {
      final ranked = rankSuggestions([
        _rated(
          _s(
            'gated',
            hf: const HfRepoSummary(
              id: 'Org/gated',
              gated: true,
              downloads: 50000000,
              likes: 9000,
            ),
          ),
        ),
        _rated(_s('waits', needGib: 13.3)),
      ], readyIds: const {});
      expect(_ids(ranked), ['waits', 'gated']);
      expect(ranked.last.$2.suitable, isFalse);
      expect(
        ranked.last.$2.reason,
        'Serve un account Hugging Face: la app non ne usa',
      );
    });

    test('what is never shown is dropped (Android)', () {
      expect(
        rankSuggestions([
          _rated(_s('x'), profile: pixel, now: null),
        ], readyIds: const {}),
        isEmpty,
      );
    });
  });

  group('isNewSince', () {
    final now = DateTime(2026, 11, 24, 10);

    test('fewer than 60 days', () {
      expect(isNewSince(now.subtract(const Duration(days: 59)), now), isTrue);
      expect(isNewSince(DateTime(2026, 10, 23), now), isTrue);
      expect(isNewSince(now.subtract(const Duration(days: 60)), now), isFalse);
      expect(isNewSince(DateTime(2025, 11, 24), now), isFalse);
    });

    test('no date is not new', () {
      expect(isNewSince(null, now), isFalse);
    });
  });

  group('lookWorthy', () {
    test('20 likes, public, for everyone', () {
      expect(lookWorthy(const HfRepoSummary(id: 'Org/a', likes: 20)), isTrue);
    });

    test('19 likes is not', () {
      expect(lookWorthy(const HfRepoSummary(id: 'Org/a', likes: 19)), isFalse);
    });

    test('not-for-all-audiences is never shown', () {
      expect(
        lookWorthy(
          const HfRepoSummary(
            id: 'Org/a',
            likes: 5000,
            tags: {'text-to-image', 'not-for-all-audiences'},
          ),
        ),
        isFalse,
      );
    });

    test('a private repository is not', () {
      expect(
        lookWorthy(
          const HfRepoSummary(id: 'Org/a', likes: 5000, private: true),
        ),
        isFalse,
      );
    });
  });
}
