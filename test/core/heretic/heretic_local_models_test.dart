import 'package:brainiac_plus/core/heretic/heretic_job.dart';
import 'package:brainiac_plus/core/heretic/heretic_local_models.dart';
import 'package:flutter_test/flutter_test.dart';

const _gb = 1000 * 1000 * 1000;
const _vram32 = 32 * _gb;

HereticLocalModel _m(int gb, {String? dtype}) => HereticLocalModel(
  name: 'x',
  path: '/x',
  source: HereticModelSource.folder,
  verdict: HereticModelVerdict.usable,
  ref: HereticModelRef.parse('/x'),
  bytes: gb * _gb,
  dtype: dtype,
);

void main() {
  group('verdict', () {
    test('a causal LM in safetensors is usable', () {
      final v = hereticVerdictOf(
        configText:
            '{"architectures":["Qwen3ForCausalLM"],'
            '"torch_dtype":"bfloat16"}',
        fileNames: ['config.json', 'model-00001-of-00002.safetensors'],
      );
      expect(v.verdict, HereticModelVerdict.usable);
      expect(v.architecture, 'Qwen3ForCausalLM');
      expect(v.dtype, 'bfloat16');
    });

    test('a multimodal model with a language model inside is usable', () {
      final v = hereticVerdictOf(
        configText:
            '{"architectures":["Gemma3ForConditionalGeneration"],'
            '"text_config":{"torch_dtype":"bfloat16"}}',
        fileNames: ['config.json', 'model.safetensors'],
      );
      expect(v.verdict, HereticModelVerdict.usable);
      expect(v.dtype, 'bfloat16');
    });

    test('GGUF only, without config', () {
      final v = hereticVerdictOf(
        configText: null,
        fileNames: ['Qwen3-8B-Q4_K_M.gguf'],
      );
      expect(v.verdict, HereticModelVerdict.gguf);
    });

    test('a text-to-speech or image model is not a text model', () {
      expect(
        hereticVerdictOf(
          configText: '{"architectures":["Qwen3TTSForSpeech"]}',
          fileNames: ['config.json', 'model.safetensors'],
        ).verdict,
        HereticModelVerdict.notText,
      );
      expect(
        hereticVerdictOf(
          configText: '{"_class_name":"UNet2DConditionModel"}',
          fileNames: ['config.json', 'model.safetensors'],
        ).verdict,
        HereticModelVerdict.notText,
      );
    });

    test('.bin weights only, or a broken config', () {
      expect(
        hereticVerdictOf(
          configText: '{"architectures":["LlamaForCausalLM"]}',
          fileNames: ['config.json', 'pytorch_model.bin'],
        ).verdict,
        HereticModelVerdict.noSafetensors,
      );
      expect(
        hereticVerdictOf(
          configText: '{not json',
          fileNames: ['config.json', 'model.safetensors'],
        ).verdict,
        HereticModelVerdict.notText,
      );
    });
  });

  group('fit on 32 GB', () {
    test('an 8B in bf16 fits, a 32B only in 4 bits, a 405B not at all', () {
      expect(hereticFitOf(_m(16), _vram32), HereticFit.fits);
      expect(hereticFitOf(_m(64), _vram32), HereticFit.fourBitOnly);
      expect(hereticFitOf(_m(800), _vram32), HereticFit.tooBig);
    });

    test('a float32 checkpoint loads in half its size', () {
      expect(hereticFitOf(_m(40, dtype: 'float32'), _vram32), HereticFit.fits);
    });

    test('no GPU or no size: unknown', () {
      expect(hereticFitOf(_m(16), null), HereticFit.unknown);
      expect(hereticFitOf(_m(0), _vram32), HereticFit.unknown);
    });
  });

  test('cache folder names to Hugging Face ids', () {
    expect(hfIdOfCacheFolder('models--Qwen--Qwen3-8B'), 'Qwen/Qwen3-8B');
    expect(
      hfIdOfCacheFolder('models--unsloth--bge-small-en-v1.5'),
      'unsloth/bge-small-en-v1.5',
    );
    expect(hfIdOfCacheFolder('datasets--a--b'), isNull);
    expect(hfIdOfCacheFolder('models--onlyowner'), isNull);
  });

  test('blockers in order, empty when it can start', () {
    expect(
      hereticBlockers(
        hasModel: true,
        fit: HereticFit.fits,
        fourBit: false,
        trialsValid: true,
        gpuHeld: false,
        otherRun: false,
      ),
      isEmpty,
    );
    expect(
      hereticBlockers(
        hasModel: true,
        fit: HereticFit.fourBitOnly,
        fourBit: false,
        trialsValid: false,
        gpuHeld: true,
        otherRun: false,
      ),
      [
        HereticBlocker.modelTooBig,
        HereticBlocker.badTrials,
        HereticBlocker.gpuBusy,
      ],
    );
    expect(
      hereticBlockers(
        hasModel: true,
        fit: HereticFit.fourBitOnly,
        fourBit: true,
        trialsValid: true,
        gpuHeld: false,
        otherRun: false,
      ),
      isEmpty,
    );
    expect(
      hereticBlockers(
        hasModel: false,
        fit: HereticFit.unknown,
        fourBit: false,
        trialsValid: true,
        gpuHeld: false,
        otherRun: true,
      ),
      [HereticBlocker.noModel, HereticBlocker.otherRun],
    );
  });

  test('sorted: usable first, by name', () {
    HereticLocalModel m(String n, HereticModelVerdict v) => HereticLocalModel(
      name: n,
      path: '/$n',
      source: HereticModelSource.folder,
      verdict: v,
      ref: v == HereticModelVerdict.usable
          ? HereticModelRef.parse('/$n')
          : null,
    );
    final sorted = sortHereticModels([
      m('zeta', HereticModelVerdict.usable),
      m('alpha', HereticModelVerdict.gguf),
      m('beta', HereticModelVerdict.usable),
    ]);
    expect(sorted.map((e) => e.name), ['beta', 'zeta', 'alpha']);
  });

  test('sizes in GB, Italian decimals', () {
    expect(hereticGb(16384000000), '16,4 GB');
    expect(hereticGb(140 * _gb), '140 GB');
  });
}
