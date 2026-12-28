import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_icons.dart';
import '../providers/brand_apply_provider.dart' show brandApplyBusyProvider;
import '../providers/project_kit_provider.dart';
import 'hud/hud_panel.dart';
import 'hud/hud_theme.dart';
import 'kit/kit_lens.dart';

/// How much room the Kit card asks of the rail, and when it gives way.
///
/// The card has two layouts: the full one (the groups, the bar of tabs and
/// what the chosen tab holds) and a low one without the last. The rail
/// decides: the map and git below it keep [panelFloor] px each, so the full
/// card only fits when the rail is tall enough for it and for them.
class KitCardLayout {
  KitCardLayout._();

  /// A rail shorter than this has no room for a full card at all.
  static const double minRailForFull = 380;

  /// A rail shorter than this cannot give even the low card and leave the
  /// map and git anything near their floor (a 760 px window with the console
  /// open): the card is its title row alone there.
  static const double minRailForCompact = 330;

  /// The least height each panel under the card keeps (the source map, git).
  static const double panelFloor = 120;

  /// The gap between the card and the panels.
  static const double gap = 8;

  /// Whether a [rail] this tall leaves the card its title row alone (the
  /// stale dot and the pop-out): only with the map and git below it.
  static bool collapses(double rail, {required bool panelsBelow}) =>
      panelsBelow && rail < minRailForCompact;

  /// What a [rail] tall can give the full card: what is left once the two
  /// panels below keep [panelFloor] each, or all of it when nothing is below.
  /// Zero under [minRailForFull]: the card is the low one there.
  static double fullRoom(double rail, {required bool panelsBelow}) {
    if (!panelsBelow) return rail;
    if (rail < minRailForFull) return 0;
    return rail - 2 * panelFloor - gap;
  }

  /// The height of the full card in [cardWidth], with its frame: the same
  /// whatever the project holds, so the rail can decide before the files are
  /// read.
  static double fullHeight({
    required double cardWidth,
    TextScaler textScaler = TextScaler.noScaling,
  }) =>
      _frame(textScaler) +
      KitMetrics(cardWidth - 26 - 2 * KitMetrics.pad, textScaler).full;

  /// The dense [HudPanel] around: its padding and borders, the title row
  /// with the 24 px pop-out, the rule.
  static double _frame(TextScaler scaler) {
    final title = scaler.scale(11) * 1.6;
    return 20 + (title > 24 ? title : 24) + 11;
  }
}

/// The Kit of a project at a glance, in the rail above the source map. A
/// framed [HudPanel]; [ProjectKitContent] is the same without the frame, for
/// the tile and the floating window that have their own title bar.
///
/// Everything comes from `kitStatusProvider`: the files are read once, when
/// it is built or invalidated, never by this widget's `build`.
class ProjectKitCard extends ConsumerWidget {
  final String projectPath;

  /// Opens the panel with this id (a section's, see `kitSections`).
  final void Function(String panelId) onOpen;

  /// «Riapplica»: apply the identity to the project again. Null while there
  /// is nothing to apply with.
  final VoidCallback? onReapply;

  /// Floats the card into its own window; the button is hidden when null.
  final VoidCallback? onPopOut;

  /// See [KitLens].
  final Set<String> detached;
  final Set<String> windows;
  final void Function(String id, {Offset? at})? onDetach;
  final void Function(String id)? onReattach;

  /// The most height the full card may take (see [KitCardLayout.fullRoom]):
  /// when it would take more, the card is the low one. Null means no limit.
  final double? maxHeight;

  /// The card is its title row alone (see [KitCardLayout.collapses]): the
  /// stale dot, which offers «Riapplica», and the pop-out, which shows the
  /// whole Kit in its own window.
  final bool collapsed;

  const ProjectKitCard({
    super.key,
    required this.projectPath,
    required this.onOpen,
    this.onReapply,
    this.onPopOut,
    this.detached = const {},
    this.windows = const {},
    this.onDetach,
    this.onReattach,
    this.maxHeight,
    this.collapsed = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(kitStatusProvider(projectPath)).valueOrNull;
    final applying = ref.watch(brandApplyBusyProvider);
    final popOut = onPopOut;
    final stale = status != null && status.staleGenerators.isNotEmpty;
    return LayoutBuilder(
      builder: (context, box) {
        final limit = maxHeight;
        final low =
            limit != null &&
            KitCardLayout.fullHeight(
                  cardWidth: box.maxWidth,
                  textScaler: MediaQuery.textScalerOf(context),
                ) >
                limit;
        return HudPanel(
          key: collapsed ? const ValueKey('kit-collapsed') : null,
          title: 'KIT',
          icon: AppIcons.palette,
          dense: true,
          titleOnly: collapsed,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (stale && collapsed)
                _StaleDot(
                  onReapply: applying ? null : onReapply,
                  applying: applying,
                ),
              if (popOut != null)
                IconButton(
                  icon: const Icon(Icons.open_in_new, size: 15),
                  tooltip: context.l10n.kitFloat,
                  color: HudTheme.accent.withValues(alpha: 0.8),
                  onPressed: popOut,
                  splashRadius: 14,
                  padding: EdgeInsets.zero,
                  // 24 px and no 48 px tap target: the card is short, and
                  // this button sets the height of its title row.
                  constraints: const BoxConstraints(
                    minWidth: 24,
                    minHeight: 24,
                  ),
                  style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
            ],
          ),
          child: collapsed
              ? const SizedBox.shrink()
              : ProjectKitContent(
                  projectPath: projectPath,
                  onOpen: onOpen,
                  onReapply: onReapply,
                  detached: detached,
                  windows: windows,
                  onDetach: onDetach,
                  onReattach: onReattach,
                  low: low,
                ),
        );
      },
    );
  }
}

/// The Kit without a frame: [KitLens] on the project's status.
class ProjectKitContent extends ConsumerWidget {
  final String projectPath;
  final void Function(String panelId) onOpen;
  final VoidCallback? onReapply;
  final Set<String> detached;
  final Set<String> windows;
  final void Function(String id, {Offset? at})? onDetach;
  final void Function(String id)? onReattach;
  final bool low;

  const ProjectKitContent({
    super.key,
    required this.projectPath,
    required this.onOpen,
    this.onReapply,
    this.detached = const {},
    this.windows = const {},
    this.onDetach,
    this.onReattach,
    this.low = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(kitStatusProvider(projectPath));
    return KitLens(
      projectPath: projectPath,
      // The last status stays on screen while a refresh reads again.
      status: async.valueOrNull,
      reading: async.isLoading,
      onOpen: onOpen,
      onReapply: onReapply,
      applying: ref.watch(brandApplyBusyProvider),
      detached: detached,
      windows: windows,
      onDetach: onDetach,
      onReattach: onReattach,
      low: low,
    );
  }
}

/// The amber dot in the title of a card too low for the sheet that says it:
/// the identity was changed and not applied.
class _StaleDot extends StatelessWidget {
  final VoidCallback? onReapply;
  final bool applying;

  const _StaleDot({required this.onReapply, this.applying = false});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: applying
          ? '${context.l10n.kitStaleIdentity} · ${context.l10n.kitApplying}'
          : onReapply == null
          ? context.l10n.kitStaleIdentity
          : '${context.l10n.kitStaleIdentity} · ${context.l10n.kitReapply}',
      child: InkResponse(
        onTap: onReapply,
        radius: 12,
        child: const Padding(
          padding: EdgeInsets.all(6),
          child: DecoratedBox(
            key: ValueKey('kit-stale-dot'),
            decoration: BoxDecoration(
              color: HudTheme.amber,
              shape: BoxShape.circle,
            ),
            child: SizedBox.square(dimension: 8),
          ),
        ),
      ),
    );
  }
}
