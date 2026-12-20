import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/services/engine_live.dart';
import '../../../../core/services/local_ai_presets.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../providers/engine_controller.dart';
import '../../providers/image_engine_controller.dart';
import '../../providers/local_server_providers.dart';
import '../settings_action.dart';
import '../settings_text.dart';
import 'engine_confirm.dart';
import 'model_params/model_params_text.dart' show engineShortName;

/// Why something cannot have the GPU now, and the one button that frees it:
/// «Ferma DS4», «Ferma Qwen», «Togli … da Ollama».
///
/// The engine tile's note, taken out of it so the image cards can say the
/// same with the same button. It frees through the app's one engine
/// controller, with its lock: a stop of DS4 or Qwen asks first only when
/// that engine has work (spec 2026-11-21-engine-deck, §5.2), and is
/// refused while the controller already acts on it. Stopping Rizzo Flow
/// always asks, as it always did; taking an idle model out of Ollama costs
/// a reload at most, and does not.
class GpuBlockNote extends ConsumerStatefulWidget {
  const GpuBlockNote({
    super.key,
    required this.block,
    this.emphasised = false,
    this.onStart,
    this.onResult,
  });

  final GpuBlock block;

  /// Amber, with the warning icon: the block is in the way of what the
  /// user chose (the engine in use). Otherwise the quiet grey of a fact.
  final bool emphasised;

  /// Called once the free is confirmed, before it runs.
  final VoidCallback? onStart;

  /// What the control said, when it is done; called even if this note is
  /// gone by then (the block may vanish while its engine stops).
  final ValueChanged<({bool ok, String message})>? onResult;

  @override
  ConsumerState<GpuBlockNote> createState() => _GpuBlockNoteState();
}

class _GpuBlockNoteState extends ConsumerState<GpuBlockNote> {
  bool _busy = false;

  /// The engine of the deck [block] stops, if it stops one: DS4 or Qwen.
  static LocalAiBackend? _engineOf(GpuBlock block) => switch (block.action) {
    GpuFreeAction.stopDs4 => LocalAiBackend.ds4,
    GpuFreeAction.stopQwen => LocalAiBackend.llamacpp,
    GpuFreeAction.stopRizzo ||
    GpuFreeAction.unloadOllama ||
    GpuFreeAction.freeComfy => null,
  };

  @override
  Widget build(BuildContext context) {
    final block = widget.block;
    final emphasised = widget.emphasised;
    final engine = _engineOf(block);
    // Unloading models (Ollama's, ComfyUI's) is switching off, not stopping.
    final unloads =
        block.action == GpuFreeAction.unloadOllama ||
        block.action == GpuFreeAction.freeComfy;
    // Busy while the controller acts on the engine this note stops, from
    // wherever: a second stop would be refused anyway.
    final engineBusy =
        engine != null &&
        ref.watch(
          engineControllerProvider.select((s) => s.activityOf(engine) != null),
        );
    final text = Text(
      block.message,
      style: emphasised
          ? const TextStyle(color: HudTheme.amber, fontSize: 12, height: 1.35)
          : SettingsText.detail.copyWith(height: 1.35),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              emphasised ? AppIcons.warning : AppIcons.gpu,
              size: 14,
              color: emphasised
                  ? HudTheme.amber
                  : Colors.white.withValues(alpha: 0.6),
            ),
            const SizedBox(width: 6),
            Expanded(child: text),
          ],
        ),
        const SizedBox(height: 6),
        SettingsAction(
          label: block.actionLabel,
          // A download arrow would read «Scarica» on a page that now
          // downloads models: unloading is switching off. Stopping wears a
          // stop in a circle and a button's weight (the weight of «Ferma»):
          // AppIcons.stop's empty square, quiet in a list of settings,
          // read as a box to tick, as process_table.dart learnt.
          icon: unloads ? AppIcons.power : AppIcons.circleStop,
          weight: unloads ? ActionWeight.quiet : ActionWeight.secondary,
          busy: _busy || engineBusy,
          onPressed: () => _free(block),
        ),
      ],
    );
  }

  Future<void> _free(GpuBlock block) async {
    final engine = _engineOf(block);
    if (engine != null) {
      // DS4 or Qwen: asked only when that engine has work, named.
      final work = ref.read(engineRunningWorkProvider)(engine);
      if (work.isNotEmpty) {
        final t = context.l10n;
        final name = engineShortName(engine, t);
        final go = await confirmEngineAction(
          context,
          title: t.ecStopQ(name),
          lead: t.ecStopLead(name),
          work: work,
          confirmLabel: t.ecStop,
        );
        if (!go || !mounted) return;
      }
    } else if (block.action == GpuFreeAction.stopRizzo) {
      final who = block.actionLabel.replaceFirst('Ferma ', '');
      final t = context.l10n;
      final go = await confirmEngineAction(
        context,
        title: t.ecStopQ(who),
        lead: t.ecRizzoLead(who),
        confirmLabel: t.ecStop,
      );
      if (!go || !mounted) return;
    }
    if (block.action == GpuFreeAction.freeComfy) {
      // ComfyUI's models unload through the image engine's own controller
      // and its lock, with no question: they reload at the next job.
      final comfy = ref.read(imageEngineControllerProvider.notifier);
      final onResult = widget.onResult;
      widget.onStart?.call();
      setState(() => _busy = true);
      final outcome = await comfy.freeVram();
      if (mounted) setState(() => _busy = false);
      onResult?.call((ok: outcome.ok, message: outcome.message));
      return;
    }
    // Taken now: the note may be gone when the engine has stopped. The
    // controller reads the engines again by itself once a door is reached.
    final controller = ref.read(engineControllerProvider.notifier);
    final onResult = widget.onResult;
    widget.onStart?.call();
    setState(() => _busy = true);
    final outcome = await controller.free(block);
    if (mounted) setState(() => _busy = false);
    onResult?.call((ok: outcome.ok, message: outcome.message));
  }
}
