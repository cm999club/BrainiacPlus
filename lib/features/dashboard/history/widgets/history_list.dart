import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/git_history/history_log.dart';
import '../../../../core/git_history/history_reader.dart';
import '../../../../core/git_history/lanes.dart';
import '../../widgets/hud/hud_theme.dart';
import '../history_providers.dart';
import 'history_style.dart';
import 'lane_painter.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The commits of a project grouped by day, with the branch graph, the
/// unsaved changes on top and «Carica altri» at the bottom.
class HistoryList extends ConsumerWidget {
  const HistoryList({super.key, required this.projectPath, this.onSave});

  final String projectPath;

  /// «Salva…» on the unsaved changes row.
  final VoidCallback? onSave;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = ref.watch(historyPageProvider(projectPath));
    final filter = ref.watch(historyFilterProvider(projectPath));
    final selected = ref.watch(historySelectionProvider(projectPath));
    final changes =
        ref.watch(workingChangesProvider(projectPath)).valueOrNull ?? const [];
    final myEmail = ref.watch(myEmailProvider(projectPath)).valueOrNull ?? '';
    final query = filter.query.trim();
    final hits = query.length < 2
        ? const <String>{}
        : ref
                  .watch(historyFileHitsProvider((projectPath, query)))
                  .valueOrNull ??
              const <String>{};
    final filtering = query.isNotEmpty || filter.filter != AuthorFilter.all;
    final now = DateTime.now();

    final items = <Widget>[
      if (changes.isNotEmpty)
        _UnsavedRow(
          changes: changes,
          selected: selected == kWorkingTree,
          onTap: () =>
              ref.read(historySelectionProvider(projectPath).notifier).state =
                  kWorkingTree,
          onSave: onSave,
        ),
    ];
    DayBucket? lastBucket;
    for (var i = 0; i < page.commits.length; i++) {
      final c = page.commits[i];
      if (!commitMatches(
        c,
        filter: filter.filter,
        query: query,
        myEmail: myEmail,
        fileHits: hits,
      )) {
        continue;
      }
      final bucket = dayBucket(c.when, now);
      if (bucket != lastBucket) {
        items.add(
          _DayHeader(
            context.l10n
                .historyDayBucket(bucket.name, bucket.label)
                .toUpperCase(),
          ),
        );
        lastBucket = bucket;
      }
      items.add(
        _CommitRow(
          commit: c,
          lane: filtering || i >= page.lanes.length ? null : page.lanes[i],
          above: filtering || i == 0 || i > page.lanes.length
              ? null
              : page.lanes[i - 1],
          selected: selected == c.sha,
          time: rowTime(c.when, now, context.l10n),
          onTap: () =>
              ref.read(historySelectionProvider(projectPath).notifier).state =
                  c.sha,
        ),
      );
    }
    if (page.hasMore) {
      items.add(
        Padding(
          padding: const EdgeInsets.all(12),
          child: Center(
            child: TextButton(
              key: const ValueKey('hist.more'),
              onPressed: page.loading
                  ? null
                  : () => ref
                        .read(historyPageProvider(projectPath).notifier)
                        .loadMore(),
              child: Text(
                page.loading
                    ? context.l10n.historyLoading
                    : context.l10n.historyLoadMore,
              ),
            ),
          ),
        ),
      );
    }
    if (page.loaded && page.commits.isEmpty) {
      items.add(const _Empty());
    } else if (page.loaded && items.isEmpty) {
      items.add(
        Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            context.l10n.historyNoMatch,
            style: TextStyle(color: kTextDim),
          ),
        ),
      );
    }

    return ListView(
      key: const ValueKey('hist.list'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: items,
    );
  }
}

class _DayHeader extends StatelessWidget {
  const _DayHeader(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(18, 14, 18, 4),
    child: Semantics(
      header: true,
      child: Text(
        label,
        style: const TextStyle(
          color: HudTheme.violetSoft,
          fontSize: 11,
          letterSpacing: 1.6,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(32),
    child: Column(
      children: [
        Text(
          context.l10n.historyNoVersions,
          style: TextStyle(
            color: kText,
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          context.l10n.historyNoVersionsBody,
          textAlign: TextAlign.center,
          style: TextStyle(color: kTextDim),
        ),
      ],
    ),
  );
}

class _UnsavedRow extends StatelessWidget {
  const _UnsavedRow({
    required this.changes,
    required this.selected,
    required this.onTap,
    required this.onSave,
  });
  final List<WorkingChange> changes;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onSave;

  @override
  Widget build(BuildContext context) {
    final n = changes.length;
    final names = changes.take(3).map((c) => c.path).join(', ');
    return Material(
      color: selected ? HudTheme.amber.withValues(alpha: 0.08) : null,
      child: InkWell(
        key: const ValueKey('hist.row.working'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 10, 12, 10),
          child: Row(
            children: [
              const Icon(
                Icons.circle_outlined,
                size: 12,
                color: HudTheme.amber,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: context.l10n.historyDirtyFiles(n),
                        style: const TextStyle(
                          color: kText,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      TextSpan(
                        text: ' · $names',
                        style: TextStyle(color: kTextDim),
                      ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                key: const ValueKey('hist.save.open'),
                onPressed: onSave,
                style: OutlinedButton.styleFrom(
                  foregroundColor: HudTheme.accent,
                  side: BorderSide(
                    color: HudTheme.accent.withValues(alpha: 0.5),
                  ),
                ),
                child: Text(context.l10n.historySaveEllipsis),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CommitRow extends StatelessWidget {
  const _CommitRow({
    required this.commit,
    required this.lane,
    required this.above,
    required this.selected,
    required this.time,
    required this.onTap,
  });
  final HistoryCommit commit;
  final LaneRow? lane;
  final LaneRow? above;
  final bool selected;
  final String time;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final refs = commit.refs.where((r) => r != 'HEAD').toList();
    final row = lane;
    final width = row == null ? kLaneWidth + 8 : row.width * kLaneWidth + 8.0;
    return Semantics(
      selected: selected,
      label: context.l10n.historyRowLabel(
        commit.subject,
        commit.byAgent ? context.l10n.historyByAgent : commit.authorName,
        time,
      ),
      child: Material(
        color: selected ? HudTheme.accent.withValues(alpha: 0.12) : null,
        child: InkWell(
          key: ValueKey('hist.row.${commit.short}'),
          onTap: onTap,
          child: Container(
            height: 36,
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(
                  color: selected ? HudTheme.accent : Colors.transparent,
                  width: 3,
                ),
              ),
            ),
            padding: const EdgeInsets.only(left: 8, right: 14),
            child: Row(
              children: [
                SizedBox(
                  width: width,
                  height: 36,
                  child: row == null
                      ? Center(
                          child: Icon(
                            Icons.circle,
                            size: 9,
                            color: laneColor(0),
                          ),
                        )
                      : CustomPaint(
                          painter: LanePainter(
                            row: row,
                            above: above,
                            selected: selected,
                          ),
                        ),
                ),
                const SizedBox(width: 8),
                AuthorBadge(commit),
                const SizedBox(width: 10),
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          commit.subject,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: kText,
                            fontWeight: selected
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ),
                      if (commit.isHead) const RefChip('HEAD'),
                      for (final r in refs.take(3)) RefChip(r),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 64,
                  child: Text(
                    time,
                    textAlign: TextAlign.right,
                    style: TextStyle(color: kTextDim, fontSize: 12),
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
