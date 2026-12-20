/// Who made a model, a quantization of it or a variant, with the official
/// image that maker shows on Hugging Face.
///
/// The user asked on 2026-11-20 to always show the models' official logos
/// instead of a generic icon. Each image is the maker's own Hugging Face
/// avatar, downloaded once on 2026-11-20 (WebP, 200×200) and kept as it
/// came, not redrawn:
///
/// - [qwen]: organization `Qwen`, from
///   `https://huggingface.co/api/organizations/Qwen/avatar`.
/// - [deepseek]: organization `deepseek-ai`, from
///   `https://huggingface.co/api/organizations/deepseek-ai/avatar`.
/// - [unsloth]: organization `unsloth`, from
///   `https://huggingface.co/api/organizations/unsloth/avatar`.
/// - [huihui]: user `huihui-ai` (not an organization), from
///   `https://huggingface.co/api/users/huihui-ai/avatar`.
///
/// Nine more came the same day, when the user chose which makers to show
/// across the app: the catalog's own (Meta, Mistral AI, Google, Z.ai), the
/// ones common on Ollama (OpenAI, Microsoft, IBM, NVIDIA) and Anthropic, for
/// the Claude price chips of the costs page only. Each organization's
/// `https://huggingface.co/api/organizations/<org>/avatar` names an
/// `avatarUrl`, which served a 200×200 WebP, kept as it came:
///
/// - [meta]: `meta-llama`.
/// - [mistral]: `mistralai`.
/// - [google]: `google`.
/// - [zai]: `zai-org` (GLM).
/// - [openai]: `openai`.
/// - [microsoft]: `microsoft`.
/// - [ibm]: `ibm-granite`.
/// - [nvidia]: `nvidia`.
/// - [anthropic]: `Anthropic`.
///
/// One more came that evening, for Qwen's Turbo GGUF, with the user's OK
/// in the session that added it:
///
/// - [davidau]: user `DavidAU` (not an organization), from
///   `https://huggingface.co/api/users/DavidAU/avatar`: a 200×200 WebP of
///   15 126 bytes, opaque, kept as it came.
///
/// Eight more came on 2026-11-24, for the image and video models of the
/// ComfyUI engine card. Each organization's
/// `https://huggingface.co/api/organizations/<org>/avatar` names an
/// `avatarUrl`, a 200×200 WebP on `cdn-avatars.huggingface.co`, kept as it
/// came:
///
/// - [blackForestLabs]: `black-forest-labs` (FLUX).
/// - [stabilityAi]: `stabilityai` (Stable Diffusion).
/// - [tongyi]: `Tongyi-MAI` (Z-Image).
/// - [wan]: `Wan-AI` (Wan).
/// - [lightricks]: `Lightricks` (LTX).
/// - [tencent]: `tencent` (Hunyuan).
/// - [minimax]: `MiniMaxAI`.
/// - [krea]: `krea`.
///
/// `openai.webp` and `google.webp` also serve `ServiceLogo.chatGpt` and
/// `ServiceLogo.google`, two of Personalizzato's logos.
///
/// The logos are their owners' trademarks, used only to say which model it
/// is, and not modified. A GGUF carries no icon of its own, so unlike the
/// ArtCraft apps (whose logos are read from disk and never committed) the
/// files live in the repo, in `assets/images/model_logos/`.
enum ModelMaker {
  qwen('Qwen', 'assets/images/model_logos/qwen.webp'),
  deepseek('DeepSeek', 'assets/images/model_logos/deepseek.webp'),
  unsloth('unsloth', 'assets/images/model_logos/unsloth.webp'),
  huihui('huihui-ai', 'assets/images/model_logos/huihui.webp'),
  davidau('DavidAU', 'assets/images/model_logos/davidau.webp'),
  meta('Meta', 'assets/images/model_logos/meta.webp'),
  mistral('Mistral AI', 'assets/images/model_logos/mistral.webp'),
  google('Google', 'assets/images/model_logos/google.webp'),
  zai('Z.ai', 'assets/images/model_logos/zai.webp'),
  openai('OpenAI', 'assets/images/model_logos/openai.webp'),
  microsoft('Microsoft', 'assets/images/model_logos/microsoft.webp'),
  ibm('IBM', 'assets/images/model_logos/ibm.webp'),
  nvidia('NVIDIA', 'assets/images/model_logos/nvidia.webp'),
  anthropic('Anthropic', 'assets/images/model_logos/anthropic.webp'),
  blackForestLabs(
    'Black Forest Labs',
    'assets/images/model_logos/blackforestlabs.webp',
  ),
  stabilityAi('Stability AI', 'assets/images/model_logos/stabilityai.webp'),
  tongyi('Tongyi-MAI', 'assets/images/model_logos/tongyi.webp'),
  wan('Wan-AI', 'assets/images/model_logos/wanai.webp'),
  lightricks('Lightricks', 'assets/images/model_logos/lightricks.webp'),
  tencent('Tencent', 'assets/images/model_logos/tencent.webp'),
  minimax('MiniMax', 'assets/images/model_logos/minimax.webp'),
  krea('Krea', 'assets/images/model_logos/krea.webp');

  const ModelMaker(this.label, this.asset);

  /// The maker's name, as it writes it.
  final String label;

  /// The bundled image, declared in `pubspec.yaml`.
  final String asset;
}
