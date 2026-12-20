import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_schemas.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ask_tool.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart'
    show isChangingTool;
import 'package:brainiac_plus/features/ai_assistant/services/tool_call_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ask: schema, nome e capacità vanno insieme', () {
    test('the schema, the enum and the name agree', () {
      expect(AgentToolSchemas.names, contains('ask'));
      expect(AgentToolCall.typeFromName('ask'), ToolType.ask);
      expect(AgentToolCall.nameOf(ToolType.ask), 'ask');
    });

    test('asking is bookkeeping and changes nothing', () {
      expect(capabilityOf(ToolType.ask), CapabilityClass.bookkeeping);
      expect(isChangingTool(ToolType.ask), isFalse);
    });

    test('the description forbids secrets', () {
      final ask = AgentToolSchemas.all.firstWhere(
        (t) => (t['function'] as Map)['name'] == 'ask',
      );
      final description = (ask['function'] as Map)['description'] as String;
      expect(description, contains('Mai password, chiavi o token'));
    });
  });

  group('parseAskQuestions', () {
    test('shorthand: one question with plain-string options', () {
      final parsed = parseAskQuestions(
        '{"question":"Colore?","options":["Blu","Rosso"]}',
      );
      expect(parsed.error, isNull);
      final q = parsed.questions.single;
      expect(q.header, 'Domanda');
      expect(q.question, 'Colore?');
      expect(q.options.map((o) => o.label), ['Blu', 'Rosso']);
      expect(q.allowText, isTrue);
    });

    test('full form with descriptions and multiSelect', () {
      final parsed = parseAskQuestions(
        jsonEncode({
          'questions': [
            {
              'header': 'Sezioni',
              'question': 'Quali pagine?',
              'multiSelect': true,
              'options': [
                {'label': 'Home', 'description': 'La vetrina'},
                {'label': 'Galleria'},
                'Contatti',
              ],
            },
          ],
        }),
      );
      expect(parsed.error, isNull);
      final q = parsed.questions.single;
      expect(q.multiSelect, isTrue);
      expect(q.options.map((o) => o.label), ['Home', 'Galleria', 'Contatti']);
      expect(q.options.first.description, 'La vetrina');
    });

    test('five questions are refused naming the limit', () {
      final five = [
        for (var i = 0; i < 5; i++)
          {
            'question': 'Q$i?',
            'options': ['a', 'b'],
          },
      ];
      final parsed = parseAskQuestions(jsonEncode({'questions': five}));
      expect(parsed.questions, isEmpty);
      expect(parsed.error, contains('1-4'));
    });

    test('one option is refused naming the limit', () {
      final parsed = parseAskQuestions(
        '{"question":"Colore?","options":["Blu"]}',
      );
      expect(parsed.questions, isEmpty);
      expect(parsed.error, contains('2-4'));
    });

    test('a long header is cut to 12 characters', () {
      final parsed = parseAskQuestions(
        jsonEncode({
          'questions': [
            {
              'header': 'Un titolo davvero lungo',
              'question': 'Colore?',
              'options': ['Blu', 'Rosso'],
            },
          ],
        }),
      );
      expect(parsed.questions.single.header.length, 12);
    });

    test('invalid JSON is an error, not a throw', () {
      final parsed = parseAskQuestions('{nope');
      expect(parsed.questions, isEmpty);
      expect(parsed.error, isNotNull);
    });

    test('questions sent as a JSON string are read too', () {
      final parsed = parseAskQuestions(
        jsonEncode({
          'questions': jsonEncode([
            {
              'question': 'Colore?',
              'options': ['Blu', 'Rosso'],
            },
          ]),
        }),
      );
      expect(parsed.error, isNull);
      expect(parsed.questions.single.question, 'Colore?');
    });
  });

  group('parser', () {
    test('a native call carries the questions in askJson', () {
      final calls = ToolCallParser().parseNative([
        NativeToolCall(
          id: 'c1',
          name: 'ask',
          arguments: jsonEncode({
            'questions': [
              {
                'question': 'Colore?',
                'options': ['Blu', 'Rosso'],
              },
            ],
          }),
        ),
      ]);
      expect(calls.single.tool, ToolType.ask);
      expect(
        parseAskQuestions(calls.single.askJson!).questions.single.question,
        'Colore?',
      );
    });

    test('a fenced block with the shorthand carries it too', () {
      final calls = ToolCallParser().parse(
        '```tool\n{"tool":"ask","question":"Colore?","options":["Blu","Rosso"]}\n```',
      );
      expect(calls.single.tool, ToolType.ask);
      expect(parseAskQuestions(calls.single.askJson!).error, isNull);
    });

    test('Qwen\'s XML parameters: options and multiSelect arrive as text', () {
      const text =
          '```tool\n'
          '{"tool":"ask>\n'
          '<parameter=question>\n'
          'Colore?\n'
          '</parameter>\n'
          '<parameter=options>\n'
          '["Blu","Rosso"]\n'
          '</parameter>\n'
          '</function>\n'
          '</tool_call>';
      final call = ToolCallParser().parse(text).single;
      expect(call.tool, ToolType.ask);
      final parsed = parseAskQuestions(call.askJson!);
      expect(parsed.error, isNull);
      expect(parsed.questions.single.options.map((o) => o.label), [
        'Blu',
        'Rosso',
      ]);
    });

    test('multiSelect sent as the string "true" counts', () {
      final parsed = parseAskQuestions(
        '{"question":"Pagine?","options":"[\\"Home\\",\\"Blog\\"]",'
        '"multiSelect":"true"}',
      );
      expect(parsed.error, isNull);
      expect(parsed.questions.single.multiSelect, isTrue);
    });

    test('renderBlock keeps the questions in the transcript', () {
      final call = ToolCallParser()
          .parse(
            '```tool\n{"tool":"ask","question":"Colore?","options":["Blu","Rosso"]}\n```',
          )
          .single;
      final again = ToolCallParser()
          .parse(ToolCallParser.renderBlock(call))
          .single;
      expect(
        parseAskQuestions(again.askJson!).questions.single.question,
        'Colore?',
      );
    });
  });

  group('executor', () {
    final asked = <InteractionRequest>[];
    AgentToolExecutor executor({AskPerson? ask, bool readOnly = false}) =>
        AgentToolExecutor(
          workspaceRoot: '/ws',
          readOnly: readOnly,
          runCommand: (_) async => const ProcessRunResult.ok(''),
          askPerson: ask,
        );
    const call = AgentToolCall(
      tool: ToolType.ask,
      askJson: '{"question":"Colore?","options":["Blu","Rosso"]}',
    );
    setUp(asked.clear);

    test('the answer reaches the model as "question" → "label"', () async {
      final result = await executor(
        ask: (r) async {
          asked.add(r);
          return const InteractionAnswer(
            choices: {
              'Colore?': ['Blu'],
            },
          );
        },
      ).execute(call);
      expect(result.ok, isTrue);
      expect(result.output, '"Colore?" → "Blu"');
      expect(asked.single.kind, InteractionKind.question);
      expect(asked.single.title, 'Colore?');
      expect(asked.single.questions.single.options, hasLength(2));
    });

    test('no one to ask: decide and say so', () async {
      final result = await executor().execute(call);
      expect(result.ok, isTrue);
      expect(result.output, kAskUnattendedOutput);
      expect(
        kAskUnattendedOutput,
        "Nessuno a cui chiedere: decidi tu e scrivi l'ipotesi all'inizio del "
        'riepilogo.',
      );
    });

    test('no answer (run stopped) is not ok', () async {
      final result = await executor(ask: (_) async => null).execute(call);
      expect(result.ok, isFalse);
      expect(result.output, kAskStoppedOutput);
      expect(kAskStoppedOutput, 'Run fermata mentre aspettava una risposta.');
    });

    test('plan mode still asks: asking changes nothing', () async {
      await executor(
        readOnly: true,
        ask: (r) async {
          asked.add(r);
          return const InteractionAnswer(skipped: true);
        },
      ).execute(call);
      expect(asked, hasLength(1));
    });

    test('a malformed ask is an error the model can fix', () async {
      final result = await executor(ask: (r) async => const InteractionAnswer())
          .execute(
            const AgentToolCall(
              tool: ToolType.ask,
              askJson: '{"question":"x?","options":["a"]}',
            ),
          );
      expect(result.ok, isFalse);
      expect(result.output, contains('2-4'));
    });

    test('two asks get different ids', () async {
      final e = executor(
        ask: (r) async {
          asked.add(r);
          return const InteractionAnswer(skipped: true);
        },
      );
      await e.execute(call);
      await e.execute(call);
      expect(asked[0].id, isNot(asked[1].id));
    });
  });
  // Live check 2026-11-06: with the tool offered but no word on when to use
  // it, Qwen built the photographer's site without a single question.
  group('the prompt says when to ask, only to a run someone answers', () {
    Future<String> systemPrompt({
      AskPerson? askPerson,
      String? projectContext,
      bool planMode = false,
    }) async {
      String? system;
      final runner = AgenticRunner(
        chat: (turns, {signal}) async {
          system = turns.first.content;
          return const AgentChatReply('ok');
        },
        executor: AgentToolExecutor(
          workspaceRoot: Directory.systemTemp.path,
          runCommand: (_) async => ProcessRunResult.ok(''),
          askPerson: askPerson,
        ),
        projectContext: projectContext,
        planMode: planMode,
      );
      await runner.run('task');
      return system!;
    }

    Future<InteractionAnswer?> nobody(InteractionRequest _) async => null;

    test('a chat run, sandbox or project, gets the rule', () async {
      for (final context in [null, 'Project: rete7\n']) {
        final prompt = await systemPrompt(
          askPerson: nobody,
          projectContext: context,
        );
        expect(prompt, contains(AgenticRunner.askRule), reason: '$context');
      }
    });

    test('so does a plan-mode chat run', () async {
      final prompt = await systemPrompt(askPerson: nobody, planMode: true);
      expect(prompt, contains(AgenticRunner.askRule));
    });

    test('a run nobody answers is not told to ask', () async {
      final prompt = await systemPrompt(projectContext: 'Project: rete7\n');
      expect(prompt, isNot(contains('`ask`')));
    });

    test('the rule asks before writing, once, and never for secrets', () {
      expect(AgenticRunner.askRule, contains('BEFORE you write'));
      expect(AgenticRunner.askRule, contains('ONCE'));
      expect(AgenticRunner.askRule, contains('passwords'));
      expect(AgenticRunner.askRule, contains('{"tool": "ask"'));
    });

    test('a request with ways far apart asks which way first', () {
      const rule = AgenticRunner.askRule;
      expect(rule, contains('DIFFERENT WAYS'));
      // Il caso della ninna nanna e i suoi simili: musica, video, immagini,
      // storie, ognuno con le sue strade.
      for (final example in [
        'ninna nanna',
        'video per il compleanno',
        'a free photo, an AI image',
        'storia della buonanotte',
      ]) {
        expect(rule, contains(example));
      }
      expect(rule, contains('Offer only ways you can really carry out'));
      expect(rule, contains('already names the way'));
      // Un'app creativa che serve ma non è collegata: si propone, la
      // collega solo il sì della persona.
      expect(rule, contains('NOT linked to this project'));
      expect(rule, contains('apps link` only after the person says yes'));
    });

    test('everything the person reads is in their language', () async {
      final prompt = await systemPrompt(projectContext: 'Project: x\n');
      expect(prompt, contains('in the language the person wrote in'));
      expect(prompt, contains('Never send an empty reply'));
    });
  });
}
