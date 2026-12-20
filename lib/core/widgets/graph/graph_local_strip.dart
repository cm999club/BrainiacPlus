import 'package:material_ui/material_ui.dart';

import '../../../features/dashboard/widgets/hud/hud_theme.dart';
import '../../graph/graph_view_settings.dart';
import '../../theme/app_icons.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The Vicinato's strip (spec F3 §2.2, §5), along the bottom of a graph
/// in Vicinato mode, above the info bar: the root, «Profondità» 1·2·3,
/// «Entranti», «Uscenti» and «Tra vicini», «mostrati X di Y» (announced
/// as it changes) with «Mostra altri» while the caps leave nodes out, and
/// ✕ to go back to the whole graph.
///
/// One line of [height] from [wideWidth] up, two of [twoRowHeight] below:
/// the screen passes [heightFor] its width, plus margins, as the canvas's
/// bottom inset.
class GraphLocalStrip extends StatelessWidget {
  const GraphLocalStrip({
    super.key,
    required this.rootLabel,
    required this.settings,
    required this.shown,
    required this.reached,
    required this.onChanged,
    required this.onMore,
    required this.onClose,
    this.directionsDisabledReason,
    this.purpose,
  });

  static const double height = 48;
  static const double twoRowHeight = 84;
  static const double wideWidth = 900;

  /// The strip's height at [width].
  static double heightFor(double width) =>
      width >= wideWidth ? height : twoRowHeight;

  /// The root's name.
  final String rootLabel;

  /// Depth and directions; changes go to [onChanged].
  final GraphLocalSettings settings;
  final ValueChanged<GraphLocalSettings> onChanged;

  /// «mostrati [shown] di [reached]».
  final int shown;
  final int reached;

  /// «Mostra altri»; shown only while [shown] < [reached].
  final VoidCallback onMore;

  /// ✕: back to the whole graph.
  final VoidCallback onClose;

  /// Why «Entranti» and «Uscenti» mean nothing here (a graph whose links
  /// have no direction): they show off, dimmed, and say why in their
  /// tooltips.
  final String? directionsDisabledReason;

  /// What a Vicinato the screen opened for a reason shows instead of
  /// «VICINATO» («Impatto: chi dipende da qui», F4 spec §5.1); its ✕ goes
  /// back to the user's own Vicinato, not to the whole graph.
  final String? purpose;

  @override
  Widget build(BuildContext context) {
    final noDirections = directionsDisabledReason;
    final purpose = this.purpose;
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= wideWidth;
        final controls = <Widget>[
          Text(
            context.l10n.grDepth,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.7),
              fontSize: 11,
            ),
          ),
          const SizedBox(width: 6),
          for (
            var d = GraphLocalSettings.depthRange.min;
            d <= GraphLocalSettings.depthRange.max;
            d++
          )
            _DepthButton(
              depth: d,
              selected: settings.depth == d,
              onTap: () => onChanged(settings.copyWith(depth: d)),
            ),
          const SizedBox(width: 10),
          _Toggle(
            keyName: 'incoming',
            label: context.l10n.grIncoming,
            tooltip: noDirections ?? context.l10n.grIncomingHint,
            on: noDirections == null && settings.incoming,
            onTap: noDirections != null
                ? null
                : () => onChanged(
                    settings.copyWith(incoming: !settings.incoming),
                  ),
          ),
          _Toggle(
            keyName: 'outgoing',
            label: context.l10n.grOutgoing,
            tooltip: noDirections ?? context.l10n.grOutgoingHint,
            on: noDirections == null && settings.outgoing,
            onTap: noDirections != null
                ? null
                : () => onChanged(
                    settings.copyWith(outgoing: !settings.outgoing),
                  ),
          ),
          _Toggle(
            keyName: 'neighbourLinks',
            label: context.l10n.grBetween,
            tooltip: context.l10n.grBetweenHint,
            on: settings.neighbourLinks,
            onTap: () => onChanged(
              settings.copyWith(neighbourLinks: !settings.neighbourLinks),
            ),
          ),
        ];
        final head = <Widget>[
          Icon(
            purpose == null ? AppIcons.neighbourhood : AppIcons.radar,
            size: 14,
            color: HudTheme.accent,
          ),
          const SizedBox(width: 8),
          if (purpose == null)
            Text(
              context.l10n.grLocalCaps,
              style: TextStyle(
                color: HudTheme.accent,
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.5,
              ),
            )
          else
            Text(
              purpose,
              maxLines: 1,
              softWrap: false,
              style: const TextStyle(
                color: HudTheme.accent,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              '«$rootLabel»',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontFamily: 'monospace',
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ];
        final tail = <Widget>[
          Semantics(
            container: true,
            liveRegion: true,
            child: Text(
              context.l10n.grShownOf(shown, reached),
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.7),
                fontFamily: 'monospace',
                fontSize: 11,
              ),
            ),
          ),
          if (shown < reached) ...[
            const SizedBox(width: 4),
            TextButton(
              key: const ValueKey('graph.local.more'),
              onPressed: onMore,
              style: TextButton.styleFrom(
                foregroundColor: HudTheme.accent,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 32),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
              child: Text(
                context.l10n.grShowMore,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
          ],
          IconButton(
            tooltip: purpose == null
                ? context.l10n.grExitLocal
                : context.l10n.grBackLocal,
            onPressed: onClose,
            icon: const Icon(AppIcons.close, size: 16),
            color: HudTheme.accent,
            visualDensity: VisualDensity.compact,
          ),
        ];
        final body = wide
            ? Row(
                children: [
                  ...head,
                  const SizedBox(width: 14),
                  ...controls,
                  const Spacer(),
                  ...tail,
                ],
              )
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [...head, const Spacer(), ...tail]),
                  // Molto stretta: i comandi scorrono invece di tagliarsi.
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(children: controls),
                  ),
                ],
              );
        return _stripShell(
          context,
          height: wide ? height : twoRowHeight,
          body: body,
        );
      },
    );
  }
}

/// The look the Vicinato's strips share: a floating HUD panel over the
/// map, [height] tall, read as «Vicinato».
Widget _stripShell(
  BuildContext context, {
  required double height,
  required Widget body,
}) => SizedBox(
  height: height,
  child: DecoratedBox(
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
        label: context.l10n.grLocal,
        child: Padding(
          padding: const EdgeInsets.only(left: 12, right: 4),
          child: body,
        ),
      ),
    ),
  ),
);

/// «VICINATO · «root» · [message]», where the Vicinato's strip goes when the
/// map cannot show its root: the filters hide it («Azzera filtri», [onReset],
/// brings it back), or it is no longer in the graph ([rootLabel] null, no
/// [onReset]). The message is announced as it comes. ✕ forgets the
/// Vicinato, so it never comes back on its own.
///
/// One line of [height] from [wideWidth] up, two of [twoRowHeight] below:
/// the screen passes [heightFor] its width, plus margins, as the canvas's
/// bottom inset.
class GraphLocalHiddenStrip extends StatelessWidget {
  const GraphLocalHiddenStrip({
    super.key,
    required this.rootLabel,
    required this.message,
    required this.onClose,
    this.onReset,
  });

  static const double height = GraphLocalStrip.height;
  static const double twoRowHeight = 76;
  static const double wideWidth = 600;

  /// The strip's height at [width].
  static double heightFor(double width) =>
      width >= wideWidth ? height : twoRowHeight;

  /// The root's name, or null when it is no longer in the graph.
  final String? rootLabel;

  /// Why the map does not show the root («nascosto dai filtri»).
  final String message;

  /// «Azzera filtri»; null hides it.
  final VoidCallback? onReset;

  /// ✕: the Vicinato is forgotten.
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= wideWidth;
        final label = rootLabel;
        final head = <Widget>[
          const Icon(AppIcons.neighbourhood, size: 14, color: HudTheme.accent),
          const SizedBox(width: 8),
          Text(
            context.l10n.grLocalCaps,
            style: TextStyle(
              color: HudTheme.accent,
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.5,
            ),
          ),
          if (label != null) ...[
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                '«$label»',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontFamily: 'monospace',
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ];
        final why = Semantics(
          container: true,
          liveRegion: true,
          child: Text(
            message,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: HudTheme.amber,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        );
        final reset = onReset == null
            ? null
            : TextButton.icon(
                onPressed: onReset,
                icon: const Icon(AppIcons.replay, size: 14),
                label: Text(
                  context.l10n.grResetFilters,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
                style: TextButton.styleFrom(
                  foregroundColor: HudTheme.accent,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                ),
              );
        final close = IconButton(
          tooltip: context.l10n.grExitLocal,
          onPressed: onClose,
          icon: const Icon(AppIcons.close, size: 16),
          color: HudTheme.accent,
          visualDensity: VisualDensity.compact,
        );
        final body = wide
            ? Row(
                children: [
                  ...head,
                  const SizedBox(width: 10),
                  Flexible(child: why),
                  const Spacer(),
                  ?reset,
                  close,
                ],
              )
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Row(children: [...head, const Spacer(), close]),
                  Row(
                    children: [
                      Expanded(child: why),
                      ?reset,
                      const SizedBox(width: 4),
                    ],
                  ),
                ],
              );
        return _stripShell(
          context,
          height: wide ? height : twoRowHeight,
          body: body,
        );
      },
    );
  }
}

/// «1», «2», «3»: a depth, highlighted when it is the current one.
class _DepthButton extends StatelessWidget {
  const _DepthButton({
    required this.depth,
    required this.selected,
    required this.onTap,
  });

  final int depth;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 2),
      // L'azione sta sul nodo: excludeSemantics toglie quella dell'InkWell,
      // e uno screen reader non potrebbe premerlo.
      child: Semantics(
        button: true,
        selected: selected,
        label: context.l10n.grDepthN(depth),
        onTap: onTap,
        excludeSemantics: true,
        child: InkWell(
          key: ValueKey('graph.local.depth.$depth'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(6),
          child: Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected
                  ? HudTheme.accent.withValues(alpha: 0.2)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: selected
                    ? HudTheme.accent
                    : Colors.white.withValues(alpha: 0.2),
              ),
            ),
            child: Text(
              '$depth',
              style: TextStyle(
                color: selected
                    ? HudTheme.accent
                    : Colors.white.withValues(alpha: 0.85),
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// «◉ Entranti»: one of the Vicinato's switches; without [onTap], off and
/// dimmed.
class _Toggle extends StatelessWidget {
  const _Toggle({
    required this.keyName,
    required this.label,
    required this.tooltip,
    required this.on,
    required this.onTap,
  });

  final String keyName;
  final String label;
  final String tooltip;
  final bool on;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        toggled: on,
        enabled: enabled,
        label: label,
        onTap: onTap,
        excludeSemantics: true,
        child: InkWell(
          key: ValueKey('graph.local.$keyName'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(6),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  on ? AppIcons.radioOn : AppIcons.radioOff,
                  size: 13,
                  color: on
                      ? HudTheme.accent
                      : Colors.white.withValues(alpha: 0.55),
                ),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: TextStyle(
                    color: Colors.white.withValues(
                      alpha: on ? 0.9 : (enabled ? 0.6 : 0.55),
                    ),
                    fontSize: 11,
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
