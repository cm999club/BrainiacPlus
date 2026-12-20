/// Il lettore dei modelli `.glb` (glTF 2.0 binario), in Dart puro.
///
/// Legge la geometria e il colore: triangoli, trasformazioni dei nodi,
/// `baseColorFactor`, i colori dei vertici e, per la texture del colore
/// base, le coordinate e i byte dell'immagine (decodificarla tocca a chi ha
/// `dart:ui`; [finishModel] la stende sui vertici). Niente animazioni né
/// luci. Un modello più pesante di [kMaxModelTriangles] si semplifica da
/// solo ([finishModel]), fino a [kMaxReadTriangles] nel file. Ogni numero
/// letto dal file si controlla prima di usarlo: un file ostile dà un
/// [AssetFormatException] in italiano, mai una lettura fuori dal buffer.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../math/vec3.dart';
import 'model_finish.dart';

export 'model_finish.dart' show TexturePixels, finishModel;

/// Un `.glb` non più grande di così.
const int kMaxGlbBytes = 32 * 1024 * 1024;

/// Triangoli in un modello pronto da disegnare: uno più pesante nel file
/// si semplifica fino a starci.
const int kMaxModelTriangles = 20000;

/// Vertici in un modello pronto: abbastanza per [kMaxModelTriangles] senza
/// indici.
const int kMaxModelVertices = 3 * kMaxModelTriangles;

/// Triangoli che il lettore accetta in un file, prima di semplificare.
const int kMaxReadTriangles = 300000;

/// Vertici che il lettore accetta in un file.
const int kMaxReadVertices = 3 * kMaxReadTriangles;

/// Immagini di texture che il lettore porta fuori da un file, e quanto può
/// pesare ognuna.
const int kMaxModelImages = 16;
const int kMaxModelImageBytes = 16 * 1024 * 1024;

/// Nodi in un file, e quanto può essere profondo l'albero.
const int kMaxGlbNodes = 4096;
const int kMaxGlbDepth = 32;

/// Primitive lette in un modello (contate per ogni nodo che usa la mesh),
/// anche quelle saltate: ognuna costa la lettura dei suoi vertici.
const int kMaxGlbPrimitives = 1024;

/// Vertici letti in tutto, anche di primitive poi saltate: il lavoro del
/// lettore ha un tetto qualunque cosa dica il file.
const int kMaxDecodedVertices = 2 * kMaxReadVertices;

class AssetFormatException implements Exception {
  final String message;

  const AssetFormatException(this.message);

  @override
  String toString() => message;
}

AssetFormatException _bad(String m) => AssetFormatException(m);

/// Un pezzo del modello: triangoli di un colore.
class MeshPart {
  /// x, y, z di ogni vertice, già messi al loro posto nel modello.
  final Float32List positions;

  /// Tre per triangolo, tutti minori del numero di vertici.
  final Uint32List indices;

  /// Il colore base, 0xAARRGGBB.
  final int argb;

  /// Si vede da entrambi i lati (`doubleSided` nel file).
  final bool doubleSided;

  /// Il colore di ogni vertice (`COLOR_0`, già moltiplicato per il colore
  /// base), 0xAARRGGBB; null se il file non li ha.
  final Uint32List? colors;

  /// Quanto brilla di luce propria (`emissiveFactor`, o un materiale
  /// «unlit»): 0 = niente.
  final double emissive;

  /// Le coordinate della texture del colore base (u, v per vertice) e
  /// quale immagine di [GlbModel.images] è: solo in un modello appena
  /// letto ([readGlbRaw]), prima di [finishModel].
  final Float32List? uvs;
  final int? texture;

  const MeshPart({
    required this.positions,
    required this.indices,
    required this.argb,
    this.doubleSided = false,
    this.colors,
    this.emissive = 0,
    this.uvs,
    this.texture,
  });

  int get triangles => indices.length ~/ 3;
}

class GlbModel {
  final List<MeshPart> parts;
  final Vec3 min;
  final Vec3 max;

  /// Le immagini delle texture (PNG o JPEG, come sono nel file) che i
  /// pezzi usano: solo in un modello appena letto ([readGlbRaw]).
  final List<Uint8List> images;

  /// Quanti triangoli aveva il file: più di [triangles] se il modello è
  /// stato semplificato.
  int get sourceTriangles => _sourceTriangles ?? triangles;

  /// Vero se il file era più pesante e il modello è stato semplificato.
  bool get simplified => sourceTriangles > triangles;

  const GlbModel({
    required this.parts,
    required this.min,
    required this.max,
    this.images = const [],
    int? sourceTriangles,
  }) : _sourceTriangles = sourceTriangles;

  final int? _sourceTriangles;

  int get triangles => parts.fold(0, (n, p) => n + p.triangles);

  Vec3 get size => max - min;

  Vec3 get center => min.lerp(max, 0.5);
}

/// La luce propria di un materiale «unlit» (`KHR_materials_unlit`):
/// abbastanza da dare il colore pieno anche a una faccia in ombra.
const kUnlitEmissive = 1.3;

const _magic = 0x46546C67; // «glTF»
const _chunkJson = 0x4E4F534A;
const _chunkBin = 0x004E4942;

/// Legge [bytes] e dà un modello pronto da disegnare, senza i colori delle
/// texture (per quelli: [readGlbRaw], decodificare le immagini, e
/// [finishModel]). Un problema qualunque è un [AssetFormatException].
GlbModel readGlb(Uint8List bytes) => finishModel(readGlbRaw(bytes));

/// Legge [bytes] com'è nel file: fino a [kMaxReadTriangles] triangoli, con
/// le coordinate e le immagini delle texture. Va passato a [finishModel]
/// prima di disegnarlo. Un problema qualunque è un [AssetFormatException].
GlbModel readGlbRaw(Uint8List bytes) {
  if (bytes.length > kMaxGlbBytes) {
    throw _bad(
      'Il modello pesa ${(bytes.length / 1048576).toStringAsFixed(1)} MB: '
      'al massimo ${kMaxGlbBytes ~/ 1048576} MB.',
    );
  }
  if (bytes.length < 20) throw _bad('Non è un file .glb: troppo corto.');
  final data = ByteData.sublistView(bytes);
  if (data.getUint32(0, Endian.little) != _magic) {
    throw _bad(
      'Non è un file .glb (glTF binario). Un .gltf con file accanto va '
      'esportato come .glb.',
    );
  }
  final version = data.getUint32(4, Endian.little);
  if (version != 2) throw _bad('glTF versione $version: serve la 2.');
  final total = data.getUint32(8, Endian.little);
  if (total > bytes.length) throw _bad('Il file .glb è troncato.');

  Map<String, Object?>? json;
  ByteData? bin;
  var offset = 12;
  var first = true;
  while (offset + 8 <= total) {
    final len = data.getUint32(offset, Endian.little);
    final type = data.getUint32(offset + 4, Endian.little);
    final start = offset + 8;
    if (len > total - start) throw _bad('Un blocco del .glb esce dal file.');
    if (first) {
      if (type != _chunkJson) throw _bad('Il .glb non comincia col JSON.');
      Object? decoded;
      try {
        decoded = jsonDecode(
          utf8.decode(Uint8List.sublistView(bytes, start, start + len)),
        );
      } on FormatException {
        throw _bad('Il JSON del .glb non si legge.');
      }
      if (decoded is! Map) throw _bad('Il JSON del .glb non è un oggetto.');
      json = decoded.cast<String, Object?>();
      first = false;
    } else if (type == _chunkBin && bin == null) {
      bin = ByteData.sublistView(bytes, start, start + len);
    }
    offset = start + len;
  }
  if (json == null) throw _bad('Il .glb non ha il JSON.');
  return _Reader(json, bin).read();
}

class _Reader {
  final Map<String, Object?> json;
  final ByteData? bin;

  _Reader(this.json, this.bin);

  int _primitives = 0;
  int _decoded = 0;

  List<Object?> _list(String key) {
    final v = json[key];
    if (v == null) return const [];
    if (v is! List) throw _bad('«$key» non è una lista.');
    return v;
  }

  Map<String, Object?> _at(String key, Object? index) {
    final list = _list(key);
    if (index is! int || index < 0 || index >= list.length) {
      throw _bad('Riferimento a «$key» $index che non esiste.');
    }
    final v = list[index];
    if (v is! Map) throw _bad('Un elemento di «$key» non è un oggetto.');
    return v.cast<String, Object?>();
  }

  static int _int(Object? v, String what, {int? fallback}) {
    if (v == null && fallback != null) return fallback;
    if (v is! int || v < 0) throw _bad('«$what» dev\'essere un intero ≥ 0.');
    return v;
  }

  static List<double> _nums(Object? v, int n, String what) {
    if (v is! List || v.length != n || v.any((e) => e is! num)) {
      throw _bad('«$what» vuole $n numeri.');
    }
    final out = [for (final e in v) (e as num).toDouble()];
    if (out.any((e) => !e.isFinite)) {
      throw _bad('«$what» ha numeri non finiti.');
    }
    return out;
  }

  GlbModel read() {
    final asset = json['asset'];
    final version = asset is Map ? asset['version'] : null;
    if (version is! String || !version.startsWith('2.')) {
      throw _bad('Serve glTF 2.0 (asset.version).');
    }
    final required = json['extensionsRequired'];
    if (required is List && required.isNotEmpty) {
      final names = required.map((e) => '$e').join(', ');
      final hint =
          required.any(
            (e) => '$e'.contains('draco') || '$e'.contains('meshopt'),
          )
          ? ' Esportalo senza compressione.'
          : '';
      throw _bad('Il modello chiede estensioni che non leggo: $names.$hint');
    }
    for (final (i, b) in _list('buffers').indexed) {
      if (b is! Map) throw _bad('Un buffer non è un oggetto.');
      if (b.containsKey('uri')) {
        throw _bad(
          'Il buffer $i punta a un file esterno: serve un .glb con tutto '
          'dentro.',
        );
      }
      if (i > 0) throw _bad('Un .glb ha un solo buffer, questo ne ha di più.');
      final len = _int(b['byteLength'], 'buffers.byteLength');
      if (len > (bin?.lengthInBytes ?? 0)) {
        throw _bad(
          'Il file .glb è rovinato: dice di avere più dati di quelli che '
          'contiene.',
        );
      }
    }
    for (final img in _list('images')) {
      if (img is Map && img.containsKey('uri')) {
        throw _bad(
          'Un\'immagine punta a un file esterno o a un indirizzo: serve un '
          '.glb con tutto dentro.',
        );
      }
    }
    final nodes = _list('nodes');
    if (nodes.length > kMaxGlbNodes) {
      throw _bad('Troppi nodi: ${nodes.length}, al massimo $kMaxGlbNodes.');
    }

    final roots = _roots(nodes.length);
    final parts = <MeshPart>[];
    var vertices = 0;
    var triangles = 0;
    final seen = <int>{};
    // Un nodo entra nella pila una volta sola: un elenco di figli enorme
    // che ripete lo stesso nodo si ferma al secondo, non riempie la memoria.
    final queued = <int>{};
    void enqueue(int index) {
      if (!queued.add(index)) {
        throw _bad('Il nodo $index compare due volte: l\'albero è rotto.');
      }
    }

    for (final r in roots) {
      enqueue(r);
    }
    final stack = <(int, _Mat, int)>[
      for (final r in roots.reversed) (r, _Mat.identity, 1),
    ];
    while (stack.isNotEmpty) {
      final (index, parent, depth) = stack.removeLast();
      if (depth > kMaxGlbDepth) {
        throw _bad('L\'albero dei nodi è più profondo di $kMaxGlbDepth.');
      }
      if (!seen.add(index)) {
        throw _bad('Il nodo $index compare due volte: l\'albero è rotto.');
      }
      final node = _at('nodes', index);
      final world = parent * _local(node);
      final mesh = node['mesh'];
      if (mesh != null) {
        for (final part in _mesh(mesh, world)) {
          vertices += part.positions.length ~/ 3;
          triangles += part.triangles;
          if (triangles > kMaxReadTriangles) {
            throw _bad(
              'Il modello ha più di $kMaxReadTriangles triangoli: '
              'semplificalo (in Blender: Decimate).',
            );
          }
          if (vertices > kMaxReadVertices) {
            throw _bad('Il modello ha troppi vertici.');
          }
          parts.add(part);
        }
      }
      final children = node['children'] ?? const [];
      if (children is! List) throw _bad('«children» non è una lista.');
      if (children.length > kMaxGlbNodes) {
        throw _bad('Un nodo ha troppi figli: ${children.length}.');
      }
      for (final c in children) {
        enqueue(_int(c, 'children'));
      }
      for (final c in children.reversed) {
        stack.add((c as int, world, depth + 1));
      }
    }
    if (triangles == 0) throw _bad('Il modello non ha triangoli da disegnare.');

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
      throw _bad('Il modello non ha volume: tutti i punti coincidono.');
    }
    return GlbModel(
      parts: List.unmodifiable(parts),
      min: lo,
      max: hi,
      images: List.unmodifiable(_images),
    );
  }

  /// Le immagini già portate fuori, e dove sta ognuna in [_images] per
  /// indice nel file.
  final _images = <Uint8List>[];
  final _imageSlots = <int, int?>{};

  /// L'immagine [index] del file come posto in [_images]; null se non si
  /// può usare (non è nel file, non è PNG né JPEG, è troppo grande, sono
  /// troppe): il pezzo resta col suo colore base.
  int? _image(Object? index) {
    if (index is! int) return null;
    if (_imageSlots.containsKey(index)) return _imageSlots[index];
    int? slot;
    final buf = bin;
    final images = _list('images');
    if (buf != null &&
        index >= 0 &&
        index < images.length &&
        _images.length < kMaxModelImages) {
      final img = images[index];
      final viewIndex = img is Map ? img['bufferView'] : null;
      final views = _list('bufferViews');
      if (viewIndex is int && viewIndex >= 0 && viewIndex < views.length) {
        final view = views[viewIndex];
        if (view is Map) {
          final start = view['byteOffset'] ?? 0;
          final len = view['byteLength'];
          if (start is int &&
              len is int &&
              start >= 0 &&
              len >= 8 &&
              len <= kMaxModelImageBytes &&
              start <= buf.lengthInBytes &&
              len <= buf.lengthInBytes - start) {
            final bytes = Uint8List.sublistView(buf, start, start + len);
            final png = bytes[0] == 0x89 && bytes[1] == 0x50;
            final jpeg = bytes[0] == 0xFF && bytes[1] == 0xD8;
            if (png || jpeg) {
              slot = _images.length;
              _images.add(bytes);
            }
          }
        }
      }
    }
    return _imageSlots[index] = slot;
  }

  /// La texture del colore base del materiale [m]: (immagine, quale
  /// TEXCOORD). Null senza, o se non si può usare.
  (int, int)? _baseTexture(Map<String, Object?> m) {
    final pbr = m['pbrMetallicRoughness'];
    final info = pbr is Map ? pbr['baseColorTexture'] : null;
    if (info is! Map) return null;
    final textures = _list('textures');
    final t = info['index'];
    if (t is! int || t < 0 || t >= textures.length) return null;
    final texture = textures[t];
    final slot = _image(texture is Map ? texture['source'] : null);
    if (slot == null) return null;
    final set = info['texCoord'] ?? 0;
    return (slot, set is int && set >= 0 && set < 8 ? set : 0);
  }

  /// Le coordinate della texture (`TEXCOORD_n`): u, v per vertice. In
  /// float o in interi normalizzati; null se non sono una per vertice.
  Float32List? _uvs(Object? index, int vertices) {
    final acc = _at('accessors', index);
    if (acc['type'] != 'VEC2') return null;
    final type = acc['componentType'];
    final bytes = switch (type) {
      5126 => 4,
      5121 => 1,
      5123 => 2,
      _ => 0,
    };
    if (bytes == 0) return null;
    final (buf, start, stride, count) = _view(acc, 2, bytes);
    if (count != vertices) return null;
    final out = Float32List(2 * count);
    for (var i = 0; i < count; i++) {
      for (var c = 0; c < 2; c++) {
        final at = start + i * stride + c * bytes;
        final v = switch (bytes) {
          4 => buf.getFloat32(at, Endian.little),
          1 => buf.getUint8(at) / 255,
          _ => buf.getUint16(at, Endian.little) / 65535,
        };
        out[2 * i + c] = v.isFinite ? v : 0;
      }
    }
    return out;
  }

  /// I nodi da cui partire: quelli della scena, o quelli senza genitore.
  List<int> _roots(int count) {
    final scenes = _list('scenes');
    if (scenes.isNotEmpty) {
      final scene = _at('scenes', json['scene'] ?? 0);
      final nodes = scene['nodes'] ?? const [];
      if (nodes is! List) throw _bad('«scene.nodes» non è una lista.');
      if (nodes.length > kMaxGlbNodes) {
        throw _bad('La scena elenca troppi nodi: ${nodes.length}.');
      }
      return [for (final n in nodes) _int(n, 'scene.nodes')];
    }
    final children = <int>{};
    var total = 0;
    for (var i = 0; i < count; i++) {
      final c = _at('nodes', i)['children'];
      if (c is List) {
        // In un albero i figli sono meno dei nodi: di più vuol dire nodi
        // ripetuti, e contarli tutti sarebbe solo lavoro sprecato.
        total += c.length;
        if (total > count) {
          throw _bad('I nodi hanno più figli che nodi: l\'albero è rotto.');
        }
        for (final e in c) {
          children.add(_int(e, 'children'));
        }
      }
    }
    return [
      for (var i = 0; i < count; i++)
        if (!children.contains(i)) i,
    ];
  }

  _Mat _local(Map<String, Object?> node) {
    if (node['matrix'] != null) {
      return _Mat(_nums(node['matrix'], 16, 'matrix'));
    }
    final t = node['translation'] == null
        ? const [0.0, 0.0, 0.0]
        : _nums(node['translation'], 3, 'translation');
    final r = node['rotation'] == null
        ? const [0.0, 0.0, 0.0, 1.0]
        : _nums(node['rotation'], 4, 'rotation');
    final s = node['scale'] == null
        ? const [1.0, 1.0, 1.0]
        : _nums(node['scale'], 3, 'scale');
    return _Mat.trs(t, r, s);
  }

  Iterable<MeshPart> _mesh(Object? index, _Mat world) sync* {
    final mesh = _at('meshes', index);
    final prims = mesh['primitives'];
    if (prims is! List) throw _bad('Una mesh senza «primitives».');
    for (final p in prims) {
      if (p is! Map) throw _bad('Una primitiva non è un oggetto.');
      final prim = p.cast<String, Object?>();
      if (++_primitives > kMaxGlbPrimitives) {
        throw _bad(
          'Il modello ha più di $kMaxGlbPrimitives pezzi (primitive): '
          'uniscili prima di esportarlo.',
        );
      }
      // Solo triangoli: punti e linee non si disegnano, senza errore.
      if ((prim['mode'] ?? 4) != 4) continue;
      final attrs = prim['attributes'];
      if (attrs is! Map || attrs['POSITION'] == null) {
        throw _bad('Una primitiva senza POSITION.');
      }
      final raw = _floats(attrs['POSITION']);
      final count = raw.length ~/ 3;
      _decoded += count;
      if (_decoded > kMaxDecodedVertices) {
        throw _bad('Il modello ha troppi vertici da leggere.');
      }
      final positions = Float32List(raw.length);
      for (var i = 0; i < count; i++) {
        final v = world.apply(raw[3 * i], raw[3 * i + 1], raw[3 * i + 2]);
        if (!v.isFinite) throw _bad('Una posizione non è un numero finito.');
        positions[3 * i] = v.x;
        positions[3 * i + 1] = v.y;
        positions[3 * i + 2] = v.z;
      }
      final indices = prim['indices'] == null
          ? (Uint32List(count - count % 3)
              ..setAll(0, [for (var i = 0; i < count - count % 3; i++) i]))
          : _indices(prim['indices'], count);
      if (indices.isEmpty) continue;
      // Il colore base (r, g, b, a) da 0 a 1: grigio chiaro senza
      // materiale.
      var base = const [0xD8 / 255, 0xDC / 255, 0xE6 / 255, 1.0];
      // Senza un colore base il file vale bianco: il grigio è solo per chi
      // non ha nemmeno i colori dei vertici.
      var hasBase = false;
      var doubleSided = false;
      var emissive = 0.0;
      // Come si legge l'alfa: «OPAQUE» (predefinito) la ignora, «MASK» la
      // taglia alla soglia, «BLEND» la tiene.
      var blend = false;
      double? cutoff;
      (int, int)? texture;
      if (prim['material'] != null) {
        final m = _at('materials', prim['material']);
        texture = _baseTexture(m);
        doubleSided = m['doubleSided'] == true;
        final pbr = m['pbrMetallicRoughness'];
        if (pbr is Map && pbr['baseColorFactor'] != null) {
          base = _nums(pbr['baseColorFactor'], 4, 'baseColorFactor');
          hasBase = true;
        }
        switch (m['alphaMode']) {
          case 'BLEND':
            blend = true;
          case 'MASK':
            cutoff = m['alphaCutoff'] == null
                ? 0.5
                : _nums([m['alphaCutoff']], 1, 'alphaCutoff')[0];
        }
        if (m['emissiveFactor'] != null) {
          final e = _nums(m['emissiveFactor'], 3, 'emissiveFactor');
          final glow = [for (final v in e) v.clamp(0.0, 1.0)];
          emissive = glow.reduce(math.max);
          if (emissive > 0) {
            // La luce propria ha il suo colore: dove è più forte del
            // colore base, vince lei.
            base = [
              for (var i = 0; i < 3; i++) math.max(base[i], glow[i]),
              base[3],
            ];
            hasBase = true;
          }
        }
        final extensions = m['extensions'];
        if (extensions is Map &&
            extensions.containsKey('KHR_materials_unlit')) {
          // Senza luce: il colore com'è, da ogni lato.
          emissive = kUnlitEmissive;
        }
      }
      int ch(double v) => (v.clamp(0.0, 1.0) * 255).round();
      double alphaOf(double a) => blend
          ? a
          : cutoff != null && a < cutoff
          ? 0
          : 1;
      int pack(double r, double g, double b, double a) =>
          ch(alphaOf(a)) << 24 | ch(r) << 16 | ch(g) << 8 | ch(b);
      Float32List? uvs;
      if (texture != null && attrs['TEXCOORD_${texture.$2}'] != null) {
        uvs = _uvs(attrs['TEXCOORD_${texture.$2}'], count);
        // La texture è il colore: senza un colore base suo, sotto c'è il
        // bianco.
        if (uvs != null && !hasBase) base = const [1.0, 1.0, 1.0, 1.0];
      }
      Uint32List? colors;
      if (attrs['COLOR_0'] != null) {
        final raw = _colors(attrs['COLOR_0'], count);
        if (!hasBase) base = const [1.0, 1.0, 1.0, 1.0];
        colors = Uint32List(count);
        for (var i = 0; i < count; i++) {
          colors[i] = pack(
            base[0] * raw[4 * i],
            base[1] * raw[4 * i + 1],
            base[2] * raw[4 * i + 2],
            base[3] * raw[4 * i + 3],
          );
        }
      } else if (cutoff != null && base[3] < cutoff) {
        // Tutto il pezzo sotto la soglia: non c'è.
        continue;
      }
      yield MeshPart(
        positions: positions,
        indices: indices,
        argb: pack(base[0], base[1], base[2], base[3]),
        doubleSided: doubleSided,
        colors: colors,
        emissive: emissive,
        uvs: uvs,
        texture: uvs == null ? null : texture!.$1,
      );
    }
  }

  /// La vista sui byte di un accessor, controllata: (dati, inizio, passo,
  /// quanti, componenti).
  (ByteData, int, int, int) _view(
    Map<String, Object?> acc,
    int components,
    int componentBytes,
  ) {
    if (acc['sparse'] != null) throw _bad('Accessor «sparse»: non li leggo.');
    final buf = bin;
    if (acc['bufferView'] == null || buf == null) {
      throw _bad('Un accessor senza dati nel file.');
    }
    final view = _at('bufferViews', acc['bufferView']);
    if (_int(view['buffer'], 'bufferView.buffer') != 0) {
      throw _bad('Un bufferView punta a un buffer che non c\'è.');
    }
    final viewStart = _int(view['byteOffset'], 'byteOffset', fallback: 0);
    final viewLen = _int(view['byteLength'], 'byteLength');
    if (viewStart > buf.lengthInBytes ||
        viewLen > buf.lengthInBytes - viewStart) {
      throw _bad('Un bufferView esce dal buffer.');
    }
    final element = components * componentBytes;
    final stride = _int(view['byteStride'], 'byteStride', fallback: element);
    if (stride < element || stride > 252) {
      throw _bad('Un byteStride non va ($stride).');
    }
    final accStart = _int(
      acc['byteOffset'],
      'accessor.byteOffset',
      fallback: 0,
    );
    final count = _int(acc['count'], 'accessor.count');
    if (count == 0) return (buf, 0, stride, 0);
    if (count > kMaxReadVertices * 3) throw _bad('Un accessor è enorme.');
    final end = accStart + stride * (count - 1) + element;
    if (accStart > viewLen || end > viewLen) {
      throw _bad('Un accessor esce dal suo bufferView.');
    }
    if ((viewStart + accStart) % componentBytes != 0) {
      throw _bad('Un accessor non è allineato.');
    }
    return (buf, viewStart + accStart, stride, count);
  }

  List<double> _floats(Object? index) {
    final acc = _at('accessors', index);
    if (acc['componentType'] != 5126 || acc['type'] != 'VEC3') {
      throw _bad('POSITION dev\'essere VEC3 in float.');
    }
    final (buf, start, stride, count) = _view(acc, 3, 4);
    if (count > kMaxReadVertices) throw _bad('Il modello ha troppi vertici.');
    return [
      for (var i = 0; i < count; i++)
        for (var c = 0; c < 3; c++)
          buf.getFloat32(start + i * stride + c * 4, Endian.little),
    ];
  }

  /// I colori dei vertici (`COLOR_0`): r, g, b, a da 0 a 1 per vertice.
  /// VEC3 o VEC4, in float o in interi normalizzati a 8 o 16 bit; uno per
  /// vertice, o il file è rotto.
  Float32List _colors(Object? index, int vertices) {
    final acc = _at('accessors', index);
    final comps = switch (acc['type']) {
      'VEC3' => 3,
      'VEC4' => 4,
      _ => throw _bad('COLOR_0 dev\'essere VEC3 o VEC4.'),
    };
    final type = acc['componentType'];
    final bytes = switch (type) {
      5126 => 4,
      5121 => 1,
      5123 => 2,
      _ => throw _bad('COLOR_0 di tipo $type: non lo leggo.'),
    };
    final (buf, start, stride, count) = _view(acc, comps, bytes);
    if (count != vertices) {
      throw _bad('COLOR_0 non ha un colore per vertice.');
    }
    final out = Float32List(4 * count);
    for (var i = 0; i < count; i++) {
      out[4 * i + 3] = 1;
      for (var c = 0; c < comps; c++) {
        final at = start + i * stride + c * bytes;
        final v = switch (bytes) {
          4 => buf.getFloat32(at, Endian.little),
          1 => buf.getUint8(at) / 255,
          _ => buf.getUint16(at, Endian.little) / 65535,
        };
        if (!v.isFinite) throw _bad('Un colore non è un numero finito.');
        out[4 * i + c] = v.clamp(0.0, 1.0);
      }
    }
    return out;
  }

  Uint32List _indices(Object? index, int vertices) {
    final acc = _at('accessors', index);
    if (acc['type'] != 'SCALAR') throw _bad('Gli indici devono essere SCALAR.');
    final type = acc['componentType'];
    final bytes = switch (type) {
      5121 => 1,
      5123 => 2,
      5125 => 4,
      _ => throw _bad('Indici di tipo $type: non li leggo.'),
    };
    final (buf, start, stride, count) = _view(acc, 1, bytes);
    if (count > 3 * kMaxReadTriangles) {
      throw _bad(
        'Il modello ha più di $kMaxReadTriangles triangoli: semplificalo '
        '(in Blender: Decimate).',
      );
    }
    final whole = count - count % 3;
    final out = Uint32List(whole);
    for (var i = 0; i < whole; i++) {
      final at = start + i * stride;
      final v = switch (bytes) {
        1 => buf.getUint8(at),
        2 => buf.getUint16(at, Endian.little),
        _ => buf.getUint32(at, Endian.little),
      };
      if (v >= vertices) {
        throw _bad('Un indice punta a un vertice che non c\'è.');
      }
      out[i] = v;
    }
    return out;
  }
}

/// Una matrice 4×4 per colonne, come in glTF.
class _Mat {
  final List<double> m;

  const _Mat(this.m);

  static const identity = _Mat([
    1,
    0,
    0,
    0,
    0,
    1,
    0,
    0,
    0,
    0,
    1,
    0,
    0,
    0,
    0,
    1,
  ]);

  factory _Mat.trs(List<double> t, List<double> q, List<double> s) {
    final x = q[0], y = q[1], z = q[2], w = q[3];
    final n = math.sqrt(x * x + y * y + z * z + w * w);
    if (n < 1e-9) throw _bad('Una rotazione nulla (quaternione 0).');
    final qx = x / n, qy = y / n, qz = z / n, qw = w / n;
    final r = [
      1 - 2 * (qy * qy + qz * qz),
      2 * (qx * qy + qz * qw),
      2 * (qx * qz - qy * qw),
      2 * (qx * qy - qz * qw),
      1 - 2 * (qx * qx + qz * qz),
      2 * (qy * qz + qx * qw),
      2 * (qx * qz + qy * qw),
      2 * (qy * qz - qx * qw),
      1 - 2 * (qx * qx + qy * qy),
    ];
    return _Mat([
      r[0] * s[0], r[1] * s[0], r[2] * s[0], 0, //
      r[3] * s[1], r[4] * s[1], r[5] * s[1], 0, //
      r[6] * s[2], r[7] * s[2], r[8] * s[2], 0, //
      t[0], t[1], t[2], 1,
    ]);
  }

  _Mat operator *(_Mat o) {
    final out = List<double>.filled(16, 0);
    for (var c = 0; c < 4; c++) {
      for (var r = 0; r < 4; r++) {
        var sum = 0.0;
        for (var k = 0; k < 4; k++) {
          sum += m[k * 4 + r] * o.m[c * 4 + k];
        }
        out[c * 4 + r] = sum;
      }
    }
    return _Mat(out);
  }

  Vec3 apply(double x, double y, double z) => Vec3(
    m[0] * x + m[4] * y + m[8] * z + m[12],
    m[1] * x + m[5] * y + m[9] * z + m[13],
    m[2] * x + m[6] * y + m[10] * z + m[14],
  );
}
