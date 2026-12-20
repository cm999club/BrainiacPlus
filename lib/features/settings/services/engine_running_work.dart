/// Which work runs on one engine (spec 2026-11-21-engine-deck, §5.2): what
/// a stop, a restart or a model change of that engine would cut, and so
/// what its confirmation names. `collectRunningWork` stays the list of
/// everything, for the close dialog and «Usa questo motore»; this filters
/// it per engine.
library;

import 'package:brainiac_plus/core/l10n/l10n.dart';
import '../../../core/services/close_reminder.dart';
import '../../../core/services/cloud/cloud_provider.dart';
import '../../../core/services/engine_url.dart';
import '../../../core/services/inference_call.dart';
import '../../../core/services/inference_scope.dart';
import '../../../core/services/local_ai_presets.dart';
import '../../ai_assistant/models/background_task.dart';
import '../models/extended_settings.dart';
import '../providers/model_downloads_provider.dart'
    show DownloadJob, DownloadKind;

/// The engines that answer at [url]: none for a cloud service; otherwise
/// every preset engine whose address is the same server, and Personalizzato
/// when its saved address is.
///
/// Calls carry the address the chat client asks ([engineBaseUrl]: no
/// `/v1`), and Personalizzato may be saved as `localhost` or with `/v1`:
/// only the keys of [engineUrlKey] are compared.
Set<LocalAiBackend> enginesAtUrl(String url, ExtendedAppSettings settings) {
  if (CloudProviders.forUrl(url) != null) return const {};
  final key = engineUrlKey(url);
  if (key.isEmpty) return const {};
  final out = <LocalAiBackend>{
    for (final (engine, base) in const [
      (LocalAiBackend.ollama, LocalAiPresets.ollamaBaseUrl),
      (LocalAiBackend.ds4, LocalAiPresets.ds4BaseUrl),
      (LocalAiBackend.llamacpp, LocalAiPresets.llamacppBaseUrl),
    ])
      if (engineUrlKey(base) == key) engine,
  };
  final custom = settings.ollamaEndpoint ?? '';
  if (custom.trim().isNotEmpty && engineUrlKey(custom) == key) {
    out.add(LocalAiBackend.custom);
  }
  return out;
}

/// How an open call is named in a confirmation, by its scope.
String _callLabel(ScopeKind? kind, AppLocalizations t) => switch (kind) {
  ScopeKind.chat => t.rwChatReply,
  ScopeKind.task => t.rwChatTask,
  ScopeKind.research => t.rwResearch,
  ScopeKind.background => t.rwBackground,
  ScopeKind.news => t.rwNews,
  null => t.rwModelReply,
};

/// Whether the background tasks run on [engine]. Tasks do not carry their
/// engine: between two calls they use the one in use, or an agent's own.
///
/// - The engine in use, by its preset or by its address (a Personalizzato
///   saved at a preset's address is that server).
/// - An engine an agent's own model resolves to: any active task may hand
///   work to that agent. When in doubt, the rule asks.
/// - Never the reserve: it answers only when the engine in use does not,
///   and then its call is open and counted on its own.
bool _tasksRunOn(LocalAiBackend engine, ExtendedAppSettings s) {
  if (engine == LocalAiPresets.parse(s.aiBackendPreset)) return true;
  if (enginesAtUrl(s.aiTarget.baseUrl, s).contains(engine)) return true;
  for (final agentId in s.agentModelOverrides.keys) {
    final target = LocalAiPresets.resolveForAgent(
      agentId: agentId,
      overrides: s.agentModelOverrides,
      presetId: s.aiBackendPreset,
      customEndpoint: s.ollamaEndpoint,
      ollamaModel: s.ollamaModelName,
      customModelName: s.customModelName,
      fallbackBackendId: s.aiFallbackBackend,
      fallbackModel: s.aiFallbackModel,
      ds4ModelId: s.ds4ModelId,
    );
    if (enginesAtUrl(target.baseUrl, s).contains(engine)) return true;
  }
  return false;
}

/// The work a stop or a restart of [engine] would cut, in this order:
///
/// 1. Every open call at the engine's address, whatever its scope and
///    whether the reserve took it: one item per kind of call. A call keeps
///    its engine when the engine in use changes under it.
/// 2. A chat task ([chatTask]) and a research ([research]) under way, when
///    the tasks run on the engine (see [_tasksRunOn]): in a tool step, or
///    between two notes, they have no open call, and their next one goes
///    where a background task's does. Named as their call is, once: an open
///    call of theirs already says it. The caller passes false for one whose
///    project answers through a cloud engine.
/// 3. The active background tasks, when they run on the engine; then a
///    «Compito in background» call of step 1 is the same work, and goes.
/// 4. On Ollama, a pull of one of its models: stopping or restarting the
///    service cuts it in half, the conflict `OllamaJobs.install` already
///    refuses. Every pull counts, the shop's and the image readers'.
///
/// Being the reserve adds nothing.
List<RunningWorkItem> runningWorkOn(
  LocalAiBackend engine, {
  required List<BackgroundTask> tasks,
  required List<InferenceCallSnapshot> openCalls,
  required ExtendedAppSettings settings,
  DownloadJob? download,
  bool chatTask = false,
  bool research = false,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final calls = <RunningWorkItem>[];
  final labels = <String>{};
  void add(String label) {
    if (labels.add(label)) {
      calls.add(RunningWorkItem(label: label, state: t.rwRunning));
    }
  }

  for (final call in openCalls) {
    if (!enginesAtUrl(call.backendUrl, settings).contains(engine)) continue;
    add(_callLabel(call.scope?.kind, t));
  }
  final tasksHere = _tasksRunOn(engine, settings);
  if (tasksHere && chatTask) add(_callLabel(ScopeKind.task, t));
  if (tasksHere && research) add(_callLabel(ScopeKind.research, t));
  final taskItems = <RunningWorkItem>[
    if (tasksHere)
      for (final task in tasks)
        if (task.isActive)
          RunningWorkItem(
            label: RunningWorkItem.shorten(task.prompt),
            state: task.status == TaskStatus.running ? t.rwRunning : t.rwQueued,
          ),
  ];
  if (taskItems.isNotEmpty) calls.removeWhere((i) => i.label == t.rwBackground);
  return [
    ...calls,
    ...taskItems,
    if (engine == LocalAiBackend.ollama &&
        download != null &&
        download.kind == DownloadKind.ollama)
      RunningWorkItem(label: t.rwDownload(download.label), state: t.rwRunning),
  ];
}
