import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../features/dashboard/widgets/hud/hud_theme.dart';
import '../../theme/app_icons.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Lays the graph settings panel over the canvas, top right, like
/// Obsidian's: no scrim, so the map stays alive under it (the forces act
/// while their sliders move), and the canvas keeps its whole size. The
/// canvas is told which band the panel covers ([builder]'s `viewInsets`):
/// its fit and «Centra» go around it.
class GraphPanelHost extends StatelessWidget {
  const GraphPanelHost({
    super.key,
    required this.open,
    required this.panel,
    required this.builder,
    this.bottom = 0,
  });

  /// The panel's widest; on a narrow view it leaves [_minVisible] free.
  static const double maxPanelWidth = 300;
  static const double _minVisible = 48;

  /// Gap between the panel and the canvas's edges.
  static const double margin = 8;

  /// `min(300, width − 48)`, never negative.
  static double panelWidthFor(double width) =>
      math.max(0, math.min(maxPanelWidth, width - _minVisible));

  final bool open;
  final Widget panel;

  /// The band the screen keeps along the bottom, margins included, for
  /// what spans the whole width there (the info bar, the Vicinato strip):
  /// the panel stops above it. The screen adds the same band to the insets
  /// it gives the canvas.
  final double bottom;

  /// The canvas, given the band the panel covers (zero when closed).
  final Widget Function(BuildContext context, EdgeInsets viewInsets) builder;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = panelWidthFor(constraints.maxWidth);
        final shown = open && width > 0;
        final insets = shown
            ? EdgeInsets.only(right: width + margin)
            : EdgeInsets.zero;
        return Stack(
          fit: StackFit.expand,
          children: [
            builder(context, insets),
            if (shown)
              Positioned(
                top: margin,
                right: margin,
                width: width,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: math.max(
                      0,
                      constraints.maxHeight - margin - math.max(bottom, margin),
                    ),
                  ),
                  child: panel,
                ),
              ),
          ],
        );
      },
    );
  }
}

/// «Impostazioni del grafo»: a title with ✕ over the [sections]
/// (`GraphPanelSection`s), scrolling when they outgrow the view.
class GraphSettingsPanel extends StatelessWidget {
  const GraphSettingsPanel({
    super.key,
    required this.sections,
    required this.onClose,
  });

  final List<Widget> sections;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      // Un'ombra morbida lo stacca dalla mappa; l'elevation di Material
      // disegnava un bordo nero pieno sul fondo scuro.
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Material(
        // Quasi opaco: niente velo sulla mappa, ma il testo del pannello non
        // si legge sopra gli archi.
        color: HudTheme.panel.withValues(alpha: 0.96),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: HudTheme.accent.withValues(alpha: 0.3)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
              child: Row(
                children: [
                  const Icon(
                    AppIcons.slidersHorizontal,
                    size: 14,
                    color: HudTheme.accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      context.l10n.grSettingsCaps,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.5,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: context.l10n.grCloseSettings,
                    onPressed: onClose,
                    icon: const Icon(AppIcons.close, size: 16),
                    color: HudTheme.accent,
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: HudTheme.accent.withValues(alpha: 0.15)),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: sections,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
