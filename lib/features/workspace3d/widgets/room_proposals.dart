import 'dart:async';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../agent/agent_ops.dart';
import '../agent/room_proposal.dart';
import '../providers/room_agent_provider.dart';
import '../providers/workspace_scene_provider.dart';
import '../scene/layers.dart';
import '../scene/validator.dart';
import 'room_dialog.dart';

/// «Proposte»: quello che l'agente ha proposto per la stanza, da accettare
/// o rifiutare, e sotto i contributi già accettati, da spegnere o togliere.
/// Niente dell'agente entra nella stanza senza passare di qui.
Future<void> showRoomProposals(BuildContext context) =>
    showRoomDialog<void>(context, builder: (_) => const _Proposals());

class _Proposals extends ConsumerStatefulWidget {
  const _Proposals();

  @override
  ConsumerState<_Proposals> createState() => _ProposalsState();
}

class _ProposalsState extends ConsumerState<_Proposals> {
  /// L'ultimo esito, o perché una cosa non si è potuta fare.
  String? _status;
  bool _statusBad = false;
  bool _busy = false;

  void _say(String words, {bool bad = false}) {
    if (!mounted) return;
    setState(() {
      _status = words;
      _statusBad = bad;
    });
    roomSay(context, words);
  }

  Future<void> _run(
    Future<List<SceneIssue>> Function() job,
    String done, {
    String? thenRemove,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    final l10n = context.l10n;
    List<SceneIssue> issues;
    try {
      issues = await job();
      if (issues.isEmpty && thenRemove != null) {
        await ref.read(roomProposalsProvider.notifier).remove(thenRemove);
      }
    } catch (e) {
      issues = [SceneIssue(null, '$e')];
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (issues.isEmpty) {
      _say(done);
    } else {
      _say(l10n.w3ProposalRefused('${issues.first}'), bad: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final proposals = ref.watch(roomProposalsProvider);
    final view = ref.watch(workspaceSceneProvider);
    final scene = ref.read(workspaceSceneProvider.notifier);
    final off = view.readOnly || view.loading || _busy;
    return RoomDialog(
      title: l10n.w3Proposals,
      subtitle: l10n.w3ProposalsIntro,
      size: RoomDialogSize.wide,
      body: [
        if (_status case final status?)
          roomNote(
            status,
            key: const ValueKey('workspace3d.proposals.status'),
            color: _statusBad ? HudTheme.amber : HudTheme.ok,
          ),
        if (proposals.isEmpty)
          roomNote(
            l10n.w3NoProposals,
            key: const ValueKey('workspace3d.proposals.none'),
          ),
        for (final p in proposals)
          _ProposalCard(
            key: ValueKey('workspace3d.proposal.${p.id}'),
            proposal: p,
            before: view.scene,
            // Ricontrollata a ogni disegno: la stanza può essere cambiata
            // da quando l'agente l'ha scritta.
            issues: view.loading ? const [] : scene.checkAgent(p.ops),
            onAccept: off
                ? null
                : () => unawaited(
                    _run(
                      () => scene.acceptProposal(p),
                      l10n.w3ProposalAccepted,
                      thenRemove: p.id,
                    ),
                  ),
            onReject: _busy
                ? null
                : () => unawaited(
                    _run(
                      () async => const [],
                      l10n.w3ProposalRejected,
                      thenRemove: p.id,
                    ),
                  ),
          ),
        if (view.agentLayers.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
            child: Text(
              l10n.w3Contributions,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          for (final layer in view.agentLayers)
            _LayerRow(
              key: ValueKey('workspace3d.layer.${layer.id}'),
              layer: layer,
              onToggle: off
                  ? null
                  : (on) => unawaited(
                      _run(
                        () => scene.setLayerEnabled(layer.id, on),
                        on ? l10n.w3ContributionOn : l10n.w3ContributionOff,
                      ),
                    ),
              onDrop: off
                  ? null
                  : () => unawaited(
                      _run(
                        () => scene.dropLayer(layer.id),
                        l10n.w3ContributionDropped,
                      ),
                    ),
            ),
        ],
      ],
    );
  }
}

String _modelOf(String model, AppLocalizations l10n) => model.trim().isEmpty
    ? l10n.w3ProposalFromAgent
    : l10n.w3ProposalFrom(model);

BoxDecoration _cardBox() => BoxDecoration(
  color: Colors.white.withValues(alpha: 0.05),
  borderRadius: BorderRadius.circular(12),
  border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
);

class _ProposalCard extends StatelessWidget {
  final RoomProposal proposal;
  final ResolvedScene before;
  final List<SceneIssue> issues;
  final VoidCallback? onAccept;
  final VoidCallback? onReject;

  const _ProposalCard({
    super.key,
    required this.proposal,
    required this.before,
    required this.issues,
    required this.onAccept,
    required this.onReject,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final stale = issues.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
      child: DecoratedBox(
        decoration: _cardBox(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                proposal.rationale.isEmpty
                    ? l10n.w3ChangesN(proposal.ops.length)
                    : proposal.rationale,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  height: 1.3,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${_modelOf(proposal.model, l10n)} · '
                '${l10n.w3ChangesN(proposal.ops.length)}',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.72),
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 8),
              for (final op in proposal.ops)
                Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 3, right: 8),
                        child: Icon(
                          AppIcons.sparkles,
                          size: 12,
                          color: HudTheme.violetSoft,
                        ),
                      ),
                      Expanded(
                        child: Text(
                          agentOpLine(op, before),
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.85),
                            fontSize: 13,
                            height: 1.3,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              if (stale)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    l10n.w3ProposalStale('${issues.first}'),
                    key: ValueKey('workspace3d.proposal.${proposal.id}.stale'),
                    style: const TextStyle(
                      color: HudTheme.amber,
                      fontSize: 12,
                      height: 1.3,
                    ),
                  ),
                ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    key: ValueKey('workspace3d.proposal.${proposal.id}.reject'),
                    onPressed: onReject,
                    child: Text(l10n.w3ProposalReject),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    key: ValueKey('workspace3d.proposal.${proposal.id}.accept'),
                    onPressed: stale ? null : onAccept,
                    icon: const Icon(AppIcons.check, size: 16),
                    label: Text(l10n.w3ProposalAccept),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LayerRow extends StatelessWidget {
  final SceneLayer layer;
  final ValueChanged<bool>? onToggle;
  final VoidCallback? onDrop;

  const _LayerRow({
    super.key,
    required this.layer,
    required this.onToggle,
    required this.onDrop,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final model = switch (layer.origin) {
      AgentOrigin(:final model) => model,
      _ => '',
    };
    final title = layer.reason.isEmpty
        ? l10n.w3ChangesN(layer.ops.length)
        : layer.reason;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 4, 6),
      child: DecoratedBox(
        decoration: _cardBox(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                    ),
                    Text(
                      '${_modelOf(model, l10n)} · '
                      '${l10n.w3ChangesN(layer.ops.length)}',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.72),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              Semantics(
                label: l10n.w3ContributionShow(title),
                child: Switch(
                  key: ValueKey('workspace3d.layer.${layer.id}.on'),
                  value: layer.enabled,
                  onChanged: onToggle,
                ),
              ),
              IconButton(
                key: ValueKey('workspace3d.layer.${layer.id}.drop'),
                tooltip: l10n.w3ContributionDrop,
                onPressed: onDrop,
                icon: const Icon(AppIcons.delete, size: 16),
                color: Colors.white.withValues(alpha: 0.8),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
