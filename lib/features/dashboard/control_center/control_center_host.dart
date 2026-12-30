import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/app_language.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/providers/inference_activity_provider.dart';
import '../../../core/providers/linux_window_lifecycle_provider.dart';
import '../../../core/services/close_reminder.dart';
import '../../../core/services/gpu_metrics_service.dart';
import '../../../core/services/local_ai_presets.dart';
import '../../../core/services/notification_service.dart' show navigatorKey;
import '../../../routes/app_routes.dart';
import '../../ai_assistant/controllers/background_agents_provider.dart';
import '../../ai_assistant/models/background_task.dart';
import '../../connections/gateway/gateway_providers.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../../settings/providers/loaded_model_provider.dart';
import '../../settings/providers/llm_client_provider.dart'
    show backendStatusProvider;
import '../../settings/providers/model_namer_provider.dart';
import '../../settings/widgets/ai/model_params/model_params_text.dart'
    show engineShortName;
import '../controllers/gpu_metrics_provider.dart';
import '../controllers/machine_history_provider.dart';
import '../controllers/system_metrics_provider.dart';
import '../controllers/window_bus_provider.dart';
import '../machine/machine_format.dart';
import '../machine/machine_part.dart';
import '../widgets/machine/machine_preview.dart';
import '../../companion/companion_host.dart'
    show
        companionAnswer,
        companionVerdict,
        companionHostedProvider,
        companionNewChat,
        companionOpenChat,
        companionOpenNotice,
        companionSay,
        companionShowApp,
        companionStop,
        companionTalk;
import '../../companion/core_providers.dart';
import '../../settings/providers/ambient_ear_toggle.dart';
import '../providers/project_creation_controller.dart'
    show newProjectWizardOpenProvider;
import '../widgets/new_project/new_project_wizard.dart';
import 'control_center_status.dart';
import 'control_center_wire.dart';

/// The app's end of the control center (see [ControlCenterWire]): while
/// the window is open it sends a [ControlPulse] every second, and it does
/// what the panel asks. It also keeps the tray menu's words and live lines
/// current — the menu is drawn by the shell and can hold nothing else.
///
/// Nothing is sent while the window is closed, and a tray line is sent
/// only when it changes: an app hidden in the tray must cost nothing for a
/// panel nobody is looking at.
class ControlCenterHost {
  ControlCenterHost({
    required ControlPulse Function() readPulse,
    required Map<String, Object?> Function() readTray,
    required void Function(String name, Map<Object?, Object?> args) onAction,
    Map<String, Object?> Function()? readStatus,
    void Function(bool hosted)? onHost,
    MethodChannel? channel,
    this.pulseEvery = const Duration(seconds: 1),
    this.trayEvery = const Duration(seconds: 5),
    this.statusEvery = const Duration(seconds: 2),
  }) : _readPulse = readPulse,
       _readStatus = readStatus,
       _readTray = readTray,
       _onAction = onAction,
       _onHost = onHost,
       _channel = channel ?? const MethodChannel(ControlCenterWire.channel);

  final ControlPulse Function() _readPulse;
  final Map<String, Object?> Function() _readTray;
  final void Function(String name, Map<Object?, Object?> args) _onAction;
  final Map<String, Object?> Function()? _readStatus;
  final void Function(bool hosted)? _onHost;
  final MethodChannel _channel;
  final Duration pulseEvery;
  final Duration trayEvery;
  final Duration statusEvery;

  Timer? _pulseTimer;
  Timer? _trayTimer;
  Timer? _statusTimer;
  String? _lastTray;
  String? _lastStatus;

  /// The runner does not answer this channel (an older bundle, another
  /// platform): nothing more is sent.
  bool _deaf = false;

  bool get open => _pulseTimer != null;

  /// The desktop's shell draws a panel of its own (the GNOME extension):
  /// it gets the status while it is there.
  bool get hosted => _hosted;
  bool _hosted = false;

  /// [tray]: only Linux has a tray menu and a control center to feed; on
  /// macOS and Windows the channel carries the Core's window alone.
  void start({bool tray = true}) {
    _channel.setMethodCallHandler(_handle);
    if (tray) {
      sendTray();
      _trayTimer = Timer.periodic(trayEvery, (_) => sendTray());
    }
    // The extension may have been there before this engine: ask.
    _send(ControlCenterWire.panelReady, null);
  }

  void dispose() {
    _channel.setMethodCallHandler(null);
    _pulseTimer?.cancel();
    _pulseTimer = null;
    _trayTimer?.cancel();
    _trayTimer = null;
    _statusTimer?.cancel();
    _statusTimer = null;
  }

  Future<void> _handle(MethodCall call) async {
    switch (call.method) {
      case ControlCenterWire.opened:
        _pulseTimer?.cancel();
        _pulseTimer = Timer.periodic(pulseEvery, (_) => sendPulse());
        sendPulse();
      case ControlCenterWire.closed:
        _pulseTimer?.cancel();
        _pulseTimer = null;
      case ControlCenterWire.action:
        _act(call.arguments);
      case ControlCenterWire.panelHost:
        _hosted = call.arguments == true;
        _statusTimer?.cancel();
        _statusTimer = null;
        _lastStatus = null;
        if (_hosted && _readStatus != null) {
          _statusTimer = Timer.periodic(statusEvery, (_) => sendStatus());
          sendStatus();
        }
        // The Core on the screen lives in the same extension.
        _onHost?.call(_hosted);
      case ControlCenterWire.panelAction:
        // From the shell, as JSON text: it crosses D-Bus, not a codec.
        final text = call.arguments;
        if (text is! String || text.length > 16 * 1024) return;
        try {
          _act(jsonDecode(text));
        } on FormatException {
          return;
        }
    }
  }

  void _act(Object? args) {
    if (args is! Map) return;
    final name = args['name'];
    if (name is String && name.isNotEmpty) _onAction(name, args);
  }

  /// The status for the shell's panel, when it differs from the last sent.
  void sendStatus() {
    final String encoded;
    try {
      encoded = jsonEncode(_readStatus!());
    } catch (_) {
      return;
    }
    if (encoded == _lastStatus) return;
    _lastStatus = encoded;
    _send(ControlCenterWire.status, encoded);
  }

  void sendPulse() => _send(ControlCenterWire.pulse, _readPulse().toJson());

  /// The tray's words and lines, when they differ from the last sent.
  void sendTray() {
    final Map<String, Object?> tray;
    try {
      tray = _readTray();
    } catch (_) {
      return;
    }
    final encoded = jsonEncode(tray);
    if (encoded == _lastTray) return;
    _lastTray = encoded;
    _send(ControlCenterWire.tray, tray);
  }

  void _send(String method, Object? arguments) {
    if (_deaf) return;
    _channel.invokeMethod<void>(method, arguments).catchError((Object e) {
      if (e is MissingPluginException) _deaf = true;
    });
  }
}

/// The pages the panel may open in the app: the machine's four and the
/// runs. A route name crosses two engines, so it is checked against a list
/// instead of pushed as it comes.
const controlCenterRoutes = {...detachedOpenableRoutes, AppRoutes.agentRuns};

/// How long a finished task stays in the panel, and how many of them.
const kControlRecentWindow = Duration(minutes: 30);
const kControlRecentMax = 3;

/// The queue as the panel shows it: what is open (it runs, waits its turn
/// or waits for you), then the last few that ended in the last half hour.
List<ControlTask> controlTasksOf(
  List<BackgroundTask> tasks, {
  required DateTime now,
}) {
  ControlTask of(BackgroundTask t) {
    String? running;
    for (final s in t.teamSubtasks ?? const <TeamSubtaskState>[]) {
      if (s.status == TeamSubtaskStatus.running) running = s.title;
    }
    return ControlTask(
      id: t.id,
      title: RunningWorkItem.shorten(t.prompt),
      projectPath: t.projectPath,
      status: t.status.name,
      steps: t.stepCount,
      detail: t.autopilotLine ?? running,
      startedAt: t.startedAt,
      finishedAt: t.finishedAt,
    );
  }

  int rank(BackgroundTask t) => switch (t.status) {
    TaskStatus.needsInput => 0,
    TaskStatus.running => 1,
    _ => 2,
  };

  final open = [
    for (final t in tasks)
      if (t.isActive || t.status == TaskStatus.needsInput) t,
  ]..sort((a, b) => rank(a).compareTo(rank(b)));
  final recent = [
    for (final t in tasks)
      if ((t.status == TaskStatus.completed || t.status == TaskStatus.failed) &&
          t.finishedAt != null &&
          now.difference(t.finishedAt!) <= kControlRecentWindow)
        t,
  ]..sort((a, b) => b.finishedAt!.compareTo(a.finishedAt!));
  return [
    for (final t in open) of(t),
    for (final t in recent.take(kControlRecentMax)) of(t),
  ];
}

/// The machine's parts as the app reads them now, with its own history:
/// the panel draws the same numbers and traces as the top bar.
List<ControlVital> controlVitalsOf(
  SystemMetrics metrics,
  MachineHistory history,
  GpuMetrics? gpu,
  AppLocalizations l10n,
) {
  String gb(int bytes) => itBytesFromMB(bytes / (1024 * 1024));
  final memory = gpu?.workingMemory;
  final shared = gpu?.sharedMemory;
  final gpuMemory = gpu == null || memory == null
      ? null
      : switch (gpu.memoryKind) {
          GpuMemoryKind.dedicated => [
            'VRAM ${gb(memory.used)} / ${gb(memory.total)}',
            if (shared != null)
              l10n.machineGpuSharedNote(gb(shared.used), gb(shared.total)),
          ].join(' · '),
          GpuMemoryKind.integrated => l10n.machineGpuSharedNote(
            gb(memory.used),
            gb(memory.total),
          ),
          GpuMemoryKind.unified => l10n.machineGpuUnifiedNote(
            gb(memory.used),
            gb(memory.total),
          ),
        };
  ControlPool pool(
    String label,
    ({int used, int total}) m, {
    bool slow = false,
  }) => ControlPool(
    label: label,
    percent: m.total == 0 ? 0 : m.used / m.total * 100,
    slow: slow,
    usedOf: '${gb(m.used)} / ${gb(m.total)}',
  );
  final pools =
      gpu != null &&
          memory != null &&
          shared != null &&
          gpu.memoryKind == GpuMemoryKind.dedicated
      ? [pool('VRAM', memory), pool(l10n.ccPoolBorrowed, shared, slow: true)]
      : const <ControlPool>[];
  String? note(MachinePart part, List<String> facts) => switch (part) {
    MachinePart.cpu =>
      metrics.cpuTempC == null ? null : '${metrics.cpuTempC!.round()} °C',
    MachinePart.memory =>
      metrics.hasReading
          ? '${itBytesFromMB(metrics.usedMemoryMB)} / '
                '${itBytesFromMB(metrics.totalMemoryMB)}'
          : null,
    MachinePart.gpu =>
      gpuMemory ??
          (gpu?.temperatureC == null
              ? null
              : '${gpu!.temperatureC!.round()} °C'),
    MachinePart.disk => facts.isEmpty ? null : facts.first,
  };

  return [
    for (final part in MachinePart.values)
      () {
        final r = readPart(part, metrics, history, gpu, l10n: l10n);
        return ControlVital(
          part: part.name,
          percent: r.percent,
          fills: r.fills,
          series: r.series,
          facts: r.facts,
          note: note(part, r.facts),
          pools: part == MachinePart.gpu ? pools : const [],
        );
      }(),
  ];
}

/// The tray menu's words and live lines: the three numbers of the machine,
/// what the agents are doing, the engine in use.
Map<String, Object?> controlTrayOf(ControlPulse pulse, AppLocalizations l10n) {
  String? percent(String label, String part) {
    final p = pulse.vital(part)?.percent;
    return p == null ? null : '$label ${p.round()} %';
  }

  final machine = [
    ?percent('CPU', 'cpu'),
    ?percent('RAM', 'memory'),
    ?percent('GPU', 'gpu'),
  ].join(' · ');
  final running = pulse.tasks.where((t) => t.running).length;
  final queued = pulse.tasks.where((t) => t.queued).length;
  final waiting = pulse.tasks.where((t) => t.needsInput).length;
  final agents = [
    if (running > 0) l10n.ccTrayRunning(running),
    if (queued > 0) l10n.ccTrayQueued(queued),
    if (waiting > 0) l10n.ccTrayNeedsYou(waiting),
  ];
  final engine = [
    pulse.engine,
    pulse.model,
  ].where((s) => s.isNotEmpty).join(' · ');
  return {
    'open': l10n.ccTitle,
    'show': l10n.ccTrayShow,
    'quit': l10n.ccQuit,
    'lines': [
      machine,
      agents.isEmpty ? l10n.ccNoWork : agents.join(' · '),
      engine,
    ],
  };
}

/// Everything the panel shows, read from the app's state now.
ControlPulse buildControlPulse(Ref ref, {DateTime? now}) {
  final l10n = ref.read(appL10nProvider);
  final settings = ref.read(extendedSettingsProvider);
  final activity = ref.read(inferenceActivityProvider).value;
  final live = activity.current;
  return ControlPulse(
    language: ref.read(appLanguageProvider).code,
    engine: engineShortName(
      LocalAiPresets.parse(settings.aiBackendPreset),
      l10n,
    ),
    model: live != null
        ? ref.read(modelNamerProvider)(live.backendUrl, live.model)
        : engineModelName(
                settings,
                qwen: ref.read(loadedQwenModelProvider),
                up:
                    ref.read(backendStatusProvider).valueOrNull?.primary ??
                    false,
              ) ??
              '',
    speed: live?.tokensPerSecond,
    vitals: controlVitalsOf(
      ref.read(systemMetricsProvider),
      ref.read(machineHistoryProvider),
      ref.read(gpuMetricsProvider),
      l10n,
    ),
    tasks: controlTasksOf(
      ref.read(backgroundAgentQueueProvider).tasks,
      now: now ?? DateTime.now(),
    ),
    work: [
      for (final w in [...collectScopeWork(ref), ...collectEngineActions(ref)])
        ControlWork(label: w.label, state: w.state),
    ],
    phones: collectLinkedPhones(ref),
    clients: collectConnectedGatewayClients(ref),
  );
}

/// Does what the panel asked. Every name is one of [ControlAction]; an
/// unknown one does nothing.
void runControlAction(Ref ref, String name, Map<Object?, Object?> args) {
  String? text(String key) {
    final v = args[key];
    return v is String && v.isNotEmpty ? v : null;
  }

  switch (name) {
    case ControlAction.cancelTask:
      final id = text('id');
      if (id != null) {
        ref.read(backgroundAgentQueueProvider.notifier).cancel(id);
      }
    case ControlAction.openRoute:
      final route = text('route');
      if (route != null && controlCenterRoutes.contains(route)) {
        navigatorKey.currentState?.pushNamed(route);
      }
    case ControlAction.openProject:
      final path = text('path');
      if (path != null) {
        ref.read(projectOpenRequestProvider.notifier).state = path;
      }
    case ControlAction.quit:
      ref.read(linuxWindowLifecycleServiceProvider).quitFromControlCenter();
    case ControlAction.coreTalk:
      unawaited(companionTalk(ref));
    case ControlAction.coreStop:
      unawaited(companionStop(ref));
    case ControlAction.coreOpenChat:
      companionOpenChat(ref);
    case ControlAction.coreHello:
      ref.read(coreAliveProvider.notifier).state = true;
    case ControlAction.coreSay:
      final words = text('text');
      if (words != null) unawaited(companionSay(ref, words));
    case ControlAction.coreEar:
      setAmbientEar(ref.read, on: args['on'] == true);
    case ControlAction.coreRead:
      final id = text('id');
      ref
          .read(coreSeenProvider.notifier)
          .read(
            id != null
                ? [id]
                : [
                    for (final n in ref.read(coreNoticesProvider))
                      if (!n.waits) n.id,
                  ],
          );
    case ControlAction.coreOpenNotice:
      final id = text('id');
      if (id != null) companionOpenNotice(ref, id);
    case ControlAction.coreAnswer:
      final request = text('request');
      final option = text('option');
      if (request != null && option != null) {
        companionAnswer(ref, request, option);
      }
    case ControlAction.coreVerdict:
      unawaited(companionVerdict(ref, args));
    case ControlAction.coreNewProject:
      companionShowApp();
      final context = navigatorKey.currentContext;
      if (context != null && !ref.read(newProjectWizardOpenProvider)) {
        unawaited(NewProjectWizard.show(context));
      }
    case ControlAction.coreNewChat:
      unawaited(companionNewChat(ref));
    case ControlAction.corePlaced:
      unawaited(ref.read(corePlaceProvider.notifier).save(args));
  }
}

final controlCenterHostProvider = Provider<ControlCenterHost>((ref) {
  final host = ControlCenterHost(
    readPulse: () => buildControlPulse(ref),
    readTray: () =>
        controlTrayOf(buildControlPulse(ref), ref.read(appL10nProvider)),
    onAction: (name, args) => runControlAction(ref, name, args),
    readStatus: coreHasOwnWindow
        ? null
        : () => controlStatusOf(
            buildControlPulse(ref),
            ref.read(appL10nProvider),
          ),
    onHost: (hosted) {
      if (hosted) {
        ref.read(companionHostedProvider.notifier).state++;
      } else {
        // The extension left: the app's own Core comes back.
        ref.read(coreAliveProvider.notifier).state = false;
      }
    },
  );
  ref.onDispose(host.dispose);
  return host;
});

/// Eager-init, kept alive by the shell (DashboardScreen) like
/// linuxWindowLifecycleStartProvider. The tray and its window exist only on
/// Linux; macOS and Windows have the Core's window on the same channel; never in a test, where its timers would outlive the
/// widget that mounted the shell.
final controlCenterStartProvider = Provider<void>((ref) {
  if (Platform.environment['FLUTTER_TEST'] == 'true') return;
  if (coreHasOwnWindow) {
    ref.read(controlCenterHostProvider).start(tray: false);
    return;
  }
  if (!Platform.isLinux) return;
  // The machine's history is the panel's traces: kept running even while
  // no page of the app is drawing it.
  ref.listen(machineHistoryProvider, (_, _) {});
  ref.listen(gpuMetricsProvider, (_, _) {});
  ref.read(controlCenterHostProvider).start();
});
