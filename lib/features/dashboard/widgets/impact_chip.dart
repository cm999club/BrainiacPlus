import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/graph/blast_radius.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/hud_tap_target.dart';
import '../../ai_assistant/knowledge/agent_run_info.dart';
import '../../ai_assistant/knowledge/knowledge_graph.dart';
import '../../ai_assistant/knowledge/knowledge_graph_controller.dart';
import '../../ai_assistant/knowledge/run_touches.dart';
import '../controllers/run_overlay_providers.dart';
import 'hud/hud_theme.dart';

/// The editor's word on who uses the open file (F4 spec §5.3, D4, D5):
/// «usato da N», the files that import it, neutral. «· impatto alto», in
/// amber and never red, only where it is worth a pause: at least
/// [BlastIndex.highFrom] files depend on it within two imports, and the
/// file is being touched, dirty in the editor or written or proposed by
/// the last run on the project. A caution of the interface only: it gates
/// nothing. The tooltip says the rest; a tap shows them ([onOpen]: the
/// code graph on the file, with «Impatto»).
///
/// Nothing for a file outside the Dart or outside the project's sources,
/// and nothing until they are read (no «usato da 0» that is not true).
/// The numbers follow a save: the sources are read again after a pause.
class ImpactChip extends ConsumerWidget {
  const ImpactChip({
    super.key,
    required this.projectPath,
    required this.relativePath,
    required this.dirty,
    this.onOpen,
  });

  /// The dashboard project the file is in.
  final String projectPath;

  /// The file, relative to [projectPath], POSIX.
  final String relativePath;

  /// Whether the editor holds changes not saved yet.
  final bool dirty;

  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final blast = ref.watch(blastIndexProvider(projectPath));
    if (blast == null || !blast.available || !relativePath.endsWith('.dart')) {
      return const SizedBox.shrink();
    }
    final file = blast.source.indexOf(relativePath);
    if (file == null) return const SizedBox.shrink();
    final radius = blast.radiusOf(file);
    // La memoria si guarda solo quando può cambiare qualcosa.
    final high =
        radius.high &&
        (dirty ||
            lastRunFiles(
              ref.watch(knowledgeGraphProvider),
              ref.watch(runTouchesProvider),
              blast.source.root,
            ).contains(p.posix.join(blast.source.root, relativePath)));
    final colour = high ? HudTheme.amber : Colors.white.withValues(alpha: 0.45);
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: Tooltip(
        message: impactTooltip(radius, l10n: context.l10n),
        // Senza InkWell (il chip vive anche fuori da un Material), ma con
        // Tab e Invio come col mouse (F4-ADV-UXP-03).
        child: HudTapTarget(
          key: const ValueKey('editor.impact'),
          label: high
              ? '${context.l10n.imUsedBy(radius.direct)}, '
                    '${context.l10n.imHigh}'
              : context.l10n.imUsedBy(radius.direct),
          hint: context.l10n.imShowDependents,
          onTap: onOpen,
          child: Container(
            height: 20,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: high
                  ? HudTheme.amber.withValues(alpha: 0.12)
                  : HudTheme.panel.withValues(alpha: 0.9),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: colour),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  AppIcons.radar,
                  size: 11,
                  color: high ? HudTheme.amber : Colors.white,
                ),
                const SizedBox(width: 4),
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: context.l10n.imUsedBy(radius.direct),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (high)
                        TextSpan(
                          text: ' · ${context.l10n.imHigh}',
                          style: const TextStyle(
                            color: HudTheme.amber,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                    ],
                  ),
                  maxLines: 1,
                  softWrap: false,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// «12 file lo importano · almeno 45 ne dipendono (diretti o tramite un
/// altro) · 6 test · in un ciclo d'import di 50 file»: what [radius] says,
/// always as a minimum.
String impactTooltip(BlastRadius radius, {AppLocalizations? l10n}) {
  final t = l10n ?? italianL10n;
  return [
    t.imImporters(radius.direct),
    t.imWithinTwo(radius.withinTwo),
    if (radius.testsWithinTwo > 0) t.imTests(radius.testsWithinTwo),
    if (radius.cycleSize > 1) t.imCycle(radius.cycleSize),
  ].join(' · ');
}

/// The files the last run on the project at [projectRoot] wrote or
/// proposed, as absolute paths (F4 spec §5.3): «the last» is the run that
/// ended last (D16), among those whose root or project is the project or
/// inside it; never a team's parent, whose subtasks are the runs (D15).
Set<String> lastRunFiles(
  KnowledgeGraph graph,
  RunTouches touches,
  String projectRoot,
) {
  final root = p.posix.normalize(projectRoot);
  bool here(String? path) =>
      path != null &&
      path.isNotEmpty &&
      (p.posix.normalize(path) == root || p.posix.isWithin(root, path));
  AgentRunInfo? last;
  for (final node in graph.nodesOfType(NodeType.task)) {
    final run = AgentRunInfo.fromNode(node);
    if (run.isContainer || !(here(run.root) || here(run.project))) continue;
    if (last == null || _endsAfter(run, last)) last = run;
  }
  if (last == null) return const {};
  return {
    for (final t in [
      ...touches.ofRun(last.nodeId),
      ...touches.proposedOf(last.nodeId),
    ])
      ?t.absolutePath,
  };
}

/// Whether [a] ended after [b]; a run without a date before any dated one,
/// a tie to the larger id.
bool _endsAfter(AgentRunInfo a, AgentRunInfo b) {
  final ea = a.endedAt;
  final eb = b.endedAt;
  if (ea != eb) {
    if (ea == null) return false;
    if (eb == null) return true;
    final c = ea.compareTo(eb);
    if (c != 0) return c > 0;
  }
  return a.nodeId.compareTo(b.nodeId) > 0;
}
