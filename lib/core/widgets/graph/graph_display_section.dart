import 'package:material_ui/material_ui.dart';

import '../../../features/dashboard/widgets/hud/hud_theme.dart';
import '../../graph/graph_view_settings.dart';
import 'graph_filters_section.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The panel's «Display» (spec F3 §7.1): «Frecce», «Soglia del testo»,
/// «Dimensione dei nodi», «Spessore dei collegamenti», and on the code
/// graph «Esecuzioni sui file» (F4 spec §5.1). They change how the map is
/// painted, never its layout.
class GraphDisplaySection extends StatelessWidget {
  const GraphDisplaySection({
    super.key,
    required this.display,
    required this.onChanged,
    this.arrowsDisabledReason,
    this.showRuns = false,
    this.runsDisabledReason,
  });

  final GraphDisplay display;

  /// Why «Frecce» does nothing on this graph (no link has a direction),
  /// or null: the switch shows off and says it in its tooltip.
  final String? arrowsDisabledReason;

  /// Whether «Esecuzioni sui file» is offered: the code graph's.
  final bool showRuns;

  /// Why «Esecuzioni sui file» does nothing here (no run wrote in the
  /// project), or null: the switch shows off, and the reason is its line.
  final String? runsDisabledReason;

  /// The display with one field changed.
  final ValueChanged<GraphDisplay> onChanged;

  @override
  Widget build(BuildContext context) {
    final d = display;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GraphSwitchRow(
          switchKey: const ValueKey('graph.display.arrows'),
          label: context.l10n.grArrows,
          hint: context.l10n.grArrowsHint,
          value: d.arrows,
          onChanged: (on) => onChanged(d.copyWith(arrows: on)),
          disabledReason: arrowsDisabledReason,
        ),
        if (showRuns)
          GraphSwitchRow(
            switchKey: const ValueKey('graph.display.runs'),
            label: context.l10n.grRunsOnFiles,
            hint: runsDisabledReason ?? context.l10n.grAgentRing,
            value: d.runs,
            onChanged: (on) => onChanged(d.copyWith(runs: on)),
            disabledReason: runsDisabledReason,
          ),
        GraphSliderRow(
          sliderKey: const ValueKey('graph.display.textFade'),
          label: context.l10n.grTextThreshold,
          value: d.textFade,
          range: GraphDisplay.textFadeRange,
          // Passi da un quarto: +1 vuole lo zoom doppio per i nomi.
          divisions: 16,
          format: formatSignedSetting,
          onChanged: (v) => onChanged(d.copyWith(textFade: v)),
        ),
        GraphSliderRow(
          sliderKey: const ValueKey('graph.display.nodeSize'),
          label: context.l10n.grNodeSize,
          value: d.nodeSize,
          range: GraphDisplay.nodeSizeRange,
          divisions: 15,
          format: formatTimesSetting,
          onChanged: (v) => onChanged(d.copyWith(nodeSize: v)),
        ),
        GraphSliderRow(
          sliderKey: const ValueKey('graph.display.linkThickness'),
          label: context.l10n.grLinkWidth,
          value: d.linkThickness,
          range: GraphDisplay.linkThicknessRange,
          divisions: 25,
          format: formatTimesSetting,
          onChanged: (v) => onChanged(d.copyWith(linkThickness: v)),
        ),
      ],
    );
  }
}

/// [value] with a decimal comma and at most [decimals] decimals, trailing
/// zeros dropped: «0,25», «0,5», «30».
String formatSetting(double value, {int decimals = 2}) {
  var text = value.abs().toStringAsFixed(decimals);
  if (text.contains('.')) {
    text = text.replaceFirst(RegExp(r'\.?0+$'), '');
  }
  final sign = value < 0 && text != '0' ? '−' : '';
  return '$sign${text.replaceAll('.', ',')}';
}

/// A shift either way: «0», «+1,25», «−0,5».
String formatSignedSetting(double value) {
  final text = formatSetting(value);
  return value > 0 && text != '0' ? '+$text' : text;
}

/// A multiplier: «1,0×», «2,5×».
String formatTimesSetting(double value) =>
    '${value.toStringAsFixed(1).replaceAll('.', ',')}×';

/// A setting on a slider: its label and value on one line, the slider
/// under them. Screen readers hear one adjustable control, with the label
/// and the value as the panel writes it ([format]); the slider steps by
/// [divisions] and hands values rounded to two decimals.
class GraphSliderRow extends StatelessWidget {
  const GraphSliderRow({
    super.key,
    required this.sliderKey,
    required this.label,
    required this.value,
    required this.range,
    required this.divisions,
    required this.format,
    required this.onChanged,
    this.enabled = true,
  });

  final Key sliderKey;
  final String label;
  final double value;
  final SettingRange<double> range;
  final int divisions;
  final String Function(double value) format;
  final ValueChanged<double> onChanged;

  /// Off: shown, dimmed, not adjustable (e.g. a strength left automatic).
  final bool enabled;

  static double _round(double v) => (v * 100).roundToDouble() / 100;

  @override
  Widget build(BuildContext context) {
    final v = value.clamp(range.min, range.max).toDouble();
    final faded = Colors.white.withValues(alpha: 0.25);
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: enabled ? 1 : 0.55),
                      fontSize: 13,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                // Il valore lo dice già il cursore allo screen reader.
                ExcludeSemantics(
                  child: Text(
                    format(v),
                    style: TextStyle(
                      color: enabled
                          ? HudTheme.accent
                          : Colors.white.withValues(alpha: 0.55),
                      fontFamily: 'monospace',
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
          ),
          SliderTheme(
            data: SliderThemeData(
              trackHeight: 3,
              activeTrackColor: HudTheme.accent,
              inactiveTrackColor: HudTheme.accent.withValues(alpha: 0.22),
              disabledActiveTrackColor: faded,
              disabledInactiveTrackColor: Colors.white.withValues(alpha: 0.12),
              thumbColor: HudTheme.accent,
              disabledThumbColor: Colors.white.withValues(alpha: 0.4),
              overlayColor: HudTheme.accent.withValues(alpha: 0.14),
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
              tickMarkShape: SliderTickMarkShape.noTickMark,
              showValueIndicator: ShowValueIndicator.never,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            child: Slider(
              key: sliderKey,
              value: v,
              min: range.min,
              max: range.max,
              divisions: divisions,
              onChanged: enabled ? (x) => onChanged(_round(x)) : null,
              semanticFormatterCallback: format,
            ),
          ),
        ],
      ),
    );
  }
}
