import 'package:material_ui/material_ui.dart';

import '../../../../../core/image_engine/comfy_state.dart';
import '../../status_pill.dart';

/// ComfyUI's state as a pill, the same on its card and on its log page
/// (spec 2026-11-23-image-engine-deck, §8.4): the words of
/// [comfyStateLabel]; green when it answers, grey when it is off or not
/// installed, amber while Docker restarts a ComfyUI that exited, red when
/// Docker does not answer, spinning while something is under way (a look,
/// a start, a stop, a restart, a container that starts by itself).
Widget comfyStatePill(ComfyState s) => StatusPill(
  label: comfyStateLabel(s),
  tone: switch (s) {
    ComfyState.on => StatusTone.ok,
    ComfyState.off || ComfyState.notInstalled => StatusTone.idle,
    ComfyState.dockerRestarts => StatusTone.warning,
    ComfyState.dockerDown => StatusTone.error,
    ComfyState.checking ||
    ComfyState.launching ||
    ComfyState.starting ||
    ComfyState.stopping ||
    ComfyState.restarting => StatusTone.busy,
  },
);
