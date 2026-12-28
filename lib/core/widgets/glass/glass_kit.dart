/// The pieces every panel of the Kit is made of, in the thick glass of the
/// «Lente»: the ground, big buttons, sections, tabs, tiles, notices. One set,
/// so a panel added tomorrow speaks the same language as the others.
///
/// [GlassPane] is the way in: it paints the night behind a panel and turns
/// the Material controls inside it (buttons, fields, chips, switches) into
/// glass. The other widgets work inside it.
library;

import 'package:material_ui/material_ui.dart';

import '../../theme/app_icons.dart';
import '../cosmic/cosmic_backdrop.dart' show cosmicMotion;
import '../heading_semantics.dart';
import 'glass_paint.dart';

export 'glass_paint.dart';

/// The words on the glass, from the strongest to the faintest that still
/// reads (WCAG AA on the darkest and the lightest point of the ground).
abstract final class GlassInk {
  static const strong = Colors.white;
  static final body = Colors.white.withValues(alpha: 0.9);
  static final soft = Colors.white.withValues(alpha: 0.76);

  static const done = Color(0xFF7FF0AE);
  static const going = Color(0xFFC9B5FF);
  static const warn = Color(0xFFFFC766);
  static const danger = Color(0xFFFFA39B);
}

/// How a piece is doing: the small sign on a tab or a tile.
enum GlassMark { todo, going, done, warn }

(IconData, Color) glassMarkFace(GlassMark mark) => switch (mark) {
  GlassMark.todo => (AppIcons.add, Colors.white),
  GlassMark.going => (AppIcons.officeWorking, GlassInk.going),
  GlassMark.done => (AppIcons.check, GlassInk.done),
  GlassMark.warn => (AppIcons.warning, GlassInk.warn),
};

// ── The ground ──────────────────────────────────────────────────────────

/// The night under a panel, and the theme that makes its controls glass.
class GlassPane extends StatelessWidget {
  const GlassPane({super.key, required this.child});

  final Widget child;

  /// Whether [context] stands on a glass ground: shared pieces (the panels'
  /// header) keep their plain look elsewhere.
  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_GlassGround>() != null;

  @override
  Widget build(BuildContext context) => _GlassGround(
    child: Theme(
      data: glassTheme(Theme.of(context)),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          const Positioned.fill(
            child: RepaintBoundary(
              child: CustomPaint(painter: _GroundPainter()),
            ),
          ),
          Material(
            type: MaterialType.transparency,
            textStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: GlassInk.body,
              fontSize: 13.5,
              height: 1.4,
            ),
            child: child,
          ),
        ],
      ),
    ),
  );
}

class _GlassGround extends InheritedWidget {
  const _GlassGround({required super.child});

  @override
  bool updateShouldNotify(_GlassGround oldWidget) => false;
}

class _GroundPainter extends CustomPainter {
  const _GroundPainter();

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas
      ..save()
      ..clipRect(Offset.zero & size);
    paintKitBackdrop(canvas, size);
    // Darker than behind the Kit's lens: a panel is read, not only looked at.
    canvas
      ..drawRect(
        Offset.zero & size,
        Paint()..color = const Color.fromRGBO(13, 8, 40, .5),
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_GroundPainter old) => false;
}

// ── The theme ───────────────────────────────────────────────────────────

/// The look of a glass button: [solid] is the one action that matters.
ButtonStyle glassButtonStyle({
  bool solid = false,
  Color? tone,
  double height = 44,
  double radius = 20,
  EdgeInsetsGeometry padding = const EdgeInsets.symmetric(
    horizontal: 18,
    vertical: 8,
  ),
}) => ButtonStyle(
  backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
  shadowColor: const WidgetStatePropertyAll(Colors.transparent),
  surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
  elevation: const WidgetStatePropertyAll(0),
  foregroundColor: WidgetStateProperty.resolveWith(
    (s) => s.contains(WidgetState.disabled)
        ? Colors.white.withValues(alpha: 0.55)
        : Colors.white,
  ),
  iconColor: WidgetStateProperty.resolveWith(
    (s) => s.contains(WidgetState.disabled)
        ? Colors.white.withValues(alpha: 0.5)
        : Colors.white,
  ),
  iconSize: const WidgetStatePropertyAll(18),
  overlayColor: WidgetStatePropertyAll(Colors.white.withValues(alpha: 0.08)),
  textStyle: const WidgetStatePropertyAll(GlassButton.labelStyle),
  minimumSize: WidgetStatePropertyAll(Size(height, height)),
  padding: WidgetStatePropertyAll(padding),
  // The same size under a mouse and under a finger, on every system.
  visualDensity: VisualDensity.standard,
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  side: WidgetStateProperty.resolveWith(
    (s) => s.contains(WidgetState.focused)
        ? const BorderSide(color: Colors.white, width: 2)
        : BorderSide.none,
  ),
  shape: WidgetStatePropertyAll(
    RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius)),
  ),
  backgroundBuilder: (context, states, child) {
    final off = states.contains(WidgetState.disabled);
    return KitGlass(
      radius: radius,
      depth: 5,
      tone: solid ? KitTone.action : (tone ?? KitTone.plain),
      lit: !off && (solid || tone != null),
      solid: solid && !off,
      bright: !off && states.contains(WidgetState.hovered),
      child: child ?? const SizedBox.shrink(),
    );
  },
);

/// White laid thinly over the glass: a fill, an edge, a track. Never for
/// words, which stay above the readability floor (text_contrast_guard_test).
Color _film(double alpha) => Colors.white.withValues(alpha: alpha);

/// [base] with every control of a panel in glass.
ThemeData glassTheme(ThemeData base) {
  OutlineInputBorder field(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: color, width: width),
      );
  final quiet = Colors.white.withValues(alpha: 0.22);
  final hint = TextStyle(color: Colors.white.withValues(alpha: 0.62));
  return base.copyWith(
    textTheme: base.textTheme.apply(
      bodyColor: GlassInk.body,
      displayColor: Colors.white,
    ),
    iconTheme: base.iconTheme.copyWith(color: Colors.white),
    filledButtonTheme: FilledButtonThemeData(
      style: glassButtonStyle(solid: true),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(style: glassButtonStyle()),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled)
              ? Colors.white.withValues(alpha: 0.55)
              : Colors.white,
        ),
        iconColor: const WidgetStatePropertyAll(Colors.white),
        overlayColor: WidgetStatePropertyAll(_film(0.12)),
        minimumSize: const WidgetStatePropertyAll(Size(40, 40)),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        ),
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
        side: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.focused)
              ? const BorderSide(color: Colors.white, width: 2)
              : BorderSide.none,
        ),
        textStyle: const WidgetStatePropertyAll(
          TextStyle(
            fontFamily: 'Inter',
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => Colors.white.withValues(
            alpha: s.contains(WidgetState.disabled) ? 0.4 : 0.9,
          ),
        ),
        minimumSize: const WidgetStatePropertyAll(Size(40, 40)),
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    ),
    inputDecorationTheme: base.inputDecorationTheme.copyWith(
      filled: true,
      fillColor: const Color.fromRGBO(10, 5, 36, .5),
      hoverColor: _film(0.04),
      hintStyle: hint,
      labelStyle: TextStyle(color: GlassInk.soft),
      floatingLabelStyle: const TextStyle(color: Colors.white),
      helperStyle: TextStyle(color: GlassInk.soft),
      errorStyle: const TextStyle(color: GlassInk.danger),
      counterStyle: TextStyle(color: GlassInk.soft, fontSize: 11),
      prefixIconColor: GlassInk.soft,
      suffixIconColor: GlassInk.soft,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: field(quiet),
      enabledBorder: field(quiet),
      disabledBorder: field(_film(0.1)),
      focusedBorder: field(Colors.white.withValues(alpha: 0.85), 1.6),
      errorBorder: field(GlassInk.danger),
      focusedErrorBorder: field(GlassInk.danger, 1.6),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: _film(0.08),
      selectedColor: const Color(0xFF5B46C9),
      disabledColor: _film(0.04),
      checkmarkColor: Colors.white,
      // From the text theme: a chip takes nothing from around it, and a
      // style of its own would lose the app's font.
      labelStyle: (base.textTheme.labelLarge ?? const TextStyle()).copyWith(
        color: Colors.white,
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      side: BorderSide(color: _film(0.3)),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    progressIndicatorTheme: base.progressIndicatorTheme.copyWith(
      color: Colors.white,
      linearTrackColor: _film(0.14),
    ),
    sliderTheme: base.sliderTheme.copyWith(
      activeTrackColor: KitTone.going,
      inactiveTrackColor: _film(0.18),
      activeTickMarkColor: Colors.transparent,
      inactiveTickMarkColor: Colors.transparent,
      thumbColor: Colors.white,
      overlayColor: _film(0.12),
      trackHeight: 6,
    ),
    checkboxTheme: base.checkboxTheme.copyWith(
      side: BorderSide(color: Colors.white.withValues(alpha: 0.7), width: 1.6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      fillColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected)
            ? KitTone.done
            : Colors.transparent,
      ),
      checkColor: const WidgetStatePropertyAll(Color(0xFF0D0828)),
    ),
    switchTheme: base.switchTheme.copyWith(
      thumbColor: const WidgetStatePropertyAll(Colors.white),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected)
            ? const Color(0xFF2E9E63)
            : _film(0.16),
      ),
      trackOutlineColor: WidgetStatePropertyAll(_film(0.4)),
    ),
    dividerTheme: base.dividerTheme.copyWith(color: _film(0.14)),
  );
}

// ── Buttons ─────────────────────────────────────────────────────────────

/// A big glass button: icon, label and, when given, a line under it saying
/// what will happen. [primary] is the red one: at most one on a panel.
class GlassButton extends StatelessWidget {
  const GlassButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.hint,
    this.primary = false,
    this.tone,
    this.busy = false,
    this.expand = false,
    this.tooltip,
  });

  /// What the label is written in, and what a button with an icon takes beside
  /// it: for whoever must know whether the words fit before it is laid out.
  static const labelStyle = TextStyle(
    fontFamily: 'Inter',
    fontSize: 13.5,
    fontWeight: FontWeight.w700,
    height: 1.2,
  );
  static const double chromeWidth = 18 + 18 + 9 + 18;

  final String label;
  final IconData? icon;
  final String? hint;

  /// Null turns the button off.
  final VoidCallback? onPressed;
  final bool primary;

  /// A light of another colour in the glass (a service's, a state's).
  final Color? tone;

  /// Working: a spinner instead of the icon, and no second press.
  final bool busy;

  /// As wide as it is given room.
  final bool expand;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final hint = this.hint;
    final words = hint == null
        ? Text(label, maxLines: 1, overflow: TextOverflow.ellipsis)
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 3),
              Text(
                hint,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: Colors.white.withValues(alpha: 0.8),
                ),
              ),
            ],
          );
    final Widget? sign = busy
        ? const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : icon == null
        ? null
        : Icon(icon, size: hint == null ? 18 : 22);
    final button = OutlinedButton(
      onPressed: busy ? null : onPressed,
      style: glassButtonStyle(
        solid: primary,
        tone: tone,
        height: hint == null ? 46 : 60,
        radius: hint == null ? 22 : 20,
      ),
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        mainAxisAlignment: hint == null
            ? MainAxisAlignment.center
            : MainAxisAlignment.start,
        children: [
          if (sign != null) ...[sign, SizedBox(width: hint == null ? 9 : 13)],
          Flexible(child: words),
        ],
      ),
    );
    final sized = expand
        ? SizedBox(width: double.infinity, child: button)
        : button;
    return tooltip == null ? sized : Tooltip(message: tooltip, child: sized);
  }
}

/// A round glass button with only its sign: [tooltip] is its name.
class GlassIconButton extends StatelessWidget {
  const GlassIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.selected = false,
    this.tone,
    this.size = 42,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool selected;
  final Color? tone;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    child: IconButton(
      onPressed: onPressed,
      tooltip: tooltip,
      icon: Icon(icon, size: size * .43),
      style: glassButtonStyle(
        tone: selected ? (tone ?? KitTone.going) : tone,
        height: size,
        radius: size / 2,
        padding: EdgeInsets.zero,
      ),
    ),
  );
}

// ── Sections ────────────────────────────────────────────────────────────

/// A slab of glass with a title: what a panel is divided into.
class GlassSection extends StatefulWidget {
  const GlassSection({
    super.key,
    required this.child,
    this.title,
    this.icon,
    this.count,
    this.hint,
    this.actions = const [],
    this.tone,
    this.collapsible = false,
    this.initiallyOpen = true,
    this.padding = const EdgeInsets.fromLTRB(16, 14, 16, 16),
    this.margin = const EdgeInsets.only(bottom: 14),
  });

  final String? title;
  final IconData? icon;

  /// Beside the title: how many there are, or how it is doing.
  final String? count;

  /// One line under the title: what the section is for.
  final String? hint;
  final List<Widget> actions;

  /// The light in the glass, for a section that asks for attention.
  final Color? tone;

  /// The title opens and closes it.
  final bool collapsible;
  final bool initiallyOpen;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final Widget child;

  @override
  State<GlassSection> createState() => _GlassSectionState();
}

class _GlassSectionState extends State<GlassSection> {
  late bool _open = !widget.collapsible || widget.initiallyOpen;

  @override
  Widget build(BuildContext context) {
    final title = widget.title;
    final hint = widget.hint;
    Widget? head;
    if (title != null) {
      head = Row(
        children: [
          if (widget.icon != null) ...[
            Icon(widget.icon, size: 18, color: widget.tone ?? GlassInk.going),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                HeadingSemantics(
                  level: 3,
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: title),
                        if (widget.count case final count?)
                          TextSpan(
                            text: '   $count',
                            style: TextStyle(
                              color: GlassInk.soft,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                      ],
                    ),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (hint != null && _open)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      hint,
                      style: TextStyle(
                        color: GlassInk.soft,
                        fontSize: 12,
                        height: 1.4,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          for (final action in widget.actions) ...[
            const SizedBox(width: 8),
            action,
          ],
          if (widget.collapsible)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Icon(
                _open ? AppIcons.chevronUp : AppIcons.chevronDown,
                size: 18,
              ),
            ),
        ],
      );
      if (widget.collapsible) {
        head = Semantics(
          button: true,
          expanded: _open,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: head,
            ),
          ),
        );
      }
    }
    return Padding(
      padding: widget.margin,
      child: RepaintBoundary(
        child: KitGlass(
          radius: 22,
          depth: 5,
          tone: widget.tone ?? KitTone.plain,
          lit: widget.tone != null,
          child: Padding(
            padding: widget.padding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                ?head,
                if (head != null && _open) const SizedBox(height: 16),
                if (_open) widget.child,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ── Tabs ────────────────────────────────────────────────────────────────

/// One choice of [GlassTabs].
class GlassTab<T> {
  const GlassTab(
    this.value,
    this.label,
    this.icon, {
    this.key,
    this.count,
    this.mark,
  });

  final T value;
  final String label;
  final IconData icon;
  final Key? key;
  final String? count;
  final GlassMark? mark;
}

/// The Kit's bar for the inside of a panel: two to seven choices on one
/// piece of glass, and a lens over the chosen one.
class GlassTabs<T> extends StatelessWidget {
  const GlassTabs({
    super.key,
    required this.tabs,
    required this.selected,
    required this.onSelect,
  });

  final List<GlassTab<T>> tabs;
  final T selected;
  final ValueChanged<T> onSelect;

  @override
  Widget build(BuildContext context) {
    final at = tabs.indexWhere((t) => t.value == selected);
    return LayoutBuilder(
      builder: (context, box) {
        final cell = (box.maxWidth - 10) / tabs.length;
        // The sign above the word when there is no room beside it.
        final stacked = cell < 118;
        final height = stacked ? 60.0 : 50.0;
        return SizedBox(
          height: height,
          child: KitGlass(
            radius: 25,
            child: Stack(
              children: [
                if (at >= 0)
                  AnimatedPositioned(
                    duration: cosmicMotion(context)
                        ? const Duration(milliseconds: 240)
                        : Duration.zero,
                    curve: Curves.easeOutCubic,
                    left: 5 + cell * at,
                    top: 3,
                    bottom: 3,
                    width: cell,
                    child: const KitGlass(
                      radius: 22,
                      depth: 5,
                      bright: true,
                      lit: true,
                      tone: KitTone.going,
                      child: SizedBox.expand(),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  child: Row(
                    children: [
                      for (final tab in tabs)
                        SizedBox(
                          width: cell,
                          child: _tab(tab, stacked: stacked),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _tab(GlassTab<T> tab, {required bool stacked}) {
    final on = tab.value == selected;
    final mark = tab.mark == null ? null : glassMarkFace(tab.mark!);
    final icon = Icon(tab.icon, size: 18, color: Colors.white);
    final label = Text.rich(
      TextSpan(
        children: [
          TextSpan(text: tab.label),
          if (tab.count case final count?)
            TextSpan(
              text: ' $count',
              style: TextStyle(color: GlassInk.soft),
            ),
        ],
      ),
      maxLines: 1,
      style: TextStyle(
        color: Colors.white,
        fontSize: stacked ? 11.5 : 13,
        fontWeight: on ? FontWeight.w700 : FontWeight.w500,
      ),
    );
    final sign = mark == null ? null : Icon(mark.$1, size: 12, color: mark.$2);
    final face = stacked
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  icon,
                  if (sign != null) ...[const SizedBox(width: 4), sign],
                ],
              ),
              const SizedBox(height: 4),
              label,
            ],
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              icon,
              const SizedBox(width: 8),
              label,
              if (sign != null) ...[const SizedBox(width: 6), sign],
            ],
          );
    return Semantics(
      selected: on,
      button: true,
      inMutuallyExclusiveGroup: true,
      child: InkWell(
        key: tab.key,
        borderRadius: BorderRadius.circular(22),
        onTap: () => onSelect(tab.value),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: FittedBox(fit: BoxFit.scaleDown, child: face),
          ),
        ),
      ),
    );
  }
}

// ── Tiles ───────────────────────────────────────────────────────────────

/// One thing in a list or a grid: a thin sheet of glass that lights up under
/// the pointer and when chosen.
class GlassTile extends StatefulWidget {
  const GlassTile({
    super.key,
    this.title,
    this.titleWidget,
    this.icon,
    this.leading,
    this.subtitle,
    this.body,
    this.trailing,
    this.onTap,
    this.selected = false,
    this.tone,
    this.margin = const EdgeInsets.only(bottom: 8),
    this.padding = const EdgeInsets.fromLTRB(14, 10, 10, 10),
  });

  final String? title;

  /// Instead of [title], when the words need more than one style.
  final Widget? titleWidget;
  final IconData? icon;

  /// Instead of [icon]: a logo, a tick.
  final Widget? leading;
  final String? subtitle;

  /// Under the words, as wide as the tile.
  final Widget? body;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool selected;
  final Color? tone;
  final EdgeInsetsGeometry margin;
  final EdgeInsetsGeometry padding;

  @override
  State<GlassTile> createState() => _GlassTileState();
}

class _GlassTileState extends State<GlassTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final tone = w.tone ?? KitTone.going;
    final radius = BorderRadius.circular(17);
    final alive = _hovered && w.onTap != null;
    final row = Row(
      children: [
        if (w.leading != null || w.icon != null) ...[
          w.leading ?? Icon(w.icon, size: 20, color: w.tone ?? GlassInk.going),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (w.titleWidget case final title?)
                title
              else if (w.title case final title?)
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    height: 1.3,
                  ),
                ),
              if (w.subtitle case final subtitle? when subtitle.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: GlassInk.soft,
                      fontSize: 12,
                      height: 1.35,
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (w.trailing != null) ...[const SizedBox(width: 8), w.trailing!],
      ],
    );
    final face = Padding(
      padding: w.padding,
      child: w.body == null
          ? row
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [row, w.body!],
            ),
    );
    return Padding(
      padding: w.margin,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.white.withValues(alpha: alive ? .2 : .13),
              Colors.white.withValues(alpha: alive ? .1 : .05),
              if (w.selected)
                tone.withValues(alpha: .4)
              else
                Colors.white.withValues(alpha: alive ? .14 : .07),
            ],
          ),
          border: Border.all(
            color: w.selected
                ? tone
                : Colors.white.withValues(alpha: alive ? .5 : .24),
            width: w.selected ? 1.6 : 1,
          ),
        ),
        child: w.onTap == null
            ? face
            : Semantics(
                selected: w.selected,
                button: true,
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    borderRadius: radius,
                    onTap: w.onTap,
                    onHover: (on) => setState(() => _hovered = on),
                    child: face,
                  ),
                ),
              ),
      ),
    );
  }
}

/// A small word on glass: a date, a scope, a state.
class GlassPill extends StatelessWidget {
  const GlassPill(this.label, {super.key, this.color, this.icon});

  final String label;
  final Color? color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final color = this.color ?? GlassInk.body;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── What a panel says ───────────────────────────────────────────────────

/// How full something is: the words the agent reads, a month's spend, a
/// plan's steps.
class GlassMeter extends StatelessWidget {
  const GlassMeter({
    super.key,
    required this.value,
    this.label,
    this.trailing,
    this.tone,
  });

  /// From 0 to 1; more is full.
  final double value;
  final String? label;
  final String? trailing;
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final text = TextStyle(color: GlassInk.soft, fontSize: 12);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(5),
          child: LinearProgressIndicator(
            value: value.clamp(0.0, 1.0),
            minHeight: 9,
            color: tone ?? KitTone.done,
          ),
        ),
        if (label != null || trailing != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                Expanded(child: Text(label ?? '', style: text)),
                if (trailing != null) Text(trailing!, style: text),
              ],
            ),
          ),
      ],
    );
  }
}

/// Something the person should know, with the way out beside it.
class GlassNotice extends StatelessWidget {
  const GlassNotice({
    super.key,
    required this.text,
    this.icon = AppIcons.warning,
    this.color = GlassInk.warn,
    this.action,
    this.margin = const EdgeInsets.fromLTRB(16, 0, 16, 10),
  });

  final String text;
  final IconData icon;
  final Color color;
  final Widget? action;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) => Container(
    margin: margin,
    padding: EdgeInsets.fromLTRB(14, 6, action == null ? 14 : 6, 6),
    constraints: const BoxConstraints(minHeight: 42),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.13),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: color.withValues(alpha: 0.5)),
    ),
    child: action == null
        ? _words()
        : LayoutBuilder(
            builder: (context, box) {
              // Beside the words only when both have room; under them in a
              // narrow panel or with large text.
              final room =
                  box.maxWidth / MediaQuery.textScalerOf(context).scale(1);
              return room >= _beside
                  ? Row(
                      children: [
                        Expanded(child: _words()),
                        action!,
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [_words(), const SizedBox(height: 6), action!],
                    );
            },
          ),
  );

  static const double _beside = 300;

  Widget _words() => Row(
    children: [
      Icon(icon, size: 18, color: color),
      const SizedBox(width: 10),
      Expanded(
        child: Text(
          text,
          style: const TextStyle(color: Colors.white, fontSize: 12.5),
        ),
      ),
    ],
  );
}

/// Something was just taken away, and can still come back.
class GlassUndo extends StatelessWidget {
  const GlassUndo({
    super.key,
    required this.text,
    required this.label,
    required this.onUndo,
  });

  final String text;
  final String label;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: GlassNotice(
      text: text,
      icon: AppIcons.delete,
      color: GlassInk.going,
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      action: TextButton.icon(
        onPressed: onUndo,
        icon: const Icon(AppIcons.undo, size: 16),
        label: Text(label),
      ),
    ),
  );
}

/// A panel with nothing in it yet: what it is for, and what to do first.
class GlassEmpty extends StatelessWidget {
  const GlassEmpty({
    super.key,
    required this.icon,
    required this.title,
    this.text,
    this.actions = const [],
  });

  final IconData icon;
  final String title;
  final String? text;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => GlassSection(
    padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
    child: Column(
      children: [
        KitGlass(
          radius: 30,
          lit: true,
          tone: KitTone.going,
          child: SizedBox(
            width: 60,
            height: 60,
            child: Icon(icon, size: 26, color: Colors.white),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
        if (text != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              text!,
              textAlign: TextAlign.center,
              style: TextStyle(color: GlassInk.soft, fontSize: 13, height: 1.5),
            ),
          ),
        if (actions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 18),
            child: Wrap(
              alignment: WrapAlignment.center,
              spacing: 10,
              runSpacing: 10,
              children: actions,
            ),
          ),
      ],
    ),
  );
}

/// The field that narrows a long list.
class GlassSearch extends StatelessWidget {
  const GlassSearch({
    super.key,
    required this.controller,
    required this.hint,
    required this.clearLabel,
  });

  final TextEditingController controller;
  final String hint;
  final String clearLabel;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => TextField(
      controller: controller,
      style: const TextStyle(fontSize: 13.5),
      decoration: InputDecoration(
        hintText: hint,
        isDense: true,
        prefixIcon: const Icon(AppIcons.search, size: 18),
        suffixIcon: controller.text.isEmpty
            ? null
            : IconButton(
                tooltip: clearLabel,
                onPressed: controller.clear,
                icon: const Icon(AppIcons.close, size: 16),
              ),
      ),
    ),
  );
}

/// The bar under a panel: how things stand on the left, what to do on the
/// right, always in the same place while the panel scrolls.
class GlassBar extends StatelessWidget {
  const GlassBar({super.key, this.status, required this.actions});

  final Widget? status;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color.fromRGBO(13, 8, 40, .55),
      border: Border(
        top: BorderSide(color: Colors.white.withValues(alpha: 0.18)),
      ),
    ),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?status,
          Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 8,
            children: actions,
          ),
        ],
      ),
    ),
  );
}
