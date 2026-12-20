import 'dart:io';

import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart'
    show buildOllamaChat;
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/craft_apps/craft_tool_scope.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _schema(String name) => {
  'type': 'function',
  'function': {'name': name, 'description': '', 'parameters': {}},
};

final _schemas = [
  _schema('mcp__photocraft__open_image'),
  _schema('mcp__gridcraft__open_workbook'),
  _schema('mcp__myserver__echo'),
  _schema('mcp_script'),
];

Set<String> _names(List<Map<String, dynamic>> schemas) => {
  for (final s in schemas) (s['function'] as Map)['name'] as String,
};

class _Model extends OllamaService {
  final offered = <List<Map<String, dynamic>>?>[];

  @override
  Future<String> chatCollected(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    List<Map<String, dynamic>>? tools,
  }) async {
    offered.add(tools);
    return 'ok';
  }
}

void main() {
  group('CraftToolScope', () {
    test('linked apps and every other server pass; unlinked Craft apps '
        'do not', () {
      final scope = CraftToolScope(linked: () => {'photocraft'});
      expect(_names(scope.filter(_schemas)), {
        'mcp__photocraft__open_image',
        'mcp__myserver__echo',
        'mcp_script',
      });
    });

    test('load brings an app in for the run, reset takes it out', () {
      final scope = CraftToolScope(linked: () => {'photocraft'});
      scope.load('gridcraft');
      expect(scope.loaded, {'gridcraft'});
      expect(
        _names(scope.filter(_schemas)),
        contains('mcp__gridcraft__open_workbook'),
      );
      scope.reset();
      expect(
        _names(scope.filter(_schemas)),
        isNot(contains('mcp__gridcraft__open_workbook')),
      );
    });

    test('no linked app: no Craft schema at all', () {
      final scope = CraftToolScope(linked: () => const {});
      expect(_names(scope.filter(_schemas)), {
        'mcp__myserver__echo',
        'mcp_script',
      });
      expect(scope.includesServer('photocraft'), isFalse);
      expect(scope.includesServer('myserver'), isTrue);
    });
  });

  test(
    'the chat filters at every call: a load between two calls shows',
    () async {
      final model = _Model();
      final scope = CraftToolScope(linked: () => {'photocraft'});
      final chat = buildOllamaChat(
        model,
        params: () => ModelParams.serverDefaults,
        extraTools: _schemas,
        toolFilter: scope.filter,
        tools: const [],
      );
      await chat(const [AgentTurn('user', 'a')]);
      scope.load('gridcraft');
      await chat(const [AgentTurn('user', 'b')]);
      expect(
        _names(model.offered[0]!),
        isNot(contains('mcp__gridcraft__open_workbook')),
      );
      expect(
        _names(model.offered[1]!),
        contains('mcp__gridcraft__open_workbook'),
      );
    },
  );

  test('each new run starts with onRunStart, a resume does not', () async {
    var starts = 0;
    final runner = AgenticRunner(
      chat: (turns, {signal}) async => const AgentChatReply('fatto'),
      executor: AgentToolExecutor(
        workspaceRoot: Directory.systemTemp.path,
        runCommand: (_) async => ProcessRunResult.ok(''),
      ),
      onRunStart: () => starts++,
    );
    await runner.run('uno');
    await runner.run('due');
    expect(starts, 2);
  });
}
