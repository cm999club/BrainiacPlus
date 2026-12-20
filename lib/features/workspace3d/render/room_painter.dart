import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/rendering.dart';

import '../../dashboard/widgets/hud/hud_theme.dart';
import '../scene/base_room.dart';
import 'room_backdrop.dart';
import 'room_camera.dart';
import 'room_counters.dart';
import 'room_look.dart';

/// La stanza di base: pavimento e tre pareti, aperta davanti.
///
/// È il «guscio» che non cambia mai: quello che l'utente e l'agente
/// aggiungeranno (spec 2026-11-11, M1+) sta dentro questi confini.
class RoomShell {
  /// Metà larghezza (e metà profondità) del pavimento, in metri.
  static const double half = kRoomHalf;

  /// Altezza delle pareti, in metri.
  static const double height = kRoomHeight;

  /// Dove sta il Core: al centro, sospeso.
  static const Vec3 core = kCorePosition;

  /// Lato del riquadro del Core nella stanza, in metri: la sfera col suo
  /// alone (la sfera visibile ne occupa circa la metà).
  static const double coreDiameter = 2.4;

  /// Le facce, ognuna con la normale verso l'interno.
  static const faces = <RoomFace>[
    RoomFace(
      name: 'pavimento',
      normal: Vec3(0, 1, 0),
      corners: [
        Vec3(-half, 0, -half),
        Vec3(half, 0, -half),
        Vec3(half, 0, half),
        Vec3(-half, 0, half),
      ],
    ),
    RoomFace(
      name: 'parete di fondo',
      normal: Vec3(0, 0, 1),
      corners: [
        Vec3(-half, 0, -half),
        Vec3(half, 0, -half),
        Vec3(half, height, -half),
        Vec3(-half, height, -half),
      ],
    ),
    RoomFace(
      name: 'parete sinistra',
      normal: Vec3(1, 0, 0),
      corners: [
        Vec3(-half, 0, half),
        Vec3(-half, 0, -half),
        Vec3(-half, height, -half),
        Vec3(-half, height, half),
      ],
    ),
    RoomFace(
      name: 'parete destra',
      normal: Vec3(-1, 0, 0),
      corners: [
        Vec3(half, 0, -half),
        Vec3(half, 0, half),
        Vec3(half, height, half),
        Vec3(half, height, -half),
      ],
    ),
  ];

  /// Le righe della griglia, un metro l'una, su ogni faccia.
  static List<(Vec3, Vec3)> gridOf(RoomFace face) {
    final c = face.corners;
    final lines = <(Vec3, Vec3)>[];
    // Lati opposti della faccia: c0→c1 e c3→c2 corrono paralleli, c0→c3 e
    // c1→c2 pure. Una riga ogni metro esatto lungo ciascuna coppia, dal
    // primo spigolo: su una parete di 3,2 m le righe stanno a 1, 2 e 3 m,
    // non divise in parti uguali (sarebbero 1,07 e 2,13).
    final along = (c[1] - c[0]).length;
    for (var d = 1.0; d < along - 1e-9; d += 1) {
      final t = d / along;
      lines.add((c[0].lerp(c[1], t), c[3].lerp(c[2], t)));
    }
    final across = (c[3] - c[0]).length;
    for (var d = 1.0; d < across - 1e-9; d += 1) {
      final t = d / across;
      lines.add((c[0].lerp(c[3], t), c[1].lerp(c[2], t)));
    }
    return lines;
  }
}

/// Una faccia piana della stanza.
class RoomFace {
  final String name;
  final Vec3 normal;
  final List<Vec3> corners;

  const RoomFace({
    required this.name,
    required this.normal,
    required this.corners,
  });
}

/// Disegna il guscio della stanza visto da [camera]: vetro sulle facce
/// rivolte alla camera, la griglia di un metro, e sul pavimento l'alone del
/// Core nel colore del suo umore.
///
/// Una stanza convessa vista dall'interno (o dall'apertura) non ha facce
/// che si coprono a vicenda: scartare quelle girate dall'altra parte basta,
/// senza ordinare per profondità.
///
/// La camera arriva da un `ValueListenable` che fa anche da `repaint`: un
/// passo di camera ridipinge la stanza senza ricostruire lo schermo. La
/// griglia di ogni faccia è un solo `Path` (un `drawPath`, non una
/// `drawLine` per riga).
class RoomPainter extends CustomPainter {
  final ValueListenable<OrbitCamera> _camera;

  /// Il colore dell'umore del Core: tinge l'alone sul pavimento.
  final Color glow;

  /// Il tema: il cielo dietro e i colori del guscio. Con «Plancia» la
  /// stanza di prima dei temi.
  final RoomLook look;

  /// Lo sfondo scelto dalla persona per questa stanza: sta al posto del
  /// cielo del tema.
  final ui.Image? background;

  RoomPainter({
    required ValueListenable<OrbitCamera> camera,
    required this.glow,
    this.look = kPlanciaLook,
    this.background,
  }) : _camera = camera,
       super(repaint: camera);

  /// La camera di adesso.
  OrbitCamera get camera => _camera.value;

  @override
  void paint(Canvas canvas, Size size) {
    assert(() {
      RoomCounters.roomPaints++;
      return true;
    }());
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;
    final camera = this.camera;
    if (background case final image?) {
      paintRoomPicture(canvas, size, camera, image);
    } else {
      paintRoomBackdrop(canvas, size, camera, look);
    }

    final floorColor = switch (look.floorArgb) {
      final argb? => Color(argb),
      null => HudTheme.panel.withValues(alpha: 0.85),
    };
    final wallColor = switch (look.wallArgb) {
      final argb? => Color(argb),
      null => HudTheme.panel.withValues(alpha: 0.55),
    };
    final fill = Paint()..style = PaintingStyle.fill;
    final grid = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = switch (look.gridArgb) {
        final argb? => Color(argb),
        null => HudTheme.indigo.withValues(alpha: 0.18),
      };
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = switch (look.edgeArgb) {
        final argb? => Color(argb),
        null => HudTheme.violetSoft.withValues(alpha: 0.35),
      };

    for (final face in RoomShell.faces) {
      if (!camera.faces(face.corners.first, face.normal)) continue;
      final poly = _project(camera, face.corners, w, h);
      if (poly == null) continue;
      final isFloor = face.normal.y > 0;
      fill.color = isFloor ? floorColor : wallColor;
      canvas.drawPath(poly, fill);
      final lines = Path();
      var any = false;
      for (final (a, b) in RoomShell.gridOf(face)) {
        any = _segment(camera, lines, a, b, w, h) || any;
      }
      if (any) canvas.drawPath(lines, grid);
      canvas.drawPath(poly, edge);
    }

    _halo(camera, canvas, w, h);
  }

  /// L'alone del Core sul pavimento: un cerchio di 1,4 m proiettato.
  void _halo(OrbitCamera camera, Canvas canvas, double w, double h) {
    const segments = 48;
    const radius = 1.4;
    final ring = [
      for (var i = 0; i < segments; i++)
        Vec3(
          radius * math.cos(2 * math.pi * i / segments),
          0.01,
          radius * math.sin(2 * math.pi * i / segments),
        ),
    ];
    final path = _project(camera, ring, w, h);
    final o = camera.project(const Vec3(0, 0.01, 0), w, h);
    final ax = camera.project(const Vec3(radius, 0.01, 0), w, h);
    final az = camera.project(const Vec3(0, 0.01, radius), w, h);
    if (path == null || o == null || ax == null || az == null) return;
    // Il gradiente si stende sul pavimento, non sullo schermo: il cerchio
    // unitario va sull'ellisse proiettata (assi verso x e z del pavimento,
    // centro sul punto sotto il Core). Così sfuma fino a zero sul bordo in
    // ogni direzione, invece di lasciare una lente dai bordi netti.
    final floor = Float64List.fromList([
      ax.x - o.x, ax.y - o.y, 0, 0, //
      az.x - o.x, az.y - o.y, 0, 0, //
      0, 0, 1, 0, //
      o.x, o.y, 0, 1,
    ]);
    final paint = Paint()
      ..shader = ui.Gradient.radial(
        Offset.zero,
        1,
        [glow.withValues(alpha: 0.35), glow.withValues(alpha: 0)],
        null,
        TileMode.clamp,
        floor,
      );
    canvas.drawPath(path, paint);
  }

  static Path? _project(
    OrbitCamera camera,
    List<Vec3> points,
    double w,
    double h,
  ) {
    final clipped = clipToNear([for (final p in points) camera.toView(p)]);
    if (clipped.length < 3) return null;
    final path = Path();
    for (var i = 0; i < clipped.length; i++) {
      final s = camera.projectView(clipped[i], w, h)!;
      i == 0 ? path.moveTo(s.x, s.y) : path.lineTo(s.x, s.y);
    }
    return path..close();
  }

  /// Aggiunge a [path] il segmento [a]–[b], tagliato al piano vicino; false
  /// se sta tutto dietro la camera.
  static bool _segment(
    OrbitCamera camera,
    Path path,
    Vec3 a,
    Vec3 b,
    double w,
    double h,
  ) {
    final seg = clipSegmentToNear(camera.toView(a), camera.toView(b));
    if (seg == null) return false;
    final sa = camera.projectView(seg.$1, w, h)!;
    final sb = camera.projectView(seg.$2, w, h)!;
    path
      ..moveTo(sa.x, sa.y)
      ..lineTo(sb.x, sb.y);
    return true;
  }

  /// La camera ridipinge da sé ([repaint]): qui conta solo se cambia da
  /// dove arriva, o l'umore.
  @override
  bool shouldRepaint(RoomPainter old) =>
      !identical(old._camera, _camera) ||
      old.glow != glow ||
      !identical(old.look, look) ||
      !identical(old.background, background);
}
