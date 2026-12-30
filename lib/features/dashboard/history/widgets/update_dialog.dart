/// «Aggiorna» (spec 2026-11-10 §6.7): shows what would arrive
/// and moves only when nothing has to be rewritten.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/git_history/save_and_update.dart';
import '../../widgets/hud/hud_theme.dart';
import '../history_providers.dart';
import 'go_back_actions.dart';
import 'history_style.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

Future<void> showUpdate(BuildContext context, String path) => showDialog<void>(
  context: context,
  builder: (_) => UpdateDialog(projectPath: path),
);

class UpdateDialog extends ConsumerStatefulWidget {
  const UpdateDialog({super.key, required this.projectPath});
  final String projectPath;

  @override
  ConsumerState<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends ConsumerState<UpdateDialog> {
  UpdatePreview? _p;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _read();
  }

  Future<void> _read() async {
    final p = await ref
        .read(saveAndUpdateProvider)
        .previewUpdate(widget.projectPath);
    if (mounted) setState(() => _p = p);
  }

  Future<void> _update() async {
    setState(() => _busy = true);
    final o = await ref
        .read(saveAndUpdateProvider)
        .fastForward(widget.projectPath);
    if (!mounted) return;
    refreshHistory(ref, widget.projectPath);
    Navigator.of(context).pop();
    if (reportOutcome(context, widget.projectPath, o)) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.l10n.historyUpdated)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _p;
    final online = ref.watch(onlinePlaceProvider(widget.projectPath));
    final canUpdate =
        p != null &&
        !p.noUpstream &&
        !p.upToDate &&
        !p.diverged &&
        p.error == null &&
        !_busy;
    return AlertDialog(
      title: Text(
        online == null
            ? context.l10n.historyUpdatePlain
            : context.l10n.historyUpdateFrom(online.name),
      ),
      content: SizedBox(
        width: 520,
        child: p == null
            ? Text(context.l10n.historyAskingServer)
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (p.error != null)
                    Text(
                      p.error!,
                      style: const TextStyle(color: HudTheme.amber),
                    )
                  else if (p.noUpstream)
                    Text(context.l10n.historyNoUpstream)
                  else if (p.diverged) ...[
                    const Text(kDivergedText),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: () =>
                          showTerminalHelp(context, widget.projectPath),
                      child: Text(context.l10n.historyTerminalCommands),
                    ),
                  ] else if (p.upToDate)
                    Text(context.l10n.historyUpToDate)
                  else ...[
                    Text(context.l10n.historyIncoming(p.incoming.length)),
                    const SizedBox(height: 6),
                    for (final c in p.incoming.take(12))
                      Row(
                        children: [
                          AuthorBadge(c, size: 18),
                          const SizedBox(width: 8),
                          Expanded(child: Text(c.subject)),
                        ],
                      ),
                    if (p.thrownAway.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(
                        context.l10n.historyThrownAwayBack,
                        style: TextStyle(color: HudTheme.amber),
                      ),
                    ],
                  ],
                ],
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(
            canUpdate ? context.l10n.commonCancel : context.l10n.commonClose,
          ),
        ),
        if (canUpdate)
          FilledButton(
            key: const ValueKey('hist.update.ok'),
            onPressed: _update,
            child: Text(
              p.thrownAway.isNotEmpty
                  ? context.l10n.historyBringThemBack
                  : context.l10n.historyUpdate,
            ),
          ),
      ],
    );
  }
}
