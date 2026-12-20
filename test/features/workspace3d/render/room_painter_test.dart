import 'package:brainiac_plus/features/workspace3d/render/room_camera.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_painter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// Un `Canvas` che conta: righe, percorsi e, fra i percorsi, quelli della
/// griglia (tratto sottile da 1 px).
class _Recording implements Canvas {
  int lines = 0;
  int paths = 0;
  int gridPaths = 0;

  @override
  void drawLine(Offset p1, Offset p2, Paint paint) => lines++;

  @override
  void drawPath(Path path, Paint paint) {
    paths++;
    if (paint.style == PaintingStyle.stroke && paint.strokeWidth == 1) {
      gridPaths++;
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  /// Le facce che [camera] vede.
  int visibleFaces(OrbitCamera camera) => RoomShell.faces
      .where((f) => camera.faces(f.corners.first, f.normal))
      .length;

  for (final (name, camera) in [
    ('Home', OrbitCamera.home),
    ('girata', OrbitCamera.home.orbit(1, 0)),
    ('dall\'alto', OrbitCamera.home.orbit(0, 0.6)),
    ('vicina', OrbitCamera.home.zoom(0.5)),
  ]) {
    test('la stanza da $name: nessuna drawLine, al più un percorso di '
        'griglia per faccia visibile', () {
      final canvas = _Recording();
      RoomPainter(
        camera: ValueNotifier(camera),
        glow: Colors.indigo,
      ).paint(canvas, const Size(1280, 720));
      expect(canvas.lines, 0);
      expect(canvas.gridPaths, greaterThan(0));
      expect(canvas.gridPaths, lessThanOrEqualTo(visibleFaces(camera)));
    });
  }

  test('la camera ridipinge da sé: shouldRepaint guarda solo da dove '
      'arriva e l\'umore', () {
    final view = ValueNotifier(OrbitCamera.home);
    final a = RoomPainter(camera: view, glow: Colors.indigo);
    view.value = OrbitCamera.home.orbit(0.3, 0);
    expect(a.camera, view.value);
    expect(
      RoomPainter(camera: view, glow: Colors.indigo).shouldRepaint(a),
      isFalse,
    );
    expect(
      RoomPainter(camera: view, glow: Colors.amber).shouldRepaint(a),
      isTrue,
    );
    expect(
      RoomPainter(
        camera: ValueNotifier(OrbitCamera.home),
        glow: Colors.indigo,
      ).shouldRepaint(a),
      isTrue,
    );
  });

  test('un passo di camera chiede un repaint', () {
    final view = ValueNotifier(OrbitCamera.home);
    final painter = RoomPainter(camera: view, glow: Colors.indigo);
    var asked = 0;
    void listener() => asked++;
    painter.addListener(listener);
    view.value = OrbitCamera.home.orbit(0.08, 0);
    expect(asked, 1);
    painter.removeListener(listener);
  });
}
