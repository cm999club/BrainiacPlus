import 'dart:async';

import 'package:brainiac_plus/core/services/automation_engine.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_task.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_coordinator.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart'
    show reasoningExhaustedAdvice, reasoningExhaustedFact;
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/models/automation_enums.dart';
import 'package:brainiac_plus/features/automation/services/automation_labels.dart';
import 'package:brainiac_plus/features/automation/services/automation_run_state.dart';
import 'package:brainiac_plus/features/settings/settings_paths.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('outcomeWord', () {
    test('una parola per ogni esito', () {
      const expected = {
        AutomationRunOutcome.handedOff: 'Affidata all\'agente',
        AutomationRunOutcome.queued: 'In coda',
        AutomationRunOutcome.running: 'In corso',
        AutomationRunOutcome.completed: 'Completata',
        AutomationRunOutcome.failed: 'Fallita',
        AutomationRunOutcome.needsInput: 'Serve te',
        AutomationRunOutcome.interrupted: 'Interrotta',
        AutomationRunOutcome.blocked: 'Bloccata',
        AutomationRunOutcome.cancelled: 'Annullata',
      };
      expect(expected.keys, unorderedEquals(AutomationRunOutcome.values));
      expected.forEach((outcome, word) {
        expect(outcomeWord(outcome), word, reason: '$outcome');
      });
    });

    test('una consegna non è un successo', () {
      // «Riuscita» per un compito appena messo in coda faceva sembrare
      // verde anche un agente che poi falliva.
      for (final outcome in AutomationRunOutcome.values) {
        expect(outcomeWord(outcome), isNot(contains('Riuscita')));
      }
    });
  });

  group('runWord: la parola della riga e dello storico', () {
    final at = DateTime(2026, 11, 3, 5);

    test('il blocco dice chi; il resto è la parola dell\'esito', () {
      for (final outcome in AutomationRunOutcome.values) {
        final run = LastRun(outcome: outcome, at: at);
        expect(
          runWord(run),
          outcome == AutomationRunOutcome.blocked
              ? 'Bloccata dal controllo di sicurezza'
              : outcomeWord(outcome),
          reason: '$outcome',
        );
      }
    });

    test('ferma a chiedere: «Serve te» finché la coda la tiene, «Fermata a '
        'chiedere» quando lo dice la memoria', () {
      expect(
        runWord(LastRun(outcome: AutomationRunOutcome.needsInput, at: at)),
        'Serve te',
      );
      expect(
        runWord(
          LastRun(
            outcome: AutomationRunOutcome.needsInput,
            at: at,
            fromMemory: true,
          ),
        ),
        'Fermata a chiedere',
      );
      // Anche quando la coda la tiene ma non la sa più riprendere (dopo un
      // riavvio): «Serve te» prometterebbe un «Riprendi» che non c'è.
      expect(
        runWord(
          LastRun(
            outcome: AutomationRunOutcome.needsInput,
            at: at,
            resumable: false,
          ),
        ),
        'Fermata a chiedere',
      );
      // Gli altri esiti dalla memoria hanno la loro parola di sempre.
      expect(
        runWord(
          LastRun(
            outcome: AutomationRunOutcome.completed,
            at: at,
            fromMemory: true,
          ),
        ),
        'Completata',
      );
    });
  });

  group('categoryLabel', () {
    test('in italiano, «Altro» per le personalizzate', () {
      const expected = {
        AutomationCategory.socialMedia: 'Social',
        AutomationCategory.productivity: 'Produttività',
        AutomationCategory.communication: 'Comunicazione',
        AutomationCategory.dataSync: 'Dati',
        AutomationCategory.monitoring: 'Monitoraggio',
        AutomationCategory.reporting: 'Riepiloghi',
        AutomationCategory.marketing: 'Marketing',
        AutomationCategory.development: 'Sviluppo',
        AutomationCategory.custom: 'Altro',
      };
      expect(expected.keys, unorderedEquals(AutomationCategory.values));
      expected.forEach((category, label) {
        expect(categoryLabel(category), label, reason: '$category');
      });
    });

    test('nessuna resta in inglese', () {
      for (final category in AutomationCategory.values) {
        if (category == AutomationCategory.marketing) continue; // uguale
        expect(categoryLabel(category), isNot(category.label));
      }
    });
  });

  group('explainRunError: i casi noti', () {
    test('senza istruzione, con il rimedio', () {
      const raws = [
        'UnimplementedError: Nessun esecutore API per Facebook. Dai a questa '
            'automazione un campo config["prompt"] e la eseguirà l\'agente.',
        'UnimplementedError: Nessuna azione browser per Custom. Dai a questa '
            'automazione un campo config["prompt"] e la eseguirà l\'agente.',
        'Nessuna automazione app per Instagram.',
        // Come il motore lo dirà in italiano.
        'Non c\'è niente da eseguire: manca l\'istruzione. Aprila con '
            '«Modifica» e scrivi cosa deve fare.',
        'Manca l’istruzione.',
      ];
      for (final raw in raws) {
        final explained = explainRunError(raw);
        expect(
          explained.sentence,
          'Non aveva un\'istruzione: scrivi cosa deve fare.',
          reason: raw,
        );
        expect(explained.fixInstruction, isTrue, reason: raw);
        expect(explained.technical, raw);
      }
    });

    test(
      'la frase vera del motore, quando un\'automazione non ha istruzione',
      () async {
        // Il motore è quello che produce il testo: se ne cambia le parole,
        // questo test lo dice.
        final log = await AutomationEngine().execute(
          Automation(
            id: 'senza',
            name: 'Senza istruzione',
            description: '',
            category: AutomationCategory.custom,
            service: ServiceProvider.custom,
            createdAt: DateTime(2026, 1, 1),
            updatedAt: DateTime(2026, 1, 1),
          ),
        );
        expect(log.status, AutomationStatus.failed);
        final explained = explainRunError(log.errorMessage!);
        expect(explained.fixInstruction, isTrue, reason: log.errorMessage);
        expect(explained.technical, log.errorMessage);
      },
    );

    test('il motore AI che non risponde', () {
      const raws = [
        'Exception: Local LLM server not available — start Ollama/DS4 and '
            'retry.',
        'SocketException: Connection refused (OS Error: Connection refused, '
            'errno = 111), address = 127.0.0.1, port = 11434',
        'ClientException with SocketException: Failed host lookup: '
            'localhost',
      ];
      for (final raw in raws) {
        final explained = explainRunError(raw);
        expect(
          explained.sentence,
          'Il motore AI locale non rispondeva: avvialo e riprova.',
          reason: raw,
        );
        expect(explained.fixInstruction, isFalse);
        expect(explained.technical, raw);
      }
    });

    test('il controllo di sicurezza, con il suo resoconto vero', () {
      // La coda rifiuta il compito con il riassunto di questa pipeline.
      final blocked = AgentCoordinator().run(
        const AgentTask(
          userInput: 'Libera spazio con rm -rf ~/vecchi',
          intent: 'action',
        ),
      );
      expect(blocked.verdict, AgentVerdict.blocked);

      final explained = explainRunError(blocked.summary);
      expect(
        explained.sentence,
        'Il controllo di sicurezza l\'ha fermata: chiede un\'operazione '
        'pericolosa («rm -rf»).',
      );
      expect(explained.fixInstruction, isFalse);
      expect(explained.technical, blocked.summary.trim());
    });

    test('i motivi noti del controllo di sicurezza', () {
      final locked = explainRunError(
        '🚫 **Agent Pipeline Report** — 1 blocker(s) — action required\n\n'
        '**Blockers (1):**\n'
        '• Locked file referenced: "pubspec.yaml" — explicit user approval '
        'required.\n',
      );
      expect(
        locked.sentence,
        'Il controllo di sicurezza l\'ha fermata: tocca un file protetto '
        '(«pubspec.yaml»).',
      );
      final secret = explainRunError(
        '**Blockers (1):**\n'
        '• Potential secret/credential file: "go_backend/.env" — never '
        'touch without asking.',
      );
      expect(
        secret.sentence,
        'Il controllo di sicurezza l\'ha fermata: tocca un file che può '
        'contenere segreti («go_backend/.env»).',
      );
      // Anche solo il motivo, senza il resoconto intorno.
      expect(
        explainRunError(
          'Dangerous operation requested: "git push --force" — requires '
          'explicit approval.',
        ).sentence,
        'Il controllo di sicurezza l\'ha fermata: chiede un\'operazione '
        'pericolosa («git push --force»).',
      );
    });

    test('un blocco detto già in italiano tiene il suo motivo', () {
      expect(
        explainRunError(
          'Bloccata dal controllo di sicurezza: tocca file di sistema.',
        ).sentence,
        'Il controllo di sicurezza l\'ha fermata: tocca file di sistema.',
      );
      expect(
        explainRunError('Bloccata dal controllo di sicurezza').sentence,
        'Il controllo di sicurezza l\'ha fermata: l\'istruzione chiede '
        'qualcosa per cui serve il tuo permesso.',
      );
    });

    test('la modalità che il sistema non sa fare', () {
      final app = explainRunError(
        'Unsupported operation: App automation not supported on Linux',
      );
      expect(
        app.sentence,
        'Su Linux non so automatizzare le app: scrivi cosa deve fare e la '
        'eseguirà l\'assistente.',
      );
      // Con un'istruzione l'esegue l'agente, su qualunque sistema.
      expect(app.fixInstruction, isTrue);

      final browser = explainRunError(
        'Browser automation not supported on Android',
      );
      expect(
        browser.sentence,
        'Su Android non so automatizzare il browser: scrivi cosa deve fare e '
        'la eseguirà l\'assistente.',
      );

      // Come il motore lo dirà in italiano.
      expect(
        explainRunError(
          'Su Linux non so automatizzare le app: serve Android.',
        ).sentence,
        app.sentence,
      );
    });

    test('l\'agente che non c\'è', () {
      final explained = explainRunError(
        'Bad state: Questa automazione ha un prompt ma l\'agente non è '
        'disponibile in questo contesto.',
      );
      expect(
        explained.sentence,
        'L\'agente in background non era disponibile: l\'istruzione non è '
        'partita.',
      );
      expect(explained.fixInstruction, isFalse);
    });
  });

  group('explainRunError: il resto', () {
    test('si riporta com\'è, senza il nome della classe', () {
      const cases = {
        // Dopo «Non è riuscita:» la frase continua: niente maiuscola.
        'Il backend non risponde su 127.0.0.1:8000':
            'Non è riuscita: il backend non risponde su 127.0.0.1:8000.',
        'StateError: database chiuso': 'Non è riuscita: database chiuso.',
        'Exception: Bad state: doppio prefisso':
            'Non è riuscita: doppio prefisso.',
        'FormatException: JSON non valido': 'Non è riuscita: JSON non valido.',
        'Invalid argument(s): valore strano': 'Non è riuscita: valore strano.',
        'Exception: Fatto male!': 'Non è riuscita: fatto male!',
        'Exception: con i due punti in fondo:':
            'Non è riuscita: con i due punti in fondo.',
        // Il nome dell'argomento tra parentesi fa parte del prefisso.
        'Invalid argument (count): troppo: 3': 'Non è riuscita: troppo: 3.',
      };
      cases.forEach((raw, sentence) {
        final explained = explainRunError(raw);
        expect(explained.sentence, sentence, reason: raw);
        expect(explained.fixInstruction, isFalse, reason: raw);
        expect(explained.technical, raw, reason: raw);
      });
    });

    test('di un testo su più righe dice la prima, e tiene tutto sotto', () {
      const raw = 'Exception: prima riga\nseconda riga';
      final explained = explainRunError(raw);
      expect(explained.sentence, 'Non è riuscita: prima riga.');
      expect(explained.technical, raw);
    });

    test('senza testo non inventa un motivo', () {
      for (final raw in ['', '   ', 'Exception: ']) {
        expect(
          explainRunError(raw).sentence,
          'Non è riuscita, e non so dire perché.',
          reason: '«$raw»',
        );
      }
    });

    test('il motivo dopo «Non è riuscita:» non ha la maiuscola, tranne le '
        'sigle e i nomi', () {
      // La frase vera della coda quando il ragionamento esaurisce i token.
      const raw = '$reasoningExhaustedFact: $reasoningExhaustedAdvice.';
      final explained = explainRunError(raw);
      expect(
        explained.sentence,
        'Non è riuscita: il ragionamento ha esaurito i token anche spento: '
        'dividi il compito in passi più piccoli, o dai più token alla '
        '«Risposta» del profilo in $kSettingsModelParams.',
      );
      expect(explained.technical, raw);

      const kept = {
        'API del backend spenta': 'Non è riuscita: API del backend spenta.',
        'HTTP 500 dal motore': 'Non è riuscita: HTTP 500 dal motore.',
        'Ollama non ha il modello qwen3':
            'Non è riuscita: Ollama non ha il '
            'modello qwen3.',
        'BrainiacPlus si è chiusa': 'Non è riuscita: BrainiacPlus si è chiusa.',
        'È finito lo spazio sul disco':
            'Non è riuscita: è finito lo spazio sul disco.',
        'L\'agente si è fermato': 'Non è riuscita: l\'agente si è fermato.',
      };
      kept.forEach((raw, sentence) {
        expect(explainRunError(raw).sentence, sentence, reason: raw);
      });
    });

    test('il vecchio testo inglese del motore diventa una frase italiana, e '
        'resta sotto «Dettagli tecnici»', () {
      // Prima del passaggio all'italiano il motore scriveva così quando
      // un'automazione non aveva niente da eseguire: è il caso «manca
      // l'istruzione», e il rimedio è lo stesso.
      for (final raw in [
        'API automation not yet implemented.',
        'UnimplementedError: API execution not yet implemented for Facebook',
        'UnimplementedError: Browser automation not yet implemented for '
            'Custom',
        'UnimplementedError: App automation not yet implemented for Instagram',
        'UnimplementedError: Action type searchFlights not implemented',
      ]) {
        final explained = explainRunError(raw);
        expect(
          explained.sentence,
          'Non aveva un\'istruzione: scrivi cosa deve fare.',
          reason: raw,
        );
        expect(explained.fixInstruction, isTrue, reason: raw);
        expect(explained.technical, raw);
      }
    });

    test('il resto in inglese non si riporta: lo si dice in italiano, e il '
        'testo resta per «Dettagli tecnici»', () {
      for (final raw in [
        'TimeoutException after 0:00:05.000000: Future not completed',
        'RangeError (index): Invalid value: Not in inclusive range 0..2: 5',
        'Exception: Failed to launch URL: https://example.com',
        'Invalid argument(s): Query is required for googleSearch action',
        'PlatformException(error, Failed to launch, null, null)',
        'NoSuchMethodError: The method \'run\' was called on null.',
      ]) {
        final explained = explainRunError(raw);
        expect(
          explained.sentence,
          'Non è riuscita per un motivo che non so tradurre.',
          reason: raw,
        );
        expect(explained.fixInstruction, isFalse, reason: raw);
        expect(explained.technical, raw);
      }
    });

    test('anche una parola inglese sola, senza nessuna italiana, è inglese: '
        'gli errori della coda non arrivano alla frase rossa', () {
      // La coda salva `e.toString()`: prima «Bad state: No element» diventava
      // «Non è riuscita: no element.», e così «Queue closed» e la
      // connessione chiusa di un client HTTP, in inglese nella frase rossa.
      for (final raw in [
        'Bad state: No element',
        'Bad state: Queue closed',
        'HttpException: Connection closed while receiving data, uri = '
            'http://127.0.0.1:8081/v1/chat/completions',
      ]) {
        final explained = explainRunError(raw);
        expect(
          explained.sentence,
          'Non è riuscita per un motivo che non so tradurre.',
          reason: raw,
        );
        expect(explained.technical, raw, reason: raw);
      }
      // Quello che è italiano, o non è di nessuna lingua, resta com'è.
      const kept = {
        'Ubuntu non risponde': 'Non è riuscita: Ubuntu non risponde.',
        'Gemma': 'Non è riuscita: Gemma.',
        'Timeout scaduto': 'Non è riuscita: timeout scaduto.',
        'Il comando git è fallito: fatal: not a git repository (or any of '
                'the parent directories): .git':
            'Non è riuscita: il comando git è fallito: fatal: not a git '
            'repository (or any of the parent directories): .git.',
        // La frase dell'esecutore degli agenti (`transportStopText`), col
        // dettaglio tecnico accanto: è italiana, e il dettaglio resta.
        'Il motore AI non ha risposto (errore imprevisto del motore AI · '
                '`Bad state: No element`).':
            'Non è riuscita: il motore AI non ha risposto (errore imprevisto '
            'del motore AI · `Bad state: No element`).',
      };
      kept.forEach((raw, sentence) {
        expect(explainRunError(raw).sentence, sentence, reason: raw);
      });
    });

    test('gli errori HTTP inglesi più comuni non arrivano alla frase rossa: '
        'il testo resta per «Dettagli tecnici»', () {
      // Prima contava solo le parole del suo elenco, e nessuna di queste ci
      // stava: «Non è riuscita: internal Server Error.», in inglese.
      for (final raw in [
        'Internal Server Error',
        'Service Unavailable',
        'Bad Gateway',
        'Too many requests',
        'context length exceeded',
      ]) {
        final explained = explainRunError(raw);
        expect(
          explained.sentence,
          'Non è riuscita per un motivo che non so tradurre.',
          reason: raw,
        );
        expect(explained.fixInstruction, isFalse, reason: raw);
        expect(explained.technical, raw, reason: raw);
      }
      // I prestiti che i messaggi italiani usano non contano: con una sola
      // parola inglese e nessuna italiana il messaggio sarebbe inglese, e
      // «Socket chiuso» diventerebbe «non so tradurre».
      const kept = {
        'Socket chiuso': 'Non è riuscita: socket chiuso.',
        'Timeout scaduto': 'Non è riuscita: timeout scaduto.',
        'Gemma': 'Non è riuscita: Gemma.',
      };
      kept.forEach((raw, sentence) {
        expect(explainRunError(raw).sentence, sentence, reason: raw);
      });
    });

    test('una frase italiana con qualche parola inglese resta italiana', () {
      expect(
        explainRunError(
          'Il motore AI non ha risposto (HTTP 500: Internal Server Error).',
        ).sentence,
        'Non è riuscita: il motore AI non ha risposto (HTTP 500: Internal '
        'Server Error).',
      );
      // Una parola sola non fa una lingua.
      expect(explainRunError('boom').sentence, 'Non è riuscita: boom.');
      expect(explainRunError('timeout').sentence, 'Non è riuscita: timeout.');
    });

    test('una frase italiana che riporta l\'uscita inglese di un comando '
        'resta italiana, con l\'uscita', () {
      // Prima contava la riga intera: le parole inglesi dell'uscita di git
      // erano più di quelle italiane, e la frase diventava «per un motivo
      // che non so tradurre», con il motivo vero nascosto nei dettagli.
      const raw =
          'Il comando git è fallito: fatal: not a git repository (or any of '
          'the parent directories): .git';
      expect(
        explainRunError(raw).sentence,
        'Non è riuscita: il comando git è fallito: fatal: not a git '
        'repository (or any of the parent directories): .git.',
      );
      // Una frase inglese prima dei due punti resta inglese.
      expect(
        explainRunError(
          'Exception: Failed to launch URL: https://example.com',
        ).sentence,
        'Non è riuscita per un motivo che non so tradurre.',
      );
    });

    test('i nomi dei programmi della macchina tengono la maiuscola', () {
      const kept = {
        'Ubuntu non risponde agli aggiornamenti':
            'Non è riuscita: Ubuntu non risponde agli aggiornamenti.',
        'Go non è installato': 'Non è riuscita: Go non è installato.',
        'Gemma non ha caricato il modello':
            'Non è riuscita: Gemma non ha caricato il modello.',
        'Wayland ha chiuso la finestra':
            'Non è riuscita: Wayland ha chiuso la finestra.',
      };
      kept.forEach((raw, sentence) {
        expect(explainRunError(raw).sentence, sentence, reason: raw);
      });
    });

    test('un guasto del database si dice come lo dice il database', () {
      expect(
        explainRunError(
          'DatabaseException(database is locked (code 5 SQLITE_BUSY))',
        ).sentence,
        'Non è riuscita: il database è occupato da un altro processo.',
      );
      final other = explainRunError(
        'SqfliteFfiException(sqlite_error: 1, , SqliteException(1): while '
        'preparing statement, no such table: automation_logs)',
      );
      expect(
        other.sentence,
        'Non è riuscita: il database delle automazioni ha dato un errore.',
      );
      expect(other.technical, startsWith('SqfliteFfiException('));
    });

    test('nessuna frase comincia con il nome di un\'eccezione', () {
      // La coda salva `e.toString()`: qui anche quelli veri, come Dart li
      // stampa.
      final list = <int>[1, 2, 3];
      for (final raw in [
        'UnimplementedError: boh',
        'Bad state: boh',
        'Unsupported operation: boh',
        'Exception: boh',
        'StateError: boh',
        '${RangeError.range(5, 0, 2, 'index')}',
        '${RangeError.index(5, list)}',
        '${ArgumentError.value(3, 'count', 'troppo')}',
        '${StateError('boh')}',
        '${UnsupportedError('boh')}',
        '${const FormatException('boh')}',
        '${TimeoutException('boh', const Duration(seconds: 5))}',
      ]) {
        final sentence = explainRunError(raw).sentence;
        expect(
          sentence,
          isNot(matches(RegExp('Error|Exception|Bad state|Unsupported'))),
          reason: raw,
        );
      }
    });
  });

  group('explainDatabaseError', () {
    test('occupato da un altro processo: le frasi di SQLite', () {
      for (final raw in [
        'DatabaseException(database is locked (code 5 SQLITE_BUSY))',
        'SqfliteFfiException(sqlite_error: 6, , database table is locked)',
        'SQLITE_LOCKED',
      ]) {
        final explained = explainDatabaseError(_Raw(raw));
        expect(
          explained.reason,
          'il database è occupato da un altro processo',
          reason: raw,
        );
        expect(explained.technical, raw);
      }
    });

    test('chiuso: le due frasi di sqflite', () {
      for (final raw in [
        'DatabaseException(error database_closed)',
        'DatabaseException(This database has already been closed)',
      ]) {
        expect(
          explainDatabaseError(_Raw(raw)).reason,
          'il database è chiuso',
          reason: raw,
        );
      }
    });

    test('il resto: una frase sola, e il testo intero per i dettagli', () {
      const raw =
          'SqfliteFfiException(sqlite_error: 1, , SqliteException(1): while '
          'preparing statement, no such table: automation_logs, SQL logic '
          'error (code 1)\n  Causing statement: SELECT * FROM automation_logs '
          'WHERE automation_id = ?, parameters: a1})';
      final explained = explainDatabaseError(_Raw(raw));

      expect(
        explained.reason,
        'il database delle automazioni ha dato un errore',
      );
      expect(
        explained.sentence,
        'Il database delle automazioni ha dato un errore.',
      );
      expect(explained.technical, raw);
      // Anche un errore che non viene da sqflite: chi chiede sa già che
      // viene dal database.
      final dart = explainDatabaseError(StateError('il disco non risponde'));
      expect(dart.reason, 'il database delle automazioni ha dato un errore');
      expect(dart.technical, 'Bad state: il disco non risponde');
    });

    test('rilegge le sue frasi: tradurre due volte non cambia il motivo', () {
      for (final raw in [
        'DatabaseException(database is locked (code 5 SQLITE_BUSY))',
        'DatabaseException(error database_closed)',
        'SqfliteFfiException(sqlite_error: 1, , no such table: x)',
      ]) {
        final once = explainDatabaseError(_Raw(raw));
        final twice = explainDatabaseError(once.sentence);
        expect(twice.reason, once.reason, reason: raw);
        expect(isDatabaseError(once.sentence), isTrue, reason: raw);
      }
    });

    test('isDatabaseError riconosce sqflite e SQLite, non il resto', () {
      for (final raw in [
        'DatabaseException(error database_closed)',
        'SqfliteFfiException(sqlite_error: 1, , boom)',
        'SqliteException(5): database is locked',
        'MissingPluginException(No implementation found for method '
            'getDatabasesPath on channel com.tekartik.sqflite)',
        'database is locked',
      ]) {
        expect(isDatabaseError(raw), isTrue, reason: raw);
      }
      for (final raw in [
        'il disco non risponde',
        'Nei test il database delle automazioni si sceglie con useDatabase.',
        'database chiuso',
        'comando distruttivo',
        'Connection refused',
      ]) {
        expect(isDatabaseError(raw), isFalse, reason: raw);
      }
    });

    test('un testo che nomina sqflite o SQLite non è per questo un guasto del '
        'database delle automazioni', () {
      // Gli errori di un agente sul progetto dell'utente: prima bastava la
      // parola «sqflite» o «sqlite_» nel testo, e diventavano tutti «il
      // database delle automazioni ha dato un errore», senza più il testo
      // vero. Si riconoscono le eccezioni, non le parole.
      const cases = {
        'FileSystemException: Cannot open file, path = '
                '\'/home/u/sviluppo/sqflite_demo/lib/main.dart\' (OS Error: '
                'No such file or directory, errno = 2)':
            'Non è riuscita per un motivo che non so tradurre.',
        'Exception: aggiornare sqflite alla 2.4 ha rotto pub get':
            'Non è riuscita: aggiornare sqflite alla 2.4 ha rotto pub get.',
        'StateError: sqlite_master non è leggibile nel progetto dell\'utente':
            'Non è riuscita: sqlite_master non è leggibile nel progetto '
            'dell\'utente.',
      };
      cases.forEach((raw, sentence) {
        expect(isDatabaseError(raw), isFalse, reason: raw);
        final explained = explainRunError(raw);
        expect(explained.sentence, sentence, reason: raw);
        expect(explained.technical, raw, reason: raw);
      });
    });

    test('due spiegazioni uguali sono uguali', () {
      expect(
        explainDatabaseError('database is locked'),
        explainDatabaseError('database is locked'),
      );
      expect(
        explainDatabaseError('database is locked').hashCode,
        explainDatabaseError('database is locked').hashCode,
      );
      expect(
        explainDatabaseError('database is locked'),
        isNot(explainDatabaseError('error database_closed')),
      );
    });
  });
}

/// Un errore che si stampa come [text], com'è.
class _Raw {
  const _Raw(this.text);

  final String text;

  @override
  String toString() => text;
}
