import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/widgets/brainiac/brainiac_figure.dart';
import '../../../core/widgets/brainiac/brainiac_overlay.dart';
import '../../ai_assistant/controllers/ai_chat_controller.dart';
import '../../ai_assistant/controllers/chat_scope.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../controllers/project_run_controller.dart';

/// Where the person left her on the project page: one spot for every
/// project, as fractions of the page.
const kProjectBrainiacPrefsKey = 'project_brainiac_pos_v1';

/// What Brainiac says and how she stands inside a project.
typedef ProjectVoice = ({
  BrainiacPose pose,
  BrainiacMood mood,
  String line,

  /// The last command went wrong and a click on her asks the agent to fix
  /// it, like «Risolvi l'errore con l'AI» on the console.
  bool canFix,
});

/// The project's state in her words, most urgent first: an agent task at
/// work, a reply on its way, a command running, then how the last command
/// ended, else she is just there.
ProjectVoice projectVoiceOf({
  required AppLocalizations t,
  required String projectName,
  required RunOutcome outcome,
  required bool agentAtWork,
  required bool replying,
  required bool hasOutput,
}) {
  if (agentAtWork) {
    return (
      pose: BrainiacPose.pensiero,
      mood: BrainiacMood.lavoro,
      line: t.jpWorking('', 1),
      canFix: false,
    );
  }
  if (replying) {
    return (
      pose: BrainiacPose.pensiero,
      mood: BrainiacMood.lavoro,
      line: t.chipWaitThinking,
      canFix: false,
    );
  }
  return switch (outcome) {
    RunOutcome.running => (
      pose: BrainiacPose.pensiero,
      mood: BrainiacMood.lavoro,
      line: t.brPrRunning,
      canFix: false,
    ),
    RunOutcome.failed || RunOutcome.unstartable => (
      pose: BrainiacPose.saluto,
      mood: BrainiacMood.allarme,
      line: hasOutput ? t.brPrFailed : t.brPrFailedNoLog,
      canFix: hasOutput,
    ),
    RunOutcome.succeeded => (
      pose: BrainiacPose.divina,
      mood: BrainiacMood.calma,
      line: t.brPrDone,
      canFix: false,
    ),
    RunOutcome.stopped => (
      pose: BrainiacPose.inPiedi,
      mood: BrainiacMood.calma,
      line: t.brPrStopped,
      canFix: false,
    ),
    RunOutcome.none => (
      pose: BrainiacPose.inPiedi,
      mood: BrainiacMood.calma,
      line: t.brPrIdle(projectName),
      canFix: false,
    ),
  };
}

/// Brainiac inside a project: short hair when she waits, long when the
/// work runs (her pose decides, see [brainiacLookOf]), free over the
/// project page, the voice of that project's work. A click on her
/// after a failed command asks the agent to fix it.
class ProjectBrainiac extends ConsumerWidget {
  const ProjectBrainiac({
    super.key,
    required this.projectPath,
    required this.projectName,
    required this.onFix,
  });

  final String projectPath;
  final String projectName;
  final VoidCallback onFix;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final run = ref.watch(projectRunProvider(projectPath));
    final chat = ref.watch(aiChatControllerProvider);
    final busy = ref.watch(chatTaskRunningProvider);
    final powerSave = ref.watch(
      extendedSettingsProvider.select((s) => s.powerSaveEnabled),
    );
    final voice = projectVoiceOf(
      t: context.l10n,
      projectName: projectName,
      outcome: run.outcome,
      agentAtWork: chat.isLoading && chat.activity != null,
      replying: chat.isLoading && chat.activity == null,
      hasOutput: run.output.trim().isNotEmpty,
    );
    final fix = voice.canFix && !busy;
    return BrainiacOverlay(
      prefsKey: kProjectBrainiacPrefsKey,
      figureKey: const ValueKey('project-brainiac'),
      bubbleKey: const ValueKey('project-brainiac-bubble'),
      // Beside the chat she speaks for: in the page's left gutter (the
      // only strip with no controls), feet on the composer's bottom edge,
      // level with the microphone. Without a composer on screen, the same
      // gutter a little higher.
      figureHeight: 116,
      defaultSpot: const Offset(0, 0.8),
      dockable: true,
      pose: voice.pose,
      mood: voice.mood,
      line: voice.line,
      motion: powerSave ? false : null,
      semanticLabel: fix
          ? '${context.l10n.brFigureLabel}. ${context.l10n.pdFixWithAi}'
          : context.l10n.brFigureLabel,
      onTap: fix ? onFix : null,
    );
  }
}
