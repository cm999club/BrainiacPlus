/// The project history at full size (spec 2026-11-10 §2, §6.1), opened
/// with ⤢ from the GIT card like the code graph: commits with their
/// branches on the left, the chosen one on the right, the time bar on top.
library;

import '../../../core/services/service_logo.dart';
import '../../../core/widgets/service_mark.dart';
import '../../connections/git_github_info.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/git_history/diff_model.dart';
import '../../../core/git_history/history_log.dart';
import '../../../core/git_history/history_reader.dart';
import '../../../core/theme/app_icons.dart';
import '../widgets/hud/hud_theme.dart';
import 'history_providers.dart';
import 'widgets/branches_panel.dart';
import 'widgets/commit_detail.dart';
import 'widgets/go_back_actions.dart';
import 'widgets/diff_view.dart';
import 'widgets/history_list.dart';
import 'widgets/history_style.dart';
import 'widgets/save_version_dialog.dart';
import 'widgets/update_dialog.dart';
import 'widgets/time_bar.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

class ProjectHistoryScreen extends ConsumerStatefulWidget {
  const ProjectHistoryScreen({
    super.key,
    required this.projectPath,
    required this.projectName,
    this.focusSha,
  });

  final String projectPath;
  final String projectName;
  final String? focusSha;

  /// The route name «Porta in chat» pops back past.
  static const String routeName = 'project-history';

  @override
  ConsumerState<ProjectHistoryScreen> createState() =>
      _ProjectHistoryScreenState();
}

class _ProjectHistoryScreenState extends ConsumerState<ProjectHistoryScreen> {
  final _search = TextEditingController();

  String get _path => widget.projectPath;

  @override
  void initState() {
    super.initState();
    // A crash between «metti al sicuro» and the switch: put things back
    // once, when the history opens.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || ref.read(timeTravelStateProvider(_path)) == null) return;
      await ref.read(timeTravelProvider).resume(_path);
      if (mounted) refreshHistory(ref, _path);
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _openDiff(HistoryCommit? c, List<FileStat> files, {bool ask = false}) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DiffScreen(
          projectPath: _path,
          title: c?.subject ?? context.l10n.historyUnsavedChanges,
          from: diffFrom(c),
          to: diffTo(c),
          files: files,
          sha7: c?.short ?? context.l10n.historyNotSaved,
          askFirst: ask,
        ),
      ),
    );
  }

  bool get _inTrial => ref.read(timeTravelStateProvider(_path)) != null;

  /// What the screen's buttons do.
  CommitActions actionsFor(BuildContext context) => CommitActions(
    showChanges: (c, files) => _openDiff(c, files),
    askAi: (c, files) => _openDiff(c, files, ask: true),
    // While a version is being tried, the way out is the banner.
    tryVersion: _inTrial ? null : (c) => tryVersion(context, ref, _path, c),
    branchFrom: _inTrial ? null : (c) => branchFrom(context, ref, _path, c),
    throwAway: _inTrial ? null : (c) => throwAwayAfter(context, ref, _path, c),
    // Saving now would commit on the version being tried.
    save: _inTrial ? null : () => showSaveVersion(context, _path),
  );

  @override
  Widget build(BuildContext context) {
    ref.listen<HistoryPageState>(historyPageProvider(_path), (prev, next) {
      final sel = ref.read(historySelectionProvider(_path));
      if (sel != null || next.commits.isEmpty) return;
      final focus = widget.focusSha;
      final pick =
          next.commits.where((c) => c.sha == focus).firstOrNull ??
          next.commits.where((c) => c.isHead).firstOrNull ??
          next.commits.first;
      ref.read(historySelectionProvider(_path).notifier).state = pick.sha;
    });
    final page = ref.watch(historyPageProvider(_path));
    final selection = ref.watch(historySelectionProvider(_path));
    final selected = selection == null || selection == kWorkingTree
        ? null
        : page.commits.where((c) => c.sha == selection).firstOrNull;
    final actions = actionsFor(context);
    final trial = ref.watch(timeTravelStateProvider(_path));

    return Scaffold(
      backgroundColor: HudTheme.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              _Header(
                projectPath: _path,
                projectName: widget.projectName,
                search: _search,
              ),
              const SizedBox(height: 12),
              if (trial != null) ...[
                TrialBanner(
                  state: trial,
                  onReturn: () => returnToPresent(context, ref, _path, trial),
                  onKeep: () => keepTrialAsBranch(context, ref, _path),
                ),
                const SizedBox(height: 12),
              ],
              SetAsideList(projectPath: _path),
              if (page.commits.isNotEmpty) ...[
                TimeBar(projectPath: _path),
                const SizedBox(height: 12),
              ],
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      flex: 3,
                      child: _Card(
                        child: HistoryList(
                          projectPath: _path,
                          onSave: actions.save,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: _Card(
                        child: selection == null
                            ? const SizedBox.shrink()
                            : CommitDetail(
                                key: ValueKey('hist.detail.$selection'),
                                projectPath: _path,
                                commit: selected,
                                actions: actions,
                              ),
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

class _Card extends StatelessWidget {
  const _Card({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: kSurface,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: kLine),
    ),
    clipBehavior: Clip.antiAlias,
    child: child,
  );
}

class _Header extends ConsumerWidget {
  const _Header({
    required this.projectPath,
    required this.projectName,
    required this.search,
  });
  final String projectPath;
  final String projectName;
  final TextEditingController search;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final branch = ref.watch(headBranchProvider(projectPath)).valueOrNull;
    final ab = ref.watch(aheadBehindProvider(projectPath)).valueOrNull;
    final online = ref.watch(onlinePlaceProvider(projectPath));
    final filter = ref.watch(historyFilterProvider(projectPath));
    void setFilter(AuthorFilter f) =>
        ref.read(historyFilterProvider(projectPath).notifier).state = (
          filter: f,
          query: filter.query,
        );

    return Column(
      children: [
        Row(
          children: [
            IconButton(
              tooltip: context.l10n.commonBack,
              onPressed: () => Navigator.of(context).maybePop(),
              icon: const Icon(AppIcons.arrowBack),
              color: Colors.white,
            ),
            const SizedBox(width: 4),
            const ServiceMark(logos: [ServiceLogo.git], size: 22, gap: 10),
            Flexible(
              child: Text(
                projectName,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: kText,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 12),
            ActionChip(
              key: const ValueKey('hist.branch'),
              tooltip: context.l10n.historyBranches,
              avatar: const Icon(AppIcons.gitBranch, size: 14),
              label: Text('${branch ?? context.l10n.historyDetached} ▾'),
              onPressed: () => showBranchesPanel(context, projectPath),
            ),
            const SizedBox(width: 4),
            const GitInfoButton(GitInfoTopic.git),
            const SizedBox(width: 8),
            if (ab != null)
              Tooltip(
                message: context.l10n.historyAheadBehindTooltip,
                child: Text(
                  context.l10n.historyAheadBehind(
                    '${ab.ahead}',
                    '${ab.behind}',
                  ),
                  style: TextStyle(color: kTextDim),
                ),
              ),
            const Spacer(),
            TextButton.icon(
              key: const ValueKey('hist.update.open'),
              onPressed: () => showUpdate(context, projectPath),
              icon: const Icon(AppIcons.download, size: 16),
              label: Text(
                online == null
                    ? context.l10n.historyPull
                    : context.l10n.historyPullFrom(online.name),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: TextField(
                  key: const ValueKey('hist.search'),
                  controller: search,
                  style: const TextStyle(color: kText),
                  decoration: InputDecoration(
                    isDense: true,
                    prefixIcon: const Icon(AppIcons.search, size: 16),
                    hintText: context.l10n.historySearchHint,
                    hintStyle: TextStyle(color: kTextFaint),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  onChanged: (q) =>
                      ref
                          .read(historyFilterProvider(projectPath).notifier)
                          .state = (
                        filter: filter.filter,
                        query: q,
                      ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            for (final f in AuthorFilter.values)
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: ChoiceChip(
                  key: ValueKey('hist.filter.${f.name}'),
                  label: Text(
                    context.l10n.historyAuthorFilter(f.name, f.label),
                  ),
                  selected: filter.filter == f,
                  onSelected: (_) => setFilter(f),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// The parent side of a diff for [commit], or `HEAD` for unsaved changes.
String diffFrom(HistoryCommit? commit) => commit == null
    ? 'HEAD'
    : commit.parents.isEmpty
    ? kEmptyTree
    : commit.parents.first;

/// The child side of a diff for [commit].
String diffTo(HistoryCommit? commit) => commit?.sha ?? kWorkingTree;
