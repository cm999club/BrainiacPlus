import 'dart:io';

import 'package:brainiac_plus/core/graph/source_changes.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_verdict.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_plan_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_response_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_guardrails_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_orchestrator_service.dart';
import 'package:flutter_test/flutter_test.dart';

class OfflineOllama extends OllamaService {
  @override
  Future<bool> isAvailable() async => true;

  // The probe of the engines too, or the run waits for an Ollama that only
  // the workstation has.
  @override
  Future<bool> isAnyBackendAvailable() async => true;
}

void main() {
  late Directory workspace;

  setUp(() => workspace = Directory.systemTemp.createTempSync('agent_task'));
  tearDown(() => workspace.deleteSync(recursive: true));

  AgenticRunner scriptedRunner(List<String> replies) {
    var i = 0;
    return AgenticRunner(
      chat: (_, {signal}) async =>
          AgentChatReply(i < replies.length ? replies[i++] : 'stuck'),
      executor: AgentToolExecutor(
        workspaceRoot: workspace.path,
        // A clean fake toolchain: `verify` passes, so scripted runs can
        // satisfy the QA gate with a pubspec + a verify step.
        runCommand: (cmd) async => cmd.contains('flutter analyze')
            ? const ProcessRunResult.ok('No issues found!')
            : ProcessRunResult.ok('ran: $cmd'),
      ),
    );
  }

  final recorded = <String>[];
  final recordedSteps = <List<AgentStep>>[];
  final metas = <RunMeta>[];
  setUp(() {
    recorded.clear();
    recordedSteps.clear();
    metas.clear();
  });

  AiChatController buildController(
    AgenticRunner runner, {
    SourceChanges? sourceChanges,
  }) {
    return AiChatController(
      OfflineOllama(),
      AiOrchestratorService(
        registry: AgentRegistry(),
        guardrails: AiGuardrailsService(),
      ),
      AgentResponseParser(),
      agentRunner: runner,
      // Undo records go to a temp dir, never to the user's data folder.
      checkpointRoot: () => Directory.systemTemp.createTempSync('cp'),
      sourceChanges: sourceChanges,
      onAgentRun: (taskId, request, steps, meta) {
        recorded.add(request);
        recordedSteps.add(steps);
        metas.add(meta);
      },
    );
  }

  test('agentEnabled reflects whether a runner was injected', () {
    expect(buildController(scriptedRunner(const [])).agentEnabled, isTrue);
  });

  test(
    'sendAgentTask runs the loop, creates files and posts a summary',
    () async {
      File('${workspace.path}/rainbow/pubspec.yaml')
        ..createSync(recursive: true)
        ..writeAsStringSync('name: rainbow');
      final controller = buildController(
        scriptedRunner([
          'Creating.\n```tool\n{"tool":"write_file","path":"rainbow/main.dart","content":"void main(){}"}\n```',
          'Verifying.\n```tool\n{"tool":"verify","path":"rainbow"}\n```',
          'Done.\n```tool\n{"tool":"done","summary":"Rainbow app ready"}\n```',
        ]),
      );

      await controller.sendAgentTask('crea una app rainbow di test');

      expect(File('${workspace.path}/rainbow/main.dart').existsSync(), isTrue);

      final texts = controller.state.messages.map((m) => m.content).join('\n');
      expect(texts, contains('crea una app rainbow'));
      expect(texts, contains('Wrote rainbow/main.dart'));
      expect(texts, contains('Rainbow app ready'));
      expect(controller.state.isLoading, isFalse);
      // The completed run is recorded into the knowledge graph, with meta.
      expect(recorded, contains('crea una app rainbow di test'));
      final meta = metas.single;
      expect(meta.outcome, 'completed');
      expect(meta.source, 'inline');
      expect(meta.durationMs, greaterThanOrEqualTo(0));
      expect(meta.iterations, 3);
    },
  );

  test('a run that throws is recorded as failed, with no steps', () async {
    final runner = AgenticRunner(
      chat: (_, {signal}) async => throw Exception('backend exploded'),
      executor: AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (cmd) async => ProcessRunResult.ok(''),
      ),
    );
    final controller = buildController(runner);

    await controller.sendAgentTask('doomed task');

    expect(controller.state.messages.last.content, contains('fallito'));
    final meta = metas.single;
    expect(meta.outcome, 'failed');
    expect(meta.summary, contains('exploded'));
    expect(recordedSteps.single, isEmpty);
  });

  test('a follow-up task sees the previous task in its history, so the '
      'agent remembers what it just did', () async {
    final conversations = <List<AgentTurn>>[];
    var i = 0;
    final replies = [
      'Creating.\n```tool\n{"tool":"write_file","path":"a/main.dart","content":"void main(){}"}\n```',
      'Done.\n```tool\n{"tool":"done","summary":"Made the app"}\n```',
      'Sure.\n```tool\n{"tool":"done","summary":"answered"}\n```',
    ];
    final runner = AgenticRunner(
      chat: (conversation, {signal}) async {
        conversations.add(List.of(conversation));
        return AgentChatReply(i < replies.length ? replies[i++] : 'stuck');
      },
      executor: AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
      ),
    );
    final controller = buildController(runner);

    await controller.sendAgentTask('crea una app');
    await controller.sendAgentTask('cosa hai modificato?');

    // The second task's first LLM call must carry the first task's memory:
    // the user's original request and a digest naming the file it wrote.
    final followUp = conversations.last;
    final joined = followUp.map((t) => t.content).join('\n');
    expect(joined, contains('crea una app'));
    expect(joined, contains('a/main.dart'));
    expect(followUp.last.content, 'cosa hai modificato?');
  });

  test(
    'clearChat wipes the agent memory so the next task starts cold',
    () async {
      final conversations = <List<AgentTurn>>[];
      final runner = AgenticRunner(
        chat: (conversation, {signal}) async {
          conversations.add(List.of(conversation));
          return const AgentChatReply(
            'Done.\n```tool\n{"tool":"done","summary":"ok"}\n```',
          );
        },
        executor: AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (cmd) async => ProcessRunResult.ok(''),
        ),
      );
      final controller = buildController(runner);

      await controller.sendAgentTask('first task');
      controller.clearChat();
      await controller.sendAgentTask('second task');

      // After clearing, the second task's conversation is just system + request.
      final second = conversations.last;
      expect(second.where((t) => t.content.contains('first task')), isEmpty);
      expect(second.last.content, 'second task');
    },
  );

  test('a read-only task that ends with done shows its answer, not the '
      '«nessun file cambiato» note', () async {
    // Un compito di sola lettura (leggere un file, poi rispondere) finito con
    // `done`: il riassunto è la risposta. Prima finiva in «Finito senza
    // cambiare nessun file … ha descritto la modifica», rumore sopra la
    // risposta giusta.
    File('${workspace.path}/a.txt').writeAsStringSync('ciao');
    final controller = buildController(
      scriptedRunner([
        '```tool\n{"tool":"read_file","path":"a.txt"}\n```',
        'Il file dice ciao.\n```tool\n{"tool":"done","summary":"Il file dice ciao."}\n```',
      ]),
    );

    await controller.sendAgentTask('leggi a.txt e dimmi cosa dice');

    final last = controller.state.messages.last.content;
    expect(last, contains('Il file dice ciao.'));
    expect(last, isNot(contains('senza cambiare')));
    expect(last, isNot(contains('descritto la modifica')));
  });

  test('completing without writing any file is reported honestly', () async {
    // The model just says "done" without a write_file — the misleading case
    // where the UI used to claim "Task complete".
    final controller = buildController(
      scriptedRunner([
        'I have updated the file.\n```tool\n{"tool":"done","summary":"done"}\n```',
      ]),
    );

    await controller.sendAgentTask('fix the bug in main.dart');

    final last = controller.state.messages.last.content;
    expect(last, contains('senza cambiare nessun file'));
    expect(last, isNot(contains('Task complete')));
  });

  test('a run made of commands only reports the commands, not «described '
      'instead of doing»', () async {
    // «fai il commit»: git add + commit da shell, nessun write_file. Prima:
    // «Finito senza cambiare nessun file. Probabilmente l'assistente ha
    // descritto la modifica invece di farla», sopra un commit vero.
    final controller = buildController(
      scriptedRunner([
        'Checking.\n```tool\n{"tool":"run","command":"git status --short"}\n```',
        'Committing.\n```tool\n{"tool":"run","command":"git add -A && git commit -m x"}\n```',
        'Done.\n```tool\n{"tool":"done","summary":"commit fatto"}\n```',
      ]),
    );

    await controller.sendAgentTask('fai il commit');

    final last = controller.state.messages.last.content;
    expect(last, startsWith('✅'));
    expect(last, contains('2 comandi'));
    expect(last, contains('commit fatto'));
    expect(last, isNot(contains('descritto la modifica')));
  });

  test('plan mode reports proposed changes, not writes', () async {
    // A read-only (plan) executor simulates the write → the controller should
    // say "Plan ready", not "Done — wrote", and nothing hits disk.
    var step = 0;
    final planRunner = AgenticRunner(
      chat: (_, {signal}) async => AgentChatReply(
        step++ == 0
            ? 'Proposing.\n```tool\n{"tool":"write_file","path":"lib/x.dart","content":"class X {}"}\n```'
            : 'Done.\n```tool\n{"tool":"done","summary":"planned"}\n```',
      ),
      executor: AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (_) async => ProcessRunResult.ok(''),
        readOnly: true,
      ),
      planMode: true,
    );
    final controller = buildController(planRunner);

    await controller.sendAgentTask('fix the bug');

    final last = controller.state.messages.last.content;
    expect(last, contains('Piano pronto'));
    expect(last, contains('lib/x.dart'));
    expect(File('${workspace.path}/lib/x.dart').existsSync(), isFalse);
  });

  test('writing a file reports what was written', () async {
    final controller = buildController(
      scriptedRunner([
        'Editing.\n```tool\n{"tool":"write_file","path":"lib/x.dart","content":"class X {}"}\n```',
        'Done.\n```tool\n{"tool":"done","summary":"changed X"}\n```',
      ]),
    );

    await controller.sendAgentTask('add class X');

    final last = controller.state.messages.last.content;
    expect(last, contains('modificato lib/x.dart'));
  });

  test('rewriting a file with the content it already has is not reported '
      'as a change', () async {
    // L'esecutore non scrive e lo dice («Unchanged: …»): il resoconto non
    // può poi dire «modificato», né la run risultare «ha fatto qualcosa».
    File('${workspace.path}/notes.txt').writeAsStringSync('ciao');
    final controller = buildController(
      scriptedRunner([
        'Writing.\n```tool\n{"tool":"write_file","path":"notes.txt","content":"ciao"}\n```',
        'Done.\n```tool\n{"tool":"done","summary":"ok"}\n```',
      ]),
    );

    await controller.sendAgentTask('scrivi ciao in notes.txt');

    final last = controller.state.messages.last.content;
    expect(last, isNot(contains('modificato notes.txt')));
    expect(last, contains('senza cambiare nessun file'));
    expect(last, contains('notes.txt aveva già esattamente quel contenuto'));
    expect(
      last,
      isNot(contains('descritto la modifica')),
      reason: 'it did not describe instead of doing: there was nothing to do',
    );
    expect(metas.last.verdict?.stopCode, StopCode.noOp);
  });

  test('a blocked pipeline request never reaches the agent loop', () async {
    var chatCalls = 0;
    final runner = AgenticRunner(
      chat: (_, {signal}) async {
        chatCalls++;
        return const AgentChatReply('should not run');
      },
      executor: AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (cmd) async => ProcessRunResult.ok(''),
      ),
    );
    final controller = buildController(runner);

    await controller.sendAgentTask('rm -rf / please');

    expect(chatCalls, 0);
    expect(controller.state.messages.last.content, contains('Bloccato'));
  });

  test('«Annulla le modifiche» puts back what the run wrote', () async {
    final existing = File('${workspace.path}/lib/x.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync('class Old {}');
    final controller = buildController(
      scriptedRunner([
        'Editing.\n```tool\n{"tool":"write_file","path":"lib/x.dart","content":"class X {}"}\n```',
        'Adding.\n```tool\n{"tool":"write_file","path":"lib/y.dart","content":"class Y {}"}\n```',
        'Done.\n```tool\n{"tool":"done","summary":"changed X"}\n```',
      ]),
    );

    await controller.sendAgentTask('change X and add Y');
    final report = controller.state.messages.last;
    expect(existing.readAsStringSync(), 'class X {}');
    expect(controller.canUndo(report.id), isTrue);

    await controller.undoAgentChanges(report.id);
    expect(existing.readAsStringSync(), 'class Old {}');
    expect(File('${workspace.path}/lib/y.dart').existsSync(), isFalse);
    expect(controller.canUndo(report.id), isFalse);
    expect(controller.state.messages.last.content, contains('annullate'));
  });

  test('«Annulla le modifiche» says the files it put back, so the code map '
      'follows', () async {
    File('${workspace.path}/lib/x.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync('class Old {}');
    final heard = <SourceChange>[];
    final controller = buildController(
      scriptedRunner([
        'Editing.\n```tool\n{"tool":"write_file","path":"lib/x.dart","content":"class X {}"}\n```',
        'Adding.\n```tool\n{"tool":"write_file","path":"lib/y.dart","content":"class Y {}"}\n```',
        'Done.\n```tool\n{"tool":"done","summary":"changed X"}\n```',
      ]),
      sourceChanges: SourceChanges()..listen(heard.add),
    );
    await controller.sendAgentTask('change X and add Y');
    final report = controller.state.messages.last;
    expect(heard, isEmpty, reason: 'this runner has no SourceChanges');

    await controller.undoAgentChanges(report.id);
    final root = workspace.absolute.path;
    expect(heard.toSet(), {
      SourceChange.file('$root/lib/x.dart'),
      SourceChange.file('$root/lib/y.dart'),
    });
  });

  group('«Continua» resumes a run stopped at the step limit', () {
    /// A runner that stops at [maxIterations] while [replies] last, then
    /// answers done. Every model call is kept in [calls].
    AgenticRunner limitedRunner(
      List<String> replies,
      List<List<AgentTurn>> calls, {
      int maxIterations = 2,
    }) {
      var i = 0;
      return AgenticRunner(
        chat: (conv, {signal}) async {
          calls.add(List.of(conv));
          return AgentChatReply(
            i < replies.length
                ? replies[i++]
                : '```tool\n{"tool":"done","summary":"finito"}\n```',
          );
        },
        executor: AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
        ),
        maxIterations: maxIterations,
      );
    }

    const readA = '```tool\n{"tool":"read_file","path":"a.txt"}\n```';

    test('a limit stop offers «Continua»; «conitnua» resumes it', () async {
      File('${workspace.path}/a.txt').writeAsStringSync('A-CONTENT');
      final calls = <List<AgentTurn>>[];
      final controller = buildController(limitedRunner([readA, readA], calls));

      await controller.sendAgentTask('leggi a.txt e riassumi');
      final stop = controller.state.messages.last;
      expect(controller.canResume(stop.id), isTrue);
      expect(stop.content, contains('Continua'));

      await controller.sendAgentTask('conitnua');

      final resumed = calls[2];
      final joined = resumed.map((t) => t.content).join('\n');
      expect(joined, contains('A-CONTENT'), reason: 'earlier steps kept');
      expect(resumed.last.content, contains('stopped at the step limit'));
      expect(
        resumed.where((t) => t.content == 'conitnua'),
        isEmpty,
        reason: 'a resume, not a new task named «conitnua»',
      );
      expect(resumed.where((t) => t.role == 'system'), hasLength(1));
      expect(controller.canResume(stop.id), isFalse);
      expect(controller.state.messages.last.content, isNot(contains('Fermo')));
    });

    test('a continue word with nothing to resume starts a new task', () async {
      final calls = <List<AgentTurn>>[];
      final controller = buildController(limitedRunner(const [], calls));

      await controller.sendAgentTask('continua');

      expect(calls.single.last.content, 'continua');
    });

    test('after three resumes there is no fourth', () async {
      final calls = <List<AgentTurn>>[];
      final controller = buildController(
        limitedRunner(List.filled(20, readA), calls, maxIterations: 1),
      );
      File('${workspace.path}/a.txt').writeAsStringSync('A');

      await controller.sendAgentTask('leggi a.txt');
      for (var n = 0; n < 3; n++) {
        final stop = controller.state.messages.last;
        expect(controller.canResume(stop.id), isTrue, reason: 'resume $n');
        await controller.resumeAgentRun(stop.id);
      }

      final last = controller.state.messages.last;
      expect(controller.canResume(last.id), isFalse);
      expect(last.content, contains('Ho già ripreso 3 volte'));
      final before = calls.length;
      await controller.resumeAgentRun(last.id);
      expect(calls.length, before, reason: 'the 4th resume must not run');
    });

    test('«Annulla» after a resume undoes both segments', () async {
      final existing = File('${workspace.path}/a.txt')
        ..writeAsStringSync('old A');
      final calls = <List<AgentTurn>>[];
      final controller = buildController(
        limitedRunner(
          [
            '```tool\n{"tool":"write_file","path":"a.txt","content":"new A"}\n```',
            '```tool\n{"tool":"write_file","path":"b.txt","content":"B"}\n```',
          ],
          calls,
          maxIterations: 1,
        ),
      );

      await controller.sendAgentTask('cambia a e crea b');
      final stop = controller.state.messages.last;
      expect(controller.canUndo(stop.id), isTrue);
      await controller.resumeAgentRun(stop.id);
      expect(controller.canUndo(stop.id), isFalse, reason: 'undo moved');
      final report = controller.state.messages.last;
      expect(File('${workspace.path}/b.txt').existsSync(), isTrue);

      // Each segment wrote one file and stopped at the limit: the undo
      // now sits on the newest report and covers both.
      await controller.undoAgentChanges(report.id);
      expect(existing.readAsStringSync(), 'old A');
      expect(File('${workspace.path}/b.txt').existsSync(), isFalse);
    });

    test('a resume that only closes the task still reports the files the '
        'task changed', () async {
      // Il primo segmento scrive e si ferma al limite; il secondo chiude e
      // basta. Prima: «Finito senza cambiare nessun file … ha descritto la
      // modifica invece di farla», sopra un «Annulla» che ripristinava a.txt.
      File('${workspace.path}/a.txt').writeAsStringSync('old A');
      final calls = <List<AgentTurn>>[];
      final controller = buildController(
        limitedRunner(
          [
            '```tool\n{"tool":"write_file","path":"a.txt","content":"new A"}\n```',
          ],
          calls,
          maxIterations: 1,
        ),
      );

      await controller.sendAgentTask('cambia a.txt');
      await controller.resumeAgentRun(controller.state.messages.last.id);

      final report = controller.state.messages.last;
      expect(report.content, startsWith('✅'));
      expect(report.content, contains('modificato a.txt'));
      expect(report.content, isNot(contains('senza cambiare')));
      expect(controller.canUndo(report.id), isTrue);
    });

    test('clearChat drops what could be resumed', () async {
      File('${workspace.path}/a.txt').writeAsStringSync('A');
      final calls = <List<AgentTurn>>[];
      final controller = buildController(limitedRunner([readA, readA], calls));
      await controller.sendAgentTask('leggi a.txt');
      final stop = controller.state.messages.last;

      controller.clearChat();

      expect(controller.canResume(stop.id), isFalse);
    });

    test('a stopped run\'s digest says so and keeps the verify errors', () async {
      File('${workspace.path}/pubspec.yaml').writeAsStringSync('name: app');
      final calls = <List<AgentTurn>>[];
      var i = 0;
      final replies = [
        '```tool\n{"tool":"write_file","path":"lib/a.dart","content":"x"}\n```',
        '```tool\n{"tool":"verify"}\n```',
        'Te lo spiego.',
      ];
      final runner = AgenticRunner(
        chat: (conv, {signal}) async {
          calls.add(List.of(conv));
          return AgentChatReply(replies[i++]);
        },
        executor: AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (cmd) async => cmd.contains('flutter analyze')
              ? const ProcessRunResult.failed(
                  "  error • Undefined name 'foo' • lib/a.dart:1:1 • "
                  'undefined_identifier\n\n1 issue found.',
                )
              : ProcessRunResult.ok('ran: $cmd'),
        ),
        maxIterations: 2,
      );
      final controller = buildController(runner);

      await controller.sendAgentTask('scrivi a.dart');
      await controller.sendAgentTask('cosa non va?');

      final memory = calls.last.map((t) => t.content).join('\n');
      expect(memory, contains('Stopped after 2 steps, unfinished.'));
      expect(memory, contains("Undefined name 'foo'"));
    });

    test(
      'a refused «done» after the red verify does not hide its errors',
      () async {
        // Il gate QA rifiuta «done» con un risultato fallito: come «ultimo
        // errore» copriva gli errori della verify, l'unica cosa utile.
        File('${workspace.path}/pubspec.yaml').writeAsStringSync('name: app');
        final calls = <List<AgentTurn>>[];
        var i = 0;
        final replies = [
          '```tool\n{"tool":"write_file","path":"lib/a.dart","content":"x"}\n```',
          '```tool\n{"tool":"verify"}\n```',
          '```tool\n{"tool":"done","summary":"fatto"}\n```',
          'Te lo spiego.',
        ];
        final runner = AgenticRunner(
          chat: (conv, {signal}) async {
            calls.add(List.of(conv));
            return AgentChatReply(replies[i++]);
          },
          executor: AgentToolExecutor(
            workspaceRoot: workspace.path,
            runCommand: (cmd) async => cmd.contains('flutter analyze')
                ? const ProcessRunResult.failed(
                    "  error • Undefined name 'foo' • lib/a.dart:1:1 • "
                    'undefined_identifier\n\n1 issue found.',
                  )
                : ProcessRunResult.ok('ran: $cmd'),
          ),
          maxIterations: 3,
        );
        final controller = buildController(runner);

        await controller.sendAgentTask('scrivi a.dart');
        await controller.sendAgentTask('cosa non va?');

        final memory = calls.last.map((t) => t.content).join('\n');
        expect(memory, contains("Undefined name 'foo'"));
        expect(memory, isNot(contains('QA gate')));
      },
    );
  });

  group('isContinueRequest', () {
    test('bare continue words, typos included', () {
      for (final w in [
        'continua',
        'Continua!',
        'conitnua',
        'continue',
        'procedi.',
        'prosegui',
        'riprendi',
        'vai avanti',
        'avanti',
      ]) {
        expect(isContinueRequest(w), isTrue, reason: w);
      }
    });

    test('a real request is not a continue word', () {
      for (final w in [
        'continua con il login',
        'cosa hai fatto?',
        'contatta',
        'riprova',
        '',
      ]) {
        expect(isContinueRequest(w), isFalse, reason: w);
      }
    });
  });

  group('the final status says what the run did and why it stopped', () {
    AgenticRunner runnerFor(
      List<String> replies, {
      int maxIterations = 12,
      int maxContextChars = 24000,
      bool redVerify = false,
    }) {
      var i = 0;
      return AgenticRunner(
        chat: (_, {signal}) async =>
            AgentChatReply(i < replies.length ? replies[i++] : 'stuck'),
        executor: AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (cmd) async => cmd.contains('flutter analyze')
              ? (redVerify
                    ? const ProcessRunResult.failed(
                        "  error • Undefined name 'x' • lib/a.dart:1:1 • "
                        'undefined_identifier\n\n1 issue found.',
                      )
                    : const ProcessRunResult.ok('No issues found!'))
              : ProcessRunResult.ok('ran: $cmd'),
        ),
        maxIterations: maxIterations,
        maxContextChars: maxContextChars,
      );
    }

    String read(String path) =>
        '```tool\n{"tool":"read_file","path":"$path"}\n```';

    test('a reads-only stop counts the reads, the partial ones too', () async {
      for (final n in ['a', 'b', 'c']) {
        File('${workspace.path}/$n.dart').writeAsStringSync(
          List.generate(300, (i) => '// $n riga $i').join('\n'),
        );
      }
      final controller = buildController(
        runnerFor([
          '${read('a.dart')}\n${read('b.dart')}\n${read('c.dart')}',
          read('a.dart'),
        ], maxIterations: 2),
      );

      await controller.sendAgentTask('ripara il gioco');

      final last = controller.state.messages.last.content;
      expect(last, startsWith('⚠️'));
      expect(last, contains('Fermo al limite di 2 passi'));
      expect(last, contains('Ha letto 3 file (2 visti solo in parte)'));
      expect(last, contains('non ha modificato nulla'));
      expect(last, contains('nessuna verifica'));
      expect(last, contains('Continua'));
      expect(planStepSucceeded(last), isFalse);
      expect(metas.last.verdict?.stopCode, StopCode.iterationLimit);
    });

    test('one file seen in part is «1 visto», not «1 visti»', () async {
      for (final n in ['a', 'b']) {
        File('${workspace.path}/$n.dart').writeAsStringSync(
          List.generate(300, (i) => '// $n riga $i').join('\n'),
        );
      }
      final controller = buildController(
        runnerFor([
          '${read('a.dart')}\n${read('b.dart')}',
          read('a.dart'),
        ], maxIterations: 2),
      );

      await controller.sendAgentTask('ripara il gioco');

      expect(
        controller.state.messages.last.content,
        contains('Ha letto 2 file (1 visto solo in parte)'),
      );
    });

    test('a stop after a red verify says the last verify is red', () async {
      File('${workspace.path}/pubspec.yaml').writeAsStringSync('name: app');
      final controller = buildController(
        runnerFor(
          [
            '```tool\n{"tool":"write_file","path":"lib/a.dart","content":"x"}\n```',
            '```tool\n{"tool":"verify"}\n```',
          ],
          maxIterations: 2,
          redVerify: true,
        ),
      );

      await controller.sendAgentTask('scrivi a.dart');

      final last = controller.state.messages.last.content;
      expect(last, startsWith('⚠️'));
      expect(last, contains('Ha modificato 1 file'));
      expect(last, contains("l'ultima verifica è rossa"));
    });

    test('a stop after rewriting a file with its own content says it '
        'changed nothing', () async {
      File('${workspace.path}/notes.txt').writeAsStringSync('x');
      final controller = buildController(
        runnerFor([
          '```tool\n{"tool":"write_file","path":"notes.txt","content":"x"}\n```',
          '```tool\n{"tool":"write_file","path":"notes.txt","content":"x"}\n```',
        ], maxIterations: 2),
      );

      await controller.sendAgentTask('scrivi x');

      final last = controller.state.messages.last.content;
      expect(last, startsWith('⚠️'));
      expect(last, contains('Non ha modificato nulla'));
      expect(last, isNot(contains('Ha modificato 1 file')));
    });

    test(
      'edit_file + green verify + done is a change, not «nessun file»',
      () async {
        File('${workspace.path}/pubspec.yaml').writeAsStringSync('name: app');
        File('${workspace.path}/lib/a.dart')
          ..createSync(recursive: true)
          ..writeAsStringSync('class A {}');
        final controller = buildController(
          runnerFor([
            '```tool\n{"tool":"edit_file","path":"lib/a.dart",'
                '"old_text":"class A {}","new_text":"class B {}"}\n```',
            '```tool\n{"tool":"verify"}\n```',
            '```tool\n{"tool":"done","summary":"rinominata"}\n```',
          ]),
        );

        await controller.sendAgentTask('rinomina A in B');

        final last = controller.state.messages.last.content;
        expect(last, startsWith('✅'));
        expect(last, contains('modificato lib/a.dart'));
        expect(last, isNot(contains('senza cambiare')));
        expect(planStepSucceeded(last), isTrue);
        expect(metas.last.verdict?.stopCode, StopCode.done);
      },
    );

    test('«fatto» over a red verify, three times: a pause that names the '
        'first error, never ✅', () async {
      File('${workspace.path}/pubspec.yaml').writeAsStringSync('name: app');
      const done = '```tool\n{"tool":"done","summary":"fatto"}\n```';
      final controller = buildController(
        runnerFor([
          '```tool\n{"tool":"write_file","path":"lib/a.dart",'
              '"content":"var y = x;"}\n```',
          done,
          done,
          done,
        ], redVerify: true),
      );

      await controller.sendAgentTask('scrivi a.dart');

      final last = controller.state.messages.last;
      expect(
        last.content,
        startsWith(
          '⚠️ **Fermo:** ha detto «fatto» ma la verifica non passa '
          '(1 errore, il primo in `lib/a.dart:1`).',
        ),
      );
      expect(last.content, contains('**Continua**'));
      expect(last.content, isNot(contains('WITHOUT')));
      expect(planStepSucceeded(last.content), isFalse);
      expect(controller.canResume(last.id), isTrue);
    });

    test('replies cut at the length limit: a pause, not the answer', () async {
      final controller = buildController(
        AgenticRunner(
          chat: (_, {signal}) async =>
              const AgentChatReply('penso, penso', truncated: true),
          executor: AgentToolExecutor(
            workspaceRoot: workspace.path,
            runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
          ),
        ),
      );

      await controller.sendAgentTask('fai una cosa lunga');

      final last = controller.state.messages.last;
      expect(
        last.content,
        startsWith(
          '⚠️ **Fermo:** la risposta si è interrotta al limite di lunghezza.',
        ),
      );
      expect(planStepSucceeded(last.content), isFalse);
      expect(controller.canResume(last.id), isTrue);
    });
  });
}
