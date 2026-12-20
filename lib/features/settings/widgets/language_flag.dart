import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/app_language.dart';
import '../../../core/theme/app_icons.dart';

/// La bandiera di una lingua, disegnata qui: le emoji delle bandiere su
/// Linux escono come due lettere senza un font a colori, e un file per
/// bandiera sarebbe peso per cinque rettangoli.
///
/// Una bandiera dice un paese, non una lingua: si sceglie quella del paese
/// che il nome della lingua nomina già (Brasile per «Português (Brasil)»,
/// Cina per il cinese semplificato) e, per l'inglese, il Regno Unito.
/// «Lingua del sistema» ha il globo.
class LanguageFlag extends StatelessWidget {
  final AppLanguage language;
  final double width;

  const LanguageFlag({super.key, required this.language, this.width = 30});

  @override
  Widget build(BuildContext context) {
    final height = width * 2 / 3;
    if (language == AppLanguage.system) {
      return SizedBox(
        width: width,
        height: height,
        child: Icon(AppIcons.globe, size: height, color: Colors.white70),
      );
    }
    return ExcludeSemantics(
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(3.5),
          child: CustomPaint(painter: _FlagPainter(language)),
        ),
      ),
    );
  }
}

class _FlagPainter extends CustomPainter {
  final AppLanguage language;

  const _FlagPainter(this.language);

  @override
  void paint(Canvas canvas, Size s) {
    switch (language) {
      case AppLanguage.it:
        _vertical(canvas, s, const [
          Color(0xFF009246),
          Color(0xFFFFFFFF),
          Color(0xFFCE2B37),
        ]);
      case AppLanguage.es:
        final red = Paint()..color = const Color(0xFFAA151B);
        canvas.drawRect(Offset.zero & s, red);
        canvas.drawRect(
          Rect.fromLTWH(0, s.height / 4, s.width, s.height / 2),
          Paint()..color = const Color(0xFFF1BF00),
        );
      case AppLanguage.en:
        _unionJack(canvas, s);
      case AppLanguage.pt:
        _brazil(canvas, s);
      case AppLanguage.zh:
        _china(canvas, s);
      case AppLanguage.system:
        break;
    }
  }

  void _vertical(Canvas canvas, Size s, List<Color> colors) {
    final w = s.width / colors.length;
    for (var i = 0; i < colors.length; i++) {
      canvas.drawRect(
        Rect.fromLTWH(i * w, 0, w + 0.5, s.height),
        Paint()..color = colors[i],
      );
    }
  }

  void _unionJack(Canvas canvas, Size s) {
    const blue = Color(0xFF012169);
    const red = Color(0xFFC8102E);
    canvas.drawRect(Offset.zero & s, Paint()..color = blue);
    final d = s.height / 5;
    void diagonals(Color c, double w) {
      final p = Paint()
        ..color = c
        ..strokeWidth = w;
      canvas.drawLine(Offset.zero, Offset(s.width, s.height), p);
      canvas.drawLine(Offset(s.width, 0), Offset(0, s.height), p);
    }

    diagonals(Colors.white, d);
    diagonals(red, d / 3);
    final white = Paint()..color = Colors.white;
    canvas.drawRect(
      Rect.fromCenter(
        center: s.center(Offset.zero),
        width: s.width,
        height: d * 5 / 3,
      ),
      white,
    );
    canvas.drawRect(
      Rect.fromCenter(
        center: s.center(Offset.zero),
        width: d * 5 / 3,
        height: s.height,
      ),
      white,
    );
    final r = Paint()..color = red;
    canvas.drawRect(
      Rect.fromCenter(center: s.center(Offset.zero), width: s.width, height: d),
      r,
    );
    canvas.drawRect(
      Rect.fromCenter(
        center: s.center(Offset.zero),
        width: d,
        height: s.height,
      ),
      r,
    );
  }

  void _brazil(Canvas canvas, Size s) {
    canvas.drawRect(Offset.zero & s, Paint()..color = const Color(0xFF009C3B));
    final c = s.center(Offset.zero);
    final mx = s.width * 0.42;
    final my = s.height * 0.38;
    canvas.drawPath(
      Path()
        ..moveTo(c.dx - mx, c.dy)
        ..lineTo(c.dx, c.dy - my)
        ..lineTo(c.dx + mx, c.dy)
        ..lineTo(c.dx, c.dy + my)
        ..close(),
      Paint()..color = const Color(0xFFFFDF00),
    );
    canvas.drawCircle(
      c,
      s.height * 0.22,
      Paint()..color = const Color(0xFF002776),
    );
  }

  void _china(Canvas canvas, Size s) {
    canvas.drawRect(Offset.zero & s, Paint()..color = const Color(0xFFEE1C25));
    final yellow = Paint()..color = const Color(0xFFFFFF00);
    final u = s.height / 20;
    canvas.drawPath(_star(Offset(5 * u, 5 * u), 3 * u), yellow);
    for (final p in const [
      Offset(10, 2),
      Offset(12, 4),
      Offset(12, 7),
      Offset(10, 9),
    ]) {
      canvas.drawPath(_star(Offset(p.dx * u, p.dy * u), u), yellow);
    }
  }

  Path _star(Offset center, double r) {
    final path = Path();
    for (var i = 0; i < 10; i++) {
      final radius = i.isEven ? r : r * 0.38;
      final a = -math.pi / 2 + i * math.pi / 5;
      final p = center + Offset(math.cos(a), math.sin(a)) * radius;
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    return path..close();
  }

  @override
  bool shouldRepaint(_FlagPainter old) => old.language != language;
}
