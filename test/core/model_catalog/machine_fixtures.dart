// Machines and GPU moments the image tests rate models on: this machine
// (the R9700, with DS4, Qwen or Ollama holding the card as measured on
// 2026-11-20), an 8 GB NVIDIA card, no GPU, an iGPU only, a Mac and a
// phone; and the files of this machine's ComfyUI models folder. Shared by
// the model_catalog tests and the settings tests.
import 'package:brainiac_plus/core/model_catalog/machine_profile.dart';
import 'package:brainiac_plus/core/model_catalog/model_catalog_entry.dart';
import 'package:brainiac_plus/core/model_catalog/recipe_state.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';

/// This machine: Ubuntu 26.04, Radeon AI PRO R9700 (31,9 GB), ROCm 7.2,
/// 121 GB of RAM.
const r9700 = MachineProfile(
  os: MachineOs.linux,
  osLabel: 'Ubuntu 26.04',
  arch: 'x86_64',
  gpu: MachineGpu(
    maker: GpuMaker.amd,
    name: 'AMD Radeon AI PRO R9700',
    vramBytes: 34208743424,
    gfx: 'gfx1201',
  ),
  accels: {Accel.rocm, Accel.cpu},
  accelLabel: 'ROCm 7.2',
  ramBytes: 130144546816,
);

/// The R9700 with nothing loaded but the desktop.
const nowFree = GpuNow(totalBytes: 34208743424, usedBytes: 644245094);

/// DS4 holding 22,2 GB (room 7408818586).
const nowDs4At22 = GpuNow(
  totalBytes: 34208743424,
  usedBytes: 24652441190,
  holder: GpuHolder(
    kind: HolderKind.ds4,
    label: 'DS4',
    bytes: 23837068493,
    peakBytes: 23837068493,
  ),
);

/// DS4 with a 16 GB expert cache, 29,8 GB (room 0).
const nowDs4At29 = GpuNow(
  totalBytes: 34208743424,
  usedBytes: 32651817779,
  holder: GpuHolder(
    kind: HolderKind.ds4,
    label: 'DS4',
    bytes: 31952265216,
    peakBytes: 31952265216,
  ),
);

/// Qwen normale holding 24,2 GB (room 6506204365).
const nowQwenAt24 = GpuNow(
  totalBytes: 34208743424,
  usedBytes: 26628797235,
  holder: GpuHolder(kind: HolderKind.qwen, label: 'Qwen', bytes: 25984552141),
);

/// Qwen beside a loaded qwen3-vl:4b (room 1674366157).
const nowQwenAt24WithReader = GpuNow(
  totalBytes: 34208743424,
  usedBytes: 31460635443,
  holder: GpuHolder(kind: HolderKind.qwen, label: 'Qwen', bytes: 25984552141),
  ollamaLoaded: {'qwen3-vl:4b': 4831838208},
);

/// Ollama holding gemma4:12b, nothing else.
const nowGemmaLoaded = GpuNow(
  totalBytes: 34208743424,
  usedBytes: 11381663334,
  holder: GpuHolder(
    kind: HolderKind.ollama,
    label: 'gemma4:12b',
    bytes: 10737418240,
    ollamaModel: 'gemma4:12b',
  ),
  ollamaLoaded: {'gemma4:12b': 10737418240},
);

/// An 8 GB NVIDIA card with 32 GB of RAM.
const nvidia8 = MachineProfile(
  os: MachineOs.linux,
  gpu: MachineGpu(
    maker: GpuMaker.nvidia,
    name: 'NVIDIA GeForce RTX 4060',
    vramBytes: 8589934592,
    cudaCompute: 8.9,
  ),
  accels: {Accel.cuda, Accel.cpu},
  accelLabel: 'CUDA · driver 550.54.15',
  ramBytes: 34359738368,
);

const nowNvidia8 = GpuNow(totalBytes: 8589934592, usedBytes: 536870912);

/// No video card at all.
const noGpu = MachineProfile(
  os: MachineOs.linux,
  osLabel: 'Debian 13',
  accels: {Accel.cpu},
  ramBytes: 34359738368,
);

/// Only a Ryzen iGPU: the probe hands it over with its GTT (half of the
/// 32 GB of RAM) as shared memory, never its 2 GB carve-out.
const apuOnly = MachineProfile(
  os: MachineOs.linux,
  gpu: MachineGpu(
    maker: GpuMaker.amd,
    name: 'AMD Radeon Graphics',
    vramBytes: 17179869184,
    gfx: 'gfx1036',
    shared: true,
  ),
  accels: {Accel.rocm, Accel.cpu},
  ramBytes: 34359738368,
);

/// A 2 GB discrete card: small, but a GPU.
const small2gb = MachineProfile(
  os: MachineOs.linux,
  gpu: MachineGpu(
    maker: GpuMaker.nvidia,
    name: 'NVIDIA GeForce GT 1030',
    vramBytes: 2147483648,
    cudaCompute: 6.1,
  ),
  accels: {Accel.cuda, Accel.cpu},
  ramBytes: 17179869184,
);

const macM3 = MachineProfile(
  os: MachineOs.macos,
  arch: 'arm64',
  gpu: MachineGpu(
    maker: GpuMaker.apple,
    name: 'Apple M3 Max',
    vramBytes: 51539607552,
  ),
  accels: {Accel.metal, Accel.cpu},
  ramBytes: 68719476736,
);

const pixel = MachineProfile(
  os: MachineOs.android,
  accels: {Accel.cpu},
  ramBytes: 8589934592,
);

/// Ollama 0.40.15 up, DS4 the chat engine.
const ollamaOn = SoftwareFacts(
  ollamaUp: true,
  ollamaVersion: '0.40.15',
  chatEngine: LocalAiBackend.ds4,
);

IndexedFile _f(String path, int bytes) {
  final slash = path.indexOf('/');
  return IndexedFile(
    folder: path.substring(0, slash),
    relPath: path.substring(slash + 1),
    bytes: bytes,
  );
}

/// This machine's `~/ai/models/comfyui`, as `find` read it on 2026-11-20:
/// SD 1.5, SDXL and FLUX.1 dev whole, FLUX's VAE (Z-Image Turbo's too),
/// Wan 2.2 video and three 3D models. clip_vision, loras, controlnet and
/// upscale_models are empty.
final thisMachineIndex = ModelFolderIndex(
  rootExists: true,
  files: [
    _f('checkpoints/3d/hunyuan_3d_v2.1.safetensors', 7365943290),
    _f('checkpoints/sd15/v1-5-pruned-emaonly-fp16.safetensors', 2132696762),
    _f('checkpoints/sdxl/sd_xl_base_1.0.safetensors', 6938078334),
    _f(
      'checkpoints/trellis2/ckpts/shape_dec_next_dc_f16c32_fp16.safetensors',
      948490494,
    ),
    _f(
      'checkpoints/trellis2/ckpts/shape_enc_next_dc_f16c32_fp16.safetensors',
      708797208,
    ),
    _f(
      'checkpoints/trellis2/ckpts/slat_flow_img2shape_dit_1_3B_1024_bf16.safetensors',
      2584574424,
    ),
    _f(
      'checkpoints/trellis2/ckpts/slat_flow_img2shape_dit_1_3B_512_bf16.safetensors',
      2584574424,
    ),
    _f(
      'checkpoints/trellis2/ckpts/slat_flow_imgshape2tex_dit_1_3B_1024_bf16.safetensors',
      2584672728,
    ),
    _f(
      'checkpoints/trellis2/ckpts/slat_flow_imgshape2tex_dit_1_3B_512_bf16.safetensors',
      2584672728,
    ),
    _f(
      'checkpoints/trellis2/ckpts/ss_flow_img_dit_1_3B_64_bf16.safetensors',
      2584426920,
    ),
    _f(
      'checkpoints/trellis2/ckpts/tex_dec_next_dc_f16c32_fp16.safetensors',
      948458812,
    ),
    _f(
      'checkpoints/trellis2/ckpts/tex_enc_next_dc_f16c32_fp16.safetensors',
      708797208,
    ),
    _f('checkpoints/triposr/model.ckpt', 1677246742),
    _f('diffusion_models/wan22/wan2.2_ti2v_5B_fp16.safetensors', 9999658848),
    _f('text_encoders/clip_l.safetensors', 246144152),
    _f('text_encoders/t5xxl_fp16.safetensors', 9787841024),
    _f('text_encoders/umt5-xxl-encoder-Q5_K_M.gguf', 4145878880),
    _f('text_encoders/umt5_xxl_fp8_e4m3fn_scaled.safetensors', 6735906897),
    _f('unet/flux/flux1-dev-Q6_K.gguf', 9857000736),
    _f(
      'unet/wan22/HighNoise/Wan2.2-I2V-A14B-HighNoise-Q5_K_M.gguf',
      10792055296,
    ),
    _f('unet/wan22/LowNoise/Wan2.2-I2V-A14B-LowNoise-Q5_K_M.gguf', 10792055296),
    _f('vae/ae.safetensors', 335304388),
    _f('vae/wan_2.1_vae.safetensors', 253815318),
    _f('vae/wan2.2_vae.safetensors', 1409400960),
  ],
);
