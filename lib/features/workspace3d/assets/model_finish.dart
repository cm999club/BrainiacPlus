/// Da un modello appena letto ([readGlbRaw]) a uno pronto da disegnare, in
/// Dart puro: stende sui vertici il colore delle texture e, se il modello
/// è più pesante di [kMaxModelTriangles], lo semplifica.
///
/// Il disegno della stanza ha facce piatte di un colore solo: una texture
/// diventa il colore di ogni vertice, e il triangolo prende la media dei
/// suoi tre. La semplificazione fonde i vertici vicini (una griglia sulla
/// scatola del modello): tiene la sagoma e i colori, perde i dettagli più
/// piccoli di una cella.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import '../math/vec3.dart';
import 'glb_reader.dart';

/// I pixel di una texture già decodificata: quattro byte per pixel (rosso,
/// verde, blu, alfa), riga per riga dall'alto.
class TexturePixels {
  final int width;
  final int height;
  final Uint8List rgba;

  TexturePixels(this.width, this.height, this.rgba)
    : assert(width > 0 && height > 0 && rgba.length >= 4 * width * height);
}

/// Celle sul lato più lungo della scatola, al massimo: oltre, i vertici
/// fusi sono così pochi che il modello non scende.
const int _kMaxGrid = 1024;

/// Rende [raw] pronto da disegnare: [textures] sono le immagini di
/// [GlbModel.images] già decodificate, per posto nella lista (quelle che
/// mancano lasciano al pezzo il suo colore base). Sopra [maxTriangles] il
/// modello si semplifica fino a starci. Un modello di cui non resta niente
/// è un [AssetFormatException].
GlbModel finishModel(
  GlbModel raw, {
  Map<int, TexturePixels> textures = const {},
  int maxTriangles = kMaxModelTriangles,
}) {
  final source = raw.triangles;
  var parts = [for (final p in raw.parts) _painted(p, textures)];
  final vertices = parts.fold(0, (n, p) => n + p.positions.length ~/ 3);
  if (source > maxTriangles) {
    parts = _simplified(parts, raw.min, raw.max, maxTriangles);
  } else if (vertices > 3 * maxTriangles) {
    // Pochi triangoli ma tanti vertici che nessuno usa: si tolgono.
    parts = [for (final p in parts) _compact(p)];
  }
  parts = [
    for (final p in parts)
      if (p.indices.isNotEmpty) p,
  ];
  if (parts.isEmpty) {
    throw const AssetFormatException(
      'Il modello non ha triangoli da disegnare.',
    );
  }
  var lo = const Vec3(double.infinity, double.infinity, double.infinity);
  var hi = const Vec3(
    double.negativeInfinity,
    double.negativeInfinity,
    double.negativeInfinity,
  );
  for (final p in parts) {
    final pos = p.positions;
    for (final i in p.indices) {
      final x = pos[3 * i], y = pos[3 * i + 1], z = pos[3 * i + 2];
      lo = Vec3(math.min(lo.x, x), math.min(lo.y, y), math.min(lo.z, z));
      hi = Vec3(math.max(hi.x, x), math.max(hi.y, y), math.max(hi.z, z));
    }
  }
  final size = hi - lo;
  if (!size.isFinite || math.max(size.x, math.max(size.y, size.z)) < 1e-6) {
    throw const AssetFormatException(
      'Il modello non ha volume: tutti i punti coincidono.',
    );
  }
  return GlbModel(
    parts: List.unmodifiable(parts),
    min: lo,
    max: hi,
    sourceTriangles: source,
  );
}

/// [p] col colore della sua texture sui vertici, e senza più coordinate.
MeshPart _painted(MeshPart p, Map<int, TexturePixels> textures) {
  final uvs = p.uvs;
  final tex = p.texture == null ? null : textures[p.texture];
  Uint32List? colors = p.colors;
  if (uvs != null && tex != null) {
    final count = p.positions.length ~/ 3;
    final out = Uint32List(count);
    final w = tex.width, h = tex.height, px = tex.rgba;
    for (var i = 0; i < count; i++) {
      // Fuori da 0-1 la texture si ripete, come vuole glTF di suo.
      var u = uvs[2 * i], v = uvs[2 * i + 1];
      u -= u.floorToDouble();
      v -= v.floorToDouble();
      final x = math.min(w - 1, (u * w).floor());
      final y = math.min(h - 1, (v * h).floor());
      final at = 4 * (y * w + x);
      final base = colors == null ? p.argb : colors[i];
      int mul(int shift, int t) =>
          ((((base >> shift) & 0xFF) * t + 127) ~/ 255) << shift;
      // L'alfa resta quella del materiale: la trasparenza della texture
      // non si legge.
      out[i] =
          (base & 0xFF000000) |
          mul(16, px[at]) |
          mul(8, px[at + 1]) |
          mul(0, px[at + 2]);
    }
    colors = out;
  }
  if (identical(colors, p.colors) && uvs == null && p.texture == null) {
    return p;
  }
  return MeshPart(
    positions: p.positions,
    indices: p.indices,
    argb: p.argb,
    doubleSided: p.doubleSided,
    colors: colors,
    emissive: p.emissive,
  );
}

/// [p] coi soli vertici che i suoi triangoli usano.
MeshPart _compact(MeshPart p) {
  final count = p.positions.length ~/ 3;
  final slot = Int32List(count)..fillRange(0, count, -1);
  var used = 0;
  for (final i in p.indices) {
    if (slot[i] < 0) slot[i] = used++;
  }
  if (used == count) return p;
  final pos = Float32List(3 * used);
  final colors = p.colors == null ? null : Uint32List(used);
  for (var i = 0; i < count; i++) {
    final s = slot[i];
    if (s < 0) continue;
    pos[3 * s] = p.positions[3 * i];
    pos[3 * s + 1] = p.positions[3 * i + 1];
    pos[3 * s + 2] = p.positions[3 * i + 2];
    if (colors != null) colors[s] = p.colors![i];
  }
  final idx = Uint32List(p.indices.length);
  for (var i = 0; i < idx.length; i++) {
    idx[i] = slot[p.indices[i]];
  }
  return MeshPart(
    positions: pos,
    indices: idx,
    argb: p.argb,
    doubleSided: p.doubleSided,
    colors: colors,
    emissive: p.emissive,
  );
}

/// La cella di ogni vertice di [p] in una griglia di [n] celle sul lato
/// più lungo della scatola.
Int32List _cells(MeshPart p, Vec3 lo, double cell, int n) {
  final pos = p.positions;
  final count = pos.length ~/ 3;
  final out = Int32List(count);
  int axis(double v, double from) =>
      ((v - from) / cell).floor().clamp(0, n - 1);
  for (var i = 0; i < count; i++) {
    out[i] =
        axis(pos[3 * i], lo.x) +
        n * (axis(pos[3 * i + 1], lo.y) + n * axis(pos[3 * i + 2], lo.z));
  }
  return out;
}

/// I triangoli che restano a [parts] con una griglia di [n] celle: quelli
/// con due vertici nella stessa cella spariscono.
int _left(List<MeshPart> parts, Vec3 lo, double longest, int n) {
  final cell = longest / n;
  var left = 0;
  for (final p in parts) {
    final cells = _cells(p, lo, cell, n);
    final idx = p.indices;
    for (var i = 0; i + 2 < idx.length; i += 3) {
      final a = cells[idx[i]], b = cells[idx[i + 1]], c = cells[idx[i + 2]];
      if (a != b && b != c && a != c) left++;
    }
  }
  return left;
}

List<MeshPart> _simplified(
  List<MeshPart> parts,
  Vec3 lo,
  Vec3 hi,
  int maxTriangles,
) {
  final size = hi - lo;
  final longest = math.max(size.x, math.max(size.y, size.z));
  if (!longest.isFinite || longest < 1e-9) return parts;
  // La griglia più fitta che lascia abbastanza pochi triangoli.
  var low = 1, high = _kMaxGrid;
  while (low < high) {
    final mid = (low + high + 1) ~/ 2;
    if (_left(parts, lo, longest, mid) <= maxTriangles) {
      low = mid;
    } else {
      high = mid - 1;
    }
  }
  var n = low;
  // I triangoli rimasti non scendono sempre con la griglia: l'ultima
  // parola è il conto vero.
  while (n > 1 && _left(parts, lo, longest, n) > maxTriangles) {
    n--;
  }
  final cell = longest / n;
  return [for (final p in parts) _clustered(p, _cells(p, lo, cell, n))];
}

/// [p] coi vertici di ogni cella fusi in uno: posizione e colore medi.
MeshPart _clustered(MeshPart p, Int32List cells) {
  final count = cells.length;
  final slotOf = <int, int>{};
  final slot = Int32List(count);
  for (var i = 0; i < count; i++) {
    slot[i] = slotOf.putIfAbsent(cells[i], () => slotOf.length);
  }
  final used = slotOf.length;
  final sum = Float64List(3 * used);
  final hits = Int32List(used);
  final src = p.colors;
  final tint = src == null ? null : Float64List(4 * used);
  for (var i = 0; i < count; i++) {
    final s = slot[i];
    hits[s]++;
    sum[3 * s] += p.positions[3 * i];
    sum[3 * s + 1] += p.positions[3 * i + 1];
    sum[3 * s + 2] += p.positions[3 * i + 2];
    if (tint != null) {
      final c = src![i];
      tint[4 * s] += (c >> 24) & 0xFF;
      tint[4 * s + 1] += (c >> 16) & 0xFF;
      tint[4 * s + 2] += (c >> 8) & 0xFF;
      tint[4 * s + 3] += c & 0xFF;
    }
  }
  final pos = Float32List(3 * used);
  final colors = tint == null ? null : Uint32List(used);
  for (var s = 0; s < used; s++) {
    final k = hits[s];
    pos[3 * s] = sum[3 * s] / k;
    pos[3 * s + 1] = sum[3 * s + 1] / k;
    pos[3 * s + 2] = sum[3 * s + 2] / k;
    if (colors != null) {
      int ch(int c) => (tint![4 * s + c] / k).round().clamp(0, 255);
      colors[s] = ch(0) << 24 | ch(1) << 16 | ch(2) << 8 | ch(3);
    }
  }
  final idx = <int>[];
  final seen = <int>{};
  final src3 = p.indices;
  for (var i = 0; i + 2 < src3.length; i += 3) {
    final a = slot[src3[i]], b = slot[src3[i + 1]], c = slot[src3[i + 2]];
    if (a == b || b == c || a == c) continue;
    // Lo stesso triangolo due volte (stessi vertici, stesso verso) si
    // disegna una volta.
    final first = math.min(a, math.min(b, c));
    final (x, y, z) = first == a
        ? (a, b, c)
        : first == b
        ? (b, c, a)
        : (c, a, b);
    if (!seen.add((x * used + y) * used + z)) continue;
    idx.addAll([a, b, c]);
  }
  return MeshPart(
    positions: pos,
    indices: Uint32List.fromList(idx),
    argb: p.argb,
    doubleSided: p.doubleSided,
    colors: colors,
    emissive: p.emissive,
  );
}
