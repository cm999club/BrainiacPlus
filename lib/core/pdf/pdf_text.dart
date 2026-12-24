/// The words of a PDF with where they stand on the page, read in Dart on
/// this computer: nothing leaves it and no program is started.
///
/// `dart_pdf_reader` opens the file and unpacks its streams; what draws the
/// text (fonts, encodings, positions) is read here. Pictures are not read:
/// a scanned bill has no words, and [PdfText.empty] says so.
library;

import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dart_pdf_reader/dart_pdf_reader.dart';

import 'pdf_fonts.dart';

/// A run of words without a wide gap inside: a label, a cell, a sentence.
class PdfSegment {
  const PdfSegment({
    required this.page,
    required this.x,
    required this.y,
    required this.width,
    required this.size,
    required this.text,
  });

  final int page;

  /// Left edge, and the baseline measured **down** from an arbitrary top.
  final double x;
  final double y;
  final double width;

  /// The height of the type.
  final double size;
  final String text;

  double get right => x + width;

  @override
  String toString() => 'p$page (${x.round()},${y.round()}) $text';
}

class PdfText {
  const PdfText(this.segments, {this.pages = 0});

  /// In reading order: page, line, left to right.
  final List<PdfSegment> segments;
  final int pages;

  /// No words at all: a scan, or a file made of pictures.
  bool get empty => segments.fold(0, (n, s) => n + s.text.length) < 20;

  /// The lines, for whoever reads sentences and not columns.
  String get plain {
    final out = StringBuffer();
    PdfSegment? last;
    for (final s in segments) {
      if (last != null) {
        out.write(
          last.page == s.page && (last.y - s.y).abs() < 0.01 ? '  ' : '\n',
        );
      }
      out.write(s.text);
      last = s;
    }
    return out.toString();
  }
}

/// Why a file was not read.
enum PdfProblem {
  /// Not a PDF, or a broken one.
  unreadable,

  /// Closed with a password, or with permissions that encrypt it.
  protected,

  /// Over [kPdfMaxBytes].
  tooBig,

  /// Took longer than the limit.
  slow,
}

class PdfTextException implements Exception {
  const PdfTextException(this.problem);
  final PdfProblem problem;

  @override
  String toString() => 'PdfTextException(${problem.name})';
}

const kPdfMaxBytes = 25 * 1024 * 1024;

/// A bill says what matters in the first pages.
const _maxPages = 30;
const _maxGlyphs = 400000;

/// Reads [bytes] in an isolate of its own that is closed after [limit]: a
/// file from outside must not be able to hang the window.
Future<PdfText> readPdfText(
  Uint8List bytes, {
  Duration limit = const Duration(seconds: 20),
}) async {
  if (bytes.length > kPdfMaxBytes) {
    throw const PdfTextException(PdfProblem.tooBig);
  }
  final port = ReceivePort();
  Isolate? isolate;
  try {
    isolate = await Isolate.spawn(
      _work,
      (port.sendPort, TransferableTypedData.fromList([bytes])),
      onError: port.sendPort,
      onExit: port.sendPort,
    );
    final answer = await port.first.timeout(limit);
    return switch (answer) {
      PdfText() => answer,
      PdfProblem() => throw PdfTextException(answer),
      _ => throw const PdfTextException(PdfProblem.unreadable),
    };
  } on TimeoutException {
    throw const PdfTextException(PdfProblem.slow);
  } finally {
    isolate?.kill(priority: Isolate.immediate);
    port.close();
  }
}

Future<void> _work((SendPort, TransferableTypedData) job) async {
  Object answer;
  try {
    answer = await extractPdfText(job.$2.materialize().asUint8List());
  } on PdfTextException catch (e) {
    answer = e.problem;
  } catch (_) {
    answer = PdfProblem.unreadable;
  }
  job.$1.send(answer);
}

/// The reading itself, on the caller's isolate. Use [readPdfText].
Future<PdfText> extractPdfText(Uint8List bytes) async {
  final PDFDocument doc;
  final PDFPages pages;
  try {
    doc = await PDFParser(ByteStream(bytes)).parse();
    if (doc.mainTrailer[const PDFName('Encrypt')] != null) {
      throw const PdfTextException(PdfProblem.protected);
    }
    pages = await (await doc.catalog).getPages();
  } on PdfTextException {
    rethrow;
  } catch (_) {
    throw const PdfTextException(PdfProblem.unreadable);
  }
  final segments = <PdfSegment>[];
  final fonts = <Object, PdfFont>{};
  var budget = _maxGlyphs;
  for (var i = 0; i < math.min(pages.pageCount, _maxPages); i++) {
    try {
      final page = pages.getPageAtIndex(i);
      final resources = await doc.resolve<PDFDictionary>(
        page.getOrInherited(const PDFName('Resources')),
      );
      final content = BytesBuilder(copy: false);
      for (final s in await page.contentStreams ?? const <PDFStreamObject>[]) {
        content
          ..add(await s.read(page.objectResolver))
          // Streams are cut between two words: never glue them.
          ..addByte(0x0A);
      }
      final reader = _PageReader(doc, page.objectResolver, fonts, budget);
      await reader.run(content.takeBytes(), resources, const _Matrix(), 0);
      budget = reader.budget;
      segments.addAll(_segments(reader.glyphs, i));
    } catch (_) {
      // One broken page does not hide the others.
    }
  }
  return PdfText(segments, pages: pages.pageCount);
}

class _Matrix {
  const _Matrix([
    this.a = 1,
    this.b = 0,
    this.c = 0,
    this.d = 1,
    this.e = 0,
    this.f = 0,
  ]);

  final double a, b, c, d, e, f;

  /// This, then [m].
  _Matrix then(_Matrix m) => _Matrix(
    a * m.a + b * m.c,
    a * m.b + b * m.d,
    c * m.a + d * m.c,
    c * m.b + d * m.d,
    e * m.a + f * m.c + m.e,
    e * m.b + f * m.d + m.f,
  );
}

class _Glyph {
  const _Glyph(this.x, this.y, this.right, this.size, this.text);
  final double x, y, right, size;
  final String text;
}

/// What `q` puts aside and `Q` brings back.
class _State {
  _State(this.ctm);
  _State.of(_State s)
    : ctm = s.ctm,
      font = s.font,
      size = s.size,
      charSpace = s.charSpace,
      wordSpace = s.wordSpace,
      scale = s.scale,
      leading = s.leading,
      rise = s.rise;

  _Matrix ctm;
  PdfFont? font;
  double size = 0;
  double charSpace = 0;
  double wordSpace = 0;
  double scale = 1;
  double leading = 0;
  double rise = 0;
}

class _PageReader {
  _PageReader(this.doc, this.resolver, this.fonts, this.budget);

  final PDFDocument doc;
  final ObjectResolver resolver;
  final Map<Object, PdfFont> fonts;
  int budget;
  final glyphs = <_Glyph>[];

  Future<PdfFont?> _font(PDFDictionary? resources, String name) async {
    final all = await doc.resolve<PDFDictionary>(
      resources?[const PDFName('Font')],
    );
    final ref = all?[PDFName(name)];
    if (ref == null) return null;
    final Object key = ref is PDFObjectReference ? ref.objectId : ref;
    return fonts[key] ??= await PdfFont.read(
      doc,
      resolver,
      (await doc.resolve<PDFDictionary>(ref))!,
    );
  }

  Future<void> run(
    Uint8List content,
    PDFDictionary? resources,
    _Matrix base,
    int depth,
  ) async {
    final tokens = PdfTokens(content);
    var state = _State(base);
    final saved = <_State>[];
    var line = const _Matrix();
    var text = const _Matrix();
    final args = <Object>[];

    double n(int i) =>
        i < args.length && args[i] is num ? (args[i] as num).toDouble() : 0;
    void move(double x, double y) =>
        text = line = _Matrix(1, 0, 0, 1, x, y).then(line);

    void show(Uint8List codes) {
      final font = state.font;
      if (font == null) return;
      for (final (code, width, chars) in font.decode(codes)) {
        if (budget-- <= 0) return;
        final at = _Matrix(
          state.size * state.scale,
          0,
          0,
          state.size,
          0,
          state.rise,
        ).then(text).then(state.ctm);
        final advance =
            (width * state.size +
                state.charSpace +
                (code == 32 && !font.composite ? state.wordSpace : 0)) *
            state.scale;
        final height = math.sqrt(at.c * at.c + at.d * at.d);
        // Text turned on its side is a note on the margin, not a figure.
        if (at.b.abs() <= at.a.abs() * 0.1 && height > 0 && at.a > 0) {
          glyphs.add(_Glyph(at.e, -at.f, at.e + width * at.a, height, chars));
        }
        text = _Matrix(1, 0, 0, 1, advance, 0).then(text);
      }
    }

    while (true) {
      final t = tokens.next();
      if (t == null) break;
      if (t is! PdfOperator) {
        if (args.length < 64) args.add(t);
        continue;
      }
      switch (t.name) {
        case 'q':
          if (saved.length < 256) saved.add(_State.of(state));
        case 'Q':
          if (saved.isNotEmpty) state = saved.removeLast();
        case 'cm':
          state.ctm = _Matrix(
            n(0),
            n(1),
            n(2),
            n(3),
            n(4),
            n(5),
          ).then(state.ctm);
        case 'BT':
          text = line = const _Matrix();
        case 'Tf':
          state.size = n(1);
          final name = args.firstOrNull;
          if (name is PdfNameToken) {
            state.font = await _font(resources, name.name);
          }
        case 'Tc':
          state.charSpace = n(0);
        case 'Tw':
          state.wordSpace = n(0);
        case 'Tz':
          state.scale = n(0) / 100;
        case 'TL':
          state.leading = n(0);
        case 'Ts':
          state.rise = n(0);
        case 'Td':
          move(n(0), n(1));
        case 'TD':
          state.leading = -n(1);
          move(n(0), n(1));
        case 'Tm':
          text = line = _Matrix(n(0), n(1), n(2), n(3), n(4), n(5));
        case 'T*':
          move(0, -state.leading);
        case 'Tj':
          if (args.lastOrNull case final Uint8List s) show(s);
        case "'":
          move(0, -state.leading);
          if (args.lastOrNull case final Uint8List s) show(s);
        case '"':
          state.wordSpace = n(0);
          state.charSpace = n(1);
          move(0, -state.leading);
          if (args.lastOrNull case final Uint8List s) show(s);
        case 'TJ':
          if (args.lastOrNull case final List<Object> parts
              when parts is! Uint8List) {
            for (final p in parts) {
              if (p is Uint8List) show(p);
              if (p is num) {
                text = _Matrix(
                  1,
                  0,
                  0,
                  1,
                  -p / 1000 * state.size * state.scale,
                  0,
                ).then(text);
              }
            }
          }
        case 'Do':
          final name = args.lastOrNull;
          if (name is PdfNameToken && depth < 8 && budget > 0) {
            await _form(name.name, resources, state.ctm, depth);
          }
      }
      args.clear();
    }
  }

  /// A piece of page drawn from elsewhere: many bills are one of these.
  Future<void> _form(
    String name,
    PDFDictionary? resources,
    _Matrix ctm,
    int depth,
  ) async {
    final all = await doc.resolve<PDFDictionary>(
      resources?[const PDFName('XObject')],
    );
    final form = await doc.resolve(all?[PDFName(name)]);
    if (form is! PDFStreamObject) return;
    final dict = form.dictionary;
    final kind = await doc.resolve(dict[const PDFName('Subtype')]);
    if (kind is! PDFName || kind.value != 'Form') return;
    final m = await doc.resolve(dict[const PDFName('Matrix')]);
    final v = [
      if (m is PDFArray)
        for (final e in m)
          if (e is PDFNumber) e.toDouble(),
    ];
    final own = await doc.resolve(dict[const PDFName('Resources')]);
    await run(
      await form.read(resolver),
      own is PDFDictionary ? own : resources,
      (v.length == 6
              ? _Matrix(v[0], v[1], v[2], v[3], v[4], v[5])
              : const _Matrix())
          .then(ctm),
      depth + 1,
    );
  }
}

/// Glyphs to lines, lines to segments: letters close together are a word, a
/// gap is a space, a wide one starts another cell.
List<PdfSegment> _segments(List<_Glyph> glyphs, int page) {
  if (glyphs.isEmpty) return const [];
  final byLine = [...glyphs]
    ..sort((a, b) {
      final y = a.y.compareTo(b.y);
      return y != 0 ? y : a.x.compareTo(b.x);
    });
  final lines = <List<_Glyph>>[];
  for (final g in byLine) {
    final line = lines.lastOrNull;
    if (line != null &&
        (g.y - line.first.y).abs() <=
            0.25 * math.min(g.size, line.first.size)) {
      line.add(g);
    } else {
      lines.add([g]);
    }
  }
  final out = <PdfSegment>[];
  for (final line in lines) {
    line.sort((a, b) => a.x.compareTo(b.x));
    final y = line.first.y;
    final word = StringBuffer();
    var from = line.first.x;
    var end = from;
    var size = 0.0;
    void close() {
      final text = word.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
      if (text.isNotEmpty) {
        out.add(
          PdfSegment(
            page: page,
            x: from,
            y: y,
            width: end - from,
            size: size,
            text: text,
          ),
        );
      }
      word.clear();
      size = 0;
    }

    _Glyph? last;
    for (final g in line) {
      if (last != null) {
        // The same letter printed twice to look bold.
        if (g.text == last.text && (g.x - last.x).abs() < 0.12 * g.size) {
          continue;
        }
        final gap = g.x - end;
        if (gap > 1.1 * g.size) {
          close();
          from = g.x;
        } else if (gap > 0.17 * g.size) {
          word.write(' ');
        }
      }
      word.write(g.text);
      if (g.text.trim().isNotEmpty || last == null) {
        end = math.max(last == null ? g.right : end, g.right);
      }
      size = math.max(size, g.size);
      last = g;
    }
    close();
  }
  return out;
}
