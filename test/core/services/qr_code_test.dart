import 'dart:io';

import 'package:brainiac_plus/core/services/qr_code.dart';
import 'package:flutter_test/flutter_test.dart';

/// The encoder is verified module-by-module against `python-qrcode`, an
/// independent, widely deployed implementation: the golden files in
/// `qr_goldens/` were generated with the same payload, ECC level (M), byte
/// mode and mask pattern. Matching a battle-tested encoder bit-for-bit is the
/// closest a unit test gets to "a real camera reads this".
({String payload, int version, int mask, List<String> rows}) readGolden(
  String name,
) {
  final lines = File(
    'test/core/services/qr_goldens/$name.txt',
  ).readAsLinesSync();
  final payload = lines[0].substring('# payload='.length);
  final meta = RegExp(r'version=(\d+) mask=(\d+)').firstMatch(lines[1])!;
  return (
    payload: payload,
    version: int.parse(meta.group(1)!),
    mask: int.parse(meta.group(2)!),
    rows: lines.sublist(2).where((l) => l.isNotEmpty).toList(),
  );
}

void expectMatchesGolden(String name) {
  final golden = readGolden(name);
  final qr = encodeQr(golden.payload, forcedMask: golden.mask);

  expect(qr.version, golden.version, reason: 'versione scelta ($name)');
  expect(qr.size, golden.rows.length, reason: 'dimensione ($name)');

  final mismatches = <String>[];
  for (var row = 0; row < qr.size; row++) {
    for (var col = 0; col < qr.size; col++) {
      final expected = golden.rows[row][col] == '1';
      if (qr.moduleAt(row, col) != expected) {
        mismatches.add('($row,$col)');
      }
    }
  }
  expect(
    mismatches,
    isEmpty,
    reason:
        '$name: ${mismatches.length} moduli diversi: '
        '${mismatches.take(12).join(' ')}',
  );
}

void main() {
  group('encodeQr vs python-qrcode', () {
    // Il payload reale di appaiamento, con tutti e otto i mask: copre
    // insieme dati, Reed-Solomon, piazzamento zigzag, format bits e ogni
    // formula di mascheratura.
    for (var mask = 0; mask < 8; mask++) {
      test('payload di pairing, v4, mask $mask', () {
        expectMatchesGolden('pairing_v4_mask$mask');
      });
    }

    test('payload corto, v1', () {
      expectMatchesGolden('short_v1_mask0');
      expectMatchesGolden('short_v1_mask5');
    });

    // v8: due gruppi di blocchi RS interallacciati + version info (v≥7).
    test('payload lungo, v8 con version info', () {
      expectMatchesGolden('long_v8_mask0');
      expectMatchesGolden('long_v8_mask5');
    });

    // Il link d'appaiamento col punto d'incontro (2026-12-09): oltre la v10.
    test('link col punto d\'incontro, v11', () {
      expectMatchesGolden('relay_link_mask0');
      expectMatchesGolden('relay_link_mask3');
    });

    // v14: tre bit di resto dopo i dati; v15 la più grande.
    test('payload lunghi, v14 e v15', () {
      expectMatchesGolden('long_v14_mask6');
      expectMatchesGolden('long_v15_mask2');
    });
  });

  group('selezione automatica del mask', () {
    test(
      'sceglie un mask valido e il risultato coincide con quel mask forzato',
      () {
        const payload =
            'brainiacmic://pair?host=192.168.0.153&port=9465&code=ABCD-2345';
        final auto = encodeQr(payload);
        expect(auto.mask, inInclusiveRange(0, 7));

        final forced = encodeQr(payload, forcedMask: auto.mask);
        expect(
          auto.modules,
          forced.modules,
          reason:
              'auto-mask deve essere solo una scelta, non un percorso '
              'di codifica diverso',
        );
      },
    );
  });

  group('limiti', () {
    test(
      'oltre la capacità della versione 15 rifiuta con un errore chiaro',
      () {
        expect(() => encodeQr('x' * 413), throwsArgumentError);
      },
    );

    test('la versione cresce con il payload', () {
      expect(encodeQr('BRAINIAC').version, 1);
      expect(encodeQr('x' * 200).version, 10);
      expect(encodeQr('x' * 412).version, 15);
    });
  });
}
