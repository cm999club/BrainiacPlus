// The one download decision of every row of the image engine's pages (a
// workflow of ComfyUI, a suggestion's pipeline, a GGUF version): what the
// disk has of its files, by the rules of `templateStateOf` and
// `recipeStateOf`, and what the row then says and offers. Pure: no widget.
import 'package:brainiac_plus/core/image_engine/comfy_templates.dart';
import 'package:brainiac_plus/core/model_catalog/image_catalog.dart';
import 'package:brainiac_plus/core/model_catalog/recipe_state.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/image_engine/row_download.dart';
import 'package:flutter_test/flutter_test.dart';

/// Nothing holds a download back.
String? _free(int? bytes) => null;

TemplateFile _file(String directory, String name, {int? bytes, String? url}) =>
    TemplateFile(
      name: name,
      directory: directory,
      url:
          url ??
          'https://huggingface.co/Comfy-Org/x/resolve/main/split_files/'
              '$directory/$name',
      bytes: bytes,
    );

IndexedFile _f(String folder, String rel, int bytes) =>
    IndexedFile(folder: folder, relPath: rel, bytes: bytes);

void main() {
  group('downloadDecision: one order for every row', () {
    const need = DownloadNeed(missing: 2, bytes: 20830591386);

    test('the disk not read yet: nothing said, nothing offered', () {
      expect(downloadDecision(null, running: false, suits: true, wait: _free), (
        words: null,
        blocker: null,
      ));
    });

    test('nothing missing, or this row downloading now: nothing', () {
      expect(
        downloadDecision(
          const DownloadNeed(),
          running: false,
          suits: true,
          wait: _free,
        ),
        (words: null, blocker: null),
      );
      expect(downloadDecision(need, running: true, suits: true, wait: _free), (
        words: null,
        blocker: null,
      ));
    });

    test('files the app does not download: why, one or more, no offer', () {
      expect(
        downloadDecision(
          const DownloadNeed(missing: 2, notOurs: 1, bytes: null),
          running: false,
          suits: true,
          wait: _free,
        ),
        (
          words: null,
          blocker: 'Questo file la app non lo scarica: aprilo in ComfyUI.',
        ),
      );
      expect(
        downloadDecision(
          const DownloadNeed(missing: 2, notOurs: 2, bytes: null),
          running: false,
          suits: true,
          wait: _free,
        ),
        (
          words: null,
          blocker: 'Questi file la app non li scarica: aprili in ComfyUI.',
        ),
      );
    });

    // C2 (re-review of fix A): the sentence names the folder of the other
    // file, as the recipe rows do: the file line names the declared folder,
    // which may not be where it sits.
    test('another file where ComfyUI reads first: the sentence names its '
        'folder', () {
      expect(
        downloadDecision(
          const DownloadNeed(
            missing: 1,
            inTheWay: 'z_image_turbo_bf16.safetensors',
            inTheWayIn: 'unet',
            bytes: 12309866400,
          ),
          running: false,
          suits: true,
          wait: _free,
        ),
        (
          words: null,
          blocker:
              'Esiste già un z_image_turbo_bf16.safetensors diverso in unet: '
              'spostalo o rinominalo, poi controlla di nuovo.',
        ),
      );
    });

    test('another file where one would go: why, no offer', () {
      expect(
        downloadDecision(
          const DownloadNeed(
            missing: 2,
            inTheWay: 'flux2-vae.safetensors',
            bytes: 8087317004,
          ),
          running: false,
          suits: true,
          wait: _free,
        ),
        (words: null, blocker: 'Esiste già un flux2-vae.safetensors diverso'),
      );
    });

    test('what the disk says comes before the pick: a pick that does not '
        'suit offers nothing and says nothing (its pill does)', () {
      expect(
        downloadDecision(need, running: false, suits: false, wait: _free),
        (words: null, blocker: null),
      );
      expect(
        downloadDecision(
          const DownloadNeed(missing: 1, inTheWay: 'ae.safetensors'),
          running: false,
          suits: false,
          wait: _free,
        ),
        (words: null, blocker: 'Esiste già un ae.safetensors diverso'),
      );
    });

    test('no size to say: why, no offer; «fino a» the workflow\'s own', () {
      expect(
        downloadDecision(
          const DownloadNeed(missing: 2, bytes: null),
          running: false,
          suits: true,
          wait: _free,
        ),
        (
          words: null,
          blocker:
              'Il peso dei file non è ancora noto: la app scarica solo '
              'dicendolo.',
        ),
      );
      expect(
        downloadDecision(
          const DownloadNeed(missing: 2, bytes: null, upTo: 20830591386),
          running: false,
          suits: true,
          wait: _free,
        ),
        (words: 'fino a 19,4 GB', blocker: null),
      );
    });

    test('the words and the wait: the wait is asked with the known bytes', () {
      final asked = <int?>[];
      expect(
        downloadDecision(
          need,
          running: false,
          suits: true,
          wait: (bytes) {
            asked.add(bytes);
            return 'Un altro scaricamento è in corso: x';
          },
        ),
        (words: '19,4 GB', blocker: 'Un altro scaricamento è in corso: x'),
      );
      downloadDecision(
        const DownloadNeed(missing: 2, bytes: null, upTo: 20830591386),
        running: false,
        suits: true,
        wait: (bytes) {
          asked.add(bytes);
          return null;
        },
      );
      expect(asked, [20830591386, null]);
    });
  });

  group('what a download would bring', () {
    test('a workflow\'s files, by templateStateOf: missing, not ours, the '
        'first in the way, their bytes when every one is known', () {
      final t = const ComfyTemplate(name: 'w', title: 'w', category: 'Image')
          .copyWithWorkflow(
            files: [
              _file('diffusion_models', 'a.safetensors', bytes: 10),
              _file('vae', 'b.safetensors', bytes: 20),
              _file('vae', 'c.safetensors', bytes: 30),
              _file(
                'checkpoints',
                'd.ckpt',
                url: 'https://huggingface.co/o/r/resolve/main/d.ckpt',
              ),
            ],
            nodeTypes: const {},
          );
      final index = ModelFolderIndex(
        rootExists: true,
        files: [
          _f('diffusion_models', 'sub/a.safetensors', 10),
          _f('vae', 'b.safetensors', 99),
        ],
      );
      final state = templateStateOf(t, index, facts: null, comfyVersion: null);
      final need = needOfTemplateFiles(state, upTo: 1000);
      expect(need.missing, 3);
      expect(need.notOurs, 1);
      expect(need.inTheWay, 'b.safetensors');
      expect(need.bytes, isNull);
      expect(need.upTo, 1000);
      final ours = needOfTemplateFiles(
        state,
        only: (f) => f.directory == 'vae',
      );
      expect(ours.missing, 2);
      expect(ours.notOurs, 0);
      expect(ours.bytes, 50);
    });

    // Ruling R58, the review's scenario (a): ComfyUI reads unet before
    // diffusion_models, so a download into diffusion_models would never be
    // what its loader loads.
    test('a workflow\'s file hidden by another of its name where ComfyUI '
        'reads first: no «Scarica», «Esiste già … diverso»', () {
      final model = _file(
        'diffusion_models',
        'z_image_turbo_bf16.safetensors',
        bytes: 12309866400,
      );
      final t = const ComfyTemplate(
        name: 'z',
        title: 'z',
        category: 'Image',
      ).copyWithWorkflow(files: [model], nodeTypes: const {});
      final state = templateStateOf(
        t,
        ModelFolderIndex(
          rootExists: true,
          files: [_f('unet', 'z_image_turbo_bf16.safetensors', 11000000000)],
        ),
        facts: null,
        comfyVersion: null,
      );
      expect(
        downloadDecision(
          needOfTemplateFiles(state),
          running: false,
          suits: true,
          wait: _free,
        ),
        (
          words: null,
          blocker:
              'Esiste già un z_image_turbo_bf16.safetensors diverso in unet: '
              'spostalo o rinominalo, poi controlla di nuovo.',
        ),
      );
    });

    test('a workflow\'s file only in a subfolder: nothing to download', () {
      final t = const ComfyTemplate(name: 'w', title: 'w', category: 'Video')
          .copyWithWorkflow(
            files: [
              _file(
                'diffusion_models',
                'wan2.2_ti2v_5B_fp16.safetensors',
                bytes: 9999658848,
              ),
            ],
            nodeTypes: const {},
          );
      final state = templateStateOf(
        t,
        ModelFolderIndex(
          rootExists: true,
          files: [
            _f(
              'diffusion_models',
              'wan22/wan2.2_ti2v_5B_fp16.safetensors',
              9999658848,
            ),
          ],
        ),
        facts: null,
        comfyVersion: null,
      );
      final need = needOfTemplateFiles(state);
      expect(need.missing, 0);
      expect(downloadDecision(need, running: false, suits: true, wait: _free), (
        words: null,
        blocker: null,
      ));
    });

    test('a recipe\'s files, by recipeStateOf: what is left of the missing, '
        'a .part counted, the first in the way', () {
      final recipe = recipeEntries.singleWhere((r) => r.id == 'z-image-turbo');
      final model = recipe.files.firstWhere(
        (f) => f.folder == 'diffusion_models',
      );
      final vae = recipe.files.firstWhere((f) => f.folder == 'vae');
      final state = recipeStateOf(
        recipe,
        ModelFolderIndex(
          rootExists: true,
          files: [_f(vae.folder, vae.path, vae.bytes - 1)],
          partials: {model.sha256: 1000},
        ),
      );
      final need = needOfRecipeFiles(state.files);
      expect(need.missing, recipe.files.length);
      expect(need.inTheWay, vae.fileName);
      expect(need.bytes, state.missingBytes);
      expect(need.notOurs, 0);
    });

    test('a file at a place of its own (a GGUF version in unet/<repo>/): on '
        'the disk by name anywhere in its pair, in the way only at its own '
        'place', () {
      DownloadNeed at(List<IndexedFile> files) => needOfPlace(
        ModelFolderIndex(rootExists: true, files: files),
        folder: 'unet',
        destPath: 'Z-Image-Turbo-GGUF/z-image-turbo-Q6_K.gguf',
        bytes: 7408779264,
      );
      final none = at(const []);
      expect((none.missing, none.inTheWay, none.bytes), (1, null, 7408779264));
      final there = at([
        _f('diffusion_models', 'gguf/z-image-turbo-Q6_K.gguf', 7408779264),
      ]);
      expect((there.missing, there.bytes), (0, 0));
      final elsewhere = at([_f('unet', 'z-image-turbo-Q6_K.gguf', 5)]);
      expect((elsewhere.missing, elsewhere.inTheWay), (1, null));
      final inTheWay = at([
        _f('unet', 'Z-Image-Turbo-GGUF/z-image-turbo-Q6_K.gguf', 5),
      ]);
      expect(
        (inTheWay.missing, inTheWay.inTheWay),
        (1, 'z-image-turbo-Q6_K.gguf'),
      );
    });

    test('a file at a place of its own, in a folder read in part: not '
        'read, no «Scarica», and the row says why', () {
      final need = needOfPlace(
        const ModelFolderIndex(rootExists: true, cutFolders: {'unet'}),
        folder: 'unet',
        destPath: 'Z-Image-Turbo-GGUF/z-image-turbo-Q6_K.gguf',
        bytes: 7408779264,
      );
      expect(need.missing, 0);
      expect(
        need.notRead,
        '1 file non letto: la cartella unet ha più di 400 file, la app ne '
        'legge 400',
      );
      expect(downloadDecision(need, running: false, suits: true, wait: _free), (
        words: null,
        blocker: need.notRead,
      ));
      // Read whole, the same file is missing.
      expect(
        needOfPlace(
          const ModelFolderIndex(rootExists: true),
          folder: 'unet',
          destPath: 'Z-Image-Turbo-GGUF/z-image-turbo-Q6_K.gguf',
          bytes: 7408779264,
        ).missing,
        1,
      );
    });

    test('a recipe\'s file not read is not downloaded', () {
      final recipe = recipeEntries.singleWhere(
        (r) => r.id == 'qwen-image-2512',
      );
      final state = recipeStateOf(
        recipe,
        const ModelFolderIndex(rootExists: true, cutFolders: {'loras'}),
      );
      final need = needOfRecipeFiles(state.files);
      expect(need.missing, recipe.files.length - 1);
      expect(
        need.bytes,
        recipe.files
            .where((f) => f.folder != 'loras')
            .fold<int>(0, (sum, f) => sum + f.bytes),
      );
      // …and said (C1): with nothing else missing, it is the row's reason.
      expect(
        need.notRead,
        '1 file non letto: la cartella loras ha più di 400 file, la app ne '
        'legge 400',
      );
    });

    test('needs add up; one unknown size makes the sum unknown', () {
      final sum = needOfAll(const [
        DownloadNeed(missing: 1, bytes: 10),
        DownloadNeed(missing: 2, notOurs: 1, inTheWay: 'x', bytes: 5),
        DownloadNeed(missing: 1, inTheWay: 'y', bytes: 1),
      ]);
      expect(
        (sum.missing, sum.notOurs, sum.inTheWay, sum.bytes),
        (4, 1, 'x', 16),
      );
      expect(
        needOfAll(const [
          DownloadNeed(missing: 1, bytes: 10),
          DownloadNeed(missing: 1, bytes: null),
        ]).bytes,
        isNull,
      );
    });

    test('the line: «Mancano 2 file · 19,4 GB», «Manca 1 file · fino a …», '
        'none when nothing is missing', () {
      expect(
        needLine(const DownloadNeed(missing: 2, bytes: 20830591386)),
        'Mancano 2 file · 19,4 GB',
      );
      expect(
        needLine(const DownloadNeed(missing: 1, bytes: null, upTo: 9341553869)),
        'Manca 1 file · fino a 8,7 GB',
      );
      expect(
        needLine(const DownloadNeed(missing: 3, bytes: null)),
        'Mancano 3 file',
      );
      expect(needLine(const DownloadNeed()), isNull);
    });
  });
}
