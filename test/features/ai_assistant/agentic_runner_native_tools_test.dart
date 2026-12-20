import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/tool_call_parser.dart';
import 'package:flutter_test/flutter_test.dart';

/// Scripted transport: each entry is one reply the runner will receive.
AgentChat _scripted(List<AgentChatReply> replies) {
  var i = 0;
  return (conversation, {signal}) async =>
      i < replies.length ? replies[i++] : const AgentChatReply('stuck');
}

void main() {
  late Directory workspace;

  setUp(() => workspace = Directory.systemTemp.createTempSync('nativetools'));
  tearDown(() => workspace.deleteSync(recursive: true));

  AgenticRunner runner(AgentChat chat) => AgenticRunner(
    chat: chat,
    executor: AgentToolExecutor(
      workspaceRoot: workspace.path,
      runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
    ),
  );

  Future<AgentRunResult> run(AgenticRunner r) => r.run(
    'do the thing',
    onStep: (_) {},
    shouldContinue: () => true,
    signal: CancellationSignal(),
  );

  test('native tool calls are executed even with NO reply text', () async {
    // The end-to-end shape of the whole feature: the model answers with a
    // tool call and nothing else, and the run still does real work.
    final result = await run(
      runner(
        _scripted(const [
          AgentChatReply(
            '',
            toolCalls: [
              AgentToolCall(
                tool: ToolType.writeFile,
                path: 'out.txt',
                content: 'written natively',
              ),
            ],
          ),
          AgentChatReply(
            '',
            toolCalls: [
              AgentToolCall(tool: ToolType.done, summary: 'file written'),
            ],
          ),
        ]),
      ),
    );

    expect(result.completed, isTrue);
    expect(result.summary, 'file written');
    expect(
      File('${workspace.path}/out.txt').readAsStringSync(),
      'written natively',
    );
  });

  test('native calls win over a fenced block in the same reply', () async {
    // If a model both narrates a ```tool block AND emits a native call, the
    // native one is authoritative — the server constrained it.
    final result = await run(
      runner(
        _scripted(const [
          AgentChatReply(
            '```tool\n{"tool":"write_file","path":"fenced.txt",'
            '"content":"from the fence"}\n```',
            toolCalls: [
              AgentToolCall(
                tool: ToolType.writeFile,
                path: 'native.txt',
                content: 'from the native call',
              ),
            ],
          ),
          AgentChatReply(
            '',
            toolCalls: [AgentToolCall(tool: ToolType.done, summary: 'done')],
          ),
        ]),
      ),
    );

    expect(result.completed, isTrue);
    expect(File('${workspace.path}/native.txt').existsSync(), isTrue);
    expect(
      File('${workspace.path}/fenced.txt').existsSync(),
      isFalse,
      reason: 'the fenced block must be ignored when a native call is present',
    );
  });

  test('with no native calls the fenced-block path still works', () async {
    // The fallback for models and backends without native tool calling —
    // unchanged behavior, and the reason the old parser stays.
    final result = await run(
      runner(
        _scripted(const [
          AgentChatReply(
            'sure\n```tool\n{"tool":"write_file","path":"legacy.txt",'
            '"content":"still works"}\n```',
          ),
          AgentChatReply('```tool\n{"tool":"done","summary":"legacy ok"}\n```'),
        ]),
      ),
    );

    expect(result.completed, isTrue);
    expect(result.summary, 'legacy ok');
    expect(
      File('${workspace.path}/legacy.txt').readAsStringSync(),
      'still works',
    );
  });

  group('the conversation keeps the native calls the model made', () {
    /// Runs [first] then done; returns the conversation of the second call.
    Future<List<AgentTurn>> secondCall(AgentChatReply first) async {
      final seen = <List<AgentTurn>>[];
      var i = 0;
      await run(
        runner((conv, {signal}) async {
          seen.add(List.of(conv));
          return i++ == 0
              ? first
              : const AgentChatReply(
                  '',
                  toolCalls: [AgentToolCall(tool: ToolType.done)],
                );
        }),
      );
      return seen[1];
    }

    AgentTurn assistantTurn(List<AgentTurn> conv) =>
        conv.lastWhere((t) => t.role == 'assistant');

    test('a tool-only write_file stays visible: path and content', () async {
      // Run 2 su rete7: game_screen scritto un passo dopo water_grid, contro
      // un'API che non esisteva — il turno dell'assistente era vuoto, il
      // codice appena scritto sparito dalla sua vista.
      final conv = await secondCall(
        const AgentChatReply(
          '',
          toolCalls: [
            AgentToolCall(
              tool: ToolType.writeFile,
              path: 'lib/game/water_grid.dart',
              content: 'class WaterGrid {\n  bool isWall(int i) => false;\n}',
            ),
          ],
        ),
      );
      final turn = assistantTurn(conv).content;
      expect(turn, contains('lib/game/water_grid.dart'));
      expect(turn, contains('bool isWall(int i) => false;'));
    });

    test('a native run keeps its command', () async {
      final conv = await secondCall(
        const AgentChatReply(
          'Controllo i test.',
          toolCalls: [
            AgentToolCall(tool: ToolType.run, command: 'flutter test --no-pub'),
          ],
        ),
      );
      final turn = assistantTurn(conv).content;
      expect(turn, contains('Controllo i test.'));
      expect(turn, contains('flutter test --no-pub'));
    });

    test('a fenced block the native call overrode is not kept', () async {
      // Non eseguito: tenerlo farebbe credere al modello di averlo fatto.
      final conv = await secondCall(
        const AgentChatReply(
          'ecco\n```tool\n{"tool":"write_file","path":"fenced.txt",'
          '"content":"x"}\n```',
          toolCalls: [
            AgentToolCall(
              tool: ToolType.writeFile,
              path: 'native.txt',
              content: 'y',
            ),
          ],
        ),
      );
      final turn = assistantTurn(conv).content;
      expect(turn, contains('native.txt'));
      expect(turn, isNot(contains('fenced.txt')));
    });

    test('the fenced path keeps the reply exactly as it was', () async {
      const reply =
          'sure\n```tool\n{"tool":"write_file","path":"legacy.txt",'
          '"content":"still works"}\n```';
      final conv = await secondCall(const AgentChatReply(reply));
      expect(assistantTurn(conv).content, reply);
    });
  });

  group('renderBlock round-trips through the fenced parser', () {
    final parser = ToolCallParser();
    final calls = <AgentToolCall>[
      const AgentToolCall(
        tool: ToolType.writeFile,
        path: 'lib/a.dart',
        content: 'void main() {\n  print("hi \\\\ there");\n}\n```\n',
      ),
      const AgentToolCall(
        tool: ToolType.editFile,
        path: 'lib/a.dart',
        oldText: 'isWall(r, c)',
        newText: 'isWall(r * cols + c)',
      ),
      const AgentToolCall(tool: ToolType.readFile, path: 'lib/levels.dart'),
      const AgentToolCall(tool: ToolType.run, command: "sed -n '1,5p' f.txt"),
      const AgentToolCall(tool: ToolType.verify, path: 'rete7'),
    ];
    for (final c in calls) {
      test(c.tool.name, () {
        final back = parser.parse(ToolCallParser.renderBlock(c)).single;
        expect(back.tool, c.tool);
        expect(back.path, c.path);
        expect(back.content, c.content);
        expect(back.oldText, c.oldText);
        expect(back.newText, c.newText);
        expect(back.command, c.command);
      });
    }

    test('every named tool renders the name the parser knows', () {
      for (final t in ToolType.values) {
        if (t == ToolType.mcp || t == ToolType.unknown) continue;
        final back = parser.parse(
          ToolCallParser.renderBlock(AgentToolCall(tool: t)),
        );
        expect(back.single.tool, t);
      }
    });
  });
}
