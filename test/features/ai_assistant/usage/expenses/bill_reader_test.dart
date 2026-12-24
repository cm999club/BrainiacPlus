import 'dart:io';

import 'package:brainiac_plus/core/pdf/pdf_text.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/expenses/bill_reader.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/expenses/expense.dart';
import 'package:flutter_test/flutter_test.dart';

Future<BillReading> _read(String name) async => readBill(
  await readPdfText(File('test/fixtures/bills/$name.pdf').readAsBytesSync()),
);

/// Lines of a bill, one under the other; «|» starts another column.
BillReading _lines(List<String> lines) => readBill(
  PdfText([
    for (final (i, line) in lines.indexed)
      for (final (c, cell) in line.split('|').indexed)
        PdfSegment(
          page: 0,
          x: 50.0 + 250 * c,
          y: 14.0 * i,
          width: cell.length * 5.0,
          size: 10,
          text: cell.trim(),
        ),
  ]),
);

void main() {
  test('an electricity bill in the format in force since July 2025', () async {
    final b = await _read('luce');
    expect(b.supplier, 'ENERGIA ESEMPIO');
    expect(b.category, ExpenseCategory.electricity);
    expect(b.total, 128.47);
    expect(b.issued, DateTime(2026, 11, 4));
    expect(b.due, DateTime(2026, 11, 24));
    expect(b.number, 'EE2026/004512');
    expect((b.from, b.to), (DateTime(2026, 9), DateTime(2026, 10, 31)));
    expect(b.kwh, 412);
    // The price of the whole share, not of the energy alone under it.
    expect(b.netPrice, 0.2035);
    expect(b.excise, 0.0227);
    expect(b.vat, 0.10);
    // Not 128.47 / 412 = 0.31, which has the standing charges in it.
    expect(b.tariff, closeTo(0.2488, 0.0001));
  });

  test('a gas bill: thousands, the due date under its word', () async {
    final b = await _read('gas');
    expect(b.category, ExpenseCategory.gas);
    expect(b.total, 1104.90);
    expect(b.due, DateTime(2027, 1, 7));
    expect(b.issued, DateTime(2026, 12, 12));
    expect(b.number, 'G-778812');
    expect(b.smc, 96);
    expect(b.tariff, isNull);
  });

  test('known suppliers, dates in words, amounts without cents', () {
    final b = _lines([
      'Fastweb S.p.A.',
      'La tua fibra per internet',
      'Data fattura | 1 dicembre 2026',
      'Totale fattura | 27 €',
      'Addebito su conto corrente il 20 dicembre 2026',
    ]);
    expect(b.supplier, 'Fastweb');
    expect(b.category, ExpenseCategory.internet);
    expect(b.total, 27);
    expect(b.issued, DateTime(2026, 12));
    expect(b.due, DateTime(2026, 12, 20));
  });

  test('what is not written stays empty: no guess', () {
    final b = _lines(['Gentile cliente,', 'le scriviamo per informarla.']);
    expect(b.empty, isTrue);
    expect(b.category, isNull);
    expect(b.kwh, isNull);
  });

  test('a credit and an empty box are not the total', () {
    expect(_lines(['Totale da pagare | -12,00 €']).total, isNull);
    expect(_lines(['Totale da pagare | 0 €']).total, isNull);
  });

  test('a period over the new year', () {
    final b = _lines(['Periodo di riferimento: dicembre - gennaio 2027']);
    expect((b.from, b.to), (DateTime(2026, 12), DateTime(2027, 1, 31)));
  });

  test('impossible dates are not dates', () {
    expect(_lines(['Termine di pagamento: 31/02/2027']).due, isNull);
  });

  test('Italian figures', () {
    expect(parseItalian('1.234,56'), 1234.56);
    expect(parseItalian('12'), 12);
    expect(parseItalian('1.23'), isNull);
  });
}
