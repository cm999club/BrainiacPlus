/// The project's branches (spec 2026-11-10 §2.5, §6.5, §6.6): local ones
/// with «Cambia», «Rinomina», «Elimina» (only merged), the app's backups
/// grouped under «Riserve», the remote ones to look at.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/git_history/branch_ops.dart';
import '../../../../core/git_history/time_travel.dart';
import '../../../../core/theme/app_icons.dart';
import '../../widgets/hud/hud_theme.dart';
import '../history_providers.dart';
import 'go_back_actions.dart';
import 'history_style.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

Future<void> showBranchesPanel(BuildContext context, String path) =>
    showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: HudTheme.panel,
        child: SizedBox(
          width: 560,
          height: 560,
          child: BranchesPanel(projectPath: path),
        ),
      ),
    );

class BranchesPanel extends ConsumerWidget {
  const BranchesPanel({super.key, required this.projectPath});
  final String projectPath;

  Future<void> _switch(BuildContext context, WidgetRef ref, String name) async {
    final ops = ref.read(branchOpsProvider);
    var o = await ops.switchTo(projectPath, name);
    if (!context.mounted) return;
    if (o is TravelRefused && o.reason == kDirtySwitch) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(context.l10n.historyDirtyTitle),
          content: Text(context.l10n.historyDirtyBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(context.l10n.commonCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(context.l10n.historyStashAndSwitch),
            ),
          ],
        ),
      );
      if (yes != true || !context.mounted) return;
      o = await ops.switchTo(projectPath, name, stashFirst: true);
      if (!context.mounted) return;
    }
    refreshHistory(ref, projectPath);
    reportOutcome(context, projectPath, o);
  }

  Future<void> _run(
    BuildContext context,
    WidgetRef ref,
    Future<TravelOutcome> Function() action,
  ) async {
    final o = await action();
    if (!context.mounted) return;
    refreshHistory(ref, projectPath);
    reportOutcome(context, projectPath, o);
  }

  Future<bool> _confirm(
    BuildContext context,
    String title,
    String body,
  ) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(context.l10n.commonCancel),
            ),
            FilledButton(
              key: const ValueKey('hist.branch.confirm'),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(context.l10n.commonYes),
            ),
          ],
        ),
      ) ==
      true;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all =
        ref.watch(branchesProvider(projectPath)).valueOrNull ?? const [];
    final ops = ref.read(branchOpsProvider);
    final local = all
        .where((b) => !b.remote && !b.isBackup && !b.isTrial)
        .toList();
    final backups = all.where((b) => b.isBackup || b.isTrial).toList();
    final remote = all.where((b) => b.remote).toList();

    Widget header(String t) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 6),
      child: Text(
        t,
        style: const TextStyle(
          color: HudTheme.violetSoft,
          fontSize: 11,
          letterSpacing: 1.6,
          fontWeight: FontWeight.w600,
        ),
      ),
    );

    return Padding(
      key: const ValueKey('hist.branches'),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(AppIcons.gitBranch, color: kText),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.l10n.historyBranchesTitle,
                  style: TextStyle(
                    color: kText,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              FilledButton.icon(
                key: const ValueKey('hist.branch.new'),
                onPressed: () async {
                  final name = await askBranchName(
                    context,
                    title: context.l10n.historyNewBranchHere,
                  );
                  if (name == null || !context.mounted) return;
                  await _run(context, ref, () => ops.create(projectPath, name));
                },
                icon: const Icon(AppIcons.add, size: 16),
                label: Text(context.l10n.historyNewBranch),
              ),
              IconButton(
                tooltip: context.l10n.commonClose,
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(AppIcons.close),
                color: kText,
              ),
            ],
          ),
          Expanded(
            child: ListView(
              children: [
                header(context.l10n.historyLocal),
                for (final b in local)
                  _Row(
                    branch: b,
                    actions: [
                      if (!b.current)
                        TextButton(
                          key: ValueKey('hist.branch.switch.${b.name}'),
                          onPressed: () => _switch(context, ref, b.name),
                          child: Text(context.l10n.historySwitch),
                        ),
                      TextButton(
                        key: ValueKey('hist.branch.rename.${b.name}'),
                        onPressed: () async {
                          final name = await askBranchName(
                            context,
                            title: context.l10n.historyRenameBranch(b.name),
                            initial: b.name,
                          );
                          if (name == null || !context.mounted) return;
                          await _run(
                            context,
                            ref,
                            () => ops.rename(projectPath, b.name, name),
                          );
                        },
                        child: Text(context.l10n.commonRename),
                      ),
                      Tooltip(
                        message: b.current
                            ? context.l10n.historyCannotDeleteCurrent
                            : b.name == 'main' || b.name == 'master'
                            ? context.l10n.historyCannotDeleteMain
                            : b.merged
                            ? context.l10n.historyDeleteMerged
                            : context.l10n.historyCannotDeleteUnmerged,
                        child: TextButton(
                          key: ValueKey('hist.branch.delete.${b.name}'),
                          onPressed:
                              b.merged &&
                                  !b.current &&
                                  b.name != 'main' &&
                                  b.name != 'master'
                              ? () => _run(
                                  context,
                                  ref,
                                  () => ops.deleteMerged(projectPath, b.name),
                                )
                              : null,
                          child: Text(context.l10n.commonDelete),
                        ),
                      ),
                    ],
                  ),
                if (backups.isNotEmpty) ...[
                  header(context.l10n.historyBackups),
                  for (final b in backups)
                    _Row(
                      branch: b,
                      actions: [
                        TextButton(
                          key: ValueKey('hist.backup.restore.${b.name}'),
                          onPressed: () =>
                              restoreBackup(context, ref, projectPath, b.name),
                          child: Text(context.l10n.commonRestore),
                        ),
                        TextButton(
                          key: ValueKey('hist.backup.delete.${b.name}'),
                          onPressed: () async {
                            if (!await _confirm(
                              context,
                              context.l10n.historyDeleteTitle(b.name),
                              context.l10n.historyDeleteBackupBody,
                            )) {
                              return;
                            }
                            if (!context.mounted) return;
                            await _run(
                              context,
                              ref,
                              () => ops.deleteBackup(projectPath, b.name),
                            );
                          },
                          child: Text(context.l10n.commonDelete),
                        ),
                      ],
                    ),
                ],
                if (remote.isNotEmpty) ...[
                  header(context.l10n.historyOnGithub),
                  for (final b in remote) _Row(branch: b, actions: const []),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.branch, required this.actions});
  final BranchInfo branch;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      children: [
        Icon(
          branch.current ? Icons.radio_button_checked : AppIcons.gitBranch,
          size: 15,
          color: branch.current ? HudTheme.accent : kTextDim,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            branch.name,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: kText,
              fontFamily: 'monospace',
              fontWeight: branch.current ? FontWeight.w700 : FontWeight.w400,
            ),
          ),
        ),
        ...actions,
      ],
    ),
  );
}
