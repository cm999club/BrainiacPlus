import 'dart:convert';
import 'dart:typed_data';

/// Un `.glb` fatto a mano: [json] e [bin] nei due blocchi, allineati a 4.
Uint8List buildGlb(Map<String, Object?> json, [Uint8List? bin]) {
  var text = utf8.encode(jsonEncode(json));
  final jsonPad = (4 - text.length % 4) % 4;
  text = Uint8List.fromList([...text, ...List.filled(jsonPad, 0x20)]);
  final binBytes = bin == null
      ? null
      : Uint8List.fromList([
          ...bin,
          ...List.filled((4 - bin.length % 4) % 4, 0),
        ]);
  final total =
      12 + 8 + text.length + (binBytes == null ? 0 : 8 + binBytes.length);
  final out = ByteData(total);
  out.setUint32(0, 0x46546C67, Endian.little);
  out.setUint32(4, 2, Endian.little);
  out.setUint32(8, total, Endian.little);
  out.setUint32(12, text.length, Endian.little);
  out.setUint32(16, 0x4E4F534A, Endian.little);
  final bytes = out.buffer.asUint8List();
  bytes.setAll(20, text);
  if (binBytes != null) {
    final at = 20 + text.length;
    out.setUint32(at, binBytes.length, Endian.little);
    out.setUint32(at + 4, 0x004E4942, Endian.little);
    bytes.setAll(at + 8, binBytes);
  }
  return bytes;
}

/// Un cubo di lato [side] centrato in ([cx], [cy], [cz]), 8 vertici e 12
/// triangoli, rosso; [extra] cambia il JSON prima di chiuderlo.
Uint8List cubeGlb({
  double side = 1,
  double cx = 0,
  double cy = 0,
  double cz = 0,
  List<double> color = const [1, 0, 0, 1],
  void Function(Map<String, Object?> json)? extra,
}) {
  final h = side / 2;
  final pos = Float32List.fromList([
    for (final x in [-h, h])
      for (final y in [-h, h])
        for (final z in [-h, h]) ...[x, y, z],
  ]);
  // Vertici: indice = 4·ix + 2·iy + iz.
  final idx = Uint16List.fromList([
    0, 1, 3, 0, 3, 2, // x-
    4, 6, 7, 4, 7, 5, // x+
    0, 4, 5, 0, 5, 1, // y-
    2, 3, 7, 2, 7, 6, // y+
    0, 2, 6, 0, 6, 4, // z-
    1, 5, 7, 1, 7, 3, // z+
  ]);
  final posBytes = pos.buffer.asUint8List();
  final idxBytes = idx.buffer.asUint8List();
  final bin = Uint8List.fromList([...posBytes, ...idxBytes]);
  final json = <String, Object?>{
    'asset': {'version': '2.0'},
    'scene': 0,
    'scenes': [
      {
        'nodes': [0],
      },
    ],
    'nodes': [
      {
        'mesh': 0,
        'translation': [cx, cy, cz],
      },
    ],
    'meshes': [
      {
        'primitives': [
          {
            'attributes': {'POSITION': 0},
            'indices': 1,
            'material': 0,
          },
        ],
      },
    ],
    'materials': [
      {
        'pbrMetallicRoughness': {'baseColorFactor': color},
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
        'byteLength': idxBytes.length,
      },
    ],
    'accessors': [
      {'bufferView': 0, 'componentType': 5126, 'count': 8, 'type': 'VEC3'},
      {'bufferView': 1, 'componentType': 5123, 'count': 36, 'type': 'SCALAR'},
    ],
  };
  // Un giro in JSON: mappe e liste diventano dinamiche, così [extra] può
  // metterci qualunque valore.
  final open = (jsonDecode(jsonEncode(json)) as Map).cast<String, Object?>();
  extra?.call(open);
  return buildGlb(open, bin);
}
