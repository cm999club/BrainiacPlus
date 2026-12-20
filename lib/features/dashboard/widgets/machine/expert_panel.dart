import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../ai_assistant/widgets/chat/markdown_text.dart';
import '../../../../core/l10n/l10n.dart';
import '../../controllers/machine_expert_provider.dart';
import '../../machine/machine_expert.dart';
import '../../machine/machine_part.dart';
import '../hud/hud_theme.dart';
import 'machine_page.dart';

/// The expert of one part, on its page: ask, read while it arrives, stop,
/// redo, copy, hand to an agent — and see what the model was shown.
class MachineExpertPanel extends ConsumerWidget {
  final MachinePart part;

  const MachineExpertPanel({super.key, required this.part});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(machineExpertProvider(part));
    final notifier = ref.read(machineExpertProvider(part).notifier);

    return MachineSection(
      title: context.l10n.machineExpertTitle(part.name, expertTitle(part)),
      trailing: state.busy
          ? TextButton.icon(
              onPressed: notifier.stop,
              icon: const Icon(LucideIcons.circleStop, size: 15),
              label: Text(context.l10n.machineStop),
              style: TextButton.styleFrom(foregroundColor: MachineText.muted),
            )
          : null,
      child: MachinePanel(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (state.status == ExpertStatus.idle)
              _Intro(part: part)
            else ...[
              _StatusLine(state: state, part: part),
              if (state.report.isNotEmpty) ...[
                const SizedBox(height: 14),
                MarkdownText(
                  state.report,
                  color: MachineText.primary,
                  fontSize: 14,
                ),
              ],
              if (state.error != null) ...[
                const SizedBox(height: 10),
                Text(
                  state.error!,
                  style: const TextStyle(color: HudTheme.danger, fontSize: 13),
                ),
              ],
              if (state.snapshot != null) ...[
                const SizedBox(height: 12),
                _ShownToModel(text: state.snapshot!.toText()),
              ],
            ],
            const SizedBox(height: 14),
            _Buttons(part: part, state: state),
          ],
        ),
      ),
    );
  }
}

class _Intro extends StatelessWidget {
  final MachinePart part;

  const _Intro({required this.part});

  @override
  Widget build(BuildContext context) {
    return Text(
      context.l10n.machineExpertIntro(part.name, part.phrase),
      style: TextStyle(color: MachineText.muted, fontSize: 13.5, height: 1.45),
    );
  }
}

class _StatusLine extends StatelessWidget {
  final MachineExpertState state;
  final MachinePart part;

  const _StatusLine({required this.state, required this.part});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final verdict = state.verdict;
    final (label, color) = switch (verdict) {
      ExpertVerdict.fine => (l10n.machineVerdictFine, HudTheme.ok),
      ExpertVerdict.look => (l10n.machineVerdictLook, HudTheme.amber),
      ExpertVerdict.urgent => (l10n.machineVerdictUrgent, HudTheme.danger),
      ExpertVerdict.unknown => (null, MachineText.muted),
    };
    final status = switch (state.status) {
      ExpertStatus.collecting => l10n.machineExpertReading(
        part.name,
        'Leggo ${part.phrase}…',
      ),
      ExpertStatus.thinking =>
        state.report.isEmpty
            ? l10n.machineModelReading
            : l10n.machineModelWriting,
      ExpertStatus.done => l10n.machineAnalysisDone,
      ExpertStatus.stopped => l10n.machineAnalysisStopped,
      ExpertStatus.failed => l10n.machineAnalysisFailed,
      ExpertStatus.idle => '',
    };
    return Row(
      children: [
        if (label != null) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: color.withValues(alpha: 0.5)),
            ),
            child: Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 12),
        ],
        if (state.busy) ...[
          const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: HudTheme.accent,
            ),
          ),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Text(
            status,
            style: TextStyle(color: MachineText.muted, fontSize: 13),
          ),
        ),
      ],
    );
  }
}

class _ShownToModel extends StatelessWidget {
  final String text;

  const _ShownToModel({required this.text});

  @override
  Widget build(BuildContext context) {
    // Its own transparent Material: the tile paints its ink on the nearest
    // one, and the panel's coloured box would hide it (a debug assertion).
    return Material(
      type: MaterialType.transparency,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: 8),
          iconColor: MachineText.muted,
          collapsedIconColor: MachineText.muted,
          title: Text(
            context.l10n.machineShownToModel,
            style: TextStyle(color: MachineText.muted, fontSize: 13),
          ),
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(10),
              ),
              child: SelectableText(
                text,
                style: TextStyle(
                  color: MachineText.muted,
                  fontFamily: 'monospace',
                  fontSize: 12,
                  height: 1.4,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Buttons extends ConsumerWidget {
  final MachinePart part;
  final MachineExpertState state;

  const _Buttons({required this.part, required this.state});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(machineExpertProvider(part).notifier);
    final first = state.status == ExpertStatus.idle;
    return Wrap(
      spacing: 10,
      runSpacing: 8,
      children: [
        FilledButton.icon(
          onPressed: state.busy ? null : notifier.analyze,
          icon: Icon(
            first ? LucideIcons.shieldCheck : LucideIcons.refreshCw,
            size: 16,
          ),
          label: Text(
            first
                ? context.l10n.machineAnalyzePart(
                    part.name,
                    'Analizza ${part.phrase}',
                  )
                : context.l10n.machineRedoAnalysis,
          ),
          style: FilledButton.styleFrom(backgroundColor: HudTheme.accent),
        ),
        if (state.report.isNotEmpty && !state.busy)
          OutlinedButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: state.report));
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(context.l10n.machineReportCopied)),
              );
            },
            icon: const Icon(LucideIcons.copy, size: 16),
            label: Text(context.l10n.machineCopyReport),
            style: OutlinedButton.styleFrom(
              foregroundColor: MachineText.primary,
            ),
          ),
        InvestigateButton(part: part),
      ],
    );
  }
}

/// «Fai indagare un agente»: plan mode, read-only; says where to follow it.
class InvestigateButton extends ConsumerStatefulWidget {
  final MachinePart part;

  const InvestigateButton({super.key, required this.part});

  @override
  ConsumerState<InvestigateButton> createState() => _InvestigateButtonState();
}

class _InvestigateButtonState extends ConsumerState<InvestigateButton> {
  bool _sending = false;

  Future<void> _send() async {
    setState(() => _sending = true);
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    try {
      await ref.read(machineInvestigationProvider)(widget.part);
      messenger.showSnackBar(
        SnackBar(
          content: Text(l10n.machineAgentInvestigating),
          duration: const Duration(seconds: 4),
        ),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(l10n.machineAgentFailed('$e')),
          backgroundColor: HudTheme.danger,
        ),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: _sending ? null : _send,
      icon: _sending
          ? const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(LucideIcons.bot, size: 16),
      label: Text(context.l10n.machineInvestigate),
      style: OutlinedButton.styleFrom(foregroundColor: MachineText.primary),
    );
  }
}
