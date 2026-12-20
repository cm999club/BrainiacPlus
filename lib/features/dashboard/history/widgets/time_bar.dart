import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/git_history/history_log.dart';
import '../../../../core/git_history/history_reader.dart';
import '../../../../core/theme/app_icons.dart';
import '../../widgets/hud/hud_theme.dart';
import '../history_providers.dart';
import 'history_style.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The first-parent chain from [fromSha] (or HEAD, or the newest commit)
/// among the loaded [commits], newest first.
List<HistoryCommit> firstParentChain(
  List<HistoryCommit> commits, {
  String? fromSha,
}) {
  if (commits.isEmpty) return const [];
  final bySha = {for (final c in commits) c.sha: c};
  var c =
      (fromSha == null ? null : bySha[fromSha]) ??
      commits.where((c) => c.isHead).firstOrNull ??
      commits.first;
  final out = <HistoryCommit>[c];
  while (c.parents.isNotEmpty) {
    final next = bySha[c.parents.first];
    if (next == null) break;
    out.add(next);
    c = next;
  }
  return out;
}

/// ◀ ▶ through the versions of the current branch: one step is one
/// commit; «sei qui» where the files are now, «adesso (non salvato)» when
/// there are unsaved changes.
class TimeBar extends ConsumerWidget {
  const TimeBar({super.key, required this.projectPath, this.maxPoints = 12});

  final String projectPath;
  final int maxPoints;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = ref.watch(historyPageProvider(projectPath));
    final trial = ref.watch(timeTravelStateProvider(projectPath));
    final dirty =
        (ref.watch(workingChangesProvider(projectPath)).valueOrNull ?? const [])
            .isNotEmpty;
    final selection = ref.watch(historySelectionProvider(projectPath));
    final chain = firstParentChain(page.commits, fromSha: trial?.headSha);
    if (chain.isEmpty) return const SizedBox.shrink();

    final here = trial?.trialSha ?? chain.first.sha;
    final index = selection == kWorkingTree
        ? -1
        : chain.indexWhere((c) => c.sha == selection);
    void select(String sha) =>
        ref.read(historySelectionProvider(projectPath).notifier).state = sha;

    final canBack = index + 1 < chain.length;
    final canForward = index > 0 || (index == 0 && dirty);
    void back() => select(chain[index < 0 ? 0 : index + 1].sha);
    void forward() =>
        index > 0 ? select(chain[index - 1].sha) : select(kWorkingTree);

    final shown = chain.take(maxPoints).toList().reversed.toList();
    final now = DateTime.now();
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
      decoration: BoxDecoration(
        color: kSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: kLine),
      ),
      child: Column(
        children: [
          Row(
            children: [
              _Arrow(
                key: const ValueKey('hist.timebar.prev'),
                icon: AppIcons.chevronLeft,
                tooltip: context.l10n.historyPrevVersion,
                onPressed: canBack ? back : null,
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) {
                    final points = shown.length + (dirty ? 1 : 0);
                    final step = points <= 1
                        ? 0.0
                        : (box.maxWidth - 24) / (points - 1);
                    final hereAt = shown.indexWhere((c) => c.sha == here);
                    Widget label(double x, String text, Color color) =>
                        Positioned(
                          top: 26,
                          left: (x - 60).clamp(0.0, box.maxWidth - 120),
                          width: 120,
                          child: Text(
                            text,
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: color, fontSize: 11),
                          ),
                        );
                    // Most important first; a label too close to one already
                    // placed is left out (the card is narrow).
                    final wanted = <(double, String, Color)>[
                      if (hereAt >= 0)
                        (
                          12 + step * hereAt,
                          trial == null
                              ? context.l10n.historyHere
                              : context.l10n.historyOnTrial,
                          HudTheme.accent,
                        ),
                      if (dirty)
                        (
                          12 + step * shown.length,
                          context.l10n.historyNowUnsaved,
                          kTextDim,
                        ),
                      (12, ago(shown.first.when, now, context.l10n), kTextDim),
                    ];
                    final placed = <double>[];
                    final labels = <Widget>[];
                    for (final (x, text, color) in wanted) {
                      if (placed.any((p) => (p - x).abs() < 120)) continue;
                      placed.add(x);
                      labels.add(label(x, text, color));
                    }
                    return SizedBox(
                      height: 42,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned(
                            left: 12,
                            right: 12,
                            top: 8,
                            child: Container(height: 2, color: kLine),
                          ),
                          ...labels,
                          for (var i = 0; i < shown.length; i++)
                            Positioned(
                              left: 12 + step * i - 9,
                              top: 0,
                              child: _Dot(
                                commit: shown[i],
                                selected: shown[i].sha == selection,
                                here: shown[i].sha == here,
                                onTap: () => select(shown[i].sha),
                              ),
                            ),
                          if (dirty)
                            Positioned(
                              left: 12 + step * shown.length - 9,
                              top: 0,
                              child: Tooltip(
                                message: context.l10n.historyNowUnsavedTooltip,
                                child: InkWell(
                                  onTap: () => select(kWorkingTree),
                                  customBorder: const CircleBorder(),
                                  child: Container(
                                    width: 18,
                                    height: 18,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: selection == kWorkingTree
                                            ? HudTheme.accent
                                            : Colors.white70,
                                        width: 2,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              _Arrow(
                key: const ValueKey('hist.timebar.next'),
                icon: AppIcons.chevronRight,
                tooltip: context.l10n.historyNextVersion,
                onPressed: canForward ? forward : null,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Arrow extends StatelessWidget {
  const _Arrow({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    onPressed: onPressed,
    tooltip: tooltip,
    icon: Icon(icon),
    color: Colors.white,
    style: IconButton.styleFrom(
      side: BorderSide(color: kLine),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    ),
  );
}

class _Dot extends StatelessWidget {
  const _Dot({
    required this.commit,
    required this.selected,
    required this.here,
    required this.onTap,
  });
  final HistoryCommit commit;
  final bool selected;
  final bool here;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected
        ? HudTheme.accent
        : here
        ? HudTheme.ok
        : HudTheme.violetSoft;
    return Tooltip(
      message: commit.subject,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: 18,
          height: 18,
          child: Center(
            child: Container(
              width: selected ? 16 : 11,
              height: selected ? 16 : 11,
              decoration: BoxDecoration(shape: BoxShape.circle, color: color),
            ),
          ),
        ),
      ),
    );
  }
}
