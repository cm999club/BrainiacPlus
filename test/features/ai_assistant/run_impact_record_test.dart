import 'dart:io';

import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_response_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_guardrails_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_orchestrator_service.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';

// F4 spec §5.5, commit 22 (D5, UX-18): the report of an agent's run keeps
// where it worked and what it proposed, for the impact strip drawn under
// it; the report's text does not change by a character, and nothing of
// the strip reaches the model, which reads the last messages verbatim.

/// The chat model: every message of every conversation call, kept.
class _HistoryLlm extends OllamaService {
  final sent = <List<ChatMessage>>[];

  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<bool> isAnyBackendAvailable() async => true;

  @override
  Future<String> chat(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    String? modelOverride,
    String? baseUrlOverride,
  }) async {
    sent.add(List.of(messages));
    return 'Ho modificato due file.';
  }
}

const _writeLevels =
    'Scrivo.\n```tool\n{"tool":"write_file","path":"lib/game/levels.dart",'
    '"content":"class Levels {}\\n"}\n```';
const _writeGrid =
    'Scrivo.\n```tool\n{"tool":"write_file","path":"lib/game/water_grid.dart",'
    '"content":"class WaterGrid {}\\n"}\n```';
const _done =
    'Fatto.\n```tool\n{"tool":"done","summary":"Livelli e griglia"}\n```';

void main() {
  late Directory workspace;

  setUp(() => workspace = Directory.systemTemp.createTempSync('impact_rec'));
  tearDown(() => workspace.deleteSync(recursive: true));

  AgenticRunner runner(List<String> replies, {bool plan = false}) {
    var i = 0;
    return AgenticRunner(
      planMode: plan,
      chat: (_, {signal}) async =>
          AgentChatReply(i < replies.length ? replies[i++] : 'stuck'),
      executor: AgentToolExecutor(
        workspaceRoot: workspace.path,
        readOnly: plan,
        runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
      ),
    );
  }

  AiChatController controller(AgenticRunner runner, {OllamaService? llm}) =>
      AiChatController(
        llm ?? _HistoryLlm(),
        AiOrchestratorService(
          registry: AgentRegistry(),
          guardrails: AiGuardrailsService(),
        ),
        AgentResponseParser(),
        agentRunner: runner,
        checkpointRoot: () => Directory.systemTemp.createTempSync('cp'),
      );

  test('an Agent mode report keeps the run folder and the files it wrote, '
      'and its text is the one it always was', () async {
    final chat = controller(runner([_writeLevels, _writeGrid, _done]));

    await chat.sendAgentTask('sistema la griglia e i livelli');

    final report = chat.state.messages.last;
    expect(
      report.content,
      '✅ **Fatto:** modificato lib/game/levels.dart, '
      'lib/game/water_grid.dart\n\nLivelli e griglia (non verificato: il '
      'codice non è in un progetto riconoscibile)',
    );
    final task = report.task!;
    expect(task.root, workspace.path);
    expect(task.changed, ['lib/game/levels.dart', 'lib/game/water_grid.dart']);
    expect(task.proposed, isEmpty);
  });

  // A model's padded path: the executor writes the trimmed one, and the
  // record kept the raw one, so the strip's «.dart» check left it out.
  test('a padded path is kept as the executor wrote it', () async {
    const padded =
        'Scrivo.\n```tool\n{"tool":"write_file","path":"lib/game/levels.dart '
        '\\n","content":"class Levels {}\\n"}\n```';
    final chat = controller(runner([padded, _done]));
    await chat.sendAgentTask('sistema i livelli');
    expect(chat.state.messages.last.task!.changed, ['lib/game/levels.dart']);
    expect(File('${workspace.path}/lib/game/levels.dart').existsSync(), isTrue);
  });

  test('a padded path a plan proposed is kept trimmed', () async {
    const padded =
        'Scrivo.\n```tool\n{"tool":"write_file","path":" lib/game/levels.dart'
        '","content":"class Levels {}\\n"}\n```';
    final plan = controller(runner([padded, _done], plan: true));
    await plan.sendAgentTask('aggiungi i livelli');
    expect(plan.state.messages.last.task!.proposed, ['lib/game/levels.dart']);
  });

  test('a plan report keeps the files it proposed, and its text is the one '
      'it always was', () async {
    final chat = controller(
      runner([_writeLevels, _writeGrid, _done], plan: true),
    );

    await chat.sendAgentTask('aggiungi i livelli');

    final report = chat.state.messages.last;
    expect(
      report.content,
      '📋 **Piano pronto**: modifiche proposte a lib/game/levels.dart, '
      'lib/game/water_grid.dart (non è stato scritto nulla).'
      '\n\nLivelli e griglia',
    );
    final task = report.task!;
    expect(task.root, workspace.path);
    expect(task.planMode, isTrue);
    expect(task.proposed, ['lib/game/levels.dart', 'lib/game/water_grid.dart']);
    expect(task.changed, isEmpty);
    // A plan writes nothing.
    expect(
      File('${workspace.path}/lib/game/levels.dart').existsSync(),
      isFalse,
    );
  });

  test('a run that throws keeps its folder on the error\'s record', () async {
    final failing = AgenticRunner(
      chat: (_, {signal}) async => throw Exception('backend exploded'),
      executor: AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (cmd) async => ProcessRunResult.ok(''),
      ),
    );
    final chat = controller(failing);

    await chat.sendAgentTask('doomed task');

    expect(chat.state.messages.last.task!.root, workspace.path);
  });

  test('what goes to the model never says who depends on a file', () async {
    final llm = _HistoryLlm();
    final chat = controller(
      runner([_writeLevels, _writeGrid, _done]),
      llm: llm,
    );

    await chat.sendAgentTask('sistema la griglia e i livelli');
    await chat.sendMessage('cosa hai cambiato?');

    final history = llm.sent.single;
    // The report is in the history, verbatim…
    expect(
      history.map((m) => m.content),
      contains(startsWith('✅ **Fatto:** modificato lib/game/levels.dart')),
    );
    // …and nothing of the strip drawn under it.
    for (final m in history) {
      expect(m.content, isNot(contains('dipendono')));
      if (m.role != 'system') expect(m.content, isNot(contains('impatto')));
    }
  });
}
