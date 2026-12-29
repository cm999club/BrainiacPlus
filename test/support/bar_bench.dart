import 'package:brainiac_plus/core/providers/ai_settings_providers.dart';
import 'package:brainiac_plus/core/services/gpu_metrics_service.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/widgets/bar/bar_agents.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/widgets/today_savings_chip.dart'
    show todaySavingsProvider;
import 'package:brainiac_plus/features/automation/controllers/automation_view_providers.dart';
import 'package:brainiac_plus/features/automation/services/automation_run_state.dart';
import 'package:brainiac_plus/features/dashboard/controllers/gpu_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/machine_history_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/last_project.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

class _FixedSettings extends ExtendedSettingsController {
  _FixedSettings(ExtendedAppSettings initial) : super(_NullStorage()) {
    state = initial;
  }
}

/// Everything the Isola and the Binario read, held still: no engine asked,
/// nothing read from the machine, no database.
List<Override> barOverrides({
  String preset = 'llamacpp',
  String? model,
  ({bool primary, bool? fallback}) probe = (primary: true, fallback: null),
  List<String> installed = const [],
  SystemMetrics? metrics,
  GpuMetrics? gpu,
  AutomationsSummary automations = const AutomationsSummary(
    active: 0,
    nextRun: null,
    needsFix: 0,
  ),
  DateTime? now,
  BarAgents agents = (waiting: 0, working: 0),
  BarQuestion? question,
  List<WorkspaceProject> projects = const [],
}) => [
  extendedSettingsProvider.overrideWith(
    (ref) => _FixedSettings(
      ExtendedAppSettings(aiBackendPreset: preset, ollamaModelName: model),
    ),
  ),
  backendStatusProvider.overrideWith((ref) async => probe),
  ollamaAvailableModelsProvider.overrideWith(
    (ref, url) async => [
      for (final name in installed)
        OllamaModel(name: name, modifiedAt: DateTime(2026, 10, 1)),
    ],
  ),
  systemMetricsProvider.overrideWith(
    (ref) => SystemMetricsNotifier.withoutPolling(
      metrics ?? SystemMetrics.initial(),
    ),
  ),
  gpuMetricsProvider.overrideWith(
    (ref) => GpuMetricsNotifier.withoutPolling(
      GpuMetricsService(drmRoot: '/nonexistent-drm'),
      initial: gpu,
    ),
  ),
  machineHistoryProvider.overrideWith((ref) => MachineHistoryNotifier()),
  automationsSummaryProvider.overrideWithValue(automations),
  automationClockProvider.overrideWith(
    (ref) => AutomationClock(
      now: () => now ?? DateTime(2026, 11, 3, 7),
      ticking: false,
    ),
  ),
  todaySavingsProvider.overrideWithValue((
    amount: null,
    alert: false,
    month: 0,
  )),
  barAgentsProvider.overrideWithValue(agents),
  barQuestionProvider.overrideWithValue(question),
  workspaceProjectsProvider.overrideWith((ref) async => projects),
  lastProjectProvider.overrideWithValue(null),
];

/// The machine half busy, for the numbers of the Binario.
SystemMetrics barMetrics({
  double cpu = 37,
  double memory = 92,
  double disk = 63,
}) => SystemMetrics(
  cpuUsage: cpu,
  memoryUsage: memory,
  diskUsage: disk,
  totalMemoryMB: 1000,
  usedMemoryMB: 920,
  freeMemoryMB: 80,
  totalDiskGB: 0,
  usedDiskGB: 0,
  freeDiskGB: 0,
  lastUpdate: DateTime(2026),
);
