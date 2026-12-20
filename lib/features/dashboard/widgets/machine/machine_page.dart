import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../../core/widgets/page_nav.dart';
import '../hud/hud_theme.dart';
import '../../../../core/window/app_title_bar.dart';
import '../../../../core/window/page_title.dart';
import '../../../../core/l10n/l10n.dart';

/// Text tones of the machine pages, on [HudTheme.background]. Measured on
/// #1E1B4B: primary 13.7:1, muted 7.6:1, faint 5.7:1 (5.5:1 on the hero
/// panel). Faint is the repo's floor (white at 55 %, see
/// `text_contrast_guard_test.dart`): scales and secondary lines only.
abstract final class MachineText {
  static final primary = Colors.white.withValues(alpha: 0.92);
  static final muted = Colors.white.withValues(alpha: 0.66);
  static final faint = Colors.white.withValues(alpha: 0.55);
  static final hairline = Colors.white.withValues(alpha: 0.07);

  static const tabular = [FontFeature.tabularFigures()];
}

/// The frame of the four machine pages: the shared header (menu, back,
/// home), a title that says which part of the machine this is, and a
/// column at most 1080 px wide — at 1920 the old bars ran across the whole
/// screen, a metre of blue to say «0.1 %».
class MachinePage extends StatelessWidget {
  final String title;
  final String? subtitle;
  final IconData icon;
  final List<Widget> trailing;
  final List<Widget> children;

  const MachinePage({
    super.key,
    required this.title,
    required this.icon,
    required this.children,
    this.subtitle,
    this.trailing = const [],
  });

  @override
  Widget build(BuildContext context) {
    return PageEscapeScope(
      child: Scaffold(
        backgroundColor: HudTheme.background,
        body: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(-0.9, -1.1),
              radius: 1.4,
              colors: [
                Color.lerp(HudTheme.panel, HudTheme.background, 0.2)!,
                HudTheme.background,
              ],
            ),
          ),
          child: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _header(),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 40),
                    children: [
                      Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1080),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: children,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _header() {
    return AppTitleBar(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 16, 14),
        child: Row(
          children: [
            const PageNavCluster(),
            const SizedBox(width: 10),
            Icon(icon, size: 22, color: HudTheme.accent),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PageTitle(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: MachineText.primary,
                        fontSize: 21,
                        fontWeight: FontWeight.w600,
                        height: 1.2,
                      ),
                    ),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty)
                    Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: MachineText.muted, fontSize: 13),
                    ),
                ],
              ),
            ),
            ...trailing,
          ],
        ),
      ),
    );
  }
}

/// The one raised surface of a page: the hero. Everything else sits on the
/// page itself, separated by space and a heading — not a stack of
/// identical cards.
class MachinePanel extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;

  const MachinePanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(22, 20, 18, 16),
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: HudTheme.panel.withValues(alpha: 0.62),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
    ),
    child: child,
  );
}

/// A section of a page: a title in sentence case, an optional line on the
/// right (how the list is ordered, when it refreshes) and a hairline.
class MachineSection extends StatelessWidget {
  final String title;
  final Widget? trailing;
  final Widget child;

  const MachineSection({
    super.key,
    required this.title,
    required this.child,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 34),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: TextStyle(
                      color: MachineText.primary,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              // Flexible: on a narrow window a long note on the right
              // wraps instead of pushing the row past its edge.
              if (trailing != null) ...[
                const SizedBox(width: 12),
                Flexible(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: trailing,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          Divider(height: 1, thickness: 1, color: MachineText.hairline),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }
}

/// «dal vivo» only while readings keep arriving: past three missed
/// readings it says how long the numbers have been still — a frozen number
/// next to «live» is the worst kind of wrong.
class MachineLiveBadge extends StatefulWidget {
  final DateTime? lastUpdate;
  final Duration cadence;

  const MachineLiveBadge({
    super.key,
    required this.lastUpdate,
    this.cadence = const Duration(seconds: 2),
  });

  @override
  State<MachineLiveBadge> createState() => _MachineLiveBadgeState();
}

class _MachineLiveBadgeState extends State<MachineLiveBadge> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    // Only to notice silence: when readings arrive the page rebuilds anyway.
    _tick = Timer.periodic(const Duration(seconds: 2), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final last = widget.lastUpdate;
    final age = last == null ? null : DateTime.now().difference(last);
    final live = age != null && age <= widget.cadence * 3;
    final color = live ? HudTheme.ok : HudTheme.amber;
    final text = last == null
        ? context.l10n.machineLiveWaiting
        : live
        ? context.l10n.machineLive
        : context.l10n.machineLiveStale('${age!.inSeconds}');

    return Tooltip(
      message: live
          ? context.l10n.machineLiveEvery('${widget.cadence.inSeconds}')
          : context.l10n.machineLiveMissing,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 7),
            Text(
              text,
              style: TextStyle(color: MachineText.muted, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}
