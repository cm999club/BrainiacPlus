import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../settings/providers/extended_settings_provider.dart';
import '../../../core/providers/inference_activity_provider.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';

/// Small stars that light up here and there, at random, behind the console.
///
/// They must cost nothing that matters: twelve pictures a second and not
/// sixty, no blur, their own layer. They stay still (painted, not moving)
/// with «remove animations», with energy saving, with the app hidden, while
/// a local model is using the graphics card and while the output pours in.
class ConsoleSky extends ConsumerStatefulWidget {
  /// True while the output runs so fast that nobody looks at the sky.
  final bool Function() crowded;

  const ConsoleSky({super.key, required this.crowded});

  @override
  ConsumerState<ConsoleSky> createState() => ConsoleSkyState();
}

class ConsoleSkyState extends ConsumerState<ConsoleSky>
    with WidgetsBindingObserver {
  static const _frame = Duration(milliseconds: 84);

  final _time = ValueNotifier<double>(0);
  final _stars = _Star.field(70);
  Timer? _timer;
  int _frames = 0;
  bool _resting = false;
  bool _visible = true;

  /// True while the stars are allowed to move.
  @visibleForTesting
  bool get twinkling => _timer != null && !_resting;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // On a desktop «inactive» is a window without the focus, still in sight.
    _visible =
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    if (mounted) setState(() {});
  }

  void _tick(Timer _) {
    // The two things that change without a rebuild, asked once a second.
    if (_frames++ % 12 == 0) {
      _resting =
          widget.crowded() || ref.read(inferenceActivityProvider).value.busy;
    }
    if (!_resting) _time.value += _frame.inMilliseconds / 1000;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final moves =
        _visible &&
        cosmicMotion(context) &&
        TickerMode.valuesOf(context).enabled &&
        !ref.watch(extendedSettingsProvider.select((s) => s.powerSaveEnabled));
    if (moves) {
      _timer ??= Timer.periodic(_frame, _tick);
    } else {
      _timer?.cancel();
      _timer = null;
    }
    return ExcludeSemantics(
      child: IgnorePointer(
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _SkyPainter(_stars, _time),
            size: Size.infinite,
          ),
        ),
      ),
    );
  }
}

class _Star {
  final double x, y, radius;

  /// Seconds between two flashes, and where in that time it starts.
  final double period, phase;
  final Color color;

  const _Star(this.x, this.y, this.radius, this.period, this.phase, this.color);

  static List<_Star> field(int count) {
    final random = math.Random();
    const colors = [Neon.lilac, Neon.peach, Neon.violet, Color(0xFFFFFFFF)];
    return [
      for (var i = 0; i < count; i++)
        _Star(
          random.nextDouble(),
          random.nextDouble(),
          0.6 + random.nextDouble() * 1.0,
          3 + random.nextDouble() * 9,
          random.nextDouble() * 12,
          colors[random.nextInt(colors.length)],
        ),
    ];
  }

  /// Dim most of the time, then a short flash.
  double lightAt(double t) {
    final wave = math.sin((t + phase) / period * 2 * math.pi);
    return 0.24 + 0.6 * math.pow(math.max(0, wave), 6);
  }
}

class _SkyPainter extends CustomPainter {
  final List<_Star> stars;
  final ValueListenable<double> time;

  _SkyPainter(this.stars, this.time) : super(repaint: time);

  final _paint = Paint();

  @override
  void paint(Canvas canvas, Size size) {
    for (final s in stars) {
      // Fainter where the lines begin: a star must not pass for a full stop.
      final light = s.lightAt(time.value) * (s.x < 0.5 ? 0.45 : 1);
      canvas.drawCircle(
        Offset(s.x * size.width, s.y * size.height),
        s.radius * (0.8 + light),
        _paint..color = s.color.withValues(alpha: light),
      );
    }
  }

  @override
  bool shouldRepaint(_SkyPainter old) => old.stars != stars;
}
