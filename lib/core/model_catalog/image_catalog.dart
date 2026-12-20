/// The curated image models: readers in Ollama and ComfyUI recipes, checked
/// on [imageCatalogCheckedOn] with `dart run tool/model_catalog_check.dart`
/// (spec 2026-11-20-images-settings, «Catalogo curato»).
///
/// Shipped in code, never searched online. Every recipe file is pinned to a
/// 40-hex revision with its SHA-256 and exact size, every reader carries the
/// exact layer sum of its manifest in Ollama's registry. VRAM peaks are
/// estimates until measured on this machine. No projector (question 1) and
/// no ComfyUI text generator: they are not readers of the chat.
library;

import 'model_catalog_entry.dart';

/// The day sizes, hashes and licences were checked. An entry added since
/// carries its own, later day in `checkedOn`.
const imageCatalogCheckedOn = '2026-11-20';

// Pinned revisions: the `main` commit of each repository on the check day.
const _zImageRev = '6fc90a3b1b653e935a0d175e260736de25b84df5';
const _flux2KleinRev = '5b3abca5c0dc1ecd4eaf3340868d09063fc1c965';
const _sd15Rev = '9cfd069101959ca3828bf9c04a4419870832b74f';
const _sdxlRev = '462165984030d82259a11f4367a4eed129e94a7b';
const _fluxGgufRev = '3c60ac659f4b1f2ab3ca8bd4488272069b36a148';
const _fluxEncodersRev = '6af2a98e3f615bdfa612fbd85da93d1ed5f69ef5';
const _qwenImageRev = '1f12b17be14c89b026c51a91d67c32f84bb047bc';
const _qwenLightningRev = '4609161e308ce82018a42c2a0c9b107e865bb751';

// Wan 2.2 TI2V 5B came in later, checked on its own day: the `main` commit
// of Comfy-Org's two Wan repositories that day, under the names Hugging
// Face now gives them (`Wan_2.2_ComfyUI_Repackaged` and
// `Wan_2.1_ComfyUI_repackaged` redirect there).
const _wanCheckedOn = '2026-11-23';
const _wan22Rev = '5df3a4a3ed0628002308022198249dbbbd045d09';
const _wan21Rev = 'd6258323e18f14c60d37899da97ca555f3118259';

/// FLUX's VAE, byte for byte the one Z-Image Turbo ships.
const _fluxAe = ModelFile(
  folder: 'vae',
  path: 'ae.safetensors',
  repo: 'Comfy-Org/Z-Image-Turbo',
  revision: _zImageRev,
  repoPath: 'split_files/vae/ae.safetensors',
  bytes: 335304388,
  sha256: 'afc8e28272cd15db3919bacdb6918ce9c1ed22e96cb12c4d5ed0fba823529e38',
  sharedKey: 'flux_ae',
);

/// Qwen3 4B as a text encoder, shared by Z-Image Turbo and FLUX.2 klein.
const _qwen3_4b = ModelFile(
  folder: 'text_encoders',
  path: 'qwen_3_4b.safetensors',
  repo: 'Comfy-Org/Z-Image-Turbo',
  revision: _zImageRev,
  repoPath: 'split_files/text_encoders/qwen_3_4b.safetensors',
  bytes: 8044982048,
  sha256: '6c671498573ac2f7a5501502ccce8d2b08ea6ca2f661c458e708f36b36edfc5a',
  sharedKey: 'qwen_3_4b',
);

const _apache = ModelLicence('Apache-2.0');

const List<ModelCatalogEntry> imageCatalog = [
  // ── Readers (Ollama) ────────────────────────────────────────────────
  ModelCatalogEntry(
    id: 'qwen3-vl-4b',
    title: 'Qwen3-VL 4B',
    maker: 'qwen3-vl',
    job: ImageJob.readImages,
    runtime: ModelRuntime.ollama,
    tier: ModelTier.light,
    purpose: ModelPurpose.general,
    ollamaTag: 'qwen3-vl:4b',
    downloadBytes: 3336619180,
    weightsBytes: 3336619180,
    peakVramBytes: 4831838208,
    cpuViable: true,
    minOllama: '0.12.7',
    licence: _apache,
    family: 'qwen3-vl',
    sources: [
      'https://ollama.com/library/qwen3-vl',
      'https://huggingface.co/Qwen/Qwen3-VL-4B-Instruct',
    ],
    checkedOn: imageCatalogCheckedOn,
  ),
  ModelCatalogEntry(
    id: 'qwen3-vl-8b',
    title: 'Qwen3-VL 8B',
    maker: 'qwen3-vl',
    job: ImageJob.readImages,
    runtime: ModelRuntime.ollama,
    tier: ModelTier.balanced,
    purpose: ModelPurpose.general,
    ollamaTag: 'qwen3-vl:8b',
    downloadBytes: 6190971699,
    weightsBytes: 6190971699,
    peakVramBytes: 8053063680,
    cpuViable: true,
    minOllama: '0.12.7',
    licence: _apache,
    family: 'qwen3-vl',
    sources: ['https://ollama.com/library/qwen3-vl'],
    checkedOn: imageCatalogCheckedOn,
  ),
  ModelCatalogEntry(
    id: 'gemma4-12b',
    title: 'Gemma 4 12B',
    maker: 'gemma4',
    job: ImageJob.readImages,
    runtime: ModelRuntime.ollama,
    tier: ModelTier.balanced,
    purpose: ModelPurpose.general,
    ollamaTag: 'gemma4:12b',
    downloadBytes: 8021618941,
    weightsBytes: 8021618941,
    peakVramBytes: 10200547328,
    cpuViable: true,
    licence: _apache,
    family: 'gemma4',
    sources: [
      'https://ollama.com/library/gemma4',
      'https://huggingface.co/google/gemma-4-26B-A4B-it',
    ],
    checkedOn: imageCatalogCheckedOn,
  ),
  ModelCatalogEntry(
    id: 'gemma4-26b',
    title: 'Gemma 4 26B',
    maker: 'gemma4',
    job: ImageJob.readImages,
    runtime: ModelRuntime.ollama,
    tier: ModelTier.best,
    purpose: ModelPurpose.general,
    ollamaTag: 'gemma4:26b',
    downloadBytes: 18731025629,
    weightsBytes: 18731025629,
    peakVramBytes: 21474836480,
    licence: _apache,
    family: 'gemma4',
    sources: ['https://ollama.com/library/gemma4'],
    checkedOn: imageCatalogCheckedOn,
  ),
  ModelCatalogEntry(
    id: 'glm-ocr-q8',
    title: 'GLM-OCR',
    maker: 'glm-ocr',
    job: ImageJob.readImages,
    runtime: ModelRuntime.ollama,
    tier: ModelTier.light,
    purpose: ModelPurpose.documents,
    // Not `latest`: that one is bf16.
    ollamaTag: 'glm-ocr:q8_0',
    downloadBytes: 1819687501,
    weightsBytes: 1819687501,
    peakVramBytes: 2684354560,
    cpuViable: true,
    licence: ModelLicence('MIT'),
    family: 'glm-ocr',
    sources: [
      'https://ollama.com/library/glm-ocr',
      'https://huggingface.co/zai-org/GLM-OCR',
    ],
    checkedOn: imageCatalogCheckedOn,
  ),
  ModelCatalogEntry(
    id: 'qwen3.8-27b',
    title: 'Qwen3.8 27B',
    maker: 'qwen3.8',
    job: ImageJob.readImages,
    runtime: ModelRuntime.ollama,
    tier: ModelTier.best,
    purpose: ModelPurpose.general,
    ollamaTag: 'qwen3.8:27b',
    downloadBytes: 17741872154,
    weightsBytes: 17741872154,
    peakVramBytes: 23622320128,
    licence: _apache,
    sameWeightsAs: 'llamacpp:qwen3.8-27b',
    family: 'qwen3.8',
    sources: [
      'https://ollama.com/library/qwen3.8',
      'https://huggingface.co/Qwen/Qwen3.8-27B',
    ],
    checkedOn: imageCatalogCheckedOn,
  ),
  ModelCatalogEntry(
    id: 'llama3.2-vision-11b',
    title: 'Llama 3.2 Vision 11B',
    maker: 'llama3.2-vision',
    job: ImageJob.readImages,
    runtime: ModelRuntime.ollama,
    tier: ModelTier.balanced,
    purpose: ModelPurpose.general,
    ollamaTag: 'llama3.2-vision:11b',
    downloadBytes: 7816589186,
    weightsBytes: 7816589186,
    peakVramBytes: 9663676416,
    cpuViable: true,
    licence: ModelLicence(
      'Llama 3.2 Community License',
      use: LicenceUse.conditional,
      euExcluded: true,
    ),
    family: 'llama3.2-vision',
    sources: [
      'https://ollama.com/library/llama3.2-vision',
      'https://www.llama.com/faq/',
    ],
    checkedOn: imageCatalogCheckedOn,
  ),
  // Superseded: recognised when installed, never suggested.
  ModelCatalogEntry(
    id: 'qwen2.5vl-7b',
    title: 'Qwen2.5-VL 7B',
    maker: 'qwen2.5vl',
    job: ImageJob.readImages,
    runtime: ModelRuntime.ollama,
    tier: ModelTier.balanced,
    purpose: ModelPurpose.general,
    ollamaTag: 'qwen2.5vl:7b',
    downloadBytes: 5969245856,
    weightsBytes: 5969245856,
    peakVramBytes: 7516192768,
    cpuViable: true,
    licence: _apache,
    family: 'qwen2.5vl',
    suggest: false,
    sources: [
      'https://ollama.com/library/qwen2.5vl',
      'https://huggingface.co/Qwen/Qwen2.5-VL-7B-Instruct',
    ],
    checkedOn: imageCatalogCheckedOn,
  ),
  ModelCatalogEntry(
    id: 'minicpm-v-8b',
    title: 'MiniCPM-V 8B',
    job: ImageJob.readImages,
    runtime: ModelRuntime.ollama,
    tier: ModelTier.balanced,
    purpose: ModelPurpose.general,
    ollamaTag: 'minicpm-v:8b',
    downloadBytes: 5473838466,
    weightsBytes: 5473838466,
    peakVramBytes: 7516192768,
    cpuViable: true,
    licence: ModelLicence('MiniCPM Model License', use: LicenceUse.conditional),
    family: 'minicpm-v',
    suggest: false,
    sources: [
      'https://ollama.com/library/minicpm-v',
      'https://huggingface.co/openbmb/MiniCPM-V-2_6',
    ],
    checkedOn: imageCatalogCheckedOn,
  ),

  // ── Recipes (ComfyUI) ───────────────────────────────────────────────
  ModelCatalogEntry(
    id: 'sd15',
    title: 'SD 1.5',
    maker: 'sd15',
    job: ImageJob.makeImages,
    runtime: ModelRuntime.comfyui,
    tier: ModelTier.light,
    purpose: ModelPurpose.textToImage,
    files: [
      ModelFile(
        folder: 'checkpoints',
        path: 'sd15/v1-5-pruned-emaonly-fp16.safetensors',
        repo: 'Comfy-Org/stable-diffusion-1.5',
        revision: _sd15Rev,
        repoPath: 'v1-5-pruned-emaonly-fp16.safetensors',
        bytes: 2132696762,
        sha256:
            'e9476a13728cd75d8279f6ec8bad753a66a1957ca375a1464dc63b37db6e3916',
      ),
    ],
    downloadBytes: 2132696762,
    weightsBytes: 2132696762,
    peakVramBytes: 3758096384,
    comfyNodes: {'CheckpointLoaderSimple'},
    licence: ModelLicence('CreativeML OpenRAIL-M', use: LicenceUse.conditional),
    sources: ['https://huggingface.co/Comfy-Org/stable-diffusion-1.5'],
    checkedOn: imageCatalogCheckedOn,
  ),
  ModelCatalogEntry(
    id: 'sdxl-base-1.0',
    title: 'SDXL 1.0',
    maker: 'sdxl',
    job: ImageJob.makeImages,
    runtime: ModelRuntime.comfyui,
    tier: ModelTier.balanced,
    purpose: ModelPurpose.textToImage,
    files: [
      ModelFile(
        folder: 'checkpoints',
        path: 'sdxl/sd_xl_base_1.0.safetensors',
        repo: 'stabilityai/stable-diffusion-xl-base-1.0',
        revision: _sdxlRev,
        repoPath: 'sd_xl_base_1.0.safetensors',
        bytes: 6938078334,
        sha256:
            '31e35c80fc4829d14f90153f4c74cd59c90b779f6afe05a74cd6120b893f7e5b',
      ),
    ],
    downloadBytes: 6938078334,
    weightsBytes: 6938078334,
    peakVramBytes: 9126805504,
    comfyNodes: {'CheckpointLoaderSimple'},
    licence: ModelLicence(
      'CreativeML Open RAIL++-M',
      use: LicenceUse.conditional,
    ),
    sources: [
      'https://huggingface.co/stabilityai/stable-diffusion-xl-base-1.0',
      'https://rocm.blogs.amd.com/artificial-intelligence/comfyui-radeon-9000/README.html',
    ],
    checkedOn: imageCatalogCheckedOn,
  ),
  ModelCatalogEntry(
    id: 'flux1-dev-q6k-gguf',
    title: 'FLUX.1 dev (GGUF Q6_K)',
    maker: 'flux1-dev',
    job: ImageJob.makeImages,
    runtime: ModelRuntime.comfyui,
    tier: ModelTier.best,
    purpose: ModelPurpose.textToImage,
    files: [
      ModelFile(
        folder: 'unet',
        path: 'flux/flux1-dev-Q6_K.gguf',
        repo: 'city96/FLUX.1-dev-gguf',
        revision: _fluxGgufRev,
        repoPath: 'flux1-dev-Q6_K.gguf',
        bytes: 9857000736,
        sha256:
            '9566d56031d7f8de184bb5a0393073956ec4e28b32db3f860bd2b87edca04d13',
      ),
      ModelFile(
        folder: 'text_encoders',
        path: 't5xxl_fp16.safetensors',
        repo: 'comfyanonymous/flux_text_encoders',
        revision: _fluxEncodersRev,
        repoPath: 't5xxl_fp16.safetensors',
        bytes: 9787841024,
        sha256:
            '6e480b09fae049a72d2a8c5fbccb8d3e92febeb233bbe9dfe7256958a9167635',
      ),
      ModelFile(
        folder: 'text_encoders',
        path: 'clip_l.safetensors',
        repo: 'comfyanonymous/flux_text_encoders',
        revision: _fluxEncodersRev,
        repoPath: 'clip_l.safetensors',
        bytes: 246144152,
        sha256:
            '660c6f5b1abae9dc498ac2d21e1347d2abdb0cf6c0c0c8576cd796491d9a6cdd',
      ),
      _fluxAe,
    ],
    downloadBytes: 20226290300,
    weightsBytes: 20226290300,
    peakVramBytes: 13421772800,
    comfyNodes: {'UnetLoaderGGUF', 'DualCLIPLoader', 'VAELoader'},
    licence: ModelLicence(
      'FLUX.1 [dev] Non-Commercial License',
      use: LicenceUse.nonCommercial,
    ),
    sources: [
      'https://huggingface.co/city96/FLUX.1-dev-gguf',
      'https://huggingface.co/comfyanonymous/flux_text_encoders',
      'https://huggingface.co/black-forest-labs/FLUX.1-schnell',
    ],
    checkedOn: imageCatalogCheckedOn,
  ),
  ModelCatalogEntry(
    id: 'z-image-turbo',
    title: 'Z-Image Turbo',
    maker: 'z-image-turbo',
    job: ImageJob.makeImages,
    runtime: ModelRuntime.comfyui,
    tier: ModelTier.balanced,
    purpose: ModelPurpose.textToImage,
    files: [
      ModelFile(
        folder: 'diffusion_models',
        path: 'z_image_turbo_bf16.safetensors',
        repo: 'Comfy-Org/Z-Image-Turbo',
        revision: _zImageRev,
        repoPath: 'split_files/diffusion_models/z_image_turbo_bf16.safetensors',
        bytes: 12309866400,
        sha256:
            '2407613050b809ffdff18a4ac99af83ea6b95443ecebdf80e064a79c825574a6',
      ),
      _qwen3_4b,
      _fluxAe,
    ],
    downloadBytes: 20690152836,
    weightsBytes: 20690152836,
    peakVramBytes: 14495514624,
    comfyNodes: {'UNETLoader', 'CLIPLoader', 'VAELoader'},
    licence: _apache,
    sources: [
      'https://huggingface.co/Comfy-Org/Z-Image-Turbo',
      'https://huggingface.co/Tongyi-MAI/Z-Image-Turbo',
    ],
    checkedOn: imageCatalogCheckedOn,
  ),
  ModelCatalogEntry(
    id: 'flux2-klein-4b',
    title: 'FLUX.2 klein 4B',
    maker: 'flux2-klein',
    job: ImageJob.makeImages,
    runtime: ModelRuntime.comfyui,
    tier: ModelTier.balanced,
    purpose: ModelPurpose.editing,
    files: [
      ModelFile(
        folder: 'diffusion_models',
        path: 'flux-2-klein-4b.safetensors',
        repo: 'Comfy-Org/Flux-2-Klein-4B',
        revision: _flux2KleinRev,
        repoPath: 'split_files/diffusion_models/flux-2-klein-4b.safetensors',
        bytes: 7751105712,
        sha256:
            'ec3d4e733a771f61c052fb4856c48b336c55eaf2c65487c2a1faeb9bbda7a343',
      ),
      _qwen3_4b,
      // Not FLUX.2 dev's VAE: a file with the same name and other bytes.
      ModelFile(
        folder: 'vae',
        path: 'flux2-vae.safetensors',
        repo: 'Comfy-Org/Flux-2-Klein-4B',
        revision: _flux2KleinRev,
        repoPath: 'split_files/vae/flux2-vae.safetensors',
        bytes: 336211292,
        sha256:
            '868fe7b343cc8f3a19dbcfcafbc3d5f888802be3f89bd81b65b3621a066ce8f3',
      ),
    ],
    downloadBytes: 16132299052,
    weightsBytes: 16132299052,
    peakVramBytes: 10200547328,
    comfyNodes: {'UNETLoader', 'CLIPLoader', 'VAELoader'},
    licence: _apache,
    sources: [
      'https://huggingface.co/Comfy-Org/Flux-2-Klein-4B',
      'https://huggingface.co/black-forest-labs/FLUX.2-klein-4B',
    ],
    checkedOn: imageCatalogCheckedOn,
  ),
  ModelCatalogEntry(
    id: 'qwen-image-2512',
    title: 'Qwen-Image 2512',
    maker: 'qwen-image',
    job: ImageJob.makeImages,
    runtime: ModelRuntime.comfyui,
    tier: ModelTier.best,
    purpose: ModelPurpose.textToImage,
    // The files of ComfyUI's own template «Qwen Image 2512».
    files: [
      ModelFile(
        folder: 'diffusion_models',
        path: 'qwen_image_2512_fp8_e4m3fn.safetensors',
        repo: 'Comfy-Org/Qwen-Image',
        revision: _qwenImageRev,
        repoPath:
            'split_files/diffusion_models/qwen_image_2512_fp8_e4m3fn.safetensors',
        bytes: 20430679144,
        sha256:
            '5dc80554d5d83390046a2f4a94ece06afb7700bf7b0aaf8bde9769793875876b',
      ),
      ModelFile(
        folder: 'text_encoders',
        path: 'qwen_2.5_vl_7b_fp8_scaled.safetensors',
        repo: 'Comfy-Org/Qwen-Image',
        revision: _qwenImageRev,
        repoPath:
            'split_files/text_encoders/qwen_2.5_vl_7b_fp8_scaled.safetensors',
        bytes: 9384670680,
        sha256:
            'cb5636d852a0ea6a9075ab1bef496c0db7aef13c02350571e388aea959c5c0b4',
      ),
      ModelFile(
        folder: 'vae',
        path: 'qwen_image_vae.safetensors',
        repo: 'Comfy-Org/Qwen-Image',
        revision: _qwenImageRev,
        repoPath: 'split_files/vae/qwen_image_vae.safetensors',
        bytes: 253806246,
        sha256:
            'a70580f0213e67967ee9c95f05bb400e8fb08307e017a924bf3441223e023d1f',
      ),
      ModelFile(
        folder: 'loras',
        path: 'Qwen-Image-2512-Lightning-4steps-V1.0-fp32.safetensors',
        repo: 'lightx2v/Qwen-Image-2512-Lightning',
        revision: _qwenLightningRev,
        repoPath: 'Qwen-Image-2512-Lightning-4steps-V1.0-fp32.safetensors',
        bytes: 1698951104,
        sha256:
            'ad12117461cb41e2ea637fec8df6392ce8e8550c47fbe2b829ed3deb98262066',
      ),
    ],
    downloadBytes: 31768107174,
    weightsBytes: 31768107174,
    peakVramBytes: 23622320128,
    comfyNodes: {
      'UNETLoader',
      'CLIPLoader',
      'VAELoader',
      'LoraLoaderModelOnly',
    },
    licence: _apache,
    vlmEncoder: true,
    sources: [
      'https://huggingface.co/Comfy-Org/Qwen-Image',
      'https://huggingface.co/Qwen/Qwen-Image-2512',
      'https://huggingface.co/lightx2v/Qwen-Image-2512-Lightning',
    ],
    checkedOn: imageCatalogCheckedOn,
  ),
  // The files of ComfyUI's own template «Wan 2.2 5B Video Generation»
  // (`video_wan2_2_5B_ti2v`), as they are on this machine's disk: sizes
  // and SHA-256 of `paths-info`, the same as `sha256sum` of the files.
  ModelCatalogEntry(
    id: 'wan22-ti2v-5b',
    title: 'Wan 2.2 TI2V 5B',
    maker: 'wan2.2',
    job: ImageJob.makeImages,
    runtime: ModelRuntime.comfyui,
    tier: ModelTier.balanced,
    purpose: ModelPurpose.textToVideo,
    files: [
      ModelFile(
        folder: 'diffusion_models',
        path: 'wan22/wan2.2_ti2v_5B_fp16.safetensors',
        repo: 'Comfy-Org/Wan-2.2',
        revision: _wan22Rev,
        repoPath:
            'split_files/diffusion_models/wan2.2_ti2v_5B_fp16.safetensors',
        bytes: 9999658848,
        sha256:
            '456f901338bd9eadbded3828b819109a9b68e8a525ca5cf8d0049a69fcfeca1e',
      ),
      ModelFile(
        folder: 'text_encoders',
        path: 'umt5_xxl_fp8_e4m3fn_scaled.safetensors',
        repo: 'Comfy-Org/Wan-2.1',
        revision: _wan21Rev,
        repoPath:
            'split_files/text_encoders/umt5_xxl_fp8_e4m3fn_scaled.safetensors',
        bytes: 6735906897,
        sha256:
            'c3355d30191f1f066b26d93fba017ae9809dce6c627dda5f6a66eaa651204f68',
      ),
      ModelFile(
        folder: 'vae',
        path: 'wan2.2_vae.safetensors',
        repo: 'Comfy-Org/Wan-2.2',
        revision: _wan22Rev,
        repoPath: 'split_files/vae/wan2.2_vae.safetensors',
        bytes: 1409400960,
        sha256:
            'e40321bd36b9709991dae2530eb4ac303dd168276980d3e9bc4b6e2b75fed156',
      ),
    ],
    downloadBytes: 18144966705,
    weightsBytes: 18144966705,
    // The estimate of spec 2026-11-23-image-engine-deck §15
    // (`templatePeakVram`): the diffusion model and the VAE, more than the
    // encoder, plus 1,5 GiB, plus 3 GiB for a video.
    peakVramBytes: 16240898016,
    // The template's `minComfyUIVersion`.
    minComfy: '0.3.46',
    comfyNodes: {'UNETLoader', 'CLIPLoader', 'VAELoader'},
    licence: _apache,
    sources: [
      'https://huggingface.co/Comfy-Org/Wan-2.2',
      'https://huggingface.co/Comfy-Org/Wan-2.1',
      'https://huggingface.co/Wan-AI/Wan2.2-TI2V-5B',
    ],
    checkedOn: _wanCheckedOn,
  ),
  // Gated: listed under «Non adatti», never downloaded. Its size is the
  // four files of ComfyUI's template, as the repository lists them.
  ModelCatalogEntry(
    id: 'flux3-image-klein',
    title: 'FLUX 3 Image Klein',
    maker: 'flux3',
    job: ImageJob.makeImages,
    runtime: ModelRuntime.comfyui,
    tier: ModelTier.balanced,
    purpose: ModelPurpose.editing,
    downloadBytes: 17726288651,
    weightsBytes: 17726288651,
    peakVramBytes: 21474836480,
    minComfy: '0.41.0',
    licence: ModelLicence(
      'FLUX Kommunity License',
      use: LicenceUse.conditional,
      gated: true,
    ),
    sources: [
      'https://huggingface.co/black-forest-labs/flux-3-image-klein-comfy',
    ],
    checkedOn: imageCatalogCheckedOn,
  ),
];

/// The entry called [id], or null.
ModelCatalogEntry? catalogEntryById(String id) {
  for (final e in imageCatalog) {
    if (e.id == id) return e;
  }
  return null;
}

/// Ollama's own rule: a name without a tag is its `:latest`. A name that
/// already has a tag stays as it is, so `qwen3-vl:4b:latest` is no model.
String _canonicalTag(String tag) {
  final t = tag.trim();
  return t.contains(':') ? t : '$t:latest';
}

/// The entry Ollama calls [tag] (`foo` and `foo:latest` are one model), or
/// null.
ModelCatalogEntry? catalogEntryForTag(
  String tag, {
  List<ModelCatalogEntry> entries = imageCatalog,
}) {
  final wanted = _canonicalTag(tag);
  for (final e in entries) {
    final own = e.ollamaTag;
    if (own != null && _canonicalTag(own) == wanted) return e;
  }
  return null;
}

/// The models that read images, for «Leggere le immagini».
List<ModelCatalogEntry> get readerEntries => [
  for (final e in imageCatalog)
    if (e.job == ImageJob.readImages) e,
];

/// The ComfyUI recipes, for «Creare immagini».
List<ModelCatalogEntry> get recipeEntries => [
  for (final e in imageCatalog)
    if (e.runtime == ModelRuntime.comfyui) e,
];
