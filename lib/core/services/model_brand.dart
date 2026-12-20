import 'model_maker.dart';

/// Who made a model ([maker]) and, for a variant, who remade it
/// ([remaker]: the small badge on the logo's corner, huihui-ai on the Qwen
/// it abliterated).
class ModelBrand {
  final ModelMaker maker;
  final ModelMaker? remaker;

  const ModelBrand(this.maker, {this.remaker});

  @override
  bool operator ==(Object other) =>
      other is ModelBrand && other.maker == maker && other.remaker == remaker;

  @override
  int get hashCode => Object.hash(maker, remaker);

  @override
  String toString() =>
      'ModelBrand(${maker.name}${remaker == null ? '' : ' + ${remaker!.name}'})';
}

/// The families each maker names its models by, most specific maker first:
/// a remaker that puts its own name on another's model (NVIDIA's Nemotron
/// on a Llama, DeepSeek's R1 distilled into a Qwen) comes before the base,
/// and Meta comes last because Llama is the base most often remade.
///
/// Cloud names are left out on purpose (`claude`, `gemini`, `gpt-4o`,
/// `sonnet`, `opus`): served by Ollama, a model with such a name is a local
/// model renamed (on this machine `claude-3-5-sonnet-latest` was a Qwen2.5
/// 32B), and the cloud maker's logo would be wrong. `gptoss` is the word
/// [_words] makes of `gpt` followed by `oss`, OpenAI's open weights; in the
/// same way `stablediffusion` is `stable diffusion` and `zimage` is `z image`
/// (`Z-Image`), while `qwen` stays first so Qwen-Image is Qwen's.
const List<(Set<String>, ModelMaker)> _families = [
  ({'nemotron'}, ModelMaker.nvidia),
  ({'deepseek'}, ModelMaker.deepseek),
  ({'qwen', 'qwq', 'qvq', 'codeqwen'}, ModelMaker.qwen),
  (
    {
      'mistral',
      'mixtral',
      'ministral',
      'codestral',
      'devstral',
      'magistral',
      'pixtral',
      'mathstral',
      'voxtral',
    },
    ModelMaker.mistral,
  ),
  (
    {
      'gemma',
      'codegemma',
      'paligemma',
      'medgemma',
      'shieldgemma',
      'embeddinggemma',
    },
    ModelMaker.google,
  ),
  ({'phi'}, ModelMaker.microsoft),
  ({'glm', 'chatglm', 'codegeex'}, ModelMaker.zai),
  ({'granite'}, ModelMaker.ibm),
  ({'gptoss'}, ModelMaker.openai),
  ({'flux'}, ModelMaker.blackForestLabs),
  ({'sd', 'sdxl', 'stablediffusion'}, ModelMaker.stabilityAi),
  ({'zimage'}, ModelMaker.tongyi),
  ({'wan'}, ModelMaker.wan),
  ({'ltx', 'ltxv'}, ModelMaker.lightricks),
  ({'hunyuan', 'hunyuanvideo'}, ModelMaker.tencent),
  ({'minimax'}, ModelMaker.minimax),
  ({'krea'}, ModelMaker.krea),
  ({'llama', 'codellama'}, ModelMaker.meta),
];

/// The words that put a remaker's badge on a model.
const Map<String, ModelMaker> _remakers = {
  'huihui': ModelMaker.huihui,
  'davidau': ModelMaker.davidau,
  'unsloth': ModelMaker.unsloth,
};

final RegExp _letters = RegExp('[a-z]+');

/// The words of a model's name: its runs of letters, lowercased, with the
/// tag after the last `:` and a `.gguf` ending left out. Every `/` segment
/// counts (`hf.co/unsloth/Qwen3-32B-GGUF`, `huihui_ai/qwen3-abliterated`).
/// Whole words only, so `dolphin` is not `phi` and `tinyllama` not `llama`.
Set<String> _words(String name) {
  var n = name.trim().toLowerCase();
  final colon = n.lastIndexOf(':');
  if (colon >= 0) n = n.substring(0, colon);
  if (n.endsWith('.gguf')) n = n.substring(0, n.length - '.gguf'.length);
  final words = [for (final m in _letters.allMatches(n)) m.group(0)!];
  return {
    ...words,
    for (var i = 0; i + 1 < words.length; i++)
      if (words[i] == 'gpt' && words[i + 1] == 'oss')
        'gptoss'
      else if (words[i] == 'stable' && words[i + 1] == 'diffusion')
        'stablediffusion'
      else if (words[i] == 'z' && words[i + 1] == 'image')
        'zimage',
  };
}

/// Who made the model called [name] (an Ollama tag, a server's model id, a
/// GGUF file, a catalog name), from the name alone; null when no family in
/// it is known, so that a doubtful name shows no logo rather than a wrong
/// one.
ModelBrand? modelBrandOf(String? name) {
  if (name == null) return null;
  final words = _words(name);
  if (words.isEmpty) return null;
  ModelMaker? maker;
  for (final (family, who) in _families) {
    if (words.any(family.contains)) {
      maker = who;
      break;
    }
  }
  if (maker == null) return null;
  ModelMaker? remaker;
  for (final MapEntry(key: word, value: who) in _remakers.entries) {
    if (words.contains(word) && who != maker) {
      remaker = who;
      break;
    }
  }
  return ModelBrand(maker, remaker: remaker);
}
