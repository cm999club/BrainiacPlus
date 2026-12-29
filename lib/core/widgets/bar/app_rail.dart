import 'dart:math' as math;

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../features/companion/companion_host.dart' show callCore;
import '../../../features/companion/core_providers.dart'
    show coreOutsideProvider;
import '../../../features/dashboard/controllers/gpu_metrics_provider.dart';
import '../../../features/dashboard/controllers/machine_history_provider.dart';
import '../../../features/dashboard/controllers/system_metrics_provider.dart';
import '../../../features/dashboard/machine/machine_part.dart';
import '../../../features/dashboard/widgets/hud/hud_theme.dart';
import '../../../features/dashboard/widgets/machine/machine_preview.dart';
import '../../../routes/app_routes.dart';
import '../../navigation/navigation_service.dart';
import '../../theme/app_icons.dart';
import '../../theme/brand.dart';
import '../../window/window_chrome.dart';
import '../../window/window_drag_area.dart';
import '../cosmic/cosmic_backdrop.dart' show cosmicMotion;
import '../glass/glass_paint.dart';
import 'bar_agents.dart';
import 'bar_glass.dart';
import 'bar_metrics.dart';
import 'bar_places.dart';
import 'core_panel.dart';

/// The colours of the bar that the design system has no name for.
abstract final class BarInk {
  static const Color lilac = Color(0xFFC9B5FF);
  static const Color peach = Color(0xFFFFC79A);
  static const Color orange = Color(0xFFFF7A1A);
  static const Color coral = Color(0xFFF2604F);
  static final Color quiet = Colors.white.withValues(alpha: 0.86);
  static final Color dim = Colors.white.withValues(alpha: 0.72);
}

/// The Binario: where you go. Plancia, Progetti, the Core, Chat, Agenti, and
/// at its foot how the machine is doing. The same on every page of the
/// computer; a Mac's lights sit at its top.
class AppRail extends ConsumerWidget {
  /// The page it stands beside; its place is lit.
  final ModalRoute<dynamic>? page;

  const AppRail({super.key, this.page});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Heard, not watched: it keeps the last minutes of the machine from the
    // start of the app, so a detail page opens with a trace and not with a
    // blank.
    ref.listen(machineHistoryProvider, (_, _) {});
    final agents = ref.watch(barAgentsProvider);
    final question = ref.watch(barQuestionProvider);
    final coreOutside = ref.watch(coreOutsideProvider);
    final short = MediaQuery.sizeOf(context).height < BarMetrics.shortWindow;
    final chrome = WindowChrome.instance;
    final t = context.l10n;

    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: t.barRail,
      child: MediaQuery.withClampedTextScaling(
        // The column is as tall as the window: the words grow this much, and
        // each one is also a tooltip.
        maxScaleFactor: 1.15,
        child: WindowDragArea(
          chrome: chrome,
          child: BarGlass(
            radius: BarMetrics.railRadius,
            depth: 7,
            child: SizedBox.expand(
              child: ValueListenableBuilder<ShellHandle?>(
                valueListenable: NavigationService().shellOnTop,
                builder: (context, shell, _) => ValueListenableBuilder(
                  valueListenable: shell?.view ?? _nowhere,
                  builder: (context, view, _) => _column(
                    context,
                    here: _placeOf(shell, view),
                    agents: agents,
                    question: question,
                    short: short,
                    lights: chrome,
                    t: t,
                    coreOutside: coreOutside,
                    read: ref.read,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static final _nowhere = ValueNotifier<ShellView>((tab: -1, chat: false));

  /// Which of its places the page is, by the name of its route.
  String? _placeOf(ShellHandle? shell, ShellView view) {
    final page = this.page;
    if (page == null || (shell != null && page == shell.route())) {
      if (view.tab != NavigationService.tabDashboard) return null;
      return view.chat ? AppRoutes.aiChat : AppRoutes.dashboard;
    }
    final name = page.settings.name;
    return name == BarPlaces.projectRoute ? AppRoutes.projects : name;
  }

  Widget _column(
    BuildContext context, {
    required String? here,
    required BarAgents agents,
    required BarQuestion? question,
    required bool short,
    required WindowChrome lights,
    required AppLocalizations t,
    required bool coreOutside,
    required T Function<T>(ProviderListenable<T>) read,
  }) {
    final h = short ? 54.0 : 60.0;
    final gap = SizedBox(height: short ? 2 : 6);
    final open = ModalRoute.of(context)?.settings.name == corePanelRoute;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: short ? 8 : 12),
      child: Column(
        children: [
          ValueListenableBuilder<WindowChromeState>(
            valueListenable: lights.state,
            builder: (context, window, _) => SizedBox(
              height: window.custom && lights.nativeControls
                  ? BarMetrics.lightsRoom
                  : (short ? 0 : 2),
            ),
          ),
          _RailItem(
            icon: AppIcons.layoutGrid,
            label: t.barBoard,
            here: here == AppRoutes.dashboard,
            height: h,
            onTap: () => BarPlaces.board(context),
          ),
          gap,
          _RailItem(
            icon: AppIcons.folder,
            label: t.barProjects,
            here: here == AppRoutes.projects,
            height: h,
            onTap: () {
              // On the list itself there is nowhere to go; from a project,
              // back to the list.
              if (page?.settings.name != AppRoutes.projects ||
                  ModalRoute.of(context) != page) {
                BarPlaces.projects(context);
              }
            },
          ),
          // The Core on the desktop is the only one (the user's rule of
          // 2026-12-29): here there is only the way to call it.
          if (coreOutside) ...[
            gap,
            _RailItem(
              icon: AppIcons.brain,
              label: t.barCoreName,
              spoken: question != null ? t.barCoreQuestion : t.coreCall,
              here: false,
              height: h,
              onTap: () => callCore(read),
            ),
            gap,
          ] else ...[
            SizedBox(height: short ? 4 : 12),
            CoreBall(
              size: short ? 80 : 88,
              working: agents.working > 0,
              asking: question != null || agents.waiting > 0,
              onTap: () => open
                  ? BarPlaces.leavePanel(context)
                  : showCorePanel(context, page: page),
            ),
            SizedBox(height: short ? 4 : 12),
          ],
          _RailItem(
            icon: AppIcons.chat,
            label: t.barChat,
            here: here == AppRoutes.aiChat,
            height: h,
            onTap: () => BarPlaces.chat(context),
          ),
          gap,
          _RailItem(
            icon: AppIcons.agents,
            label: t.barAgents,
            spoken: agents.waiting > 0
                ? t.barAgentsWaiting(agents.waiting)
                : agents.working > 0
                ? t.tbAgentsBusy(agents.working)
                : t.tbNoAgents,
            here: false,
            height: h,
            badge: agents.waiting > 0 ? agents.waiting : agents.working,
            badgeTone: agents.waiting > 0 ? BarInk.coral : HudTheme.violet,
            onTap: () => BarPlaces.agents(context),
          ),
          const Spacer(),
          for (final part in MachinePart.values)
            _Meter(
              part: part,
              height: short ? 30 : 36,
              here: here == _routeOf(part),
            ),
        ],
      ),
    );
  }
}

String _routeOf(MachinePart part) => switch (part) {
  MachinePart.cpu => AppRoutes.cpuDetail,
  MachinePart.memory => AppRoutes.ramDetail,
  MachinePart.gpu => AppRoutes.gpuDetail,
  MachinePart.disk => AppRoutes.diskDetail,
};

/// A press area of the Binario: hover, focus and the keyboard, one node with
/// one name.
class _RailTap extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final double radius;
  final Widget child;

  const _RailTap({
    required this.label,
    required this.onTap,
    required this.child,
    this.selected = false,
    this.radius = BarMetrics.cardRadius,
  });

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    selected: selected,
    label: label,
    onTap: onTap,
    excludeSemantics: true,
    child: Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(radius),
        hoverColor: Colors.white.withValues(alpha: 0.10),
        focusColor: Colors.white.withValues(alpha: 0.22),
        child: child,
      ),
    ),
  );
}

class _RailItem extends StatelessWidget {
  final IconData icon;
  final String label;

  /// What a screen reader and the pointer hear beyond [label].
  final String? spoken;
  final bool here;
  final double height;
  final int badge;
  final Color badgeTone;
  final VoidCallback onTap;

  const _RailItem({
    required this.icon,
    required this.label,
    required this.here,
    required this.height,
    required this.onTap,
    this.spoken,
    this.badge = 0,
    this.badgeTone = BarInk.coral,
  });

  @override
  Widget build(BuildContext context) {
    final ink = here ? Colors.white : BarInk.quiet;
    final face = SizedBox(
      width: 80,
      height: height,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 22, color: ink),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: ink,
                  fontSize: 12.5,
                  height: 1.2,
                  fontWeight: here ? FontWeight.w700 : FontWeight.w600,
                ),
              ),
            ],
          ),
          if (badge > 0)
            Positioned(
              top: 3,
              right: 12,
              child: _Badge(count: badge, tone: badgeTone),
            ),
        ],
      ),
    );
    final spoken = this.spoken;
    final tap = _RailTap(
      label: spoken == null ? label : '$label. $spoken',
      selected: here,
      onTap: onTap,
      child: here
          ? BarGlass(
              radius: BarMetrics.cardRadius,
              depth: 6,
              tone: KitTone.going,
              lit: true,
              night: .2,
              child: face,
            )
          : face,
    );
    return spoken == null ? tap : Tooltip(message: spoken, child: tap);
  }
}

class _Badge extends StatelessWidget {
  final int count;
  final Color tone;

  const _Badge({required this.count, required this.tone});

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minWidth: 18),
    height: 18,
    padding: const EdgeInsets.symmetric(horizontal: 5),
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: Color.lerp(tone, Colors.black, .22),
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: Colors.white.withValues(alpha: 0.5), width: .8),
    ),
    child: Text(
      count > 9 ? '9+' : '$count',
      style: const TextStyle(
        color: Colors.white,
        fontSize: 11,
        height: 1,
        fontWeight: FontWeight.w800,
      ),
    ),
  );
}

/// One measure of the machine: its number, its level, its page behind a
/// click and the last minutes under the pointer.
class _Meter extends ConsumerWidget {
  final MachinePart part;
  final double height;
  final bool here;

  const _Meter({required this.part, required this.height, required this.here});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (name, calm) = switch (part) {
      MachinePart.cpu => ('CPU', const Color(0xFF9FB0FF)),
      MachinePart.memory => ('RAM', BarInk.lilac),
      MachinePart.gpu => ('GPU', BarInk.orange),
      MachinePart.disk => ('SSD', const Color(0xFF7FE3C4)),
    };
    // The kernel may not say how busy the graphics card is: then it is «—»,
    // never an invented zero.
    final double? value = part == MachinePart.gpu
        ? ref
              .watch(gpuMetricsProvider.select((g) => g?.busyPercent))
              ?.toDouble()
        : ref.watch(
            systemMetricsProvider.select(
              (m) => !m.hasReading
                  ? null
                  : switch (part) {
                      MachinePart.cpu => m.cpuUsage,
                      MachinePart.memory => m.memoryUsage,
                      _ => m.diskUsage,
                    },
            ),
          );
    final tone = value == null
        ? Colors.transparent
        : value >= 90
        ? HudTheme.danger
        : value >= 75
        ? HudTheme.amber
        : calm;
    const digits = TextStyle(
      color: Colors.white,
      fontSize: 12,
      height: 1.2,
      fontWeight: FontWeight.w700,
      fontFeatures: [FontFeature.tabularFigures()],
    );
    final route = _routeOf(part);
    return MachineHoverPreview(
      part: part,
      beside: true,
      child: _RailTap(
        label: value == null
            ? '$name: —'
            : context.l10n.barMeter(name, value.round()),
        selected: here,
        radius: BarMetrics.rowRadius,
        onTap: () {
          if (!here) BarPlaces.push(context, route);
        },
        child: Container(
          width: 78,
          height: height,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: here
              ? BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(BarMetrics.rowRadius),
                )
              : null,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                children: [
                  Text(name, style: digits.copyWith(color: BarInk.quiet)),
                  const SizedBox(width: 5),
                  // «100%» with larger letters would touch the name.
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(
                        value == null ? '—' : '${value.round()}%',
                        style: value != null && value >= 75
                            ? digits.copyWith(color: tone)
                            : digits,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              _Level(value: (value ?? 0) / 100, tone: tone),
            ],
          ),
        ),
      ),
    );
  }
}

class _Level extends StatelessWidget {
  final double value;
  final Color tone;

  const _Level({required this.value, required this.tone});

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 3,
    width: double.infinity,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(2),
      ),
      child: FractionallySizedBox(
        alignment: Alignment.centerLeft,
        widthFactor: value.clamp(0.0, 1.0),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: tone,
            borderRadius: BorderRadius.circular(2),
            boxShadow: [BoxShadow(color: tone, blurRadius: 6)],
          ),
        ),
      ),
    ),
  );
}

/// The Core in the middle of the Binario: the brand's mark in a ball of
/// glass. Its light breathes orange while a question waits, an arc turns
/// around it while agents work, and nothing moves when nothing happens.
class CoreBall extends StatefulWidget {
  final double size;
  final bool working;
  final bool asking;
  final VoidCallback onTap;

  const CoreBall({
    super.key,
    required this.size,
    required this.working,
    required this.asking,
    required this.onTap,
  });

  @override
  State<CoreBall> createState() => _CoreBallState();
}

class _CoreBallState extends State<CoreBall>
    with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(CoreBall old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    final moves = widget.working && cosmicMotion(context);
    if (moves == _turn.isAnimating) return;
    moves ? _turn.repeat() : _turn.stop();
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final label = widget.asking ? t.barCoreQuestion : t.barCore;
    return Tooltip(
      message: label,
      child: _RailTap(
        label: label,
        radius: widget.size / 2,
        onTap: widget.onTap,
        child: RepaintBoundary(
          child: AnimatedBuilder(
            animation: _turn,
            builder: (context, child) => CustomPaint(
              painter: _CorePainter(
                turn: _turn.value,
                working: widget.working,
                asking: widget.asking,
              ),
              child: child,
            ),
            child: SizedBox.square(
              dimension: widget.size,
              child: Center(
                child: ExcludeSemantics(
                  child: BrandMark(size: widget.size * .62),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CorePainter extends CustomPainter {
  final double turn;
  final bool working;
  final bool asking;

  const _CorePainter({
    required this.turn,
    required this.working,
    required this.asking,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size;
    final centre = all.center;
    final r = size.width / 2;
    // The light around the ball: warm, stronger while something waits.
    canvas.drawCircle(
      centre,
      r - 2,
      Paint()
        ..color = BarInk.orange.withValues(alpha: asking ? .62 : .34)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, asking ? 12 : 9),
    );
    canvas.drawCircle(
      centre,
      r - 3,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0xFF3B1F86), Color(0xFF150C33)],
          radius: .56,
        ).createShader(all),
    );
    paintGlass(
      canvas,
      all.deflate(3),
      radius: r,
      depth: 6,
      tone: BarInk.orange,
      lit: asking,
    );
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..color = BarInk.peach.withValues(alpha: asking ? .95 : .55);
    canvas.drawCircle(centre, r - 3.5, ring);
    if (!working) return;
    canvas.drawArc(
      all.deflate(3.5),
      turn * 2 * math.pi - math.pi / 2,
      math.pi * .6,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 4
        ..color = const Color(0xFFE040FB),
    );
  }

  @override
  bool shouldRepaint(_CorePainter old) =>
      old.turn != turn || old.working != working || old.asking != asking;
}
