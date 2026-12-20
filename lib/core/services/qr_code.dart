import 'dart:convert';

/// A QR code, encoded — not rendered.
///
/// Written from the ISO/IEC 18004 procedure in pure Dart because `pubspec.yaml`
/// is locked: no dependency just to draw a pairing code. Scope is deliberately
/// the subset this app needs — byte mode, error correction M, versions 1–15
/// (up to 412 bytes of payload: the pairing link with the relay, its room
/// and every address passed 213 on 2026-12-09) — and every generated matrix is verified in
/// tests module-by-module against an independent reference implementation.
class QrCode {
  /// 1–15. Decides [size] = 17 + 4·version.
  final int version;

  final int size;

  /// Which of the eight mask patterns was applied (0–7).
  final int mask;

  /// `modules[row][col]`, true = dark.
  final List<List<bool>> modules;

  const QrCode._(this.version, this.size, this.mask, this.modules);

  bool moduleAt(int row, int col) => modules[row][col];
}

/// Encodes [text] as UTF-8 bytes.
///
/// [forcedMask] exists for the tests, which compare against a reference
/// encoder one mask at a time; production callers let the penalty score pick.
QrCode encodeQr(String text, {int? forcedMask}) =>
    encodeQrBytes(utf8.encode(text), forcedMask: forcedMask);

QrCode encodeQrBytes(List<int> data, {int? forcedMask}) {
  final version = _smallestVersionFor(data.length);
  final codewords = _codewords(data, version);
  final builder = _MatrixBuilder(version);
  builder.drawFunctionPatterns();
  builder.drawCodewords(codewords);

  int mask;
  if (forcedMask != null) {
    mask = forcedMask;
    builder.applyMask(mask);
    builder.drawFormatBits(mask);
  } else {
    // Try all eight masks and keep the one the spec scores lowest. Any mask
    // is decodable; the penalty just avoids matrices that confuse scanners.
    var best = -1;
    var bestScore = 1 << 30;
    for (var candidate = 0; candidate < 8; candidate++) {
      builder.applyMask(candidate);
      builder.drawFormatBits(candidate);
      final score = builder.penaltyScore();
      if (score < bestScore) {
        bestScore = score;
        best = candidate;
      }
      builder.applyMask(candidate); // XOR: undo
    }
    mask = best;
    builder.applyMask(mask);
    builder.drawFormatBits(mask);
  }

  return QrCode._(version, builder.size, mask, builder.modules);
}

/// Data codewords per block, EC codewords per block — level M, versions 1–10.
///
/// `[ecPerBlock, group1Blocks, group1DataCw, group2Blocks, group2DataCw]`.
const _blocksM = <List<int>>[
  [10, 1, 16, 0, 0], // v1
  [16, 1, 28, 0, 0], // v2
  [26, 1, 44, 0, 0], // v3
  [18, 2, 32, 0, 0], // v4
  [24, 2, 43, 0, 0], // v5
  [16, 4, 27, 0, 0], // v6
  [18, 4, 31, 0, 0], // v7
  [22, 2, 38, 2, 39], // v8
  [22, 3, 36, 2, 37], // v9
  [26, 4, 43, 1, 44], // v10
  [30, 1, 50, 4, 51], // v11
  [22, 6, 36, 2, 37], // v12
  [22, 8, 37, 1, 38], // v13
  [24, 4, 40, 5, 41], // v14
  [24, 5, 41, 5, 42], // v15
];

/// Alignment pattern centers, versions 1–15.
const _alignmentCenters = <List<int>>[
  [],
  [6, 18],
  [6, 22],
  [6, 26],
  [6, 30],
  [6, 34],
  [6, 22, 38],
  [6, 24, 42],
  [6, 26, 46],
  [6, 28, 50],
  [6, 30, 54],
  [6, 32, 58],
  [6, 34, 62],
  [6, 26, 46, 66],
  [6, 26, 48, 70],
];

int _totalDataCodewords(int version) {
  final b = _blocksM[version - 1];
  return b[1] * b[2] + b[3] * b[4];
}

int _charCountBits(int version) => version <= 9 ? 8 : 16;

int _smallestVersionFor(int byteLength) {
  for (var v = 1; v <= _blocksM.length; v++) {
    final capacityBits = _totalDataCodewords(v) * 8;
    final neededBits = 4 + _charCountBits(v) + 8 * byteLength;
    if (neededBits <= capacityBits) return v;
  }
  throw ArgumentError(
    'Payload di $byteLength byte: oltre la versione 15 (max ~412 byte a ECC M)',
  );
}

/// Bitstream → padded data codewords → per-block Reed-Solomon → interleaving.
List<int> _codewords(List<int> data, int version) {
  final totalData = _totalDataCodewords(version);

  // Byte mode (0100), char count, data, terminator, byte padding.
  final bits = _BitBuffer();
  bits.append(4, 4);
  bits.append(data.length, _charCountBits(version));
  for (final byte in data) {
    bits.append(byte, 8);
  }
  final capacity = totalData * 8;
  bits.append(0, (capacity - bits.length) < 4 ? capacity - bits.length : 4);
  bits.append(0, (8 - bits.length % 8) % 8);
  for (var pad = 0xEC; bits.length < capacity; pad ^= 0xEC ^ 0x11) {
    bits.append(pad, 8);
  }
  final dataCw = bits.toBytes();

  // Split into blocks and compute EC for each.
  final spec = _blocksM[version - 1];
  final ecPerBlock = spec[0];
  final blocks = <List<int>>[];
  final ecBlocks = <List<int>>[];
  var offset = 0;
  for (var group = 0; group < 2; group++) {
    final count = spec[1 + group * 2];
    final dataLen = spec[2 + group * 2];
    for (var i = 0; i < count; i++) {
      final block = dataCw.sublist(offset, offset + dataLen);
      offset += dataLen;
      blocks.add(block);
      ecBlocks.add(_reedSolomon(block, ecPerBlock));
    }
  }

  // Interleave: column by column across blocks, data first, then EC.
  final result = <int>[];
  final maxLen = blocks.map((b) => b.length).reduce((a, b) => a > b ? a : b);
  for (var i = 0; i < maxLen; i++) {
    for (final block in blocks) {
      if (i < block.length) result.add(block[i]);
    }
  }
  for (var i = 0; i < ecPerBlock; i++) {
    for (final block in ecBlocks) {
      result.add(block[i]);
    }
  }
  return result;
}

// --- GF(256), polynomial 0x11D ---

final List<int> _gfExp = _buildExp();
final List<int> _gfLog = _buildLog();

List<int> _buildExp() {
  final exp = List<int>.filled(512, 0);
  var x = 1;
  for (var i = 0; i < 255; i++) {
    exp[i] = x;
    x <<= 1;
    if (x >= 256) x ^= 0x11D;
  }
  for (var i = 255; i < 512; i++) {
    exp[i] = exp[i - 255];
  }
  return exp;
}

List<int> _buildLog() {
  final log = List<int>.filled(256, 0);
  for (var i = 0; i < 255; i++) {
    log[_gfExp[i]] = i;
  }
  return log;
}

int _gfMul(int a, int b) =>
    a == 0 || b == 0 ? 0 : _gfExp[_gfLog[a] + _gfLog[b]];

List<int> _reedSolomon(List<int> data, int degree) {
  // Generator polynomial: (x - α^0)(x - α^1)…(x - α^(degree-1)).
  var generator = <int>[1];
  for (var i = 0; i < degree; i++) {
    final next = List<int>.filled(generator.length + 1, 0);
    for (var j = 0; j < generator.length; j++) {
      next[j] ^= _gfMul(generator[j], _gfExp[i]);
      next[j + 1] ^= generator[j];
    }
    generator = next;
  }

  // Remainder of data·x^degree divided by the generator.
  final remainder = List<int>.filled(degree, 0, growable: true);
  for (final byte in data) {
    final factor = byte ^ remainder.removeAt(0);
    remainder.add(0);
    for (var i = 0; i < degree; i++) {
      remainder[i] ^= _gfMul(generator[generator.length - 2 - i], factor);
    }
  }
  return remainder;
}

class _BitBuffer {
  final List<bool> _bits = [];

  int get length => _bits.length;

  void append(int value, int count) {
    for (var i = count - 1; i >= 0; i--) {
      _bits.add((value >> i) & 1 == 1);
    }
  }

  List<int> toBytes() {
    final bytes = List<int>.filled((_bits.length + 7) ~/ 8, 0);
    for (var i = 0; i < _bits.length; i++) {
      if (_bits[i]) bytes[i >> 3] |= 0x80 >> (i & 7);
    }
    return bytes;
  }
}

class _MatrixBuilder {
  final int version;
  final int size;
  final List<List<bool>> modules;
  final List<List<bool>> isFunction;

  _MatrixBuilder(this.version)
    : size = 17 + 4 * version,
      modules = List.generate(
        17 + 4 * version,
        (_) => List.filled(17 + 4 * version, false),
      ),
      isFunction = List.generate(
        17 + 4 * version,
        (_) => List.filled(17 + 4 * version, false),
      );

  void _setFunction(int row, int col, bool dark) {
    modules[row][col] = dark;
    isFunction[row][col] = true;
  }

  void drawFunctionPatterns() {
    // Timing.
    for (var i = 0; i < size; i++) {
      _setFunction(6, i, i.isEven);
      _setFunction(i, 6, i.isEven);
    }

    _drawFinder(3, 3);
    _drawFinder(3, size - 4);
    _drawFinder(size - 4, 3);

    // Alignment patterns everywhere except under the three finders.
    final centers = _alignmentCenters[version - 1];
    for (final row in centers) {
      for (final col in centers) {
        final underFinder =
            (row == 6 && col == 6) ||
            (row == 6 && col == centers.last) ||
            (row == centers.last && col == 6);
        if (underFinder) continue;
        for (var dr = -2; dr <= 2; dr++) {
          for (var dc = -2; dc <= 2; dc++) {
            final distance = dr.abs() > dc.abs() ? dr.abs() : dc.abs();
            _setFunction(row + dr, col + dc, distance != 1);
          }
        }
      }
    }

    // Reserved now so data placement skips them; real bits arrive with the
    // chosen mask.
    drawFormatBits(0);
    _drawVersionBits();
  }

  void _drawFinder(int row, int col) {
    for (var dr = -4; dr <= 4; dr++) {
      for (var dc = -4; dc <= 4; dc++) {
        final r = row + dr, c = col + dc;
        if (r < 0 || r >= size || c < 0 || c >= size) continue;
        final distance = dr.abs() > dc.abs() ? dr.abs() : dc.abs();
        _setFunction(r, c, distance != 2 && distance != 4);
      }
    }
  }

  /// 15 bits: ECC level M (=0b00), mask, BCH remainder, all XOR 0x5412.
  void drawFormatBits(int mask) {
    final data = mask; // formatBits(M) == 0 → data = 0<<3 | mask
    var rem = data;
    for (var i = 0; i < 10; i++) {
      rem = (rem << 1) ^ ((rem >> 9) * 0x537);
    }
    final bits = ((data << 10) | rem) ^ 0x5412;

    bool bit(int i) => (bits >> i) & 1 == 1;

    // First copy, around the top-left finder.
    for (var i = 0; i <= 5; i++) {
      _setFunction(i, 8, bit(i));
    }
    _setFunction(7, 8, bit(6));
    _setFunction(8, 8, bit(7));
    _setFunction(8, 7, bit(8));
    for (var i = 9; i < 15; i++) {
      _setFunction(8, 14 - i, bit(i));
    }

    // Second copy, split between the other two finders.
    for (var i = 0; i < 8; i++) {
      _setFunction(8, size - 1 - i, bit(i));
    }
    for (var i = 8; i < 15; i++) {
      _setFunction(size - 15 + i, 8, bit(i));
    }
    _setFunction(size - 8, 8, true); // dark module
  }

  /// 18 bits of version info, only for version ≥ 7.
  void _drawVersionBits() {
    if (version < 7) return;
    var rem = version;
    for (var i = 0; i < 12; i++) {
      rem = (rem << 1) ^ ((rem >> 11) * 0x1F25);
    }
    final bits = (version << 12) | rem;
    for (var i = 0; i < 18; i++) {
      final bit = (bits >> i) & 1 == 1;
      final a = size - 11 + i % 3;
      final b = i ~/ 3;
      _setFunction(a, b, bit);
      _setFunction(b, a, bit);
    }
  }

  /// Zigzag placement: column pairs from the right, skipping the timing
  /// column; leftover remainder bits stay light.
  void drawCodewords(List<int> codewords) {
    var bitIndex = 0;
    final totalBits = codewords.length * 8;
    for (var right = size - 1; right >= 1; right -= 2) {
      if (right == 6) right = 5;
      for (var vert = 0; vert < size; vert++) {
        for (var j = 0; j < 2; j++) {
          final col = right - j;
          final upward = ((right + 1) & 2) == 0;
          final row = upward ? size - 1 - vert : vert;
          if (isFunction[row][col] || bitIndex >= totalBits) continue;
          modules[row][col] =
              (codewords[bitIndex >> 3] >> (7 - (bitIndex & 7))) & 1 == 1;
          bitIndex++;
        }
      }
    }
  }

  /// XOR of the mask pattern over data modules. Applying twice undoes it.
  void applyMask(int mask) {
    for (var row = 0; row < size; row++) {
      for (var col = 0; col < size; col++) {
        if (isFunction[row][col]) continue;
        final invert = switch (mask) {
          0 => (row + col) % 2 == 0,
          1 => row % 2 == 0,
          2 => col % 3 == 0,
          3 => (row + col) % 3 == 0,
          4 => (row ~/ 2 + col ~/ 3) % 2 == 0,
          5 => row * col % 2 + row * col % 3 == 0,
          6 => (row * col % 2 + row * col % 3) % 2 == 0,
          _ => ((row + col) % 2 + row * col % 3) % 2 == 0,
        };
        if (invert) modules[row][col] = !modules[row][col];
      }
    }
  }

  /// The four penalty rules of the spec (N1..N4).
  int penaltyScore() {
    var score = 0;

    // N1: runs of ≥5 same-colored modules, rows and columns.
    for (var axis = 0; axis < 2; axis++) {
      for (var i = 0; i < size; i++) {
        var run = 1;
        for (var j = 1; j < size; j++) {
          final current = axis == 0 ? modules[i][j] : modules[j][i];
          final previous = axis == 0 ? modules[i][j - 1] : modules[j - 1][i];
          if (current == previous) {
            run++;
            if (run == 5) score += 3;
            if (run > 5) score += 1;
          } else {
            run = 1;
          }
        }
      }
    }

    // N2: 2×2 blocks of one color.
    for (var row = 0; row < size - 1; row++) {
      for (var col = 0; col < size - 1; col++) {
        final color = modules[row][col];
        if (color == modules[row][col + 1] &&
            color == modules[row + 1][col] &&
            color == modules[row + 1][col + 1]) {
          score += 3;
        }
      }
    }

    // N3: finder-like pattern 10111010000 (or reversed) in rows and columns.
    const patternA = [
      true, false, true, true, true, false, true, //
      false, false, false, false,
    ];
    final patternB = patternA.reversed.toList();
    for (var axis = 0; axis < 2; axis++) {
      for (var i = 0; i < size; i++) {
        for (var j = 0; j <= size - 11; j++) {
          var matchesA = true, matchesB = true;
          for (var k = 0; k < 11; k++) {
            final module = axis == 0 ? modules[i][j + k] : modules[j + k][i];
            if (module != patternA[k]) matchesA = false;
            if (module != patternB[k]) matchesB = false;
          }
          if (matchesA || matchesB) score += 40;
        }
      }
    }

    // N4: dark-module balance, 10 points per 5% step away from 50%.
    var dark = 0;
    for (final row in modules) {
      for (final module in row) {
        if (module) dark++;
      }
    }
    final percent = dark * 100 ~/ (size * size);
    final deviation = (percent - 50).abs();
    score += (deviation ~/ 5) * 10;

    return score;
  }
}
