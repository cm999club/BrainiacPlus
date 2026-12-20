import 'package:brainiac_plus/core/model_catalog/image_catalog.dart';
import 'package:brainiac_plus/core/model_catalog/model_catalog_entry.dart';
import 'package:brainiac_plus/core/model_catalog/recipe_state.dart';
import 'package:flutter_test/flutter_test.dart';

import 'machine_fixtures.dart';

ModelCatalogEntry _recipe(String id) => catalogEntryById(id)!;

RecipeState _state(String id, {Map<String, Set<String>>? loaderNames}) =>
    recipeStateOf(_recipe(id), thisMachineIndex, loaderNames: loaderNames);

const _wanHigh = 'wan22/HighNoise/Wan2.2-I2V-A14B-HighNoise-Q5_K_M.gguf';
const _wanLow = 'wan22/LowNoise/Wan2.2-I2V-A14B-LowNoise-Q5_K_M.gguf';

void main() {
  group('this machine, ComfyUI not asked', () {
    test('SD 1.5, SDXL and FLUX.1 dev are ready', () {
      for (final (id, headline) in [
        ('sd15', 'Pronta · 2,0 GB'),
        ('sdxl-base-1.0', 'Pronta · 6,5 GB'),
        ('flux1-dev-q6k-gguf', 'Pronta · 19 GB'),
      ]) {
        final s = _state(id);
        expect(s.ready, isTrue, reason: id);
        expect(s.missing, isEmpty, reason: id);
        expect(s.headline, headline, reason: id);
        // Without ComfyUI's loaders nobody says whether it sees them.
        expect(s.files.map((f) => f.listed), everyElement(isNull));
      }
    });

    test("Z-Image Turbo misses two files: the VAE is there", () {
      final s = _state('z-image-turbo');
      expect(s.ready, isFalse);
      expect(s.headline, "Mancano 2 file · 19 GB (il VAE c'è già)");
      expect(s.missingBytes, 20354848448);
      expect(
        [for (final f in s.missing) f.fileName],
        ['z_image_turbo_bf16.safetensors', 'qwen_3_4b.safetensors'],
      );
      final vae = s.files.singleWhere((f) => f.file.folder == 'vae');
      expect(vae.onDisk, isTrue);
      expect(vae.found!.relPath, 'ae.safetensors');
    });

    test('FLUX.2 klein after Z-Image Turbo: their encoder is one', () {
      expect(
        afterLine(_state('flux2-klein-4b'), _state('z-image-turbo')),
        '7,5 GB in più dopo Z-Image Turbo',
      );
      // Nothing shared with SDXL: no line.
      expect(
        afterLine(_state('flux2-klein-4b'), _state('sdxl-base-1.0')),
        null,
      );
      // A shared file already on disk is no saving either.
      expect(
        afterLine(_state('z-image-turbo'), _state('flux1-dev-q6k-gguf')),
        null,
      );
    });

    test('Qwen-Image 2512 misses everything', () {
      final s = _state('qwen-image-2512');
      expect(s.headline, startsWith('Mancano'));
      expect(s.headline, endsWith('· 30 GB'));
      expect(s.headline, 'Mancano 4 file · 30 GB');
    });

    test('a recipe without files is never ready', () {
      final s = _state('flux3-image-klein');
      expect(s.ready, isFalse);
      expect(s.missing, isEmpty);
    });
  });

  // Ruling R61 (review ORD-1): a folder read only in part.
  group('a folder read in part', () {
    final qwen = _recipe('qwen-image-2512');
    final lora = qwen.files.singleWhere((f) => f.folder == 'loras');
    ModelFolderIndex index(Set<String> cut) => ModelFolderIndex(
      rootExists: true,
      cutFolders: cut,
      files: [
        for (final f in qwen.files)
          if (f != lora)
            IndexedFile(folder: f.folder, relPath: f.path, bytes: f.bytes),
      ],
    );

    test('its file not held is not read: not missing, nothing to download, '
        'not ready', () {
      final s = recipeStateOf(qwen, index({'loras'}));
      expect(s.ready, isFalse);
      expect(s.missing, isEmpty);
      expect(s.missingBytes, 0);
      expect(
        s.headline,
        '1 file non letto: la cartella loras ha più di 400 file, la app ne '
        'legge 400',
      );
    });

    test('read whole, the same file is missing, as before', () {
      final s = recipeStateOf(qwen, index(const {}));
      expect(s.missing, [lora]);
      expect(s.headline, startsWith('Manca'));
    });
  });

  group('bytes already downloaded, waiting in a .part', () {
    final zImage = _recipe('z-image-turbo');
    final encoder = zImage.files.singleWhere(
      (f) => f.folder == 'text_encoders',
    );
    ModelFolderIndex withPart(int bytes) => ModelFolderIndex(
      rootExists: true,
      files: thisMachineIndex.files,
      partials: {encoder.sha256: bytes},
    );

    test('only what is left counts as missing', () {
      // The encoder stopped at 4,5 GB of its 7,5.
      final s = recipeStateOf(zImage, withPart(4831838208));
      expect(s.missing, hasLength(2));
      expect(s.missingBytes, 12309866400 + 8044982048 - 4831838208);
      expect(s.partialBytes, 4831838208);
      expect(
        s.headline,
        "Mancano 2 file · 14 GB (il VAE c'è già, 4,5 GB già scaricati)",
      );
    });

    test('a .part left for a file already in place is a leftover', () {
      final sd15 = _recipe('sd15');
      final file = sd15.files.single;
      final s = recipeStateOf(
        sd15,
        ModelFolderIndex(
          rootExists: true,
          files: thisMachineIndex.files,
          partials: {file.sha256: 1073741824},
        ),
      );
      expect(s.ready, isTrue);
      expect(s.leftoverBytes, 1073741824);
      expect(s.leftovers, [file]);
      expect(s.partialBytes, 0);
      expect(s.headline, 'Pronta · 2,0 GB');
    });

    test('a .part longer than its file counts for nothing', () {
      final s = recipeStateOf(zImage, withPart(encoder.bytes + 1));
      expect(s.missingBytes, 20354848448);
      expect(s.partialBytes, 0);
      expect(s.headline, "Mancano 2 file · 19 GB (il VAE c'è già)");
    });
  });

  group("what ComfyUI's loaders see", () {
    test('a file the loader does not list keeps the recipe from ready', () {
      final s = _state(
        'flux1-dev-q6k-gguf',
        loaderNames: {
          'UnetLoaderGGUF': {_wanHigh, _wanLow},
        },
      );
      expect(s.ready, isFalse);
      expect(s.headline, 'Sul disco, ma ComfyUI non lo vede ancora');
      final unet = s.files.singleWhere((f) => f.file.folder == 'unet');
      expect(unet.onDisk, isTrue);
      expect(unet.listed, isFalse);
      // The other loaders were not read: unknown, not missing.
      final vae = s.files.singleWhere((f) => f.file.folder == 'vae');
      expect(vae.listed, isNull);
    });

    test('every loader lists its file: ready, and listed', () {
      final s = _state(
        'flux1-dev-q6k-gguf',
        loaderNames: {
          'UnetLoaderGGUF': {'flux/flux1-dev-Q6_K.gguf', _wanHigh},
          'CLIPLoader': {'clip_l.safetensors', 't5xxl_fp16.safetensors'},
          'VAELoader': {'ae.safetensors'},
        },
      );
      expect(s.ready, isTrue);
      expect(s.files.map((f) => f.listed), everyElement(isTrue));
      expect(s.headline, 'Pronta · 19 GB');
    });

    // Ruling R62 (review ORD-2): ComfyUI-GGUF on the disk but not loading
    // leaves ComfyUI without UnetLoaderGGUF.
    test('ComfyUI\'s nodes read, the loader of a file not among them: not '
        'ready, and the headline says which node', () {
      final flux = _recipe('flux1-dev-q6k-gguf');
      const core = {
        'CheckpointLoaderSimple',
        'UNETLoader',
        'CLIPLoader',
        'DualCLIPLoader',
        'VAELoader',
        'LoraLoaderModelOnly',
      };
      final s = recipeStateOf(flux, thisMachineIndex, nodes: core);
      expect(s.ready, isFalse);
      expect(s.missing, isEmpty);
      expect(s.headline, 'Sul disco, ma serve il nodo ComfyUI-GGUF');
      expect(
        s.files.singleWhere((f) => f.file.fileName.endsWith('.gguf')).noLoader,
        'UnetLoaderGGUF',
      );
      // With its loader, ready; with the nodes not read, as before.
      expect(
        recipeStateOf(
          flux,
          thisMachineIndex,
          nodes: {...core, 'UnetLoaderGGUF'},
        ).ready,
        isTrue,
      );
      expect(recipeStateOf(flux, thisMachineIndex).ready, isTrue);
      // A recipe whose loaders are all there is untouched.
      expect(
        recipeStateOf(_recipe('sd15'), thisMachineIndex, nodes: core).ready,
        isTrue,
      );
    });

    test('loaderFor names the node that lists a folder', () {
      expect(
        loaderFor('checkpoints', 'x.safetensors'),
        'CheckpointLoaderSimple',
      );
      expect(loaderFor('unet', 'x.gguf'), 'UnetLoaderGGUF');
      expect(loaderFor('diffusion_models', 'x.GGUF'), 'UnetLoaderGGUF');
      expect(loaderFor('diffusion_models', 'x.safetensors'), 'UNETLoader');
      expect(loaderFor('unet', 'x.safetensors'), 'UNETLoader');
      expect(loaderFor('text_encoders', 'x.safetensors'), 'CLIPLoader');
      expect(loaderFor('clip', 'x.gguf'), 'CLIPLoader');
      expect(loaderFor('vae', 'x.safetensors'), 'VAELoader');
      expect(loaderFor('loras', 'x.safetensors'), 'LoraLoaderModelOnly');
    });
  });

  group('folders and names', () {
    // C5 (re-review of fix A): ComfyUI finds a recipe's file by the path
    // its graph names, in each folder of the pair, unet before
    // diffusion_models: at that path in diffusion_models it counts for a
    // unet file.
    test('a GGUF at its path in diffusion_models/ counts for a unet file', () {
      final moved = ModelFolderIndex(
        rootExists: true,
        files: [
          for (final f in thisMachineIndex.files)
            if (f.folder == 'unet' && f.relPath == 'flux/flux1-dev-Q6_K.gguf')
              IndexedFile(
                folder: 'diffusion_models',
                relPath: 'flux/flux1-dev-Q6_K.gguf',
                bytes: f.bytes,
              )
            else
              f,
        ],
      );
      final s = recipeStateOf(_recipe('flux1-dev-q6k-gguf'), moved);
      expect(s.ready, isTrue);
      final unet = s.files.singleWhere((f) => f.file.folder == 'unet');
      expect(unet.found!.folder, 'diffusion_models');
      expect(
        moved.inFolder('unet').map((f) => f.relPath),
        contains('flux/flux1-dev-Q6_K.gguf'),
      );
      expect(
        moved.inFolder('clip').map((f) => f.fileName),
        contains('clip_l.safetensors'),
      );
    });

    // Ruling R71 (light check of 8e1c008e, which replaced C5's «a copy at
    // another path is not its file»): a copy at another path is its file
    // when ComfyUI resolves that path to it, and the trial graph names that
    // path; not when a folder ComfyUI reads first holds another file there.
    test('a copy at another path is its file where ComfyUI resolves that '
        'path to it', () {
      final flux = _recipe('flux1-dev-q6k-gguf');
      final gguf = flux.files.singleWhere((f) => f.folder == 'unet');
      ModelFolderIndex elsewhere([List<IndexedFile> more = const []]) =>
          ModelFolderIndex(
            rootExists: true,
            files: [
              for (final f in thisMachineIndex.files)
                if (f.folder == 'unet' && f.relPath == gguf.path)
                  IndexedFile(
                    folder: 'diffusion_models',
                    relPath: gguf.fileName,
                    bytes: f.bytes,
                  )
                else
                  f,
              ...more,
            ],
          );
      final s = recipeStateOf(flux, elsewhere());
      expect(s.ready, isTrue);
      final unet = s.files.singleWhere((f) => f.file == gguf);
      expect(unet.found!.folder, 'diffusion_models');
      expect(unet.found!.relPath, 'flux1-dev-Q6_K.gguf');
      expect(unet.conflict, isNull);

      // unet, read first, holds another file at that path: ComfyUI would
      // load that one. Its own place is free: missing, never a conflict.
      final hidden = recipeStateOf(
        flux,
        elsewhere([
          IndexedFile(
            folder: 'unet',
            relPath: gguf.fileName,
            bytes: gguf.bytes - 1,
          ),
        ]),
      );
      final file = hidden.files.singleWhere((f) => f.file == gguf);
      expect(hidden.ready, isFalse);
      expect(file.onDisk, isFalse);
      expect(file.conflict, isNull);
      expect(hidden.missing, [gguf]);
    });

    // C5 (re-review of fix A, ruling R58): a bare name is what ComfyUI
    // finds first in its pair: unet/<name> before diffusion_models/<name>.
    // Another file there is what the trial would load.
    group('a bare name hidden where ComfyUI reads first', () {
      final z = _recipe('z-image-turbo');
      final model = z.files.singleWhere((f) => f.folder == 'diffusion_models');
      final other = IndexedFile(
        folder: 'unet',
        relPath: model.path,
        bytes: model.bytes - 1,
      );

      test('with its own file in place: a conflict in unet, never ready', () {
        final s = recipeStateOf(
          z,
          ModelFolderIndex(
            rootExists: true,
            files: [
              for (final f in z.files)
                IndexedFile(folder: f.folder, relPath: f.path, bytes: f.bytes),
              other,
            ],
          ),
        );
        final file = s.files.singleWhere(
          (f) => f.file.folder == 'diffusion_models',
        );
        expect(s.ready, isFalse);
        expect(file.onDisk, isFalse);
        expect(file.conflict, 'Esiste già un ${model.fileName} diverso');
        expect(file.conflictIn, 'unet');
        expect(s.conflict, file);
      });

      test('before it is downloaded: the same conflict, nothing to fetch '
          'there', () {
        final s = recipeStateOf(
          z,
          ModelFolderIndex(rootExists: true, files: [other]),
        );
        final file = s.files.singleWhere(
          (f) => f.file.folder == 'diffusion_models',
        );
        expect(file.conflictIn, 'unet');
        expect(s.conflict, file);
      });

      test('the same file there, at its size: found where ComfyUI reads '
          'it', () {
        final s = recipeStateOf(
          z,
          ModelFolderIndex(
            rootExists: true,
            files: [
              for (final f in z.files)
                IndexedFile(
                  folder: f.folder == 'diffusion_models' ? 'unet' : f.folder,
                  relPath: f.path,
                  bytes: f.bytes,
                ),
            ],
          ),
        );
        expect(s.ready, isTrue);
        expect(
          s.files
              .singleWhere((f) => f.file.folder == 'diffusion_models')
              .found!
              .folder,
          'unet',
        );
      });

      // Ruling R71: the shadow keeps the recipe out only while no copy is
      // usable; one in a subfolder ComfyUI resolves to it is its file.
      test('a copy of its size in a subfolder: found there, no conflict', () {
        final s = recipeStateOf(
          z,
          ModelFolderIndex(
            rootExists: true,
            files: [
              for (final f in z.files)
                if (f != model)
                  IndexedFile(
                    folder: f.folder,
                    relPath: f.path,
                    bytes: f.bytes,
                  ),
              other,
              IndexedFile(
                folder: 'diffusion_models',
                relPath: 'old/${model.fileName}',
                bytes: model.bytes,
              ),
            ],
          ),
        );
        final file = s.files.singleWhere((f) => f.file == model);
        expect(s.ready, isTrue);
        expect(file.found!.relPath, 'old/${model.fileName}');
        expect(file.conflict, isNull);
      });
    });

    // Light check of 8e1c008e (conv-recipe-copy-elsewhere), ruling R71:
    // ComfyUI's own download and the workflows' «Scarica i mancanti» put a
    // file at the top of its folder, by its bare name; four recipes have a
    // subfolder in their path (sd15/, sdxl/, flux/, wan22/) and read
    // «Mancano 1 file» on those copies, offering a second one.
    group('a copy where ComfyUI finds it (ruling R71)', () {
      /// Every file of [r] at the top of its folder, at its size, and
      /// [more].
      ModelFolderIndex flat(
        ModelCatalogEntry r, [
        List<IndexedFile> more = const [],
      ]) => ModelFolderIndex(
        rootExists: true,
        files: [
          for (final f in r.files)
            IndexedFile(folder: f.folder, relPath: f.fileName, bytes: f.bytes),
          ...more,
        ],
      );

      test('the four recipes with a subfolder in their path read ready on '
          'copies at the top of their folders, found at their bare names', () {
        for (final (id, headline) in [
          ('sd15', 'Pronta · 2,0 GB'),
          ('sdxl-base-1.0', 'Pronta · 6,5 GB'),
          ('flux1-dev-q6k-gguf', 'Pronta · 19 GB'),
          ('wan22-ti2v-5b', 'Pronta · 17 GB'),
        ]) {
          final r = _recipe(id);
          expect(r.files.any((f) => f.path.contains('/')), isTrue, reason: id);
          final names = {for (final f in r.files) f.fileName};
          final s = recipeStateOf(
            r,
            flat(r),
            // ComfyUI's loaders list them by those names.
            loaderNames: {
              for (final f in r.files) loaderFor(f.folder, f.fileName): names,
            },
          );
          expect(s.ready, isTrue, reason: id);
          expect(s.missing, isEmpty, reason: id);
          expect(s.missingBytes, 0, reason: id);
          expect(s.conflict, isNull, reason: id);
          expect(s.headline, headline, reason: id);
          expect(s.files.map((f) => f.listed), everyElement(isTrue));
          expect(
            [for (final f in s.files) f.found!.relPath],
            [for (final f in r.files) f.fileName],
            reason: id,
          );
        }
      });

      test('its own path first, then its bare name, then the other '
          'subfolders in order', () {
        final sd15 = _recipe('sd15');
        final file = sd15.files.single;
        IndexedFile at(String relPath) => IndexedFile(
          folder: 'checkpoints',
          relPath: relPath,
          bytes: file.bytes,
        );
        String? foundAt(List<IndexedFile> files) => recipeStateOf(
          sd15,
          ModelFolderIndex(rootExists: true, files: files),
        ).files.single.found?.relPath;
        final own = at(file.path);
        final bare = at(file.fileName);
        final b = at('b/${file.fileName}');
        final a = at('a/${file.fileName}');
        expect(foundAt([b, a, bare, own]), file.path);
        expect(foundAt([b, a, bare]), file.fileName);
        expect(foundAt([b, a]), 'a/${file.fileName}');
        // Another name that ends the same is no copy.
        expect(foundAt([at('mine/old-${file.fileName}')]), isNull);
      });

      test('a usable copy wins over another file at its own path: ready, no '
          'conflict', () {
        final sd15 = _recipe('sd15');
        final file = sd15.files.single;
        final s = recipeStateOf(
          sd15,
          ModelFolderIndex(
            rootExists: true,
            files: [
              IndexedFile(
                folder: 'checkpoints',
                relPath: file.path,
                bytes: file.bytes - 1,
              ),
              IndexedFile(
                folder: 'checkpoints',
                relPath: file.fileName,
                bytes: file.bytes,
              ),
            ],
          ),
        );
        expect(s.ready, isTrue);
        expect(s.files.single.found!.relPath, file.fileName);
        expect(s.files.single.conflict, isNull);
        expect(s.conflict, isNull);
      });

      test('a copy ComfyUI resolves to another file is not usable: another '
          'file at that path where ComfyUI reads first', () {
        // Wan's model at the top of diffusion_models, at its size; unet,
        // read first, holds another file of that name.
        final wan = _recipe('wan22-ti2v-5b');
        final model = wan.files.singleWhere(
          (f) => f.folder == 'diffusion_models',
        );
        final s = recipeStateOf(
          wan,
          flat(wan, [
            IndexedFile(
              folder: 'unet',
              relPath: model.fileName,
              bytes: model.bytes - 1,
            ),
          ]),
        );
        final file = s.files.singleWhere((f) => f.file == model);
        expect(s.ready, isFalse);
        expect(file.onDisk, isFalse);
        // Its own place is free: the download brings it there, where
        // ComfyUI finds it.
        expect(file.conflict, isNull);
        expect(s.missing, [model]);
        expect(s.headline, 'Mancano 1 file · 9,3 GB');
      });

      test('…and so is a copy in a subfolder that a folder read first holds '
          'another file at', () {
        final flux = _recipe('flux1-dev-q6k-gguf');
        final gguf = flux.files.singleWhere((f) => f.folder == 'unet');
        final s = recipeStateOf(
          flux,
          ModelFolderIndex(
            rootExists: true,
            files: [
              for (final f in flux.files)
                if (f != gguf)
                  IndexedFile(
                    folder: f.folder,
                    relPath: f.path,
                    bytes: f.bytes,
                  ),
              IndexedFile(
                folder: 'diffusion_models',
                relPath: 'mine/${gguf.fileName}',
                bytes: gguf.bytes,
              ),
              IndexedFile(
                folder: 'unet',
                relPath: 'mine/${gguf.fileName}',
                bytes: gguf.bytes + 1,
              ),
            ],
          ),
        );
        final file = s.files.singleWhere((f) => f.file == gguf);
        expect(s.ready, isFalse);
        expect(file.onDisk, isFalse);
        expect(file.conflict, isNull);
        expect(s.missing, [gguf]);
      });
    });

    test('another file at the destination is a conflict', () {
      final other = ModelFolderIndex(
        rootExists: true,
        files: [
          for (final f in thisMachineIndex.files)
            if (f.folder == 'vae' && f.relPath == 'ae.safetensors')
              const IndexedFile(
                folder: 'vae',
                relPath: 'ae.safetensors',
                bytes: 335304389,
              )
            else
              f,
        ],
      );
      final state = recipeStateOf(_recipe('z-image-turbo'), other);
      final vae = state.files.singleWhere((f) => f.file.folder == 'vae');
      expect(vae.onDisk, isFalse);
      expect(vae.conflict, 'Esiste già un ae.safetensors diverso');
      // The row says it before anyone fetches gigabytes that cannot land.
      expect(state.conflict, vae);
      expect(
        state.headline,
        "Mancano 3 file · 19 GB (c'è già un ae.safetensors diverso)",
      );
    });

    test('the same name with another size elsewhere is no conflict', () {
      final elsewhere = ModelFolderIndex(
        rootExists: true,
        files: [
          for (final f in thisMachineIndex.files)
            if (f.folder == 'vae' && f.relPath == 'ae.safetensors')
              const IndexedFile(
                folder: 'vae',
                relPath: 'old/ae.safetensors',
                bytes: 335304389,
              )
            else
              f,
        ],
      );
      final vae = recipeStateOf(
        _recipe('z-image-turbo'),
        elsewhere,
      ).files.singleWhere((f) => f.file.folder == 'vae');
      expect(vae.onDisk, isFalse);
      expect(vae.conflict, isNull);
    });

    test('the saved image model reads as its recipe', () {
      expect(
        recipeForImageModel('sd15/v1-5-pruned-emaonly-fp16.safetensors')!.id,
        'sd15',
      );
      expect(
        recipeForImageModel('v1-5-pruned-emaonly-fp16.safetensors')!.id,
        'sd15',
      );
      expect(recipeForImageModel('recipe:z-image-turbo')!.id, 'z-image-turbo');
      expect(recipeForImageModel('sdxl/juggernaut.safetensors'), isNull);
      expect(recipeForImageModel('recipe:qwen3-vl-4b'), isNull);
      expect(recipeForImageModel(''), isNull);
      // A recipe of several files has no single legacy name.
      expect(recipeForImageModel('flux/flux1-dev-Q6_K.gguf'), isNull);
    });
  });
}
