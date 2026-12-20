/// Ask cards, live check (plan 2026-11-05-chat-ask-cards, Task 9 Step 2):
/// the chat's real Agent runner on Qwen (llamacpp preset), given an
/// ambiguous request, must put a question to the person through the same
/// broker the chat cards read, take the answer, and carry on with it.
///
/// Headless: no window of the app. What runs is the chat's own wiring
/// ([buildAgenticRunner] with `attended: true` and [askPersonVia] on an
/// [InteractionBroker] that counts one viewer, as a visible chat panel
/// does); the card itself is covered by the widget tests. The answer is
/// given the way a click on the first option gives it.
///
/// Skipped unless `ASK_LIVE=1`, so the normal suite ignores it:
///
///   ASK_LIVE=1 flutter test test/live/ask_live_check_test.dart
///
/// Needs Qwen up (`~/ai/scripts/qwenctl start`) and the GPU free.
@Tags(['live'])
library;

import 'dart:io';

import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart'
    show buildAgenticRunner;
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_interactions.dart';
import 'package:brainiac_plus/features/ai_assistant/services/interaction_broker.dart';
import 'package:flutter_test/flutter_test.dart';

const String _request = 'Prepara la struttura di un sito per un fotografo';

void main() {
  final live = Platform.environment['ASK_LIVE'] == '1';

  test(
    'an ambiguous request on Qwen asks through the broker and goes on with '
    'the answer',
    () async {
      final project = Directory.systemTemp.createTempSync('ask_live_');
      addTearDown(() => project.deleteSync(recursive: true));

      final broker = InteractionBroker()..addViewer();
      addTearDown(broker.dispose);
      final records = <InteractionRecord>[];
      String? firstReply;
      var systemHasRule = false;
      final asked = <InteractionRequest>[];

      // The person: answers every question of each card with its first
      // option, like a click on each.
      final sub = broker.changes.listen((pending) {
        for (final r in pending) {
          if (asked.any((a) => a.id == r.id)) continue;
          asked.add(r);
          broker.answer(
            r.id,
            InteractionAnswer(
              choices: {
                for (final q in r.questions)
                  q.question: [q.options.first.label],
              },
            ),
          );
        }
      });
      addTearDown(sub.cancel);

      final runner = buildAgenticRunner(
        use: ModelUse.agentStep,
        ollama: OllamaService(
          baseUrl: LocalAiPresets.llamacppBaseUrl,
          model: LocalAiPresets.llamacppModel,
        ),
        projectPath: project.path,
        planMode: false,
        attended: true,
        // What the model is sent and answers first, for the record.
        wrapChat: (chat) => (turns, {signal}) async {
          final reply = await chat(turns, signal: signal);
          if (firstReply == null) {
            systemHasRule = turns.first.content.contains(AgenticRunner.askRule);
            firstReply = reply.text;
          }
          return reply;
        },
        askPerson: askPersonVia(
          broker,
          sessionKey: () => '${project.path}::live',
          onRecord: records.add,
        ),
      );

      final watch = Stopwatch()..start();
      final result = await runner.run(
        _request,
        onStep: (step) {
          for (final r in step.results) {
            stdout.writeln(
              '[${watch.elapsed.inSeconds}s] ${AgentToolCall.nameOf(r.call.tool)}'
              ' ok=${r.ok}',
            );
          }
        },
      );

      stdout.writeln('--- system prompt has the ask rule: $systemHasRule');
      final first = firstReply ?? '';
      stdout.writeln(
        '--- first reply: ${first.length > 600 ? first.substring(0, 600) : first}',
      );
      stdout.writeln('--- asked ${asked.length}');
      for (final r in asked) {
        for (final q in r.questions) {
          stdout.writeln(
            '  «${q.question}» [${q.header}] '
            '${q.options.map((o) => o.label).join(' | ')}',
          );
        }
      }
      for (final rec in records) {
        stdout.writeln('  record: ${rec.transcriptText}');
      }
      final files = project
          .listSync(recursive: true)
          .whereType<File>()
          .map((f) => f.path.substring(project.path.length + 1))
          .toList();
      stdout.writeln('--- files ${files.length}: ${files.take(20).join(', ')}');
      stdout.writeln(
        '--- completed=${result.completed} steps=${result.steps.length} '
        'modelMs=${result.modelMs} in ${watch.elapsed.inSeconds}s',
      );
      stdout.writeln('--- summary: ${result.summary}');

      expect(asked, isNotEmpty, reason: 'the model never called ask');
      expect(asked, hasLength(1), reason: 'every question was answered');
      expect(records, hasLength(asked.length));
      expect(records.first.answer?.skipped, isFalse);
      expect(records.first.outcome, startsWith('Hai scelto: '));
      final askIndex = result.steps.indexWhere(
        (s) => s.results.any((r) => r.call.tool == ToolType.ask),
      );
      expect(
        askIndex,
        lessThan(result.steps.length - 1),
        reason: 'the run stopped at the question instead of going on',
      );
    },
    skip: live ? false : 'live check — ASK_LIVE=1 flutter test $_path',
    timeout: const Timeout(Duration(minutes: 15)),
  );
}

const String _path = 'test/live/ask_live_check_test.dart';
