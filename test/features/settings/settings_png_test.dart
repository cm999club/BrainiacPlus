// The settings screen drawn to PNG with real fonts (Ubuntu, Lucide): the six
// tabs at 1280 and 800 px in the dark theme and at 1280 in the light one,
// the Motore tab with Personalizzato in use at 1280 in both themes, the
// IMMAGINI group in its states, the image engine's deck in its states and
// its three pages, the pages of their own and the «Come si parla al Core»
// dialog.
//
//   mkdir -p /abs/folder && SETTINGS_PNG=/abs/folder \
//     flutter test test/features/settings/settings_png_test.dart
//
// Without SETTINGS_PNG the group is skipped. Files:
// settings_<tab>_<width>[_light].png (engine, agent, tools, voice, devices,
// system), settings_engine_custom_1280[_light].png,
// settings_engine_deck_<1280[_light]|1600|1280_text2x>.png (the column of
// small cards and their watermarks),
// settings_engine_ollama_stopped_1280.png,
// settings_engine_restarting_1280.png,
// settings_images_<state>_1280.png (no_reader, reader_in_use, downloading,
// ds4_holding),
// settings_image_engine_<state>_1280[_light].png (on, off, launching,
// gguf_broken, none; on in the light theme too),
// settings_image_<page>_1280.png (functions, models, suggestions: the
// pages of the image engine's small cards),
// page_model_params.png, page_engine_log_ds4.png,
// page_engine_log_ollama.png, page_mcp_servers.png, page_mcp_catalog.png,
// dialog_voice_commands.png.
// Every service is fake, as in settings_shell_test.dart: no process, no
// network, no file written.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/features/devices/providers/device_link_providers.dart';
import 'package:brainiac_plus/features/devices/providers/phone_screen_providers.dart';
import 'package:brainiac_plus/core/image_engine/comfy_templates.dart';
import 'package:brainiac_plus/core/image_engine/hf_hub.dart';
import 'package:brainiac_plus/core/image_engine/hugging_bay.dart';
import 'package:brainiac_plus/core/model_catalog/image_catalog.dart';
import 'package:brainiac_plus/core/model_catalog/machine_profile.dart';
import 'package:brainiac_plus/core/providers/ai_settings_providers.dart';
import 'package:brainiac_plus/core/providers/linux_desktop_integration_provider.dart';
import 'package:brainiac_plus/core/services/comfyui_client.dart';
import 'package:brainiac_plus/core/services/device_pairing.dart' as pairing;
import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/features/settings/models/autonomy_level.dart';
import 'package:brainiac_plus/core/services/ds4_binary_info.dart';
import 'package:brainiac_plus/core/services/ds4_control_service.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/engine_vision.dart';
import 'package:brainiac_plus/core/services/hardware_detection_service.dart';
import 'package:brainiac_plus/core/services/linux_desktop_integration.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/local_server_control.dart';
import 'package:brainiac_plus/core/services/ollama_admin.dart';
import 'package:brainiac_plus/core/services/ollama_pull.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/ollama_service_control.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/services/tailnet_status.dart';
import 'package:brainiac_plus/core/services/voice_input_service.dart';
import 'package:brainiac_plus/core/services/voice_output_service.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/research/notebooklm_client.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_providers.dart';
import 'package:brainiac_plus/features/dashboard/machine/gpu_process_probe.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/decision_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/ds4_providers.dart';
import 'package:brainiac_plus/features/settings/providers/engine_controller.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/image_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/image_models_providers.dart';
import 'package:brainiac_plus/features/settings/providers/image_suggestions_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/providers/local_server_providers.dart';
import 'package:brainiac_plus/features/settings/providers/model_downloads_provider.dart';
import 'package:brainiac_plus/features/settings/providers/ollama_inventory_provider.dart';
import 'package:brainiac_plus/features/settings/providers/voice_status_provider.dart';
import 'package:brainiac_plus/features/settings/screens/modern_settings_screen.dart';
import 'package:brainiac_plus/features/settings/screens/pages/engine_log_page.dart';
import 'package:brainiac_plus/features/settings/screens/pages/image_functions_page.dart';
import 'package:brainiac_plus/features/settings/screens/pages/image_models_page.dart';
import 'package:brainiac_plus/features/settings/screens/pages/image_suggestions_page.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/settings/screens/pages/mcp_servers_page.dart';
import 'package:brainiac_plus/features/settings/screens/pages/mcp_catalog_page.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_catalog.dart';
import 'package:brainiac_plus/features/settings/screens/pages/model_params_page.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/settings_tabs.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_deck.dart';
import 'package:brainiac_plus/features/settings/widgets/voice/voice_commands_dialog.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/model_catalog/machine_fixtures.dart';
import '../../support/engine_control_fakes.dart';
import '../../support/live_machine_fakes.dart';
import '../dashboard/dashboard_png.dart' show loadDashboardPngFonts;
import 'images_fakes.dart';

/// What `ds4ctl log` prints on the log page: a server that loaded its model
/// and listens.
const _ds4Log =
    '1119 09:12:03 ds4-server: loading model deepseek-v4-flash\n'
    '1119 09:12:44 ds4-server: listening on http://127.0.0.1:8000\n';

/// No process: a script, where there is one, answers `log` with [_ds4Log]
/// and every other command with nothing.
class _NoProcess implements ProcessRunner {
  @override
  Future<ProcessRunResult> run(
    String e,
    List<String> a, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async => ProcessRunResult(
    exitCode: 0,
    stdout: a.join(' ') == 'log' ? _ds4Log : '',
    stderr: '',
  );
}

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings seed) : super(_NullStorage()) {
    state = seed;
  }
}

class _NoAutostart extends LinuxAutostartController {
  _NoAutostart() : super(LinuxDesktopIntegration(), isLinux: true);
}

/// The file name of each tab, in [SettingsTab] order.
const _tabNames = ['engine', 'agent', 'tools', 'voice', 'devices', 'system'];

/// [ds4Script]: whether `ds4ctl` is there. The service is the one source:
/// the row and the page read it (ds4ControlAvailableProvider), and the log
/// panel asks it for the log. It said «there» to the row and «not there» to
/// the panel, and the page drew «Script di controllo non trovato».
///
/// [ollamaAdmin]: Ollama's own API (by default it lists nothing); [images]:
/// the image cards' machine (by default `imagesFakes()`); [image]: the image
/// engine's doors (by default `imageFakes()` with the deck's reads, and no
/// docker or ComfyUI); [unit] and [ollama]: Ollama's system service and its
/// journal (by default there, as on this machine). Riverpod asserts on a
/// provider overridden twice: a picture varies them here, never in `extra`.
List<Override> _overrides(
  ExtendedAppSettings settings, {
  bool ds4Script = false,
  OllamaAdmin? ollamaAdmin,
  List<Override>? images,
  List<Override>? image,
  OllamaUnit? unit = OllamaUnit.present,
  FakeOllamaServiceControl? ollama,
}) => [
  extendedSettingsProvider.overrideWith((ref) => _Seed(settings)),
  backendStatusProvider.overrideWith(
    (ref) => Completer<({bool primary, bool? fallback})>().future,
  ),
  backendLiveStatusProvider.overrideWith(
    (ref) async => BackendLiveStatus.online,
  ),
  ollamaProbeProvider.overrideWithValue(() async => true),
  ollamaReachableRefreshProvider.overrideWithValue(const Duration(hours: 1)),
  ds4ControlServiceProvider.overrideWithValue(
    Ds4ControlService(
      runner: _NoProcess(),
      home: '/home/tester',
      isLinux: true,
      pathExists: (p) => ds4Script && p.endsWith('/ds4ctl'),
    ),
  ),
  localServerControlProvider.overrideWithValue(
    LocalServerControl(
      runner: _NoProcess(),
      home: '/home/tester',
      isLinux: true,
      pathExists: (_) => false,
    ),
  ),
  decisionEngineAvailableProvider.overrideWith((ref) async => false),
  notebookLmClientProvider.overrideWithValue(
    NotebookLmClient(run: (_, _) async => ProcessResult(1, 0, '[]', '')),
  ),
  searxngProbeProvider.overrideWithValue((_) async => false),
  hardwareInfoProvider.overrideWith(
    (ref) async => HardwareInfo(
      totalMemoryMB: 65536,
      cpuCores: 16,
      cpuModel: 'AMD Ryzen 9',
      osName: 'linux',
      osVersion: 'Ubuntu',
    ),
  ),
  recommendedModelsProvider.overrideWith((ref) async => const []),
  allRatedModelsProvider.overrideWith((ref) async => const []),
  ollamaAvailableModelsProvider.overrideWith(
    (ref, url) async => const <OllamaModel>[],
  ),
  voiceStatusProvider.overrideWith(
    (ref) async => const VoiceStatus(
      input: VoiceTooling(
        recorder: '/usr/bin/pw-record',
        whisper: '/w/whisper-cli',
        model: '/w/ggml-small.bin',
      ),
      output: TtsTooling(
        piper: '/p/piper',
        voice: '/p/paola.onnx',
        player: '/usr/bin/pw-play',
      ),
      mic: MicDiagnosis(
        health: MicHealth.ok,
        sources: [AudioSource(id: 'mic', label: 'Cuffie', isMonitor: false)],
      ),
    ),
  ),
  voiceStatusRefreshProvider.overrideWithValue(const Duration(days: 1)),
  phoneClientProvider.overrideWith((ref) => Stream.value(null)),
  tailnetHealthProvider.overrideWith(
    (ref) async => const TailnetHealth(
      active: true,
      selfName: 'Nebula',
      onlinePeers: 1,
      totalPeers: 2,
    ),
  ),
  reachableAddressesProvider.overrideWith(
    (ref) async => const [
      pairing.ReachableAddress('192.168.0.103', pairing.ReachKind.lan),
    ],
  ),
  linuxAutostartControllerProvider.overrideWith((ref) => _NoAutostart()),
  stackProberProvider.overrideWithValue((_) async => false),
  // Ollama's own API: nothing listed, no socket. Who reads images is
  // checked against it.
  ollamaAdminProvider.overrideWithValue(ollamaAdmin ?? fakeOllamaAdmin()),
  ollamaInventoryRefreshProvider.overrideWithValue(null),
  // The machine the image cards rate models on: no sysfs, df or Ollama.
  ...images ?? imagesFakes(),
  // The image engine: no docker process, no ComfyUI.
  ...image ?? imageFakes(deck: deckReads()),
  // Ollama's unit and service, the engines' processes: no systemctl,
  // journalctl, pkexec or /proc.
  ...engineMachineFakes(ollama: ollama, unit: unit),
  // «Adesso» in Sistema: the workstation under a model, one agent at work.
  ...liveMachineFakes(
    metrics: liveMachineReading(),
    gpu: liveGpuReading,
    load: (running: 1, queued: 2),
  ),
];

/// The ds4 binary the «Registro del motore» row and its page read (no real
/// ds4ctl, binary or log): with `ds4Script` of `draw`, DS4 chosen and its
/// script present.
List<Override> _ds4Overrides() => [
  ds4BinaryInfoProvider.overrideWithValue(
    Ds4BinaryInfo(
      path: '/home/tester/ai/ds4/ds4-server',
      exists: true,
      sizeBytes: 9345008,
      modified: DateTime(2026, 11, 13, 2, 38),
      running: true,
      runningReplaced: false,
    ),
  ),
];

/// The image cards' facts with Ollama down and [chatEngine] in use, as the
/// engines' probe says in the deck's pictures. Without them the cards
/// follow the harness's Ollama probe, which answers up, and offered
/// «Scarica e usa» beside an Ollama «Spento».
List<Override> _imagesOllamaDown([
  LocalAiBackend chatEngine = LocalAiBackend.ds4,
]) => imagesFakes(software: SoftwareFacts(chatEngine: chatEngine));

// ── The image engine's three pages, on real data ─────────────────────────
//
// ComfyUI 0.46.0 on this machine (templates 0.11.114): the fixtures of
// test/fixtures/image_engine/, and what ComfyUI and Hugging Face said on
// 2026-11-24 of the workflows the fixtures' index names. The suggestions
// are those the app's own provider makes of them, rated on the R9700 with
// the GPU free.

/// A real reply, trimmed, from `test/fixtures/image_engine/`.
String _fixture(String name) =>
    File('test/fixtures/image_engine/$name').readAsStringSync();

/// A file a workflow declares, from `main` of `huggingface.co/<at>`: its
/// repository, then its path there.
TemplateFile _declared(String directory, String at) {
  final parts = at.split('/');
  return TemplateFile(
    name: parts.last,
    directory: directory,
    url:
        'https://huggingface.co/${parts[0]}/${parts[1]}/resolve/main/'
        '${parts.skip(2).join('/')}',
  );
}

/// What the other local workflows of the fixtures' index declare, as
/// ComfyUI gave them on 2026-11-24: their files, and their loaders and the
/// nodes of their own. The hand-made one that needs ComfyUI 0.99 is left
/// unread.
final _otherWorkflows = <String, ({List<TemplateFile> files, Set<String> nodes})>{
  'image_z_image_turbo_int8': (
    files: [
      _declared(
        'text_encoders',
        'Comfy-Org/z_image_turbo/split_files/text_encoders/'
            'qwen_3_4b_fp8_mixed.safetensors',
      ),
      _declared(
        'vae',
        'Comfy-Org/z_image_turbo/split_files/vae/ae.safetensors',
      ),
      _declared(
        'diffusion_models',
        'Comfy-Org/z_image_turbo/split_files/diffusion_models/'
            'z_image_turbo_int8_convrot.safetensors',
      ),
    ],
    nodes: {'CLIPLoader', 'UNETLoader', 'VAELoader'},
  ),
  'utility_z_image_turbo_2k_upscaler.app': (
    files: [
      _declared(
        'diffusion_models',
        'Comfy-Org/z_image_turbo/split_files/diffusion_models/'
            'z_image_turbo_bf16.safetensors',
      ),
      _declared(
        'text_encoders',
        'Comfy-Org/z_image_turbo/split_files/text_encoders/'
            'qwen_3_4b.safetensors',
      ),
      _declared(
        'vae',
        'Comfy-Org/z_image_turbo/split_files/vae/ae.safetensors',
      ),
      _declared(
        'upscale_models',
        'Comfy-Org/Real-ESRGAN_repackaged/RealESRGAN_x4plus.safetensors',
      ),
    ],
    nodes: {'CLIPLoader', 'UNETLoader', 'VAELoader', 'UpscaleModelLoader'},
  ),
  'image_qwen_image_layered_control': (
    files: [
      _declared(
        'diffusion_models',
        'DiffSynth-Studio/Qwen-Image-Layered-Control/'
            'qwen_image_layered_control_bf16.safetensors',
      ),
      _declared(
        'text_encoders',
        'Comfy-Org/HunyuanVideo_1.5_repackaged/split_files/text_encoders/'
            'qwen_2.5_vl_7b_fp8_scaled.safetensors',
      ),
      _declared(
        'vae',
        'Comfy-Org/Qwen-Image-Layered_ComfyUI/split_files/vae/'
            'qwen_image_layered_vae.safetensors',
      ),
    ],
    nodes: {'CLIPLoader', 'UNETLoader', 'VAELoader'},
  ),
  'video_wan2_2_14B_flf2v': (
    files: [
      _declared(
        'text_encoders',
        'Comfy-Org/Wan_2.1_ComfyUI_repackaged/split_files/text_encoders/'
            'umt5_xxl_fp8_e4m3fn_scaled.safetensors',
      ),
      _declared(
        'diffusion_models',
        'Comfy-Org/Wan_2.2_ComfyUI_Repackaged/split_files/diffusion_models/'
            'wan2.2_i2v_high_noise_14B_fp8_scaled.safetensors',
      ),
      _declared(
        'diffusion_models',
        'Comfy-Org/Wan_2.2_ComfyUI_Repackaged/split_files/diffusion_models/'
            'wan2.2_i2v_low_noise_14B_fp8_scaled.safetensors',
      ),
      _declared(
        'vae',
        'Comfy-Org/Wan_2.2_ComfyUI_Repackaged/split_files/vae/'
            'wan_2.1_vae.safetensors',
      ),
      _declared(
        'loras',
        'Comfy-Org/Wan_2.2_ComfyUI_Repackaged/split_files/loras/'
            'wan2.2_i2v_lightx2v_4steps_lora_v1_low_noise.safetensors',
      ),
      _declared(
        'loras',
        'Comfy-Org/Wan_2.2_ComfyUI_Repackaged/split_files/loras/'
            'wan2.2_i2v_lightx2v_4steps_lora_v1_high_noise.safetensors',
      ),
    ],
    nodes: {'CLIPLoader', 'UNETLoader', 'VAELoader', 'LoraLoaderModelOnly'},
  ),
  'utility_relayvsr_video_x2_upscale': (
    files: [
      _declared(
        'diffusion_models',
        'Comfy-Org/RelayVSR/diffusion_models/'
            'relayvsr_x2_lightx2v_int8_convrot.safetensors',
      ),
      _declared(
        'vae',
        'Comfy-Org/RelayVSR/vae/relayvsr_flash_vae_x2_fp32.safetensors',
      ),
    ],
    nodes: {'UNETLoader', 'VAELoader'},
  ),
  'utility_video_segment_sam3': (
    files: [
      _declared(
        'checkpoints',
        'Comfy-Org/sam3.1/checkpoints/sam3.1_multiplex_fp16.safetensors',
      ),
    ],
    nodes: {'CheckpointLoaderSimple', 'SAM3_Detect'},
  ),
  'audio_minimax_music_3': (
    files: [
      _declared(
        'diffusion_models',
        'Comfy-Org/MiniMax-Music-3/diffusion_models/'
            'minimax_music3_dit_fp16.safetensors',
      ),
      _declared(
        'text_encoders',
        'Comfy-Org/MiniMax-Music-3/text_encoders/'
            'minimax_music3_text_encoder_pruned_int8_convrot.safetensors',
      ),
      _declared(
        'vae',
        'Comfy-Org/MiniMax-Music-3/vae/minimax_music3_dav.safetensors',
      ),
    ],
    nodes: {'CLIPLoader', 'UNETLoader', 'VAELoader'},
  ),
  '3d_hunyuan3d-v2.1': (
    files: [
      _declared(
        'checkpoints',
        'Comfy-Org/hunyuan3D_2.1_repackaged/hunyuan_3d_v2.1.safetensors',
      ),
    ],
    nodes: {
      'ImageOnlyCheckpointLoader',
      'EmptyLatentHunyuan3Dv2',
      'Hunyuan3Dv2Conditioning',
      'VAEDecodeHunyuan3D',
    },
  ),
  '3d_pixal3d_trellis2_image_to_model': (
    files: [
      _declared(
        'vae',
        'Comfy-Org/Pixal3D/vae/trellis_2_texture_vae_bf16.safetensors',
      ),
      _declared(
        'clip_vision',
        'Comfy-Org/Pixal3D/clip_vision/dino_v3_L_naf_fp32.safetensors',
      ),
      _declared(
        'vae',
        'Comfy-Org/Pixal3D/vae/trellis_2_shape_vae_bf16.safetensors',
      ),
      _declared(
        'geometry_estimation',
        'Comfy-Org/MoGe/geometry_estimation/'
            'moge_2_vitl_normal_fp16.safetensors',
      ),
      _declared(
        'background_removal',
        'Comfy-Org/BiRefNet/background_removal/birefnet.safetensors',
      ),
      _declared(
        'diffusion_models',
        'Comfy-Org/TRELLIS.2/diffusion_models/'
            'trellis_2_int8_convrot.safetensors',
      ),
      _declared(
        'diffusion_models',
        'Comfy-Org/Pixal3D/diffusion_models/pixal3d_int8_convrot.safetensors',
      ),
    ],
    nodes: {
      'CLIPVisionLoader',
      'UNETLoader',
      'VAELoader',
      'Trellis2Conditioning',
      'Trellis2ShapeStage',
      'Trellis2TextureStage',
      'Trellis2UpsampleStage',
    },
  ),
  'llm_qwen3_5_text_gen': (
    files: [
      _declared(
        'text_encoders',
        'Comfy-Org/Qwen3.5/text_encoders/qwen3.5_4b_bf16.safetensors',
      ),
    ],
    nodes: {'CLIPLoader'},
  ),
  'templates-1_click_multiple_character_angles-v1.0': (
    files: [
      _declared(
        'vae',
        'Comfy-Org/Qwen-Image_ComfyUI/split_files/vae/'
            'qwen_image_vae.safetensors',
      ),
      _declared(
        'loras',
        'lightx2v/Qwen-Image-Edit-2511-Lightning/'
            'Qwen-Image-Edit-2511-Lightning-4steps-V1.0-bf16.safetensors',
      ),
      _declared(
        'diffusion_models',
        'Comfy-Org/Qwen-Image-Edit_ComfyUI/split_files/diffusion_models/'
            'qwen_image_edit_2511_bf16.safetensors',
      ),
      _declared(
        'text_encoders',
        'Comfy-Org/HunyuanVideo_1.5_repackaged/split_files/text_encoders/'
            'qwen_2.5_vl_7b_fp8_scaled.safetensors',
      ),
      _declared(
        'loras',
        'fal/Qwen-Image-Edit-2511-Multiple-Angles-LoRA/'
            'qwen-image-edit-2511-multiple-angles-lora.safetensors',
      ),
    ],
    nodes: {'CLIPLoader', 'UNETLoader', 'VAELoader', 'LoraLoaderModelOnly'},
  ),
  // Core nodes only, and no model file.
  'basic_mask_operations_and_compositing': (files: const [], nodes: const {}),
  'utility_image_stitch': (files: const [], nodes: const {}),
};

/// ComfyUI's workflows as the pages read them: the fixtures' index, with
/// Z-Image Turbo's and Wan 2.2 5B's workflows from their fixtures and every
/// other local one's from [_otherWorkflows], read at 10:32.
/// A stand-in preview: a soft gradient and two glows, its hues from [seed].
Future<List<int>> _fakeThumb(int seed) async {
  const w = 320.0, h = 200.0;
  final hue = (seed * 47) % 360.0;
  final a = HSVColor.fromAHSV(1, hue, 0.55, 0.85).toColor();
  final b = HSVColor.fromAHSV(1, (hue + 70) % 360, 0.6, 0.45).toColor();
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, w, h),
    Paint()
      ..shader = ui.Gradient.linear(Offset.zero, const Offset(w, h), [a, b]),
  );
  canvas.drawCircle(
    Offset(w * (0.25 + (seed % 3) * 0.2), h * 0.45),
    55,
    Paint()..color = Colors.white.withValues(alpha: 0.22),
  );
  canvas.drawCircle(
    Offset(w * 0.75, h * (0.3 + (seed % 2) * 0.35)),
    32,
    Paint()..color = Colors.black.withValues(alpha: 0.18),
  );
  final image = await recorder.endRecording().toImage(w.toInt(), h.toInt());
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

TemplatesSnapshot _pageTemplates() {
  final index = parseTemplatesIndex(_fixture('templates_index_min.json'));
  ({List<TemplateFile> files, Set<String> nodes}) workflow(String fixture) {
    final w = parseTemplateWorkflow(_fixture(fixture))!;
    return (files: w.files, nodes: w.nodeTypes);
  }

  final read = {
    'image_z_image_turbo': workflow('template_z_image_turbo.json'),
    'video_wan2_2_5B_ti2v': workflow('template_wan22_5b.json'),
    ..._otherWorkflows,
  };
  return TemplatesSnapshot(
    version: '0.11.114',
    readAt: DateTime(2026, 11, 24, 10, 32),
    fromCache: false,
    skipped: index.skipped,
    templates: [
      for (final t in index.templates)
        switch (read[t.name]) {
          final w? => t.copyWithWorkflow(files: w.files, nodeTypes: w.nodes),
          null => t,
        },
    ],
  );
}

/// The nodes of ComfyUI 0.46.0 on this machine, as far as the pages ask:
/// those of the trials' graphs (the `/object_info` fixture they are checked
/// against) and those of the pages' workflows, every one there, except
/// ComfyUI-GGUF's loader. On 2026-11-24 its pack does not load here, and
/// the only pack that does is websocket_image_save.
NodeFacts _pageNodes(TemplatesSnapshot templates) {
  final trials = parseObjectInfo(_fixture('object_info_trial.json'))!;
  return NodeFacts(
    nodes: {
      ...trials.nodes,
      for (final t in templates.templates) ...t.nodeTypes,
    }..remove('UnetLoaderGGUF'),
    apiNodes: const {},
    customPacks: const {'websocket_image_save'},
  );
}

/// Hugging Face on 2026-11-23 and 24, from the fixtures and from what it
/// said that day of the repositories and files the pages' suggestions ask
/// about (`api/models/<repo>`, `tree`). Nothing reaches the network.
class _FixtureHub extends HfHubClient {
  _FixtureHub()
    : super(
        get: (_, _) async => throw StateError('nessuna rete nei test'),
        post: (_, _, _) async => throw StateError('nessuna rete nei test'),
      );

  /// The sizes of the files of MiniMax Music 3 and Wan 2.2 14B
  /// first-last frame, by «repo/path»: the workflows the pages show sized
  /// besides the recipes'.
  static const _sizes = <String, int>{
    'Comfy-Org/MiniMax-Music-3/diffusion_models/'
            'minimax_music3_dit_fp16.safetensors':
        4914197682,
    'Comfy-Org/MiniMax-Music-3/text_encoders/'
            'minimax_music3_text_encoder_pruned_int8_convrot.safetensors':
        9196611886,
    'Comfy-Org/MiniMax-Music-3/vae/minimax_music3_dav.safetensors': 216696128,
    'Comfy-Org/Wan_2.2_ComfyUI_Repackaged/split_files/diffusion_models/'
            'wan2.2_i2v_high_noise_14B_fp8_scaled.safetensors':
        14294742832,
    'Comfy-Org/Wan_2.2_ComfyUI_Repackaged/split_files/diffusion_models/'
            'wan2.2_i2v_low_noise_14B_fp8_scaled.safetensors':
        14294742832,
    'Comfy-Org/Wan_2.2_ComfyUI_Repackaged/split_files/loras/'
            'wan2.2_i2v_lightx2v_4steps_lora_v1_high_noise.safetensors':
        1226977424,
    'Comfy-Org/Wan_2.2_ComfyUI_Repackaged/split_files/loras/'
            'wan2.2_i2v_lightx2v_4steps_lora_v1_low_noise.safetensors':
        1226977424,
    'Comfy-Org/Wan_2.2_ComfyUI_Repackaged/split_files/vae/'
            'wan_2.1_vae.safetensors':
        253815318,
    'Comfy-Org/Wan_2.1_ComfyUI_repackaged/split_files/text_encoders/'
            'umt5_xxl_fp8_e4m3fn_scaled.safetensors':
        6735906897,
  };

  late final _comfyOrg = HfHubClient.parseList(
    _fixture('hf_list_comfy_org.json'),
  )!;

  @override
  Future<List<HfRepoSummary>?> list({
    String? author,
    String? pipelineTag,
    String? search,
    String sort = 'downloads',
    int limit = 50,
  }) async => switch ((author, pipelineTag)) {
    ('Comfy-Org', 'text-to-image') => _comfyOrg,
    ('unsloth', 'text-to-image') => HfHubClient.parseList(
      _fixture('hf_list_unsloth_t2i.json'),
    ),
    _ => const [],
  };

  /// A repository by the name it is asked under, the renamed ones by their
  /// old name too. One the pages never show is public, with nothing more
  /// said of it.
  @override
  Future<HfRepoSummary?> repo(String id) async => switch (id) {
    'Comfy-Org/z_image_turbo' || 'Comfy-Org/Z-Image-Turbo' =>
      HfHubClient.parseRepo(_fixture('hf_repo_z_image_turbo.json')),
    'Comfy-Org/Wan_2.2_ComfyUI_Repackaged' || 'Comfy-Org/Wan-2.2' =>
      _comfyOrg.singleWhere((r) => r.id == 'Comfy-Org/Wan-2.2'),
    'Comfy-Org/MiniMax-Music-3' => HfRepoSummary(
      id: id,
      downloads: 1393970,
      likes: 269,
      license: 'apache-2.0',
      baseModels: const ['MiniMaxAI/MiniMax-Music3'],
      lastModified: DateTime.utc(2026, 9, 23, 8, 6, 4),
    ),
    _ => HfRepoSummary(id: id),
  };

  @override
  Future<List<HfFileInfo>?> tree(
    String id,
    String revision, {
    String? folder,
  }) async => id == 'unsloth/Z-Image-Turbo-GGUF'
      ? HfHubClient.parseTree(_fixture('hf_tree_unsloth_z_image_gguf.json'))
      : const [];

  @override
  Future<Map<String, HfFileInfo>?> pathsInfo(
    String id,
    String revision,
    List<String> paths,
  ) async => {
    for (final path in paths)
      if (_sizes['$id/$path'] case final bytes?)
        path: HfFileInfo(path: path, bytes: bytes),
  };
}

/// What `/system_stats` said on this machine on 2026-11-23: ComfyUI 0.46.0.
ComfySystemStats _comfy046() =>
    ComfyUiClient.parseSystemStats(_fixture('system_stats_0.46.json'))!;

/// The machine of the pages: the R9700 free, the models folder and the
/// loaders as on this machine, ComfyUI 0.46.0 answering.
List<Override> _pageMachine() => imagesFakes(
  now: nowFree,
  comfyStats: _comfy046(),
  comfyLoaders: loadersOnThisMachine,
);

/// The settings of the pages: DS4 the chat engine, ComfyUI the image engine.
const _pageSettings = ExtendedAppSettings(
  aiBackendPreset: 'ds4',
  imageBackend: ExtendedAppSettings.imageBackendComfyui,
);

/// The suggestions the app's own provider makes of [templates] and [nodes]
/// at [deckNow], from Hugging Face as [_FixtureHub] says and Hugging Bay's
/// text-to-image search of the fixtures, rated on [_pageMachine]. Read
/// outside the widget test's clock (`runAsync`): no request leaves the test.
Future<SuggestionsSnapshot> _pageSuggestions(
  TemplatesSnapshot templates,
  NodeFacts nodes,
) async {
  final c = ProviderContainer(
    overrides: [
      extendedSettingsProvider.overrideWith((ref) => _Seed(_pageSettings)),
      ..._pageMachine(),
      ...imageFakes(
        hub: _FixtureHub(),
        bay: FakeHuggingBayClient(
          answer: (task) => task == 'text-to-image'
              ? HuggingBayClient.parseSearch(_fixture('hb_search_t2i.json'))
              : const [],
        ),
      ),
      comfyTemplatesProvider.overrideWith((ref) async => templates),
      comfyNodeFactsProvider.overrideWith((ref) async => nodes),
      suggestionsClockProvider.overrideWithValue(() => deckNow),
    ],
  );
  try {
    // The recipes' states first, as a page watches them: the ready ones
    // leave the ranking.
    c.listen(recipeStatesProvider, (_, _) {});
    await c.read(modelFolderIndexProvider.future);
    c.listen(imageSuggestionsProvider, (_, _) {});
    return await c.read(imageSuggestionsProvider.future);
  } finally {
    c.dispose();
  }
}

/// The phone of `settings_devices_1920` online, its screen the PNG at
/// `SETTINGS_PNG_PHONE_SCREEN` (a picture of the phone app; a violet pixel
/// without it) and the facts a Pixel would give.
List<Override> _pngPhoneOnline() {
  final screen = Platform.environment['SETTINGS_PNG_PHONE_SCREEN'];
  final png = screen == null
      ? 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='
      : base64Encode(File(screen).readAsBytesSync());
  return [
    onlinePhonesProvider.overrideWith((ref) => Stream.value({'aaaa0001'})),
    linkUnboundAddressesProvider.overrideWith((ref) => Stream.value(const {})),
    linkClockProvider.overrideWithValue(() => DateTime(2026, 12, 3, 21, 4)),
    phoneAskProvider.overrideWithValue(
      (id) =>
          (method, params) async => method == 'phone.info'
          ? {
              'platform': 'android',
              'files': 37,
              'details': {
                'manufacturer': 'HONOR',
                'model': 'ABR-NX1',
                'android': '15',
                'sdk': '35',
                'screen': '1080×2340',
              },
            }
          : {'png': png, 'width': 390, 'height': 845},
    ),
  ];
}

void main() {
  final dir = Platform.environment['SETTINGS_PNG'];

  /// Draws [home] into `<dir>/<name>.png`. [prepare] runs once the page is
  /// on screen (to open a dialog), then the page settles again.
  Future<void> draw(
    WidgetTester t, {
    required String name,
    required Widget home,
    double width = 1280,
    double height = 2200,
    bool dark = true,
    ExtendedAppSettings settings = const ExtendedAppSettings(),
    List<Override> extra = const [],
    bool ds4Script = false,
    OllamaAdmin? ollamaAdmin,
    List<Override>? images,
    List<Override>? image,
    OllamaUnit? unit = OllamaUnit.present,
    FakeOllamaServiceControl? ollama,
    Future<void> Function(WidgetTester t)? prepare,
  }) async {
    const frame = ValueKey('settings.png');
    t.view.physicalSize = Size(width, height);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ..._overrides(
            settings,
            ds4Script: ds4Script,
            ollamaAdmin: ollamaAdmin,
            images: images,
            image: image,
            unit: unit,
            ollama: ollama,
          ),
          ...extra,
        ],
        child: RepaintBoundary(
          key: frame,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.lightTheme,
            darkTheme: AppTheme.darkTheme,
            themeMode: dark ? ThemeMode.dark : ThemeMode.light,
            home: home,
          ),
        ),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    await settle();
    if (prepare != null) {
      await prepare(t);
      await settle();
    }
    expect(t.takeException(), isNull);
    await t.runAsync(() async {
      final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(frame));
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  void png(String name, Future<void> Function(WidgetTester t) body) {
    testWidgets(name, skip: dir == null, (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        await body(tester);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  // Once, outside the fake clock of testWidgets: a second load of the same
  // families from inside a widget test never completes.
  setUpAll(() async {
    if (dir != null) await loadDashboardPngFonts();
  });

  // The six tabs in the dark theme at 1280 and 800 px; in the light theme at
  // 1280. Tall enough to show a whole tab at 1280; at 800 the single column
  // may continue below the picture.
  for (final (width, dark) in [
    (1280.0, true),
    (800.0, true),
    (1280.0, false),
  ]) {
    for (var tab = 0; tab < SettingsTab.count; tab++) {
      final theme = dark ? '' : '_light';
      png(
        'settings_${_tabNames[tab]}_${width.toInt()}$theme',
        (t) => draw(
          t,
          name: 'settings_${_tabNames[tab]}_${width.toInt()}$theme',
          home: ModernSettingsScreen(initialTabIndex: tab),
          width: width,
          dark: dark,
          // DS4 with its script, up and the rest down: the engine deck
          // opens on DS4 with its log and its actions, and Sistema shows
          // the log row.
          settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
          extra: [
            ..._ds4Overrides(),
            enginesLiveProvider.overrideWith(
              (ref) async => const EngineLive(
                up: {
                  LocalAiBackend.ds4: true,
                  LocalAiBackend.ollama: false,
                  LocalAiBackend.llamacpp: false,
                },
              ),
            ),
          ],
          ds4Script: true,
          images: _imagesOllamaDown(),
        ),
      );
    }
  }

  // Sistema on a full-HD screen, as in the user's screenshots of
  // 2026-12-03: the two columns and «Adesso».
  png(
    'settings_system_1920',
    (t) => draw(
      t,
      name: 'settings_system_1920',
      home: const ModernSettingsScreen(initialTabIndex: 5),
      width: 1920,
      height: 1200,
      settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
      extra: _ds4Overrides(),
      ds4Script: true,
      images: _imagesOllamaDown(),
    ),
  );

  // Sistema whole, on a full-HD width: the language choice with its flags
  // and «Informazioni sull'app» at the bottom (2026-12-03).
  png(
    'settings_system_full',
    (t) => draw(
      t,
      name: 'settings_system_full',
      home: const ModernSettingsScreen(initialTabIndex: 5),
      width: 1920,
      height: 2000,
      settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
      extra: _ds4Overrides(),
      ds4Script: true,
      images: _imagesOllamaDown(),
    ),
  );

  // Motore and Agente on a full-HD screen (2026-12-14: «ancora troppe
  // informazioni»): DS4 the engine, the rest down, as in the six tabs.
  for (final (tab, name, height) in [
    (0, 'engine', 3200.0),
    (1, 'agent', 1600.0),
  ]) {
    png(
      'settings_${name}_1920',
      (t) => draw(
        t,
        name: 'settings_${name}_1920',
        home: ModernSettingsScreen(initialTabIndex: tab),
        width: 1920,
        height: height,
        settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
        extra: [
          ..._ds4Overrides(),
          enginesLiveProvider.overrideWith(
            (ref) async => const EngineLive(
              up: {
                LocalAiBackend.ds4: true,
                LocalAiBackend.ollama: false,
                LocalAiBackend.llamacpp: false,
              },
            ),
          ),
        ],
        ds4Script: true,
        images: _imagesOllamaDown(),
      ),
    );
  }

  // Strumenti on a full-HD screen.
  png(
    'settings_tools_1920',
    (t) => draw(
      t,
      name: 'settings_tools_1920',
      home: const ModernSettingsScreen(initialTabIndex: 2),
      width: 1920,
      height: 1500,
    ),
  );

  // Voce on a full-HD screen: the state line across, what it hears on the
  // left, what it says and the commands on the right.
  png(
    'settings_voice_1920',
    (t) => draw(
      t,
      name: 'settings_voice_1920',
      home: const ModernSettingsScreen(initialTabIndex: 3),
      width: 1920,
      height: 1100,
    ),
  );

  // Telefoni on a full-HD screen with a phone that may run the agent, the
  // ear listening from it: the two groups side by side.
  png(
    'settings_devices_1920',
    (t) => draw(
      t,
      name: 'settings_devices_1920',
      home: const ModernSettingsScreen(initialTabIndex: 4),
      width: 1920,
      height: 1200,
      extra: _pngPhoneOnline(),
      settings: ExtendedAppSettings(
        autonomyLevel: AutonomyLevel.proactive,
        micSource: pairing.MicSource.phone,
        linkedDevices: [
          LinkedDevice(
            id: 'aaaa0001',
            name: 'ABR-NX1',
            platform: DevicePlatform.android,
            token: 'IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo',
            pairedAt: DateTime(2026, 10, 1),
            lastSeenAt: DateTime(2026, 12, 3, 20, 58),
            canRunAgent: true,
          ),
        ],
      ),
    ),
  );

  // The Motore tab with Personalizzato in use, at 1280 in both themes: its
  // three logos (Claude, ChatGPT, Google) in the big card of the engine
  // deck, beside its name and pill, and on the primary hop, the model's
  // logo beside the model. The engines' probe says Personalizzato up (and
  // the rest off, as no server answers a test).
  for (final dark in [true, false]) {
    final name = 'settings_engine_custom_1280${dark ? '' : '_light'}';
    png(
      name,
      (t) => draw(
        t,
        name: name,
        home: const ModernSettingsScreen(initialTabIndex: 0),
        dark: dark,
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'custom',
          ollamaEndpoint: 'http://127.0.0.1:9000/v1',
          customModelName: 'qwen3:32b',
        ),
        extra: [
          enginesLiveProvider.overrideWith(
            (ref) async => const EngineLive(
              up: {
                LocalAiBackend.ollama: false,
                LocalAiBackend.ds4: false,
                LocalAiBackend.llamacpp: false,
                LocalAiBackend.custom: true,
              },
            ),
          ),
        ],
        images: _imagesOllamaDown(LocalAiBackend.custom),
      ),
    );
  }

  // The deck as in the user's screenshot of 2026-11-22: Qwen in use and
  // off, Ollama on with a Mistral, DS4 off, Personalizzato with no model.
  // The column of small cards as tall as Qwen's card, each card with its
  // service's logo as a watermark on its right: at 1280 in both themes, at
  // 1600, and at 1280 with text at 2x (there too the column fills the big
  // card, which grows more than the small cards; the branch where they do
  // not fit and keep their own heights is covered by the layout tests).
  for (final (name, width, dark, scale) in const [
    ('settings_engine_deck_1280', 1280.0, true, 1.0),
    ('settings_engine_deck_1280_light', 1280.0, false, 1.0),
    ('settings_engine_deck_1600', 1600.0, true, 1.0),
    ('settings_engine_deck_1280_text2x', 1280.0, true, 2.0),
  ]) {
    png(
      name,
      (t) => draw(
        t,
        name: name,
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: const ModernSettingsScreen(initialTabIndex: 0),
          ),
        ),
        width: width,
        height: scale > 1 ? 3200 : 1400,
        dark: dark,
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'llamacpp',
          ollamaModelName:
              'bartowski/Mistral-Small-24B-Instruct-2501-GGUF:Q4_K_M',
        ),
        extra: [
          enginesLiveProvider.overrideWith(
            (ref) async => const EngineLive(
              up: {
                LocalAiBackend.ollama: true,
                LocalAiBackend.ds4: false,
                LocalAiBackend.llamacpp: false,
              },
            ),
          ),
        ],
        images: _imagesOllamaDown(LocalAiBackend.llamacpp),
      ),
    );
  }

  // DS4 in use and up, the rest down: what the engines' probe says in the
  // two pictures of the deck below.
  List<Override> ds4Up() => [
    ..._ds4Overrides(),
    enginesLiveProvider.overrideWith(
      (ref) async => const EngineLive(
        up: {
          LocalAiBackend.ds4: true,
          LocalAiBackend.ollama: false,
          LocalAiBackend.llamacpp: false,
        },
      ),
    ),
  ];

  // Ollama stopped with its service there, as Ferma leaves it on this
  // machine, and the deck looking at it: «Avvia Ollama» in its card,
  // «Ollama è fermo…» in «Installazione di Ollama» and «Modelli di Ollama»,
  // never «ollama serve». Tall enough for «Modelli di Ollama», under the
  // two columns.
  png(
    'settings_engine_ollama_stopped_1280',
    (t) => draw(
      t,
      name: 'settings_engine_ollama_stopped_1280',
      home: const ModernSettingsScreen(initialTabIndex: 0),
      height: 3600,
      settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
      extra: ds4Up(),
      ds4Script: true,
      images: _imagesOllamaDown(),
      unit: OllamaUnit.present,
      prepare: (t) async {
        await t.tap(find.byKey(const ValueKey('engine-small-ollama')));
      },
    ),
  );

  // DS4 restarting: its stop is held, so the picture catches «Riavvio…» on
  // the big card and in its pill.
  png(
    'settings_engine_restarting_1280',
    (t) => draw(
      t,
      name: 'settings_engine_restarting_1280',
      home: const ModernSettingsScreen(initialTabIndex: 0),
      settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
      extra: [
        ...ds4Up(),
        engineControlProvider.overrideWithValue(
          FakeEngineControl()..holds['stop ds4'] = Completer(),
        ),
      ],
      ds4Script: true,
      images: _imagesOllamaDown(),
      prepare: (t) async {
        unawaited(
          ProviderScope.containerOf(
            t.element(find.byType(EngineDeck)),
          ).read(engineControllerProvider.notifier).restart(LocalAiBackend.ds4),
        );
      },
    ),
  );

  // The IMMAGINI group of the Motore tab, at 1280 in the dark theme, with
  // DS4 the chat engine (declaring text only) and Ollama 0.40.15 up: no
  // reader yet, with only a text model in Ollama; and a reader in use.
  final chatTextOnly = imagesFakes(
    now: nowFree,
    ollamaVersion: '0.40.15',
    chatVision: const EngineVision(false, VisionEvidence.inputModalities),
  );
  const qwen3 = OllamaInstalledModel(
    name: 'qwen3:32b',
    sizeBytes: 20201253829,
    capabilities: ['completion', 'tools', 'thinking'],
  );
  final reader4b = OllamaInstalledModel(
    name: 'qwen3-vl:4b',
    sizeBytes: catalogEntryById('qwen3-vl-4b')!.downloadBytes,
    capabilities: const ['completion', 'vision'],
  );
  for (final (name, settings, models) in [
    (
      'settings_images_no_reader_1280',
      const ExtendedAppSettings(aiBackendPreset: 'ds4'),
      const [qwen3],
    ),
    (
      'settings_images_reader_in_use_1280',
      const ExtendedAppSettings(
        aiBackendPreset: 'ds4',
        ollamaVisionModel: 'qwen3-vl:4b',
      ),
      [qwen3, reader4b],
    ),
  ]) {
    png(
      name,
      (t) => draw(
        t,
        name: name,
        home: const ModernSettingsScreen(initialTabIndex: 0),
        height: 3200,
        settings: settings,
        ollamaAdmin: fakeOllamaAdmin(models: models, version: '0.40.15'),
        images: chatTextOnly,
      ),
    );
  }

  // A reader downloading: qwen3-vl:8b at 2,1 of 5,8 GB after 40 s, the
  // other rows waiting.
  png('settings_images_downloading_1280', (t) async {
    final start = DateTime(2026, 11, 20, 12);
    var clock = start;
    final pulls = FakeOllamaPullClient(answer: null);
    final entry = catalogEntryById('qwen3-vl-8b')!;
    await draw(
      t,
      name: 'settings_images_downloading_1280',
      home: const ModernSettingsScreen(initialTabIndex: 0),
      height: 3600,
      settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
      ollamaAdmin: fakeOllamaAdmin(models: const [qwen3], version: '0.40.15'),
      images: imagesFakes(
        now: nowFree,
        ollamaVersion: '0.40.15',
        chatVision: const EngineVision(false, VisionEvidence.inputModalities),
        pullClient: pulls,
      ),
      extra: [downloadClockProvider.overrideWithValue(() => clock)],
      prepare: (t) async {
        final container = ProviderScope.containerOf(
          t.element(find.byType(ModernSettingsScreen)),
        );
        unawaited(
          container
              .read(modelDownloadsProvider.notifier)
              .pullOllama(
                entry.ollamaTag!,
                expectedBytes: entry.downloadBytes,
                forImages: true,
                useForImages: true,
              ),
        );
        await t.pump();
        await t.pump();
        clock = start.add(const Duration(seconds: 40));
        pulls.pulls.single.emit(
          const PullProgress(
            status: 'pulling',
            doneBytes: 2254857830,
            totalBytes: 6227702579,
          ),
        );
      },
    );
  });

  // DS4 holding 22,2 GB of the GPU, «Mostra tutti (7)» open: the slow rows,
  // the one that fits only at rest with «Ferma DS4», the unsuitable ones.
  png(
    'settings_images_ds4_holding_1280',
    (t) => draw(
      t,
      name: 'settings_images_ds4_holding_1280',
      home: const ModernSettingsScreen(initialTabIndex: 0),
      height: 4400,
      settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
      ollamaAdmin: fakeOllamaAdmin(models: const [qwen3], version: '0.40.15'),
      images: imagesFakes(
        now: nowDs4At22,
        ollamaVersion: '0.40.15',
        chatVision: const EngineVision(false, VisionEvidence.inputModalities),
      ),
      prepare: (t) async {
        final all = find.text('Mostra tutti (7)');
        await t.ensureVisible(all);
        await t.pump();
        await t.tap(all);
      },
    ),
  );

  // MOTORE DELLE IMMAGINI (spec 2026-11-23-image-engine-deck, §6), the
  // whole Motore tab at 1280 with DS4 as the chat engine and the models
  // folder as on this machine: ComfyUI's big card beside the three small
  // cards, in each state of ComfyUI, and with «Nessuno». ComfyUI 0.46.0
  // says of itself what it said on this machine; the workflows, the nodes
  // and the suggestions are the deck's fixtures, the clock 10:40.
  final comfyStats = ComfyUiClient.parseSystemStats(
    File(
      'test/fixtures/image_engine/system_stats_0.46.json',
    ).readAsStringSync(),
  );
  const comfyHolds = GpuProcessUsage(
    pid: 4242,
    name: 'python',
    command: 'python main.py --listen 0.0.0.0 --port 8188',
    card: 'card1',
    vramBytes: 429496730,
    gttBytes: 0,
  );
  final answering = ComfyLive(
    answers: true,
    stats: comfyStats,
    queue: (running: 0, pending: 0),
  );
  for (final (name, settings, live, container, reads, dark) in [
    (
      'settings_image_engine_on_1280',
      ExtendedAppSettings.imageBackendComfyui,
      answering,
      ourComfyContainer(),
      deckReads(),
      true,
    ),
    (
      'settings_image_engine_on_1920',
      ExtendedAppSettings.imageBackendComfyui,
      answering,
      ourComfyContainer(),
      deckReads(),
      true,
    ),
    (
      'settings_image_engine_on_1280_light',
      ExtendedAppSettings.imageBackendComfyui,
      answering,
      ourComfyContainer(),
      deckReads(),
      false,
    ),
    (
      'settings_image_engine_off_1280',
      ExtendedAppSettings.imageBackendComfyui,
      ComfyLive(answers: false, container: ourComfyContainer(running: false)),
      ourComfyContainer(running: false),
      deckReads(fromCache: true),
      true,
    ),
    (
      'settings_image_engine_launching_1280',
      ExtendedAppSettings.imageBackendComfyui,
      ComfyLive(answers: false, container: ourComfyContainer()),
      ourComfyContainer(),
      deckReads(fromCache: true),
      true,
    ),
    (
      'settings_image_engine_gguf_broken_1280',
      ExtendedAppSettings.imageBackendComfyui,
      answering,
      ourComfyContainer(),
      deckReads(gguf: false),
      true,
    ),
    (
      'settings_image_engine_none_1280',
      ExtendedAppSettings.imageBackendNone,
      const ComfyLive(),
      ourComfyContainer(),
      deckReads(),
      true,
    ),
  ]) {
    png(name, (t) async {
      // Stand-ins for ComfyUI's previews, as on the pages below.
      final thumbs = (await t.runAsync(
        () async => {
          for (final (i, tpl)
              in (reads.templates?.templates ?? const <ComfyTemplate>[])
                  .indexed)
            '/templates/${tpl.name}-1.webp': await _fakeThumb(i),
        },
      ))!;
      await draw(
        t,
        name: name,
        home: const ModernSettingsScreen(initialTabIndex: 0),
        height: name.endsWith('1920') ? 3600 : 4800,
        width: name.endsWith('1920') ? 1920 : 1280,
        dark: dark,
        settings: ExtendedAppSettings(
          aiBackendPreset: 'ds4',
          imageBackend: settings,
          imageModel: 'recipe:sdxl-base-1.0',
        ),
        extra: [
          ...ds4Up(),
          suggestionsClockProvider.overrideWithValue(() => deckNow),
        ],
        ds4Script: true,
        ollamaAdmin: fakeOllamaAdmin(models: const [qwen3], version: '0.40.15'),
        images: imagesFakes(
          now: nowFree,
          ollamaVersion: '0.40.15',
          chatVision: const EngineVision(false, VisionEvidence.inputModalities),
          comfyStats: live.answers == true ? comfyOnThisMachine : null,
          // A ComfyUI-GGUF that does not load lists no GGUF file (review
          // ORD-8).
          comfyLoaders: live.answers != true
              ? null
              : reads.nodes?.nodes.contains('UnetLoaderGGUF') ?? true
              ? loadersOnThisMachine
              : loadersWithoutGguf,
        ),
        image: imageFakes(
          live: live,
          docker: FakeComfyContainerControl(lookup: container),
          setup: comfySetupOnThisMachine,
          gpuProcesses: live.answers == true ? const [comfyHolds] : const [],
          comfy: (endpoint) => fakeComfyClient(
            endpoint,
            getBytes: (url, timeout, maxBytes) async => thumbs[url.path],
          ),
          deck: reads,
        ),
      );
    });
  }

  // The image engine's three pages (spec §10.4, §11, §12), at 1280 in the
  // dark theme, on ComfyUI 0.46.0 answering with the R9700 free: «Funzioni
  // di ComfyUI» (the fixtures' workflows by function, each in its state,
  // the app's recipes, two workflows saved in ComfyUI), «Modelli delle
  // immagini» (this machine's models folder by type, with the families and
  // who uses each file) and «Modelli consigliati» (what the app's own
  // provider suggests of them, with Hugging Face and Hugging Bay as they
  // answered).
  for (final (name, page, height, width) in const [
    ('settings_image_functions_1280', ImageFunctionsPage(), 4200.0, 1280.0),
    ('settings_image_models_1280', ImageModelsPage(), 1300.0, 1280.0),
    ('settings_image_suggestions_1280', ImageSuggestionsPage(), 2600.0, 1280.0),
    ('settings_image_functions_1920', ImageFunctionsPage(), 3400.0, 1920.0),
    ('settings_image_models_1920', ImageModelsPage(), 1100.0, 1920.0),
    ('settings_image_suggestions_1920', ImageSuggestionsPage(), 2100.0, 1920.0),
  ]) {
    png(name, (t) async {
      final templates = _pageTemplates();
      final nodes = _pageNodes(templates);
      final suggestions = (await t.runAsync(
        () => _pageSuggestions(templates, nodes),
      ))!;
      // Stand-ins for ComfyUI's previews (`/templates/<name>-1.webp`): a
      // gradient per workflow, so the tiles of the grid show where the
      // example goes. The real ones are ComfyUI's pictures.
      final thumbs = (await t.runAsync(
        () async => {
          for (final (i, tpl) in templates.templates.indexed)
            '/templates/${tpl.name}-1.webp': await _fakeThumb(i),
        },
      ))!;
      await draw(
        t,
        name: name,
        home: page,
        height: height,
        width: width,
        settings: _pageSettings,
        extra: [
          suggestionsClockProvider.overrideWithValue(() => deckNow),
          imageModelsFolderProvider.overrideWithValue((
            path: '/home/tester/ai/models/comfyui',
            home: '/home/tester',
          )),
        ],
        images: _pageMachine(),
        image: imageFakes(
          live: ComfyLive(
            answers: true,
            stats: _comfy046(),
            queue: (running: 0, pending: 0),
          ),
          docker: FakeComfyContainerControl(lookup: ourComfyContainer()),
          setup: comfySetupOnThisMachine,
          comfy: (endpoint) => fakeComfyClient(
            endpoint,
            get: (url, timeout) async => url.path == '/api/userdata'
                ? ComfyHttpReply(
                    200,
                    jsonEncode(['ritratto.json', 'paesaggio_notturno.json']),
                  )
                : const ComfyHttpReply(404, ''),
            getBytes: (url, timeout, maxBytes) async => thumbs[url.path],
          ),
          deck: ImageDeckReads(
            templates: templates,
            nodes: nodes,
            suggestions: suggestions,
          ),
        ),
      );
    });
  }

  // The pages of their own and the voice dialog.
  png(
    'page_model_params',
    (t) => draw(
      t,
      name: 'page_model_params',
      home: const ModelParamsPage(),
      height: 1600,
    ),
  );
  png(
    'page_engine_log_ds4',
    (t) => draw(
      t,
      name: 'page_engine_log_ds4',
      home: const EngineLogPage(engine: LocalAiBackend.ds4),
      height: 1400,
      settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
      // The log's pill reads the engines' probe: DS4 up, as the picture
      // showed it.
      extra: [
        ..._ds4Overrides(),
        enginesLiveProvider.overrideWith(
          (ref) async => const EngineLive(up: {LocalAiBackend.ds4: true}),
        ),
      ],
      ds4Script: true,
    ),
  );
  // Ollama's log is the journal of ollama.service: one line of it, read
  // through the fake service (no journalctl). Its pill reads the engines'
  // probe: Ollama up, as a journal that starts a runner says.
  png(
    'page_engine_log_ollama',
    (t) => draw(
      t,
      name: 'page_engine_log_ollama',
      home: const EngineLogPage(engine: LocalAiBackend.ollama),
      height: 1400,
      settings: const ExtendedAppSettings(aiBackendPreset: 'ollama'),
      extra: [
        enginesLiveProvider.overrideWith(
          (ref) async => const EngineLive(up: {LocalAiBackend.ollama: true}),
        ),
      ],
      ollama: FakeOllamaServiceControl()
        ..journalAnswer = const OllamaJournal(
          text: 'nov 21 10:00 ollama[812]: msg="starting runner"',
        ),
    ),
  );
  png(
    'page_mcp_servers',
    (t) => draw(
      t,
      name: 'page_mcp_servers',
      home: const McpServersPage(),
      height: 1200,
    ),
  );
  // The MCP page on a full-HD screen: the overview, then the cards two by
  // two — a trusted server with part of its tools, one on demand, one that
  // does not start, one switched off — the first with its details open.
  png(
    'page_mcp_servers_1920',
    (t) => draw(
      t,
      name: 'page_mcp_servers_1920',
      home: const McpServersPage(),
      width: 1920,
      height: 1500,
      settings: const ExtendedAppSettings(mcpServers: _pngMcpServers),
      extra: [
        mcpConnectionProvider.overrideWith((ref) async => _PngMcpRegistry()),
      ],
      prepare: (t) async {
        await t.tap(find.byKey(const ValueKey('mcp.details.files')));
      },
    ),
  );
  png(
    'page_mcp_servers_add',
    (t) => draw(
      t,
      name: 'page_mcp_servers_add',
      home: const McpServersPage(),
      height: 1100,
      settings: const ExtendedAppSettings(mcpServers: _pngMcpServers),
      extra: [
        mcpConnectionProvider.overrideWith((ref) async => _PngMcpRegistry()),
      ],
      prepare: (t) async {
        await t.tap(find.text('Aggiungi server MCP'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
        await t.tap(find.byKey(const ValueKey('mcp.template.files')));
      },
    ),
  );
  // The MCP catalogue after a search: servers of the Registry with their
  // icons, how they run and «Aggiungi» (fake registry, no network).
  png(
    'page_mcp_catalog',
    (t) => draw(
      t,
      name: 'page_mcp_catalog',
      home: const McpCatalogPage(),
      width: 1280,
      height: 1100,
      settings: const ExtendedAppSettings(mcpServers: _pngMcpServers),
      extra: [
        mcpCatalogClientProvider.overrideWithValue(
          McpCatalogClient(get: (_) async => (status: 200, body: _pngCatalog)),
        ),
      ],
      prepare: (t) async {
        await t.tap(find.byKey(const ValueKey('mcp.catalog.suggest.github')));
      },
    ),
  );
  png(
    'dialog_voice_commands',
    (t) => draw(
      t,
      name: 'dialog_voice_commands',
      home: const ModernSettingsScreen(initialTabIndex: SettingsTab.voice),
      height: 900,
      prepare: (t) async {
        unawaited(
          showVoiceCommandsDialog(t.element(find.byType(ModernSettingsScreen))),
        );
      },
    ),
  );
}

const _pngMcpServers = [
  McpServerConfig(
    name: 'files',
    command: 'npx',
    args: ['-y', '@modelcontextprotocol/server-filesystem@2.4.1', '/home/me'],
    env: {'API_KEY': 'png-only'},
    trusted: true,
    allowedTools: ['read_file', 'list_directory', 'search_files'],
    timeoutSeconds: 60,
  ),
  McpServerConfig(
    name: 'browser',
    command: 'npx',
    args: ['-y', '@playwright/mcp@0.0.83', '--headless', '--isolated'],
    onDemand: true,
  ),
  McpServerConfig(
    name: 'git',
    command: 'uvx',
    args: ['mcp-server-git==2026.11.27', '--repository', '/home/me/app'],
  ),
  McpServerConfig(
    name: 'memory',
    command: 'npx',
    args: ['-y', '@modelcontextprotocol/server-memory@2.2.2'],
    enabled: false,
  ),
];

/// What the MCP page reads, for the review pictures: two servers up, one
/// that does not start.
class _PngMcpRegistry implements McpRegistry {
  static const _files = [
    'read_file',
    'write_file',
    'edit_file',
    'list_directory',
    'search_files',
    'move_file',
  ];
  static const _allowed = {'read_file', 'list_directory', 'search_files'};

  @override
  Map<String, int> get toolCountByServer => {'files': 3, 'browser': 21};

  @override
  Map<String, ({int shown, int total})> get toolStatsByServer => {
    'files': (shown: 3, total: 6),
    'browser': (shown: 21, total: 21),
  };

  @override
  Map<String, List<({String name, String description, bool shown})>>
  get toolsByServer => {
    'files': [
      for (final n in _files)
        (
          name: n,
          description: 'Filesystem tool $n.',
          shown: _allowed.contains(n),
        ),
    ],
  };

  @override
  Map<String, String> get failures => {
    'git':
        'ProcessException: No such file or directory\n  Command: uvx '
        'mcp-server-git==2026.11.27',
  };

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A Registry answer for page_mcp_catalog.
final _pngCatalog = jsonEncode({
  'servers': [
    for (final (name, title, desc, pkg, remote, secret) in [
      (
        'io.github.github/github-mcp-server',
        'GitHub',
        'Repos, issues, PRs and workflows.',
        null,
        'https://api.githubcopilot.com/mcp/',
        true,
      ),
      (
        'io.github.microsoft/playwright-mcp',
        'Playwright',
        'Browser automation with accessibility snapshots.',
        '@playwright/mcp',
        null,
        false,
      ),
      (
        'com.notion/mcp',
        'Notion',
        'Search, read and write your Notion pages.',
        null,
        'https://mcp.notion.com/mcp',
        false,
      ),
      (
        'io.github.acme/postgres-mcp',
        'Postgres',
        'Read-only SQL over a Postgres database.',
        '@acme/postgres-mcp',
        null,
        true,
      ),
      (
        'io.github.someone/notes',
        null,
        'Personal notes server, published by anyone.',
        'notes-mcp',
        null,
        false,
      ),
      (
        'com.linear/mcp',
        'Linear',
        'Issues and projects of your Linear workspace.',
        null,
        'https://mcp.linear.app/mcp',
        false,
      ),
    ])
      {
        'server': {
          'name': name,
          'title': ?title,
          'description': desc,
          'version': '1.4.0',
          'repository': {'url': 'https://github.com/$name'},
          if (pkg != null)
            'packages': [
              {
                'registryType': 'npm',
                'identifier': pkg,
                'version': '1.4.0',
                'transport': {'type': 'stdio'},
                'environmentVariables': [
                  if (secret)
                    {'name': 'API_KEY', 'isRequired': true, 'isSecret': true},
                ],
              },
            ],
          if (remote != null)
            'remotes': [
              {
                'type': 'streamable-http',
                'url': remote,
                'headers': [
                  if (secret)
                    {
                      'name': 'Authorization',
                      'isRequired': true,
                      'isSecret': true,
                    },
                ],
              },
            ],
        },
      },
  ],
  'metadata': {'nextCursor': 'more'},
});
