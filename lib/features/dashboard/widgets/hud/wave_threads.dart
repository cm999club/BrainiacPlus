import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// The two horizontal threads that cross the Core's panel — il suono che
/// attraversa la stanza, dalla board del brand.
///
/// Honesty rule from the treatment: their amplitude comes ONLY from the real
/// microphone RMS. Closed ear → flat faint lines. La piattezza è l'onestà:
/// un filo che ondeggia da solo sarebbe un microfono che finge di sentire.
class WaveThreads extends StatefulWidget {
  /// Live loudness 0..1 — measured, never simulated.
  final double level;

  /// Freezes the phase drift (power save / reduced motion). A frozen flat
  /// line and a drifting flat line look identical anyway; this only matters
  /// while someone is speaking.
  final bool frozen;

  const WaveThreads({super.key, required this.level, this.frozen = false});

  @override
  State<WaveThreads> createState() => _WaveThreadsState();
}

class _WaveThreadsState extends State<WaveThreads>
    with SingleTickerProviderStateMixin {
  late final AnimationController _clock;

  @override
  void initState() {
    super.initState();
    _clock = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 7),
    );
  }

  @override
  void didUpdateWidget(WaveThreads old) {
    super.didUpdateWidget(old);
    if (old.frozen != widget.frozen) _applyMotion();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _applyMotion();
  }

  void _applyMotion() {
    if (widget.frozen || MediaQuery.disableAnimationsOf(context)) {
      _clock.stop();
      _clock.value = 0.25;
    } else if (!_clock.isAnimating) {
      _clock.repeat();
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _clock,
        builder: (context, _) => CustomPaint(
          painter: _ThreadsPainter(t: _clock.value, level: widget.level),
          size: Size.infinite,
        ),
      ),
    );
  }
}

class _ThreadsPainter extends CustomPainter {
  final double t;
  final double level;

  _ThreadsPainter({required this.t, required this.level});

  static const _coral = Color(0xFFF4634E);
  static const _indigo = Color(0xFF6366F1);

  void _thread(
    Canvas canvas,
    Size size, {
    required double amp,
    required double wavelength,
    required double phase,
    required Color color,
    required double alpha,
  }) {
    final midY = size.height / 2;
    final path = Path()..moveTo(0, midY);
    for (double x = 0; x <= size.width; x += 4) {
      final y = midY + amp * math.sin((x / wavelength + phase) * 2 * math.pi);
      path.lineTo(x, y);
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.25
        ..strokeCap = StrokeCap.round
        ..color = color.withValues(alpha: alpha),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final voice = level.clamp(0.0, 1.0);
    // Ampiezza SOLO dalla voce: zero → linee piatte, e va bene così.
    _thread(
      canvas,
      size,
      amp: 26 * voice,
      wavelength: 150,
      phase: t,
      color: _coral,
      alpha: 0.35 + 0.35 * voice,
    );
    _thread(
      canvas,
      size,
      amp: 15 * voice,
      wavelength: 95,
      phase: -t + 0.3,
      color: _indigo,
      alpha: 0.25 + 0.30 * voice,
    );
  }

  @override
  bool shouldRepaint(_ThreadsPainter old) => old.t != t || old.level != level;
}
