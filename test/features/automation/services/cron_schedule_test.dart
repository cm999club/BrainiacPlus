import 'package:brainiac_plus/features/automation/models/automation_templates.dart';
import 'package:brainiac_plus/features/automation/services/cron_schedule.dart';
import 'package:brainiac_plus/features/automation/services/schedule_parser.dart';
import 'package:cron/cron.dart';
import 'package:flutter_test/flutter_test.dart';

/// Lo scheduler vero, simulato: package:cron (cron.dart, `_Cron._tick` e
/// `_ScheduledTask.tick`) a ogni minuto dell'ora locale chiede a
/// `shouldRunAt` se tocca, e salta un minuto con gli stessi campi
/// dell'ultimo in cui è partito. Lento, ma è la definizione: qui si
/// suppone che giri da [from] in poi senza interruzioni.
List<DateTime> schedulerFires(String cron, DateTime from, DateTime until) {
  final schedule = Schedule.parse(cron);
  final fires = <DateTime>[];
  DateTime? last;
  var t = DateTime.fromMillisecondsSinceEpoch(
    (from.millisecondsSinceEpoch ~/ Duration.millisecondsPerMinute + 1) *
        Duration.millisecondsPerMinute,
  );
  while (!t.isAfter(until)) {
    final repeat =
        last != null &&
        last.minute == t.minute &&
        last.hour == t.hour &&
        last.day == t.day &&
        last.month == t.month &&
        last.weekday == t.weekday;
    if (schedule.shouldRunAt(t) && !repeat) {
      fires.add(t);
      last = t;
    }
    t = t.add(const Duration(minutes: 1));
  }
  return fires;
}

/// Le stesse esecuzioni, chieste a [nextFireAfter] una dopo l'altra.
List<DateTime> ourFires(String cron, DateTime from, DateTime until) {
  final fires = <DateTime>[];
  var cursor = from;
  while (true) {
    final next = nextFireAfter(cron, cursor);
    if (next == null || next.isAfter(until)) break;
    fires.add(next);
    cursor = next;
  }
  return fires;
}

void main() {
  group('nextFireAfter dà gli istanti di package:cron', () {
    // Finestre lontane dai cambi dell'ora (giugno–luglio, gennaio–febbraio),
    // così il confronto vale in qualunque fuso giri il test.
    final windows = <String, (DateTime, DateTime)>{
      '* * * * *': (
        DateTime(2026, 6, 10, 22, 30, 15),
        DateTime(2026, 6, 11, 1),
      ),
      '*/5 * * * *': (DateTime(2026, 6, 10, 10, 2, 30), DateTime(2026, 6, 12)),
      '*/7 * * * *': (DateTime(2026, 6, 10, 10), DateTime(2026, 6, 11)),
      '0 * * * *': (DateTime(2026, 6, 10, 10, 0, 1), DateTime(2026, 6, 13)),
      '0 */6 * * *': (DateTime(2026, 6, 10), DateTime(2026, 6, 14)),
      '0 8 * * *': (DateTime(2026, 6, 1), DateTime(2026, 6, 20)),
      '30 7 * * *': (DateTime(2026, 6, 1, 7, 30), DateTime(2026, 6, 20)),
      '0 0 * * *': (DateTime(2026, 6, 1), DateTime(2026, 6, 10)),
      '0 9,15,21 * * *': (DateTime(2026, 6, 1), DateTime(2026, 6, 10)),
      '0 10,16 * * *': (DateTime(2026, 6, 1), DateTime(2026, 6, 10)),
      '0 17 * * 1-5': (DateTime(2026, 6, 1), DateTime(2026, 6, 30)),
      '0 9 * * 1': (DateTime(2026, 6, 1, 9), DateTime(2026, 7, 31)),
      '0 18 * * 5': (DateTime(2026, 6, 1), DateTime(2026, 7, 31)),
      '0 10 * * 1,3,5': (DateTime(2026, 6, 1), DateTime(2026, 6, 30)),
      '0 3 * * 0': (DateTime(2026, 6, 1), DateTime(2026, 7, 31)),
      '0 3 * * 7': (DateTime(2026, 6, 1), DateTime(2026, 7, 31)),
      '0 9 1 * *': (DateTime(2026, 6, 2), DateTime(2026, 8, 20)),
      // Giorno del mese E della settimana: venerdì 13 (febbraio e marzo).
      '0 9 13 * 5': (DateTime(2026, 1, 5), DateTime(2026, 3, 1)),
      // `*/2` sui giorni conta da zero: 2, 4, …, 30.
      '0 0 */2 * *': (DateTime(2026, 6, 1), DateTime(2026, 7, 31)),
      // Il 10, il 20 e il 30: a febbraio il 30 non c'è.
      '0 9 */10 * *': (DateTime(2026, 1, 5), DateTime(2026, 3, 5)),
      // E sui giorni della settimana: 0 (domenica), 2, 4, 6.
      '0 9 * * */2': (DateTime(2026, 6, 1), DateTime(2026, 6, 30)),
      '0 0 30 2 *': (DateTime(2028, 1, 10), DateTime(2028, 3, 5)),
      // Il 31 solo nei mesi che lo hanno: a luglio sì, a giugno no.
      '0 9 31 * *': (DateTime(2026, 6, 1), DateTime(2026, 8, 5)),
    };

    for (final MapEntry(key: cron, value: (from, until)) in windows.entries) {
      test('«$cron»', () {
        final expected = schedulerFires(cron, from, until);
        expect(ourFires(cron, from, until), expected);
      });
    }

    test('da qualunque istante, anche a metà minuto', () {
      // Un orologio vero chiede a secondi e millisecondi qualunque.
      const crons = ['*/5 * * * *', '0 8 * * *', '0 17 * * 1-5', '0 9 1 * *'];
      final until = DateTime(2026, 8, 25);
      for (final cron in crons) {
        final fires = schedulerFires(cron, DateTime(2026, 6, 1), until);
        for (var i = 0; i < 200; i++) {
          final from = DateTime(2026, 6, 1).add(
            Duration(minutes: i * 397, seconds: i * 13 % 60, milliseconds: i),
          );
          final expected = fires.where((f) => f.isAfter(from)).firstOrNull;
          if (expected == null) continue;
          expect(
            nextFireAfter(cron, from),
            expected,
            reason: '«$cron» dopo $from',
          );
        }
      }
    });
  });

  group('strettamente dopo', () {
    test('un attimo prima parte allo scoccare del minuto', () {
      expect(
        nextFireAfter('0 8 * * *', DateTime(2026, 11, 3, 7, 59, 30)),
        DateTime(2026, 11, 3, 8),
      );
    });

    test('esattamente all\'ora, la prossima è domani', () {
      expect(
        nextFireAfter('0 8 * * *', DateTime(2026, 11, 3, 8)),
        DateTime(2026, 11, 4, 8),
      );
      expect(
        nextFireAfter(
          '0 8 * * *',
          DateTime(2026, 11, 3, 8, 0, 0, 0, 1), // un microsecondo dopo
        ),
        DateTime(2026, 11, 4, 8),
      );
    });

    test('ogni minuto: il minuto dopo', () {
      expect(
        nextFireAfter('* * * * *', DateTime(2026, 11, 3, 23, 59, 59)),
        DateTime(2026, 11, 4),
      );
    });

    test('0 e 7 sono entrambi la domenica', () {
      // Martedì 3 novembre 2026 → domenica 8.
      final from = DateTime(2026, 11, 3, 12);
      expect(from.weekday, DateTime.tuesday);
      expect(nextFireAfter('0 3 * * 0', from), DateTime(2026, 11, 8, 3));
      expect(nextFireAfter('0 3 * * 7', from), DateTime(2026, 11, 8, 3));
    });

    test('un from in UTC vale come lo stesso istante in ora locale', () {
      final local = DateTime(2026, 6, 10, 5, 17);
      final next = nextFireAfter('0 8 * * *', local.toUtc());
      expect(next, nextFireAfter('0 8 * * *', local));
      expect(next!.isUtc, isFalse);
    });
  });

  group('mai', () {
    test('una data che non esiste non parte mai', () {
      final from = DateTime(2026, 11, 3);
      expect(nextFireAfter('0 0 30 2 *', from), isNull);
      expect(nextFireAfter('0 0 31 4,6,9,11 *', from), isNull);
      expect(nextFires('0 0 30 2 *', from), isEmpty);
    });

    test('il 29 febbraio è raro, non impossibile', () {
      expect(
        nextFireAfter('0 0 29 2 *', DateTime(2026, 3, 1)),
        DateTime(2028, 2, 29),
      );
      // Di lunedì cade nel 2044: un limite di pochi anni direbbe «mai».
      expect(DateTime(2044, 2, 29).weekday, DateTime.monday);
      expect(
        nextFireAfter('0 0 29 2 1', DateTime(2026, 3, 1)),
        DateTime(2044, 2, 29),
      );
    });

    test('un cron che non si capisce non dà orari', () {
      // La stessa porta di ScheduleParser.isValidCron, più severa di
      // package:cron: sei campi o «1-10/3» non si salvano, e non si
      // promettono.
      for (final cron in [
        '',
        '   ',
        'ogni mattina alle 8',
        '99 99 * * *',
        '0 8 * *',
        '0 0 8 * * *',
        '1-10/3 * * * *',
        '0 8 * * 8',
      ]) {
        expect(nextFireAfter(cron, DateTime(2026, 6, 1)), isNull, reason: cron);
        expect(nextFires(cron, DateTime(2026, 6, 1)), isEmpty, reason: cron);
      }
    });

    test('isImpossibleCron riconosce solo le date che non esistono', () {
      expect(isImpossibleCron('0 0 30 2 *'), isTrue);
      expect(isImpossibleCron('0 0 31 4,6,9,11 *'), isTrue);
      expect(isImpossibleCron('0 0 29 2 *'), isFalse);
      expect(isImpossibleCron('0 0 29 2 1'), isFalse);
      expect(isImpossibleCron('0 0 31 * *'), isFalse);
      expect(isImpossibleCron('0 8 * * *'), isFalse);
      // Non capito non vuol dire impossibile: si riscrive.
      expect(isImpossibleCron('quando mi va'), isFalse);
    });
  });

  group('il cambio dell\'ora, come lo vede lo scheduler', () {
    // Le finestre attraversano i cambi del 2026 in Europa (29 marzo, 25
    // ottobre). Il confronto con lo scheduler simulato vale in ogni fuso:
    // dove il cambio non c'è, sono giorni qualunque.
    test('un orario saltato all\'ora legale non parte', () {
      final from = DateTime(2026, 3, 28, 12);
      final until = DateTime(2026, 3, 30, 12);
      for (final cron in ['30 2 * * *', '*/30 * * * *', '0 * * * *']) {
        expect(
          ourFires(cron, from, until),
          schedulerFires(cron, from, until),
          reason: cron,
        );
      }
      // Dove le 02:30 del 29 marzo non esistono, la prossima è il 30.
      if (DateTime(2026, 3, 29, 2, 30).hour != 2) {
        expect(nextFireAfter('30 2 * * *', from), DateTime(2026, 3, 30, 2, 30));
      }
    });

    test('un orario ripetuto all\'ora solare parte una volta', () {
      final from = DateTime(2026, 10, 24, 12);
      final until = DateTime(2026, 10, 26, 12);
      for (final cron in [
        '30 2 * * *',
        '0 2 * * *',
        '0 * * * *',
        '30 * * * *',
      ]) {
        expect(
          ourFires(cron, from, until),
          schedulerFires(cron, from, until),
          reason: cron,
        );
      }
    });
  });

  test('nextFires: le prossime tre, in ordine', () {
    final from = DateTime(2026, 11, 3, 12); // martedì
    expect(nextFires('0 8 * * *', from), [
      DateTime(2026, 11, 4, 8),
      DateTime(2026, 11, 5, 8),
      DateTime(2026, 11, 6, 8),
    ]);
    expect(nextFires('0 9 * * 1', from, count: 2), [
      DateTime(2026, 11, 9, 9),
      DateTime(2026, 11, 16, 9),
    ]);
    expect(nextFires('0 8 * * *', from, count: 0), isEmpty);
  });

  test('cerca in fretta, anche quando la risposta è lontana o non c\'è', () {
    // Lo stato di una riga si ricalcola a ogni disegno: la ricerca deve
    // stare sotto il millisecondo anche nei casi peggiori.
    final start = DateTime(2026, 6, 1);
    final watch = Stopwatch()..start();
    var calls = 0;
    for (final cron in [
      '0 9 * * 1',
      '*/5 * * * *',
      '0 0 30 2 *',
      '0 0 29 2 1',
      '0 9 13 * 5',
    ]) {
      for (var i = 0; i < 200; i++) {
        nextFireAfter(cron, start.add(Duration(hours: i * 7)));
        calls++;
      }
    }
    watch.stop();
    expect(watch.elapsedMicroseconds / calls, lessThan(1000));
  });

  group('describeCron', () {
    const cases = {
      '* * * * *': 'ogni minuto',
      '*/1 * * * *': 'ogni minuto',
      '*/5 * * * *': 'ogni 5 minuti',
      '*/30 * * * *': 'ogni 30 minuti',
      '0,30 * * * *': 'ogni 30 minuti',
      '15,45 * * * *': 'ogni ora ai minuti 15 e 45',
      '0 * * * *': 'ogni ora',
      '30 * * * *': 'ogni ora al minuto 30',
      '0 */1 * * *': 'ogni ora',
      '0 */2 * * *': 'ogni 2 ore',
      '0 */6 * * *': 'ogni 6 ore',
      '30 */2 * * *': 'ogni 2 ore al minuto 30',
      '0 8 * * *': 'ogni giorno alle 08:00',
      '5 9 * * *': 'ogni giorno alle 09:05',
      '0 0 * * *': 'ogni giorno alle 00:00',
      '0 9,15,21 * * *': 'ogni giorno alle 09:00, 15:00 e 21:00',
      '0 10,16 * * *': 'ogni giorno alle 10:00 e 16:00',
      '0,30 9 * * *': 'ogni giorno alle 09:00 e 09:30',
      '*/15 9 * * *': 'ogni giorno alle 09:00, 09:15, 09:30 e 09:45',
      '0 0,4,8,12,16,20 * * *': 'ogni 4 ore',
      '0 0,2,4,6,8,10,12,14,16,18,20,22 * * *': 'ogni 2 ore',
      // Un passo che non divide l'ora o il giorno non è un intervallo:
      // package:cron riparte da zero a ogni giro.
      '*/45 * * * *': 'ogni ora ai minuti 0 e 45',
      '*/7 * * * *': 'ogni 7 minuti, ripartendo a ogni ora',
      '0 */5 * * *': 'ogni giorno alle 00:00, 05:00, 10:00, 15:00 e 20:00',
      '0 9-17 * * *': 'ogni ora dalle 09:00 alle 17:00',
      '0 9-17 * * 1-5':
          'ogni ora dalle 09:00 alle 17:00, dal lunedì al venerdì',
      '0 17 * * 1-5': 'dal lunedì al venerdì alle 17:00',
      // Un giorno solo, con le parole del chip «Ogni lunedì».
      '0 9 * * 1': 'ogni lunedì alle 09:00',
      '30 14 * * 1': 'ogni lunedì alle 14:30',
      '0 18 * * 5': 'ogni venerdì alle 18:00',
      '0 3 * * 0': 'ogni domenica alle 03:00',
      '0 3 * * 7': 'ogni domenica alle 03:00',
      '0 10 * * 1,3,5': 'il lunedì, il mercoledì e il venerdì alle 10:00',
      '0 10 * * 6,0': 'il sabato e la domenica alle 10:00',
      '0 10 * * 5-7': 'dal venerdì alla domenica alle 10:00',
      '0 9 * * 1-3,5': 'dal lunedì al mercoledì e il venerdì alle 09:00',
      '0 8 * * 0-6': 'ogni giorno alle 08:00',
      '*/15 * * * 1': 'ogni 15 minuti, il lunedì',
      '0 9 1 * *': 'il giorno 1 di ogni mese alle 09:00',
      '0 9 1,15 * *': 'i giorni 1 e 15 di ogni mese alle 09:00',
      '0 9 28 * *': 'il giorno 28 di ogni mese alle 09:00',
      // Dopo il 28 non tutti i mesi hanno quel giorno, e lì non parte.
      '0 9 31 * *': 'il giorno 31 dei mesi che lo hanno alle 09:00',
      '0 9 29 * *': 'il giorno 29 dei mesi che lo hanno alle 09:00',
      '0 9 15,30 * *': 'i giorni 15 e 30 dei mesi che li hanno alle 09:00',
      '0 * 31 * *': 'ogni ora, il giorno 31 dei mesi che lo hanno',
      // I passi si dicono dalle liste, contati da zero come lo scheduler.
      '0 9 */1 * *': 'ogni giorno alle 09:00',
      '0 9 * * */1': 'ogni giorno alle 09:00',
      '0 9 */10 * *': 'i giorni 10, 20 e 30 dei mesi che li hanno alle 09:00',
      '0 9 * * */2':
          'il martedì, il giovedì, il sabato e la domenica alle 09:00',
      '*/15 * * * 1-5': 'ogni 15 minuti, dal lunedì al venerdì',
      '0 * 1 * *': 'ogni ora, il giorno 1 di ogni mese',
      '  0   8 * * *  ': 'ogni giorno alle 08:00',
    };
    for (final MapEntry(key: cron, value: expected) in cases.entries) {
      test('«$cron» → «$expected»', () {
        expect(describeCron(cron), expected);
      });
    }

    test('quello che non sa dire lo riporta com\'è, tra virgolette', () {
      const fallbacks = {
        // Un mese solo: forma rara.
        '0 9 1 1 *': 'con la pianificazione «0 9 1 1 *»',
        // Giorno del mese E della settimana: «o» sembrerebbe, «e» è.
        '0 9 13 * 5': 'con la pianificazione «0 9 13 * 5»',
        // `*/2` sui giorni sono quindici date dal 2 al 30: un elenco che
        // nessuno legge, e «a giorni alterni» mentirebbe.
        '0 0 */2 * *': 'con la pianificazione «0 0 */2 * *»',
        // Dodici orari in un'ora sola: un elenco che nessuno legge.
        '*/5 9 * * *': 'con la pianificazione «*/5 9 * * *»',
        '* 9 * * *': 'con la pianificazione «* 9 * * *»',
        '0 0 30 2 *': 'con la pianificazione «0 0 30 2 *»',
        'non è un cron': 'con la pianificazione «non è un cron»',
        '0  8 * *': 'con la pianificazione «0 8 * *»',
      };
      fallbacks.forEach((cron, expected) {
        expect(describeCron(cron), expected, reason: cron);
      });
    });

    test('vuoto vuol dire a mano', () {
      expect(describeCron(''), 'solo a mano');
      expect(describeCron('   '), 'solo a mano');
    });

    test('ogni cron dei modelli si dice a parole, con lo zero davanti', () {
      final crons = {
        for (final t in AutomationTemplates.all) ?t.cronSchedule,
        for (final a in AutomationTemplates.templates) ?a.cronSchedule,
      };
      expect(crons, isNotEmpty);
      for (final cron in crons) {
        final words = describeCron(cron);
        expect(words, isNot(contains('pianificazione')), reason: cron);
        for (final time in RegExp(r'\d+:\d+').allMatches(words)) {
          expect(time.group(0), matches(RegExp(r'^\d\d:\d\d$')), reason: cron);
        }
      }
    });

    test('i modelli eseguibili, parola per parola', () {
      final byId = {
        for (final t in AutomationTemplates.runnable) t.id: t.cronSchedule,
      };
      expect(
        describeCron(byId['tmpl_projects_checkup']!),
        'ogni giorno alle 08:00',
      );
      expect(describeCron(byId['tmpl_disk_watch']!), 'ogni giorno alle 20:00');
      expect(
        describeCron(byId['tmpl_weekly_digest']!),
        'ogni venerdì alle 18:00',
      );
      expect(
        describeCron(byId['tmpl_dependency_check']!),
        'ogni lunedì alle 09:00',
      );
    });

    test('ogni frase che il parser capisce si rilegge a parole', () {
      final parser = ScheduleParser();
      for (final phrase in [
        'ogni 5 minuti',
        'ogni 2 ore',
        'ogni ora',
        'ogni minuto',
        'due volte al giorno',
        'ogni lunedì alle 9:30',
        'ogni domenica',
        'ogni giorno alle 21:30',
        'ogni mattina alle 8',
        'ogni sera',
        'ogni notte alle 2',
      ]) {
        final cron = parser.tryParse(phrase);
        expect(cron, isNotNull, reason: phrase);
        expect(
          describeCron(cron!),
          isNot(contains('pianificazione')),
          reason: phrase,
        );
      }
      // Con le parole di chi l'ha scritta.
      expect(
        describeCron(parser.tryParse('ogni lunedì alle 9:30')!),
        'ogni lunedì alle 09:30',
      );
      expect(
        describeCron(parser.tryParse('ogni sera')!),
        'ogni giorno alle 21:00',
      );
    });
  });

  group('scelte rapide', () {
    test('il cron di ogni scelta', () {
      expect(presetCron(SchedulePreset.manual), isNull);
      expect(presetCron(SchedulePreset.custom), isNull);
      expect(presetCron(SchedulePreset.hourly), '0 * * * *');
      expect(presetCron(SchedulePreset.morning), '0 8 * * *');
      expect(presetCron(SchedulePreset.evening), '0 20 * * *');
      expect(presetCron(SchedulePreset.monday), '0 9 * * 1');
      expect(
        presetCron(SchedulePreset.morning, at: (hour: 7, minute: 30)),
        '30 7 * * *',
      );
      expect(
        presetCron(SchedulePreset.monday, at: (hour: 10, minute: 15)),
        '15 10 * * 1',
      );
      // «Ogni ora» non ha un'ora da scegliere.
      expect(
        presetCron(SchedulePreset.hourly, at: (hour: 7, minute: 30)),
        '0 * * * *',
      );
    });

    test('le ore di base', () {
      expect(kMorning, (hour: 8, minute: 0));
      expect(kEvening, (hour: 20, minute: 0));
      expect(kMonday, (hour: 9, minute: 0));
    });

    test('un\'ora fuori scala non diventa un cron rotto', () {
      expect(
        () => presetCron(SchedulePreset.morning, at: (hour: 24, minute: 0)),
        throwsRangeError,
      );
      expect(
        () => presetCron(SchedulePreset.evening, at: (hour: 20, minute: 60)),
        throwsRangeError,
      );
    });

    test('ogni scelta dà un cron valido, detto a parole', () {
      expect(describeCron(presetCron(SchedulePreset.hourly)!), 'ogni ora');
      expect(
        describeCron(presetCron(SchedulePreset.morning)!),
        'ogni giorno alle 08:00',
      );
      expect(
        describeCron(presetCron(SchedulePreset.evening)!),
        'ogni giorno alle 20:00',
      );
      expect(
        describeCron(presetCron(SchedulePreset.monday)!),
        'ogni lunedì alle 09:00',
      );
    });

    test('matchPreset riconosce il significato, non il testo', () {
      const manual = (preset: SchedulePreset.manual, at: null);
      const custom = (preset: SchedulePreset.custom, at: null);
      const hourly = (preset: SchedulePreset.hourly, at: null);
      final cases = <String?, ({SchedulePreset preset, ClockTime? at})>{
        null: manual,
        '': manual,
        '   ': manual,
        '0 * * * *': hourly,
        '0 */1 * * *': hourly,
        '0 8 * * *': (preset: SchedulePreset.morning, at: (hour: 8, minute: 0)),
        '30 7 * * *': (
          preset: SchedulePreset.morning,
          at: (hour: 7, minute: 30),
        ),
        '59 11 * * *': (
          preset: SchedulePreset.morning,
          at: (hour: 11, minute: 59),
        ),
        '0 12 * * *': (
          preset: SchedulePreset.evening,
          at: (hour: 12, minute: 0),
        ),
        '0 20 * * *': (
          preset: SchedulePreset.evening,
          at: (hour: 20, minute: 0),
        ),
        '0 8 * * 1-7': (
          preset: SchedulePreset.morning,
          at: (hour: 8, minute: 0),
        ),
        '0 9 * * 1': (preset: SchedulePreset.monday, at: (hour: 9, minute: 0)),
        '30 10 * * 1': (
          preset: SchedulePreset.monday,
          at: (hour: 10, minute: 30),
        ),
        '0 9 * * 2': custom,
        '0 9 * * 1,2': custom,
        '0 9 1 * *': custom,
        '*/5 * * * *': custom,
        '30 * * * *': custom,
        '0 9,18 * * *': custom,
        'ogni mattina alle 8': custom,
        '99 99 * * *': custom,
      };
      cases.forEach((cron, expected) {
        expect(matchPreset(cron), expected, reason: '«$cron»');
      });
    });

    test('andata e ritorno', () {
      final picks = <(SchedulePreset, ClockTime?)>[
        (SchedulePreset.hourly, null),
        (SchedulePreset.morning, (hour: 7, minute: 30)),
        (SchedulePreset.evening, (hour: 21, minute: 15)),
        (SchedulePreset.monday, kMonday),
        (SchedulePreset.monday, (hour: 18, minute: 45)),
      ];
      for (final (preset, at) in picks) {
        final cron = presetCron(preset, at: at)!;
        expect(ScheduleParser.isValidCron(cron), isTrue, reason: cron);
        expect(matchPreset(cron), (preset: preset, at: at), reason: cron);
      }
    });
  });
}
