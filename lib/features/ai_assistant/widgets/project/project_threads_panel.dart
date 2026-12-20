/// «Thread del progetto» (spec 2026-12-02-project-threads, fase 3): the work
/// the project's coordinator opened, each with its state, its rounds and
/// what the person can do now — open one, write to one that finished its
/// round, accept it, stop it.
///
/// The state comes from [threadStateOf] with the queue's live task, the same
/// rule the coordinator's `threads` tool reads.
library;

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/services/service_logo.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/colors.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart';
import '../../../../core/widgets/service_mark.dart';
import '../../../connections/git_github_info.dart';
import '../../../dashboard/history/widgets/diff_view.dart';
import '../../models/background_task.dart';
import '../../threads/project_thread.dart';
import '../../threads/project_threads_controller.dart';
import '../../threads/project_threads_provider.dart';
import '../../threads/thread_branch.dart';
import 'panel_chrome.dart';

/// The colour of a state's dot: the same for the panel and, later, the phone.
Color threadStateColor(ThreadState s) => switch (s) {
  ThreadState.working => AppColors.systemBlue,
  ThreadState.blocked => AppColors.systemOrange,
  ThreadState.reviewReady => AppColors.systemPurple,
  ThreadState.done => AppColors.systemGreen,
  ThreadState.failed => AppColors.systemRed,
  ThreadState.stopped => AppColors.systemGray,
};

class ProjectThreadsPanel extends ConsumerStatefulWidget {
  const ProjectThreadsPanel({super.key, required this.projectPath});

  final String projectPath;

  @override
  ConsumerState<ProjectThreadsPanel> createState() =>
      _ProjectThreadsPanelState();
}

class _ProjectThreadsPanelState extends ConsumerState<ProjectThreadsPanel> {
  final _title = TextEditingController();
  final _goal = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    ref.read(projectThreadsProvider.notifier).load(widget.projectPath);
  }

  @override
  void dispose() {
    _title.dispose();
    _goal.dispose();
    super.dispose();
  }

  Future<void> _guard(Future<void> Function() op) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await op();
    } on ThreadRefusal catch (e) {
      if (mounted) _error = e.message;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open() => _guard(() async {
    await ref
        .read(projectThreadsProvider.notifier)
        .open(
          projectPath: widget.projectPath,
          title: _title.text,
          goal: _goal.text,
        );
    if (!mounted) return;
    _title.clear();
    _goal.clear();
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final state = ref.watch(projectThreadsProvider);
    final tasks = ref.watch(threadQueueTasksProvider);
    final byId = {for (final t in tasks) t.id: t};
    ThreadState stateOf(ProjectThread t) =>
        threadStateOf(t, byId[t.latestTaskId]);
    final threads = sortThreads(state.of(widget.projectPath), stateOf);
    final unreadable = state.unreadable.contains(widget.projectPath);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ProjectPanelHeader(
          icon: AppIcons.listChecks,
          title: l10n.pdThreads,
          hint: l10n.thrHint,
          trailing: const GitInfoButton(GitInfoTopic.threads, size: 14),
        ),
        if (unreadable)
          _note(l10n.thrUnreadable, Colors.redAccent, 'threads-unreadable'),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const ValueKey('thread-new-title'),
                controller: _title,
                decoration: InputDecoration(
                  isDense: true,
                  labelText: l10n.thrTitle,
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                key: const ValueKey('thread-new-goal'),
                controller: _goal,
                minLines: 1,
                maxLines: 4,
                decoration: InputDecoration(
                  isDense: true,
                  labelText: l10n.thrGoal,
                ),
              ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  key: const ValueKey('thread-open'),
                  onPressed: _busy || unreadable ? null : _open,
                  icon: const Icon(AppIcons.add, size: 16),
                  label: Text(l10n.thrOpen),
                ),
              ),
            ],
          ),
        ),
        if (_error != null) _note(_error!, Colors.redAccent, 'threads-error'),
        const Divider(height: 1),
        Expanded(
          child: threads.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      l10n.thrEmpty,
                      key: const ValueKey('threads-empty'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppColors.textTertiary),
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  itemCount: threads.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, i) => _ThreadRow(
                    key: ValueKey('thread-${threads[i].id}'),
                    thread: threads[i],
                    state: stateOf(threads[i]),
                    task: byId[threads[i].latestTaskId],
                    onError: (m) => setState(() => _error = m),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _note(String text, Color color, String key) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
    child: Text(
      text,
      key: ValueKey(key),
      style: TextStyle(color: color, fontSize: 12),
    ),
  );
}

class _ThreadRow extends ConsumerStatefulWidget {
  const _ThreadRow({
    super.key,
    required this.thread,
    required this.state,
    required this.task,
    required this.onError,
  });

  final ProjectThread thread;
  final ThreadState state;
  final BackgroundTask? task;
  final void Function(String message) onError;

  @override
  ConsumerState<_ThreadRow> createState() => _ThreadRowState();
}

class _ThreadRowState extends ConsumerState<_ThreadRow> {
  final _message = TextEditingController();
  bool _writing = false;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() op) async {
    try {
      await op();
    } on ThreadRefusal catch (e) {
      widget.onError(e.message);
    }
  }

  Future<void> _send() => _run(() async {
    final text = _message.text;
    await ref
        .read(projectThreadsProvider.notifier)
        .message(widget.thread.id, text);
    if (!mounted) return;
    _message.clear();
    setState(() => _writing = false);
  });

  Future<void> _resolve({required bool accepted}) => _run(() async {
    // Stopping a thread whose round still runs stops the round too: the
    // person said «Ferma», not «ferma dopo».
    final task = widget.task;
    if (!accepted && task != null && task.isActive) {
      ref.read(threadCancelTaskProvider)(task.id);
    }
    await ref
        .read(projectThreadsProvider.notifier)
        .resolve(widget.thread.id, accepted: accepted);
  });

  /// «Rivedi e unisci» (phase 5): what the branch brings, the diff on a
  /// click, and the merge only after «Unisci».
  Future<void> _reviewAndMerge() async {
    final l10n = context.l10n;
    final branches = ref.read(threadBranchesProvider);
    final t = widget.thread;
    final base = t.baseBranch ?? 'main';
    if (branches == null) return;
    try {
      final review = await branches.review(t);
      if (!mounted) return;
      if (review.isEmpty) {
        widget.onError(l10n.thrMergeEmpty);
        return;
      }
      final go = await roomConfirm(
        context,
        title: l10n.thrMergeTitle,
        body: l10n.thrMergeBody(base),
        detail: _ReviewDetail(thread: t, review: review),
        keepKey: const ValueKey('thread-merge-keep'),
        dialogKey: const ValueKey('thread-merge-dialog'),
        icon: AppIcons.gitBranch,
        go: RoomAction(
          key: const ValueKey('thread-merge-go'),
          label: l10n.thrMergeGo,
          icon: AppIcons.gitBranch,
          onPressed: () {},
        ),
      );
      if (!go || !mounted) return;
      final result = await branches.merge(t);
      await ref
          .read(projectThreadsProvider.notifier)
          .setMerge(
            t.id,
            result == ThreadMergeResult.merged
                ? ThreadMerge.merged
                : ThreadMerge.conflict,
          );
      if (result == ThreadMergeResult.conflict && mounted) {
        widget.onError(l10n.thrMergeConflict(base));
      }
    } on ThreadBranchRefusal catch (e) {
      widget.onError(e.message);
    } on ThreadRefusal catch (e) {
      widget.onError(e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final t = widget.thread;
    final s = widget.state;
    final summary = widget.task?.summary?.trim();
    final branch = t.branch;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: threadStateColor(s),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  t.title,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              Text(
                '${l10n.thrState(s.name)} · ${l10n.thrRounds(t.taskIds.length)}',
                key: ValueKey('thread-state-${t.id}'),
                style: TextStyle(color: threadStateColor(s), fontSize: 11),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            t.goal,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12,
            ),
          ),
          if (branch != null) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                // Git's official logo where the thread's branch is named.
                const ServiceMark(logos: [ServiceLogo.git], size: 12, gap: 5),
                Flexible(
                  child: Text(
                    t.merge == ThreadMerge.merged
                        ? '$branch · ${l10n.thrBranchMerged(t.baseBranch ?? 'main')}'
                        : branch,
                    key: ValueKey('thread-branch-${t.id}'),
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppColors.textTertiary,
                      fontSize: 11,
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (summary != null && summary.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              summary,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AppColors.textTertiary,
                fontSize: 11,
              ),
            ),
          ],
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            alignment: WrapAlignment.end,
            children: [
              if (branch != null &&
                  t.merge != ThreadMerge.merged &&
                  s != ThreadState.working)
                TextButton(
                  key: ValueKey('thread-merge-${t.id}'),
                  onPressed: _reviewAndMerge,
                  child: Text(l10n.thrReviewMerge),
                ),
              if (s == ThreadState.reviewReady)
                TextButton(
                  key: ValueKey('thread-accept-${t.id}'),
                  onPressed: () => _resolve(accepted: true),
                  child: Text(l10n.thrAccept),
                ),
              if (s != ThreadState.working)
                TextButton(
                  key: ValueKey('thread-write-${t.id}'),
                  onPressed: () => setState(() => _writing = !_writing),
                  child: Text(l10n.thrMessage),
                ),
              if (s.isOpen)
                TextButton(
                  key: ValueKey('thread-stop-${t.id}'),
                  onPressed: () => _resolve(accepted: false),
                  child: Text(l10n.thrStop),
                ),
            ],
          ),
          if (_writing && s != ThreadState.working)
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: ValueKey('thread-message-${t.id}'),
                    controller: _message,
                    minLines: 1,
                    maxLines: 4,
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: l10n.thrMessage,
                    ),
                  ),
                ),
                IconButton(
                  key: ValueKey('thread-send-${t.id}'),
                  tooltip: l10n.thrSend,
                  onPressed: _send,
                  icon: const Icon(AppIcons.send, size: 18),
                ),
              ],
            ),
          if (s == ThreadState.working && _writing)
            Text(
              l10n.thrBusy,
              style: const TextStyle(
                color: AppColors.textTertiary,
                fontSize: 11,
              ),
            ),
        ],
      ),
    );
  }
}

/// The branch's files in the merge question, and «Vedi il diff».
class _ReviewDetail extends StatelessWidget {
  const _ReviewDetail({required this.thread, required this.review});

  final ProjectThread thread;
  final ThreadReview review;

  static const _shown = 12;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final branch = thread.branch!;
    final files = review.files;
    const small = TextStyle(color: AppColors.textSecondary, fontSize: 12);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          l10n.thrMergeSummary(
            branch,
            thread.baseBranch ?? 'main',
            review.commits,
            files.length,
          ),
          key: const ValueKey('thread-merge-summary'),
          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
        ),
        const SizedBox(height: 6),
        for (final f in files.take(_shown))
          Text(
            f.binary ? f.path : '${f.path}  +${f.added} −${f.removed}',
            overflow: TextOverflow.ellipsis,
            style: small,
          ),
        if (files.length > _shown)
          Text('… +${files.length - _shown}', style: small),
        if (review.uncommitted.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            l10n.thrMergeUncommitted,
            key: const ValueKey('thread-merge-uncommitted'),
            style: const TextStyle(color: AppColors.systemOrange, fontSize: 12),
          ),
          for (final path in review.uncommitted.take(_shown))
            Text(path, overflow: TextOverflow.ellipsis, style: small),
        ],
        if (files.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('thread-merge-diff'),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => DiffScreen(
                    projectPath: thread.projectPath,
                    title: thread.title,
                    from: review.mergeBase,
                    to: branch,
                    files: files,
                  ),
                ),
              ),
              icon: const Icon(AppIcons.gitBranch, size: 14),
              label: Text(l10n.thrMergeDiff),
            ),
          ),
      ],
    );
  }
}
