import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/git_history/ai_context.dart';
import '../../../../core/git_history/diff_model.dart';
import '../../../../core/git_history/git_dir.dart';
import '../../../../core/git_history/history_log.dart';
import '../../../../core/git_history/history_notes.dart';
import '../../../../core/git_history/history_reader.dart';
import '../../../../core/theme/app_icons.dart';
import '../../widgets/hud/hud_theme.dart';
import '../history_explainer.dart';
import '../history_providers.dart';
import 'history_style.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// What the detail panel can do with the selected commit; the screen
/// wires them.
class CommitActions {
  const CommitActions({
    this.showChanges,
    this.askAi,
    this.tryVersion,
    this.branchFrom,
    this.throwAway,
    this.save,
  });
  final void Function(HistoryCommit? commit, List<FileStat> files)? showChanges;
  final void Function(HistoryCommit? commit, List<FileStat> files)? askAi;
  final void Function(HistoryCommit commit)? tryVersion;
  final void Function(HistoryCommit commit)? branchFrom;
  final void Function(HistoryCommit commit)? throwAway;
  final VoidCallback? save;
}

/// The diff context of a commit for the model.
Future<String> commitContext(
  HistoryReader reader,
  String root,
  HistoryCommit commit,
  List<FileStat> files,
) async {
  final from = commit.parents.isEmpty ? kEmptyTree : commit.parents.first;
  final diffs = <FileDiff>[];
  for (final f in files.take(20)) {
    final d = await reader.fileDiff(root, from, commit.sha, f);
    if (d != null) diffs.add(d);
  }
  return buildDiffContext(
    subject: commit.subject,
    body: await reader.commitBody(root, commit.sha),
    stats: files,
    diffs: diffs,
    totalFiles: files.length,
  ).text;
}

/// The right side of the history: the chosen commit, «In breve», its
/// files and what can be done with it.
class CommitDetail extends ConsumerStatefulWidget {
  const CommitDetail({
    super.key,
    required this.projectPath,
    required this.commit,
    this.actions = const CommitActions(),
  });

  final String projectPath;

  /// Null for the unsaved changes.
  final HistoryCommit? commit;
  final CommitActions actions;

  @override
  ConsumerState<CommitDetail> createState() => _CommitDetailState();
}

class _CommitDetailState extends ConsumerState<CommitDetail> {
  String? _askedFor;

  String get _from {
    final c = widget.commit;
    if (c == null) return 'HEAD';
    return c.parents.isEmpty ? kEmptyTree : c.parents.first;
  }

  String get _to => widget.commit?.sha ?? kWorkingTree;

  Future<void> _summarize({required bool auto}) async {
    final c = widget.commit;
    if (c == null) return;
    final key = (widget.projectPath, c.sha);
    final notifier = ref.read(commitSummaryProvider(key).notifier);
    if (ref.read(commitSummaryProvider(key)).status != ExplainStatus.idle &&
        auto) {
      return;
    }
    final gitDir = gitDirAt(widget.projectPath);
    if (gitDir != null) {
      final cached = (await const HistoryNotes().read(gitDir))[c.sha];
      if (cached != null && mounted) {
        notifier.show(cached.summary);
        return;
      }
    }
    if (auto && !canAutoSummarize(ref.read(historyGateProvider))) return;
    final reader = ref.read(historyReaderProvider);
    final files = await ref.read(
      changedFilesProvider((widget.projectPath, _from, _to)).future,
    );
    final context = await commitContext(reader, widget.projectPath, c, files);
    if (!mounted) return;
    final explainer = ref.read(historyExplainerProvider);
    await notifier.run(
      (cancel) => explainer.summarize(context, cancelToken: cancel),
    );
    final done = ref.read(commitSummaryProvider(key));
    if (gitDir != null && done.status == ExplainStatus.done) {
      await const HistoryNotes().put(gitDir, c.sha, done.text, done.risk);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.commit;
    if (c != null && _askedFor != c.sha) {
      _askedFor = c.sha;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _summarize(auto: true);
      });
    }
    final files =
        ref
            .watch(changedFilesProvider((widget.projectPath, _from, _to)))
            .valueOrNull ??
        const <FileStat>[];
    final a = widget.actions;
    final now = DateTime.now();

    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        Row(
          children: [
            if (c != null) AuthorBadge(c, size: 26),
            if (c != null) const SizedBox(width: 10),
            Expanded(
              child: Text(
                c?.subject ?? context.l10n.historyUnsavedChanges,
                style: const TextStyle(
                  color: kText,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        if (c != null)
          SelectableText(
            '${c.short} · ${rowTime(c.when, now, context.l10n)} · ${c.authorName}',
            style: TextStyle(color: kTextDim, fontSize: 12),
          ),
        if (c != null) ...[
          const SizedBox(height: 14),
          _Summary(
            projectPath: widget.projectPath,
            sha: c.sha,
            onAsk: () => _summarize(auto: false),
          ),
        ],
        const SizedBox(height: 16),
        Text(
          context.l10n.historyFilesCount(files.length),
          style: TextStyle(color: kTextDim, fontSize: 11, letterSpacing: 1.4),
        ),
        const SizedBox(height: 6),
        for (final f in files.take(40))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                SizedBox(
                  width: 18,
                  child: Text(
                    f.oldPath != null
                        ? 'R'
                        : f.removed == 0
                        ? 'A'
                        : f.added == 0
                        ? 'D'
                        : 'M',
                    style: TextStyle(
                      color: f.removed == 0 ? HudTheme.ok : HudTheme.amber,
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    f.path,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: kText,
                      fontFamily: 'monospace',
                      fontSize: 13,
                    ),
                  ),
                ),
                ChangeBar(added: f.added, removed: f.removed),
              ],
            ),
          ),
        if (files.length > 40)
          Text(
            context.l10n.historyAndMore('${files.length - 40}'),
            style: TextStyle(color: kTextDim),
          ),
        const SizedBox(height: 18),
        HistoryButton(
          key: const ValueKey('hist.showChanges'),
          primary: true,
          icon: AppIcons.fileCode,
          label: context.l10n.historySeeChanges,
          onPressed: a.showChanges == null || files.isEmpty
              ? null
              : () => a.showChanges!(c, files),
        ),
        if (c == null) ...[
          const SizedBox(height: 8),
          HistoryButton(
            key: const ValueKey('hist.save.detail'),
            icon: AppIcons.save,
            label: context.l10n.historySaveVersionEllipsis,
            onPressed: a.save,
          ),
        ] else ...[
          const SizedBox(height: 8),
          HistoryButton(
            key: const ValueKey('hist.try'),
            icon: AppIcons.history,
            label: context.l10n.historyTryVersion,
            onPressed: a.tryVersion == null ? null : () => a.tryVersion!(c),
          ),
          const SizedBox(height: 8),
          HistoryButton(
            key: const ValueKey('hist.branchFrom'),
            icon: AppIcons.gitBranch,
            label: context.l10n.historyRestartBranch,
            onPressed: a.branchFrom == null ? null : () => a.branchFrom!(c),
          ),
          const SizedBox(height: 8),
          HistoryButton(
            key: const ValueKey('hist.throwAway'),
            icon: AppIcons.undo,
            color: HudTheme.danger,
            label: context.l10n.historyThrowAwayAfter,
            onPressed: a.throwAway == null || c.isHead
                ? null
                : () => a.throwAway!(c),
          ),
        ],
        const SizedBox(height: 8),
        HistoryButton(
          key: const ValueKey('hist.askAi'),
          icon: AppIcons.ai,
          color: HudTheme.accent,
          label: context.l10n.historyAskAi,
          onPressed: a.askAi == null || files.isEmpty
              ? null
              : () => a.askAi!(c, files),
        ),
      ],
    );
  }
}

class _Summary extends ConsumerWidget {
  const _Summary({
    required this.projectPath,
    required this.sha,
    required this.onAsk,
  });
  final String projectPath;
  final String sha;
  final VoidCallback onAsk;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = (projectPath, sha);
    final s = ref.watch(commitSummaryProvider(key));
    final risk = s.risk;
    final text = s.text
        .split('\n')
        .where((l) => !l.toLowerCase().contains('rischio:'))
        .join('\n')
        .trim();
    return Container(
      key: const ValueKey('hist.summary'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: HudTheme.accent.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: HudTheme.accent.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                context.l10n.historyInShort,
                style: TextStyle(
                  color: HudTheme.accent,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              if (risk != Risk.unknown && !s.busy)
                Row(
                  children: [
                    Icon(Icons.circle, size: 9, color: riskColor(risk)),
                    const SizedBox(width: 5),
                    Text(
                      riskLabel(risk, context.l10n),
                      style: TextStyle(color: riskColor(risk), fontSize: 12),
                    ),
                  ],
                ),
              if (s.busy)
                TextButton(
                  key: const ValueKey('hist.summary.stop'),
                  onPressed: () =>
                      ref.read(commitSummaryProvider(key).notifier).stop(),
                  child: Text(context.l10n.commonStop),
                ),
            ],
          ),
          const SizedBox(height: 6),
          switch (s.status) {
            ExplainStatus.idle => Row(
              children: [
                Expanded(
                  child: Text(
                    context.l10n.historyModelBusy,
                    style: TextStyle(color: kTextDim, fontSize: 13),
                  ),
                ),
                TextButton(
                  key: const ValueKey('hist.summarize'),
                  onPressed: onAsk,
                  child: Text(context.l10n.historySummarize),
                ),
              ],
            ),
            ExplainStatus.failed => Row(
              children: [
                Expanded(
                  child: Text(
                    s.error ?? '',
                    style: const TextStyle(color: HudTheme.amber, fontSize: 13),
                  ),
                ),
                TextButton(
                  onPressed: onAsk,
                  child: Text(context.l10n.commonRetry),
                ),
              ],
            ),
            _ => Text(
              text.isEmpty ? context.l10n.historyReadingCommit : text,
              style: const TextStyle(color: kText, fontSize: 13, height: 1.4),
            ),
          },
          if (s.status == ExplainStatus.stopped)
            Text(
              context.l10n.historyInterrupted,
              style: TextStyle(color: kTextFaint, fontSize: 12),
            ),
        ],
      ),
    );
  }
}
