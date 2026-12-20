import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_mode.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_send_harness.dart';

/// 19:12:03 on rete7: «⏹ Compito fermato: la chat è stata chiusa mentre
/// lavorava», 21 s into a build-log task. The chat controller watched the
/// LLM client, the runner and the mode: a change in Settings → AI built a
/// new client, which rebuilt the chat, whose dispose stopped the task.
/// Settings and mode now apply from the next send; the running task keeps
/// the runner and the client it started with.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('Settings → AI and the mode change while a task runs: the task goes '
      'on, and the next one uses the new runner and client', () async {
    final h = ChatHarness.create(newClientPerSettings: true);
    addTearDown(h.dispose);
    h.agent.hold = Completer<void>();
    await h.ready();

    final before = h.chat;
    final running = before.sendAgentTask('correggi gli errori di build');
    await h.until(() => h.agent.calls.isNotEmpty);
    final firstRunner = h.agent.callRunners.single;

    // What Settings → AI writes…
    final settings = h.container.read(extendedSettingsProvider.notifier);
    settings.state = settings.state.copyWith(
      aiFailoverEnabled: !settings.state.aiFailoverEnabled,
    );
    settings.state = settings.state.copyWith(aiBackendPreset: 'ollama');
    // …and what the project page does before a plan step.
    h.container.read(agentModeProvider.notifier).state = AgentMode.plan;
    h.container.read(agentModeProvider.notifier).state = AgentMode.agent;
    await h.settle();

    expect(identical(h.chat, before), isTrue, reason: 'the chat was rebuilt');
    expect(before.mounted, isTrue);
    expect(h.agent.aborted, isFalse, reason: 'the running task was stopped');

    h.agent.hold!.complete();
    h.agent.hold = null;
    await running;
    expect(
      before.state.messages.any(
        (m) => m.content.contains('chiusa mentre lavorava'),
      ),
      isFalse,
    );
    expect(before.state.messages.last.task?.request, contains('correggi'));

    await before.sendAgentTask('adesso aggiungi un test');
    expect(
      h.agent.callRunners.last,
      isNot(firstRunner),
      reason: 'the next task runs on the runner of the new settings',
    );
    expect(h.agent.callRunners.last, h.agent.built);
  });

  test('a conversation reply after a settings change goes to the new '
      'client', () async {
    final h = ChatHarness.create(
      newClientPerSettings: true,
      mode: AgentMode.chat,
    );
    addTearDown(h.dispose);
    await h.ready();
    final settings = h.container.read(extendedSettingsProvider.notifier);
    settings.state = settings.state.copyWith(aiBackendPreset: 'ollama');

    await h.chat.sendComposed('ciao');

    final now = h.container.read(ollamaServiceProvider) as FakeChatLlm;
    expect(now.chatSystems, hasLength(1));
  });

  test('a plan stopped at the limit and continued in Agent mode starts '
      'over in Agent mode: the plan run believed nothing could be '
      'written', () async {
    final h = ChatHarness.create(mode: AgentMode.plan);
    addTearDown(h.dispose);
    h.agent
      ..maxIterations = 1
      ..script = [kReadReply, kWriteReply];
    await h.ready();
    await h.chat.sendAgentTask('rifai il layout');
    final stopped = h.messages.last;
    expect(h.chat.canResume(stopped.id), isTrue);
    expect(h.agent.calls.single.first.content, contains('PLAN MODE'));

    h.container.read(agentModeProvider.notifier).state = AgentMode.agent;
    await h.chat.resumeAgentRun(stopped.id);

    final resumed = h.agent.calls[1];
    expect(resumed.first.content, isNot(contains('PLAN MODE')));
    expect(resumed.last.content, 'rifai il layout');
    // It writes for real now: what it wrote can be undone, like any
    // Agent run. The plan run had no undo record to hand over.
    final probe = File('${h.project}/lib/probe.dart');
    expect(probe.existsSync(), isTrue);
    final report = h.messages.last;
    expect(h.chat.canUndo(report.id), isTrue);
    await h.chat.undoAgentChanges(report.id);
    expect(probe.existsSync(), isFalse);
  });
}
