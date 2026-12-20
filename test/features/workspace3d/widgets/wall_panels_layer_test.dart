import 'package:brainiac_plus/features/workspace3d/widgets/wall_panels_layer.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Offset _through(Matrix4 m, double x, double y) {
  final s = m.storage;
  final w = s[3] * x + s[7] * y + s[15];
  return Offset(
    (s[0] * x + s[4] * y + s[12]) / w,
    (s[1] * x + s[5] * y + s[13]) / w,
  );
}

void main() {
  const size = Size(480, 288);

  void lands(List<Offset> quad) {
    final m = quadTransform(size, quad)!;
    final corners = [
      Offset.zero,
      Offset(size.width, 0),
      Offset(size.width, size.height),
      Offset(0, size.height),
    ];
    for (var i = 0; i < 4; i++) {
      final at = _through(m, corners[i].dx, corners[i].dy);
      expect(at.dx, closeTo(quad[i].dx, 1e-6));
      expect(at.dy, closeTo(quad[i].dy, 1e-6));
    }
  }

  test('ogni angolo del pannello cade sul suo punto', () {
    // Dritto: solo scala e spostamento.
    lands(const [
      Offset(100, 50),
      Offset(340, 50),
      Offset(340, 194),
      Offset(100, 194),
    ]);
    // Di lato: il lato lontano è più corto.
    lands(const [
      Offset(40, 60),
      Offset(200, 110),
      Offset(200, 230),
      Offset(40, 300),
    ]);
    lands(const [
      Offset(900, 120),
      Offset(1100, 40),
      Offset(1100, 420),
      Offset(900, 330),
    ]);
  });

  test('un quadrilatero che non si può disegnare: niente matrice', () {
    expect(quadTransform(size, const [Offset.zero, Offset(1, 1)]), isNull);
    expect(quadTransform(Size.zero, List.filled(4, Offset.zero)), isNull);
    // Tutti sulla stessa riga.
    expect(
      quadTransform(size, const [
        Offset(0, 0),
        Offset(10, 0),
        Offset(20, 0),
        Offset(30, 0),
      ]),
      isNull,
    );
    expect(
      quadTransform(size, const [
        Offset(0, 0),
        Offset(double.nan, 0),
        Offset(20, 10),
        Offset(0, 10),
      ]),
      isNull,
    );
  });
}
