/// The GIT card of the project page (spec 2026-11-10 §6.1, §6.7): the
/// compact face of the history. It takes the place of «Sincronizza»:
/// saving, publishing and updating are separate, explicit steps.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_icons.dart';
import '../../widgets/hud/hud_theme.dart';
import '../history_providers.dart';
import '../project_history_screen.dart';
import 'go_back_actions.dart';
import 'history_style.dart';
import 'save_version_dialog.dart';
import 'time_bar.dart';
import 'update_dialog.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Opens the full history, on [focusSha] when given.
Future<void> openProjectHistory(
  BuildContext context, {
  required String projectPath,
  required String projectName,
  String? focusSha,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    settings: const RouteSettings(name: ProjectHistoryScreen.routeName),
    builder: (_) => ProjectHistoryScreen(
      projectPath: projectPath,
      projectName: projectName,
      focusSha: focusSha,
    ),
  ),
);

class CompactGitCard extends ConsumerStatefulWidget {
  const CompactGitCard({
    super.key,
    required this.projectPath,
    required this.projectName,
    required this.isRepo,
    required this.onInit,
  });

  final String projectPath;
  final String projectName;

  /// Null while it is not known yet.
  final bool? isRepo;
  final VoidCallback onInit;

  @override
  ConsumerState<CompactGitCard> createState() => _CompactGitCardState();
}

class _CompactGitCardState extends ConsumerState<CompactGitCard> {
  String get _path => widget.projectPath;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || ref.read(timeTravelStateProvider(_path)) == null) return;
      await ref.read(timeTravelProvider).resume(_path);
      if (mounted) refreshHistory(ref, _path);
    });
  }

  void _open([String? sha]) => openProjectHistory(
    context,
    projectPath: _path,
    projectName: widget.projectName,
    focusSha: sha,
  );

  @override
  Widget build(BuildContext context) {
    if (widget.isRepo == false) {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.l10n.historyNoGitBody,
              style: TextStyle(color: kTextDim),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              key: const ValueKey('hist.card.init'),
              onPressed: widget.onInit,
              icon: const Icon(AppIcons.add, size: 16),
              label: Text(context.l10n.historyInitGit),
            ),
          ],
        ),
      );
    }
    final page = ref.watch(historyPageProvider(_path));
    final trial = ref.watch(timeTravelStateProvider(_path));
    final changes =
        ref.watch(workingChangesProvider(_path)).valueOrNull ?? const [];
    final ab = ref.watch(aheadBehindProvider(_path)).valueOrNull;
    final online = ref.watch(onlinePlaceProvider(_path));
    // A branch that was never sent has nothing to compare with: what counts
    // is that it has versions.
    final waiting = ab == null ? page.commits.isNotEmpty : ab.ahead > 0;
    final now = DateTime.now();
    final n = changes.length;

    return Padding(
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (trial != null) ...[
            TrialBanner(
              state: trial,
              onReturn: () => returnToPresent(context, ref, _path, trial),
              onKeep: () => keepTrialAsBranch(context, ref, _path),
            ),
            const SizedBox(height: 10),
          ],
          SetAsideList(projectPath: _path),
          if (page.commits.isNotEmpty) ...[
            TimeBar(projectPath: _path, maxPoints: 7),
            const SizedBox(height: 10),
          ],
          if (n > 0)
            Row(
              children: [
                const Icon(
                  Icons.circle_outlined,
                  size: 11,
                  color: HudTheme.amber,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    context.l10n.historyDirtyFiles(n),
                    style: const TextStyle(color: kText),
                  ),
                ),
                if (trial == null)
                  TextButton(
                    key: const ValueKey('hist.card.save'),
                    onPressed: () => showSaveVersion(context, _path),
                    child: Text(context.l10n.historySaveEllipsis),
                  ),
              ],
            ),
          if (page.loaded && page.commits.isEmpty)
            Text(
              context.l10n.historyNoVersionsDot,
              style: TextStyle(color: kTextDim),
            ),
          for (final c in page.commits.take(5))
            InkWell(
              key: ValueKey('hist.card.row.${c.short}'),
              onTap: () => _open(c.sha),
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    AuthorBadge(c, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        c.subject,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: kText, fontSize: 13),
                      ),
                    ),
                    Text(
                      rowTime(c.when, now, context.l10n),
                      style: TextStyle(color: kTextDim, fontSize: 11),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (ab != null)
                Text(
                  context.l10n.historyAheadBehind(
                    '${ab.ahead}',
                    '${ab.behind}',
                  ),
                  style: TextStyle(color: kTextDim, fontSize: 12),
                ),
              // Saved, and never left: there is no «Salva…» to pass by.
              if (n == 0 && waiting && trial == null)
                TextButton(
                  key: const ValueKey('hist.card.publish'),
                  onPressed: () =>
                      showSaveVersion(context, _path, publish: true),
                  child: Text(context.l10n.saveVPublishEllipsis),
                ),
              if (ab != null)
                TextButton(
                  key: const ValueKey('hist.update.open'),
                  onPressed: () => showUpdate(context, _path),
                  child: Text(
                    online == null
                        ? context.l10n.historyPull
                        : context.l10n.historyPullFrom(online.name),
                  ),
                ),
              OutlinedButton.icon(
                key: const ValueKey('hist.card.open'),
                onPressed: _open,
                icon: const Icon(AppIcons.history, size: 15),
                label: Text(context.l10n.historyOpen),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
