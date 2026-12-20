/// Vettori in metri per la stanza 3D, in Dart puro: li usano la scena
/// (posizioni, misure) e il disegno (camera, proiezione).
library;

import 'dart:math' as math;

/// Un punto (o una direzione) nello spazio della stanza, in metri.
class Vec3 {
  final double x;
  final double y;
  final double z;

  const Vec3(this.x, this.y, this.z);

  static const zero = Vec3(0, 0, 0);

  Vec3 operator +(Vec3 o) => Vec3(x + o.x, y + o.y, z + o.z);
  Vec3 operator -(Vec3 o) => Vec3(x - o.x, y - o.y, z - o.z);
  Vec3 operator *(double k) => Vec3(x * k, y * k, z * k);

  double dot(Vec3 o) => x * o.x + y * o.y + z * o.z;

  Vec3 cross(Vec3 o) =>
      Vec3(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x);

  double get length => math.sqrt(dot(this));

  Vec3 normalized() {
    final l = length;
    return l == 0 ? this : this * (1 / l);
  }

  /// Fra questo punto e [o], alla frazione [t] (0 = qui, 1 = [o]).
  Vec3 lerp(Vec3 o, double t) => this + (o - this) * t;

  /// Ruotato di [angle] radianti attorno all'asse verticale.
  Vec3 rotateY(double angle) {
    final c = math.cos(angle);
    final s = math.sin(angle);
    return Vec3(x * c + z * s, y, -x * s + z * c);
  }

  /// Tutte e tre le coordinate sono numeri finiti.
  bool get isFinite => x.isFinite && y.isFinite && z.isFinite;

  @override
  bool operator ==(Object other) =>
      other is Vec3 && other.x == x && other.y == y && other.z == z;

  @override
  int get hashCode => Object.hash(x, y, z);

  @override
  String toString() => 'Vec3($x, $y, $z)';
}
