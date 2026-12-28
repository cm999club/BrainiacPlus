import 'package:material_ui/material_ui.dart';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/colors.dart';
import '../../../../core/widgets/glass/glass_kit.dart';
import '../../research/context_field.dart';
import '../../research/context_field_store.dart';
import '../../research/context_proposal.dart';
import 'proposal_review_dialog.dart';

/// The notice a project panel shows while a change to its field is waiting
/// for the user: where it came from, how many sources it rests on, and
/// «Rivedi» to see it. Nothing here writes a field — only a click on
/// «Accetta» in the review does.
///
/// Reads the proposals in `initState` and again only when it is pointed at
/// something else (another project, field or skill) or its [reloadToken]
/// changes: a panel rebuilds on every keystroke in its editor, and each
/// rebuild must not scan the proposals folder. A parent that wants a fresh
/// read (after a research ran) changes the token; it must not change the
/// banner's key instead, or a review open behind it loses its banner.
/// Renders nothing when no proposal waits for [field].
class ProposalBanner extends StatefulWidget {
  final String projectPath;
  final ContextField field;

  /// The skill's name, when [field] is [ContextField.skill].
  final String? skill;

  /// Replaces the leading word «Proposta» (the skills panel says
  /// «Nuova skill proposta: nome» for a skill that does not exist yet).
  final String? label;

  /// Called after the field or the proposals changed (accepted, discarded),
  /// so the panel can show what is on disk now.
  final VoidCallback? onChanged;

  /// «Modifica» in the review hands the proposal to the panel, which puts
  /// its text in the editor. Without it the review has no «Modifica».
  final void Function(ContextProposal p)? onEdit;

  /// Space around the banner.
  final EdgeInsetsGeometry margin;

  final ProjectProposalsService proposals;
  final ContextFieldStore store;

  /// Opens a source in the browser; true when it was launched. Defaults to
  /// `launchUrl`. Injected in tests.
  final Future<bool> Function(Uri url)? openUrl;

  /// Anything that changes when the proposals on disk may have: the panels
  /// pass the research's generation. The banner reads again when it differs
  /// from the one it last saw.
  final Object? reloadToken;

  const ProposalBanner({
    super.key,
    required this.projectPath,
    required this.field,
    this.skill,
    this.label,
    this.onChanged,
    this.onEdit,
    this.margin = const EdgeInsets.fromLTRB(12, 0, 12, 8),
    this.proposals = const ProjectProposalsService(),
    this.store = const ContextFieldStore(),
    this.openUrl,
    this.reloadToken,
  });

  @override
  State<ProposalBanner> createState() => _ProposalBannerState();
}

class _ProposalBannerState extends State<ProposalBanner> {
  List<ContextProposal> _proposals = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ProposalBanner old) {
    super.didUpdateWidget(old);
    if (old.projectPath != widget.projectPath ||
        old.field != widget.field ||
        old.skill != widget.skill ||
        old.reloadToken != widget.reloadToken) {
      _load();
    }
  }

  void _load() {
    _proposals = widget.proposals.forField(
      widget.projectPath,
      widget.field,
      skill: widget.skill,
    );
  }

  Future<void> _review() async {
    // Look again first: the one the banner shows may have gone meanwhile.
    setState(_load);
    if (_proposals.isEmpty) return;
    final changed = await reviewProposal(
      context,
      projectPath: widget.projectPath,
      proposal: _proposals.first,
      onEdit: widget.onEdit,
      store: widget.store,
      openUrl: widget.openUrl,
    );
    if (!changed || !mounted) return;
    setState(_load);
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    if (_proposals.isEmpty) return const SizedBox.shrink();
    final p = _proposals.first;
    final more = _proposals.length - 1;
    final words = [
      widget.label ?? context.l10n.propLabel,
      context.l10n.propSources(p.sourceIds.length),
      p.origin == ProposalOrigin.research
          ? context.l10n.propFromResearch
          : context.l10n.propFromAgent,
      _shortDate(p.createdAt),
    ].join(' · ');
    if (GlassPane.of(context)) {
      return GlassNotice(
        text: more > 0 ? '$words · ${context.l10n.propMore(more)}' : words,
        icon: AppIcons.propose,
        color: GlassInk.going,
        action: OutlinedButton(
          key: const Key('proposal-review'),
          onPressed: _review,
          child: Text(context.l10n.propReview),
        ),
      );
    }
    const color = AppColors.systemOrange;
    return Container(
      margin: widget.margin,
      padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          const Icon(Icons.auto_awesome, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              words,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
          ),
          if (more > 0)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Text(
                context.l10n.propMore(more),
                style: const TextStyle(
                  color: AppColors.textTertiary,
                  fontSize: 11,
                ),
              ),
            ),
          TextButton(
            key: const Key('proposal-review'),
            onPressed: _review,
            child: Text(context.l10n.propReview),
          ),
        ],
      ),
    );
  }
}

String _shortDate(DateTime at) {
  final d = at.toLocal();
  return '${d.day.toString().padLeft(2, '0')}/'
      '${d.month.toString().padLeft(2, '0')}';
}

/// The line an editor panel shows when an accepted proposal rewrote the file
/// while the editor held text the user had not saved: the file has the
/// proposal, the editor still has the draft, «Salva» is up to the user.
class ProposalDraftNotice extends StatelessWidget {
  const ProposalDraftNotice({super.key});

  @override
  Widget build(BuildContext context) {
    if (GlassPane.of(context)) {
      return GlassNotice(
        key: const Key('proposal-draft-kept'),
        text: context.l10n.propDraftKept,
        icon: AppIcons.info,
      );
    }
    const color = AppColors.systemOrange;
    return Container(
      key: const Key('proposal-draft-kept'),
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline, size: 16, color: color),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              context.l10n.propDraftKept,
              style: TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}
