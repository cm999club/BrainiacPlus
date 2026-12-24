import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/pdf/pdf_fonts.dart';
import 'package:brainiac_plus/core/pdf/pdf_text.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _bill(String name) =>
    File('test/fixtures/bills/$name.pdf').readAsBytesSync();

Matcher _fails(PdfProblem p) =>
    throwsA(isA<PdfTextException>().having((e) => e.problem, 'problem', p));

void main() {
  test('reads a page printed by a browser: two-byte fonts, columns', () async {
    final text = await readPdfText(_bill('luce'));
    expect(text.pages, 2);
    expect(text.plain, contains('IMPORTO TOTALE DA PAGARE'));
    expect(text.plain, contains('128,47 €'));
    expect(text.plain, isNot(contains('\uFFFD')));
    final label = text.segments.firstWhere((s) => s.text.startsWith('Termine'));
    final value = text.segments.firstWhere((s) => s.text == '24/11/2026');
    expect((label.y - value.y).abs(), lessThan(1));
    expect(value.x, greaterThan(label.right));
  });

  test('reads a font without its own table (WinAnsi)', () async {
    final text = await readPdfText(_bill('gas'));
    expect(text.plain, contains('€ 1.104,90'));
    expect(text.empty, isFalse);
  });

  test('a scan has no words, and says so', () async {
    expect((await readPdfText(_bill('scansione'))).empty, isTrue);
  });

  test('a file with a password is told from a broken one', () async {
    await expectLater(
      readPdfText(_bill('protetta')),
      _fails(PdfProblem.protected),
    );
    await expectLater(
      readPdfText(utf8.encode('non sono un PDF')),
      _fails(PdfProblem.unreadable),
    );
    await expectLater(readPdfText(Uint8List(0)), _fails(PdfProblem.unreadable));
    await expectLater(
      readPdfText(Uint8List(kPdfMaxBytes + 1)),
      _fails(PdfProblem.tooBig),
    );
  });

  test('any cut or dirtied file ends in words or in a refusal', () async {
    final whole = _bill('gas');
    for (final n in [20, 400, 900, 1500]) {
      final cut = Uint8List.fromList(whole.sublist(0, n));
      final dirty = Uint8List.fromList(whole)..fillRange(n, n + 40, 0x28);
      for (final bytes in [cut, dirty]) {
        try {
          await readPdfText(bytes, limit: const Duration(seconds: 5));
        } on PdfTextException {
          // Refused, as it should.
        }
      }
    }
  });

  test('a reading that does not end is stopped', () async {
    await expectLater(
      readPdfText(_bill('luce'), limit: Duration.zero),
      _fails(PdfProblem.slow),
    );
  });

  test('tokens: escapes, nested strings, arrays, pictures inside', () {
    final t = PdfTokens(
      latin1.encode(r'[(a\)\(b(c)\101) -12.5 <4142>] TJ /A#42 BI ID xx) EI Q'),
    );
    final list = t.next()! as List<Object>;
    expect(latin1.decode(list[0] as Uint8List), 'a)(b(c)A');
    expect(list[1], -12.5);
    expect(latin1.decode(list[2] as Uint8List), 'AB');
    expect((t.next()! as PdfOperator).name, 'TJ');
    expect((t.next()! as PdfNameToken).name, 'AB');
    expect((t.next()! as PdfOperator).name, 'BI');
    expect((t.next()! as PdfOperator).name, 'ID');
    expect((t.next()! as PdfOperator).name, 'Q');
    expect(t.next(), isNull);
  });

  test('a CMap gives letters to single codes and to ranges', () {
    final map = readToUnicode(
      latin1.encode(
        '1 beginbfchar <0003> <20AC> endbfchar '
        '2 beginbfrange <0010> <0012> <0061> <0020> <0021> [<0066> <0066006C>]'
        ' endbfrange',
      ),
    );
    expect(map, {3: '€', 16: 'a', 17: 'b', 18: 'c', 32: 'f', 33: 'fl'});
  });

  test('the names of glyphs', () {
    expect(glyphLetters('egrave'), 'è');
    expect(glyphLetters('Euro'), '€');
    expect(glyphLetters('uni20AC'), '€');
    expect(glyphLetters('seven.tnum'), '7');
    expect(glyphLetters('g123'), isNull);
  });
}
