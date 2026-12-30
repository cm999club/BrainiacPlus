import 'package:brainiac_plus/core/services/automation_engine.dart';
import 'package:brainiac_plus/core/utils/platform_helper.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/models/automation_enums.dart';
import 'package:brainiac_plus/features/automation/services/automation_labels.dart'
    show explainRunError;
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';

Automation _auto({
  Map<String, dynamic> config = const {},
  AutomationMode mode = AutomationMode.api,
}) => Automation(
  id: 'a1',
  name: 'rapporto mattutino',
  description: '',
  category: AutomationCategory.monitoring,
  service: ServiceProvider.github,
  preferredMode: mode,
  triggerType: TriggerType.scheduled,
  status: AutomationStatus.scheduled,
  config: config,
  cronSchedule: '0 9 * * *',
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

/// La modalità che questa piattaforma non sa eseguire: «App» dove manca ADB
/// (Linux, dove girano i test), «Browser» su Android. È la trappola che
/// prima uccideva anche un'istruzione valida.
final _unsupportedHere = PlatformHelper.supportsADB
    ? AutomationMode.browser
    : AutomationMode.app;

/// Il nome di una classe in testa al messaggio, come lo metteva
/// `e.toString()`: «Bad state: », «UnimplementedError: »…
final _classPrefix = RegExp(
  r'^(Bad state|Unsupported operation|Invalid argument|\w*(Error|Exception))\b',
);

void main() {
  group('agentPromptOf', () {
    test('legge il prompt solo quando ce n\'è uno vero', () {
      expect(agentPromptOf(_auto()), isNull);
      expect(agentPromptOf(_auto(config: {'prompt': '   '})), isNull);
      expect(agentPromptOf(_auto(config: {'prompt': 42})), isNull);
      expect(
        agentPromptOf(_auto(config: {'prompt': '  controlla i test  '})),
        'controlla i test',
      );
    });
  });

  group('esecuzione via agente', () {
    test('un\'automazione con prompt diventa un task dell\'agente', () async {
      String? seenPrompt;
      String? seenProject;
      final engine = AutomationEngine(
        dispatchToAgent: (prompt, {projectPath, kit}) async {
          seenPrompt = prompt;
          seenProject = projectPath;
          return 'bgtask:123';
        },
      );

      final log = await engine.execute(
        _auto(
          config: {
            'prompt': 'Esegui i test e riassumi i fallimenti',
            'projectPath': '/home/u/progetto',
          },
        ),
      );

      expect(seenPrompt, 'Esegui i test e riassumi i fallimenti');
      expect(seenProject, '/home/u/progetto');
      expect(log.status, AutomationStatus.completed);
      expect(log.result?['agentTaskId'], 'bgtask:123');
      expect(log.steps.last, contains('bgtask:123'));
    });

    test('il prompt vince sul mode: un\'automazione api non finisce nello '
        'stub non implementato', () async {
      final engine = AutomationEngine(
        dispatchToAgent: (prompt, {projectPath, kit}) async => 'bgtask:9',
      );
      final log = await engine.execute(
        _auto(config: {'prompt': 'fai qualcosa'}, mode: AutomationMode.api),
      );
      expect(log.status, AutomationStatus.completed);
      expect(log.errorMessage, isNull);
    });

    test('il prompt vince anche sulla modalità che questa piattaforma non '
        'ha («App» su Linux): consegna e registra', () async {
      // La trappola è vera qui: senza istruzione questa modalità non parte.
      expect(
        AutomationEngine().canExecuteOnCurrentPlatform(
          _auto(mode: _unsupportedHere),
        ),
        isFalse,
      );

      String? seenPrompt;
      final engine = AutomationEngine(
        dispatchToAgent: (prompt, {projectPath, kit}) async {
          seenPrompt = prompt;
          return 'bgtask:77';
        },
      );
      final automation = _auto(
        config: {'prompt': 'controlla i test'},
        mode: _unsupportedHere,
      );

      final log = await engine.execute(automation);

      expect(seenPrompt, 'controlla i test');
      expect(log.status, AutomationStatus.completed);
      expect(log.result?['agentTaskId'], 'bgtask:77');
      expect(log.errorMessage, isNull);
      expect(log.steps.last, contains('bgtask:77'));
      // E la domanda «può partire qui?» ora dice lo stesso.
      expect(engine.canExecuteOnCurrentPlatform(automation), isTrue);
    });

    test('prompt senza agente disponibile: fallimento esplicito', () async {
      final engine = AutomationEngine();
      final automation = _auto(config: {'prompt': 'fai qualcosa'});

      final log = await engine.execute(automation);

      expect(log.status, AutomationStatus.failed);
      expect(log.errorMessage, contains('agente non è'));
      expect(engine.canExecuteOnCurrentPlatform(automation), isFalse);
    });

    // Prima chiedeva `contains('prompt')`: il messaggio nominava la chiave
    // config["prompt"]. Chi lo legge vede il campo «Cosa deve fare», quindi
    // la via indicata ora è quella.
    test('senza prompt il comportamento di prima resta intatto, con un '
        'messaggio che indica la via', () async {
      final log = await AutomationEngine(
        dispatchToAgent: (prompt, {projectPath, kit}) async =>
            fail('non deve essere chiamato senza prompt'),
      ).execute(_auto());
      expect(log.status, AutomationStatus.failed);
      expect(log.errorMessage, contains('scrivi cosa deve fare'));
      expect(log.errorMessage, isNot(contains('config')));
    });

    test('senza istruzione, la modalità che qui non esiste dà un log '
        'fallito, non un\'eccezione', () async {
      // Prima `execute` lanciava fuori dal try: il controller contava un
      // fallimento e lo storico restava vuoto.
      final log = await AutomationEngine(
        dispatchToAgent: (prompt, {projectPath, kit}) async =>
            fail('non deve essere chiamato senza prompt'),
      ).execute(_auto(mode: _unsupportedHere));

      expect(log.status, AutomationStatus.failed);
      expect(log.endTime, isNotNull);
      expect(
        log.errorMessage,
        startsWith('Su ${PlatformHelper.platformName} non so automatizzare'),
      );
    });
  });

  group('compito bloccato dal controllo di sicurezza', () {
    test('rifiutato appena consegnato: l\'esecuzione è fallita, col motivo '
        'del controllo', () async {
      final asked = <String>[];
      final engine = AutomationEngine(
        dispatchToAgent: (prompt, {projectPath, kit}) async => 'bgtask:5',
        blockedReasonOf: (taskId) {
          asked.add(taskId);
          return 'comando distruttivo';
        },
      );

      final log = await engine.execute(
        _auto(config: {'prompt': 'cancella tutto'}),
      );

      expect(asked, ['bgtask:5'], reason: 'chiede del compito appena nato');
      expect(log.status, AutomationStatus.failed);
      expect(log.isSuccess, isFalse);
      expect(
        log.errorMessage,
        'Bloccata dal controllo di sicurezza: comando distruttivo',
      );
      expect(log.endTime, isNotNull);
      // L'id resta: lo storico ritrova il compito, e il suo stato.
      expect(log.result?['agentTaskId'], 'bgtask:5');
      // Niente «Affidata all'agente»: non la esegue nessuno. E nessun passo
      // che ripeta il motivo.
      expect(log.steps, isEmpty);
    });

    test(
      'un compito che il controllo lascia passare resta una consegna',
      () async {
        final engine = AutomationEngine(
          dispatchToAgent: (prompt, {projectPath, kit}) async => 'bgtask:6',
          blockedReasonOf: (_) => null,
        );

        final log = await engine.execute(_auto(config: {'prompt': 'riassumi'}));

        expect(log.status, AutomationStatus.completed);
        expect(log.errorMessage, isNull);
        expect(log.result?['agentTaskId'], 'bgtask:6');
      },
    );

    test('il motivo del controllo resta intero dopo i due punti; vuoto, la '
        'frase dice comunque cosa è successo', () async {
      Future<AutomationLog> blockedWith(String reason) => AutomationEngine(
        dispatchToAgent: (prompt, {projectPath, kit}) async => 'bgtask:7',
        blockedReasonOf: (_) => reason,
      ).execute(_auto(config: {'prompt': 'x'}));

      expect(
        (await blockedWith('\nBlockers (1):\n• rm -rf /\n')).errorMessage,
        'Bloccata dal controllo di sicurezza: Blockers (1):\n• rm -rf /',
      );
      expect(
        (await blockedWith('   ')).errorMessage,
        'Bloccata dal controllo di sicurezza.',
      );
    });

    test('la domanda arriva solo dopo una consegna vera', () async {
      var asked = false;
      final log = await AutomationEngine(
        dispatchToAgent: (prompt, {projectPath, kit}) async =>
            throw StateError('coda chiusa'),
        blockedReasonOf: (_) {
          asked = true;
          return 'mai';
        },
      ).execute(_auto(config: {'prompt': 'x'}));

      expect(asked, isFalse);
      expect(log.status, AutomationStatus.failed);
      expect(log.errorMessage, 'coda chiusa');
      expect(log.result, isNull, reason: 'nessun compito è nato');
    });
  });

  group('testi del motore', () {
    test(
      'la consegna dice a chi è andata, con il compito da seguire',
      () async {
        final log = await AutomationEngine(
          dispatchToAgent: (prompt, {projectPath, kit}) async => 'bgtask:123',
        ).execute(_auto(config: {'prompt': 'x'}));

        expect(log.steps, [
          'Affidata all\'agente in background (compito bgtask:123).',
        ]);
      },
    );

    test('nessun fallimento comincia col nome di una classe, e nessun passo '
        'lo ripete', () async {
      final scenarios = {
        'senza agente': AutomationEngine().execute(
          _auto(config: {'prompt': 'x'}),
        ),
        'senza istruzione': AutomationEngine().execute(_auto()),
        'senza istruzione, nel browser': AutomationEngine().execute(
          _auto(
            mode: PlatformHelper.supportsBrowserAutomation
                ? AutomationMode.browser
                : AutomationMode.api,
          ),
        ),
        'modalità che qui non esiste': AutomationEngine().execute(
          _auto(mode: _unsupportedHere),
        ),
        'coda che lancia': AutomationEngine(
          dispatchToAgent: (prompt, {projectPath, kit}) async =>
              throw Exception('disco pieno'),
        ).execute(_auto(config: {'prompt': 'x'})),
      };

      for (final MapEntry(key: name, value: run) in scenarios.entries) {
        final log = await run;
        final message = log.errorMessage!;
        expect(log.status, AutomationStatus.failed, reason: name);
        expect(message, isNot(matches(_classPrefix)), reason: name);
        expect(
          log.steps.where(
            (s) => s.contains(message) || s.startsWith('Execution'),
          ),
          isEmpty,
          reason: name,
        );
      }
    });

    test('i motivi del motore sono quelli scritti per chi li legge', () async {
      expect(
        (await AutomationEngine().execute(
          _auto(config: {'prompt': 'x'}),
        )).errorMessage,
        'L\'agente non è disponibile: l\'istruzione non è partita.',
      );
      expect(
        (await AutomationEngine().execute(_auto())).errorMessage,
        'Manca l\'istruzione: scrivi cosa deve fare e la eseguirà l\'agente.',
      );
    });
  });

  group('failureReason', () {
    test('toglie il nome della classe e tiene il messaggio', () {
      expect(failureReason(StateError('coda chiusa')), 'coda chiusa');
      expect(failureReason(UnsupportedError('niente ADB')), 'niente ADB');
      expect(failureReason(UnimplementedError('manca')), 'manca');
      expect(failureReason(Exception('disco pieno')), 'disco pieno');
      expect(failureReason(const FormatException('json rotto')), 'json rotto');
      expect(failureReason(ArgumentError('serve un URL')), 'serve un URL');
      expect(failureReason(ArgumentError.value(5, 'n', 'troppo')), 'troppo: 5');
    });

    test('quello che non ha un nome di classe davanti resta com\'è', () {
      expect(failureReason('boom'), 'boom');
      expect(failureReason('Errore: disco pieno'), 'Errore: disco pieno');
      expect(failureReason('  spazi intorno  '), 'spazi intorno');
    });

    test('un errore senza messaggio lo dice, senza il nome della classe', () {
      // Prima: «Errore senza descrizione (UnimplementedError).», il nome di
      // una classe Dart tra parentesi nello storico.
      for (final error in <Object>[
        UnimplementedError(),
        Exception(),
        StateError(''),
        _Printed('Instance of \'_Segreto\''),
      ]) {
        expect(failureReason(error), 'Errore senza descrizione.');
      }
    });

    test('un guasto del database resta intero: lo dice in italiano chi lo '
        'mostra, e il testo vero resta per «Dettagli tecnici»', () {
      // Prima diventava qui la sua frase italiana, e il testo vero non
      // restava nemmeno nei dettagli. Lo storico, il toast e il registro lo
      // traducono comunque (`explainRunError`), e così la riga e l'editor
      // per una scrittura rifiutata.
      for (final (raw, sentence) in const [
        (
          'DatabaseException(database is locked (code 5 SQLITE_BUSY))',
          'Non è riuscita: il database è occupato da un altro processo.',
        ),
        (
          'DatabaseException(error database_closed)',
          'Non è riuscita: il database è chiuso.',
        ),
        (
          'SqfliteFfiException(sqlite_error: 1, , SqliteException(1): while '
              'preparing statement, no such table: automation_logs, SQL logic '
              'error (code 1)}) sql \'SELECT * FROM automation_logs\'',
          'Non è riuscita: il database delle automazioni ha dato un errore.',
        ),
      ]) {
        final kept = failureReason(_Printed(raw));
        expect(kept, raw);
        final shown = explainRunError(kept);
        expect(shown.sentence, sentence, reason: raw);
        expect(shown.technical, raw);
      }
    });

    test('un errore che nomina sqflite senza esserlo tiene il suo motivo', () {
      // Il motore non tocca il database: qui un guasto del database ci
      // arrivava solo per una parola nel testo, e il motivo vero spariva.
      expect(
        failureReason(
          Exception('aggiornare sqflite alla 2.4 ha rotto pub get'),
        ),
        'aggiornare sqflite alla 2.4 ha rotto pub get',
      );
      expect(
        failureReason(
          StateError('sqlite_master non è leggibile nel progetto dell\'utente'),
        ),
        'sqlite_master non è leggibile nel progetto dell\'utente',
      );
    });

    test(
      'un\'eccezione che si stampa tra parentesi lascia il suo messaggio',
      () {
        expect(
          failureReason(
            PlatformException(
              code: 'error',
              message: 'Impossibile aprire il link',
            ),
          ),
          'Impossibile aprire il link',
        );
        expect(
          failureReason(PlatformException(code: 'senza_browser')),
          'senza_browser',
        );
        expect(
          failureReason(_Printed('FooException(qualcosa è andato storto)')),
          'qualcosa è andato storto',
        );
        expect(failureReason('Exception: Bad state: doppio'), 'doppio');
        expect(
          failureReason(
            _Printed(
              'ClientException with SocketException: Connection refused '
              '(OS Error: Connection refused, errno = 111)',
            ),
          ),
          'Connection refused (OS Error: Connection refused, errno = 111)',
        );
      },
    );

    test('nessun motivo porta il nome di una classe o una pila di '
        'parentesi', () {
      final names = RegExp(
        r'[A-Z]\w*(Exception|Error)\b|^(Bad state|Unsupported operation|'
        r'Invalid argument)|Instance of|\(\(|\)\)',
      );
      for (final error in <Object>[
        StateError('coda chiusa'),
        UnsupportedError('niente ADB'),
        Exception('disco pieno'),
        const FormatException('json rotto'),
        ArgumentError.value(5, 'n', 'troppo'),
        RangeError.range(5, 0, 2, 'index'),
        PlatformException(code: 'error', message: 'Failed to launch'),
        _Printed('Converting object failed: Instance of \'_Foo\''),
        _Printed('Errore (SocketException: Connection refused)'),
      ]) {
        final reason = failureReason(error);
        expect(reason, isNot(matches(names)), reason: '$error');
        expect(reason.trim(), isNotEmpty, reason: '$error');
      }
      // I guasti del database restano interi (il test qui sopra): quello
      // che si legge è la loro traduzione, e lì il nome non c'è.
      for (final error in const [
        _Printed('DatabaseException(database is locked (code 5 SQLITE_BUSY))'),
        _Printed('DatabaseException(error database_closed)'),
        _Printed(
          'SqfliteFfiException(sqlite_error: 1, , SqliteException(1): no '
          'such table: x)',
        ),
        _Printed(
          'MissingPluginException(No implementation found for method '
          'getDatabasesPath on channel com.tekartik.sqflite)',
        ),
      ]) {
        final shown = explainRunError(failureReason(error)).sentence;
        expect(shown, isNot(matches(names)), reason: '$error');
        expect(shown, contains('database'), reason: '$error');
      }
    });
  });
}

/// Un errore che si stampa come [text], com'è.
class _Printed {
  const _Printed(this.text);

  final String text;

  @override
  String toString() => text;
}
