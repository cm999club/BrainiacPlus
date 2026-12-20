import 'package:brainiac_plus/features/automation/services/schedule_parser.dart';
import 'package:brainiac_plus/features/automation/widgets/schedule_field.dart'
    show kSchedulePhrases;
import 'package:flutter_test/flutter_test.dart';

void main() {
  final parser = ScheduleParser();

  group('ScheduleParser.tryParse — intervals', () {
    test('every N minutes (it/en)', () {
      expect(parser.tryParse('ogni 5 minuti'), '*/5 * * * *');
      expect(parser.tryParse('every 15 minutes'), '*/15 * * * *');
    });

    test('every N hours (it/en)', () {
      expect(parser.tryParse('ogni 2 ore'), '0 */2 * * *');
      expect(parser.tryParse('every 6 hours'), '0 */6 * * *');
    });

    test('every hour / every minute (it/en)', () {
      expect(parser.tryParse('ogni ora'), '0 * * * *');
      expect(parser.tryParse('every hour'), '0 * * * *');
      expect(parser.tryParse('ogni minuto'), '* * * * *');
      expect(parser.tryParse('every minute'), '* * * * *');
    });
  });

  group('ScheduleParser.tryParse — daily', () {
    test('daily with 24h time (it/en)', () {
      expect(parser.tryParse('ogni giorno alle 9'), '0 9 * * *');
      expect(parser.tryParse('tutti i giorni alle 21:30'), '30 21 * * *');
      expect(parser.tryParse('every day at 18:45'), '45 18 * * *');
    });

    test('daily with am/pm time', () {
      expect(parser.tryParse('every day at 9am'), '0 9 * * *');
      expect(parser.tryParse('every day at 2:30pm'), '30 14 * * *');
      expect(parser.tryParse('every day at 12am'), '0 0 * * *');
      expect(parser.tryParse('every day at 12pm'), '0 12 * * *');
    });

    test('daily without a time defaults to 09:00', () {
      expect(parser.tryParse('ogni giorno'), '0 9 * * *');
      expect(parser.tryParse('every day'), '0 9 * * *');
    });

    test('twice a day (it/en)', () {
      expect(parser.tryParse('due volte al giorno'), '0 9,18 * * *');
      expect(parser.tryParse('twice a day'), '0 9,18 * * *');
    });
  });

  group('ScheduleParser.tryParse — weekdays', () {
    test('weekday with time (it/en)', () {
      expect(parser.tryParse('ogni lunedì alle 14:30'), '30 14 * * 1');
      expect(parser.tryParse('every monday at 2:30pm'), '30 14 * * 1');
      expect(parser.tryParse('ogni venerdì alle 8'), '0 8 * * 5');
    });

    test('weekday without time defaults to 09:00', () {
      expect(parser.tryParse('ogni domenica'), '0 9 * * 0');
      expect(parser.tryParse('every saturday'), '0 9 * * 6');
    });
  });

  group('ScheduleParser.tryParse — no match', () {
    test('returns null for free text it cannot handle', () {
      expect(parser.tryParse('quando ne ho voglia'), isNull);
      expect(parser.tryParse('on the third blue moon'), isNull);
      expect(parser.tryParse(''), isNull);
    });
  });

  group('ScheduleParser.isValidCron', () {
    test('un numero di venti cifre è un campo che non va, non '
        'un\'eccezione', () {
      // Prima int.parse lanciava FormatException: nell'editor tutto il modulo
      // diventava un ErrorWidget, e Esc buttava la bozza senza chiedere.
      for (final cron in [
        '0 99999999999999999999 * * *',
        '*/99999999999999999999 * * * *',
        '0 8 * * 12345678901234567890',
        '0 8 1-99999999999999999999 * *',
        '0 8 99999999999999999999-3 * *',
      ]) {
        expect(ScheduleParser.isValidCron(cron), isFalse, reason: cron);
      }
    });

    test('accepts well-formed 5-field expressions', () {
      expect(ScheduleParser.isValidCron('0 9 * * *'), isTrue);
      expect(ScheduleParser.isValidCron('30 14 * * 1'), isTrue);
      expect(ScheduleParser.isValidCron('*/5 * * * *'), isTrue);
      expect(ScheduleParser.isValidCron('0 9,18 * * *'), isTrue);
      expect(ScheduleParser.isValidCron('0 0 1 1 *'), isTrue);
      expect(ScheduleParser.isValidCron('0 8-18 * * 1-5'), isTrue);
    });

    test('rejects malformed or out-of-range expressions', () {
      expect(ScheduleParser.isValidCron('0 9 * *'), isFalse); // 4 fields
      expect(ScheduleParser.isValidCron('60 * * * *'), isFalse); // minute 60
      expect(ScheduleParser.isValidCron('* 24 * * *'), isFalse); // hour 24
      expect(ScheduleParser.isValidCron('* * 0 * *'), isFalse); // day 0
      expect(ScheduleParser.isValidCron('* * * 13 *'), isFalse); // month 13
      expect(ScheduleParser.isValidCron('* * * * 8'), isFalse); // weekday 8
      expect(ScheduleParser.isValidCron('a b c d e'), isFalse);
      expect(ScheduleParser.isValidCron(''), isFalse);
    });
  });

  group('momenti della giornata', () {
    final p = ScheduleParser();

    test('«ogni mattina alle 8» — l\'orario detto vince', () {
      expect(p.tryParse('ogni mattina alle 8'), '0 8 * * *');
    });

    test('«ogni mattina» senza orario ha la sua ora', () {
      expect(p.tryParse('ogni mattina'), '0 8 * * *');
    });

    test('sera, notte e pomeriggio hanno ore diverse', () {
      expect(p.tryParse('ogni sera'), '0 21 * * *');
      expect(p.tryParse('ogni notte'), '0 3 * * *');
      expect(p.tryParse('ogni pomeriggio'), '0 15 * * *');
    });

    test('every morning at 6:30', () {
      expect(p.tryParse('every morning at 6:30'), '30 6 * * *');
    });

    test(
      '«ogni giorno» resta sull\'ora di default, non su quella di mattina',
      () {
        expect(p.tryParse('ogni giorno'), '0 9 * * *');
      },
    );
  });

  group('l\'ora nuda eredita la metà giornata che la frase dichiara', () {
    final p = ScheduleParser();

    test('«ogni sera alle 9» sono le 21, non le 9', () {
      // Prima l'ora vinceva e l'automazione partiva dodici ore prima.
      expect(p.tryParse('ogni sera alle 9'), '0 21 * * *');
    });

    test('pomeriggio fa lo stesso', () {
      expect(p.tryParse('ogni pomeriggio alle 3'), '0 15 * * *');
      expect(p.tryParse('every evening at 9'), '0 21 * * *');
    });

    test('la notte scavalca la mezzanotte, e le due ore si distinguono', () {
      // «Alle 11 di notte» sono le 23; «alle 2 di notte» sono le 2. Una
      // regola sola sbaglierebbe una delle due.
      expect(p.tryParse('ogni notte alle 11'), '0 23 * * *');
      expect(p.tryParse('ogni notte alle 2'), '0 2 * * *');
      expect(p.tryParse('ogni notte alle 4'), '0 4 * * *');
    });

    test('un\'ora già in formato 24h non si tocca', () {
      expect(p.tryParse('ogni sera alle 21'), '0 21 * * *');
      expect(p.tryParse('ogni sera alle 19:30'), '30 19 * * *');
    });

    test('la mattina resta la mattina', () {
      expect(p.tryParse('ogni mattina alle 7'), '0 7 * * *');
      expect(p.tryParse('ogni mattina alle 11'), '0 11 * * *');
    });

    test('un am/pm esplicito comanda lui', () {
      expect(p.tryParse('ogni sera at 8pm'), '0 20 * * *');
      expect(p.tryParse('every evening at 7 am'), '0 7 * * *');
    });
  });

  // «Capito» solo per quello che il parser ha letto davvero. Prima ognuna di
  // queste diventava un cron sotto un «Capito» verde, e lo strumento della
  // chat le salvava così: «alle 8 di sera» alle 08:00, «lunedì e giovedì»
  // solo il lunedì, «dalle 9 alle 18» ogni ora, «alle 24» alle 09:00.
  group('quello che legge, e quello che rifiuta', () {
    final p = ScheduleParser();

    /// Ogni frase con il cron che ne viene, o null: uguali nei due modi.
    const table = <String, String?>{
      // Un'ora che non esiste non diventa l'ora di base.
      'ogni giorno alle 24': null,
      'ogni giorno alle 8:75': null,
      'every day at 25': null,
      'ogni lunedì alle 123': null,
      'ogni sera alle 25': null,
      'ogni giorno alle 8:5': null,
      'every day at 13pm': null,
      // «alle ore 8» come «alle 8».
      'ogni giorno alle ore 8': '0 8 * * *',
      'ogni lunedì alle ore 14:30': '30 14 * * 1',
      // La parte del giorno dopo l'ora.
      'ogni giorno alle 9 di mattina': '0 9 * * *',
      'ogni giorno alle 7 del mattino': '0 7 * * *',
      'ogni giorno alle 3 del pomeriggio': '0 15 * * *',
      'ogni giorno alle 12 del pomeriggio': '0 12 * * *',
      'ogni giorno alle 8 di sera': '0 20 * * *',
      'ogni giorno alle 9 della sera': '0 21 * * *',
      'ogni giorno alle 2 di notte': '0 2 * * *',
      'ogni giorno alle 11 di notte': '0 23 * * *',
      'ogni giorno alle 12 di notte': '0 0 * * *',
      'ogni lunedì alle 9 di sera': '0 21 * * 1',
      // Mezzanotte e mezzogiorno.
      'ogni giorno a mezzanotte': '0 0 * * *',
      'ogni giorno a mezzogiorno': '0 12 * * *',
      'ogni lunedì a mezzogiorno': '0 12 * * 1',
      // Un giorno della settimana con la sua parte del giorno.
      'ogni domenica sera': '0 21 * * 0',
      'ogni venerdì pomeriggio': '0 15 * * 5',
      'ogni lunedì mattina': '0 8 * * 1',
      'ogni lunedì sera alle 9': '0 21 * * 1',
      'ogni lunedì mattina alle 7:30': '30 7 * * 1',
      // Quale giorno è, la notte del lunedì?
      'ogni lunedì notte': null,
      'ogni lunedì notte alle 2': null,
      'ogni lunedì alle 2 di notte': null,
      // Fino alle 5 comprese: le ore piccole della notte finiscono lì.
      'ogni lunedì alle 5 di notte': null,
      'ogni lunedì alle 5:30 di notte': null,
      // E un'ora dopo la mezzanotte della sua sera: la mezzanotte di lunedì
      // sera è già martedì. Prima diventava l'ora 0 del lunedì, quella che
      // lo comincia, e l'automazione partiva un giorno prima sotto un
      // «Capito» verde.
      'ogni lunedì sera alle 12': null,
      'every monday evening at 12': null,
      'ogni lunedì alle 12 di sera': null,
      'ogni lunedì alle 12 di notte': null,
      'ogni domenica sera a mezzanotte': null,
      'ogni domenica a mezzanotte': null,
      'ogni venerdì sera alle 12:30': null,
      // Un'ora detta com'è resta quella, anche nelle ore piccole.
      'ogni lunedì alle 5 di mattina': '0 5 * * 1',
      'every monday at 12am': '0 0 * * 1',
      'ogni lunedì alle 0:30': '30 0 * * 1',
      // Nella sera e nella notte le 12 sono la mezzanotte.
      'ogni notte alle 12': '0 0 * * *',
      'every night at 12': '0 0 * * *',
      'ogni sera alle 12': '0 0 * * *',
      'ogni sera alle 12:30': '30 0 * * *',
      // «every night» è la notte, come «ogni notte»: le ore piccole restano
      // quelle. Prima stava con la sera, e «every night at 2» erano le 14.
      'every night': '0 3 * * *',
      'every night at 1': '0 1 * * *',
      'every night at 2': '0 2 * * *',
      'every night at 5': '0 5 * * *',
      'every night at 11': '0 23 * * *',
      'every evening at 2': '0 14 * * *',
      // Le forme che i rami non sanno tenere.
      'ogni lunedì e giovedì': null,
      'ogni lunedì e giovedì alle 9': null,
      'ogni lunedì, mercoledì e venerdì': null,
      'ogni sabato e domenica': null,
      'every monday and thursday': null,
      'ogni giorno dal lunedì al venerdì': null,
      'ogni giorno lavorativo': null,
      'ogni giorno lavorativo alle 9': null,
      'nei giorni lavorativi ogni mattina': null,
      'ogni giorno feriale alle 8': null,
      'ogni mattina dei giorni feriali': null,
      'ogni mattina nel weekend': null,
      'ogni sera nel fine settimana': null,
      'ogni ora dalle 9 alle 18': null,
      'ogni giorno dalle 9 alle 18': null,
      'ogni 2 ore dalle 9': null,
      'ogni giorno alle 8 e alle 20': null,
      'ogni giorno alle 8 e 30': null,
      'ogni giorno alle 8 e mezza': null,
    };

    for (final MapEntry(key: phrase, value: cron) in table.entries) {
      test('«$phrase» → ${cron == null ? 'null' : '«$cron»'}', () {
        expect(p.tryParse(phrase), cron, reason: 'lenient');
        expect(p.tryParse(phrase, strict: true), cron, reason: 'strict');
      });
    }

    test('ogni cron della tabella è valido e scatta', () {
      for (final cron in table.values.whereType<String>()) {
        expect(ScheduleParser.isValidCron(cron), isTrue, reason: cron);
      }
    });
  });

  group('severo: nient\'altro oltre a quello che ha letto', () {
    final p = ScheduleParser();

    test('una parola o un\'ora in più e non capisce', () {
      for (final phrase in [
        'ogni giorno 8:30',
        'ogni giorno alle 9 per favore',
        'ogni ora alle 15',
        'ogni lunedì alle 9, la sera',
        'ogni giorno di sera',
        'ogni lunedì alle 9:30 o quasi',
        'ogni 2 ore tranne la notte',
      ]) {
        expect(p.tryParse(phrase, strict: true), isNull, reason: phrase);
      }
    });

    test('la chat legge le frasi intere: senza «strict» le parole in più '
        'restano fuori, e l\'ora che il cron non prende resta lì', () {
      // ActionAgent passa la frase intera: «ogni ora mi ricorda la riunione
      // alle 15» parte ogni ora.
      expect(p.tryParse('ogni giorno alle 9 per favore'), '0 9 * * *');
      expect(
        p.tryParse(
          'crea un\'automazione che ogni ora mi ricorda la riunione '
          'alle 15',
        ),
        '0 * * * *',
      );
      expect(
        p.tryParse(
          'crea un\'automazione che ogni sera mi riassume i commit '
          'del giorno',
        ),
        '0 21 * * *',
      );
    });

    test('le frasi accettate, con la punteggiatura e i legami intorno', () {
      const accepted = {
        'ogni giorno, alle 9.': '0 9 * * *',
        'alle 9 ogni giorno': '0 9 * * *',
        'alle 7 di ogni mattina': '0 7 * * *',
        'Ogni Lunedì alle 9:30!': '30 9 * * 1',
        'tutti i giorni alle 21:30': '30 21 * * *',
        'every day at 9am': '0 9 * * *',
        'ogni sera at 8pm': '0 20 * * *',
        'ogni 5 minuti': '*/5 * * * *',
        'every 15 minutes': '*/15 * * * *',
        'ogni 2 ore': '0 */2 * * *',
        'ogni ora': '0 * * * *',
        'due volte al giorno': '0 9,18 * * *',
        'ogni domenica': '0 9 * * 0',
        'tutte le sere alle 22': '0 22 * * *',
      };
      accepted.forEach((phrase, cron) {
        expect(p.tryParse(phrase, strict: true), cron, reason: phrase);
      });
    });

    test('le frasi che l\'editor offre si capiscono anche da severo', () {
      for (final phrase in kSchedulePhrases) {
        expect(p.tryParse(phrase, strict: true), isNotNull, reason: phrase);
      }
    });

    test('tutto quello che si capiva prima, da severo, si capisce ancora', () {
      for (final phrase in [
        'ogni 5 minuti',
        'every 15 minutes',
        'ogni 2 ore',
        'every 6 hours',
        'ogni ora',
        'every hour',
        'ogni minuto',
        'every minute',
        'ogni giorno alle 9',
        'tutti i giorni alle 21:30',
        'every day at 18:45',
        'every day at 2:30pm',
        'every day at 12am',
        'ogni giorno',
        'every day',
        'due volte al giorno',
        'twice a day',
        'ogni lunedì alle 14:30',
        'every monday at 2:30pm',
        'ogni venerdì alle 8',
        'every saturday',
        'ogni mattina',
        'ogni sera',
        'ogni notte',
        'ogni pomeriggio',
        'every morning at 6:30',
        'ogni sera alle 9',
        'ogni pomeriggio alle 3',
        'every evening at 9',
        'ogni notte alle 11',
        'ogni notte alle 2',
        'ogni sera alle 19:30',
        'ogni mattina alle 11',
        'every evening at 7 am',
      ]) {
        expect(
          p.tryParse(phrase, strict: true),
          p.tryParse(phrase),
          reason: phrase,
        );
        expect(p.tryParse(phrase), isNotNull, reason: phrase);
      }
    });
  });

  // La chat (ActionAgent) passa la richiesta intera, e dopo il quando viene
  // l'istruzione: un fine settimana, dei giorni o un'altra ora lì dentro
  // dicono cosa fare, non quando. Prima ognuna di queste perdeva il cron, e
  // l'editor si apriva su «Solo a mano» con «Ogni …» rimasto in «Cosa deve
  // fare». Il modo severo le rifiuta ancora: tolto il quando, resta altro.
  group('indulgente: rifiuta solo quello che tocca il quando', () {
    final p = ScheduleParser();

    const chat = <String, String>{
      'crea un\'automazione che ogni mattina alle 8 mi riassume la giornata '
              'lavorativa':
          '0 8 * * *',
      'crea un\'automazione che ogni giorno alle 18 controlla i commit della '
              'settimana lavorativa':
          '0 18 * * *',
      'crea un\'automazione che ogni venerdì alle 18 mi prepara un riepilogo '
              'per il weekend':
          '0 18 * * 5',
      'crea un\'automazione che ogni venerdì sera mi ricorda i piani del fine '
              'settimana':
          '0 21 * * 5',
      'crea un\'automazione che ogni lunedì alle 9 mi ricorda di chiamare '
              'Marco alle 15':
          '0 9 * * 1',
      'crea un\'automazione che ogni sera alle 21 mi elenca gli impegni di '
              'domani dalle 9 in poi':
          '0 21 * * *',
      'crea un\'automazione che ogni lunedì mattina riassume le email arrivate '
              'sabato e domenica':
          '0 8 * * 1',
      'crea un\'automazione che ogni giorno alle 7 controlla il meteo e alle 8 '
              'me lo legge':
          '0 7 * * *',
      'crea un\'automazione che ogni lunedì mi riassume le email di sabato e '
              'domenica':
          '0 9 * * 1',
      'crea un\'automazione che ogni giorno alle 9 conta i giorni lavorativi '
              'rimasti':
          '0 9 * * *',
      'crea un\'automazione che ogni lunedì alle 8 mi dice le riunioni dal '
              'lunedì al venerdì':
          '0 8 * * 1',
      'crea un\'automazione che ogni giorno alle 7 controlla i turni feriali':
          '0 7 * * *',
      'create an automation that every friday at 5pm summarises my week and '
              'plans the weekend':
          '0 17 * * 5',
      'create an automation that every monday at 9am lists what changed '
              'between saturday and sunday':
          '0 9 * * 1',
    };

    for (final MapEntry(key: phrase, value: cron) in chat.entries) {
      test('«$phrase» → «$cron»; da severo, null', () {
        expect(p.tryParse(phrase), cron, reason: 'indulgente');
        expect(p.tryParse(phrase, strict: true), isNull, reason: 'severo');
      });
    }

    test('un elenco, il fine settimana o un\'altra ora attaccati al quando '
        'restano null anche qui', () {
      for (final phrase in [
        'crea un\'automazione che ogni lunedì e giovedì controlla i test',
        'crea un\'automazione che ogni mattina alle 8 nel weekend mi riassume '
            'le email',
        'crea un\'automazione che ogni giorno alle 8 e alle 20 controlla i '
            'test',
        'crea un\'automazione che ogni giorno alle 8, alle 20 controlla i test',
        'crea un\'automazione che ogni mattina alle 8 e ogni sera alle 20 '
            'controlla i test',
        'crea un\'automazione che ogni lunedì alle 9 e ogni venerdì alle 18 '
            'controlla i test',
      ]) {
        expect(p.tryParse(phrase), isNull, reason: phrase);
        expect(p.tryParse(phrase, strict: true), isNull, reason: phrase);
      }
    });
  });
}
