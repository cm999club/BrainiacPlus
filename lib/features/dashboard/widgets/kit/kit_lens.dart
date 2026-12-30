import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/l10n/l10n.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/cosmic/cosmic_backdrop.dart' show cosmicMotion;
import '../../../../core/widgets/service_mark.dart';
import '../../../../core/services/service_logo.dart';
import '../../providers/project_kit_provider.dart';
import '../../../connections/google/google_parts.dart' show GoogleArt;
import '../hud/hud_theme.dart';
import 'kit_brand.dart';
import '../../../../core/widgets/glass/glass_paint.dart';
import 'kit_sections.dart';

/// The sizes of the Kit for a width and a text scale: the widget lays itself
/// out with them, and whoever has to know its height before asks them too.
class KitMetrics {
  const KitMetrics(this.width, this.textScaler);

  /// Of the content, inside [pad].
  final double width;
  final TextScaler textScaler;

  static const double pad = 12;
  static const double gap = 10;

  /// The widest a tab gets: few tabs stay together at the centre.
  static const double maxTab = 116;

  /// The widest the sheet and the bar get in a wide panel.
  static const double maxWidth = 720;

  double _t(double size) => textScaler.scale(size);

  /// The button goes under the text instead of beside it.
  bool get narrow => width < 360;

  double get groups => math.max(32, _t(12) + 18);
  double get bar => math.max(64, 40 + _t(11.5) * 1.6);
  double get title => math.max(30, _t(14) * 1.4);
  double get line => _t(12) * 1.5;
  double get button => math.max(40, _t(13) + 24);

  /// What the sheet needs besides its lines.
  double get _sheetFrame => 12 + title + 2 + 12 + (narrow ? button + 6 : 0);

  double get minSheet =>
      math.max(_sheetFrame + 2 * line, 12 + title + button + 12);
  double get fullSheet => math.max(minSheet, _sheetFrame + 3 * line + 6);

  /// The groups and the bar alone: a panel too low for the sheet.
  double get low => 2 * pad + groups + gap + bar;
  double get least => low + gap + minSheet;
  double get full => low + gap + fullSheet;

  /// How many lines a sheet [height] tall shows.
  int linesIn(double height) =>
      math.max(1, ((height - _sheetFrame) / line).floor());
}

/// The Kit: three groups, one bar of thick glass with a lens over the chosen
/// tab, and what that tab holds (design 2026-12-28, the user's «Lente»).
///
/// It fills the height it is given: a tall panel gives the sheet more lines,
/// a low one ([low], or too little room) keeps the bar alone, where a tab
/// opens its panel at once.
class KitLens extends StatefulWidget {
  const KitLens({
    super.key,
    required this.projectPath,
    required this.status,
    required this.onOpen,
    this.reading = false,
    this.onReapply,
    this.applying = false,
    this.detached = const {},
    this.windows = const {},
    this.onDetach,
    this.onReattach,
    this.low = false,
  });

  final String projectPath;

  /// Null while it is being read ([reading]) or when it could not be: then
  /// nothing is claimed about the sections.
  final KitStatus? status;
  final bool reading;

  final void Function(String id) onOpen;

  /// Null while there is nothing to apply the identity with.
  final VoidCallback? onReapply;
  final bool applying;

  /// The sections on the page by themselves, and which of them are in a
  /// floating window (the others are tiles).
  final Set<String> detached;
  final Set<String> windows;

  /// Puts a section on the page by itself: beside the Kit, or in a window
  /// where the pointer let its tab go ([at], global). Null: no detaching.
  final void Function(String id, {Offset? at})? onDetach;
  final void Function(String id)? onReattach;

  final bool low;

  @override
  State<KitLens> createState() => _KitLensState();
}

class _KitLensState extends State<KitLens> with SingleTickerProviderStateMixin {
  /// Where the lens is, in tabs; it slides to the chosen one.
  late final AnimationController _lens = AnimationController.unbounded(
    vsync: this,
  );
  final FocusNode _barFocus = FocusNode(debugLabel: 'kit.bar');

  /// The chosen tab: null until the first status says where to start.
  String? _id;

  /// The tab each group was left on.
  final Map<KitGroup, String> _left = {};
  String? _hovered;
  Offset _dragAt = Offset.zero;
  _Scenery? _scenery;

  @override
  void dispose() {
    _scenery?.dispose();
    _lens.dispose();
    _barFocus.dispose();
    super.dispose();
  }

  void _select(List<KitSection> all, String id, {bool slide = true}) {
    final section = all.firstWhere((s) => s.id == id);
    final before = _find(all, _id);
    final tabs = all.where((s) => s.group == section.group).toList();
    final to = tabs.indexOf(section).toDouble();
    setState(() {
      _id = id;
      _left[section.group] = id;
    });
    if (slide && before?.group == section.group && cosmicMotion(context)) {
      _lens.animateTo(
        to,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    } else {
      _lens.value = to;
    }
  }

  static KitSection? _find(List<KitSection> all, String? id) {
    for (final s in all) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// A tab tapped: chosen; opened when it already was, or when there is no
  /// sheet to open it from.
  void _tapTab(List<KitSection> all, KitSection s, {required bool low}) {
    _barFocus.requestFocus();
    final again = _id == s.id;
    if (!again) _select(all, s.id);
    if (s.id == kitAddId ? low : (low || again)) _open(s);
  }

  /// In a low panel «Aggiungi» has no sheet to list the services in: a menu.
  Future<void> _open(KitSection s) async {
    if (s.id != kitAddId) return widget.onOpen(s.id);
    final box = context.findRenderObject()! as RenderBox;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final corner = box.localToGlobal(
      box.size.center(Offset.zero),
      ancestor: overlay,
    );
    final id = await showMenu<String>(
      context: context,
      position: RelativeRect.fromSize(corner & Size.zero, overlay.size),
      items: [
        for (final id in s.lines)
          PopupMenuItem(
            value: id,
            child: Row(
              children: [
                _Sign(id, size: 16),
                const SizedBox(width: 10),
                Text(context.l10n.kitPanel(id)),
              ],
            ),
          ),
      ],
    );
    if (id != null && mounted) widget.onOpen(id);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final status = widget.status;
    final all = kitSections(status ?? const KitStatus(), t);
    // The chosen tab can go (a service turned off): its group's first then.
    var chosen = _find(all, _id);
    if (chosen == null) {
      final gone = _id != null;
      chosen = gone
          ? all.firstWhere(
              (s) => s.group == KitGroup.services,
              orElse: () => all.first,
            )
          : _find(all, status == null ? 'plan' : kitFirstSection(all))!;
      if (status != null) _id = chosen.id;
    }
    final section = chosen;
    final tabs = all.where((s) => s.group == section.group).toList();
    // Tabs come and go with the services: the lens stays on its own.
    if (!_lens.isAnimating) _lens.value = tabs.indexOf(section).toDouble();

    return LayoutBuilder(
      builder: (context, box) {
        final width = math.min(
          box.maxWidth - 2 * KitMetrics.pad,
          KitMetrics.maxWidth,
        );
        final m = KitMetrics(width, MediaQuery.textScalerOf(context));
        final room = box.hasBoundedHeight ? box.maxHeight : double.infinity;
        final low = widget.low || room < m.least;
        final height = room.isFinite && !widget.low
            ? math.max(room, m.low)
            : low
            ? m.low
            : m.full;
        final size = Size(box.maxWidth, height);
        final left = (box.maxWidth - width) / 2;
        // A very tall panel keeps the Kit together, at its centre.
        final sheet = low
            ? 0.0
            : math.min(height - m.low - KitMetrics.gap, m.fullSheet * 2);
        final used = low ? m.low : m.low + KitMetrics.gap + sheet;
        final top = (height - used) / 2 + KitMetrics.pad;
        final barWidth = math.min(width, tabs.length * KitMetrics.maxTab + 12);
        final bar = Rect.fromLTWH(
          (box.maxWidth - barWidth) / 2,
          top + m.groups + KitMetrics.gap,
          barWidth,
          m.bar,
        );
        final sheetRect = Rect.fromLTWH(
          left,
          bar.bottom + KitMetrics.gap,
          width,
          sheet,
        );
        final ratio = MediaQuery.devicePixelRatioOf(context);
        var scenery = _scenery;
        if (scenery == null || !scenery.fits(size, bar, ratio)) {
          scenery?.dispose();
          scenery = _scenery = _Scenery(size, bar, ratio);
        }
        final cell = (bar.width - 12) / tabs.length;

        final stage = ClipRRect(
          borderRadius: BorderRadius.circular(9),
          child: SizedBox.fromSize(
            size: size,
            child: Stack(
              children: [
                Positioned.fill(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: _StagePainter(scenery, low ? null : sheetRect),
                    ),
                  ),
                ),
                if (status != null || !widget.reading)
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: _LensPainter(
                          _lens,
                          scenery,
                          cell,
                          status == null ? KitMood.todo : section.mood,
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  left: left,
                  top: top,
                  width: width,
                  height: m.groups,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: low ? 34 : 0),
                    child: Center(child: _groups(t, all, section, m)),
                  ),
                ),
                if (low)
                  Positioned(
                    right: left,
                    top: top,
                    height: m.groups,
                    child: Center(child: _lowAction(t, all, section)),
                  ),
                Positioned.fromRect(
                  rect: Rect.fromLTRB(
                    bar.left + 6,
                    bar.top,
                    bar.right - 6,
                    bar.bottom,
                  ),
                  child: _bar(t, all, tabs, section, m, cell, low),
                ),
                if (!low)
                  Positioned.fromRect(
                    rect: sheetRect,
                    child: _sheet(t, all, section, m, sheet),
                  ),
              ],
            ),
          ),
        );
        // Less than the bar needs: it scrolls rather than overflow.
        return room < height ? SingleChildScrollView(child: stage) : stage;
      },
    );
  }

  /// What the sheet's buttons would do, in a panel too low for the sheet:
  /// «Riapplica» while the brand waits for it, else «Stacca».
  Widget _lowAction(AppLocalizations t, List<KitSection> all, KitSection s) {
    final stale = all.any((s) => s.stale);
    final reapply = widget.applying ? null : widget.onReapply;
    if (stale) {
      return IconButton(
        key: ValueKey(widget.applying ? 'kit-stale-applying' : 'kit-stale'),
        tooltip:
            '${t.kitStaleIdentity} · '
            '${widget.applying ? t.kitApplying : t.kitReapply}',
        onPressed: reapply,
        icon: const Icon(AppIcons.refresh, size: 15),
        color: HudTheme.amber,
        disabledColor: HudTheme.amber.withValues(alpha: 0.5),
        constraints: const BoxConstraints.tightFor(width: 30, height: 30),
        padding: EdgeInsets.zero,
        style: IconButton.styleFrom(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      );
    }
    final detach = widget.onDetach;
    if (detach == null ||
        widget.status == null ||
        s.id == kitAddId ||
        widget.detached.contains(s.id)) {
      return const SizedBox.shrink();
    }
    return IconButton(
      key: const ValueKey('kit.detach'),
      tooltip: '${t.kitDetach}: ${s.name(t)}',
      onPressed: () => detach(s.id),
      icon: const Icon(Icons.open_in_new, size: 15),
      color: Colors.white70,
      constraints: const BoxConstraints.tightFor(width: 30, height: 30),
      padding: EdgeInsets.zero,
      style: IconButton.styleFrom(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );
  }

  Widget _groups(
    AppLocalizations t,
    List<KitSection> all,
    KitSection chosen,
    KitMetrics m,
  ) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: KitGlass(
        radius: m.groups * .32,
        depth: 3,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final group in KitGroup.values)
              _segment(t, all, group, chosen, m),
          ],
        ),
      ),
    );
  }

  Widget _segment(
    AppLocalizations t,
    List<KitSection> all,
    KitGroup group,
    KitSection chosen,
    KitMetrics m,
  ) {
    final mine = all.where((s) => s.group == group && s.id != kitAddId);
    final on = chosen.group == group;
    final warn = mine.any((s) => s.mood == KitMood.warn);
    final there = mine
        .where((s) => s.mood == KitMood.going || s.mood == KitMood.done)
        .length;
    final count = widget.status == null
        ? null
        : group == KitGroup.services
        ? '$there'
        : '$there/${mine.length}';
    final radius = BorderRadius.circular(m.groups * .32);
    return Semantics(
      selected: on,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: ValueKey('kit.group.${group.name}'),
          borderRadius: radius,
          onTap: () => _select(
            all,
            _find(all, _left[group])?.id ??
                all.firstWhere((s) => s.group == group).id,
            slide: false,
          ),
          child: Container(
            height: m.groups,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              borderRadius: radius,
              color: on ? Colors.white.withValues(alpha: 0.17) : null,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  t.kitGroup(group.name),
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: on ? 1 : 0.78),
                    fontSize: 12,
                    fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
                if (count != null) ...[
                  const SizedBox(width: 6),
                  Text(
                    count,
                    style: TextStyle(
                      color: warn
                          ? KitTone.warn
                          : Colors.white.withValues(alpha: 0.6),
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _bar(
    AppLocalizations t,
    List<KitSection> all,
    List<KitSection> tabs,
    KitSection chosen,
    KitMetrics m,
    double cell,
    bool low,
  ) {
    return Focus(
      focusNode: _barFocus,
      onFocusChange: (_) => setState(() {}),
      onKeyEvent: (_, event) {
        if (event is KeyUpEvent) return KeyEventResult.ignored;
        final step = switch (event.logicalKey) {
          LogicalKeyboardKey.arrowRight => 1,
          LogicalKeyboardKey.arrowLeft => -1,
          _ => 0,
        };
        // The tab chosen now: two arrows can land in the same frame.
        final now = _find(tabs, _id) ?? chosen;
        if (step != 0) {
          final i = (tabs.indexOf(now) + step) % tabs.length;
          _select(all, tabs[i].id);
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.space) {
          if (low || now.id != kitAddId) _open(now);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Row(
        children: [
          for (final s in tabs)
            SizedBox(
              width: cell,
              child: _tab(t, all, s, s.id == chosen.id, low, cell),
            ),
        ],
      ),
    );
  }

  /// A tab narrower than this writes the short name of a section.
  static const double _wholeName = 92;

  Widget _tab(
    AppLocalizations t,
    List<KitSection> all,
    KitSection s,
    bool on,
    bool low,
    double cell,
  ) {
    final known = widget.status != null;
    final out = widget.detached.contains(s.id);
    final name = s.name(t);
    final written = cell < _wholeName ? kitShortName(s.id) ?? name : name;
    final state = [
      if (known && s.state.isNotEmpty) s.state,
      if (out) t.kitDetachedShort,
    ].join(' · ');
    final face = Padding(
      // A long name keeps clear of the lens's edge.
      padding: EdgeInsets.symmetric(
        horizontal: kitProduct(s.id) == null ? 3 : cell * .09,
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            width: 44,
            height: 26,
            child: Stack(
              alignment: Alignment.center,
              children: [
                AnimatedScale(
                  scale: on ? 1.2 : 1,
                  duration: cosmicMotion(context)
                      ? const Duration(milliseconds: 200)
                      : Duration.zero,
                  child: _Sign(s.id, size: 19),
                ),
                if (known && s.id != kitAddId)
                  Positioned(right: 0, top: 0, child: _Mark(s.mood, out: out)),
              ],
            ),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              written,
              maxLines: 1,
              style: TextStyle(
                color: Colors.white.withValues(alpha: on ? 1 : 0.86),
                fontSize: 11.5,
                fontWeight: on ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
    final tab = Semantics(
      button: true,
      selected: on,
      label: state.isEmpty ? name : t.kitTabOf(name, state),
      onTap: () => _tapTab(all, s, low: low),
      excludeSemantics: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = s.id),
        onExit: (_) => setState(() {
          if (_hovered == s.id) _hovered = null;
        }),
        child: GestureDetector(
          key: ValueKey('kit.section.${s.id}'),
          behavior: HitTestBehavior.opaque,
          onTap: () => _tapTab(all, s, low: low),
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 7, horizontal: 2),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(13),
              color: !on && _hovered == s.id
                  ? Colors.white.withValues(alpha: 0.1)
                  : null,
              border: on && _barFocus.hasPrimaryFocus && _keyboard
                  ? Border.all(color: Colors.white, width: 2)
                  : null,
            ),
            child: OverflowBox(maxHeight: double.infinity, child: face),
          ),
        ),
      ),
    );
    final detach = widget.onDetach;
    if (detach == null || s.id == kitAddId || out) return tab;
    return Draggable<String>(
      data: 'kit:${s.id}',
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: _DragFace(id: s.id, name: name),
      childWhenDragging: Opacity(opacity: 0.35, child: tab),
      onDragUpdate: (d) => _dragAt = d.globalPosition,
      onDragEnd: (_) {
        final box = context.findRenderObject() as RenderBox?;
        if (box == null || !box.attached) return;
        // Let go over the Kit: it goes back where it was.
        final kit = box.localToGlobal(Offset.zero) & box.size;
        if (!kit.contains(_dragAt)) detach(s.id, at: _dragAt);
      },
      child: tab,
    );
  }

  /// The keyboard is what is being used: the ring shows only then.
  bool get _keyboard =>
      FocusManager.instance.highlightMode == FocusHighlightMode.traditional &&
      _hovered == null;

  Widget _sheet(
    AppLocalizations t,
    List<KitSection> all,
    KitSection s,
    KitMetrics m,
    double height,
  ) {
    final status = widget.status;
    final out = widget.detached.contains(s.id);
    // A brand to apply again stays so with its panel open.
    final applies = s.stale && (widget.onReapply != null || widget.applying);
    final button = _button(t, s);
    final title = SizedBox(
      height: m.title,
      child: Row(
        children: [
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: s.name(t),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (status != null && s.state.isNotEmpty)
                    TextSpan(
                      text: '   ${s.state}',
                      style: TextStyle(
                        color: switch (s.mood) {
                          KitMood.warn => const Color(0xFFFFC766),
                          _ => Colors.white.withValues(alpha: 0.75),
                        },
                        fontSize: 12,
                      ),
                    ),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (out && widget.windows.contains(s.id))
            _icon(
              'kit.front',
              AppIcons.panelFloat,
              t.kitFront,
              () => widget.onOpen(s.id),
            ),
          // Its button applies the brand again: this one opens it.
          if (applies && !out)
            _icon(
              'kit.open',
              AppIcons.externalLink,
              t.kitVerb('open'),
              () => widget.onOpen(s.id),
            ),
          if (!out &&
              s.id != kitAddId &&
              status != null &&
              widget.onDetach != null)
            Tooltip(
              message: t.kitDetachHint,
              child: TextButton.icon(
                key: const ValueKey('kit.detach'),
                onPressed: () => widget.onDetach!(s.id),
                icon: const Icon(AppIcons.panelFloat, size: 15),
                label: Text(
                  t.kitDetach,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white.withValues(alpha: 0.88),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  minimumSize: const Size(0, 30),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ),
        ],
      ),
    );
    final body = _body(t, s, m, height);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 12, 14, 12),
      child: m.narrow
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                title,
                const SizedBox(height: 2),
                Expanded(child: ClipRect(child: body)),
                if (button != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: SizedBox(height: m.button, child: button),
                    ),
                  ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                title,
                const SizedBox(height: 2),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: ClipRect(
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: body,
                          ),
                        ),
                      ),
                      if (button != null) ...[
                        const SizedBox(width: 14),
                        SizedBox(height: m.button, child: button),
                      ],
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  Widget _icon(String key, IconData icon, String label, VoidCallback onTap) =>
      IconButton(
        key: ValueKey(key),
        icon: Icon(icon, size: 16),
        tooltip: label,
        color: Colors.white.withValues(alpha: 0.85),
        onPressed: onTap,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
        style: IconButton.styleFrom(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      );

  /// What the section holds, or what it is for while it is empty.
  Widget _body(AppLocalizations t, KitSection s, KitMetrics m, double height) {
    final text = TextStyle(
      color: Colors.white.withValues(alpha: 0.88),
      fontSize: 12,
      height: 1.5,
    );
    final lines = m.linesIn(height);
    Widget say(String what, {Key? key}) => Text(
      what,
      key: key,
      maxLines: lines,
      overflow: TextOverflow.ellipsis,
      style: text,
    );
    final status = widget.status;
    if (status == null) {
      return widget.reading
          ? say(t.kitReading, key: const ValueKey('kit-skeleton'))
          : say(t.kitUnavailable, key: const ValueKey('kit-error'));
    }
    if (widget.detached.contains(s.id)) {
      return say(
        widget.windows.contains(s.id) ? t.kitInWindow : t.kitInTile,
        key: const ValueKey('kit-detached'),
      );
    }
    if (s.id == kitAddId) {
      return SingleChildScrollView(
        child: Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [for (final id in s.lines) _service(t, id)],
        ),
      );
    }
    if (s.mood == KitMood.todo && s.lines.isEmpty) {
      return say(
        t.kitWhat(s.id),
        key: s.id == 'identity' ? const ValueKey('kit-empty') : null,
      );
    }
    if (s.id == 'identity') {
      final identity = status.identity;
      if (identity == null) {
        return say(t.kitBrokenHint, key: const ValueKey('kit-corrupt'));
      }
      if (s.stale) return say(t.kitStaleHint);
      return KitBrandPreview(
        projectPath: widget.projectPath,
        identity: identity,
      );
    }
    if (s.id == 'description' || s.id == 'database') {
      return say(s.lines.first);
    }
    final checks = s.checks;
    final engine = s.id == 'engine' ? status.engine : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, line) in s.lines.take(lines).indexed)
          Row(
            children: [
              if (checks != null) ...[
                Icon(
                  checks[i] ? AppIcons.check : AppIcons.circle,
                  size: 13,
                  color: checks[i]
                      ? const Color(0xFF7FF0AE)
                      : Colors.white.withValues(alpha: 0.6),
                ),
                const SizedBox(width: 8),
              ],
              if (s.id == 'sources' && i == 0 && status.notebook != null) ...[
                const _Sign('sources', size: 14),
                const SizedBox(width: 8),
              ],
              if (engine != null && i == 0)
                if (cloudServiceLogo(engine.provider) case final logo?) ...[
                  ServiceMark(logos: [logo], size: 14),
                  const SizedBox(width: 8),
                ],
              Flexible(
                child: Text(
                  line,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: s.id == 'env' || (s.id == 'settings' && i == 0)
                      ? text.copyWith(fontFamily: 'monospace')
                      : text,
                ),
              ),
            ],
          ),
      ],
    );
  }

  /// A service the project does not use yet.
  Widget _service(AppLocalizations t, String id) => Tooltip(
    message: t.kitWhat(id),
    child: KitGlass(
      radius: 10,
      depth: 3,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: ValueKey('kit.add.$id'),
          borderRadius: BorderRadius.circular(10),
          onTap: () => widget.onOpen(id),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _Sign(id, size: 14),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    t.kitPanel(id),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  /// The one button of the sheet, always in the same place.
  Widget? _button(AppLocalizations t, KitSection s) {
    if (s.id == kitAddId || (widget.reading && widget.status == null)) {
      return null;
    }
    final out = widget.detached.contains(s.id);
    final reattach = widget.onReattach;
    final reapply = s.stale && widget.onReapply != null;
    final busy = s.stale && widget.applying;
    final String label;
    final VoidCallback? action;
    if (busy) {
      label = t.kitApplying;
      action = null;
    } else if (reapply) {
      label = s.verb;
      action = widget.onReapply;
    } else if (out && reattach != null) {
      label = t.kitReattach;
      action = () => reattach(s.id);
    } else {
      label = s.stale || widget.status == null ? t.kitVerb('open') : s.verb;
      action = () => widget.onOpen(s.id);
    }
    return KitGlass(
      tone: KitTone.action,
      lit: action != null,
      solid: action != null,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: ValueKey(
            busy
                ? 'kit-stale-applying'
                : reapply
                ? 'kit-stale'
                : 'kit.primary',
          ),
          borderRadius: BorderRadius.circular(13),
          onTap: action,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (action != null) ...[
                  const SizedBox(width: 8),
                  const Icon(
                    AppIcons.chevronRight,
                    size: 15,
                    color: Colors.white,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The sign of a tab: our icon, or the official one of the product it is
/// ([kitProduct]), on the white tile Google's icons are made for.
class _Sign extends StatelessWidget {
  const _Sign(this.id, {required this.size});

  final String id;
  final double size;

  @override
  Widget build(BuildContext context) => switch (kitProduct(id)) {
    final product? => GoogleArt.product(product, size: size + 2),
    null => Icon(kitIcon(id), size: size, color: Colors.white),
  };
}

/// The mark on a tab: what is missing, going on, done or wrong; or that the
/// section is out of the Kit.
class _Mark extends StatelessWidget {
  const _Mark(this.mood, {required this.out});

  final KitMood mood;
  final bool out;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = out
        ? (AppIcons.panelFloat, const Color(0xFF8FD8FF))
        : switch (mood) {
            KitMood.todo => (AppIcons.add, Colors.white),
            KitMood.going => (AppIcons.officeWorking, const Color(0xFFC9B5FF)),
            KitMood.done => (AppIcons.check, const Color(0xFF7FF0AE)),
            KitMood.warn => (AppIcons.warning, const Color(0xFFFFC766)),
          };
    return Container(
      width: 15,
      height: 15,
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        color: Color(0xD9120A32),
        shape: BoxShape.circle,
      ),
      child: Icon(icon, size: 10, color: color),
    );
  }
}

/// What follows the pointer while a tab is dragged out.
class _DragFace extends StatelessWidget {
  const _DragFace({required this.id, required this.name});

  final String id;
  final String name;

  @override
  Widget build(BuildContext context) => FractionalTranslation(
    translation: const Offset(-0.5, -0.5),
    child: KitGlass(
      bright: true,
      radius: 14,
      child: Material(
        type: MaterialType.transparency,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            color: const Color(0xCC241D57),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _Sign(id, size: 18),
              const SizedBox(width: 8),
              Text(
                name,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// The two pictures the glass bends, drawn once for a size: the night, for
/// the bar and the sheet; the night with the bar, for the lens over it.
class _Scenery {
  _Scenery(this.size, this.bar, this.ratio) {
    night = _draw((c) => paintKitBackdrop(c, size));
    withBar = _draw((c) {
      paintNight(c);
      paintBar(c);
    });
  }

  final Size size;
  final Rect bar;
  final double ratio;
  late final ui.Image night;
  late final ui.Image withBar;

  bool fits(Size size, Rect bar, double ratio) =>
      this.size == size && this.bar == bar && this.ratio == ratio;

  ui.Image _draw(void Function(Canvas) paint) {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(ratio);
    paint(canvas);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(
      math.max(1, (size.width * ratio).ceil()),
      math.max(1, (size.height * ratio).ceil()),
    );
    picture.dispose();
    return image;
  }

  /// The pictures are rounded up to whole pixels: drawn as large as that.
  Size get drawn => Size(night.width / ratio, night.height / ratio);

  void paintNight(Canvas canvas) => canvas.drawImageRect(
    night,
    Rect.fromLTWH(0, 0, night.width.toDouble(), night.height.toDouble()),
    Offset.zero & drawn,
    Paint()..filterQuality = FilterQuality.low,
  );

  void paintBar(Canvas canvas) => paintGlass(
    canvas,
    bar,
    radius: 20,
    depth: 8,
    behind: night,
    behindSize: drawn,
  );

  void dispose() {
    night.dispose();
    withBar.dispose();
  }
}

class _StagePainter extends CustomPainter {
  const _StagePainter(this.scenery, this.sheet);

  final _Scenery scenery;
  final Rect? sheet;

  @override
  void paint(Canvas canvas, Size size) {
    scenery
      ..paintNight(canvas)
      ..paintBar(canvas);
    final sheet = this.sheet;
    if (sheet == null) return;
    paintGlass(
      canvas,
      sheet,
      radius: 14,
      depth: 6,
      behind: scenery.night,
      behindSize: scenery.drawn,
    );
    // Darker than the bar: there is text to read on it.
    canvas.drawRRect(
      RRect.fromRectAndRadius(sheet, const Radius.circular(14)),
      Paint()..color = const Color.fromRGBO(16, 9, 48, .34),
    );
  }

  @override
  bool shouldRepaint(_StagePainter old) =>
      !identical(old.scenery, scenery) || old.sheet != sheet;
}

class _LensPainter extends CustomPainter {
  _LensPainter(this.at, this.scenery, this.cell, this.mood)
    : super(repaint: at);

  final Animation<double> at;
  final _Scenery scenery;
  final double cell;
  final KitMood mood;

  @override
  void paint(Canvas canvas, Size size) {
    final bar = scenery.bar;
    paintGlass(
      canvas,
      Rect.fromLTWH(
        bar.left + 6 + at.value * cell - 1,
        bar.top - 3,
        cell + 2,
        bar.height + 6,
      ),
      radius: 18,
      depth: 9,
      bright: true,
      lit: mood != KitMood.todo,
      tone: switch (mood) {
        KitMood.todo => KitTone.todo,
        KitMood.going => KitTone.going,
        KitMood.done => KitTone.done,
        KitMood.warn => KitTone.warn,
      },
      behind: scenery.withBar,
      behindSize: scenery.drawn,
    );
  }

  @override
  bool shouldRepaint(_LensPainter old) =>
      !identical(old.scenery, scenery) ||
      old.cell != cell ||
      old.mood != mood ||
      old.at != at;
}
