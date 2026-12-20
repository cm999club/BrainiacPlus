import 'package:brainiac_plus/core/image_engine/model_types.dart';
import 'package:brainiac_plus/core/model_catalog/recipe_state.dart';
import 'package:flutter_test/flutter_test.dart';

IndexedFile _f(String folder, String rel, int bytes) =>
    IndexedFile(folder: folder, relPath: rel, bytes: bytes);

void main() {
  test('familyLabelOf names the kind and the family', () {
    expect(
      familyLabelOf(_f('unet', 'wan22/wan2.2_ti2v_5B_fp16.safetensors', 1)),
      'Video (Wan 2.2)',
    );
    expect(
      familyLabelOf(_f('vae', 'wan_2.1_vae.safetensors', 1)),
      'Video (Wan 2.1)',
    );
    expect(
      familyLabelOf(_f('checkpoints', 'trellis2/m.safetensors', 1)),
      '3D (TRELLIS.2)',
    );
    expect(
      familyLabelOf(_f('checkpoints', '3d/hunyuan_3d_v2.1.safetensors', 1)),
      '3D (Hunyuan3D)',
    );
    expect(
      familyLabelOf(_f('checkpoints', 'hunyuan/video.safetensors', 1)),
      isNull,
    );
    expect(familyLabelOf(_f('checkpoints', 'sdxl/a.safetensors', 1)), isNull);
  });

  test('modelTypeOfFolder', () {
    expect(modelTypeOfFolder('unet'), ModelType.diffusion);
    expect(modelTypeOfFolder('clip'), ModelType.textEncoder);
    expect(modelTypeOfFolder('latent_upscale_models'), ModelType.upscaler);
    expect(modelTypeOfFolder('custom_nodes'), isNull);
    expect(modelTypeOfFolder('configs'), isNull);
    for (final f in weightFolders) {
      expect(modelTypeOfFolder(f), isNotNull, reason: f);
    }
  });

  test('familyOf', () {
    expect(familyOf(_f('unet', 'wan22/HighNoise/w.gguf', 1)), 'Wan 2.2');
    expect(
      familyOf(_f('checkpoints', 'ltx-video/a.safetensors', 1)),
      'LTX-Video',
    );
    expect(familyOf(_f('checkpoints', 'triposr/m.ckpt', 1)), 'TripoSR');
    expect(
      familyOf(_f('checkpoints', 'hunyuan3d/m.safetensors', 1)),
      'Hunyuan3D',
    );
    expect(familyOf(_f('checkpoints', 'sdxl/a.safetensors', 1)), isNull);
    // From the «Altri file» groups of the old images section: Wan 2.1 by
    // any of its marks, in any folder; a 3D family only with all of its.
    expect(
      familyOf(_f('diffusion_models', 'wan2.1_t2v_1.3B.safetensors', 1)),
      'Wan 2.1',
    );
    expect(familyOf(_f('vae', 'wan_2.1_vae.safetensors', 1)), 'Wan 2.1');
    expect(familyOf(_f('unet', 'wan22/x.gguf', 1)), 'Wan 2.2');
    expect(familyOf(_f('checkpoints', 'hunyuan/video.safetensors', 1)), isNull);
  });

  test('installedByType over this machine\'s shape', () {
    final index = ModelFolderIndex(
      rootExists: true,
      files: [
        _f('checkpoints', 'sd15/a.safetensors', 100),
        _f('checkpoints', 'sdxl/b.safetensors', 200),
        _f('checkpoints', 'trellis2/ckpts/t.safetensors', 50),
        _f('unet', 'wan22/HighNoise/h.gguf', 10),
        _f('unet', 'flux/f.gguf', 20),
        _f('text_encoders', 't5xxl_fp16.safetensors', 30),
        _f('vae', 'ae.safetensors', 5),
      ],
    );
    final groups = installedByType(
      index,
      usedBy: {
        'diffusion_models/f.gguf': ['Immagini'],
        'text_encoders/t5xxl_fp16.safetensors': ['Immagini', 'Video'],
      },
    );
    expect([for (final g in groups) g.type], ModelType.values);
    final by = {for (final g in groups) g.type: g};
    expect(by[ModelType.checkpoint]!.bytes, 350);
    expect(by[ModelType.lora]!.bytes, 0);
    expect(by[ModelType.lora]!.files, isEmpty);
    final trellis = by[ModelType.checkpoint]!.files.last;
    expect(trellis.family, 'TRELLIS.2');
    final flux = by[ModelType.diffusion]!.files.last;
    expect(flux.usedBy, ['Immagini']);
    expect(by[ModelType.diffusion]!.files.first.usedBy, isEmpty);
    expect(by[ModelType.textEncoder]!.files.single.usedBy, [
      'Immagini',
      'Video',
    ]);
  });
}
