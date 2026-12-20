import 'dart:typed_data';

import 'package:brainiac_plus/features/workspace3d/assets/glb_reader.dart';
import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:flutter_test/flutter_test.dart';

import 'glb_fixtures.dart';

GlbModel _triangle({
  Float32List? uvs,
  int? texture,
  int argb = 0xFFFFFFFF,
  Uint32List? colors,
}) => GlbModel(
  parts: [
    MeshPart(
      positions: Float32List.fromList([0, 0, 0, 1, 0, 0, 0, 1, 0]),
      indices: Uint32List.fromList([0, 1, 2]),
      argb: argb,
      colors: colors,
      uvs: uvs,
      texture: texture,
    ),
  ],
  min: Vec3.zero,
  max: const Vec3(1, 1, 0),
);

/// Una griglia piana di [n] × [n] quadrati, due triangoli l'uno, larga 1.
GlbModel _sheet(int n, {bool colours = false}) {
  final side = n + 1;
  final pos = Float32List(3 * side * side);
  final colors = colours ? Uint32List(side * side) : null;
  for (var y = 0; y < side; y++) {
    for (var x = 0; x < side; x++) {
      final i = y * side + x;
      pos[3 * i] = x / n;
      pos[3 * i + 1] = y / n;
      // Un po' di rilievo: il foglio ha un volume.
      pos[3 * i + 2] = (x + y).isEven ? 0 : 0.01;
      colors?[i] = x < side ~/ 2 ? 0xFFFF0000 : 0xFF0000FF;
    }
  }
  final idx = Uint32List(6 * n * n);
  var k = 0;
  for (var y = 0; y < n; y++) {
    for (var x = 0; x < n; x++) {
      final a = y * side + x, b = a + 1, c = a + side, d = c + 1;
      idx.setAll(k, [a, b, c, b, d, c]);
      k += 6;
    }
  }
  return GlbModel(
    parts: [
      MeshPart(positions: pos, indices: idx, argb: 0xFFFFFFFF, colors: colors),
    ],
    min: Vec3.zero,
    max: const Vec3(1, 1, 0.01),
  );
}

void main() {
  // Una texture 2 × 2: rosso, verde / blu, grigio a metà.
  final texture = TexturePixels(
    2,
    2,
    Uint8List.fromList([
      255, 0, 0, 255, 0, 255, 0, 255, //
      0, 0, 255, 255, 128, 128, 128, 255,
    ]),
  );

  group('texture', () {
    test('il colore della texture finisce sui vertici', () {
      final m = finishModel(
        _triangle(
          uvs: Float32List.fromList([0.1, 0.1, 0.9, 0.1, 0.1, 0.9]),
          texture: 0,
        ),
        textures: {0: texture},
      );
      final part = m.parts.single;
      expect(part.colors, [0xFFFF0000, 0xFF00FF00, 0xFF0000FF]);
      expect(part.uvs, isNull);
      expect(part.texture, isNull);
      expect(m.images, isEmpty);
    });

    test('fuori da 0-1 la texture si ripete', () {
      final m = finishModel(
        _triangle(
          uvs: Float32List.fromList([1.1, -0.9, 2.9, 5.1, -0.9, 0.9]),
          texture: 0,
        ),
        textures: {0: texture},
      );
      expect(m.parts.single.colors, [0xFFFF0000, 0xFF00FF00, 0xFF0000FF]);
    });

    test('si moltiplica per il colore base e tiene la sua alfa', () {
      final m = finishModel(
        _triangle(
          uvs: Float32List.fromList([0.9, 0.9, 0.9, 0.9, 0.1, 0.1]),
          texture: 0,
          argb: 0x80FF8000,
        ),
        textures: {0: texture},
      );
      expect(m.parts.single.colors, [0x80804000, 0x80804000, 0x80FF0000]);
    });

    test('si moltiplica per i colori dei vertici', () {
      final m = finishModel(
        _triangle(
          uvs: Float32List.fromList([0.9, 0.9, 0.9, 0.9, 0.9, 0.9]),
          texture: 0,
          colors: Uint32List.fromList([0xFFFFFFFF, 0xFFFF0000, 0xFF000000]),
        ),
        textures: {0: texture},
      );
      expect(m.parts.single.colors, [0xFF808080, 0xFF800000, 0xFF000000]);
    });

    test('un\'immagine che manca lascia il colore base', () {
      final m = finishModel(
        _triangle(
          uvs: Float32List.fromList([0, 0, 1, 0, 0, 1]),
          texture: 3,
          argb: 0xFF112233,
        ),
        textures: {0: texture},
      );
      final part = m.parts.single;
      expect(part.colors, isNull);
      expect(part.argb, 0xFF112233);
      expect(part.uvs, isNull);
    });
  });

  group('modelli pesanti', () {
    test('sotto il tetto il modello resta com\'è', () {
      final raw = _sheet(20);
      final m = finishModel(raw);
      expect(m.triangles, 800);
      expect(m.simplified, isFalse);
      expect(m.sourceTriangles, 800);
      expect(m.parts.single.positions, same(raw.parts.single.positions));
    });

    test('sopra il tetto si semplifica e tiene misure e colori', () {
      final raw = _sheet(200, colours: true);
      expect(raw.triangles, 80000);
      final m = finishModel(raw);
      expect(m.triangles, lessThanOrEqualTo(kMaxModelTriangles));
      // Non butta via più del necessario.
      expect(m.triangles, greaterThan(kMaxModelTriangles ~/ 4));
      expect(m.simplified, isTrue);
      expect(m.sourceTriangles, 80000);
      expect(m.size.x, closeTo(1, 0.05));
      expect(m.size.y, closeTo(1, 0.05));
      final part = m.parts.single;
      for (final i in part.indices) {
        expect(i, lessThan(part.positions.length ~/ 3));
      }
      // I due colori restano: rosso a sinistra, blu a destra.
      final colors = part.colors!;
      var red = 0, blue = 0;
      for (var i = 0; i < colors.length; i++) {
        final x = part.positions[3 * i];
        if (x < 0.4) {
          expect(colors[i], 0xFFFF0000);
          red++;
        } else if (x > 0.6) {
          expect(colors[i], 0xFF0000FF);
          blue++;
        }
      }
      expect(red, greaterThan(100));
      expect(blue, greaterThan(100));
    });

    test('il tetto si può scegliere', () {
      final m = finishModel(_sheet(60), maxTriangles: 500);
      expect(m.triangles, lessThanOrEqualTo(500));
      expect(m.triangles, greaterThan(100));
    });

    test('i vertici che nessuno usa si tolgono', () {
      final pos = Float32List(3 * 70000);
      pos.setAll(3 * 69997, [0, 0, 0, 1, 0, 0, 0, 1, 0]);
      final m = finishModel(
        GlbModel(
          parts: [
            MeshPart(
              positions: pos,
              indices: Uint32List.fromList([69997, 69998, 69999]),
              argb: 0xFFFFFFFF,
            ),
          ],
          min: Vec3.zero,
          max: const Vec3(1, 1, 0),
        ),
      );
      expect(m.parts.single.positions.length, 9);
      expect(m.parts.single.indices, [0, 1, 2]);
    });

    test('un modello di cui non resta niente è rifiutato', () {
      final pos = Float32List.fromList([0, 0, 0, 1, 0, 0, 0, 1, 0]);
      final raw = GlbModel(
        parts: [
          MeshPart(
            positions: pos,
            // Tanti triangoli, tutti sullo stesso punto.
            indices: Uint32List(3 * (kMaxModelTriangles + 1)),
            argb: 0xFFFFFFFF,
          ),
        ],
        min: Vec3.zero,
        max: const Vec3(1, 1, 0),
      );
      expect(
        () => finishModel(raw),
        throwsA(
          isA<AssetFormatException>().having(
            (e) => e.message,
            'message',
            contains('non ha triangoli'),
          ),
        ),
      );
    });
  });

  group('il lettore porta fuori la texture', () {
    Uint8List textured({
      List<int> image = const [0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4],
      Map<String, Object?> material = const {},
    }) {
      final pos = Float32List.fromList([0, 0, 0, 1, 0, 0, 0, 1, 0]);
      final uv = Float32List.fromList([0, 0, 1, 0, 0, 1]);
      final bin = Uint8List.fromList([
        ...pos.buffer.asUint8List(),
        ...uv.buffer.asUint8List(),
        ...image,
      ]);
      return buildGlb({
        'asset': {'version': '2.0'},
        'nodes': [
          {'mesh': 0},
        ],
        'meshes': [
          {
            'primitives': [
              {
                'attributes': {'POSITION': 0, 'TEXCOORD_0': 1},
                'material': 0,
              },
            ],
          },
        ],
        'materials': [
          {
            'pbrMetallicRoughness': {
              'baseColorTexture': {'index': 0},
              ...material,
            },
          },
        ],
        'textures': [
          {'source': 0},
        ],
        'images': [
          {'bufferView': 2, 'mimeType': 'image/png'},
        ],
        'buffers': [
          {'byteLength': bin.length},
        ],
        'bufferViews': [
          {'buffer': 0, 'byteOffset': 0, 'byteLength': 36},
          {'buffer': 0, 'byteOffset': 36, 'byteLength': 24},
          {'buffer': 0, 'byteOffset': 60, 'byteLength': image.length},
        ],
        'accessors': [
          {'bufferView': 0, 'componentType': 5126, 'count': 3, 'type': 'VEC3'},
          {'bufferView': 1, 'componentType': 5126, 'count': 3, 'type': 'VEC2'},
        ],
      }, bin);
    }

    test('coordinate, immagine e bianco sotto', () {
      final raw = readGlbRaw(textured());
      final part = raw.parts.single;
      expect(part.uvs, [0, 0, 1, 0, 0, 1]);
      expect(part.texture, 0);
      expect(part.argb, 0xFFFFFFFF);
      expect(raw.images.single, [0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4]);
    });

    test('il colore base del materiale resta sotto la texture', () {
      final raw = readGlbRaw(
        textured(
          material: {
            'baseColorFactor': [1, 0, 0, 1],
          },
        ),
      );
      expect(raw.parts.single.argb, 0xFFFF0000);
    });

    test('un\'immagine che non è PNG né JPEG si ignora', () {
      final raw = readGlbRaw(textured(image: List.filled(8, 7)));
      expect(raw.images, isEmpty);
      expect(raw.parts.single.uvs, isNull);
      expect(raw.parts.single.texture, isNull);
    });

    test('readGlb dà un modello pronto, senza coordinate', () {
      final m = readGlb(textured());
      expect(m.images, isEmpty);
      expect(m.parts.single.uvs, isNull);
    });
  });
}
