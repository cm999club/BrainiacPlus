import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_mode.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_send_harness.dart';

// D11.4 (confirmed by the user 2026-11-07): what is said with the voice key
// is a typed request — in Agent mode the agent works. The ambient ear (a
// sentence caught from the room) still only converses.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('voice key in Agent mode: the agent runs', () async {
    final h = ChatHarness.create(mode: AgentMode.agent);
    addTearDown(h.dispose);
    await h.ready();
    await h.chat.sendComposed(
      'correggi gli errori di build',
      origin: ComposeOrigin.voice,
      allowAgent: true,
    );
    expect(h.agent.calls, isNotEmpty);
  });

  test('the ambient ear in Agent mode: still a conversation', () async {
    final h = ChatHarness.create(mode: AgentMode.agent);
    addTearDown(h.dispose);
    await h.ready();
    await h.chat.sendComposed(
      'correggi gli errori di build',
      origin: ComposeOrigin.voice,
    );
    expect(h.agent.calls, isEmpty);
  });
}
