import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/theme/graph_node_style.dart';
import '../../ai_assistant/models/run_tone.dart';
import 'hud/hud_theme.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The marks on the code map (F4 spec §5.2): how many of its files agents'
/// runs wrote, the tones of their badges, and what a tap on the row does
/// (the project's runs).
@immutable
class CodeMapRuns {
  const CodeMapRuns({required this.files, required this.tones, this.onTap});

  /// Files of the map with the white ring.
  final int files;

  /// The tones of the last runs that wrote them: the badges on the map.
  final Set<RunTone> tones;

  /// Lists the project's runs; null = the row does nothing.
  final VoidCallback? onTap;
}

/// What lies over the code map, top right (spec F3 §2.4): the depth of the
/// Vicinato of the open file, «1|2», «+N», the files the map's cap left
/// out, and ⤢, the code graph full screen. With marks on the map (F4 spec
/// §5.2), first «◯ scritto da un agente»: its tooltip says what the ring
/// and each badge on the map mean, a tap lists the project's runs.
///
/// La mappa dichiara la fascia che copre come inset in alto ([inset]): il
/// fit e i nomi le girano attorno, nessun nome finisce sotto i chip.
/// Senza file aperto la profondità non vale: i chip restano a mostrare
/// quella scelta, spenti, e il tooltip dice cosa fare. Una mappa senza
/// import (un progetto non Dart) non ha profondità: resta ⤢.
///
/// The overlay hugs the top right of the box it is given; with [runs] that
/// box must be of bounded width (the band over the map): in a narrow one
/// the row keeps its ring and gives up its words first.
class CodeMapOverlay extends StatelessWidget {
  const CodeMapOverlay({
    super.key,
    required this.depth,
    required this.hidden,
    this.onDepth,
    this.onExpand,
    this.runs,
  });

  /// The band at the top of the map the overlay covers, margins included.
  static const double inset = 32;

  /// Margin from the map's top and right edges.
  static const double margin = 4;

  static const double _height = inset - 2 * margin;

  /// The depth chosen, 1 or 2; null = no depth chips (a map without
  /// imports).
  final int? depth;

  /// Files not shown; no «+N» when 0.
  final int hidden;

  /// Picks a depth; null when it does not apply (no open file).
  final ValueChanged<int>? onDepth;

  /// ⤢, and a tap on «+N»: the code graph full screen; null = no ⤢.
  final VoidCallback? onExpand;

  /// The marks on the map; null or no file = no row.
  final CodeMapRuns? runs;

  @override
  Widget build(BuildContext context) {
    final depth = this.depth;
    final expand = onExpand;
    final runs = this.runs;
    final marked = runs != null && runs.files > 0;
    return Align(
      alignment: Alignment.topRight,
      child: Row(
        key: const ValueKey('codeMap.overlay'),
        mainAxisSize: MainAxisSize.min,
        children: [
          if (marked) ...[
            Flexible(child: _Runs(runs: runs)),
            if (depth != null || hidden > 0 || expand != null)
              const SizedBox(width: 6),
          ],
          ..._chips(depth, expand),
        ],
      ),
    );
  }

  List<Widget> _chips(int? depth, VoidCallback? expand) => [
    if (depth != null) _DepthChips(depth: depth, onDepth: onDepth),
    if (hidden > 0) ...[
      const SizedBox(width: 6),
      _More(hidden: hidden, onTap: expand),
    ],
    if (expand != null) ...[const SizedBox(width: 6), _Expand(onTap: expand)],
  ];
}

BoxDecoration _chipBox({required Color border}) => BoxDecoration(
  color: HudTheme.panel.withValues(alpha: 0.92),
  borderRadius: BorderRadius.circular(8),
  border: Border.all(color: border),
);

class _DepthChips extends StatelessWidget {
  const _DepthChips({required this.depth, required this.onDepth});

  final int depth;
  final ValueChanged<int>? onDepth;

  @override
  Widget build(BuildContext context) {
    final enabled = onDepth != null;
    return Container(
      height: CodeMapOverlay._height,
      padding: const EdgeInsets.only(left: 7, right: 1),
      decoration: _chipBox(
        border: HudTheme.accent.withValues(alpha: enabled ? 0.35 : 0.2),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: Icon(
              AppIcons.neighbourhood,
              size: 12,
              color: Colors.white.withValues(alpha: enabled ? 0.7 : 0.55),
            ),
          ),
          const SizedBox(width: 3),
          for (final d in const [1, 2]) _segment(context, d, enabled),
        ],
      ),
    );
  }

  Widget _segment(BuildContext context, int d, bool enabled) {
    final chosen = d == depth;
    final colour = chosen
        ? HudTheme.accent
        : Colors.white.withValues(alpha: enabled ? 0.8 : 0.55);
    final tooltip = !enabled
        ? context.l10n.cmOpenFile
        : d == 1
        ? context.l10n.cmDepth1
        : context.l10n.cmDepth2;
    return Tooltip(
      message: tooltip,
      child: Semantics(
        key: ValueKey('codeMap.depth.$d'),
        container: true,
        button: true,
        selected: chosen,
        enabled: enabled,
        label: context.l10n.grDepthN(d),
        onTap: enabled ? () => onDepth!(d) : null,
        excludeSemantics: true,
        child: InkWell(
          onTap: enabled ? () => onDepth!(d) : null,
          borderRadius: BorderRadius.circular(6),
          child: Container(
            width: 22,
            height: CodeMapOverlay._height - 2,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: chosen
                  ? HudTheme.accent.withValues(alpha: enabled ? 0.18 : 0.1)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              '$d',
              style: TextStyle(
                color: colour,
                fontSize: 12,
                fontWeight: chosen ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// «+N»: how many files the map leaves out; a tap shows them all, full
/// screen.
class _More extends StatelessWidget {
  const _More({required this.hidden, required this.onTap});

  final int hidden;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final message = onTap == null
        ? context.l10n.cmHidden(hidden)
        : context.l10n.cmHiddenOpen(hidden);
    return Tooltip(
      message: message,
      child: Semantics(
        key: const ValueKey('codeMap.more'),
        container: true,
        button: onTap != null,
        label: message,
        onTap: onTap,
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            height: CodeMapOverlay._height,
            padding: const EdgeInsets.symmetric(horizontal: 7),
            alignment: Alignment.center,
            decoration: _chipBox(border: Colors.white.withValues(alpha: 0.2)),
            child: Text(
              '+$hidden',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.8),
                fontSize: 11,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// «◯ scritto da un agente» (F4 spec §5.2): the white ring, what it and
/// the badges on the map mean in its tooltip, the project's runs on a tap.
/// When the words do not fit, the ring alone; when not even that does,
/// nothing.
class _Runs extends StatelessWidget {
  const _Runs({required this.runs});

  final CodeMapRuns runs;

  static const _style = TextStyle(
    color: Colors.white,
    fontSize: 11,
    fontWeight: FontWeight.w500,
  );

  /// Padding, the ring and the gap around the words, borders included.
  static const _chrome = 7.0 + 12 + 5 + 7 + 2;

  @override
  Widget build(BuildContext context) {
    final files = runs.files;
    final label = context.l10n.cmRunFiles(files);
    final onTap = runs.onTap;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        if (width < CodeMapOverlay._height) return const SizedBox.shrink();
        final words = _chrome + _wordsWidth(context) <= width;
        return Tooltip(
          message: codeMapRunsTooltip(runs, l10n: context.l10n),
          child: Semantics(
            key: const ValueKey('codeMap.runs'),
            container: true,
            button: onTap != null,
            label: label,
            hint: onTap == null ? null : context.l10n.cmShowRuns,
            onTap: onTap,
            excludeSemantics: true,
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(8),
              child: Container(
                height: CodeMapOverlay._height,
                width: words ? null : CodeMapOverlay._height,
                padding: words
                    ? const EdgeInsets.symmetric(horizontal: 7)
                    : EdgeInsets.zero,
                // Centrato solo il cerchio da solo: con le parole il chip
                // abbraccia il suo contenuto, non lo spazio che gli resta.
                alignment: words ? null : Alignment.center,
                decoration: _chipBox(
                  border: Colors.white.withValues(alpha: 0.35),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      AppIcons.runPresence,
                      size: 12,
                      color: GraphNodeStyle.runRing,
                    ),
                    if (words) ...[
                      const SizedBox(width: 5),
                      Text(
                        context.l10n.cgWrittenByAgent,
                        maxLines: 1,
                        softWrap: false,
                        style: _style,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// The words' width with the style the Text will use.
  double _wordsWidth(BuildContext context) {
    final painter = TextPainter(
      text: TextSpan(
        text: context.l10n.cgWrittenByAgent,
        style: DefaultTextStyle.of(context).style.merge(_style),
      ),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }
}

/// What the code map's «◯ scritto da un agente» says on hover: the ring,
/// then the badges [runs] has on the map, each by its glyph, then what a
/// tap does. The legend's words (F4 spec §5.1), for the map that has none.
String codeMapRunsTooltip(CodeMapRuns runs, {AppLocalizations? l10n}) {
  final t = l10n ?? italianL10n;
  final tones = runs.tones;
  return [
    t.cmRingTip,
    if (tones.contains(RunTone.passed)) t.cgPassedTip,
    if (tones.contains(RunTone.attention)) t.cgAttentionTip,
    if (tones.contains(RunTone.failed)) t.cgFailedTip,
    if (tones.contains(RunTone.external)) t.cgExternalTip,
    if (tones.contains(RunTone.unknown)) t.cgNoVerdictTip,
    if (runs.onTap != null) t.cmTapRuns,
  ].join('\n');
}

/// ⤢ «Apri a tutto schermo»: the code graph of the whole project.
class _Expand extends StatelessWidget {
  const _Expand({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final message = context.l10n.cmFullScreen;
    return Tooltip(
      message: message,
      child: Semantics(
        key: const ValueKey('codeMap.expand'),
        container: true,
        button: true,
        label: message,
        onTap: onTap,
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            width: CodeMapOverlay._height,
            height: CodeMapOverlay._height,
            alignment: Alignment.center,
            decoration: _chipBox(
              border: HudTheme.accent.withValues(alpha: 0.35),
            ),
            child: const Icon(
              AppIcons.maximize2,
              size: 13,
              color: HudTheme.accent,
            ),
          ),
        ),
      ),
    );
  }
}
