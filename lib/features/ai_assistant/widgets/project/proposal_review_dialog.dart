import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/theme/colors.dart';
import '../../../../core/widgets/diff_view.dart';
import '../../research/context_field.dart';
import '../../research/context_field_store.dart';
import '../../research/context_proposal.dart';
import '../../../../core/utils/line_diff.dart';
import '../../research/project_sources_service.dart';

/// What the user chose in the review.
enum ProposalChoice { accept, edit, discard }

/// Opens the review of [proposal] and carries out what the user chooses:
/// accept (the field is written and the proposal goes), discard (the
/// proposal and the sources only it cited go), or hand it to [onEdit]. A
/// field that cannot be written keeps the proposal and says so. True when
/// the field or the proposals changed on disk.
Future<bool> reviewProposal(
  BuildContext context, {
  required String projectPath,
  required ContextProposal proposal,
  void Function(ContextProposal p)? onEdit,
  ContextFieldStore store = const ContextFieldStore(),
  ProjectSourcesService sources = const ProjectSourcesService(),
  Future<bool> Function(Uri url)? openUrl,
}) async {
  final choice = await showProposalReview(
    context,
    projectPath: projectPath,
    proposal: proposal,
    canEdit: onEdit != null,
    store: store,
    sources: sources,
    openUrl: openUrl,
  );
  switch (choice) {
    case null:
      return false;
    case ProposalChoice.edit:
      if (context.mounted) onEdit?.call(proposal);
      return false;
    case ProposalChoice.discard:
      if (store.discard(projectPath, proposal)) return true;
      if (context.mounted) {
        _say(context, context.l10n.prDiscardFailed);
      }
      return false;
    case ProposalChoice.accept:
      if (store.accept(projectPath, proposal)) return true;
      if (context.mounted) {
        _say(context, context.l10n.prWriteFailed);
      }
      return false;
  }
}

void _say(BuildContext context, String message) => ScaffoldMessenger.maybeOf(
  context,
)?.showSnackBar(SnackBar(content: Text(message)));

/// «Modifica» on an editor that holds text the user has not saved: asks
/// before the proposal takes its place. True only on «Sostituisci».
Future<bool> confirmReplaceDraft(BuildContext context) async {
  final replace = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      content: Text(context.l10n.prReplaceDraft),
      actions: [
        TextButton(
          key: const Key('replace-draft-cancel'),
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(context.l10n.commonCancel),
        ),
        FilledButton(
          key: const Key('replace-draft-confirm'),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(context.l10n.envReplace),
        ),
      ],
    ),
  );
  return replace ?? false;
}

/// The review dialog: the line diff against the field as it is now, why,
/// and the sources. It only reports the choice; [reviewProposal] acts on it.
Future<ProposalChoice?> showProposalReview(
  BuildContext context, {
  required String projectPath,
  required ContextProposal proposal,
  bool canEdit = false,
  ContextFieldStore store = const ContextFieldStore(),
  ProjectSourcesService sources = const ProjectSourcesService(),
  Future<bool> Function(Uri url)? openUrl,
}) => showDialog<ProposalChoice>(
  context: context,
  builder: (_) => _ProposalReviewDialog(
    projectPath: projectPath,
    proposal: proposal,
    canEdit: canEdit,
    store: store,
    sources: sources,
    openUrl: openUrl,
  ),
);

/// Whether [diff] removes more than half of the lines of [now] that hold
/// text (blank lines do not count: a spaced-out field is not a long one).
bool _removesMoreThanHalf(String now, List<DiffLine> diff) {
  final held = now.split('\n').where((l) => l.trim().isNotEmpty).length;
  if (held == 0) return false;
  final removed = diff
      .where((l) => l.op == DiffOp.removed && l.text.trim().isNotEmpty)
      .length;
  return removed * 2 > held;
}

class _ProposalReviewDialog extends StatefulWidget {
  final String projectPath;
  final ContextProposal proposal;
  final bool canEdit;
  final ContextFieldStore store;
  final ProjectSourcesService sources;
  final Future<bool> Function(Uri url)? openUrl;

  const _ProposalReviewDialog({
    required this.projectPath,
    required this.proposal,
    required this.canEdit,
    required this.store,
    required this.sources,
    required this.openUrl,
  });

  @override
  State<_ProposalReviewDialog> createState() => _ProposalReviewDialogState();
}

class _ProposalReviewDialogState extends State<_ProposalReviewDialog> {
  late final bool _stale;

  /// The proposal drops more than half of the lines that hold text now.
  late final bool _dropsMost;
  late final List<DiffLine> _diff;

  /// The cited sources in citation order; null for one that left the
  /// registry, so the numbers still match the `[n]` in the rationale.
  late final List<ProjectSource?> _cited;
  bool _linkFailed = false;

  @override
  void initState() {
    super.initState();
    final p = widget.proposal;
    _stale = widget.store.changedSince(widget.projectPath, p);
    final now = widget.store.read(widget.projectPath, p.field, skill: p.skill);
    // Against what accept will write, not what the proposal says: a plan is
    // normalised (and keeps the steps done since), a description cut.
    final lines = textDiff(
      now,
      widget.store.textToWrite(p.field, p.content, current: now),
    );
    _dropsMost = _removesMoreThanHalf(now, lines);
    _diff = lines;
    final registry = {
      for (final s in widget.sources.list(widget.projectPath)) s.id: s,
    };
    _cited = [for (final id in p.sourceIds) registry[id]];
  }

  static Future<bool> _launch(Uri url) =>
      launchUrl(url, mode: LaunchMode.externalApplication);

  /// Opens the page in the browser, over http(s) only: a registry file can
  /// hold any string, and `file:` or an app scheme must not be launched.
  Future<void> _open(ProjectSource source) async {
    final uri = Uri.tryParse(source.url);
    var opened = false;
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
      try {
        opened = await (widget.openUrl ?? _launch)(uri);
      } catch (_) {
        // Reported below, like a refusal.
      }
    }
    if (!mounted) return;
    setState(() => _linkFailed = !opened);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.proposal;
    final title = p.field == ContextField.skill && p.skill != null
        ? context.l10n.prTitleSkill(p.skill!)
        : context.l10n.prTitleField(p.field.label);
    return AlertDialog(
      scrollable: true,
      title: Row(
        children: [
          const Icon(
            Icons.auto_awesome,
            size: 18,
            color: AppColors.systemOrange,
          ),
          const SizedBox(width: 8),
          Flexible(child: Text(title, style: const TextStyle(fontSize: 16))),
        ],
      ),
      // A fixed width: the dialog does not jump around with the longest line.
      // No ListView in here: the dialog asks its content for intrinsic
      // sizes, which a viewport cannot answer.
      content: SizedBox(
        width: 720,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_stale) _staleWarning(),
            if (_dropsMost) _removalWarning(),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(
                    color: AppColors.systemGray.withValues(alpha: 0.4),
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: DiffView(_diff),
                ),
              ),
            ),
            if (p.rationale.trim().isNotEmpty) ...[
              _heading(context.l10n.prReason),
              Text(p.rationale, style: const TextStyle(fontSize: 13)),
            ],
            if (_cited.isNotEmpty) ...[
              _heading(context.l10n.prSources),
              for (var i = 0; i < _cited.length; i++) _sourceRow(i, _cited[i]),
              if (_linkFailed)
                Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text(
                    context.l10n.prLinkFailed,
                    style: TextStyle(color: AppColors.systemRed, fontSize: 12),
                  ),
                ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('proposal-discard'),
          onPressed: () => Navigator.of(context).pop(ProposalChoice.discard),
          child: Text(context.l10n.unsavedDiscard),
        ),
        if (widget.canEdit)
          TextButton(
            key: const Key('proposal-edit'),
            onPressed: () => Navigator.of(context).pop(ProposalChoice.edit),
            child: Text(context.l10n.commonEdit),
          ),
        FilledButton(
          key: const Key('proposal-accept'),
          onPressed: () => Navigator.of(context).pop(ProposalChoice.accept),
          child: Text(context.l10n.prAccept),
        ),
      ],
    );
  }

  Widget _staleWarning() =>
      _warning(const Key('proposal-stale-warning'), context.l10n.prStale);

  Widget _removalWarning() =>
      _warning(const Key('proposal-removal-warning'), context.l10n.prRemoves);

  Widget _warning(Key key, String text) {
    const color = AppColors.systemOrange;
    return Container(
      key: key,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          const Icon(Icons.warning_amber_rounded, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 12))),
        ],
      ),
    );
  }

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 4),
    child: Text(
      text,
      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
    ),
  );

  Widget _sourceRow(int i, ProjectSource? source) {
    if (source == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Text(
          context.l10n.prSourceGone('${i + 1}'),
          style: const TextStyle(color: AppColors.textTertiary, fontSize: 12),
        ),
      );
    }
    final host = Uri.tryParse(source.url)?.host ?? '';
    final name = source.title.isEmpty ? source.url : source.title;
    return InkWell(
      onTap: () => _open(source),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Text(
          host.isEmpty ? '[${i + 1}] $name' : '[${i + 1}] $name — $host',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: AppColors.systemBlue,
            fontSize: 12,
            decoration: TextDecoration.underline,
          ),
        ),
      ),
    );
  }
}
