/// The three ways back in time and the way to the present (spec
/// 2026-11-10 §2.4, §6.3, §6.5, §6.6). None of them is confirmed by
/// voice: they are clicks only.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/git_history/branch_ops.dart';
import '../../../../core/git_history/diff_model.dart';
import '../../../../core/git_history/history_log.dart';
import '../../../../core/git_history/time_travel.dart';
import '../../../../core/git_history/time_travel_state.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart';
import '../../../connections/connections_screen.dart' show CommandBox;
import '../../widgets/hud/hud_theme.dart';
import '../history_providers.dart';
import 'diff_view.dart';
import 'history_style.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

const String kAgentBusyText =
    'Un agente sta lavorando qui: aspetta che finisca o fermalo.';

void _say(BuildContext context, String text, {SnackBarAction? action}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(text),
        action: action,
        duration: Duration(seconds: action == null ? 4 : 10),
      ),
    );
}

/// «Comandi per il terminale»: the commands to look at the repo by hand.
Future<void> showTerminalHelp(BuildContext context, String path) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.historyInTerminal),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(context.l10n.historyInTerminalBody),
            const SizedBox(height: 10),
            CommandBox(command: "cd '$path' && git status"),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(context.l10n.commonClose),
          ),
        ],
      ),
    );

/// Says what an outcome means; true when it went through.
bool reportOutcome(BuildContext context, String path, TravelOutcome o) {
  switch (o) {
    case TravelOk():
      return true;
    case TravelRefused(:final reason):
      _say(context, reason);
    case TravelConflict(:final reason):
      _say(
        context,
        reason,
        action: SnackBarAction(
          label: context.l10n.historyCommands,
          onPressed: () => showTerminalHelp(context, path),
        ),
      );
    case TravelDirty():
      break;
  }
  return false;
}

Future<void> tryVersion(
  BuildContext context,
  WidgetRef ref,
  String path,
  HistoryCommit commit,
) async {
  if (ref.read(projectAgentBusyProvider(path))) {
    _say(context, context.l10n.historyAgentBusy);
    return;
  }
  final o = await ref.read(timeTravelProvider).enter(path, commit.sha);
  if (!context.mounted) return;
  refreshHistory(ref, path);
  reportOutcome(context, path, o);
}

Future<void> returnToPresent(
  BuildContext context,
  WidgetRef ref,
  String path,
  TimeTravelState state,
) async {
  final travel = ref.read(timeTravelProvider);
  var o = await travel.returnToPresent(path);
  if (!context.mounted) return;
  if (o is TravelDirty) {
    final save = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          context.l10n.historyChangedInTrial(
            '${o is TravelDirty ? o.files : 0}',
            shortMoment(state.at),
          ),
        ),
        content: Text(context.l10n.historyChangedInTrialBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.l10n.commonCancel),
          ),
          FilledButton(
            key: const ValueKey('hist.trial.saveDirty'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(context.l10n.historySaveInNewBranch),
          ),
        ],
      ),
    );
    if (save != true || !context.mounted) return;
    o = await travel.returnToPresent(
      path,
      // Two returns in the same minute would ask for the same name.
      saveDirtyAs: await travel.freeBranchName(
        path,
        trialBranchName(DateTime.now()),
      ),
    );
    if (!context.mounted) return;
  }
  refreshHistory(ref, path);
  reportOutcome(context, path, o);
}

/// A name for a new branch, checked while it is typed.
Future<String?> askBranchName(
  BuildContext context, {
  required String title,
  String initial = '',
}) => showDialog<String>(
  context: context,
  builder: (context) => _BranchNameDialog(title: title, initial: initial),
);

class _BranchNameDialog extends StatefulWidget {
  const _BranchNameDialog({required this.title, required this.initial});
  final String title;
  final String initial;

  @override
  State<_BranchNameDialog> createState() => _BranchNameDialogState();
}

class _BranchNameDialogState extends State<_BranchNameDialog> {
  late final _field = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final problem = _field.text.isEmpty ? null : branchNameProblem(_field.text);
    final ok = _field.text.isNotEmpty && problem == null;
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        key: const ValueKey('hist.branchName'),
        controller: _field,
        autofocus: true,
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) {
          if (ok) Navigator.of(context).pop(_field.text);
        },
        decoration: InputDecoration(
          labelText: context.l10n.historyBranchName,
          errorText: problem,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.commonCancel),
        ),
        FilledButton(
          key: const ValueKey('hist.branchName.ok'),
          onPressed: ok ? () => Navigator.of(context).pop(_field.text) : null,
          child: Text(context.l10n.commonCreate),
        ),
      ],
    );
  }
}

Future<void> branchFrom(
  BuildContext context,
  WidgetRef ref,
  String path,
  HistoryCommit commit,
) async {
  final name = await askBranchName(
    context,
    title: context.l10n.historyRestartFrom(commit.subject),
  );
  if (name == null || !context.mounted) return;
  final o = await ref
      .read(branchOpsProvider)
      .create(path, name, from: commit.sha);
  if (!context.mounted) return;
  refreshHistory(ref, path);
  if (reportOutcome(context, path, o)) {
    _say(context, context.l10n.historyOnNewBranch(name));
  }
}

Future<void> keepTrialAsBranch(
  BuildContext context,
  WidgetRef ref,
  String path,
) async {
  final name = await askBranchName(
    context,
    title: context.l10n.historyKeepAsBranch,
  );
  if (name == null || !context.mounted) return;
  final o = await ref.read(timeTravelProvider).keepAsBranch(path, name);
  if (!context.mounted) return;
  refreshHistory(ref, path);
  reportOutcome(context, path, o);
}

Future<void> throwAwayAfter(
  BuildContext context,
  WidgetRef ref,
  String path,
  HistoryCommit commit,
) async {
  final ops = ref.read(branchOpsProvider);
  final p = await ops.previewThrowAway(path, commit.sha);
  if (!context.mounted) return;
  final yes = await roomConfirm(
    context,
    title: context.l10n.historyThrowAwayTitle,
    body: context.l10n.historyThrowAwayBody(
      commit.subject,
      '${p.commits}',
      '${p.files}',
    ),
    detail: p.published.isEmpty
        ? null
        : Text(
            context.l10n.historyAlreadyPublished,
            style: TextStyle(color: HudTheme.amber),
          ),
    go: RoomAction(
      key: const ValueKey('hist.throwAway.confirm'),
      label: context.l10n.historyThrowAway,
      tone: RoomActionTone.danger,
      onPressed: () {},
    ),
  );
  if (yes != true || !context.mounted) return;
  final result = await ops.throwAwayAfter(path, commit.sha);
  if (!context.mounted) return;
  refreshHistory(ref, path);
  final backup = result.backup;
  if (backup == null) {
    _say(context, result.refusal ?? kThrowAwayDirty);
    return;
  }
  _say(
    context,
    context.l10n.historyDoneBackup(backup),
    action: SnackBarAction(
      label: context.l10n.commonCancel,
      onPressed: () => restoreBackup(context, ref, path, backup),
    ),
  );
}

Future<void> restoreBackup(
  BuildContext context,
  WidgetRef ref,
  String path,
  String backup,
) async {
  final yes = await roomConfirm(
    context,
    title: context.l10n.historyRestoreBackupTitle,
    body: context.l10n.historyRestoreBackupBody(backup),
    keepLabel: context.l10n.commonNo,
    keepKey: const ValueKey('hist.restore.no'),
    go: RoomAction(
      key: const ValueKey('hist.restore.confirm'),
      label: context.l10n.commonRestore,
      tone: RoomActionTone.primary,
      onPressed: () {},
    ),
  );
  if (yes != true || !context.mounted) return;
  final o = await ref.read(branchOpsProvider).restoreBackup(path, backup);
  if (!context.mounted) return;
  refreshHistory(ref, path);
  reportOutcome(context, path, o);
}

/// «Vedi» a set-aside change: its patch in the diff view, read-only.
Future<void> showStashChanges(
  BuildContext context,
  WidgetRef ref,
  String path,
  AppStash stash,
) async {
  final patch = await ref.read(timeTravelProvider).showStash(path, stash.sha);
  if (!context.mounted) return;
  final diffs = parseUnifiedDiff(patch);
  if (diffs.isEmpty) {
    _say(context, context.l10n.historyCantReadStash);
    return;
  }
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => DiffScreen(
        projectPath: path,
        title: context.l10n.historyStashed,
        from: '',
        to: '',
        files: const [],
        preloaded: diffs,
      ),
    ),
  );
}

/// The amber strip while a version is being tried.
class TrialBanner extends StatelessWidget {
  const TrialBanner({
    super.key,
    required this.state,
    required this.onReturn,
    required this.onKeep,
  });
  final TimeTravelState state;
  final VoidCallback onReturn;
  final VoidCallback onKeep;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Container(
      key: const ValueKey('hist.trial.banner'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: HudTheme.amber.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HudTheme.amber.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(AppIcons.history, color: HudTheme.amber, size: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  context.l10n.historyTrialBanner(shortMoment(state.at)),
                  style: const TextStyle(color: kText),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 6,
            runSpacing: 6,
            children: [
              TextButton(
                key: const ValueKey('hist.trial.keep'),
                onPressed: onKeep,
                child: Text(context.l10n.historyKeepIt),
              ),
              FilledButton(
                key: const ValueKey('hist.trial.return'),
                style: FilledButton.styleFrom(
                  backgroundColor: HudTheme.amber,
                  foregroundColor: HudTheme.background,
                ),
                onPressed: onReturn,
                child: Text(context.l10n.historyBackToPresent),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

/// «Modifiche messe da parte»: the app's own stashes, with «Riapplica» and
/// «Vedi». Stashes the app did not make never show here.
class SetAsideList extends ConsumerWidget {
  const SetAsideList({super.key, required this.projectPath});
  final String projectPath;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stashes =
        ref.watch(appStashesProvider(projectPath)).valueOrNull ?? const [];
    if (stashes.isEmpty) return const SizedBox.shrink();
    return Container(
      key: const ValueKey('hist.stashes'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: kSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HudTheme.amber.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.l10n.historyStashed,
            style: TextStyle(
              color: HudTheme.amber,
              fontWeight: FontWeight.w600,
            ),
          ),
          for (final s in stashes)
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${_kind(context, s.message)} · ${shortMoment(s.at)}',
                    style: TextStyle(color: kTextDim),
                  ),
                ),
                TextButton(
                  key: ValueKey('hist.stash.show.${s.sha}'),
                  onPressed: () =>
                      showStashChanges(context, ref, projectPath, s),
                  child: Text(context.l10n.historySee),
                ),
                TextButton(
                  key: ValueKey('hist.stash.reapply.${s.sha}'),
                  onPressed: () async {
                    final o = await ref
                        .read(timeTravelProvider)
                        .reapply(projectPath, s.sha);
                    if (!context.mounted) return;
                    refreshHistory(ref, projectPath);
                    reportOutcome(context, projectPath, o);
                  },
                  child: Text(context.l10n.historyReapply),
                ),
              ],
            ),
        ],
      ),
    );
  }

  static String _kind(BuildContext context, String message) {
    if (message.contains(':time-travel:')) {
      return context.l10n.historyStashedForTrial;
    }
    if (message.contains(':switch:')) {
      return context.l10n.historyStashedForSwitch;
    }
    return context.l10n.historyStashedPlain;
  }
}
