import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_response_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_guardrails_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_orchestrator_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_history_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_send_harness.dart';

/// When the chat is rebuilt while a task works, the old controller closes
/// the run in the history file («⏹ la chat è stata chiusa…») while the new
/// one is reading that same file. The new one read first, then its first
/// save overwrote the request and the closing line: the task vanished from
/// the chat it had been running in. And saves did not wait for each other,
/// so two in flight could land in either order.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  bool closedLine(AiMessage m) => m.content.contains('chiusa mentre lavorava');

  test('a chat rebuilt mid-task shows the request and the closing line, and '
      'its next save keeps them', () async {
    final h = ChatHarness.create(realFiles: true);
    addTearDown(h.dispose);
    h.agent.hold = Completer<void>();
    await h.ready();

    final before = h.chat;
    final running = before.sendAgentTask('correggi gli errori di build');
    await h.until(() => h.agent.calls.isNotEmpty);

    // A rebuild the scope gate does not see: the store is made again.
    h.container.invalidate(chatHistoryStoreProvider);
    final after = h.chat;
    expect(identical(before, after), isFalse);
    await running;
    await h.until(() => after.state.messages.any(closedLine));

    expect(after.state.messages.any(closedLine), isTrue);
    expect(
      after.state.messages.any(
        (m) => m.role == 'user' && m.content == 'correggi gli errori di build',
      ),
      isTrue,
    );

    h.agent.hold = null; // the next task runs straight through
    await after.sendAgentTask('x');
    await h.until(() => h.saved.contains('"content":"x"'));
    final saved = await JsonFileChatHistoryStore(
      () async => h.historyFile,
    ).load();
    expect(saved.any(closedLine), isTrue);
    expect(
      saved.any((m) => m.content == 'correggi gli errori di build'),
      isTrue,
    );
  });

  test('a chat rebuilt while the task is inside a tool step that «Ferma» '
      'does not interrupt (a build, a verify) still gets the request and '
      'the closing line once they land, and keeps them', () async {
    final dir = Directory.systemTemp.createTempSync('race_tool_step');
    addTearDown(() => dir.deleteSync(recursive: true));
    final workspace = Directory('${dir.path}/ws')..createSync();
    final file = File('${dir.path}/history.json');
    // The build: it ends when it ends, whatever the run's signal says.
    final build = Completer<void>();
    var building = false;
    var calls = 0;
    AiChatController open({AgenticRunner? runner}) => AiChatController(
      FakeChatLlm(),
      AiOrchestratorService(
        registry: AgentRegistry(),
        guardrails: AiGuardrailsService(),
      ),
      AgentResponseParser(),
      historyStore: JsonFileChatHistoryStore(
        () async => file,
        // The reserved turn runs out long before the build ends.
        reserveTimeout: const Duration(milliseconds: 100),
      ),
      checkpointRoot: () => Directory('${dir.path}/cp'),
      agentRunner: runner,
    );
    final before = open(
      runner: AgenticRunner(
        chat: (_, {signal}) async => AgentChatReply(
          calls++ == 0
              ? 'Compilo.\n```tool\n{"tool":"run","command":'
                    '"flutter build linux"}\n```'
              : kDoneReply,
        ),
        executor: AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (cmd) async {
            building = true;
            await build.future;
            return ProcessRunResult.ok('built');
          },
        ),
      ),
    );
    await before.restored;
    final running = before.sendAgentTask('correggi gli errori di build');
    while (!building) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }

    before.dispose(); // the chat is rebuilt mid-build
    final after = open();
    addTearDown(after.dispose);
    await after.restored;
    await after.sendComposed('ciao'); // the user goes on meanwhile
    build.complete();
    await running;
    // The closing line lands in the state at once; «Continua» comes a
    // moment later, once the run's record has been read back from disk,
    // as after a restart. The panel waits for that second update, and so
    // does the test: checking right after the line was a race the disk
    // read lost about half the time under load.
    bool settled() {
      final closing = after.state.messages.where(closedLine);
      return closing.isNotEmpty && after.canResume(closing.last.id);
    }

    for (var i = 0; i < 500 && !settled(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }

    final closing = after.state.messages.where(closedLine);
    expect(closing, hasLength(1), reason: 'the closing line never arrived');
    expect(
      after.state.messages.map((m) => m.content),
      containsAll(['correggi gli errori di build', 'ciao']),
    );
    expect(after.canResume(closing.single.id), isTrue);

    await after.sendComposed('e adesso?');
    final saved = await JsonFileChatHistoryStore(() async => file).load();
    expect(saved.any(closedLine), isTrue);
    expect(
      saved.map((m) => m.content),
      contains('correggi gli errori di build'),
    );
  });

  test(
    'saves land in the order they were asked, whatever their size',
    () async {
      final dir = Directory.systemTemp.createTempSync('history_order');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = JsonFileChatHistoryStore(
        () async => File('${dir.path}/h.json'),
      );
      AiMessage m(int i, int size) => AiMessage(
        id: '$i',
        role: 'user',
        content: 'x' * size,
        timestamp: DateTime(2026, 10, 12),
      );
      // A big list first, then a small one: unqueued, the small write
      // finished first and the big, older one overwrote it.
      final big = [for (var i = 0; i < 300; i++) m(i, 20000)];
      final small = [m(0, 1), m(1, 1)];
      unawaited(store.save(big));
      await store.save(small);
      final loaded = await store.load();
      expect(loaded.map((x) => x.id), ['0', '1']);
    },
  );
}
