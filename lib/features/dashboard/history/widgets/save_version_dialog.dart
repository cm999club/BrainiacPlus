/// «Salva versione» and «Salva e pubblica ↑» (spec 2026-11-10 §2.6, §6.6,
/// §6.7): the files to save with check boxes, secrets out and locked, the
/// message proposed by the local model from the diff.
library;

import '../../../../core/services/service_logo.dart';
import '../../../../core/widgets/service_mark.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/git_history/ai_context.dart';
import '../../../../core/git_history/diff_model.dart';
import '../../../../core/git_history/history_reader.dart';
import '../../../../core/git_history/save_and_update.dart';
import '../../../../core/git_history/time_travel.dart';
import '../../../../core/services/github/gh_client.dart';
import '../../../../core/services/github/gh_publisher.dart';
import '../../widgets/hud/hud_theme.dart';
import '../history_explainer.dart';
import '../history_providers.dart';
import 'history_style.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

Future<void> showSaveVersion(BuildContext context, String path) =>
    showDialog<void>(
      context: context,
      builder: (_) => SaveVersionDialog(projectPath: path),
    );

class SaveVersionDialog extends ConsumerStatefulWidget {
  const SaveVersionDialog({super.key, required this.projectPath});
  final String projectPath;

  @override
  ConsumerState<SaveVersionDialog> createState() => _SaveVersionDialogState();
}

class _SaveVersionDialogState extends ConsumerState<SaveVersionDialog> {
  final _message = TextEditingController();
  final _proposal = ExplainNotifier();
  Set<String>? _ticked;
  bool _busy = false;

  String get _path => widget.projectPath;

  @override
  void initState() {
    super.initState();
    _proposal.addListener((s) {
      if (!mounted) return;
      if (s.status != ExplainStatus.idle) _message.text = s.text.trim();
      setState(() {});
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _propose());
  }

  @override
  void dispose() {
    _message.dispose();
    _proposal.dispose();
    super.dispose();
  }

  Future<void> _propose({bool shorter = false, bool italian = false}) async {
    final reader = ref.read(historyReaderProvider);
    final stats = await reader.files(_path, 'HEAD', kWorkingTree);
    final ticked = _ticked;
    final chosen = [
      for (final s in stats)
        if (ticked == null || ticked.contains(s.path)) s,
    ];
    final diffs = <FileDiff>[];
    for (final s in chosen.take(20)) {
      final d = await reader.fileDiff(_path, 'HEAD', kWorkingTree, s);
      if (d != null) diffs.add(d);
    }
    final style = commitStyleHint(await reader.recentSubjects(_path));
    final context = buildDiffContext(
      subject: '(nuova versione)',
      stats: chosen,
      diffs: diffs,
      totalFiles: chosen.length,
      // commitMessage adds nothing after the context: the whole ceiling.
      limit: kAiContextChars,
    ).text;
    if (!mounted) return;
    final explainer = ref.read(historyExplainerProvider);
    await _proposal.run(
      (cancel) => explainer.commitMessage(
        context,
        style: style,
        shorter: shorter,
        italian: italian,
        cancelToken: cancel,
      ),
    );
  }

  Future<bool> _save(List<WorkingChange> changes) async {
    final paths = [
      for (final c in changes)
        if (!c.secret && (_ticked ?? {}).contains(c.path)) c.path,
    ];
    final o = await ref
        .read(saveAndUpdateProvider)
        .save(_path, paths, _message.text);
    if (!mounted) return false;
    if (o is TravelRefused) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(o.reason)));
      return false;
    }
    refreshHistory(ref, _path);
    return true;
  }

  Future<void> _saveOnly(List<WorkingChange> changes) async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final ok = await _save(changes);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!ok) return;
    Navigator.of(context).pop();
    messenger.showSnackBar(SnackBar(content: Text(l10n.historyVersionSaved)));
  }

  Future<void> _saveAndPublish(List<WorkingChange> changes) async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final nav = Navigator.of(context);
    if (!await _save(changes) || !mounted) {
      if (mounted) setState(() => _busy = false);
      return;
    }
    final publisher = ref.read(historyPublisherProvider);
    final facts = await publisher.inspect(_path, first: false);
    final refusal = publisher.pushRefusal(facts);
    String? login;
    try {
      login = (await ref.read(ghAuthProvider.future)).activeLogin;
    } catch (_) {
      login = null;
    }
    if (!mounted) return;
    if (refusal != null) {
      nav.pop();
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.historySavedNotPublishedWhy(refusal))),
      );
      return;
    }
    final text = describeOutgoing(facts, first: false, login: login);
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Row(
          children: [
            const ServiceMark(logos: [ServiceLogo.github], size: 24, gap: 10),
            Expanded(child: Text(context.l10n.historyPublishTitle)),
          ],
        ),
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.l10n.historyNotNow),
          ),
          FilledButton(
            key: const ValueKey('hist.publish.confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(context.l10n.historyPublish),
          ),
        ],
      ),
    );
    if (!mounted) return;
    nav.pop();
    if (yes != true) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.historySavedNotPublished)),
      );
      return;
    }
    final r = await publisher.push(_path, facts.branch);
    refreshHistory(ref, _path);
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          r.ok ? l10n.historySavedAndPublished : explainPushFailure(r.stderr),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final changes =
        ref.watch(workingChangesProvider(_path)).valueOrNull ?? const [];
    _ticked ??= changes.isEmpty
        ? null
        : {
            for (final c in changes)
              if (!c.secret) c.path,
          };
    final ticked = _ticked ?? const <String>{};
    final s = _proposal.current;
    final canSave =
        !_busy &&
        !s.busy &&
        ticked.isNotEmpty &&
        _message.text.trim().isNotEmpty;

    return AlertDialog(
      title: Text(context.l10n.historySaveVersion),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220),
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final c in changes)
                    Tooltip(
                      message: c.secret
                          ? context.l10n.historySecretNotSaved
                          : c.path,
                      child: CheckboxListTile(
                        key: ValueKey('hist.save.file.${c.path}'),
                        dense: true,
                        value: !c.secret && ticked.contains(c.path),
                        onChanged: c.secret
                            ? null
                            : (v) => setState(() {
                                v == true
                                    ? ticked.add(c.path)
                                    : ticked.remove(c.path);
                              }),
                        title: Text(
                          c.path,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            color: c.secret ? kTextFaint : kText,
                          ),
                        ),
                        secondary: Text(
                          c.untracked
                              ? context.l10n.historyNewFile
                              : c.code.trim(),
                          style: TextStyle(color: kTextDim, fontSize: 11),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('hist.save.message'),
              controller: _message,
              minLines: 2,
              maxLines: 6,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: s.busy
                    ? context.l10n.historyWritingMessage
                    : context.l10n.historyMessage,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: [
                ActionChip(
                  key: const ValueKey('hist.save.rewrite'),
                  label: Text(context.l10n.historyRewrite),
                  onPressed: s.busy ? null : () => _propose(),
                ),
                ActionChip(
                  key: const ValueKey('hist.save.shorter'),
                  label: Text(context.l10n.historyShorter),
                  onPressed: s.busy ? null : () => _propose(shorter: true),
                ),
                ActionChip(
                  key: const ValueKey('hist.save.italian'),
                  label: Text(context.l10n.historyInItalian),
                  onPressed: s.busy ? null : () => _propose(italian: true),
                ),
                if (s.busy)
                  TextButton(
                    onPressed: _proposal.stop,
                    child: Text(context.l10n.commonStop),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.commonCancel),
        ),
        OutlinedButton(
          key: const ValueKey('hist.save.publish'),
          onPressed: canSave ? () => _saveAndPublish(changes) : null,
          child: Text(context.l10n.historySaveAndPublish),
        ),
        FilledButton(
          key: const ValueKey('hist.save.ok'),
          style: FilledButton.styleFrom(
            backgroundColor: HudTheme.accent,
            foregroundColor: HudTheme.background,
          ),
          onPressed: canSave ? () => _saveOnly(changes) : null,
          child: Text(context.l10n.historySaveVersion),
        ),
      ],
    );
  }
}
