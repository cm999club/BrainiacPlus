import 'dart:async';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/model_catalog/fit.dart' show diskVerdict;
import '../../../core/platform/host_os.dart';
import '../../../core/platform/user_home.dart';
import '../../../core/providers/ai_settings_providers.dart';
import '../../../core/services/gpu_detection_service.dart' show GpuVendor;
import '../../../core/services/local_ai_presets.dart';
import '../../../core/setup/io/setup_machine.dart';
import '../../../core/setup/io/setup_process.dart';
import '../../../core/setup/setup_plan.dart';
import '../../../core/widgets/install/system_install_flow.dart';
import '../../settings/models/extended_settings.dart';
import '../../settings/providers/ds4_providers.dart';
import '../../settings/providers/engine_controller.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../../settings/providers/llm_client_provider.dart';
import '../../settings/providers/machine_providers.dart';
import '../../settings/providers/model_downloads_provider.dart';
import '../../settings/providers/voice_status_provider.dart';

/// The installer of the first run. Tests override it.
final setupMachineProvider = Provider<SetupMachine>(
  (ref) => SetupMachine(
    home: userHomeDir() ?? '',
    os: ref.watch(hostOsProvider),
    asset: (name) => rootBundle.loadString('assets/setup/$name'),
    installer: ref.watch(systemInstallerProvider),
  ),
);

/// What this machine is, for the plans: read again after every install
/// (Docker or the compiler may be new).
final setupFactsProvider = FutureProvider<SetupFacts>((ref) async {
  final machine = ref.watch(setupMachineProvider);
  final hw = await ref.watch(hardwareInfoProvider.future);
  const mb = 1024 * 1024;
  return machine.facts(
    ramBytes: hw.totalMemoryMB * mb,
    gpu: hw.unifiedMemory
        ? SetupGpu.apple
        : switch (hw.gpuVendor) {
            GpuVendor.nvidia => SetupGpu.nvidia,
            GpuVendor.amd => SetupGpu.amd,
            GpuVendor.none => SetupGpu.none,
          },
    gfx: hw.gpuGfx,
    vramBytes: hw.gpuMemoryMB == null ? null : hw.gpuMemoryMB! * mb,
  );
});

/// Where each service stands now. autoDispose: asked again when a page that
/// shows it opens.
final setupPresenceProvider =
    FutureProvider.autoDispose<Map<SetupService, SetupPresence>>((ref) async {
      final machine = ref.watch(setupMachineProvider);
      final voiceReady = ref.watch(
        voiceStatusProvider.select((v) {
          final status = v.valueOrNull;
          return status != null && status.input.ready && status.output.ready;
        }),
      );
      final found = await Future.wait([
        for (final s in SetupService.values)
          machine.presence(s, voiceReady: voiceReady),
      ]);
      return Map.fromIterables(SetupService.values, found);
    });

enum SetupJobState { queued, running, done, failed, cancelled }

/// One service the person asked for, and how it is going.
class SetupJob {
  const SetupJob({
    required this.state,
    this.step,
    this.fraction,
    this.stopping = false,
    this.message,
    this.note,
  });

  final SetupJobState state;
  final SetupStep? step;

  /// 0 to 1 of [step]; null when nobody says.
  final double? fraction;

  /// «Annulla» was pressed and what runs has not stopped yet.
  final bool stopping;

  /// Why it failed.
  final String? message;

  /// What is left to the person.
  final SetupNote? note;

  bool get active =>
      state == SetupJobState.queued || state == SetupJobState.running;
}

/// The installs of the first run, one after the other: two package managers
/// at once step on each other's locks. Not autoDispose: the tour goes on,
/// and so do they, also after it ends.
class SetupInstalls extends Notifier<Map<SetupService, SetupJob>> {
  AppLocalizations get _t => ref.read(appL10nProvider);
  SetupCancel? _cancel;
  bool _draining = false;

  @override
  Map<SetupService, SetupJob> build() => const {};

  void _set(SetupService s, SetupJob job) => state = {...state, s: job};

  /// Queues [services]; those already under way stay as they are.
  void enqueue(Iterable<SetupService> services) {
    for (final s in SetupService.values) {
      if (!services.contains(s) || (state[s]?.active ?? false)) continue;
      _set(s, const SetupJob(state: SetupJobState.queued));
    }
    unawaited(_drain());
  }

  /// Takes [service] off the queue, or stops it as soon as what runs lets.
  void cancel(SetupService service) {
    final job = state[service];
    if (job == null || !job.active) return;
    if (job.state == SetupJobState.queued) {
      _set(service, const SetupJob(state: SetupJobState.cancelled));
      return;
    }
    _set(
      service,
      SetupJob(
        state: SetupJobState.running,
        step: job.step,
        fraction: job.fraction,
        stopping: true,
      ),
    );
    _cancel?.ask();
    if (service == SetupService.ollama && job.step == SetupStep.model) {
      ref.read(modelDownloadsProvider.notifier).cancel();
    }
  }

  Future<void> _drain() async {
    if (_draining) return;
    _draining = true;
    try {
      while (true) {
        final next = SetupService.values
            .where((s) => state[s]?.state == SetupJobState.queued)
            .firstOrNull;
        if (next == null) return;
        await _one(next);
      }
    } finally {
      _draining = false;
    }
  }

  void _report(SetupService service, SetupStep step, [double? fraction]) {
    final job = state[service];
    // A bar redrawn a thousand times says nothing more than a hundred.
    if (job?.step == step &&
        ((job?.fraction ?? -1) * 100).floor() ==
            ((fraction ?? -1) * 100).floor()) {
      return;
    }
    _set(
      service,
      SetupJob(
        state: SetupJobState.running,
        step: step,
        fraction: fraction,
        stopping: job?.stopping ?? false,
      ),
    );
  }

  Future<void> _one(SetupService service) async {
    final running = ref.read(systemInstallRunningProvider.notifier);
    if (running.state) {
      _set(service, SetupJob(state: SetupJobState.failed, message: _t.suBusy));
      return;
    }
    running.state = true;
    final cancel = _cancel = SetupCancel();
    _set(service, const SetupJob(state: SetupJobState.running));
    try {
      final machine = ref.read(setupMachineProvider);
      final facts = await ref.refresh(setupFactsProvider.future);
      final plan = setupPlanFor(service, facts);
      if (!plan.possible) {
        throw SetupFailure(setupBlockerText(_t, plan.blocker!, facts.os));
      }
      final presence = await machine.presence(service);
      if (presence == SetupPresence.absent) await _checkDisk(plan);
      // Read before anything is there: an engine that already answers stays
      // the person's choice.
      final silent = !await _engineAnswers();
      final note = await machine.install(
        plan,
        facts: facts,
        report: (step, [fraction]) => _report(service, step, fraction),
        cancel: cancel,
        language: _t.localeName.split('_').first,
      );
      cancel.check();
      if (service == SetupService.ollama) {
        await _starterModel(machine, plan, facts, cancel);
      }
      await _adopt(service, plan, note: note, silent: silent);
      _set(service, SetupJob(state: SetupJobState.done, note: note));
    } on SetupCancelled {
      _set(service, const SetupJob(state: SetupJobState.cancelled));
    } catch (e) {
      _set(service, SetupJob(state: SetupJobState.failed, message: '$e'));
    } finally {
      running.state = false;
      _cancel = null;
      ref
        ..invalidate(setupFactsProvider)
        ..invalidate(setupPresenceProvider)
        ..invalidate(voiceStatusProvider)
        ..invalidate(dockerPresentProvider)
        ..invalidate(backendStatusProvider)
        ..invalidate(llmAvailabilityProvider);
    }
  }

  Future<void> _checkDisk(SetupPlan plan) async {
    int? free;
    try {
      free = await ref
          .read(machineProbeProvider)
          .diskFreeBytes(ref.read(setupMachineProvider).home);
    } catch (_) {
      // Unread: the install says it itself if the disk fills up.
    }
    final no = diskVerdict(missingBytes: plan.bytes, freeBytes: free);
    if (no != null) throw SetupFailure(no);
  }

  Future<bool> _engineAnswers() async {
    try {
      final s = await ref.read(backendStatusProvider.future);
      return s.primary || s.fallback == true;
    } catch (_) {
      return false;
    }
  }

  /// Ollama's first model, through the app's one download at a time.
  Future<void> _starterModel(
    SetupMachine machine,
    SetupPlan plan,
    SetupFacts facts,
    SetupCancel cancel,
  ) async {
    if (await machine.ollamaHasModels()) return;
    _report(SetupService.ollama, SetupStep.model);
    final sub = ref.listen(modelDownloadsProvider, (_, next) {
      final job = next.running;
      final total = job?.totalBytes ?? 0;
      if (job == null || total <= 0) return;
      _report(SetupService.ollama, SetupStep.model, job.doneBytes / total);
    });
    try {
      final end = await ref
          .read(modelDownloadsProvider.notifier)
          .pullOllama(
            plan.model!,
            expectedBytes: starterModel(facts.modelBudget).bytes,
          );
      cancel.check();
      if (end.cancelled) throw const SetupCancelled();
      if (!end.ok) throw SetupFailure(end.reason ?? _t.ojNoReason);
    } finally {
      sub.close();
    }
  }

  /// What the app uses from now on: the new engine only when none answered
  /// before, ComfyUI only when no image engine was chosen.
  Future<void> _adopt(
    SetupService service,
    SetupPlan plan, {
    required SetupNote? note,
    required bool silent,
  }) async {
    final settings = ref.read(extendedSettingsProvider.notifier);
    ExtendedAppSettings now() => ref.read(extendedSettingsProvider);
    switch (service) {
      case SetupService.ollama when silent:
        await settings.setSettings(
          now().copyWith(
            aiBackendPreset: LocalAiBackend.ollama.name,
            ollamaModelName: plan.model,
          ),
        );
      case SetupService.ds4 when silent:
        await settings.setSettings(
          now().copyWith(aiBackendPreset: LocalAiBackend.ds4.name),
        );
        _report(service, SetupStep.start);
        final started = await ref
            .read(engineControllerProvider.notifier)
            .start(LocalAiBackend.ds4);
        if (!started.ok) throw SetupFailure(started.message);
      case SetupService.comfyui
          when now().imageBackend != ExtendedAppSettings.imageBackendComfyui:
        await settings.setSettings(
          now().copyWith(imageBackend: ExtendedAppSettings.imageBackendComfyui),
        );
      case _:
        break;
    }
    ref.invalidate(ollamaReachableProvider);
  }
}

final setupInstallsProvider =
    NotifierProvider<SetupInstalls, Map<SetupService, SetupJob>>(
      SetupInstalls.new,
    );

/// The name a person knows each service by.
String setupServiceName(AppLocalizations t, SetupService s) => switch (s) {
  SetupService.ollama => 'Ollama',
  SetupService.voice => t.suVoiceName,
  SetupService.comfyui => 'ComfyUI',
  SetupService.ds4 => 'DwarfStar (DS4)',
  SetupService.searxng => 'SearXNG',
  SetupService.n8n => 'n8n',
};

/// Why a service can't be installed here.
String setupBlockerText(AppLocalizations t, SetupBlocker b, HostOs os) =>
    switch (b) {
      SetupBlocker.notOnThisSystem => t.suNotHere,
      SetupBlocker.notEnoughMemory => t.suNoMemory,
      SetupBlocker.unsupportedGpu => t.suNoGpu,
      SetupBlocker.needsGpuToolkit => t.suNoToolkit,
      SetupBlocker.needsXcodeTools => t.suNoXcode,
      SetupBlocker.needsNvidiaDocker => t.suNoNvidiaDocker,
      SetupBlocker.needsPackageManager => switch (os) {
        HostOs.macos => t.suNoBrew,
        HostOs.windows => t.suNoWinget,
        _ => t.suNoApt,
      },
    };
