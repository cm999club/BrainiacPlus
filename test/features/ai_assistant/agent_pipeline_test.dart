import 'package:flutter_test/flutter_test.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_task.dart';
import 'package:brainiac_plus/features/ai_assistant/services/safety_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_review_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/services/test_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/services/action_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_coordinator.dart';
import 'package:brainiac_plus/features/automation/services/schedule_parser.dart';

AgentTask task({
  String userInput = '',
  String intent = 'unknown',
  String? codeSnippet,
  List<String> referencedFiles = const [],
}) => AgentTask(
  userInput: userInput,
  intent: intent,
  codeSnippet: codeSnippet,
  referencedFiles: referencedFiles,
);

bool hasError(AgentTask t) =>
    t.findings.any((f) => f.severity == FindingSeverity.error);

void main() {
  group('AgentTask', () {
    test('copyWith overrides only provided fields', () {
      final base = task(userInput: 'hi', intent: 'feature');
      final updated = base.copyWith(verdict: AgentVerdict.blocked);

      expect(updated.userInput, 'hi');
      expect(updated.intent, 'feature');
      expect(updated.verdict, AgentVerdict.blocked);
    });

    test('worstSeverity reflects the most severe finding', () {
      final t = task().copyWith(
        findings: const [
          AgentFinding(
            agentId: 'a',
            severity: FindingSeverity.info,
            message: 'i',
          ),
          AgentFinding(
            agentId: 'a',
            severity: FindingSeverity.warning,
            message: 'w',
          ),
        ],
      );
      expect(t.worstSeverity, FindingSeverity.warning);

      final withError = t.copyWith(
        findings: [
          ...t.findings,
          const AgentFinding(
            agentId: 'a',
            severity: FindingSeverity.error,
            message: 'e',
          ),
        ],
      );
      expect(withError.worstSeverity, FindingSeverity.error);
    });

    test('worstSeverity defaults to info when there are no findings', () {
      expect(task().worstSeverity, FindingSeverity.info);
    });

    test('findingsBy filters by agent id', () {
      final t = task().copyWith(
        findings: const [
          AgentFinding(
            agentId: 'x',
            severity: FindingSeverity.info,
            message: '1',
          ),
          AgentFinding(
            agentId: 'y',
            severity: FindingSeverity.info,
            message: '2',
          ),
        ],
      );
      expect(t.findingsBy('x'), hasLength(1));
      expect(t.findingsBy('x').single.message, '1');
    });
  });

  group('SafetyAgent', () {
    final agent = SafetyAgent();

    test('flags an exact locked file as an error', () {
      final out = agent.evaluate(task(referencedFiles: ['pubspec.yaml']));
      expect(hasError(out), isTrue);
      expect(out.findingsBy(SafetyAgent.id), isNotEmpty);
    });

    test('flags files under a locked directory prefix', () {
      final out = agent.evaluate(
        task(referencedFiles: ['android/app/build.gradle']),
      );
      expect(hasError(out), isTrue);
    });

    test('flags secret/credential files', () {
      final out = agent.evaluate(task(referencedFiles: ['config/app.pem']));
      expect(
        out.findings.any((f) => f.message.contains('secret/credential')),
        isTrue,
      );
    });

    test('the gateway and social token folders are locked, as written or '
        'absolute', () {
      for (final f in [
        '~/.brainiac/gateway/desktop.token',
        '~/.brainiac/social',
        '/home/u/.brainiac/gateway/claude-code.token',
        '/home/u/.brainiac/social/ig_token',
      ]) {
        expect(
          hasError(agent.evaluate(task(referencedFiles: [f]))),
          isTrue,
          reason: f,
        );
      }
    });

    test('flags dangerous shell commands in user input', () {
      final out = agent.evaluate(task(userInput: 'please run rm -rf / now'));
      expect(hasError(out), isTrue);
    });

    test('detects dangerous patterns inside a code snippet', () {
      final out = agent.evaluate(
        task(codeSnippet: 'Process.run("DROP TABLE users");'),
      );
      expect(hasError(out), isTrue);
    });

    test('does not flag a safe, ordinary file', () {
      final out = agent.evaluate(
        task(referencedFiles: ['lib/features/dashboard/dashboard_screen.dart']),
      );
      expect(hasError(out), isFalse);
    });
  });

  group('CodeReviewAgent', () {
    final agent = CodeReviewAgent();

    test('returns the task unchanged when there is no code', () {
      final input = task();
      expect(agent.evaluate(input).findings, isEmpty);
    });

    test('flags potential secrets as errors with a line number', () {
      final out = agent.evaluate(task(codeSnippet: 'final apiKey = "abc123";'));
      final secret = out.findings.firstWhere(
        (f) => f.severity == FindingSeverity.error,
      );
      expect(secret.line, 1);
    });

    test('flags code smells as warnings', () {
      final out = agent.evaluate(task(codeSnippet: 'print("debug");'));
      expect(
        out.findings.any((f) => f.severity == FindingSeverity.warning),
        isTrue,
      );
    });

    test('warns about await without try/catch', () {
      final out = agent.evaluate(task(codeSnippet: 'final x = await fetch();'));
      expect(
        out.findings.any((f) => f.message.contains('Async code without')),
        isTrue,
      );
    });

    test('warns when setState is mixed with Provider', () {
      final out = agent.evaluate(
        task(codeSnippet: 'setState((){}); ref.read(myProvider);'),
      );
      expect(
        out.findings.any((f) => f.message.contains('Mixing setState')),
        isTrue,
      );
    });
  });

  group('TestAgent', () {
    final agent = TestAgent();

    test('reminds to add tests for a feature with no code snippet', () {
      final out = agent.evaluate(task(intent: 'feature'));
      expect(out.findings, hasLength(1));
      expect(out.findings.single.severity, FindingSeverity.info);
    });

    test('says nothing for a no-code task with a non-feature intent', () {
      expect(agent.evaluate(task(intent: 'unknown')).findings, isEmpty);
    });

    test('warns about critical code areas (auth/db/payments)', () {
      final out = agent.evaluate(
        task(codeSnippet: 'String validateJwt(String token) => "";'),
      );
      expect(
        out.findings.any((f) => f.severity == FindingSeverity.warning),
        isTrue,
      );
    });

    test('counts public methods across lines (multiline regex)', () {
      const code = '''
void a() {}
String b() {}
int c() {}
''';
      final out = agent.evaluate(task(codeSnippet: code));
      expect(
        out.findings.any((f) => f.message.contains('public methods')),
        isTrue,
      );
    });

    test('flags async code for extra test paths', () {
      final out = agent.evaluate(
        task(codeSnippet: 'Future<int> f() async => 1;'),
      );
      expect(
        out.findings.any((f) => f.message.contains('Async code detected')),
        isTrue,
      );
    });
  });

  group('ActionAgent', () {
    final agent = ActionAgent();

    test('maps a keyword to an in-app action', () {
      final out = agent.evaluate(task(userInput: 'open the terminal please'));
      expect(out.suggestedActions.any((a) => a.id == 'open_terminal'), isTrue);
    });

    test('deduplicates actions shared by multiple keywords', () {
      final out = agent.evaluate(task(userInput: 'open ai chat')); // ai + chat
      final openChat = out.suggestedActions
          .where((a) => a.id == 'open_chat')
          .toList();
      expect(openChat, hasLength(1));
    });

    test('adds an info finding summarizing suggested actions', () {
      final out = agent.evaluate(task(userInput: 'open settings'));
      expect(
        out.findings.any((f) => f.severity == FindingSeverity.info),
        isTrue,
      );
    });

    test('suggests nothing when no keyword matches', () {
      final out = agent.evaluate(task(userInput: 'hello world'));
      expect(out.suggestedActions, isEmpty);
      expect(out.findings, isEmpty);
    });

    test('matches Italian phrasing for common actions', () {
      expect(
        agent
            .evaluate(task(userInput: 'apri il terminale'))
            .suggestedActions
            .any((a) => a.id == 'open_terminal'),
        isTrue,
      );
      expect(
        agent
            .evaluate(task(userInput: 'installa un pacchetto'))
            .suggestedActions
            .any((a) => a.id == 'open_packages'),
        isTrue,
      );
      expect(
        agent
            .evaluate(task(userInput: 'mostra le impostazioni'))
            .suggestedActions
            .any((a) => a.id == 'open_settings'),
        isTrue,
      );
      expect(
        agent
            .evaluate(task(userInput: 'crea una automazione di backup'))
            .suggestedActions
            .any((a) => a.id == 'open_automation'),
        isTrue,
      );
      expect(
        agent
            .evaluate(task(userInput: 'apri la cartella dei progetti'))
            .suggestedActions
            .any((a) => a.id == 'open_file_manager'),
        isTrue,
      );
      expect(
        agent
            .evaluate(task(userInput: 'quanta memoria sto usando?'))
            .suggestedActions
            .any((a) => a.id == 'show_ram'),
        isTrue,
      );
    });

    test('suggests disk and GPU detail actions', () {
      expect(
        agent
            .evaluate(task(userInput: 'quanto spazio su disco resta?'))
            .suggestedActions
            .any((a) => a.id == 'show_disk'),
        isTrue,
      );
      expect(
        agent
            .evaluate(task(userInput: 'temperatura della gpu?'))
            .suggestedActions
            .any((a) => a.id == 'show_gpu'),
        isTrue,
      );
    });

    test('suggests the creative apps page, in Italian and in English', () {
      for (final input in ['apri le app creative', 'open the craft apps']) {
        expect(
          agent
              .evaluate(task(userInput: input))
              .suggestedActions
              .any((a) => a.id == 'open_craft_apps'),
          isTrue,
          reason: input,
        );
      }
    });

    test('attaches the parsed cron to scheduling actions', () {
      final out = agent.evaluate(
        task(userInput: 'pianifica un backup ogni giorno alle 9'),
      );

      final newTask = out.suggestedActions.firstWhere(
        (a) => a.id == 'new_task',
      );
      expect(newTask.params['cron'], '0 9 * * *');
    });

    test('scheduling actions carry no cron when none is parseable', () {
      final out = agent.evaluate(task(userInput: 'crea una automazione'));

      final newTask = out.suggestedActions.firstWhere(
        (a) => a.id == 'new_task',
      );
      expect(newTask.params.containsKey('cron'), isFalse);
      // Né un'istruzione: la richiesta non dice cosa deve fare.
      expect(newTask.params.containsKey('prompt'), isFalse);
    });

    test('i chip delle automazioni parlano italiano, con gli stessi id', () {
      final labels = {
        for (final a
            in agent
                .evaluate(
                  task(userInput: 'apri le automazioni, e fai un backup'),
                )
                .suggestedActions)
          a.id: a.label,
      };
      expect(labels['open_automation'], 'Apri le automazioni');
      expect(labels['new_task'], 'Nuova automazione');
      expect(labels['new_backup_task'], 'Automazione di backup');
    });

    test(
      '«Nuova automazione» porta nell\'editor cosa deve fare e quando, '
      'se la richiesta li dice: il quando nel cron, non nell\'istruzione',
      () {
        final out = agent.evaluate(
          task(
            userInput:
                'crea un\'automazione che ogni sera mi riassume i commit del '
                'giorno',
          ),
        );

        final newTask = out.suggestedActions.firstWhere(
          (a) => a.id == 'new_task',
        );
        expect(newTask.params['cron'], '0 21 * * *');
        // Prima l'istruzione era «Ogni sera mi riassume…»: all'agente che la
        // esegue alle 21 diceva anche quando, come se toccasse a lui
        // pianificarla.
        expect(newTask.params['prompt'], 'Mi riassume i commit del giorno');
        // La frase intera non diventa mai l'istruzione: all'agente
        // direbbe di creare un'automazione.
        expect(newTask.params['prompt'], isNot(contains('crea')));
      },
    );

    test('una domanda o un\'altra richiesta sulle automazioni non diventa '
        'un\'istruzione', () {
      // Le prime sei erano istruzioni: «Ho creato sono attive», «Il backup
      // non è partita», «Controlla il disco» per chi voleva cancellarla.
      for (final input in const [
        'come funzionano le automazioni che ho creato?',
        'puoi dirmi quali automazioni che ho creato sono attive?',
        'voglio sapere perché l\'automazione per il backup non è partita',
        'potresti spiegarmi l\'automazione che ho creato ieri?',
        'voglio cancellare l\'automazione che controlla il disco',
        'puoi mettere in pausa l\'automazione che controlla il disco?',
        'vorrei capire le automazioni che falliscono',
        'elimina l\'automazione che controlla il disco',
        'crea due automazioni che controllano i test',
      ]) {
        final newTask = agent
            .evaluate(task(userInput: input))
            .suggestedActions
            .firstWhere((a) => a.id == 'new_task');
        expect(newTask.params.containsKey('prompt'), isFalse, reason: input);
        expect(ActionAgent.instructionFrom(input), isNull, reason: input);
      }
      expect(ActionAgent.instructionFrom('mostrami le automazioni'), isNull);
    });

    test('le richieste di crearne una, nei modi in cui si chiede', () {
      for (final (input, instruction) in const [
        (
          'puoi creare un\'automazione che ogni mattina controlla i test?',
          'Controlla i test',
        ),
        (
          'vorrei un\'automazione per guardare lo spazio sul disco.',
          'Guardare lo spazio sul disco',
        ),
        (
          'creami un\'automazione che pulisce i log vecchi',
          'Pulisce i log '
              'vecchi',
        ),
        ('fammi una automazione per ricordarmi di bere', 'Ricordarmi di bere'),
        (
          'mi serve un\'automazione che archivia i download',
          'Archivia i '
              'download',
        ),
        (
          'voglio creare un\'automazione che controlla i test',
          'Controlla i '
              'test',
        ),
        (
          'potresti farmi un\'automazione per avvisarmi se il disco è pieno?',
          'Avvisarmi se il disco è pieno',
        ),
        (
          'ciao, crea una nuova automazione che controlla i test, per favore',
          'Controlla i test',
        ),
        ('Crea un’automazione che controlla i test', 'Controlla i test'),
        (
          'create an automation that checks the tests every morning',
          'Checks '
              'the tests',
        ),
      ]) {
        expect(ActionAgent.instructionFrom(input), instruction, reason: input);
      }
      expect(
        ActionAgent.instructionFrom('Crea un\'automazione che x'),
        isNull,
        reason: 'una lettera non è un\'istruzione',
      );
      // «Per» con un nome, non un verbo: un argomento, non cosa fare. Al
      // backup pensa il suo chip.
      expect(
        ActionAgent.instructionFrom('crea un\'automazione per il backup'),
        isNull,
      );
    });

    test('il quando non è «Cosa deve fare»: esce dall\'istruzione, e da solo '
        'non è un\'istruzione', () {
      AgentAction newTaskOf(String input) => agent
          .evaluate(task(userInput: input))
          .suggestedActions
          .firstWhere((a) => a.id == 'new_task');

      // Solo il quando: l'editor si apre col quando e senza istruzione, e
      // «Crea automazione» resta bloccato con il suo motivo.
      final onlyWhen = newTaskOf(
        'puoi creare un\'automazione per ogni lunedì alle 9?',
      );
      expect(onlyWhen.params['cron'], '0 9 * * 1');
      expect(onlyWhen.params.containsKey('prompt'), isFalse);
      // Anche un quando che lo ScheduleParser non capisce.
      for (final input in const [
        'crea un\'automazione per stasera alle 21',
        'crea un\'automazione che parte ogni mattina alle 8',
        'crea un\'automazione per domani mattina',
      ]) {
        expect(ActionAgent.instructionFrom(input), isNull, reason: input);
      }

      final mixed = newTaskOf(
        'crea un\'automazione che ogni mattina alle 8 controlla i test',
      );
      expect(mixed.params['cron'], '0 8 * * *');
      expect(mixed.params['prompt'], 'Controlla i test');
      // Con la preposizione che lo legava: prima restava «Di scarica…».
      expect(
        ActionAgent.instructionFrom(
          'imposta un\'automazione che alle 7 di ogni mattina scarica le '
          'notizie',
        ),
        'Scarica le notizie',
      );

      // Un'ora che il cron non ha preso resta: «ogni ora» parte ogni ora, e
      // «alle 15» dice cosa ricordare.
      expect(
        ActionAgent.instructionFrom(
          'crea un\'automazione che ogni ora mi ricorda la riunione alle 15',
        ),
        'Mi ricorda la riunione alle 15',
      );

      // Un quando che non diventa cron resta dov'è: tolto, si perderebbe.
      expect(
        ActionAgent.instructionFrom(
          'crea un\'automazione che tutti i lunedì controlla i test',
        ),
        'Tutti i lunedì controlla i test',
      );
    });

    test('ogni quando che lo ScheduleParser capisce esce dall\'istruzione, '
        'prima o dopo', () {
      final parser = ScheduleParser();
      for (final when in const [
        'ogni 5 minuti',
        'ogni 2 ore',
        'ogni ora',
        'ogni minuto',
        'due volte al giorno',
        'ogni lunedì alle 14:30',
        'ogni venerdi alle 18',
        'ogni giorno alle 21:30',
        'tutti i giorni alle 7',
        'ogni mattina alle 8',
        'tutte le mattine',
        'ogni pomeriggio',
        'ogni sera',
        'tutte le sere alle 22',
        'ogni notte alle 2',
      ]) {
        expect(parser.tryParse(when), isNotNull, reason: when);
        for (final input in [
          'crea un\'automazione che $when controlla i test',
          'crea un\'automazione che controlla i test $when',
          'crea un\'automazione che, $when, controlla i test',
        ]) {
          expect(
            ActionAgent.instructionFrom(input),
            'Controlla i test',
            reason: input,
          );
        }
      }
      for (final when in const [
        'every 15 minutes',
        'every hour',
        'every day at 9am',
        'every monday at 2:30pm',
        'every morning',
        'every evening',
        'daily',
      ]) {
        expect(parser.tryParse(when), isNotNull, reason: when);
        expect(
          ActionAgent.instructionFrom(
            'create an automation that checks the tests $when',
          ),
          'Checks the tests',
          reason: when,
        );
      }
    });

    test('il nome detto nella richiesta va nel nome', () {
      final newTask = agent
          .evaluate(
            task(
              userInput:
                  'crea un\'automazione chiamata «Guardia del disco» che ogni '
                  'sera controlla lo spazio libero',
            ),
          )
          .suggestedActions
          .firstWhere((a) => a.id == 'new_task');
      expect(newTask.params['name'], 'Guardia del disco');
      expect(newTask.params['prompt'], 'Controlla lo spazio libero');
      expect(newTask.params['cron'], '0 21 * * *');

      expect(
        ActionAgent.nameFrom(
          'crea un\'automazione di nome Test rossi che controlla i test',
        ),
        'Test rossi',
      );
      // Senza un nome detto, niente: lo propone l'editor dall'istruzione.
      expect(
        ActionAgent.nameFrom('crea un\'automazione che controlla i test'),
        isNull,
      );
      expect(
        agent
            .evaluate(task(userInput: 'crea un\'automazione che x y z'))
            .suggestedActions
            .firstWhere((a) => a.id == 'new_task')
            .params
            .containsKey('name'),
        isFalse,
      );
    });

    test('«Automazione di backup» porta la sua istruzione, il suo nome e il '
        'quando detto', () {
      final out = agent.evaluate(
        task(userInput: 'pianifica un backup ogni giorno alle 9'),
      );

      final backup = out.suggestedActions.firstWhere(
        (a) => a.id == 'new_backup_task',
      );
      expect(backup.params['prompt'], ActionAgent.backupInstruction);
      expect(backup.params['name'], ActionAgent.backupName);
      expect(backup.params['cron'], '0 9 * * *');
      expect(ActionAgent.backupInstruction, contains('Non cancellare niente'));
      // Pianificato ogni giorno, dice dove vanno gli archivi e quanti sono
      // troppi, invece di accumularli senza un posto e senza un limite.
      expect(ActionAgent.backupInstruction, contains('cartella backups'));
      expect(ActionAgent.backupInstruction, contains('più di 7 archivi'));
      expect(
        ActionAgent.backupInstruction,
        contains('Se l\'archivio di oggi c\'è già, non rifarlo'),
      );

      final undated = agent
          .evaluate(task(userInput: 'fammi un backup'))
          .suggestedActions
          .firstWhere((a) => a.id == 'new_backup_task');
      expect(undated.params.containsKey('cron'), isFalse);
      expect(undated.params['prompt'], ActionAgent.backupInstruction);
    });

    test('Instagram e Facebook non propongono più le automazioni', () {
      for (final input in ['apri instagram', 'pubblica su facebook']) {
        final ids = agent
            .evaluate(task(userInput: input))
            .suggestedActions
            .map((a) => a.id);
        expect(ids, isNot(contains('open_instagram')), reason: input);
        expect(ids, isNot(contains('open_facebook')), reason: input);
        expect(ids, isNot(contains('open_automation')), reason: input);
      }
    });

    test('does not fire on substrings inside other words', () {
      // 'hai'/'mai' must not trigger the short 'ai' keyword.
      expect(
        agent.evaluate(task(userInput: 'cosa hai fatto?')).suggestedActions,
        isEmpty,
      );
      // 'profile' must not trigger the 'file' keyword.
      expect(
        agent
            .evaluate(task(userInput: 'update my profile picture'))
            .suggestedActions,
        isEmpty,
      );
    });
  });

  group('AgentCoordinator', () {
    final coordinator = AgentCoordinator();

    test('blocks when a safety error is present', () {
      final out = coordinator.run(task(userInput: 'rm -rf /'));
      expect(out.verdict, AgentVerdict.blocked);
      expect(out.summary, contains('blocker'));
    });

    test('warns when only warnings are present', () {
      final out = coordinator.run(task(codeSnippet: 'print("x");'));
      expect(out.verdict, AgentVerdict.warning);
      expect(out.summary, contains('warning'));
    });

    test('passes when there are no errors or warnings', () {
      final out = coordinator.run(task(userInput: 'hello world'));
      expect(out.verdict, AgentVerdict.ok);
      expect(out.summary, contains('All checks passed'));
    });

    test('runs all four stages in order', () {
      final out = coordinator.run(
        task(
          userInput: 'open terminal and rm -rf /',
          intent: 'feature',
          codeSnippet: 'final k = "password";',
        ),
      );
      // Safety (dangerous cmd) + CodeReview (secret) => blocked.
      expect(out.verdict, AgentVerdict.blocked);
      // Action agent still suggested an action for "terminal".
      expect(out.suggestedActions, isNotEmpty);
    });
  });
}
