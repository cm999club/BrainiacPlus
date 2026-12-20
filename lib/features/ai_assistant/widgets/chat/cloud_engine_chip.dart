/// What the chat says about a project's cloud engine (spec
/// 2026-11-20-cloud-engine-keys, §6.9-6.10): the chip in the header (the
/// service's logo, the model, «cloud» and the month's spend) and, when a
/// call met the monthly cap, the card that asks what to do.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/services/cloud/cloud_engine_store.dart';
import '../../../../core/services/cloud/cloud_errors.dart';
import '../../../../core/services/cloud/cloud_provider.dart';
import '../../../../core/services/cloud/cloud_spend_ledger.dart';
import '../../../../core/services/service_logo.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/glassmorphism.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart';
import '../../../../core/widgets/service_mark.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../settings/providers/cloud_engine_providers.dart';
import '../../controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The name the person knows the service by, in «Questo progetto usa …».
String _productOf(CloudProviderId id) => switch (id) {
  CloudProviderId.anthropic => 'Claude',
  CloudProviderId.openai => 'OpenAI',
  CloudProviderId.gemini => 'Gemini',
  CloudProviderId.openrouter => 'OpenRouter',
  CloudProviderId.meta => 'Meta Muse',
};

/// `claude-opus-5-5 · cloud · 3,40 / 20,00 $`; nothing outside a cloud
/// project. Amber from the 80 % of the cap.
class CloudEngineChip extends ConsumerWidget {
  const CloudEngineChip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final project = ref.watch(activeProjectProvider);
    final engine = ref.watch(projectCloudEngineProvider(project));
    if (project == null || engine == null) return const SizedBox.shrink();
    final spent = ref.watch(projectMonthSpendProvider(project));
    final state = budgetState(spentUsd: spent, capUsd: engine.capUsd);
    final color = state == BudgetState.ok
        ? HudTheme.violetSoft
        : HudTheme.amber;
    final logo = cloudServiceLogo(engine.provider);
    return Tooltip(
      message: context.l10n.cloudChipTooltip(_productOf(engine.provider)),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: color.withValues(alpha: 0.55)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (logo != null) ...[
              ServiceMark(logos: [logo], size: 14),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(
                '${engine.model} · cloud · ${formatUsd(spent)} / '
                '${formatUsd(engine.capUsd)} \$',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: color,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Above the composer when a call of the open project met its cap: raise
/// the cap, go local until the first of the month, or stop. Never a silent
/// hand-over to the local engine: spending is the person's decision.
class CloudCapCard extends ConsumerWidget {
  const CloudCapCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final project = ref.watch(activeProjectProvider);
    final notice = project == null
        ? null
        : ref.watch(
            cloudCapNoticesProvider.select(
              (all) => all[CloudEngineStore.keyFor(project)],
            ),
          );
    if (project == null || notice == null) return const SizedBox.shrink();
    // Read now, used after a dialog: the card may be gone when it closes.
    final container = ProviderScope.containerOf(context, listen: false);
    final reached = CloudCapReached(
      capUsd: notice.capUsd,
      spentUsd: notice.spentUsd,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: GlassCard(
        padding: const EdgeInsets.all(12),
        border: Border.all(color: HudTheme.amber.withValues(alpha: 0.55)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(AppIcons.warning, size: 16, color: HudTheme.amber),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    reached.message,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              context.l10n.cloudCapNotice(formatUsd(notice.spentUsd)),
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                FilledButton.tonal(
                  onPressed: () => _raise(context, container, notice),
                  child: Text(context.l10n.cloudRaiseCap),
                ),
                OutlinedButton(
                  onPressed: () => _localThisMonth(container, notice),
                  child: Text(context.l10n.cloudStayLocal),
                ),
                TextButton(
                  onPressed: () => container
                      .read(cloudCapNoticesProvider.notifier)
                      .clear(notice.projectPath),
                  child: Text(context.l10n.commonStop),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Writes [change] of the project's choice; the card goes once it is
  /// saved. Through the container, never `ref`: it runs after a dialog.
  void _update(
    ProviderContainer container,
    CloudCapNotice notice,
    ProjectCloudEngine Function(ProjectCloudEngine) change,
  ) {
    final engine = container.read(cloudEnginesProvider)[notice.projectPath];
    final saved =
        engine == null ||
        container
            .read(cloudEnginesProvider.notifier)
            .set(notice.projectPath, change(engine));
    if (saved) {
      container
          .read(cloudCapNoticesProvider.notifier)
          .clear(notice.projectPath);
    }
  }

  Future<void> _raise(
    BuildContext context,
    ProviderContainer container,
    CloudCapNotice notice,
  ) async {
    final cap = await showRoomDialog<double>(
      context,
      builder: (_) =>
          _RaiseCapDialog(capUsd: notice.capUsd, spentUsd: notice.spentUsd),
    );
    if (cap == null) return;
    _update(container, notice, (e) => e.copyWith(capUsd: cap));
  }

  void _localThisMonth(ProviderContainer container, CloudCapNotice notice) {
    final now = container.read(cloudClockProvider)();
    _update(
      container,
      notice,
      (e) => e.copyWith(localUntil: startOfNextMonth(now)),
    );
  }
}

/// The new cap: more than the month's spend, or the next call stops again.
class _RaiseCapDialog extends StatefulWidget {
  const _RaiseCapDialog({required this.capUsd, required this.spentUsd});

  final double capUsd;
  final double spentUsd;

  @override
  State<_RaiseCapDialog> createState() => _RaiseCapDialogState();
}

class _RaiseCapDialogState extends State<_RaiseCapDialog> {
  late final TextEditingController _cap = TextEditingController(
    text: formatUsd(widget.capUsd * 2),
  );

  @override
  void dispose() {
    _cap.dispose();
    super.dispose();
  }

  double? get _value {
    final v = double.tryParse(_cap.text.trim().replaceAll(',', '.'));
    return v == null || !v.isFinite || v <= widget.spentUsd ? null : v;
  }

  @override
  Widget build(BuildContext context) {
    final value = _value;
    void save() {
      if (value != null) Navigator.of(context).pop(value);
    }

    return RoomDialog(
      title: context.l10n.cloudRaiseCapTitle,
      size: RoomDialogSize.compact,
      body: [
        TextField(
          key: const ValueKey('cap-raise-field'),
          controller: _cap,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => save(),
          decoration: InputDecoration(
            labelText: context.l10n.cloudCapLabel,
            helperText: context.l10n.cloudCapHelper(formatUsd(widget.spentUsd)),
          ),
        ),
      ],
      cancel: RoomAction(
        key: const ValueKey('cap-raise-cancel'),
        label: context.l10n.commonCancel,
        onPressed: () => Navigator.of(context).pop(),
      ),
      primary: RoomAction(
        key: const ValueKey('cap-raise-ok'),
        label: context.l10n.commonSave,
        tone: RoomActionTone.primary,
        onPressed: value == null ? null : save,
        why: value == null ? context.l10n.cloudCapTooLow : null,
      ),
    );
  }
}
