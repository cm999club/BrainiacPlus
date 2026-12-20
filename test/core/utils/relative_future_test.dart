import 'package:brainiac_plus/core/utils/relative_future.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Martedì 3 novembre 2026, mezzogiorno.
  final now = DateTime(2026, 11, 3, 12);

  String when(DateTime t) => formatWhen(t, now: now);

  test('il giorno di riferimento è un martedì', () {
    expect(now.weekday, DateTime.tuesday);
  });

  group('entro l\'ora: quanti minuti', () {
    test('«tra N min»', () {
      expect(when(DateTime(2026, 11, 3, 12, 5)), 'tra 5 min');
      expect(when(DateTime(2026, 11, 3, 12, 1)), 'tra 1 min');
      expect(when(DateTime(2026, 11, 3, 12, 59)), 'tra 59 min');
    });

    test('minuti d\'orologio, non durate', () {
      // Alle 07:55:10 le 08:00 sono «tra 5 min», come le legge chi guarda
      // l'ora; alle 07:59:30, «tra 1 min».
      expect(
        formatWhen(
          DateTime(2026, 11, 3, 8),
          now: DateTime(2026, 11, 3, 7, 55, 10),
        ),
        'tra 5 min',
      );
      expect(
        formatWhen(
          DateTime(2026, 11, 3, 8),
          now: DateTime(2026, 11, 3, 7, 59, 30),
        ),
        'tra 1 min',
      );
    });

    test('anche a cavallo della mezzanotte', () {
      expect(
        formatWhen(
          DateTime(2026, 11, 4, 0, 10),
          now: DateTime(2026, 11, 3, 23, 30),
        ),
        'tra 40 min',
      );
    });

    test('lo stesso minuto è «adesso»', () {
      expect(when(DateTime(2026, 11, 3, 12, 0, 40)), 'adesso');
    });
  });

  group('più in là: il giorno e l\'ora', () {
    test('oggi e domani', () {
      expect(when(DateTime(2026, 11, 3, 13)), 'oggi alle 13:00');
      expect(when(DateTime(2026, 11, 3, 20)), 'oggi alle 20:00');
      expect(when(DateTime(2026, 11, 4, 8)), 'domani alle 08:00');
    });

    test('il nome del giorno fino a sei giorni avanti', () {
      expect(when(DateTime(2026, 11, 5, 8)), 'giovedì alle 08:00');
      expect(when(DateTime(2026, 11, 7, 8)), 'sabato alle 08:00');
      expect(when(DateTime(2026, 11, 8, 3)), 'domenica alle 03:00');
      expect(when(DateTime(2026, 11, 9, 8)), 'lunedì alle 08:00');
    });

    test('al settimo giorno la data: «martedì» direbbe oggi', () {
      expect(when(DateTime(2026, 11, 10, 8)), 'il 10/11 alle 08:00');
      expect(when(DateTime(2026, 11, 12, 8)), 'il 12/11 alle 08:00');
    });

    test('zero davanti a ore, minuti, giorni e mesi', () {
      expect(when(DateTime(2026, 11, 3, 21, 5)), 'oggi alle 21:05');
      expect(when(DateTime(2026, 12, 1, 9, 5)), 'il 01/12 alle 09:05');
    });

    test('«l\'8» e «l\'11», come si dicono', () {
      expect(when(DateTime(2026, 12, 8, 8)), 'l\'08/12 alle 08:00');
      expect(when(DateTime(2026, 11, 11, 9)), 'l\'11/11 alle 09:00');
    });

    test('l\'anno solo quando non è questo', () {
      expect(when(DateTime(2027, 1, 12, 8)), 'il 12/01/2027 alle 08:00');
    });

    test('i giorni si contano sul calendario, anche col cambio dell\'ora', () {
      // Il 29 marzo 2026 in Italia dura 23 ore: una durata direbbe «0
      // giorni», il calendario dice domani.
      expect(
        formatWhen(DateTime(2026, 3, 29, 12), now: DateTime(2026, 3, 28, 12)),
        'domani alle 12:00',
      );
      expect(
        formatWhen(DateTime(2026, 10, 25, 12), now: DateTime(2026, 10, 24, 12)),
        'domani alle 12:00',
      );
    });
  });

  group('un orario passato non diventa negativo', () {
    test('si dice con il giorno', () {
      expect(when(DateTime(2026, 11, 3, 7)), 'oggi alle 07:00');
      expect(when(DateTime(2026, 11, 3, 11, 55)), 'oggi alle 11:55');
      expect(when(DateTime(2026, 11, 2, 8)), 'ieri alle 08:00');
      expect(when(DateTime(2026, 10, 20, 8)), 'il 20/10 alle 08:00');
    });
  });

  test('senza now usa l\'orologio', () {
    final soon = DateTime.now().add(const Duration(minutes: 10));
    // Due letture dell'orologio possono stare a cavallo di un minuto.
    expect(formatWhen(soon), matches(RegExp(r'^tra (9|10) min$')));
  });

  test('UTC si dice in ora locale', () {
    final local = DateTime(2026, 6, 10, 8, 30);
    expect(
      formatWhen(local.toUtc(), now: local.subtract(const Duration(days: 1))),
      'domani alle 08:30',
    );
    expect(formatClock(local.toUtc()), '08:30');
  });

  test('formatClock', () {
    expect(formatClock(DateTime(2026, 1, 1, 8, 5)), '08:05');
    expect(formatClock(DateTime(2026, 1, 1)), '00:00');
    expect(formatClock(DateTime(2026, 1, 1, 23, 59, 59)), '23:59');
  });
}
