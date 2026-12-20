import 'package:brainiac_plus/features/automation/services/automation_create_args.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AutomationCreateArgs.from', () {
    test('extracts a valid cron from route arguments', () {
      final args = AutomationCreateArgs.from(const {'cron': '0 9 * * *'});
      expect(args.cron, '0 9 * * *');
    });

    test('rejects invalid cron expressions', () {
      expect(
        AutomationCreateArgs.from(const {'cron': '99 99 * * *'}).cron,
        isNull,
      );
      expect(AutomationCreateArgs.from(const {'cron': 'garbage'}).cron, isNull);
      // Valido ma mai: il 30 febbraio non arriva, e l'editor non deve
      // partire da un'automazione che aspetterebbe per sempre.
      expect(
        AutomationCreateArgs.from(const {'cron': '0 0 30 2 *'}).cron,
        isNull,
      );
    });

    test('un campo di venti cifre si scarta, senza lanciare', () {
      // Prima isValidCron lanciava FormatException, e la rotta che portava
      // quel cron non apriva l'editor.
      for (final cron in [
        '0 99999999999999999999 * * *',
        '*/99999999999999999999 * * * *',
        '0 8 * * 12345678901234567890',
      ]) {
        final args = AutomationCreateArgs.from({
          'cron': cron,
          'prompt': 'Guarda il disco',
        });
        expect(args.cron, isNull, reason: cron);
        expect(args.instruction, 'Guarda il disco', reason: cron);
      }
    });

    test('tolerates null, non-map and missing-key arguments', () {
      expect(AutomationCreateArgs.from(null).cron, isNull);
      expect(AutomationCreateArgs.from(42).cron, isNull);
      expect(AutomationCreateArgs.from(const {'other': 'x'}).cron, isNull);
      expect(AutomationCreateArgs.from(const {'cron': 123}).cron, isNull);
      expect(AutomationCreateArgs.from(null).isEmpty, isTrue);
      expect(AutomationCreateArgs.from('ogni mattina').isEmpty, isTrue);
    });

    test('porta l\'istruzione (prompt, come nel motore) e il nome', () {
      final args = AutomationCreateArgs.from(const {
        'prompt': '  Controlla i test dei progetti  ',
        'name': 'Test rossi',
        'cron': ' 0 8 * * * ',
      });

      expect(args.instruction, 'Controlla i test dei progetti');
      expect(args.name, 'Test rossi');
      expect(args.cron, '0 8 * * *');
      expect(args.isEmpty, isFalse);
      // «instruction» vale come «prompt».
      expect(
        AutomationCreateArgs.from(const {
          'instruction': 'Fai il backup',
        }).instruction,
        'Fai il backup',
      );
    });

    test('tiene solo quello che regge: testi vuoti, troppo lunghi o non '
        'testi si scartano, il resto resta', () {
      final args = AutomationCreateArgs.from({
        'prompt': '   ',
        'name': 'x' * (AutomationCreateArgs.maxNameLength + 1),
        'cron': '0 20 * * *',
      });
      expect(args.instruction, isNull);
      expect(args.name, isNull);
      expect(args.cron, '0 20 * * *');

      final huge = AutomationCreateArgs.from({
        'prompt': 'a' * (AutomationCreateArgs.maxInstructionLength + 1),
        'name': 42,
      });
      expect(huge.isEmpty, isTrue);
    });

    test('un nome è una riga: gli a capo diventano spazi', () {
      final args = AutomationCreateArgs.from(const {
        'name': 'Backup\n  dei   progetti',
      });
      expect(args.name, 'Backup dei progetti');
    });

    test('una mappa qualunque va bene, non solo Map<String, …>', () {
      final args = AutomationCreateArgs.from(<Object?, Object?>{
        'prompt': 'Guarda il disco',
        7: 'ignorato',
      });
      expect(args.instruction, 'Guarda il disco');
    });

    test('gli argomenti già tipizzati passano com\'erano', () {
      const typed = AutomationCreateArgs(name: 'Già pronta');
      expect(AutomationCreateArgs.from(typed), same(typed));
    });
  });

  group('AutomationCreateArgs.draft', () {
    test('riempie il modulo dell\'editor con quello che è arrivato', () {
      final draft = AutomationCreateArgs.from(const {
        'prompt': 'Controlla lo spazio su disco',
        'name': 'Disco',
        'cron': '0 20 * * *',
      }).draft;

      expect(draft.instruction, 'Controlla lo spazio su disco');
      expect(draft.name, 'Disco');
      expect(draft.schedule, '0 20 * * *');
      expect(draft.resolvedCron, '0 20 * * *');
    });

    test(
      'quello che manca resta vuoto, e il nome lo propone l\'istruzione',
      () {
        final draft = AutomationCreateArgs.from(const {
          'prompt': 'Controlla lo spazio su disco',
        }).draft;

        expect(draft.name, isEmpty);
        expect(draft.schedule, isEmpty);
        expect(draft.suggestedName, 'Controlla lo spazio su disco');
        expect(draft.blockedReason(creating: true), isNull);
      },
    );
  });
}
