import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/image_engine/comfy_state.dart';
import '../../../../../core/image_engine/io/comfy_container.dart'
    show ComfyContainerControl;
import '../../../../../core/theme/app_icons.dart';
import '../../../providers/extended_settings_provider.dart';
import '../../../providers/image_engine_controller.dart';
import '../../../providers/image_engine_providers.dart';
import '../../settings_action.dart';
import '../../settings_text.dart';
import '../engine_confirm.dart';
import 'comfy_card_actions.dart' show comfyRestartAsking;
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The container's log, read for the reason ComfyUI-GGUF does not load.
/// Read only while the note shows it, for our container the card drives;
/// a log that cannot be read says nothing.
final _ggufReasonProvider = FutureProvider.autoDispose<String?>((ref) async {
  try {
    return ggufReason(await ref.watch(comfyContainerControlProvider).logs());
  } catch (_) {
    return null;
  }
});

/// The note in ComfyUI's big card when ComfyUI-GGUF is on the disk but did
/// not load ([ggufBroken], spec 2026-11-23-image-engine-deck §8.5): what it
/// costs, and the one repair there is: its requirements installed inside
/// the container, then «Riavvia». The line the repair runs is shown, to
/// select and copy: the app never edits the start script, the note only
/// says to add that line there. Nothing when the pack loads, is not there,
/// or ComfyUI's nodes are not known.
///
/// The reason (from `docker logs`) and the repair only for our container,
/// when the card drives it ([comfyControl]): the app reads no other
/// container's log (spec §9), and its door would refuse the repair. Any
/// other ComfyUI hears only what does not load.
class GgufRepairNote extends ConsumerStatefulWidget {
  const GgufRepairNote({super.key});

  @override
  ConsumerState<GgufRepairNote> createState() => _GgufRepairNoteState();
}

class _GgufRepairNoteState extends ConsumerState<GgufRepairNote> {
  /// The requirements went in: ComfyUI loads them at its next start.
  var _installed = false;

  ProviderContainer get _container =>
      ProviderScope.containerOf(context, listen: false);

  /// The line the repair runs inside the container, as text.
  static final _command = ComfyContainerControl.ggufRepairCommand.join(' ');

  Future<void> _repair() async {
    final go = await confirmEngineAction(
      context,
      title: context.l10n.grTitle,
      lead: context.l10n.grLead,
      note: context.l10n.grNote(_command),
      confirmLabel: context.l10n.commonInstall,
    );
    if (!go || !mounted) return;
    final container = _container;
    final out = await container
        .read(imageEngineControllerProvider.notifier)
        .repairGguf();
    if (mounted) setState(() => _installed = out.ok);
  }

  Future<void> _restart() => comfyRestartAsking(context, _container);

  @override
  Widget build(BuildContext context) {
    final setup = ref.watch(comfySetupProvider).valueOrNull;
    final facts = ref.watch(comfyNodeFactsProvider).valueOrNull;
    if (!ggufBroken(
      folders: setup?.customNodeFolders ?? const [],
      facts: facts,
    )) {
      return const SizedBox.shrink();
    }
    // Kept alive: the restart reads ComfyUI's queue to warn of its jobs.
    final answers = ref.watch(comfyLiveProvider).valueOrNull?.answers;
    final endpoint = ref.watch(
      extendedSettingsProvider.select((s) => s.imageEndpoint),
    );
    // Only our container drives (comfyControl): not ours, none, Docker
    // silent, or ours on another port, and the note neither reads its log
    // nor offers the repair.
    final drives = comfyControl(
      ref.watch(comfyContainerLookupProvider).valueOrNull,
      endpoint: endpoint,
      answers: answers,
    ).drives;
    final reason = drives ? ref.watch(_ggufReasonProvider).valueOrNull : null;
    final acting =
        ref.watch(imageEngineControllerProvider.select((s) => s.activity)) !=
        null;
    final cost = context.l10n.grCost;
    final said = reason == null
        ? context.l10n.grBroken(cost)
        : context.l10n.grBrokenWhy(reason, cost);
    return Padding(
      key: const ValueKey('image.engine.gguf'),
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(said, style: SettingsText.helper),
          if (drives) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                SettingsAction(
                  key: const ValueKey('image.engine.gguf.repair'),
                  label: context.l10n.grInstall,
                  icon: AppIcons.download,
                  onPressed: acting ? null : _repair,
                ),
                if (_installed)
                  SettingsAction(
                    key: const ValueKey('image.engine.gguf.restart'),
                    label: context.l10n.ccRestart,
                    icon: AppIcons.refresh,
                    onPressed: acting ? null : _restart,
                  ),
              ],
            ),
            const SizedBox(height: 8),
            // The line itself, to copy into the start script: the note
            // below names it (review ORD-7).
            Text(
              context.l10n.grRuns,
              style: TextStyle(color: Colors.white70, fontSize: 12),
            ),
            const SizedBox(height: 2),
            SelectableText(
              _command,
              key: const ValueKey('image.engine.gguf.command'),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontFamily: 'monospace',
              ),
            ),
            const SizedBox(height: 8),
            Text(context.l10n.grLost, style: SettingsText.helper),
          ],
        ],
      ),
    );
  }
}
