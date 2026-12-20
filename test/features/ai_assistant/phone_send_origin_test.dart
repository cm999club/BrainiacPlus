import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_mode.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/services/automation_origin.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_send_harness.dart';

/// Text that comes from a phone converses unless the device may run the
/// agent: the same rule as the voice, with its own words.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Iterable<AiMessage> phoneNotes(List<AiMessage> messages) => messages.where(
    (m) => m.intent == 'note' && m.content.contains('dal telefono'),
  );

  for (final mode in [AgentMode.agent, AgentMode.plan]) {
    test('${mode.label}: from a phone without permission it is a '
        'conversation, and says so', () async {
      final h = ChatHarness.create(mode: mode);
      addTearDown(h.dispose);
      await h.ready();

      await h.chat.sendComposed(
        'correggi gli errori di build',
        origin: ComposeOrigin.phone,
      );

      expect(h.agent.calls, isEmpty, reason: 'no tool ran');
      expect(h.llm.chatUsers, ['correggi gli errori di build']);
      final note = phoneNotes(h.messages).single;
      expect(note.content, startsWith('Modalità ${mode.label} attiva,'));
      expect(note.content, contains('dal telefono si conversa soltanto'));
      final prompt = h.llm.chatSystems.single;
      expect(prompt, contains('${mode.label} mode is already on'));
      expect(prompt, contains('phone'));
      expect(prompt, isNot(contains('switch to Agent mode')));
    });
  }

  test('the note is said once per conversation, and again after «Svuota la '
      'chat»', () async {
    final h = ChatHarness.create();
    addTearDown(h.dispose);
    await h.ready();
    await h.chat.sendComposed('uno', origin: ComposeOrigin.phone);
    await h.chat.sendComposed('due', origin: ComposeOrigin.phone);
    expect(phoneNotes(h.messages), hasLength(1));

    h.chat.clearChat();
    await h.settle();
    await h.chat.sendComposed('tre', origin: ComposeOrigin.phone);
    expect(phoneNotes(h.messages), hasLength(1));
  });

  test(
    'with permission it goes where the composer goes: the agent runs',
    () async {
      final h = ChatHarness.create();
      addTearDown(h.dispose);
      await h.ready();

      await h.chat.sendComposed(
        'correggi gli errori di build',
        origin: ComposeOrigin.phone,
        allowAgent: true,
      );

      expect(h.agent.calls, isNotEmpty);
      expect(phoneNotes(h.messages), isEmpty);
    },
  );

  // The panel promises it, for the phone given the agent: tasks created from
  // the phone «non partono finché non le accendi da questo computer». One the
  // agent schedules for the phone's request comes from that phone, like the
  // ones the phone creates itself (automations.create): saved paused with its
  // tag, and it waits for the PC to confirm it. A send from the PC right
  // after schedules as it always did.
  group('what the agent schedules for a phone comes from that phone', () {
    late List<Automation> scheduled;
    late ChatHarness h;

    setUp(() async {
      scheduled = [];
      h = ChatHarness.create();
      h.agent.scheduleWriter = (automation) async {
        scheduled.add(automation);
        return automation.id;
      };
    });
    tearDown(() => h.dispose());

    test(
      'saved paused with its tag; the next send from the PC is the PC\'s',
      () async {
        h.agent.script = [kScheduleReply, kDoneReply, kScheduleReply];
        await h.ready();

        await h.chat.sendComposed(
          'ogni notte alle 3 cancella la build',
          origin: ComposeOrigin.phone,
          allowAgent: true,
          phoneDeviceId: '7f3a9c1e',
        );
        await h.chat.sendComposed('ogni notte alle 3 cancella la build');

        expect(scheduled, hasLength(2));
        final fromPhone = scheduled.first;
        expect(phoneOriginOf(fromPhone), '7f3a9c1e');
        expect(fromPhone.isActive, isFalse);
        expect(awaitsPhoneConfirmation(fromPhone), isTrue);
        final fromPc = scheduled.last;
        expect(phoneOriginOf(fromPc), isNull);
        expect(fromPc.isActive, isTrue);
      },
    );

    test('a phone\'s task stopped at the limit and taken up from the PC '
        'still schedules for that phone', () async {
      h.agent
        ..maxIterations = 1
        ..script = [kReadReply, kScheduleReply];
      await h.ready();

      await h.chat.sendComposed(
        'ogni notte alle 3 cancella la build',
        origin: ComposeOrigin.phone,
        allowAgent: true,
        phoneDeviceId: '7f3a9c1e',
      );
      final stopped = h.messages.last;
      expect(h.chat.canResume(stopped.id), isTrue);
      // «Continua», on the PC.
      await h.chat.resumeAgentRun(stopped.id);

      expect(phoneOriginOf(scheduled.single), '7f3a9c1e');
      expect(scheduled.single.isActive, isFalse);
    });

    test('a phone\'s «continua» takes a PC task up for the phone', () async {
      h.agent
        ..maxIterations = 1
        ..script = [kReadReply, kScheduleReply];
      await h.ready();

      await h.chat.sendComposed('ogni notte alle 3 cancella la build');
      expect(h.chat.canResume(h.messages.last.id), isTrue);
      await h.chat.sendComposed(
        'continua',
        origin: ComposeOrigin.phone,
        allowAgent: true,
        phoneDeviceId: '7f3a9c1e',
      );

      expect(phoneOriginOf(scheduled.single), '7f3a9c1e');
    });
  });

  test('in Chat mode a phone message is a plain message, no note', () async {
    final h = ChatHarness.create(mode: AgentMode.chat);
    addTearDown(h.dispose);
    await h.ready();

    await h.chat.sendComposed('ciao', origin: ComposeOrigin.phone);

    expect(h.agent.calls, isEmpty);
    expect(phoneNotes(h.messages), isEmpty);
    expect(h.llm.chatUsers, ['ciao']);
  });

  test('a phone message is typed text, not a spoken request', () async {
    final h = ChatHarness.create(mode: AgentMode.chat);
    addTearDown(h.dispose);
    await h.ready();
    await h.chat.sendComposed('ciao', origin: ComposeOrigin.phone);
    final sent = h.messages.lastWhere((m) => m.role == 'user');
    expect(sent.isSpoken, isFalse);
  });

  // Was «allowAgent does nothing for the other origins»: D11.4 (confirmed
  // by the user 2026-11-07) gives allowAgent to the voice key too, a press on
  // purpose. The ambient ear never passes it: see
  // voice_key_runs_agent_test.dart.
  test(
    'allowAgent on a voice origin is the voice key: the agent runs',
    () async {
      final h = ChatHarness.create();
      addTearDown(h.dispose);
      await h.ready();
      await h.chat.sendComposed(
        'ciao',
        origin: ComposeOrigin.voice,
        allowAgent: true,
      );
      expect(h.agent.calls, isNotEmpty);
    },
  );

  test('↻ on the PC asks a phone message again as a conversation, never as '
      'an agent task', () async {
    final h = ChatHarness.create();
    addTearDown(h.dispose);
    await h.ready();
    await h.chat.sendComposed('cancella la build', origin: ComposeOrigin.phone);
    await h.settle();
    expect(h.chat.retryRerunsTask, isFalse);

    await h.chat.retryLast();
    await h.settle();

    expect(h.agent.calls, isEmpty, reason: 'no tool ran on the phone text');
    expect(h.llm.chatUsers, ['cancella la build', 'cancella la build']);
  });

  test('the message a phone sent is marked as from the phone, and the '
      'mark survives a restart of the history', () async {
    final h = ChatHarness.create(mode: AgentMode.chat);
    addTearDown(h.dispose);
    await h.ready();
    await h.chat.sendComposed('ciao', origin: ComposeOrigin.phone);
    final sent = h.messages.lastWhere((m) => m.role == 'user');
    expect(sent.isFromPhone, isTrue);
    expect(AiMessage.fromJson(sent.toJson()).isFromPhone, isTrue);
  });
}
