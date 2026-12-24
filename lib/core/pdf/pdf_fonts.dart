/// What `pdf_text.dart` needs to turn the bytes a page shows into letters:
/// the tokens of a content stream, and a font's encoding and widths.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:dart_pdf_reader/dart_pdf_reader.dart';

class PdfOperator {
  const PdfOperator(this.name);
  final String name;
}

class PdfNameToken {
  const PdfNameToken(this.name);
  final String name;
}

/// The tokens of a content stream or of a CMap: [num], [PdfNameToken],
/// strings as [Uint8List], arrays as `List<Object>`, the rest as
/// [PdfOperator].
class PdfTokens {
  PdfTokens(this.bytes);

  final Uint8List bytes;
  int _at = 0;

  static bool _white(int c) =>
      c == 32 || c == 10 || c == 13 || c == 9 || c == 12 || c == 0;
  static bool _delimiter(int c) =>
      c == 0x28 || // (
      c == 0x29 ||
      c == 0x3C || // <
      c == 0x3E ||
      c == 0x5B || // [
      c == 0x5D ||
      c == 0x7B ||
      c == 0x7D ||
      c == 0x2F || // /
      c == 0x25; // %

  void _skip() {
    while (_at < bytes.length) {
      final c = bytes[_at];
      if (c == 0x25) {
        while (_at < bytes.length && bytes[_at] != 10 && bytes[_at] != 13) {
          _at++;
        }
      } else if (_white(c)) {
        _at++;
      } else {
        return;
      }
    }
  }

  String _word() {
    final from = _at;
    while (_at < bytes.length &&
        !_white(bytes[_at]) &&
        !_delimiter(bytes[_at])) {
      _at++;
    }
    return latin1.decode(Uint8List.sublistView(bytes, from, _at));
  }

  /// The next token; null at the end.
  Object? next([int depth = 0]) {
    _skip();
    if (_at >= bytes.length) return null;
    final c = bytes[_at];
    switch (c) {
      case 0x2F:
        _at++;
        return PdfNameToken(_unescape(_word()));
      case 0x28:
        return _literal();
      case 0x3C:
        if (_at + 1 < bytes.length && bytes[_at + 1] == 0x3C) {
          _at += 2;
          return const PdfOperator('<<');
        }
        return _hex();
      case 0x3E:
        _at += _at + 1 < bytes.length && bytes[_at + 1] == 0x3E ? 2 : 1;
        return const PdfOperator('>>');
      case 0x5B:
        _at++;
        final out = <Object>[];
        while (true) {
          final t = next(depth + 1);
          if (t == null || (t is PdfOperator && t.name == ']')) return out;
          if (depth < 16) out.add(t);
        }
      case 0x5D:
        _at++;
        return const PdfOperator(']');
      case 0x29 || 0x7B || 0x7D:
        _at++;
        return PdfOperator(String.fromCharCode(c));
    }
    final word = _word();
    final number = num.tryParse(word);
    if (number != null) return number;
    if (word == 'ID') _skipInlineImage();
    return PdfOperator(word);
  }

  /// The bytes of a picture inside the page are not tokens.
  void _skipInlineImage() {
    while (_at + 2 < bytes.length) {
      if (_white(bytes[_at]) &&
          bytes[_at + 1] == 0x45 &&
          bytes[_at + 2] == 0x49 &&
          (_at + 3 >= bytes.length || _white(bytes[_at + 3]))) {
        _at += 3;
        return;
      }
      _at++;
    }
    _at = bytes.length;
  }

  static String _unescape(String name) => name.contains('#')
      ? name.replaceAllMapped(
          RegExp('#([0-9A-Fa-f]{2})'),
          (m) => String.fromCharCode(int.parse(m[1]!, radix: 16)),
        )
      : name;

  Uint8List _hex() {
    _at++;
    final out = BytesBuilder();
    int? high;
    while (_at < bytes.length && bytes[_at] != 0x3E) {
      final c = bytes[_at++];
      final v = switch (c) {
        >= 0x30 && <= 0x39 => c - 0x30,
        >= 0x41 && <= 0x46 => c - 0x37,
        >= 0x61 && <= 0x66 => c - 0x57,
        _ => -1,
      };
      if (v < 0) continue;
      if (high == null) {
        high = v;
      } else {
        out.addByte(high << 4 | v);
        high = null;
      }
    }
    _at++;
    if (high != null) out.addByte(high << 4);
    return out.takeBytes();
  }

  Uint8List _literal() {
    _at++;
    final out = BytesBuilder();
    var open = 1;
    while (_at < bytes.length) {
      final c = bytes[_at++];
      if (c == 0x28) open++;
      if (c == 0x29 && --open == 0) break;
      if (c != 0x5C) {
        out.addByte(c);
        continue;
      }
      if (_at >= bytes.length) break;
      final e = bytes[_at++];
      switch (e) {
        case 0x6E:
          out.addByte(10);
        case 0x72:
          out.addByte(13);
        case 0x74:
          out.addByte(9);
        case 0x62:
          out.addByte(8);
        case 0x66:
          out.addByte(12);
        case 13:
          if (_at < bytes.length && bytes[_at] == 10) _at++;
        case 10:
          break;
        case >= 0x30 && <= 0x37:
          var v = e - 0x30;
          for (var i = 0; i < 2 && _at < bytes.length; i++) {
            final d = bytes[_at];
            if (d < 0x30 || d > 0x37) break;
            v = v * 8 + d - 0x30;
            _at++;
          }
          out.addByte(v & 0xFF);
        default:
          out.addByte(e);
      }
    }
    return out.takeBytes();
  }
}

/// How a font turns codes into letters, and how wide they are.
class PdfFont {
  PdfFont._(
    this.composite,
    this._unicode,
    this._encoding,
    this._widths,
    this._defaultWidth,
  );

  /// Two bytes a letter.
  final bool composite;

  /// The font's own table, when it has one: it wins.
  final Map<int, String> _unicode;
  final Map<int, String> _encoding;

  /// In units of the type's height.
  final Map<int, double> _widths;
  final double _defaultWidth;

  /// (code, width, letters) of every glyph in [codes]. A letter that cannot
  /// be known is a �: a figure with one is not a figure.
  Iterable<(int, double, String)> decode(Uint8List codes) sync* {
    final step = composite ? 2 : 1;
    for (var i = 0; i + step <= codes.length; i += step) {
      final code = composite ? codes[i] << 8 | codes[i + 1] : codes[i];
      yield (
        code,
        _widths[code] ?? _defaultWidth,
        _unicode[code] ?? _encoding[code] ?? '\uFFFD',
      );
    }
  }

  static Future<PdfFont> read(
    PDFDocument doc,
    ObjectResolver resolver,
    PDFDictionary font,
  ) async {
    Future<PDFObject?> get(PDFDictionary? d, String key) async =>
        doc.resolve<PDFObject>(d?[PDFName(key)]);

    final subtype = await get(font, 'Subtype');
    final composite = subtype is PDFName && subtype.value == 'Type0';
    final toUnicode = await get(font, 'ToUnicode');
    final unicode = toUnicode is PDFStreamObject
        ? readToUnicode(await toUnicode.read(resolver))
        : const <int, String>{};
    final widths = <int, double>{};

    if (composite) {
      final kids = await get(font, 'DescendantFonts');
      final kid = kids is PDFArray && kids.isNotEmpty
          ? await doc.resolve<PDFObject>(kids[0])
          : null;
      final cid = kid is PDFDictionary ? kid : null;
      final dw = await get(cid, 'DW');
      final w = await get(cid, 'W');
      if (w is PDFArray) {
        var i = 0;
        while (i + 1 < w.length) {
          final first = await doc.resolve<PDFObject>(w[i]);
          final second = await doc.resolve<PDFObject>(w[i + 1]);
          if (first is! PDFNumber) break;
          if (second is PDFArray) {
            for (var k = 0; k < second.length; k++) {
              final v = await doc.resolve<PDFObject>(second[k]);
              if (v is PDFNumber) {
                widths[first.toInt() + k] = v.toDouble() / 1000;
              }
            }
            i += 2;
          } else {
            final v = i + 2 < w.length
                ? await doc.resolve<PDFObject>(w[i + 2])
                : null;
            if (second is! PDFNumber || v is! PDFNumber) break;
            for (var c = first.toInt(); c <= second.toInt() && c < 65536; c++) {
              widths[c] = v.toDouble() / 1000;
            }
            i += 3;
          }
        }
      }
      return PdfFont._(
        true,
        unicode,
        const {},
        widths,
        dw is PDFNumber ? dw.toDouble() / 1000 : 1,
      );
    }

    final first = await get(font, 'FirstChar');
    final list = await get(font, 'Widths');
    // A Type3 font measures in its own units; the others in thousandths.
    var unit = 1 / 1000;
    final matrix = await get(font, 'FontMatrix');
    if (subtype is PDFName &&
        subtype.value == 'Type3' &&
        matrix is PDFArray &&
        matrix.isNotEmpty &&
        matrix[0] is PDFNumber) {
      unit = (matrix[0] as PDFNumber).toDouble().abs();
    }
    if (list is PDFArray) {
      final from = first is PDFNumber ? first.toInt() : 0;
      for (var i = 0; i < list.length; i++) {
        final v = await doc.resolve<PDFObject>(list[i]);
        if (v is PDFNumber) widths[from + i] = v.toDouble() * unit;
      }
    }
    return PdfFont._(false, unicode, await _encodingOf(get, font), widths, 0.5);
  }

  static Future<Map<int, String>> _encodingOf(
    Future<PDFObject?> Function(PDFDictionary?, String) get,
    PDFDictionary font,
  ) async {
    final out = <int, String>{
      for (var c = 32; c < 256; c++) c: _winAnsi[c] ?? String.fromCharCode(c),
    };
    final encoding = await get(font, 'Encoding');
    if (encoding is! PDFDictionary) return out;
    final differences = await get(encoding, 'Differences');
    if (differences is! PDFArray) return out;
    var code = 0;
    for (final d in differences) {
      if (d is PDFNumber) code = d.toInt();
      if (d is PDFName) {
        final letters = glyphLetters(d.value);
        if (letters == null) {
          out.remove(code);
        } else {
          out[code] = letters;
        }
        code++;
      }
    }
    return out;
  }
}

/// A ToUnicode CMap: code → letters.
Map<int, String> readToUnicode(Uint8List bytes) {
  int value(Uint8List b) => b.fold(0, (v, x) => v << 8 | x);
  String letters(Uint8List b, [int add = 0]) {
    final units = [
      for (var i = 0; i + 1 < b.length; i += 2) b[i] << 8 | b[i + 1],
    ];
    if (units.isEmpty) return b.isEmpty ? '' : String.fromCharCode(b[0] + add);
    units[units.length - 1] += add;
    return String.fromCharCodes(units);
  }

  final out = <int, String>{};
  final tokens = PdfTokens(bytes);
  final args = <Object>[];
  while (true) {
    final t = tokens.next();
    if (t == null) return out;
    if (t is! PdfOperator) {
      args.add(t);
      continue;
    }
    if (t.name == 'endbfchar') {
      for (var i = 0; i + 1 < args.length; i += 2) {
        final (from, to) = (args[i], args[i + 1]);
        if (from is Uint8List && to is Uint8List) {
          out[value(from)] = letters(to);
        }
      }
    } else if (t.name == 'endbfrange') {
      for (var i = 0; i + 2 < args.length; i += 3) {
        final (from, to, dest) = (args[i], args[i + 1], args[i + 2]);
        if (from is! Uint8List || to is! Uint8List) continue;
        final (a, b) = (value(from), value(to));
        for (var c = a; c <= b && c - a < 65536; c++) {
          if (dest is Uint8List) {
            out[c] = letters(dest, c - a);
          } else if (dest is List && c - a < dest.length) {
            final d = dest[c - a];
            if (d is Uint8List) out[c] = letters(d);
          }
        }
      }
    }
    args.clear();
  }
}

/// The letters of a glyph's name («egrave», «uni20AC»); null when unknown.
String? glyphLetters(String name) {
  final known = _glyphs[name];
  if (known != null) return known;
  final uni = RegExp(r'^(?:uni|u)([0-9A-Fa-f]{4,6})').firstMatch(name);
  if (uni != null) {
    final code = int.parse(uni[1]!, radix: 16);
    return code <= 0x10FFFF ? String.fromCharCode(code) : null;
  }
  if (name.length == 1) return name;
  final accent = RegExp(
    r'^([A-Za-z])(grave|acute|circumflex|dieresis|tilde|cedilla|caron|ring)$',
  ).firstMatch(name);
  if (accent != null) {
    final row = _accents[accent[2]!]!;
    final i = row.$1.indexOf(accent[1]!);
    return i < 0 ? accent[1] : row.$2[i];
  }
  final dot = name.indexOf('.');
  return dot > 0 ? glyphLetters(name.substring(0, dot)) : null;
}

const _accents = <String, (String, String)>{
  'grave': ('AEIOUaeiou', 'ÀÈÌÒÙàèìòù'),
  'acute': ('AEIOUYaeiouy', 'ÁÉÍÓÚÝáéíóúý'),
  'circumflex': ('AEIOUaeiou', 'ÂÊÎÔÛâêîôû'),
  'dieresis': ('AEIOUaeiouy', 'ÄËÏÖÜäëïöüÿ'),
  'tilde': ('ANOano', 'ÃÑÕãñõ'),
  'cedilla': ('Cc', 'Çç'),
  'caron': ('SZsz', 'ŠŽšž'),
  'ring': ('Aa', 'Åå'),
};

const _glyphs = <String, String>{
  'space': ' ', 'nbspace': ' ', 'zero': '0', 'one': '1', 'two': '2', //
  'three': '3', 'four': '4', 'five': '5', 'six': '6', 'seven': '7',
  'eight': '8', 'nine': '9', 'period': '.', 'comma': ',', 'colon': ':',
  'semicolon': ';', 'hyphen': '-', 'minus': '-', 'endash': '–',
  'emdash': '—', 'slash': '/', 'backslash': r'\', 'percent': '%',
  'plus': '+', 'equal': '=', 'asterisk': '*', 'ampersand': '&', 'at': '@',
  'numbersign': '#', 'dollar': r'$', 'sterling': '£', 'Euro': '€',
  'euro': '€', 'parenleft': '(', 'parenright': ')', 'bracketleft': '[',
  'bracketright': ']', 'braceleft': '{', 'braceright': '}', 'less': '<',
  'greater': '>', 'question': '?', 'exclam': '!', 'quotesingle': "'",
  'quotedbl': '"', 'quoteright': '’', 'quoteleft': '‘',
  'quotedblleft': '“', 'quotedblright': '”', 'guillemotleft': '«',
  'guillemotright': '»', 'underscore': '_', 'bar': '|', 'bullet': '•',
  'periodcentered': '·', 'ellipsis': '…', 'degree': '°',
  'ordmasculine': 'º', 'ordfeminine': 'ª', 'multiply': '×',
  'twosuperior': '²', 'threesuperior': '³', 'section': '§',
  'copyright': '©', 'registered': '®', 'trademark': '™', 'fi': 'fi',
  'fl': 'fl', 'ff': 'ff', 'ffi': 'ffi', 'ffl': 'ffl', 'germandbls': 'ß',
};

const _winAnsi = <int, String>{
  0x80: '€', 0x82: '‚', 0x83: 'ƒ', 0x84: '„', 0x85: '…', 0x86: '†', //
  0x87: '‡', 0x88: 'ˆ', 0x89: '‰', 0x8A: 'Š', 0x8B: '‹', 0x8C: 'Œ',
  0x8E: 'Ž', 0x91: '‘', 0x92: '’', 0x93: '“', 0x94: '”', 0x95: '•',
  0x96: '–', 0x97: '—', 0x98: '˜', 0x99: '™', 0x9A: 'š', 0x9B: '›',
  0x9C: 'œ', 0x9E: 'ž', 0x9F: 'Ÿ', 0xA0: ' ', 0xAD: '-',
};
