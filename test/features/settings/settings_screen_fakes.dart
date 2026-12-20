// What the whole settings screen reads from the outside world, replaced: no
// process, network probe, socket or file of the real machine. Shared by the
// keyboard walks (settings_keyboard_test.dart) and by the shell's doors to a
// settings tab (dashboard_settings_door_test.dart).
import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/core/providers/ai_settings_providers.dart';
import 'package:brainiac_plus/core/providers/linux_desktop_integration_provider.dart';
import 'package:brainiac_plus/core/services/device_link/link_identity.dart'
    show LinkIdentity;
import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/core/services/device_pairing.dart' as pairing;
import 'package:brainiac_plus/core/services/ds4_control_service.dart';
import 'package:brainiac_plus/core/services/hardware_detection_service.dart';
import 'package:brainiac_plus/core/services/linux_desktop_integration.dart';
import 'package:brainiac_plus/core/services/local_server_control.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/ollama_service_control.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/services/tailnet_status.dart';
import 'package:brainiac_plus/core/services/voice_input_service.dart';
import 'package:brainiac_plus/core/services/voice_output_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/research/notebooklm_client.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_settings.dart';
import 'package:brainiac_plus/features/devices/providers/device_link_providers.dart';
import 'package:brainiac_plus/features/devices/providers/ios_toolchain_provider.dart';
import 'package:brainiac_plus/features/settings/models/autonomy_level.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/decision_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/ds4_providers.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/providers/local_server_providers.dart';
import 'package:brainiac_plus/features/settings/providers/ollama_inventory_provider.dart';
import 'package:brainiac_plus/features/settings/providers/voice_status_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../support/engine_control_fakes.dart';
import 'images_fakes.dart';

/// No real ds4ctl, qwenctl or rizzoctl.
class _NoProcess implements ProcessRunner {
  @override
  Future<ProcessRunResult> run(
    String e,
    List<String> a, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async => const ProcessRunResult(exitCode: 0, stdout: '', stderr: '');
}

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

/// Settings seeded with [seed]: nothing is read from, or written to, disk.
class SeededSettings extends ExtendedSettingsController {
  SeededSettings(ExtendedAppSettings seed) : super(_NullStorage()) {
    state = seed;
  }
}

/// No outcome of the autostart yet: Sistema writes no file.
class _NoAutostart extends LinuxAutostartController {
  _NoAutostart() : super(LinuxDesktopIntegration(), isLinux: true);
}

/// A linked phone, for the ear that listens from it.
LinkedDevice fakePhone({String id = 'aaaa0001', String name = 'Pixel'}) =>
    LinkedDevice(
      id: id,
      name: name,
      platform: DevicePlatform.android,
      token: 'IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo',
      pairedAt: DateTime(2026, 10, 1),
    );

/// The ear listens from a linked phone ([earOn]: «Proattivo», the ear open;
/// otherwise «Assistito», the ear shut, and no audio port to open).
ExtendedAppSettings earOnPhoneSettings({bool earOn = false}) =>
    ExtendedAppSettings(
      autonomyLevel: earOn ? AutonomyLevel.proactive : AutonomyLevel.assisted,
      micSource: pairing.MicSource.phone,
      linkedDevices: [fakePhone()],
    );

/// Every voice tool present, headphones as the one microphone.
const VoiceStatus readyVoice = VoiceStatus(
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
);

/// Everything `ModernSettingsScreen` and its six tabs read outside the
/// process, replaced, on a Linux host with [settings]. The engine never
/// answers its status probe, Ollama is off and lists nothing, the machine
/// is the workstation with its GPU (so «Il tuo sistema» is as tall as on
/// the real one), DS4's script is there (the engine log row shows with DS4
/// or Qwen) and the phone link has [tls] and no socket. Ollama's system
/// service is [unit] (absent by default: Ollama is still to install), and
/// no systemctl, pkexec or /proc of this machine is read. With ComfyUI as
/// the image engine, its deck's small cards read [imageDeck] (by default
/// [deckReads]).
List<Override> settingsScreenOverrides({
  required LinkIdentity tls,
  ExtendedAppSettings settings = const ExtendedAppSettings(),
  OllamaUnit? unit = OllamaUnit.missing,
  ImageDeckReads? imageDeck,
}) => [
  extendedSettingsProvider.overrideWith((ref) => SeededSettings(settings)),
  hostOsProvider.overrideWithValue(HostOs.linux),
  backendStatusProvider.overrideWith(
    (ref) => Completer<({bool primary, bool? fallback})>().future,
  ),
  backendLiveStatusProvider.overrideWith(
    (ref) async => BackendLiveStatus.online,
  ),
  ollamaProbeProvider.overrideWithValue(() async => false),
  ollamaReachableRefreshProvider.overrideWithValue(const Duration(hours: 1)),
  ds4ControlServiceProvider.overrideWithValue(
    Ds4ControlService(
      runner: _NoProcess(),
      home: '/home/tester',
      isLinux: true,
      pathExists: (_) => false,
    ),
  ),
  ds4ControlAvailableProvider.overrideWithValue(true),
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
  vaultSupportedProvider.overrideWithValue(false),
  hardwareInfoProvider.overrideWith(
    (ref) async => HardwareInfo(
      totalMemoryMB: 128000,
      cpuCores: 32,
      cpuModel: 'AMD Ryzen 9 9950X 16-Core Processor',
      osName: 'linux',
      osVersion: 'Linux 7.0.0-43-generic',
      hasGpu: true,
      gpuMemoryMB: 32768,
      gpuName: 'AMD Radeon AI PRO R9700',
    ),
  ),
  recommendedModelsProvider.overrideWith((ref) async => const []),
  allRatedModelsProvider.overrideWith((ref) async => const []),
  ollamaAvailableModelsProvider.overrideWith(
    (ref, url) async => const <OllamaModel>[],
  ),
  voiceStatusProvider.overrideWith((ref) async => readyVoice),
  voiceStatusRefreshProvider.overrideWithValue(const Duration(days: 1)),
  phoneClientProvider.overrideWith((ref) => Stream.value(null)),
  streamingDeviceProvider.overrideWith((ref) => Stream.value(null)),
  audioBindAddressesProvider.overrideWithValue(const []),
  deviceLinkPortProvider.overrideWithValue(0),
  linkIdentityProvider.overrideWith((ref) async => tls),
  iosToolchainProvider.overrideWith(
    (ref) => const IosToolchain(xtoolInstalled: true, sdkInstalled: false),
  ),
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
  // Ollama's own API: off, nothing listed, no socket. Who reads images is
  // checked against it.
  ollamaAdminProvider.overrideWithValue(fakeOllamaAdmin()),
  ollamaInventoryRefreshProvider.overrideWithValue(null),
  // The machine the image cards rate models on: no sysfs, df or Ollama.
  ...imagesFakes(),
  // The image engine: no docker process, no ComfyUI; its deck's small
  // cards read what they are given.
  ...imageFakes(deck: imageDeck ?? deckReads()),
  // Ollama's unit and service, the engines' processes: faked.
  ...engineMachineFakes(unit: unit),
];
