import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/setup/io/setup_machine.dart';
import 'package:brainiac_plus/core/setup/io/setup_process.dart';
import 'package:brainiac_plus/core/setup/setup_plan.dart';
import 'package:brainiac_plus/features/onboarding/providers/setup_installs_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:brainiac_plus/core/providers/linux_desktop_integration_provider.dart';
import 'package:brainiac_plus/core/services/linux_desktop_integration.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';

/// Finti condivisi dai test del wizard: stesse forme già usate da
/// system_tab_test (controller reali con storage nullo e stato
/// imposto — il contratto pubblico resta quello vero).
class NullSettingsStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;

  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

class FixedSettings extends ExtendedSettingsController {
  FixedSettings(ExtendedAppSettings initial) : super(NullSettingsStorage()) {
    state = initial;
  }
}

class FixedAutostartController extends LinuxAutostartController {
  FixedAutostartController(LinuxAutostartResult? initial)
    : super(LinuxDesktopIntegration(), isLinux: true) {
    state = initial;
  }
}

/// A new Linux PC: apt, an audio server, an AMD card, nothing installed.
const newPc = SetupFacts(
  os: HostOs.linux,
  ramBytes: 32 << 30,
  gpu: SetupGpu.amd,
  gfx: 'gfx1201',
  vramBytes: 16 << 30,
  hasApt: true,
  hasRecorder: true,
);

/// A SetupMachine that installs nothing: it answers from [there] and
/// records what it was asked.
class FakeSetupMachine extends SetupMachine {
  FakeSetupMachine({
    this.known = newPc,
    Map<SetupService, SetupPresence>? there,
  }) : there = {...?there},
       super(home: '/fake', os: known.os, asset: (_) async => '');

  final SetupFacts known;
  final Map<SetupService, SetupPresence> there;
  final asked = <SetupService>[];
  bool models = true;

  /// What each install does; by default it ends well at once.
  Future<SetupNote?> Function(SetupPlan, SetupReport, SetupCancel)? onInstall;

  @override
  SetupFacts facts({
    int? ramBytes,
    SetupGpu gpu = SetupGpu.none,
    String? gfx,
    int? vramBytes,
  }) => known;

  @override
  Future<SetupPresence> presence(
    SetupService service, {
    bool voiceReady = false,
  }) async => voiceReady && service == SetupService.voice
      ? SetupPresence.ready
      : there[service] ?? SetupPresence.absent;

  @override
  Future<bool> ollamaHasModels() async => models;

  @override
  Future<SetupNote?> install(
    SetupPlan plan, {
    required SetupFacts facts,
    required SetupReport report,
    required SetupCancel cancel,
    String language = 'it',
  }) async {
    asked.add(plan.service);
    final note = await onInstall?.call(plan, report, cancel);
    cancel.check();
    there[plan.service] = note == null
        ? SetupPresence.ready
        : SetupPresence.off;
    return note;
  }
}

/// The installer of the first run, faked; the facts without probing.
List<Override> setupOverrides([FakeSetupMachine? machine]) {
  final m = machine ?? FakeSetupMachine();
  return [
    setupMachineProvider.overrideWithValue(m),
    setupFactsProvider.overrideWith((ref) async => m.known),
  ];
}
