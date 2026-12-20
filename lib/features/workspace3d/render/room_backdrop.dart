import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

import 'room_camera.dart';
import 'room_look.dart';

/// Il cielo dietro la stanza: una sfumatura, le nubi e le stelle del tema
/// ([RoomLook]).
///
/// Stelle e nubi stanno infinitamente lontane: girano con la camera ma non
/// si avvicinano, come un cielo vero. Le stelle sono sempre le stesse
/// (seme fisso), in tre grandezze: tre `drawRawPoints` in tutto.

/// Quante stelle ha il cielo.
const kBackdropStars = 1100;

/// Le direzioni delle stelle (3 numeri l'una) e la loro grandezza (0..2).
final ({Float64List dirs, Uint8List size}) _stars = () {
  final random = math.Random(999);
  final dirs = Float64List(3 * kBackdropStars);
  final size = Uint8List(kBackdropStars);
  for (var i = 0; i < kBackdropStars; i++) {
    // Uniformi sulla sfera.
    final y = 2 * random.nextDouble() - 1;
    final a = 2 * math.pi * random.nextDouble();
    final r = math.sqrt(1 - y * y);
    dirs[3 * i] = r * math.cos(a);
    dirs[3 * i + 1] = y;
    dirs[3 * i + 2] = r * math.sin(a);
    final roll = random.nextDouble();
    size[i] = roll < 0.72
        ? 0
        : roll < 0.94
        ? 1
        : 2;
  }
  return (dirs: dirs, size: size);
}();

const _starWidth = [1.4, 2.2, 3.4];
const _starArgb = [0xA6FFFFFF, 0xD9E9E2FF, 0xFFFFFFFF];

/// Dipinge il cielo di [look] visto da [camera] su tutto [size]; niente
/// se il tema non ha un cielo.
void paintRoomBackdrop(
  Canvas canvas,
  Size size,
  OrbitCamera camera,
  RoomLook look,
) {
  final top = look.skyTop, bottom = look.skyBottom;
  if (top == null || bottom == null) return;
  final w = size.width, h = size.height;
  final rect = Offset.zero & size;
  canvas.drawRect(
    rect,
    Paint()
      ..shader = ui.Gradient.linear(Offset.zero, Offset(0, h), [
        Color(top),
        Color(bottom),
      ]),
  );

  // La base della camera, come nel fotogramma: conta solo dove guarda.
  final eye = camera.eye;
  final forward = (camera.target - eye).normalized();
  final right = forward.cross(const Vec3(0, 1, 0)).normalized();
  final up = right.cross(forward);
  final f = camera.focal(h);

  canvas.save();
  canvas.clipRect(rect);
  for (final n in look.nebulae) {
    final d = n.dir.normalized();
    final depth = d.dot(forward);
    if (depth < 0.15) continue;
    final center = Offset(
      w / 2 + d.dot(right) * f / depth,
      h / 2 - d.dot(up) * f / depth,
    );
    final radius = n.spread * f / depth;
    final color = Color(n.argb);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = ui.Gradient.radial(
          center,
          radius,
          [
            color,
            color.withValues(alpha: color.a * 0.45),
            color.withValues(alpha: 0),
          ],
          const [0, 0.45, 1],
        ),
    );
  }

  if (look.stars) {
    final points = [
      for (var s = 0; s < 3; s++) Float32List(2 * kBackdropStars),
    ];
    final counts = [0, 0, 0];
    final dirs = _stars.dirs, sizes = _stars.size;
    for (var i = 0; i < kBackdropStars; i++) {
      final x = dirs[3 * i], y = dirs[3 * i + 1], z = dirs[3 * i + 2];
      final depth = x * forward.x + y * forward.y + z * forward.z;
      if (depth < 0.1) continue;
      final sx = w / 2 + (x * right.x + y * right.y + z * right.z) * f / depth;
      final sy = h / 2 - (x * up.x + y * up.y + z * up.z) * f / depth;
      if (sx < 0 || sx > w || sy < 0 || sy > h) continue;
      final s = sizes[i];
      points[s][2 * counts[s]] = sx;
      points[s][2 * counts[s] + 1] = sy;
      counts[s]++;
    }
    for (var s = 0; s < 3; s++) {
      if (counts[s] == 0) continue;
      canvas.drawRawPoints(
        ui.PointMode.points,
        Float32List.sublistView(points[s], 0, 2 * counts[s]),
        Paint()
          ..color = Color(_starArgb[s])
          ..strokeCap = StrokeCap.round
          ..strokeWidth = _starWidth[s],
      );
    }
  }
  canvas.restore();
}

/// Di quanto lo sfondo è più largo della stanza: il margine che scorre
/// quando la camera gira.
const kPictureParallax = 0.08;

/// Dipinge l'immagine scelta dalla persona dietro la stanza: riempie
/// [size] senza deformarsi (il di più si taglia), scorre un poco con la
/// camera come una cosa lontana, e porta un velo scuro in basso così il
/// pavimento e gli oggetti restano leggibili.
void paintRoomPicture(
  Canvas canvas,
  Size size,
  OrbitCamera camera,
  ui.Image image,
) {
  final w = size.width, h = size.height;
  if (w <= 0 || h <= 0 || image.width <= 0 || image.height <= 0) return;
  final rect = Offset.zero & size;
  final scale =
      (1 + 2 * kPictureParallax) * math.max(w / image.width, h / image.height);
  final dw = image.width * scale, dh = image.height * scale;
  final span = OrbitCamera.maxYaw - OrbitCamera.minYaw;
  final turn = span <= 0
      ? 0.0
      : ((camera.yaw - OrbitCamera.minYaw) / span * 2 - 1).clamp(-1.0, 1.0);
  final dx = (w - dw) / 2 - turn * kPictureParallax * w;
  final dy = (h - dh) / 2;
  canvas.save();
  canvas.clipRect(rect);
  canvas.drawImageRect(
    image,
    Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
    Rect.fromLTWH(dx, dy, dw, dh),
    Paint()..filterQuality = FilterQuality.medium,
  );
  canvas.drawRect(
    rect,
    Paint()
      ..shader = ui.Gradient.linear(Offset.zero, Offset(0, h), const [
        Color(0x33000000),
        Color(0x8C000000),
      ]),
  );
  canvas.restore();
}
