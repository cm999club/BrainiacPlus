import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/inference_activity_provider.dart';
import '../../../core/providers/linux_window_lifecycle_provider.dart';
import '../../../core/services/close_reminder.dart';
import '../../../core/services/local_ai_presets.dart';
import '../../../core/services/local_server_control.dart';
import '../../ai_assistant/controllers/ai_chat_controller.dart'
    show activeProjectProvider;
import '../../ai_assistant/controllers/background_agents_provider.dart';
import '../../ai_assistant/controllers/chat_scope.dart';
import '../../ai_assistant/research/research_controller.dart';
import '../services/engine_running_work.dart';
import 'cloud_engine_providers.dart';
import 'extended_settings_provider.dart';
import 'model_downloads_provider.dart';

/// Start/stop for Qwen and Rizzo. Overridable in tests with a fake runner.
final localServerControlProvider = Provider<LocalServerControl>(
  (ref) => LocalServerControl(),
);

/// The work a stop, a restart or a model change of one engine would cut
/// ([runningWorkOn]): its open calls, a chat task and a research under way
/// and the background tasks when they run on it, and on Ollama a pull. A
/// function, called when a button is about to act, so it reads the queue,
/// the meter, the chat, the research, the downloads and the settings as
/// they are then; tests hand it a list per engine.
///
/// A chat task or a research whose project answers through a cloud engine
/// is not work on a local one: its client is the project's
/// (`projectLlmClientProvider`), and the reserve counts only once it
/// answers, with an open call.
final engineRunningWorkProvider =
    Provider<List<RunningWorkItem> Function(LocalAiBackend engine)>(
      (ref) => (engine) {
        bool local(String? project) =>
            ref.read(projectCloudEngineProvider(project)) == null;
        // Not built for the asking: one nobody started runs nothing.
        final research = ref.exists(researchControllerProvider)
            ? ref.read(researchControllerProvider)
            : null;
        return runningWorkOn(
          engine,
          tasks: ref.read(backgroundAgentQueueProvider).tasks,
          openCalls: ref.read(inferenceActivityProvider).value.open,
          settings: ref.read(extendedSettingsProvider),
          l10n: ref.read(appL10nProvider),
          download: ref.read(modelDownloadsProvider).running,
          chatTask:
              ref.read(chatTaskRunningProvider) &&
              local(ref.read(activeProjectProvider)),
          research:
              research != null &&
              research.running &&
              local(research.request?.projectPath),
        );
      },
    );

/// Everything going on now, whatever engine it uses: the list the close
/// dialog shows ([collectRunningWork]), for «Usa questo motore», which
/// changes the engine of all of it. Tests hand it a list.
final allRunningWorkProvider = Provider<List<RunningWorkItem> Function()>(
  (ref) =>
      () => collectRunningWork(ref),
);
