import 'package:material_ui/material_ui.dart';

import '../../graph/graph_groups.dart';
import '../../graph/graph_view_settings.dart';
import '../../theme/graph_node_style.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// A kind of node on a map, as its legend lists it: its style, its name
/// («COMPITO», «CARTELLA») and how many there are.
class GraphLegendType {
  const GraphLegendType({
    required this.style,
    required this.name,
    required this.count,
  });

  final GraphNodeStyle style;
  final String name;
  final int count;
}

/// An entry of the legend for what agents' runs left on the map (F4 spec
/// §5.1): the presence ring («◯ scritto da un agente 5»), then each tone
/// whose badge is on the map («✓ passata 1»). Outline glyphs, never a
/// filled dot, so they do not read as a colour group; a tap does
/// something visible ([onTap]: highlight them).
class GraphLegendMark {
  const GraphLegendMark({
    required this.key,
    required this.glyphs,
    required this.label,
    required this.count,
    required this.tooltip,
    required this.onTap,
  });

  final Key key;

  /// One glyph, or two that share a word («✕/⏻ fallita»), each in its
  /// own colour.
  final List<(IconData, Color)> glyphs;
  final String label;
  final int count;
  final String tooltip;
  final VoidCallback onTap;
}

/// A graph's legend (spec F3 §2.2, §6.4): the kinds of node on the map,
/// each with its glyph and how many there are («COMPITO 31»), then the
/// marks of the runs ([marks], F4 §5.1), then the colour groups that can
/// paint (valid for [fields] and not empty), by name or query; a tap on a
/// group turns it off and on ([onToggle], with its index in [groups]).
/// While a group paints, the glyphs go neutral as on the map: the colour
/// is the group's, the glyph the kind's.
class GraphLegend extends StatelessWidget {
  const GraphLegend({
    super.key,
    required this.types,
    required this.groups,
    required this.fields,
    required this.onToggle,
    this.marks = const [],
  });

  /// Only the kinds present: a count of 0 is not listed.
  final List<GraphLegendType> types;
  final List<GraphGroup> groups;
  final Set<String> fields;
  final ValueChanged<int> onToggle;

  /// Only the marks present: a count of 0 is not listed.
  final List<GraphLegendMark> marks;

  @override
  Widget build(BuildContext context) {
    final live = [
      for (var k = 0; k < groups.length; k++)
        if (isLiveGroup(groups[k], fields)) k,
    ];
    final painting = live.any((k) => groups[k].enabled);
    final shownMarks = [
      for (final m in marks)
        if (m.count > 0) m,
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 16,
        runSpacing: 6,
        children: [
          for (final type in types)
            if (type.count > 0)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    type.style.icon,
                    size: 12,
                    color: painting ? GraphNodeStyle.neutral : type.style.color,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '${type.name} ${type.count}',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.7),
                      fontSize: 10,
                      letterSpacing: 1,
                    ),
                  ),
                ],
              ),
          if (shownMarks.isNotEmpty) ...[
            _separator(),
            for (final mark in shownMarks) _mark(context, mark),
          ],
          if (live.isNotEmpty) _separator(),
          for (final k in live) _group(context, k, groups[k]),
        ],
      ),
    );
  }

  Widget _separator() => Container(
    width: 1,
    height: 12,
    color: Colors.white.withValues(alpha: 0.25),
  );

  Widget _mark(BuildContext context, GraphLegendMark mark) => Tooltip(
    message: mark.tooltip,
    // Il suo nodo, con l'azione: prima Orca diceva «pulsante» e
    // attivarlo non faceva niente (F4-ADV-UXP-02).
    child: Semantics(
      container: true,
      button: true,
      label: '${mark.label} ${mark.count}',
      hint: context.l10n.grHighlight,
      onTap: mark.onTap,
      excludeSemantics: true,
      child: InkWell(
        key: mark.key,
        onTap: mark.onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var k = 0; k < mark.glyphs.length; k++) ...[
                if (k > 0)
                  Text(
                    '/',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.55),
                      fontSize: 10,
                    ),
                  ),
                Icon(mark.glyphs[k].$1, size: 12, color: mark.glyphs[k].$2),
              ],
              const SizedBox(width: 6),
              Text(
                '${mark.label} ${mark.count}',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.85),
                  fontSize: 11,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _group(BuildContext context, int index, GraphGroup group) {
    final colour = Color(group.argb);
    final on = group.enabled;
    return Tooltip(
      message: on ? context.l10n.grGroupOff : context.l10n.grGroupOn,
      child: Semantics(
        button: true,
        toggled: on,
        child: InkWell(
          onTap: () => onToggle(index),
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: on ? colour : Colors.transparent,
                    border: Border.all(color: colour, width: 1.5),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  groupLabel(group),
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: on ? 0.85 : 0.55),
                    fontSize: 11,
                    decoration: on ? null : TextDecoration.lineThrough,
                    decorationColor: Colors.white.withValues(alpha: 0.55),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
