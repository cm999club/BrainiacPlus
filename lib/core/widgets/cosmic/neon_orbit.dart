import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../theme/app_icons.dart';
import 'cosmic_backdrop.dart';

/// Il cervello di vetro al centro, con tre pianeti di neon in orbita;
/// [child] prende il posto del cervello (il marchio, sul computer).
class NeonOrbit extends StatefulWidget {
  final Widget? child;
  final double size;

  const NeonOrbit({super.key, this.child, this.size = 230});

  @override
  State<NeonOrbit> createState() => _NeonOrbitState();
}

class _NeonOrbitState extends State<NeonOrbit>
    with SingleTickerProviderStateMixin {
  late final _spin = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 22),
  );

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final motion = cosmicMotion(context);
    if (motion && !_spin.isAnimating) _spin.repeat();
    if (!motion && _spin.isAnimating) _spin.stop();
    final size = widget.size;
    final core = size * 0.47;
    return SizedBox(
      width: size,
      height: size,
      child: AnimatedBuilder(
        animation: _spin,
        builder: (context, _) {
          final t = _spin.value;
          final pulse = 1 + 0.05 * math.sin(2 * math.pi * t * 5);
          return Stack(
            alignment: Alignment.center,
            children: [
              ExcludeSemantics(
                child: CustomPaint(
                  size: Size(size, size),
                  painter: _OrbitPainter(t),
                ),
              ),
              Transform.scale(
                scale: pulse,
                child: Container(
                  width: core,
                  height: core,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(core * 0.3),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Neon.violet.withValues(alpha: 0.6),
                        Neon.magenta.withValues(alpha: 0.35),
                      ],
                    ),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.35),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Neon.violet.withValues(alpha: 0.75),
                        blurRadius: 48,
                      ),
                    ],
                  ),
                  child:
                      widget.child ??
                      Icon(
                        AppIcons.brain,
                        size: core * 0.52,
                        color: Colors.white,
                        semanticLabel: 'Il cervello di BrainiacPlus',
                      ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _OrbitPainter extends CustomPainter {
  final double t;

  _OrbitPainter(this.t);

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2 - 6;
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = Neon.lilac.withValues(alpha: 0.35),
    );
    canvas.drawCircle(
      c,
      r - 34,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = Colors.white.withValues(alpha: 0.12),
    );
    const planets = [
      (Neon.orange, 6.0, 0.0),
      (Neon.blue, 4.5, 0.38),
      (Neon.magenta, 4.0, 0.7),
    ];
    for (final (color, radius, offset) in planets) {
      final a = 2 * math.pi * (t + offset) - math.pi / 2;
      final at = c + Offset(math.cos(a), math.sin(a)) * r;
      canvas
        ..drawCircle(
          at,
          radius * 2.4,
          Paint()
            ..color = color.withValues(alpha: 0.45)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
        )
        ..drawCircle(at, radius, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_OrbitPainter old) => old.t != t;
}
