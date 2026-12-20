import 'package:brainiac_plus/core/model_catalog/figures.dart';
import 'package:flutter_test/flutter_test.dart';

/// GiB written «GB» with a decimal comma, as everywhere in the app; the
/// source's decimal figure only where the source is quoted.
void main() {
  test('gib is a binary gigabyte', () {
    expect(gib, 1073741824);
  });

  group('sizeGb: one decimal under 10, an integer from 10', () {
    test('3,1', () => expect(sizeGb(3300000000), '3,1'));
    test('19', () => expect(sizeGb(20354848448), '19'));
    test('2,0', () => expect(sizeGb(2132696762), '2,0'));
    test('6,5', () => expect(sizeGb(6938078334), '6,5'));
    test('0,0', () => expect(sizeGb(0), '0,0'));
  });

  group('vramGb: always one decimal', () {
    test('31,9', () => expect(vramGb(34208743424), '31,9'));
    test('22,2', () => expect(vramGb(23837068493), '22,2'));
  });

  group('diskGb: TB from one TiB', () {
    test('1,8 TB', () => expect(diskGb(1870 * gib), '1,8 TB'));
    test('12 GB', () => expect(diskGb(12 * gib), '12 GB'));
  });

  group('free space is rounded down: never more room than there is', () {
    test('18,9 GB reads 18', () {
      expect(freeGb((18.9 * gib).round()), '18');
      expect(diskGb((18.9 * gib).round()), '18 GB');
    });
    test('4,46 GB reads 4,4', () {
      expect(freeGb((4.46 * gib).round()), '4,4');
      expect(diskGb((4.46 * gib).round()), '4,4 GB');
    });
    test('1,99 TB reads 1,9 TB', () {
      expect(diskGb((1.99 * 1024 * gib).round()), '1,9 TB');
    });
    test('exact figures stay', () {
      expect(freeGb(12 * gib), '12');
      expect(freeGb(gib), '1,0');
    });
  });

  test('ramGb is an integer', () {
    expect(ramGb(130144546816), '121');
  });

  test('decimalGb is the source\'s billion bytes', () {
    expect(decimalGb(3300000000), '3,3');
  });

  group('progressLine', () {
    test('done, total, percent floored and the time left', () {
      expect(
        progressLine(
          done: 2254857830,
          total: 6227702579,
          elapsed: const Duration(seconds: 40),
        ),
        '2,1 di 5,8 GB · 36 % · circa 1 min',
      );
    });

    test('no time left before anything arrived', () {
      expect(
        progressLine(
          done: 0,
          total: 6227702579,
          elapsed: const Duration(seconds: 1),
        ),
        '0,0 di 5,8 GB · 0 %',
      );
    });

    test('no time left in the first seconds', () {
      expect(
        progressLine(
          done: 2254857830,
          total: 6227702579,
          elapsed: const Duration(seconds: 2),
        ),
        '2,1 di 5,8 GB · 36 %',
      );
    });

    test('the time left paces only the bytes that came now', () {
      // Resumed at 4,5 GB of 7,8; 0,2 GB more in 10 s (20 MB/s): about
      // 167 s are left, not the 7 s that 4,7 GB in 10 s would say.
      expect(
        progressLine(
          done: 4831838208 + 200000000,
          total: 8380286436,
          elapsed: const Duration(seconds: 10),
          base: 4831838208,
        ),
        '4,7 di 7,8 GB · 60 % · circa 3 min',
      );
    });

    test('nothing new past what was there: no time left yet', () {
      expect(
        progressLine(
          done: 4831838208,
          total: 8380286436,
          elapsed: const Duration(seconds: 30),
          base: 4831838208,
        ),
        '4,5 di 7,8 GB · 57 %',
      );
    });

    test('without a total, only what arrived', () {
      expect(
        progressLine(done: 2254857830, elapsed: const Duration(seconds: 40)),
        '2,1 GB',
      );
    });
  });

  group('etaWords', () {
    test('under a minute', () {
      expect(etaWords(const Duration(seconds: 30)), 'meno di un minuto');
    });

    test('minutes, rounded', () {
      expect(etaWords(const Duration(seconds: 70)), 'circa 1 min');
      expect(
        etaWords(const Duration(minutes: 12, seconds: 40)),
        'circa 13 min',
      );
    });

    test('hours, rounded', () {
      expect(etaWords(const Duration(minutes: 150)), 'circa 3 h');
      expect(etaWords(const Duration(minutes: 61)), 'circa 1 h');
    });
  });

  test('checkedOnIt writes the date in Italian', () {
    expect(checkedOnIt('2026-11-20'), '20 novembre 2026');
    expect(checkedOnIt('2026-01-05'), '5 gennaio 2026');
  });

  test('dayMonthIt writes the day and the month, without the year', () {
    expect(dayMonthIt(DateTime(2026, 11, 23, 18, 5)), '23 novembre');
    expect(dayMonthIt(DateTime(2027, 1, 1)), '1 gennaio');
    expect(dayMonthIt(DateTime(2026, 10, 23)), '23 ottobre');
  });
}
