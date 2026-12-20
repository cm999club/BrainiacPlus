import 'package:material_ui/material_ui.dart';

import '../../../features/dashboard/widgets/hud/hud_theme.dart';
import '../../graph/force_layout.dart';
import '../../graph/graph_view_settings.dart';
import '../../theme/app_icons.dart';
import 'graph_display_section.dart';
import 'graph_filters_section.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The layout's knobs for [forces] (spec F3 §7.3): «Forza centrale» is the
/// gravity, «Repulsione» r the charge −r, «Forza dei collegamenti» the link
/// strength (null, «Automatica», is d3's 1 / the smaller degree), «Distanza
/// dei collegamenti» the link distance. Everything else keeps
/// [ForceLayoutParams]'s defaults, so the default forces are exactly
/// `ForceLayoutParams()`.
ForceLayoutParams forceLayoutParamsOf(GraphForces forces) => ForceLayoutParams(
  gravity: forces.center,
  chargeStrength: -forces.repel,
  linkStrength: forces.linkStrength,
  linkDistance: forces.linkDistance,
);

/// The panel's «Forze»: they act on the running layout, so the map moves
/// while a slider does (the panel floats over it without a scrim).
/// «Reimposta» brings back the defaults.
class GraphForcesSection extends StatelessWidget {
  const GraphForcesSection({
    super.key,
    required this.forces,
    required this.onChanged,
  });

  /// The strength a link gets when «Automatica» is turned off.
  static const double manualLinkStrength = 0.5;

  final GraphForces forces;

  /// The forces with one field changed.
  final ValueChanged<GraphForces> onChanged;

  static String _integer(double v) => formatSetting(v, decimals: 0);

  @override
  Widget build(BuildContext context) {
    final f = forces;
    final automatic = f.linkStrength == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GraphSliderRow(
          sliderKey: const ValueKey('graph.forces.center'),
          label: context.l10n.grCenterForce,
          value: f.center,
          range: GraphForces.centerRange,
          divisions: 30,
          format: formatSetting,
          onChanged: (v) => onChanged(f.copyWith(center: v)),
        ),
        GraphSliderRow(
          sliderKey: const ValueKey('graph.forces.repel'),
          label: context.l10n.grRepel,
          value: f.repel,
          range: GraphForces.repelRange,
          divisions: 29,
          format: _integer,
          onChanged: (v) => onChanged(f.copyWith(repel: v)),
        ),
        GraphSliderRow(
          sliderKey: const ValueKey('graph.forces.linkStrength'),
          label: context.l10n.grLinkForce,
          value: f.linkStrength ?? manualLinkStrength,
          range: GraphForces.linkStrengthRange,
          divisions: 19,
          format: automatic ? (_) => 'auto' : formatSetting,
          enabled: !automatic,
          onChanged: (v) => onChanged(f.copyWith(linkStrength: () => v)),
        ),
        GraphSwitchRow(
          switchKey: const ValueKey('graph.forces.linkAuto'),
          label: context.l10n.grAuto,
          hint: context.l10n.grAutoHint,
          value: automatic,
          onChanged: (on) => onChanged(
            f.copyWith(linkStrength: () => on ? null : manualLinkStrength),
          ),
        ),
        GraphSliderRow(
          sliderKey: const ValueKey('graph.forces.linkDistance'),
          label: context.l10n.grLinkDistance,
          value: f.linkDistance,
          range: GraphForces.linkDistanceRange,
          divisions: 38,
          format: _integer,
          onChanged: (v) => onChanged(f.copyWith(linkDistance: v)),
        ),
        const SizedBox(height: 6),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const ValueKey('graph.forces.reset'),
            onPressed: f == const GraphForces()
                ? null
                : () => onChanged(const GraphForces()),
            icon: const Icon(AppIcons.replay, size: 14),
            label: Text(context.l10n.grResetForces),
            style: TextButton.styleFrom(
              foregroundColor: HudTheme.accent,
              disabledForegroundColor: Colors.white.withValues(alpha: 0.55),
              visualDensity: VisualDensity.compact,
            ),
          ),
        ),
      ],
    );
  }
}
