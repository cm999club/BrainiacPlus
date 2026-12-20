import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/run_tone_style.dart';
import '../../../core/widgets/hud_tap_target.dart';
import '../controllers/project_detail_provider.dart';
import '../controllers/run_overlay_providers.dart';
import 'runs_sheet.dart';

/// The editor's word on the open file's runs (F4 spec §5.3): the last run
/// that wrote it, «‹parola› · ‹quando›» («fallita · ieri»), its tone on the
/// glyph and the border, the words white (F4-UX-17). A tap lists the runs
/// that wrote it ([RunsSheet]). Nothing without runs, and nothing until
/// the project's files are read.
class RunHistoryChip extends ConsumerWidget {
  const RunHistoryChip({
    super.key,
    required this.projectPath,
    required this.relativePath,
  });

  /// The dashboard project the file is in.
  final String projectPath;

  /// The file, relative to [projectPath], POSIX.
  final String relativePath;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final source = ref
        .watch(projectSourceGraphProvider(projectPath))
        .valueOrNull;
    final runs = ref.watch(projectRunOverlayProvider(projectPath));
    final file = source?.indexOf(relativePath);
    final stats = file == null ? null : runs?.ofFile(file);
    if (stats == null) return const SizedBox.shrink();
    final now = ref.watch(runClockProvider).valueOrNull ?? DateTime.now();
    final style = RunToneStyle.of(stats.last.tone);
    final name = relativePath.substring(relativePath.lastIndexOf('/') + 1);
    final words =
        '${stats.last.word} · ${formatRunAgo(stats.lastEndedAt, now: now)}';
    void open() => unawaited(
      showRunsSheet(
        context,
        title: 'ESECUZIONI CHE HANNO SCRITTO $name',
        runIds: stats.runIds,
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: Tooltip(
        message: runsTooltip(
          stats.last,
          stats.lastEndedAt,
          runs: stats.runs,
          what: 'questo file',
        ),
        // Senza InkWell (il chip vive anche fuori da un Material), ma con
        // Tab e Invio come col mouse (F4-ADV-UXP-03).
        child: HudTapTarget(
          key: const ValueKey('editor.runs'),
          label: words,
          hint: 'Elenca le esecuzioni che l\'hanno scritto',
          onTap: open,
          child: Container(
            height: 20,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: style.color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: style.color),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(style.icon, size: 11, color: style.color),
                const SizedBox(width: 4),
                Text(
                  words,
                  maxLines: 1,
                  softWrap: false,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
