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
import '../../../../core/widgets/glass/glass_kit.dart';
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

    return GlassPane(
      child: ProjectPanelBody(
        top: [
          ProjectPanelHeader(
            icon: AppIcons.listChecks,
            title: l10n.pdThreads,
            hint: l10n.thrHint,
            trailing: const GitInfoButton(GitInfoTopic.threads, size: 14),
          ),
          if (unreadable)
            GlassNotice(
              key: const ValueKey('threads-unreadable'),
              color: GlassInk.danger,
              text: l10n.thrUnreadable,
            ),
          if (_error case final error?)
            GlassNotice(
              key: const ValueKey('threads-error'),
              color: GlassInk.danger,
              text: error,
            ),
        ],
        content: [
          GlassSection(
            title: l10n.thrNewSection,
            icon: AppIcons.add,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const ValueKey('thread-new-title'),
                  controller: _title,
                  decoration: InputDecoration(labelText: l10n.thrTitle),
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const ValueKey('thread-new-goal'),
                  controller: _goal,
                  minLines: 1,
                  maxLines: 4,
                  decoration: InputDecoration(labelText: l10n.thrGoal),
                ),
                const SizedBox(height: 12),
                GlassButton(
                  key: const ValueKey('thread-open'),
                  icon: AppIcons.add,
                  label: l10n.thrOpen,
                  primary: true,
                  expand: true,
                  onPressed: _busy || unreadable ? null : _open,
                ),
              ],
            ),
          ),
          if (threads.isEmpty)
            GlassEmpty(
              key: const ValueKey('threads-empty'),
              icon: AppIcons.threads,
              title: l10n.thrEmptyTitle,
              text: l10n.thrEmptyBody,
            ),
          for (final t in threads)
            _ThreadRow(
              key: ValueKey('thread-${t.id}'),
              thread: t,
              state: stateOf(t),
              task: byId[t.latestTaskId],
              onError: (m) => setState(() => _error = m),
            ),
        ],
      ),
    );
  }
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
    return GlassTile(
      leading: Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: threadStateColor(s),
          shape: BoxShape.circle,
        ),
      ),
      title: t.title,
      subtitle: t.goal,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: GlassPill(
              '${l10n.thrState(s.name)} · ${l10n.thrRounds(t.taskIds.length)}',
              key: ValueKey('thread-state-${t.id}'),
              // Lighter than the dot: words on glass must read.
              color: Color.lerp(threadStateColor(s), Colors.white, 0.45),
            ),
          ),
          if (branch != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                // Git's official logo where the thread's branch is named.
                const ServiceMark(logos: [ServiceLogo.git], size: 14, gap: 6),
                Flexible(
                  child: Text(
                    t.merge == ThreadMerge.merged
                        ? '$branch · ${l10n.thrBranchMerged(t.baseBranch ?? 'main')}'
                        : branch,
                    key: ValueKey('thread-branch-${t.id}'),
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: GlassInk.soft, fontSize: 12),
                  ),
                ),
              ],
            ),
          ],
          if (summary != null && summary.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              summary,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: GlassInk.body, fontSize: 12.5),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (branch != null &&
                  t.merge != ThreadMerge.merged &&
                  s != ThreadState.working)
                GlassButton(
                  key: ValueKey('thread-merge-${t.id}'),
                  icon: AppIcons.gitBranch,
                  label: l10n.thrReviewMerge,
                  onPressed: _reviewAndMerge,
                ),
              if (s == ThreadState.reviewReady)
                GlassButton(
                  key: ValueKey('thread-accept-${t.id}'),
                  icon: AppIcons.check,
                  label: l10n.thrAccept,
                  tone: GlassInk.done,
                  onPressed: () => _resolve(accepted: true),
                ),
              if (s != ThreadState.working)
                GlassButton(
                  key: ValueKey('thread-write-${t.id}'),
                  icon: AppIcons.edit,
                  label: l10n.thrMessage,
                  onPressed: () => setState(() => _writing = !_writing),
                ),
              if (s.isOpen)
                GlassButton(
                  key: ValueKey('thread-stop-${t.id}'),
                  icon: AppIcons.stop,
                  label: l10n.thrStop,
                  onPressed: () => _resolve(accepted: false),
                ),
            ],
          ),
          if (_writing && s != ThreadState.working) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: ValueKey('thread-message-${t.id}'),
                    controller: _message,
                    minLines: 1,
                    maxLines: 4,
                    decoration: InputDecoration(hintText: l10n.thrMessage),
                  ),
                ),
                const SizedBox(width: 8),
                GlassIconButton(
                  key: ValueKey('thread-send-${t.id}'),
                  icon: AppIcons.send,
                  tooltip: l10n.thrSend,
                  onPressed: _send,
                ),
              ],
            ),
          ],
          if (s == ThreadState.working && _writing)
            Text(
              l10n.thrBusy,
              style: TextStyle(color: GlassInk.soft, fontSize: 12),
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
