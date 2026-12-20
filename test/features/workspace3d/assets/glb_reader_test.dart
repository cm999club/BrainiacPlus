import 'dart:typed_data';

import 'package:brainiac_plus/features/workspace3d/assets/glb_reader.dart';
import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:flutter_test/flutter_test.dart';

import 'glb_fixtures.dart';

Matcher rejects(String fragment) => throwsA(
  isA<AssetFormatException>().having(
    (e) => e.message,
    'message',
    contains(fragment),
  ),
);

List<Object?> listOf(Map<String, Object?> json, String key) =>
    json[key]! as List<Object?>;

Map<String, Object?> itemOf(Map<String, Object?> json, String key, int i) =>
    (listOf(json, key)[i]! as Map).cast<String, Object?>();

void main() {
  test('un cubo: 12 triangoli, misure, colore, posto del nodo', () {
    final m = readGlb(cubeGlb(side: 2, cx: 1, cy: 1));
    expect(m.triangles, 12);
    expect(m.min, const Vec3(0, 0, -1));
    expect(m.max, const Vec3(2, 2, 1));
    expect(m.size, const Vec3(2, 2, 2));
    expect(m.parts.single.argb, 0xFFFF0000);
    expect(m.parts.single.doubleSided, isFalse);
  });

  test('la scala e la rotazione dei nodi, e i figli', () {
    final m = readGlb(
      cubeGlb(
        extra: (j) {
          j['nodes'] = [
            {
              'children': [1],
              'scale': [2, 1, 1],
            },
            {
              'mesh': 0,
              // 90° attorno a y: x diventa -z.
              'rotation': [0, 0.7071067811865476, 0, 0.7071067811865476],
            },
          ];
        },
      ),
    );
    expect(m.size.x, closeTo(2, 1e-5));
    expect(m.size.z, closeTo(1, 1e-5));
  });

  test('senza indici: tre vertici per triangolo', () {
    final m = readGlb(
      cubeGlb(
        extra: (j) {
          final prim =
              ((itemOf(j, 'meshes', 0)['primitives']! as List)[0] as Map);
          prim.remove('indices');
        },
      ),
    );
    // 8 vertici → 2 triangoli (gli ultimi 2 avanzano).
    expect(m.triangles, 2);
  });

  test('non un glb, versione sbagliata, troncato', () {
    expect(() => readGlb(Uint8List(40)), rejects('Non è un file .glb'));
    expect(() => readGlb(Uint8List(4)), rejects('troppo corto'));
    final bad = cubeGlb();
    ByteData.sublistView(bad).setUint32(4, 1, Endian.little);
    expect(() => readGlb(bad), rejects('versione 1'));
    final cut = cubeGlb();
    expect(
      () => readGlb(Uint8List.sublistView(cut, 0, cut.length - 10)),
      rejects('troncato'),
    );
  });

  test('troppo grande', () {
    expect(
      () => readGlb(Uint8List(kMaxGlbBytes + 1)),
      rejects('al massimo 32 MB'),
    );
  });

  test('file esterni e estensioni richieste: no', () {
    expect(
      () => readGlb(
        cubeGlb(extra: (j) => itemOf(j, 'buffers', 0)['uri'] = 'x.bin'),
      ),
      rejects('file esterno'),
    );
    expect(
      () => readGlb(
        cubeGlb(
          extra: (j) => j['images'] = [
            {'uri': 'https://example.com/a.png'},
          ],
        ),
      ),
      rejects('immagine'),
    );
    expect(
      () => readGlb(
        cubeGlb(
          extra: (j) =>
              j['extensionsRequired'] = ['KHR_draco_mesh_compression'],
        ),
      ),
      rejects('senza compressione'),
    );
  });

  test('letture fuori dal buffer: rifiutate', () {
    expect(
      () => readGlb(
        cubeGlb(
          extra: (j) => itemOf(j, 'bufferViews', 0)['byteLength'] = 99999,
        ),
      ),
      rejects('esce dal buffer'),
    );
    expect(
      () => readGlb(
        cubeGlb(extra: (j) => itemOf(j, 'accessors', 0)['count'] = 9),
      ),
      rejects('esce dal suo bufferView'),
    );
    expect(
      () => readGlb(
        cubeGlb(extra: (j) => itemOf(j, 'bufferViews', 0)['byteStride'] = 4),
      ),
      rejects('byteStride'),
    );
    expect(
      () => readGlb(
        cubeGlb(extra: (j) => itemOf(j, 'accessors', 1)['bufferView'] = 7),
      ),
      rejects('non esiste'),
    );
    expect(
      () => readGlb(
        cubeGlb(extra: (j) => itemOf(j, 'accessors', 0)['sparse'] = {}),
      ),
      rejects('sparse'),
    );
    expect(
      () => readGlb(
        cubeGlb(extra: (j) => itemOf(j, 'accessors', 0)['byteOffset'] = -4),
      ),
      rejects('intero ≥ 0'),
    );
  });

  test('indici oltre i vertici: rifiutati', () {
    final bytes = cubeGlb();
    // Il primo indice sta subito dopo le 8 posizioni (96 byte) nel BIN.
    final data = ByteData.sublistView(bytes);
    final jsonLen = data.getUint32(12, Endian.little);
    final binStart = 20 + jsonLen + 8;
    data.setUint16(binStart + 96, 200, Endian.little);
    expect(() => readGlb(bytes), rejects('vertice che non c\'è'));
  });

  test('nodi in ciclo o troppo profondi: rifiutati', () {
    expect(
      () => readGlb(
        cubeGlb(
          extra: (j) {
            j['nodes'] = [
              {
                'mesh': 0,
                'children': [1],
              },
              {
                'children': [0],
              },
            ];
          },
        ),
      ),
      rejects('due volte'),
    );
    expect(
      () => readGlb(
        cubeGlb(
          extra: (j) {
            j['nodes'] = [
              for (var i = 0; i < 40; i++)
                {
                  if (i < 39) 'children': [i + 1],
                  if (i == 39) 'mesh': 0,
                },
            ];
          },
        ),
      ),
      rejects('profondo'),
    );
  });

  test('numeri non finiti e modelli senza volume', () {
    expect(
      () => readGlb(
        cubeGlb(extra: (j) => itemOf(j, 'nodes', 0)['scale'] = [0, 0, 0]),
      ),
      rejects('non ha volume'),
    );
    final bytes = cubeGlb();
    final data = ByteData.sublistView(bytes);
    final jsonLen = data.getUint32(12, Endian.little);
    data.setFloat32(20 + jsonLen + 8, double.nan, Endian.little);
    expect(() => readGlb(bytes), rejects('non è un numero finito'));
  });

  test('troppi triangoli: rifiutato con il consiglio', () {
    // Tre vertici e 21 000 triangoli di indici.
    final pos = Float32List.fromList([0, 0, 0, 1, 0, 0, 0, 1, 0]);
    const indexCount = 3 * (kMaxReadTriangles + 1);
    final bin = Uint8List.fromList([
      ...pos.buffer.asUint8List(),
      ...Uint8List(indexCount * 2),
    ]);
    final glb = buildGlb({
      'asset': {'version': '2.0'},
      'nodes': [
        {'mesh': 0},
      ],
      'meshes': [
        {
          'primitives': [
            {
              'attributes': {'POSITION': 0},
              'indices': 1,
            },
          ],
        },
      ],
      'buffers': [
        {'byteLength': bin.length},
      ],
      'bufferViews': [
        {'buffer': 0, 'byteOffset': 0, 'byteLength': 36},
        {'buffer': 0, 'byteOffset': 36, 'byteLength': indexCount * 2},
      ],
      'accessors': [
        {'bufferView': 0, 'componentType': 5126, 'count': 3, 'type': 'VEC3'},
        {
          'bufferView': 1,
          'componentType': 5123,
          'count': indexCount,
          'type': 'SCALAR',
        },
      ],
    }, bin);
    expect(() => readGlb(glb), rejects('Decimate'));
  });

  test('punti e linee si saltano; niente triangoli = errore', () {
    expect(
      () => readGlb(
        cubeGlb(
          extra: (j) {
            final prim =
                ((itemOf(j, 'meshes', 0)['primitives']! as List)[0] as Map);
            prim['mode'] = 1;
          },
        ),
      ),
      rejects('non ha triangoli'),
    );
  });

  test('tante primitive vuote: rifiutate subito, non lette una per una', () {
    final watch = Stopwatch()..start();
    expect(
      () => readGlb(
        cubeGlb(
          extra: (j) {
            j['accessors'] = [
              ...listOf(j, 'accessors'),
              {
                'bufferView': 1,
                'componentType': 5123,
                'count': 0,
                'type': 'SCALAR',
              },
            ];
            final mesh = itemOf(j, 'meshes', 0);
            mesh['primitives'] = [
              for (var i = 0; i < 5000; i++)
                {
                  'attributes': {'POSITION': 0},
                  'indices': 2,
                },
            ];
          },
        ),
      ),
      rejects('primitive'),
    );
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
  });

  test('figli ripetuti all\'infinito: rifiutati senza riempire la memoria', () {
    expect(
      () => readGlb(
        cubeGlb(
          extra: (j) {
            j['nodes'] = [
              {'mesh': 0},
              {'children': List.filled(100000, 0)},
            ];
            j['scenes'] = [
              {
                'nodes': [1],
              },
            ];
          },
        ),
      ),
      rejects('troppi figli'),
    );
    expect(
      () => readGlb(
        cubeGlb(
          extra: (j) {
            j['nodes'] = [
              {'mesh': 0},
              {
                'children': [0, 0],
              },
            ];
            j.remove('scenes');
            j.remove('scene');
          },
        ),
      ),
      rejects('albero è rotto'),
    );
  });
  group('i materiali del file', () {
    Map<String, Object?> material(Map<String, Object?> json) =>
        itemOf(json, 'materials', 0);

    test('senza «alphaMode» (opaco) l\'alfa del colore base non conta', () {
      final m = readGlb(cubeGlb(color: const [0, 1, 0, 0.25]));
      expect(m.parts.single.argb, 0xFF00FF00);
    });

    test('«BLEND» tiene l\'alfa', () {
      final m = readGlb(
        cubeGlb(
          color: const [0, 1, 0, 0.5],
          extra: (j) => material(j)['alphaMode'] = 'BLEND',
        ),
      );
      expect(m.parts.single.argb, 0x8000FF00);
    });

    test('«MASK»: sopra la soglia pieno, sotto il pezzo non c\'è', () {
      final over = readGlb(
        cubeGlb(
          color: const [0, 1, 0, 0.6],
          extra: (j) => material(j)['alphaMode'] = 'MASK',
        ),
      );
      expect(over.parts.single.argb, 0xFF00FF00);
      expect(
        () => readGlb(
          cubeGlb(
            color: const [0, 1, 0, 0.6],
            extra: (j) => material(j)
              ..['alphaMode'] = 'MASK'
              ..['alphaCutoff'] = 0.8,
          ),
        ),
        throwsA(isA<AssetFormatException>()),
      );
    });

    test('la luce propria: quanto brilla, e il suo colore dove vince', () {
      final plain = readGlb(cubeGlb());
      expect(plain.parts.single.emissive, 0);
      final m = readGlb(
        cubeGlb(
          color: const [0.2, 0, 0, 1],
          extra: (j) => material(j)['emissiveFactor'] = [0, 0.5, 1],
        ),
      );
      expect(m.parts.single.emissive, 1);
      expect(m.parts.single.argb, 0xFF3380FF);
    });

    test('un materiale «unlit» brilla del suo colore; un\'estensione '
        'usata ma non richiesta non ferma la lettura', () {
      final m = readGlb(
        cubeGlb(
          extra: (j) {
            j['extensionsUsed'] = ['KHR_materials_unlit'];
            material(j)['extensions'] = {
              'KHR_materials_unlit': <String, Object?>{},
            };
          },
        ),
      );
      expect(m.parts.single.emissive, kUnlitEmissive);
      expect(m.parts.single.argb, 0xFFFF0000);
    });

    test('una luce propria sbagliata è un errore di formato', () {
      expect(
        () => readGlb(
          cubeGlb(extra: (j) => material(j)['emissiveFactor'] = [1, 'x']),
        ),
        throwsA(isA<AssetFormatException>()),
      );
    });
  });

  group('i colori dei vertici (COLOR_0)', () {
    // Un triangolo con tre colori: rosso, verde, blu.
    Uint8List triangle({
      required Uint8List colors,
      required int componentType,
      required String type,
      int count = 3,
      List<double>? base,
      String? alphaMode,
    }) {
      final pos = Float32List.fromList([0, 0, 0, 1, 0, 0, 0, 1, 0]);
      final posBytes = pos.buffer.asUint8List();
      final pad = (4 - colors.length % 4) % 4;
      final bin = Uint8List.fromList([
        ...posBytes,
        ...colors,
        ...List.filled(pad, 0),
      ]);
      return buildGlb({
        'asset': {'version': '2.0'},
        'scene': 0,
        'scenes': [
          {
            'nodes': [0],
          },
        ],
        'nodes': [
          {'mesh': 0},
        ],
        'meshes': [
          {
            'primitives': [
              {
                'attributes': {'POSITION': 0, 'COLOR_0': 1},
                if (base != null || alphaMode != null) 'material': 0,
              },
            ],
          },
        ],
        'materials': [
          {
            if (base != null) 'pbrMetallicRoughness': {'baseColorFactor': base},
            'alphaMode': ?alphaMode,
          },
        ],
        'buffers': [
          {'byteLength': bin.length},
        ],
        'bufferViews': [
          {'buffer': 0, 'byteOffset': 0, 'byteLength': posBytes.length},
          {
            'buffer': 0,
            'byteOffset': posBytes.length,
            'byteLength': colors.length,
          },
        ],
        'accessors': [
          {'bufferView': 0, 'componentType': 5126, 'count': 3, 'type': 'VEC3'},
          {
            'bufferView': 1,
            'componentType': componentType,
            'count': count,
            'type': type,
          },
        ],
      }, bin);
    }

    final rgbBytes = Uint8List.fromList([255, 0, 0, 0, 255, 0, 0, 0, 255]);

    test('VEC3 in byte: un colore per vertice, pieno', () {
      final m = readGlb(
        triangle(colors: rgbBytes, componentType: 5121, type: 'VEC3'),
      );
      expect(m.parts.single.colors, [0xFFFF0000, 0xFF00FF00, 0xFF0000FF]);
    });

    test('VEC4 in float, per il colore base; l\'alfa solo con «BLEND»', () {
      final floats = Float32List.fromList([
        1, 1, 1, 0.5, //
        0.5, 0.5, 0.5, 1, //
        0, 0, 0, 1,
      ]).buffer.asUint8List();
      final opaque = readGlb(
        triangle(
          colors: floats,
          componentType: 5126,
          type: 'VEC4',
          base: const [1, 0.5, 0, 1],
        ),
      );
      expect(opaque.parts.single.colors, [0xFFFF8000, 0xFF804000, 0xFF000000]);
      final blend = readGlb(
        triangle(
          colors: floats,
          componentType: 5126,
          type: 'VEC4',
          alphaMode: 'BLEND',
        ),
      );
      expect(blend.parts.single.colors![0], 0x80FFFFFF);
    });

    test('VEC4 a 16 bit', () {
      final shorts = Uint16List.fromList([
        65535, 0, 0, 65535, //
        0, 65535, 0, 65535, //
        0, 0, 65535, 65535,
      ]).buffer.asUint8List();
      final m = readGlb(
        triangle(colors: shorts, componentType: 5123, type: 'VEC4'),
      );
      expect(m.parts.single.colors, [0xFFFF0000, 0xFF00FF00, 0xFF0000FF]);
    });

    test('un colore in meno, un tipo o una forma sbagliati: rifiutati', () {
      expect(
        () => readGlb(
          triangle(
            colors: rgbBytes,
            componentType: 5121,
            type: 'VEC3',
            count: 2,
          ),
        ),
        rejects('un colore per vertice'),
      );
      expect(
        () => readGlb(
          triangle(colors: rgbBytes, componentType: 5120, type: 'VEC3'),
        ),
        rejects('COLOR_0 di tipo'),
      );
      expect(
        () => readGlb(
          triangle(colors: rgbBytes, componentType: 5121, type: 'VEC2'),
        ),
        rejects('VEC3 o VEC4'),
      );
      // Più colori di quanti ne tiene il file.
      expect(
        () => readGlb(
          triangle(
            colors: Uint8List.fromList([255, 0, 0]),
            componentType: 5121,
            type: 'VEC3',
          ),
        ),
        throwsA(isA<AssetFormatException>()),
      );
    });
  });
}
