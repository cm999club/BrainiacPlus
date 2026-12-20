import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/services/local_ai_presets.dart';
import '../../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../providers/engine_controller.dart';
import '../../status_pill.dart';
import '../model_rating_colors.dart' show inUseLabelColor;

/// What an engine is doing, as its cards say it: the big card and the small
/// ones read the same state from the same sources, so the two never
/// disagree.
enum EngineState {
  /// The probe has not answered yet.
  checking,
  on,
  off,
  starting,
  stopping,
  restarting,

  /// Nobody asks it: Personalizzato with no saved address.
  unprobed,
}

/// The state of [engine]: the controller's [activity] first (a DS4 that
/// answers while it is still starting is «in avvio», not «acceso»), then
/// whether it is asked at all ([probed]), then the probe's [up] (null: no
/// answer yet).
EngineState engineStateOf(
  LocalAiBackend engine, {
  required bool? up,
  EngineActivity? activity,
  bool probed = true,
}) {
  if (activity != null) {
    return switch (activity) {
      EngineActivity.starting => EngineState.starting,
      EngineActivity.stopping => EngineState.stopping,
      EngineActivity.restarting => EngineState.restarting,
    };
  }
  if (!probed) return EngineState.unprobed;
  if (up == null) return EngineState.checking;
  return up ? EngineState.on : EngineState.off;
}

/// The state in a sentence, lowercase: «DS4, acceso, in uso».
String engineStateWord(EngineState s, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  return switch (s) {
    EngineState.on => t.esOn,
    EngineState.off => t.esOff,
    EngineState.starting => t.esStarting,
    EngineState.stopping => t.esStopping,
    EngineState.restarting => t.esRestarting,
    EngineState.checking => t.esChecking,
    EngineState.unprobed => t.esUnprobed,
  };
}

/// The state as the pill of every engine card: spinning while something is
/// under way, nothing at all for an engine nobody asks.
Widget engineStatePill(EngineState s, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  return switch (s) {
    EngineState.checking => StatusPill(
      label: t.esCheckingPill,
      tone: StatusTone.busy,
    ),
    EngineState.on => StatusPill(label: t.esOnPill, tone: StatusTone.ok),
    EngineState.off => StatusPill(label: t.esOffPill, tone: StatusTone.idle),
    EngineState.starting => StatusPill(
      label: EngineActivity.starting.labelIn(t),
      tone: StatusTone.busy,
    ),
    EngineState.stopping => StatusPill(
      label: EngineActivity.stopping.labelIn(t),
      tone: StatusTone.busy,
    ),
    EngineState.restarting => StatusPill(
      label: EngineActivity.restarting.labelIn(t),
      tone: StatusTone.busy,
    ),
    EngineState.unprobed => const SizedBox.shrink(),
  };
}

/// «In uso» beside the name of the engine the chat talks to: coral at 14 %
/// behind the in-use ink of the model rows ([inUseLabelColor]), which reads
/// at 4,5:1 where full coral did not.
class EngineInUseTag extends StatelessWidget {
  const EngineInUseTag({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: HudTheme.accent.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        'In uso',
        style: TextStyle(
          color: inUseLabelColor,
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
