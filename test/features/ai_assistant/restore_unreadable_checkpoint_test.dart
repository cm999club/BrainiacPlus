import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_mode.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_task_record.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_response_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_guardrails_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_orchestrator_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_history_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/file_checkpoint.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_send_harness.dart';

/// Reopening a chat reads back the undo records its tasks left on disk.
/// One manifest cut inside a multi-byte character (the app killed while
/// the agent captured `città/…`) threw out of the restore before the chat
/// started saving: from then on nothing typed in that chat reached the
/// file, every time it was opened.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late JsonFileChatHistoryStore store;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('unreadable_cp');
    store = JsonFileChatHistoryStore(
      () async => File('${dir.path}/history.json'),
    );
    await store.save([
      AiMessage(
        id: 'u1',
        role: 'user',
        content: 'fai x',
        timestamp: DateTime(2026, 10, 12),
      ),
      AiMessage(
        id: 'r1',
        role: 'assistant',
        content: '✅ **Fatto:** modificato città/a.dart',
        timestamp: DateTime(2026, 10, 12),
        agentId: 'coordinator',
        intent: 'action',
        task: const AgentTaskRecord(
          request: 'fai x',
          digest: 'Wrote: città/a.dart',
          checkpointId: 'cp1',
        ),
      ),
    ]);
    final cp = Directory('${dir.path}/cp/cp1')..createSync(recursive: true);
    // `{"id":"cp1","files":[{"path":"/home/u/città` cut inside the «à».
    File('${cp.path}/manifest.json').writeAsBytesSync([
      ...'{"id":"cp1","files":[{"path":"/home/u/citt'.codeUnits,
      0xC3,
    ]);
  });

  tearDown(() => dir.deleteSync(recursive: true));

  test('a manifest that is not UTF-8 reads as no undo record', () async {
    expect(await FileCheckpoint.load(Directory('${dir.path}/cp/cp1')), isNull);
  });

  test('the chat restores, and what is said next is saved', () async {
    final chat = AiChatController(
      FakeChatLlm(),
      AiOrchestratorService(
        registry: AgentRegistry(),
        guardrails: AiGuardrailsService(),
      ),
      AgentResponseParser(),
      historyStore: store,
      checkpointRoot: () => Directory('${dir.path}/cp'),
      agentMode: () => AgentMode.chat,
    );
    addTearDown(chat.dispose);

    await chat.restored;
    expect(chat.state.messages.map((m) => m.id), containsAll(['u1', 'r1']));
    expect(chat.canUndo('r1'), isFalse);

    await chat.sendComposed('ciao');
    final onDisk = await store.load();
    expect(
      onDisk.map((m) => m.content),
      containsAll(['fai x', 'ciao', 'Per applicare serve la macchina.']),
    );
  });
}
