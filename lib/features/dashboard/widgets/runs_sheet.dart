import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/theme/run_tone_style.dart';
import '../../ai_assistant/knowledge/agent_run_info.dart';
import '../../ai_assistant/knowledge/knowledge_graph_controller.dart';
import '../../ai_assistant/models/run_tone.dart';
import '../../ai_assistant/screens/agent_runs_screen.dart';
import '../controllers/run_overlay_providers.dart';
import 'hud/hud_theme.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// «11/10 18:50»: when a run ended, in local time, as the runs sheet lists
/// it; «—» without a date.
String formatRunDayTime(DateTime? when) {
  if (when == null) return '—';
  final t = when.toLocal();
  return '${_two(t.day)}/${_two(t.month)} ${_two(t.hour)}:${_two(t.minute)}';
}

/// «11/10/2026 18:50», for a tooltip that says it once.
String formatRunMoment(DateTime when) {
  final t = when.toLocal();
  return '${_two(t.day)}/${_two(t.month)}/${t.year} '
      '${_two(t.hour)}:${_two(t.minute)}';
}

String _two(int n) => n.toString().padLeft(2, '0');

/// Opens [RunsSheet] over [context]: the runs of [runIds], the last to end
/// first. [title] says what they wrote («ESECUZIONI CHE HANNO SCRITTO
/// levels.dart»). With [onFocusFile] a run's detail offers «Grafo» on its
/// files, and hands the chosen file's absolute path to it.
Future<void> showRunsSheet(
  BuildContext context, {
  required String title,
  required List<String> runIds,
  void Function(String absolutePath)? onFocusFile,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  backgroundColor: Colors.transparent,
  builder: (context) =>
      RunsSheet(title: title, runIds: runIds, onFocusFile: onFocusFile),
);

/// The runs that wrote a file, a folder or a project (F4 spec §5.1), one
/// row each in the order given (the last to end first): its glyph and
/// one word with its reason (`runToneOf`), what was asked, when it ended
/// and how many files it wrote. A tap opens the run's detail.
class RunsSheet extends ConsumerWidget {
  const RunsSheet({
    super.key,
    required this.title,
    required this.runIds,
    this.onFocusFile,
  });

  final String title;

  /// The runs' task node ids; one no longer in the memory is left out.
  final List<String> runIds;
  final void Function(String absolutePath)? onFocusFile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final graph = ref.watch(knowledgeGraphProvider);
    final touches = ref.watch(runTouchesProvider);
    final runs = [
      for (final id in runIds)
        if (graph.nodeById(id) case final node?) AgentRunInfo.fromNode(node),
    ];
    return Container(
      key: const ValueKey('runsSheet'),
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.6,
      ),
      margin: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xF0101418),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 4, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: HudTheme.accent,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.2,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: context.l10n.commonClose,
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(AppIcons.close, size: 16),
                    color: HudTheme.accent,
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
            ),
            Flexible(
              child: runs.isEmpty
                  ? Padding(
                      padding: EdgeInsets.fromLTRB(16, 8, 16, 20),
                      child: Text(
                        context.l10n.rsNotInMemory,
                        style: TextStyle(color: Colors.white, fontSize: 12),
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                      itemCount: runs.length,
                      itemBuilder: (context, i) => _RunLine(
                        key: ValueKey('runsSheet.run.$i'),
                        run: runs[i],
                        files: touches.ofRun(runs[i].nodeId).length,
                        onTap: () => showRunDetailSheet(
                          context,
                          ref,
                          runs[i].nodeId,
                          onFocusFile: onFocusFile,
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One run of the sheet: «⏻ fallita · errore di comunicazione», what was
/// asked, «11/10 18:50 · 5 file».
class _RunLine extends StatelessWidget {
  const _RunLine({
    super.key,
    required this.run,
    required this.files,
    required this.onTap,
  });

  final AgentRunInfo run;

  /// Files the run wrote (its subtasks', for a team).
  final int files;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tone = runToneOfInfo(run);
    final style = RunToneStyle.of(tone.tone);
    final when =
        '${formatRunDayTime(run.endedAt)} · ${context.l10n.rsFiles(files)}';
    return Semantics(
      button: true,
      label: '${tone.text}, «${run.prompt}», $when',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(style.icon, size: 15, color: style.color),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            tone.text,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          when,
                          style: const TextStyle(
                            color: HudTheme.accent,
                            fontFamily: 'monospace',
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '«${run.prompt}»',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.75),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The tooltip of a run's pill (F4 spec §5.1): how many runs wrote
/// [what] («questo file»), how the last went and when, and what an outside
/// cause means for the file.
String runsTooltip(
  RunToneInfo last,
  DateTime? lastEndedAt, {
  required int runs,
  required String what,
}) {
  final when = lastEndedAt == null ? '' : ', ${formatRunMoment(lastEndedAt)}';
  final head = runs == 1
      ? '1 esecuzione ha scritto $what: ${last.text}$when'
      : '$runs esecuzioni hanno scritto $what; l\'ultima: ${last.text}$when';
  final hint = last.hint;
  return hint == null ? head : '$head · $hint';
}
