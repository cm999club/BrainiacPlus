import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../project_recipes/project_outcome.dart';
import '../cosmic/cosmic_backdrop.dart';

/// The two colours of a shelf: its cards, its preview, its badge.
({Color from, Color to}) outcomeColors(OutcomeGroup group) => switch (group) {
  OutcomeGroup.video => (from: Neon.orange, to: Neon.coral),
  OutcomeGroup.graphics => (from: Neon.magenta, to: Neon.violet),
  OutcomeGroup.docs => (from: Neon.periwinkle, to: Neon.blue),
  OutcomeGroup.sound3d => (from: Neon.coral, to: Neon.violet),
  OutcomeGroup.apps => (from: Neon.blue, to: Neon.magenta),
  OutcomeGroup.bots => (from: Neon.violet, to: Neon.blue),
  OutcomeGroup.code => (from: Neon.lilac, to: Neon.violet),
};

/// A small drawing of what comes out: a vertical video, a page, a chat.
/// Drawn, not a picture: it takes the [aspect] just chosen and carries the
/// project's own [title].
class OutcomeArtView extends StatelessWidget {
  final ProjectOutcome outcome;

  /// Width over height of the thing drawn, where it has one. Null = the
  /// outcome's own.
  final double? aspect;

  /// The words on it, in place of the grey lines. Null = the lines.
  final String? title;

  const OutcomeArtView({
    super.key,
    required this.outcome,
    this.aspect,
    this.title,
  });

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(
      painter: OutcomeArtPainter(
        art: outcome.art,
        colors: outcomeColors(outcome.group),
        aspect: aspect ?? outcome.aspectOf(const {}),
        title: title,
        style: DefaultTextStyle.of(context).style,
        direction: Directionality.of(context),
      ),
      child: const SizedBox.expand(),
    ),
  );
}

/// Every drawing fits a 160 × 100 stage, scaled to the space there is.
class OutcomeArtPainter extends CustomPainter {
  static const stage = Size(160, 100);

  final OutcomeArt art;
  final ({Color from, Color to}) colors;
  final double? aspect;
  final String? title;
  final TextStyle style;
  final TextDirection direction;

  const OutcomeArtPainter({
    required this.art,
    required this.colors,
    required this.style,
    required this.direction,
    this.aspect,
    this.title,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final scale = math.min(
      size.width / stage.width,
      size.height / stage.height,
    );
    if (scale <= 0 || !scale.isFinite) return;
    canvas
      ..save()
      ..translate(
        (size.width - stage.width * scale) / 2,
        (size.height - stage.height * scale) / 2,
      )
      ..scale(scale);
    final p = _Pen(canvas, colors.from, colors.to, style, direction, title);
    switch (art) {
      case OutcomeArt.reel:
        _reel(p);
      case OutcomeArt.spot:
        _spot(p);
      case OutcomeArt.video:
        _video(p);
      case OutcomeArt.tutorial:
        _tutorial(p);
      case OutcomeArt.carousel:
        _carousel(p);
      case OutcomeArt.logo:
        _logo(p);
      case OutcomeArt.kit:
        _kit(p);
      case OutcomeArt.launch:
        _launch(p);
      case OutcomeArt.poster:
        _poster(p);
      case OutcomeArt.photo:
        _photo(p);
      case OutcomeArt.product:
        _product(p);
      case OutcomeArt.deck:
        _deck(p);
      case OutcomeArt.report:
        _report(p);
      case OutcomeArt.quote:
        _quote(p);
      case OutcomeArt.article:
        _article(p);
      case OutcomeArt.podcast:
        _podcast(p);
      case OutcomeArt.music:
        _music(p);
      case OutcomeArt.scene3d:
        _scene3d(p);
      case OutcomeArt.floorPlan:
        _floorPlan(p);
      case OutcomeArt.part:
        _part(p);
      case OutcomeArt.phoneApp:
        _phoneApp(p);
      case OutcomeArt.site:
        _site(p);
      case OutcomeArt.scrollSite:
        _scrollSite(p);
      case OutcomeArt.webApp:
        _webApp(p);
      case OutcomeArt.account:
        _account(p);
      case OutcomeArt.desktopApp:
        _desktopApp(p);
      case OutcomeArt.game:
        _game(p);
      case OutcomeArt.chat:
        _chat(p);
      case OutcomeArt.data:
        _data(p);
      case OutcomeArt.extension:
        _extension(p);
      case OutcomeArt.terminal:
        _terminal(p);
      case OutcomeArt.api:
        _api(p);
      case OutcomeArt.library:
        _library(p);
      case OutcomeArt.native:
        _native(p);
      case OutcomeArt.free:
        _free(p);
      case OutcomeArt.blank:
        _blank(p);
    }
    canvas.restore();
  }

  /// The largest box of shape [a] inside [maxW] × [maxH], centred on the
  /// stage (a little higher with [up]).
  Rect _box(double a, {double maxW = 132, double maxH = 90, double up = 0}) {
    var h = maxH, w = maxH * a;
    if (w > maxW) {
      w = maxW;
      h = maxW / a;
    }
    return Rect.fromCenter(center: Offset(80, 50 - up), width: w, height: h);
  }

  void _reel(_Pen p) {
    final r = _box(aspect ?? 9 / 16, maxW: 120);
    p
      ..grad(r, radius: 7)
      ..edge(r, radius: 7)
      ..line(r.left + 5, r.top + 5, r.width - 10, h: 1.6, alpha: 0.35)
      ..line(r.left + 5, r.top + 5, (r.width - 10) * 0.4, h: 1.6, alpha: 0.95)
      ..play(r.center, 8);
    for (var i = 0; i < 3; i++) {
      p.dot(
        Offset(r.right - 7, r.bottom - 34 + i * 8),
        2.4,
        Colors.white.withValues(alpha: 0.85),
      );
    }
    p.words(
      Rect.fromLTRB(r.left + 5, r.bottom - 19, r.right - 6, r.bottom - 5),
      size: 5.4,
      lines: const [0.86, 0.55],
    );
  }

  void _video(_Pen p) {
    final a = aspect ?? 16 / 9;
    final r = _box(a, maxW: 122, maxH: 70, up: 12);
    p
      ..grad(r, radius: 6)
      ..edge(r, radius: 6)
      ..play(r.center.translate(0, -3), 9)
      ..words(
        Rect.fromLTRB(r.left + 7, r.bottom - 16, r.right - 7, r.bottom - 5),
        size: 6,
        lines: const [0.5],
      );
    // The timeline under it: three clips and the playhead.
    var x = 19.0;
    for (final (i, w) in const [38.0, 28.0, 50.0].indexed) {
      final clip = Rect.fromLTWH(x, 82, w, 11);
      i == 1 ? p.grad(clip, radius: 3) : p.glass(clip, radius: 3);
      x += w + 3;
    }
    p
      ..stroke(const Offset(66, 79), const Offset(66, 96), 1.2, Colors.white)
      ..dot(const Offset(66, 79), 2, Colors.white);
  }

  void _spot(_Pen p) {
    final r = _box(aspect ?? 16 / 9, maxW: 116, maxH: 68, up: 10);
    final post = Colors.white.withValues(alpha: 0.4);
    // A billboard: two posts, the lamps, and the offer in its burst.
    p
      ..stroke(
        Offset(80 - r.width * 0.22, r.bottom),
        Offset(80 - r.width * 0.22, 96),
        2.6,
        post,
      )
      ..stroke(
        Offset(80 + r.width * 0.22, r.bottom),
        Offset(80 + r.width * 0.22, 96),
        2.6,
        post,
      )
      ..grad(r, radius: 4)
      ..edge(r, radius: 4)
      ..words(
        Rect.fromLTRB(
          r.left + 7,
          r.bottom - 27,
          r.left + 7 + (r.width - 14) * (r.width > 90 ? 0.62 : 1),
          r.bottom - 7,
        ),
        size: 8.6,
        lines: const [0.95, 0.6],
      );
    final c = Offset(r.right - 15, r.top + 13);
    final burst = Path();
    for (var i = 0; i < 24; i++) {
      final angle = i * math.pi / 12;
      final reach = i.isEven ? 14.0 : 11.0;
      final at = c + Offset(math.cos(angle), math.sin(angle)) * reach;
      i == 0 ? burst.moveTo(at.dx, at.dy) : burst.lineTo(at.dx, at.dy);
    }
    p
      ..solid(burst..close(), Colors.white)
      ..play(c, 7);
  }

  void _tutorial(_Pen p) {
    final r = _box(aspect ?? 16 / 9, maxW: 136, maxH: 84);
    p
      ..glass(r, radius: 6)
      ..edge(r, radius: 6);
    final steps = r.width > 90 ? 3 : 2;
    final gap = r.height / (steps + 1);
    for (var i = 0; i < steps; i++) {
      final y = r.top + gap * (i + 1);
      final x = r.left + 13;
      i < 2
          ? p.gradDot(Offset(x, y), 6)
          : p.dot(Offset(x, y), 6, Colors.white.withValues(alpha: 0.18));
      if (i < steps - 1) {
        p.stroke(
          Offset(x, y + 7),
          Offset(x, y + gap - 7),
          1,
          Colors.white.withValues(alpha: 0.3),
        );
      }
      p
        ..label('${i + 1}', Offset(x, y), 7)
        ..line(x + 11, y - 3, r.width * 0.3, alpha: i < 2 ? 0.8 : 0.35)
        ..line(x + 11, y + 2, r.width * 0.2, h: 2, alpha: 0.3);
    }
    if (r.width > 90) {
      final shot = Rect.fromLTRB(
        r.left + r.width * 0.56,
        r.top + 12,
        r.right - 9,
        r.bottom - 12,
      );
      p
        ..grad(shot, radius: 4)
        ..play(shot.center, 7);
    }
  }

  void _carousel(_Pen p) {
    final a = aspect ?? 4 / 5;
    final r = _box(a, maxW: 74, maxH: 76, up: 5);
    for (final side in const [-1, 1]) {
      final behind = Rect.fromCenter(
        center: r.center.translate(side * (r.width * 0.5 + 12), 0),
        width: r.width * 0.8,
        height: r.height * 0.8,
      );
      p
        ..glass(behind, radius: 5)
        ..edge(behind, radius: 5, alpha: 0.18);
    }
    p
      ..grad(r, radius: 6)
      ..edge(r, radius: 6)
      ..dot(
        Offset(r.right - r.width * 0.28, r.top + r.width * 0.28),
        r.width * 0.15,
        Colors.white.withValues(alpha: 0.4),
      )
      ..words(
        Rect.fromLTRB(r.left + 6, r.bottom - 24, r.right - 6, r.bottom - 6),
        size: 7,
        lines: const [0.9, 0.6],
      );
    for (var i = 0; i < 5; i++) {
      p.dot(
        Offset(66 + i * 7, 93),
        1.8,
        Colors.white.withValues(alpha: i == 0 ? 0.95 : 0.35),
      );
    }
  }

  void _logo(_Pen p) {
    const c = Offset(80, 42);
    p
      ..ring(c, 34, 0.7, Colors.white.withValues(alpha: 0.25))
      ..stroke(
        const Offset(36, 42),
        const Offset(124, 42),
        0.6,
        Colors.white.withValues(alpha: 0.2),
      )
      ..stroke(
        const Offset(80, 4),
        const Offset(80, 80),
        0.6,
        Colors.white.withValues(alpha: 0.2),
      )
      // Two leaves that meet: the mark.
      ..path(
        Path()
          ..moveTo(80, 16)
          ..arcToPoint(const Offset(80, 68), radius: const Radius.circular(30))
          ..arcToPoint(const Offset(80, 16), radius: const Radius.circular(30)),
      )
      ..dot(c.translate(0, -8), 5, Colors.white.withValues(alpha: 0.95));
    for (final (i, color) in [p.a, p.b, Colors.white].indexed) {
      p.dot(Offset(66 + i * 14, 90), 4.4, color);
    }
  }

  void _kit(_Pen p) {
    final tiles = [
      const Rect.fromLTWH(22, 10, 70, 26),
      const Rect.fromLTWH(22, 41, 33, 49),
      const Rect.fromLTWH(60, 41, 32, 32),
      const Rect.fromLTWH(97, 10, 41, 41),
      const Rect.fromLTWH(97, 56, 41, 34),
    ];
    for (final (i, r) in tiles.indexed) {
      i.isEven ? p.grad(r, radius: 5) : p.glass(r, radius: 5);
      p.edge(r, radius: 5, alpha: 0.2);
    }
    p
      ..dot(const Offset(34, 23), 7, Colors.white.withValues(alpha: 0.9))
      ..line(46, 19, 36, alpha: 0.9)
      ..line(46, 25, 24, h: 2, alpha: 0.5)
      ..line(28, 78, 20, alpha: 0.55)
      ..line(28, 83, 13, h: 2, alpha: 0.35)
      ..dot(const Offset(76, 57), 8, Colors.white.withValues(alpha: 0.85))
      ..dot(const Offset(117, 30), 10, Colors.white.withValues(alpha: 0.25))
      ..line(104, 78, 26, alpha: 0.9)
      ..line(104, 83, 16, h: 2, alpha: 0.5)
      ..line(60, 80, 32, alpha: 0.4)
      ..line(60, 86, 20, h: 2, alpha: 0.25);
  }

  void _launch(_Pen p) {
    for (final o in const [
      Offset(34, 24),
      Offset(124, 18),
      Offset(132, 54),
      Offset(28, 60),
      Offset(108, 78),
    ]) {
      p.dot(o, 1.6, Colors.white.withValues(alpha: 0.6));
    }
    p.canvas
      ..save()
      ..translate(80, 48)
      ..rotate(math.pi / 7);
    p
      ..solid(
        Path()
          ..moveTo(-7, 26)
          ..quadraticBezierTo(-4, 38, 0, 47)
          ..quadraticBezierTo(4, 38, 7, 26)
          ..close(),
        const Color(0xFFFFD166),
      )
      ..solid(
        Path()
          ..moveTo(-12, 4)
          ..quadraticBezierTo(-26, 14, -23, 30)
          ..lineTo(-10, 23)
          ..close(),
        p.b,
      )
      ..solid(
        Path()
          ..moveTo(12, 4)
          ..quadraticBezierTo(26, 14, 23, 30)
          ..lineTo(10, 23)
          ..close(),
        p.b,
      )
      ..solid(
        Path()
          ..moveTo(0, -42)
          ..quadraticBezierTo(17, -24, 13, 8)
          ..lineTo(9, 26)
          ..lineTo(-9, 26)
          ..lineTo(-13, 8)
          ..quadraticBezierTo(-17, -24, 0, -42)
          ..close(),
        const Color(0xFFF6F2FF),
      )
      ..gradDot(const Offset(0, -8), 6.5);
    p.canvas.restore();
    p.curve(
      Path()
        ..moveTo(28, 95)
        ..quadraticBezierTo(48, 92, 56, 84),
      1.4,
      Colors.white.withValues(alpha: 0.35),
    );
  }

  void _poster(_Pen p) {
    final r = _box(aspect ?? 210 / 297, maxH: 92);
    p
      ..paper(r)
      ..clipped(r, 3, () {
        p
          ..gradDot(Offset(r.right - 16, r.top + 24), 22)
          ..words(
            Rect.fromLTRB(r.left + 6, r.top + 46, r.right - 6, r.bottom - 21),
            size: 9,
            lines: const [0.95, 0.7],
            ink: _ink,
          );
      })
      ..fill(
        Rect.fromLTRB(r.left + 6, r.bottom - 15, r.left + 21, r.bottom - 6),
        p.a,
        radius: 2,
      )
      ..line(r.left + 25, r.bottom - 14, 22, h: 2.4, color: _ink)
      ..line(r.left + 25, r.bottom - 9, 14, h: 2, color: _ink, alpha: 0.4);
  }

  void _photo(_Pen p) {
    const back = Rect.fromLTWH(44, 12, 88, 60);
    const front = Rect.fromLTWH(28, 24, 96, 64);
    p
      ..glass(back, radius: 5)
      ..edge(back, radius: 5, alpha: 0.2)
      ..landscape(front, 5)
      ..edge(front, radius: 5);
    // The frame of the viewfinder.
    for (final corner in [
      (front.topLeft, 1.0, 1.0),
      (front.topRight, -1.0, 1.0),
      (front.bottomLeft, 1.0, -1.0),
      (front.bottomRight, -1.0, -1.0),
    ]) {
      final (at, dx, dy) = corner;
      final o = at.translate(6 * dx, 6 * dy);
      p
        ..stroke(o, o.translate(8 * dx, 0), 1.3, Colors.white)
        ..stroke(o, o.translate(0, 8 * dy), 1.3, Colors.white);
    }
  }

  void _product(_Pen p) {
    final r = _box(aspect ?? 1, maxH: 88);
    final c = r.center;
    p
      ..paper(r)
      ..clipped(r, 3, () {
        p
          ..fill(
            Rect.fromLTRB(r.left, c.dy + 20, r.right, r.bottom),
            const Color(0xFFDDD5F5),
          )
          ..oval(
            Rect.fromCenter(center: c.translate(3, 28), width: 46, height: 9),
            const Color(0x44140A2E),
          );
      })
      // A mug, seen from the front.
      ..ring(c.translate(19, 6), 10, 5, p.b)
      ..grad(
        Rect.fromCenter(center: c.translate(-2, 5), width: 38, height: 46),
        radius: 6,
      )
      ..oval(
        Rect.fromCenter(center: c.translate(-2, -17), width: 38, height: 8),
        const Color(0xFF2A1258),
      )
      ..fill(
        Rect.fromLTWH(c.dx - 16, c.dy - 9, 4, 28),
        Colors.white.withValues(alpha: 0.4),
        radius: 2,
      );
  }

  void _deck(_Pen p) {
    const back = Rect.fromLTWH(38, 8, 100, 58);
    const r = Rect.fromLTWH(22, 22, 112, 66);
    p
      ..glass(back, radius: 5)
      ..edge(back, radius: 5, alpha: 0.2)
      ..paper(r)
      ..words(
        const Rect.fromLTRB(30, 29, 80, 50),
        size: 8,
        lines: const [0.9, 0.6],
        ink: _ink,
      )
      ..line(30, 58, 38, h: 2.4, color: _ink, alpha: 0.35)
      ..line(30, 64, 32, h: 2.4, color: _ink, alpha: 0.35)
      ..line(30, 70, 36, h: 2.4, color: _ink, alpha: 0.35);
    for (final (i, h) in const [14.0, 24.0, 19.0, 38.0].indexed) {
      p.grad(Rect.fromLTWH(84 + i * 11.0, 79 - h, 8, h), radius: 2);
    }
  }

  void _report(_Pen p) {
    final r = _box(210 / 297, maxH: 94);
    p
      ..paper(r)
      ..grad(Rect.fromLTWH(r.left, r.top, r.width, 5), radius: 1.5)
      ..words(
        Rect.fromLTRB(r.left + 7, r.top + 11, r.right - 7, r.top + 27),
        size: 6.4,
        lines: const [0.85, 0.5],
        ink: _ink,
      );
    for (var i = 0; i < 3; i++) {
      p.line(
        r.left + 7,
        r.top + 34 + i * 5,
        r.width - (i == 2 ? 28 : 14),
        h: 2,
        color: _ink,
        alpha: 0.3,
      );
    }
    for (final (i, h) in const [9.0, 15.0, 12.0, 20.0, 17.0].indexed) {
      p.grad(
        Rect.fromLTWH(r.left + 8 + i * 10, r.top + 74 - h, 7, h),
        radius: 1.5,
      );
    }
    p
      ..line(r.left + 7, r.top + 77, r.width - 14, h: 1, color: _ink)
      ..line(r.left + 7, r.top + 83, 30, h: 2, color: _ink, alpha: 0.3);
  }

  void _quote(_Pen p) {
    final r = _box(210 / 297, maxH: 94);
    p
      ..paper(r)
      ..gradDot(Offset(r.left + 12, r.top + 12), 5)
      ..words(
        Rect.fromLTRB(r.left + 21, r.top + 6, r.right - 6, r.top + 20),
        size: 5.4,
        lines: const [0.8, 0.5],
        ink: _ink,
      );
    for (var i = 0; i < 4; i++) {
      final y = r.top + 27 + i * 8;
      p
        ..line(r.left + 7, y, 24, h: 2.2, color: _ink, alpha: 0.35)
        ..line(r.right - 18, y, 11, h: 2.2, color: _ink, alpha: 0.6);
    }
    p
      ..grad(Rect.fromLTWH(r.right - 32, r.top + 60, 25, 9), radius: 2)
      ..line(r.right - 28, r.top + 63.3, 17, h: 2.4, alpha: 0.95)
      ..curve(
        Path()
          ..moveTo(r.left + 8, r.bottom - 11)
          ..quadraticBezierTo(
            r.left + 14,
            r.bottom - 22,
            r.left + 17,
            r.bottom - 11,
          )
          ..quadraticBezierTo(
            r.left + 22,
            r.bottom - 20,
            r.left + 30,
            r.bottom - 13,
          ),
        1.3,
        p.b,
      );
  }

  void _article(_Pen p) {
    const r = Rect.fromLTWH(26, 6, 108, 88);
    p
      ..paper(r)
      ..words(
        const Rect.fromLTRB(34, 13, 126, 33),
        size: 8.6,
        lines: const [0.92, 0.6],
        ink: _ink,
      )
      ..grad(const Rect.fromLTWH(34, 40, 42, 28), radius: 3);
    for (var i = 0; i < 8; i++) {
      final right = i < 5;
      p.line(
        right ? 82 : 34,
        right ? 41 + i * 6.0 : 74 + (i - 5) * 5.5,
        right ? (i == 4 ? 26 : 44) : (i == 7 ? 24 : 42),
        h: 2,
        color: _ink,
        alpha: 0.32,
      );
    }
    p.line(82, 74, 44, h: 2, color: _ink, alpha: 0.32);
    p.line(82, 79.5, 34, h: 2, color: _ink, alpha: 0.32);
  }

  void _podcast(_Pen p) {
    for (final (i, h) in const [10.0, 22.0, 34.0, 18.0].indexed) {
      for (final side in const [-1, 1]) {
        final x = 80 + side * (32.0 + i * 9);
        p.stroke(
          Offset(x, 44 - h / 2),
          Offset(x, 44 + h / 2),
          3,
          Color.lerp(p.a, p.b, i / 3)!.withValues(alpha: 0.9 - i * 0.16),
        );
      }
    }
    p
      ..grad(const Rect.fromLTWH(67, 10, 26, 50), radius: 13)
      ..edge(const Rect.fromLTWH(67, 10, 26, 50), radius: 13)
      ..line(73, 23, 14, h: 1.8, alpha: 0.6)
      ..line(73, 29, 14, h: 1.8, alpha: 0.6)
      ..line(73, 35, 14, h: 1.8, alpha: 0.6)
      ..curve(
        Path()
          ..moveTo(60, 48)
          ..arcToPoint(
            const Offset(100, 48),
            radius: const Radius.circular(20),
            clockwise: false,
          ),
        2.4,
        Colors.white.withValues(alpha: 0.85),
      )
      ..stroke(const Offset(80, 69), const Offset(80, 84), 2.4, Colors.white)
      ..stroke(const Offset(68, 86), const Offset(92, 86), 2.4, Colors.white);
  }

  void _music(_Pen p) {
    const heights = [
      14.0,
      26,
      20,
      38,
      52,
      34,
      60,
      44,
      70,
      50,
      62,
      36,
      48,
      28,
      40,
      22,
      30,
      14, //
    ];
    for (final (i, h) in heights.indexed) {
      final played = i < 8;
      final x = 21.0 + i * 7;
      p.stroke(
        Offset(x, 50 - h / 2),
        Offset(x, 50 + h / 2),
        4,
        played
            ? Color.lerp(p.a, p.b, i / 8)!
            : Colors.white.withValues(alpha: 0.28),
      );
    }
    p
      ..stroke(const Offset(74, 8), const Offset(74, 92), 1.2, Colors.white)
      ..dot(const Offset(74, 8), 2.6, Colors.white);
  }

  void _scene3d(_Pen p) {
    const c = Offset(80, 50);
    const s = 27.0;
    final dx = s * math.cos(math.pi / 6), dy = s * math.sin(math.pi / 6);
    p
      ..oval(
        Rect.fromCenter(center: c.translate(0, 34), width: 88, height: 14),
        const Color(0x55000000),
      )
      ..curve(
        Path()..addOval(Rect.fromCenter(center: c, width: 132, height: 40)),
        1,
        Colors.white.withValues(alpha: 0.35),
      )
      ..shape([
        c.translate(0, -s),
        c.translate(dx, -dy),
        c,
        c.translate(-dx, -dy),
      ], Color.lerp(p.a, Colors.white, 0.45)!)
      ..shape([
        c.translate(-dx, -dy),
        c,
        c.translate(0, s),
        c.translate(-dx, s - dy),
      ], p.a)
      ..shape([
        c.translate(dx, -dy),
        c,
        c.translate(0, s),
        c.translate(dx, s - dy),
      ], p.b)
      ..dot(const Offset(142, 41), 4, Colors.white)
      ..dot(const Offset(22, 58), 2.6, Colors.white.withValues(alpha: 0.7));
  }

  void _floorPlan(_Pen p) {
    const r = Rect.fromLTWH(30, 10, 100, 76);
    final wall = Colors.white.withValues(alpha: 0.92);
    p
      ..fill(const Rect.fromLTWH(31, 11, 56, 44), p.a.withValues(alpha: 0.35))
      ..fill(const Rect.fromLTWH(88, 11, 41, 30), p.b.withValues(alpha: 0.4))
      ..curve(Path()..addRect(r), 2.6, wall)
      ..stroke(const Offset(88, 10), const Offset(88, 42), 2.6, wall)
      ..stroke(const Offset(88, 42), const Offset(106, 42), 2.6, wall)
      ..stroke(const Offset(120, 42), const Offset(130, 42), 2.6, wall)
      ..stroke(const Offset(30, 56), const Offset(60, 56), 2.6, wall)
      ..stroke(const Offset(74, 56), const Offset(88, 56), 2.6, wall)
      // The doors, with the arc they open on.
      ..curve(
        Path()
          ..moveTo(74, 56)
          ..lineTo(74, 70)
          ..arcToPoint(const Offset(60, 56), radius: const Radius.circular(14)),
        1,
        wall,
      )
      ..curve(
        Path()
          ..moveTo(106, 42)
          ..lineTo(106, 56)
          ..arcToPoint(
            const Offset(120, 42),
            radius: const Radius.circular(14),
            clockwise: false,
          ),
        1,
        wall,
      )
      ..glass(const Rect.fromLTWH(37, 18, 22, 14), radius: 3)
      ..glass(const Rect.fromLTWH(108, 16, 16, 18), radius: 3)
      ..dot(const Offset(108, 71), 7, Colors.white.withValues(alpha: 0.2))
      ..stroke(const Offset(30, 93), const Offset(130, 93), 0.9, p.a)
      ..stroke(const Offset(30, 90), const Offset(30, 96), 0.9, p.a)
      ..stroke(const Offset(130, 90), const Offset(130, 96), 0.9, p.a);
  }

  void _part(_Pen p) {
    final dim = Color.lerp(p.a, Colors.white, 0.25)!;
    p
      ..path(
        Path()
          ..moveTo(40, 76)
          ..lineTo(40, 26)
          ..quadraticBezierTo(40, 18, 48, 18)
          ..lineTo(62, 18)
          ..lineTo(62, 54)
          ..lineTo(112, 54)
          ..quadraticBezierTo(120, 54, 120, 62)
          ..lineTo(120, 76)
          ..close(),
      )
      ..dot(const Offset(51, 32), 5, Neon.night)
      ..dot(const Offset(104, 65), 5, Neon.night)
      ..stroke(const Offset(40, 88), const Offset(120, 88), 0.9, dim)
      ..stroke(const Offset(40, 80), const Offset(40, 91), 0.9, dim)
      ..stroke(const Offset(120, 80), const Offset(120, 91), 0.9, dim)
      ..stroke(const Offset(28, 18), const Offset(28, 76), 0.9, dim)
      ..stroke(const Offset(25, 18), const Offset(36, 18), 0.9, dim)
      ..stroke(const Offset(25, 76), const Offset(36, 76), 0.9, dim)
      ..label('80', const Offset(80, 93.5), 6)
      ..label('58', const Offset(19, 47), 6);
  }

  void _phoneApp(_Pen p) {
    final r = _box(9 / 17, maxH: 94);
    p
      ..fill(r, Neon.night, radius: 8)
      ..edge(r, radius: 8, alpha: 0.55)
      ..clipped(r.deflate(2), 6, () {
        p.grad(Rect.fromLTWH(r.left, r.top, r.width, 24));
      })
      ..words(
        Rect.fromLTRB(r.left + 6, r.top + 9, r.right - 6, r.top + 22),
        size: 5.2,
        lines: const [0.7],
      );
    for (var i = 0; i < 4; i++) {
      final y = r.top + 32 + i * 12;
      p
        ..glass(Rect.fromLTWH(r.left + 5, y, r.width - 10, 9), radius: 3)
        ..line(r.left + 15, y + 3.5, 18 - i * 2, h: 2, alpha: 0.7);
      i < 2
          ? p.gradDot(Offset(r.left + 10, y + 4.5), 2.4)
          : p.ring(
              Offset(r.left + 10, y + 4.5),
              2.2,
              0.8,
              Colors.white.withValues(alpha: 0.6),
            );
    }
    p
      ..gradDot(Offset(r.right - 10, r.bottom - 11), 5.5)
      ..label('+', Offset(r.right - 10, r.bottom - 11), 8);
  }

  void _site(_Pen p) {
    const r = Rect.fromLTWH(20, 8, 120, 84);
    p
      ..window(r)
      ..grad(const Rect.fromLTWH(20.6, 19, 118.8, 37))
      ..words(
        const Rect.fromLTRB(28, 25, 100, 44),
        size: 8,
        lines: const [0.8, 0.5],
      )
      ..fill(
        const Rect.fromLTWH(28, 46, 20, 6),
        Colors.white.withValues(alpha: 0.95),
        radius: 3,
      )
      ..dot(const Offset(117, 37), 11, Colors.white.withValues(alpha: 0.25));
    for (var i = 0; i < 3; i++) {
      final x = 27.0 + i * 36;
      p
        ..glass(Rect.fromLTWH(x, 61, 33, 25), radius: 3)
        ..line(x + 4, 75, 22, h: 2.2, alpha: 0.75)
        ..line(x + 4, 80, 14, h: 1.8, alpha: 0.35)
        ..grad(Rect.fromLTWH(x + 4, 65, 25, 6), radius: 1.5);
    }
  }

  /// A page taller than its window: the scene on screen lit, the one before
  /// and the one after waiting above and below.
  void _scrollSite(_Pen p) {
    const r = Rect.fromLTWH(26, 22, 96, 56);
    p
      ..glass(const Rect.fromLTWH(34, 4, 80, 14), radius: 3)
      ..line(40, 9.5, 30, h: 2.4, alpha: 0.35)
      ..glass(const Rect.fromLTWH(34, 82, 80, 14), radius: 3)
      ..line(40, 87.5, 42, h: 2.4, alpha: 0.35)
      ..grad(r, radius: 5)
      ..clipped(r, 5, () {
        p
          ..dot(const Offset(98, 40), 8, Colors.white.withValues(alpha: 0.85))
          ..shape(const [
            Offset(26, 66),
            Offset(48, 50),
            Offset(64, 62),
            Offset(86, 46),
            Offset(122, 68),
            Offset(122, 78),
            Offset(26, 78),
          ], Neon.night.withValues(alpha: 0.55));
      })
      ..edge(r, radius: 5, alpha: 0.6)
      ..line(33, 30, 34, h: 4, alpha: 0.95)
      ..line(33, 37, 22, h: 2.4, alpha: 0.7)
      ..fill(
        const Rect.fromLTWH(131, 14, 3, 72),
        Colors.white.withValues(alpha: 0.18),
        radius: 1.5,
      )
      ..grad(const Rect.fromLTWH(131, 34, 3, 26), radius: 1.5)
      ..gradDot(const Offset(132.5, 60), 4);
  }

  void _webApp(_Pen p) {
    const r = Rect.fromLTWH(20, 8, 120, 84);
    p
      ..window(r)
      ..fill(
        const Rect.fromLTWH(20.6, 19, 24, 72),
        Colors.white.withValues(alpha: 0.07),
      );
    for (var i = 0; i < 5; i++) {
      i == 1
          ? p.grad(const Rect.fromLTWH(24, 34.5, 17, 6), radius: 2)
          : p.line(26, 26 + i * 10.0, 13, h: 2.4, alpha: 0.4);
    }
    for (var i = 0; i < 3; i++) {
      final x = 50.0 + i * 29;
      p
        ..glass(Rect.fromLTWH(x, 24, 26, 17), radius: 3)
        ..line(x + 4, 28, 9, h: 1.8, alpha: 0.4)
        ..line(x + 4, 33.5, 15, h: 3.4, alpha: 0.9);
    }
    p
      ..glass(const Rect.fromLTWH(50, 45, 84, 41), radius: 3)
      ..curve(
        Path()
          ..moveTo(55, 78)
          ..cubicTo(68, 74, 72, 58, 84, 64)
          ..cubicTo(96, 70, 102, 50, 129, 51),
        2.4,
        p.a,
      )
      ..dot(const Offset(129, 51), 2.8, Colors.white);
  }

  void _account(_Pen p) {
    const r = Rect.fromLTWH(48, 6, 64, 88);
    p
      ..glass(const Rect.fromLTWH(14, 28, 30, 44), radius: 4)
      ..glass(const Rect.fromLTWH(116, 28, 30, 44), radius: 4)
      ..line(19, 36, 20, h: 2.2, alpha: 0.5)
      ..line(19, 43, 14, h: 2.2, alpha: 0.3)
      ..line(121, 36, 20, h: 2.2, alpha: 0.5)
      ..line(121, 43, 14, h: 2.2, alpha: 0.3)
      ..fill(r, Neon.deep, radius: 6)
      ..edge(r, radius: 6, alpha: 0.4)
      ..gradDot(const Offset(80, 25), 11)
      ..dot(const Offset(80, 22), 4, Colors.white)
      ..clipped(const Rect.fromLTWH(69, 14, 22, 22), 11, () {
        p.oval(const Rect.fromLTWH(71.5, 28, 17, 14), Colors.white);
      });
    for (var i = 0; i < 2; i++) {
      final y = 43.0 + i * 14;
      p
        ..glass(Rect.fromLTWH(55, y, 50, 10), radius: 3)
        ..edge(Rect.fromLTWH(55, y, 50, 10), radius: 3, alpha: 0.25)
        ..line(59, y + 4, i == 0 ? 26 : 18, h: 2, alpha: 0.55);
    }
    p
      ..grad(const Rect.fromLTWH(55, 74, 50, 11), radius: 4)
      ..line(70, 78.5, 20, h: 2.4, alpha: 0.95);
  }

  void _desktopApp(_Pen p) {
    const r = Rect.fromLTWH(18, 8, 124, 76);
    p
      ..window(r)
      ..stroke(
        const Offset(62, 19),
        const Offset(62, 83),
        0.8,
        Colors.white.withValues(alpha: 0.25),
      );
    for (var i = 0; i < 5; i++) {
      final y = 24.0 + i * 11.5;
      if (i == 1) p.grad(Rect.fromLTWH(22, y - 2, 37, 10), radius: 3);
      p
        ..line(26, y, 26, h: 2.2, alpha: i == 1 ? 1 : 0.55)
        ..line(26, y + 4, 16, h: 1.6, alpha: i == 1 ? 0.7 : 0.28);
    }
    p
      ..words(const Rect.fromLTRB(69, 25, 134, 40), size: 7, lines: const [0.7])
      ..line(69, 45, 64, h: 2, alpha: 0.35)
      ..line(69, 51, 58, h: 2, alpha: 0.35)
      ..line(69, 57, 62, h: 2, alpha: 0.35)
      ..grad(const Rect.fromLTWH(69, 66, 26, 10), radius: 3)
      ..glass(const Rect.fromLTWH(99, 66, 26, 10), radius: 3)
      ..line(56, 91, 48, h: 3, alpha: 0.35);
  }

  void _game(_Pen p) {
    void ledge(double x, double y, double w) =>
        p.grad(Rect.fromLTWH(x, y, w, 8), radius: 3);
    p
      ..dot(const Offset(124, 20), 10, Colors.white.withValues(alpha: 0.18))
      ..oval(
        const Rect.fromLTWH(20, 58, 70, 60),
        Colors.white.withValues(alpha: 0.05),
      );
    ledge(18, 80, 44);
    ledge(70, 62, 34);
    ledge(112, 42, 30);
    for (final o in const [
      Offset(80, 46),
      Offset(90, 42),
      Offset(127, 28),
      Offset(100, 47),
    ]) {
      p
        ..dot(o, 3.4, const Color(0xFFFFD166))
        ..dot(o, 1.6, const Color(0xFFFFF2C4));
    }
    // The cat, in the middle of a jump.
    p
      ..curve(
        Path()
          ..moveTo(38, 74)
          ..quadraticBezierTo(48, 26, 78, 54),
        0.9,
        Colors.white.withValues(alpha: 0.4),
      )
      ..shape(const [
        Offset(43, 40),
        Offset(46, 31),
        Offset(50, 38),
      ], Colors.white)
      ..shape(const [
        Offset(53, 38),
        Offset(58, 31),
        Offset(60, 40),
      ], Colors.white)
      ..fill(const Rect.fromLTWH(42, 36, 19, 16), Colors.white, radius: 6)
      ..dot(const Offset(48, 43), 1.5, Neon.night)
      ..dot(const Offset(55, 43), 1.5, Neon.night);
  }

  void _chat(_Pen p) {
    p
      ..gradDot(const Offset(34, 32), 10)
      ..fill(const Rect.fromLTWH(28.5, 28, 11, 8), Colors.white, radius: 3)
      ..dot(const Offset(31.5, 32), 1.2, Neon.night)
      ..dot(const Offset(36.5, 32), 1.2, Neon.night)
      ..stroke(const Offset(34, 28), const Offset(34, 24.5), 1, Colors.white)
      ..glass(const Rect.fromLTWH(48, 20, 72, 24), radius: 8)
      ..edge(const Rect.fromLTWH(48, 20, 72, 24), radius: 8, alpha: 0.25)
      ..words(
        const Rect.fromLTRB(56, 25, 113, 41),
        size: 6.4,
        lines: const [0.9, 0.55],
      )
      ..grad(const Rect.fromLTWH(82, 49, 54, 16), radius: 8)
      ..line(90, 55.5, 36, h: 3, alpha: 0.95)
      ..glass(const Rect.fromLTWH(48, 70, 33, 14), radius: 5)
      ..glass(const Rect.fromLTWH(84, 70, 33, 14), radius: 5)
      ..line(56, 75.8, 17, h: 2.4, alpha: 0.7)
      ..line(92, 75.8, 17, h: 2.4, alpha: 0.7);
  }

  void _data(_Pen p) {
    const r = Rect.fromLTWH(22, 8, 116, 84);
    final faint = Colors.white.withValues(alpha: 0.16);
    p
      ..glass(r, radius: 5)
      ..edge(r, radius: 5, alpha: 0.25);
    for (var i = 0; i < 4; i++) {
      p.stroke(Offset(32, 24 + i * 18), Offset(130, 24 + i * 18), 0.7, faint);
    }
    for (final (i, h) in const [
      18.0, 30.0, 24.0, 42.0, 36.0, 54.0, //
    ].indexed) {
      p.grad(Rect.fromLTWH(35 + i * 16.0, 78 - h, 10, h), radius: 2);
    }
    p.curve(
      Path()
        ..moveTo(40, 54)
        ..lineTo(56, 40)
        ..lineTo(72, 45)
        ..lineTo(88, 28)
        ..lineTo(104, 33)
        ..lineTo(120, 17),
      1.8,
      Colors.white,
    );
    for (final o in const [
      Offset(40, 54),
      Offset(56, 40),
      Offset(72, 45),
      Offset(88, 28),
      Offset(104, 33),
      Offset(120, 17),
    ]) {
      p.dot(o, 2.3, Colors.white);
    }
  }

  void _extension(_Pen p) {
    const r = Rect.fromLTWH(18, 8, 124, 84);
    p
      ..window(r)
      ..line(26, 28, 58, h: 3, alpha: 0.35)
      ..line(26, 36, 46, h: 2.2, alpha: 0.25)
      ..glass(const Rect.fromLTWH(26, 44, 50, 36), radius: 3)
      ..fill(const Rect.fromLTWH(88, 22, 48, 60), Neon.deep, radius: 5)
      ..edge(const Rect.fromLTWH(88, 22, 48, 60), radius: 5, alpha: 0.45)
      // The piece of the puzzle: in the bar and in its panel.
      ..grad(const Rect.fromLTWH(124, 10.5, 7, 7), radius: 1.6)
      ..grad(const Rect.fromLTWH(94, 28, 14, 14), radius: 3)
      ..gradDot(const Offset(108, 35), 3.4)
      ..gradDot(const Offset(101, 28), 3.4)
      ..line(114, 32, 16, h: 2.4, alpha: 0.85)
      ..line(114, 37, 11, h: 2, alpha: 0.4)
      ..line(94, 50, 36, h: 2.2, alpha: 0.4)
      ..line(94, 56, 28, h: 2.2, alpha: 0.4)
      ..grad(const Rect.fromLTWH(94, 66, 36, 10), radius: 4)
      ..line(104, 70, 16, h: 2.2, alpha: 0.95);
  }

  void _terminal(_Pen p) {
    const r = Rect.fromLTWH(20, 10, 120, 80);
    p.window(r);
    const rows = [(0.32, true), (0.62, false), (0.46, false), (0.2, true)];
    for (final (i, (w, prompt)) in rows.indexed) {
      final y = 28.0 + i * 13;
      if (prompt) {
        p.curve(
          Path()
            ..moveTo(28, y)
            ..lineTo(32, y + 3)
            ..lineTo(28, y + 6),
          1.8,
          p.a,
        );
      }
      p.line(prompt ? 38 : 28, y + 1.5, 100 * w, alpha: prompt ? 0.95 : 0.35);
    }
    p.grad(const Rect.fromLTWH(62, 66, 5, 8), radius: 1);
  }

  void _api(_Pen p) {
    final wire = Colors.white.withValues(alpha: 0.4);
    for (final y in const [24.0, 50.0, 76.0]) {
      p
        ..stroke(Offset(80, 50), Offset(130, y), 1.4, wire)
        ..stroke(Offset(80, 50), Offset(30, y), 1.4, wire)
        ..glass(
          Rect.fromCenter(center: Offset(28, y), width: 22, height: 15),
          radius: 4,
        )
        ..line(22, y - 1.2, 12, h: 2.4, alpha: 0.8)
        ..glass(
          Rect.fromCenter(center: Offset(132, y), width: 22, height: 15),
          radius: 4,
        )
        ..line(126, y - 1.2, 12, h: 2.4, alpha: 0.8);
    }
    p
      ..grad(const Rect.fromLTWH(58, 28, 44, 44), radius: 10)
      ..edge(const Rect.fromLTWH(58, 28, 44, 44), radius: 10)
      ..label('{ }', const Offset(80, 49.5), 17);
  }

  void _library(_Pen p) {
    void brick(double x, double y, double w, bool lit) {
      final r = Rect.fromLTWH(x, y, w, 20);
      lit ? p.grad(r, radius: 3) : p.glass(r, radius: 3);
      p.edge(r, radius: 3, alpha: 0.3);
      for (var i = 0; i < w ~/ 16; i++) {
        final stud = Rect.fromLTWH(x + 5 + i * 16, y - 4, 8, 4.5);
        lit ? p.grad(stud, radius: 1.2) : p.glass(stud, radius: 1.2);
      }
    }

    brick(30, 70, 50, false);
    brick(82, 70, 48, true);
    brick(46, 45, 66, true);
    brick(64, 20, 34, false);
  }

  void _native(_Pen p) {
    const r = Rect.fromLTWH(50, 20, 60, 60);
    final pin = Colors.white.withValues(alpha: 0.5);
    for (var i = 0; i < 5; i++) {
      final d = 28.0 + i * 11;
      p
        ..stroke(Offset(38, d), Offset(50, d), 2.4, pin)
        ..stroke(Offset(110, d), Offset(122, d), 2.4, pin)
        ..stroke(Offset(d + 30, 8), Offset(d + 30, 20), 2.4, pin)
        ..stroke(Offset(d + 30, 80), Offset(d + 30, 92), 2.4, pin);
    }
    p
      ..grad(r, radius: 7)
      ..edge(r, radius: 7)
      ..fill(r.deflate(12), Neon.night.withValues(alpha: 0.55), radius: 4)
      ..label('C++', const Offset(80, 50), 14);
  }

  void _free(_Pen p) {
    p.dashed(
      Path()..addRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(38, 10, 84, 80),
          const Radius.circular(8),
        ),
      ),
      1.6,
      Colors.white.withValues(alpha: 0.45),
    );
    p
      ..path(_spark(const Offset(76, 54), 27))
      ..solid(_spark(const Offset(104, 28), 11), Colors.white)
      ..solid(_spark(const Offset(100, 78), 6.5), Neon.lilac);
  }

  /// A four-pointed spark of radius [r].
  static Path _spark(Offset c, double r) {
    final path = Path()..moveTo(c.dx, c.dy - r);
    for (final to in [
      Offset(c.dx + r, c.dy),
      Offset(c.dx, c.dy + r),
      Offset(c.dx - r, c.dy),
      Offset(c.dx, c.dy - r),
    ]) {
      path.quadraticBezierTo(c.dx, c.dy, to.dx, to.dy);
    }
    return path..close();
  }

  void _blank(_Pen p) {
    final folder = Path()
      ..moveTo(40, 78)
      ..lineTo(40, 26)
      ..quadraticBezierTo(40, 20, 46, 20)
      ..lineTo(66, 20)
      ..lineTo(74, 29)
      ..lineTo(114, 29)
      ..quadraticBezierTo(120, 29, 120, 35)
      ..lineTo(120, 78)
      ..quadraticBezierTo(120, 84, 114, 84)
      ..lineTo(46, 84)
      ..quadraticBezierTo(40, 84, 40, 78)
      ..close();
    p.dashed(folder, 1.8, Colors.white.withValues(alpha: 0.6));
    p
      ..gradDot(const Offset(80, 56), 13)
      ..label('+', const Offset(80, 56), 18);
  }

  @override
  bool shouldRepaint(OutcomeArtPainter old) =>
      old.art != art ||
      old.colors != colors ||
      old.aspect != aspect ||
      old.title != title ||
      old.style != style ||
      old.direction != direction;
}

/// The ink on a sheet of paper.
const _ink = Color(0xFF1B1036);

/// The few strokes the drawings are made of.
class _Pen {
  final Canvas canvas;
  final Color a, b;
  final TextStyle style;
  final TextDirection direction;
  final String? title;

  const _Pen(
    this.canvas,
    this.a,
    this.b,
    this.style,
    this.direction,
    this.title,
  );

  RRect _round(Rect r, double radius) =>
      RRect.fromRectAndRadius(r, Radius.circular(radius));

  Paint _gradient(Rect r) => Paint()
    ..shader = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [a, b],
    ).createShader(r);

  void grad(Rect r, {double radius = 0}) =>
      canvas.drawRRect(_round(r, radius), _gradient(r));

  void glass(Rect r, {double radius = 0}) =>
      fill(r, Colors.white.withValues(alpha: 0.12), radius: radius);

  void fill(Rect r, Color color, {double radius = 0}) =>
      canvas.drawRRect(_round(r, radius), Paint()..color = color);

  void oval(Rect r, Color color) => canvas.drawOval(r, Paint()..color = color);

  void edge(Rect r, {double radius = 0, double alpha = 0.35}) =>
      canvas.drawRRect(
        _round(r, radius),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8
          ..color = Colors.white.withValues(alpha: alpha),
      );

  void paper(Rect r) {
    canvas.drawRRect(
      _round(r.translate(0, 2.5), 3),
      Paint()
        ..color = const Color(0x66000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    fill(r, const Color(0xFFF6F2FF), radius: 3);
  }

  void line(
    double x,
    double y,
    double w, {
    double h = 3,
    double alpha = 1,
    Color color = Colors.white,
  }) => fill(
    Rect.fromLTWH(x, y, w, h),
    color.withValues(alpha: alpha),
    radius: h / 2,
  );

  void dot(Offset c, double r, Color color) =>
      canvas.drawCircle(c, r, Paint()..color = color);

  void gradDot(Offset c, double r) =>
      canvas.drawCircle(c, r, _gradient(Rect.fromCircle(center: c, radius: r)));

  void ring(Offset c, double r, double width, Color color) => canvas.drawCircle(
    c,
    r,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..color = color,
  );

  void stroke(Offset from, Offset to, double width, Color color) =>
      canvas.drawLine(
        from,
        to,
        Paint()
          ..strokeWidth = width
          ..strokeCap = StrokeCap.round
          ..color = color,
      );

  void curve(Path path, double width, Color color) => canvas.drawPath(
    path,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color,
  );

  void dashed(Path path, double width, Color color) {
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 8) {
        curve(m.extractPath(d, math.min(d + 4.6, m.length)), width, color);
      }
    }
  }

  void solid(Path path, Color color) =>
      canvas.drawPath(path, Paint()..color = color);

  void path(Path path) => canvas.drawPath(path, _gradient(path.getBounds()));

  void shape(List<Offset> points, Color color) =>
      canvas.drawPath(Path()..addPolygon(points, true), Paint()..color = color);

  void clipped(Rect r, double radius, VoidCallback draw) {
    canvas
      ..save()
      ..clipRRect(_round(r, radius));
    draw();
    canvas.restore();
  }

  void play(Offset c, double r) {
    dot(c, r, Colors.white.withValues(alpha: 0.92));
    shape([
      c.translate(-r * 0.3, -r * 0.46),
      c.translate(r * 0.52, 0),
      c.translate(-r * 0.3, r * 0.46),
    ], Neon.night);
  }

  /// A window with its bar and its three dots.
  void window(Rect r) {
    fill(r, Neon.deep, radius: 5);
    clipped(r, 5, () {
      fill(
        Rect.fromLTWH(r.left, r.top, r.width, 11),
        Colors.white.withValues(alpha: 0.14),
      );
    });
    for (var i = 0; i < 3; i++) {
      dot(
        Offset(r.left + 6 + i * 5, r.top + 5.5),
        1.5,
        Colors.white.withValues(alpha: 0.6),
      );
    }
    edge(r, radius: 5);
  }

  /// Hills and a low sun.
  void landscape(Rect r, double radius) => clipped(r, radius, () {
    grad(r);
    dot(
      Offset(r.right - r.width * 0.3, r.top + r.height * 0.34),
      r.height * 0.14,
      Colors.white.withValues(alpha: 0.9),
    );
    canvas
      ..drawPath(
        Path()
          ..moveTo(r.left, r.bottom)
          ..lineTo(r.left, r.top + r.height * 0.72)
          ..lineTo(r.left + r.width * 0.3, r.top + r.height * 0.42)
          ..lineTo(r.left + r.width * 0.62, r.bottom)
          ..close(),
        Paint()..color = Neon.deep.withValues(alpha: 0.55),
      )
      ..drawPath(
        Path()
          ..moveTo(r.left + r.width * 0.28, r.bottom)
          ..lineTo(r.left + r.width * 0.66, r.top + r.height * 0.58)
          ..lineTo(r.right, r.bottom - r.height * 0.14)
          ..lineTo(r.right, r.bottom)
          ..close(),
        Paint()..color = Neon.night.withValues(alpha: 0.7),
      );
  });

  /// A word set by the drawing itself: a number, a sign.
  void label(String text, Offset center, double size) {
    final t = _text(text, size, Colors.white, 1)..layout();
    t.paint(canvas, center - Offset(t.width / 2, t.height / 2));
    t.dispose();
  }

  /// The project's name in [box], or grey [lines] (each a share of the
  /// width) while it has none.
  void words(
    Rect box, {
    required double size,
    required List<double> lines,
    Color ink = Colors.white,
  }) {
    final said = title?.trim() ?? '';
    if (said.isEmpty) {
      for (final (i, w) in lines.indexed) {
        line(
          box.left,
          box.top + 1 + i * size,
          box.width * w,
          h: size * 0.48,
          alpha: i == 0 ? 0.9 : 0.45,
          color: ink,
        );
      }
      return;
    }
    final t = _text(said, size, ink, (box.height / (size * 1.15)).floor())
      ..layout(maxWidth: box.width);
    t.paint(canvas, box.topLeft);
    t.dispose();
  }

  TextPainter _text(String text, double size, Color color, int maxLines) =>
      TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontFamily: style.fontFamily,
            fontFamilyFallback: style.fontFamilyFallback,
            fontSize: size,
            height: 1.1,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
        textDirection: direction,
        maxLines: math.max(1, maxLines),
        ellipsis: '…',
      );
}
