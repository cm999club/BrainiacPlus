import 'package:material_ui/material_ui.dart';

import '../../../features/dashboard/widgets/hud/hud_theme.dart';
import '../../theme/app_icons.dart';
import '../hud_tap_target.dart';
import 'graph_canvas.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The bar along the bottom of a graph that says what the selected node is
/// and what can be done on it (spec F3 §2.6), the same on every graph
/// screen: its glyph and type, its name, a line of details, the actions
/// that apply to it as buttons (the primary first) and ✕, which deselects.
///
/// It lies over the canvas: the screen passes [height] plus its margins as
/// the canvas's bottom inset, so the fit and «Centra» stay clear of it.
///
/// A [pill] (F4 spec §5.1: how the last run that wrote the node went) sits
/// between the type and the name. It never goes to an ellipsis: the name
/// gives way; only where even its words do not fit beside the type it
/// keeps its glyph, its words still in its tooltip and its semantics.
class GraphInfoBar<N> extends StatelessWidget {
  const GraphInfoBar({
    super.key,
    required this.node,
    required this.icon,
    required this.colour,
    required this.kind,
    required this.title,
    this.details = const [],
    this.pill,
    this.actions = const [],
    required this.onClose,
  });

  /// The bar's height, whatever its width.
  static const double height = 48;

  /// Narrower than this, the actions show as icons, named by their
  /// tooltips; so they do too when their names would leave the node's
  /// name less than [minTextWidth].
  static const double compactWidth = 560;

  /// Room the node's name and details keep at least beside named actions.
  static const double minTextWidth = 160;

  /// What the bar takes besides the name and the actions: its padding, the
  /// glyph and its gap, ✕.
  static const double _fixedWidth = 12 + 16 + 10 + 6 + 40 + 4;

  final N node;

  /// The node's glyph, in [colour].
  final IconData icon;
  final Color colour;

  /// The type in Italian, upper case: «COMPITO».
  final String kind;

  /// The node's name.
  final String title;

  /// Shown on the second line, joined by « · »: «fallita», «08/10/2026».
  final List<String> details;

  /// After the type, before the name; null shows none.
  final GraphInfoPill? pill;

  /// The screen's actions; those that apply to [node] become buttons.
  final List<GraphNodeAction<N>> actions;

  /// ✕: deselects the node, as Esc does.
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final applicable = GraphNodeAction.applicable(actions, node);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        // La pillola non cede: il nome accanto alle azioni con nome tiene
        // il suo spazio anche dopo di lei.
        final pillWidth = pill == null ? 0.0 : pill!.width(context) + 8;
        final compact =
            width < compactWidth ||
            _fixedWidth +
                    _namedWidth(context, applicable) +
                    minTextWidth +
                    pillWidth >
                width;
        return SizedBox(
          height: height,
          child: DecoratedBox(
            // Come il pannello: un'ombra morbida la stacca dalla mappa.
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.35),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Material(
              color: HudTheme.panel.withValues(alpha: 0.96),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(color: HudTheme.accent.withValues(alpha: 0.3)),
              ),
              clipBehavior: Clip.antiAlias,
              child: Semantics(
                container: true,
                child: Padding(
                  padding: const EdgeInsets.only(left: 12, right: 4),
                  child: Row(
                    children: [
                      Icon(icon, size: 16, color: colour),
                      const SizedBox(width: 10),
                      Expanded(child: _text()),
                      const SizedBox(width: 6),
                      for (final a in applicable) _button(a, compact),
                      IconButton(
                        tooltip: context.l10n.grDeselect,
                        onPressed: onClose,
                        icon: const Icon(AppIcons.close, size: 16),
                        color: HudTheme.accent,
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// How wide [applicable] are as named buttons (see [_button]).
  double _namedWidth(
    BuildContext context,
    List<GraphNodeAction<N>> applicable,
  ) {
    final base = DefaultTextStyle.of(context).style;
    final scaler = MediaQuery.textScalerOf(context);
    var total = 0.0;
    for (final a in applicable) {
      final painter = TextPainter(
        text: TextSpan(
          text: a.label,
          style: base.merge(_labelStyle(a, Colors.white)),
        ),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      // Margine, padding del pulsante, icona e il suo spazio dal testo.
      total += 4 + 2 * 10 + 15 + 8 + painter.width;
      painter.dispose();
    }
    return total;
  }

  static TextStyle _labelStyle(GraphNodeAction<Object?> action, Color c) =>
      TextStyle(
        color: c,
        fontSize: 12,
        fontWeight: action.primary ? FontWeight.w700 : FontWeight.w500,
      );

  static const _kindStyle = TextStyle(
    color: HudTheme.accent,
    fontSize: 10,
    fontWeight: FontWeight.w700,
    letterSpacing: 1.5,
  );

  /// Room the name keeps at least after the pill, before the pill gives
  /// up its words.
  static const double _minNameWidth = 40;

  Widget _text() => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      LayoutBuilder(
        builder: (context, constraints) {
          final p = pill;
          var words = true;
          if (p != null) {
            final kindWidth = _measure(context, kind, _kindStyle);
            words =
                kindWidth + 8 + p.width(context) + 8 + _minNameWidth <=
                constraints.maxWidth;
          }
          return Row(
            children: [
              Text(kind, maxLines: 1, style: _kindStyle),
              const SizedBox(width: 8),
              if (p != null) ...[
                _Pill(pill: p, words: words),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontFamily: 'monospace',
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          );
        },
      ),
      if (details.isNotEmpty) ...[
        const SizedBox(height: 2),
        Text(
          details.join(' · '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.7),
            fontSize: 11,
          ),
        ),
      ],
    ],
  );

  Widget _button(GraphNodeAction<N> action, bool compact) {
    final colour = action.primary
        ? HudTheme.accent
        : Colors.white.withValues(alpha: 0.85);
    final background = action.primary
        ? HudTheme.accent.withValues(alpha: 0.16)
        : Colors.transparent;
    void run() => action.run(node);
    if (compact) {
      return IconButton(
        tooltip: action.label,
        onPressed: run,
        icon: Icon(action.icon, size: 16, color: colour),
        style: IconButton.styleFrom(backgroundColor: background),
        visualDensity: VisualDensity.compact,
      );
    }
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: TextButton.icon(
        onPressed: run,
        icon: Icon(action.icon, size: 15, color: colour),
        label: Text(action.label, style: _labelStyle(action, colour)),
        style: TextButton.styleFrom(
          backgroundColor: background,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          minimumSize: const Size(0, 32),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.compact,
        ),
      ),
    );
  }
}

/// How wide [text] is in [style], as the bar lays it out.
double _measure(BuildContext context, String text, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: DefaultTextStyle.of(context).style.merge(style),
    ),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

/// A pill of [GraphInfoBar] (F4 spec §5.1): a glyph in [colour], then
/// [text] in white («fallita · ieri»), in a border of [colour]; with a
/// [lead] («5 file · ultima»), a ring and the lead come first. The tone is
/// on the glyph and the border, never on the words (F4-UX-17).
@immutable
class GraphInfoPill {
  const GraphInfoPill({
    this.key,
    required this.icon,
    required this.colour,
    required this.text,
    this.lead,
    this.tooltip,
    this.onTap,
  });

  final Key? key;
  final IconData icon;
  final Color colour;
  final String text;
  final String? lead;

  /// What it says in full, on hover and to a screen reader.
  final String? tooltip;
  final VoidCallback? onTap;

  static const _textStyle = TextStyle(
    color: Colors.white,
    fontSize: 11,
    fontWeight: FontWeight.w600,
  );

  static const double _glyph = 12;
  static const double _gap = 4;
  static const double _padding = 7;

  /// How wide the pill is with its words.
  double width(BuildContext context) {
    final lead = this.lead;
    return 2 * _padding +
        2 +
        _glyph +
        _gap +
        _measure(context, text, _textStyle) +
        (lead == null
            ? 0
            : _glyph + _gap + _measure(context, lead, _textStyle) + _gap);
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.pill, required this.words});

  final GraphInfoPill pill;

  /// False: only the glyph, the words in the tooltip and the semantics.
  final bool words;

  @override
  Widget build(BuildContext context) {
    final lead = pill.lead;
    final said = [?lead, pill.text].join(' ');
    final child = Container(
      key: pill.key,
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: GraphInfoPill._padding),
      decoration: BoxDecoration(
        color: pill.colour.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: pill.colour),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (lead != null && words) ...[
            const Icon(
              AppIcons.radioOff,
              size: GraphInfoPill._glyph,
              color: Colors.white,
            ),
            const SizedBox(width: GraphInfoPill._gap),
            Text(
              lead,
              maxLines: 1,
              softWrap: false,
              style: GraphInfoPill._textStyle,
            ),
            const SizedBox(width: GraphInfoPill._gap),
          ],
          Icon(pill.icon, size: GraphInfoPill._glyph, color: pill.colour),
          if (words) ...[
            const SizedBox(width: GraphInfoPill._gap),
            Text(
              pill.text,
              maxLines: 1,
              softWrap: false,
              style: GraphInfoPill._textStyle,
            ),
          ],
        ],
      ),
    );
    // Il suo nodo (prima la descrizione del file finiva nel pulsante), e
    // raggiungibile con Tab: è l'unica via per le esecuzioni del file
    // (F4-ADV-UXP-03).
    return Tooltip(
      message: pill.tooltip ?? said,
      child: HudTapTarget(
        label: said,
        onTap: pill.onTap,
        radius: 11,
        child: child,
      ),
    );
  }
}
