import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_turn.dart'
    show groupChat;
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/composition_dispatch.dart';
import 'package:brainiac_plus/features/ai_assistant/services/run_inbox.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_send_harness.dart';

const _done = '```tool\n{"tool":"done","summary":"ok"}\n```';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('il giro dell\'agente', () {
    late Directory workspace;
    setUp(() => workspace = Directory.systemTemp.createTempSync('inbox'));
    tearDown(() => workspace.deleteSync(recursive: true));

    Future<(AgentRunResult, List<List<AgentTurn>>)> run(
      List<String> replies,
      RunInbox inbox, {
      required int arrivesAt,
    }) async {
      final seen = <List<AgentTurn>>[];
      final runner = AgenticRunner(
        chat: (turns, {signal}) async {
          seen.add(List.of(turns));
          if (seen.length == arrivesAt) {
            inbox.add((id: 'm1', text: 'anzi, due pezzi', phone: null));
          }
          return AgentChatReply(
            seen.length <= replies.length ? replies[seen.length - 1] : _done,
          );
        },
        executor: AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (c) async => ProcessRunResult.ok('ok'),
        ),
      );
      return (await runner.run('ordina un pezzo', inbox: inbox), seen);
    }

    test('un messaggio arrivato a metà si legge al passo dopo, una volta, '
        'senza due turni utente di fila', () async {
      final inbox = RunInbox();
      final (result, seen) = await run(
        ['```tool\n{"tool":"list_dir","path":"."}\n```', _done],
        inbox,
        arrivesAt: 1,
      );
      expect(result.completed, isTrue);
      expect(seen, hasLength(2));
      expect(seen[1].last.content, contains('anzi, due pezzi'));
      for (final turns in seen) {
        for (var i = 1; i < turns.length; i++) {
          expect(turns[i].role, isNot(turns[i - 1].role));
        }
      }
      expect(inbox.isEmpty, isTrue);
    });

    test('non chiude con «done» senza averlo letto', () async {
      final (result, seen) = await run(
        [_done, _done],
        RunInbox(),
        arrivesAt: 1,
      );
      expect(result.completed, isTrue);
      expect(seen, hasLength(2));
      expect(seen[1].last.content, contains('anzi, due pezzi'));
    });

    test('non chiude in prosa senza averlo letto', () async {
      final (result, seen) = await run(
        ['Ho finito, un pezzo.', 'Ho finito, due pezzi.'],
        RunInbox(),
        arrivesAt: 1,
      );
      expect(result.completed, isTrue);
      expect(seen, hasLength(2));
      expect(seen[1].last.role, 'user');
      expect(seen[1].last.content, contains('anzi, due pezzi'));
    });
  });

  group('la chat', () {
    test('quello che scrivi mentre lavora va al compito, non è rifiutato e '
        'non apre un altro turno', () async {
      final h = ChatHarness.create();
      addTearDown(h.dispose);
      h.agent.script = [kReadReply, kDoneReply];
      h.agent.hold = Completer<void>();
      await h.ready();
      final first = h.chat.sendComposed('controlla il mio ordine');
      await h.until(() => h.agent.calls.isNotEmpty);
      // Aspetta la sonda del motore: al primo giro non ha ancora risposto.
      await h.until(() => h.container.read(composerGateProvider).canSend);

      await h.chat.sendComposed('guarda anche la spedizione');
      h.agent.hold!.complete();
      await first;
      await h.settle();

      expect(h.agent.calls, hasLength(2), reason: 'un compito solo');
      expect(
        h.agent.calls[1].last.content,
        contains('guarda anche la spedizione'),
      );
      final added = h.messages.where((m) => m.isMidRun).single;
      expect(added.content, 'guarda anche la spedizione');
      expect(
        h.messages.lastWhere((m) => m.task != null).task!.request,
        'controlla il mio ordine',
      );
      expect(
        h.messages.any((m) => m.content.contains('già un compito')),
        false,
      );
    });

    test('fermata prima di leggerlo: lo dice, e non riparte da sola', () async {
      final h = ChatHarness.create();
      addTearDown(h.dispose);
      h.agent.hold = Completer<void>();
      await h.ready();
      final first = h.chat.sendComposed('controlla il mio ordine');
      await h.until(() => h.agent.calls.isNotEmpty);
      await h.chat.sendComposed('guarda anche la spedizione');
      h.chat.stopAgentTask();
      await h.settle();
      if (!h.agent.hold!.isCompleted) h.agent.hold!.complete();
      await first;
      await h.until(() => h.messages.last.content.contains('prima di leggere'));
      expect(h.agent.calls, hasLength(1));
    });
  });

  test('un messaggio aggiunto non fa sembrare fermo quello che sta sopra', () {
    final step = AiMessage(
      id: 's',
      role: 'assistant',
      content: 'x',
      timestamp: DateTime(2026),
    );
    final added = userMessage('altro', midRun: true);
    expect(added.opensTurn, isFalse);
    expect(AiMessage.fromJson(added.toJson()).isMidRun, isTrue);
    expect(groupChat([step, added]), hasLength(2));
  });
}
