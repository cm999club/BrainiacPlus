import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/rendering.dart';

import '../../dashboard/widgets/hud/hud_theme.dart';
import '../scene/validator.dart';
import 'room_camera.dart';

/// Il contorno dell'oggetto scelto: gli spigoli della sua scatola, in
/// accento, sopra tutto. Lo spigolo che passa dietro la camera si taglia.
/// La camera arriva da un `ValueListenable` che fa da `repaint`.
class SelectionPainter extends CustomPainter {
  final ValueListenable<OrbitCamera> _camera;
  final Aabb box;

  /// L'oggetto non può stare dove lo si sta trascinando: contorno rosso.
  final bool invalid;

  SelectionPainter({
    required ValueListenable<OrbitCamera> camera,
    required this.box,
    this.invalid = false,
  }) : _camera = camera,
       super(repaint: camera);

  /// La camera di adesso.
  OrbitCamera get camera => _camera.value;

  @override
  void paint(Canvas canvas, Size size) {
    final camera = this.camera;
    final lo = box.min, hi = box.max;
    Vec3 corner(int i) => Vec3(
      i & 1 == 0 ? lo.x : hi.x,
      i & 2 == 0 ? lo.y : hi.y,
      i & 4 == 0 ? lo.z : hi.z,
    );
    final paint = Paint()
      ..color = invalid ? HudTheme.danger : HudTheme.accent
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    for (var a = 0; a < 8; a++) {
      for (final bit in const [1, 2, 4]) {
        if (a & bit != 0) continue;
        final seg = clipSegmentToNear(
          camera.toView(corner(a)),
          camera.toView(corner(a | bit)),
        );
        if (seg == null) continue;
        final p = camera.projectView(seg.$1, size.width, size.height)!;
        final q = camera.projectView(seg.$2, size.width, size.height)!;
        canvas.drawLine(Offset(p.x, p.y), Offset(q.x, q.y), paint);
      }
    }
  }

  @override
  bool shouldRepaint(SelectionPainter old) =>
      !identical(old._camera, _camera) ||
      old.invalid != invalid ||
      old.box.min != box.min ||
      old.box.max != box.max;
}
