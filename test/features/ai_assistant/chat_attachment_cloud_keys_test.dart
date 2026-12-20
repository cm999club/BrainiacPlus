// A file attached to the chat goes into the prompt (plain chat has no
// read_file), so the four cloud keys are hidden there too, as in every
// tool result (spec 2026-11-20-cloud-engine-keys, §6.4; security review of
// 2026-11-23, F3). In a cloud project the prompt goes to the service: an
// OpenAI key in the .env would otherwise reach Anthropic.
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/models/agent_mode.dart';
import 'package:brainiac_plus/features/ai_assistant/models/chat_composition.dart';
import 'package:brainiac_plus/features/ai_assistant/services/cloud_key_scrubber.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_send_harness.dart';

const _anthropicKey = 'sk-ant-test-ATTACHED-0001';
const _openAiKey = 'sk-proj-test-ATTACHED-0002';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// What the model reads of a chat question with [path] attached.
  Future<String> sentWith(ChatHarness h, String path) async {
    await h.ready();
    await h.chat.sendComposed(
      'perché la app non legge DATABASE_URL?',
      attachments: [ChatAttachment.forFile(path)],
    );
    await h.until(() => h.llm.chatUsers.isNotEmpty);
    return h.llm.chatUsers.single;
  }

  test('un .env allegato arriva al modello con le chiavi nascoste', () async {
    final h = ChatHarness.create(mode: AgentMode.chat);
    addTearDown(h.dispose);
    final env = File('${h.project}/.env')
      ..writeAsStringSync(
        '# app\n'
        'DATABASE_URL=postgres://localhost/app\n'
        'ANTHROPIC_API_KEY=$_anthropicKey\n'
        'OPENAI_API_KEY="$_openAiKey"\n',
      );

    final sent = await sentWith(h, env.path);

    expect(sent, contains('DATABASE_URL=postgres://localhost/app'));
    expect(sent, contains(hiddenValue('ANTHROPIC_API_KEY')));
    expect(sent, contains(hiddenValue('OPENAI_API_KEY')));
    expect(sent, isNot(contains(_anthropicKey)));
    expect(sent, isNot(contains(_openAiKey)));
  });

  test(
    'una chiave del progetto in un altro file allegato resta nascosta',
    () async {
      final h = ChatHarness.create(mode: AgentMode.chat);
      addTearDown(h.dispose);
      File(
        '${h.project}/.env',
      ).writeAsStringSync('ANTHROPIC_API_KEY=$_anthropicKey\n');
      final config = File('${h.project}/config.json')
        ..writeAsStringSync('{"apiKey": "$_anthropicKey", "port": 3000}\n');

      final sent = await sentWith(h, config.path);

      expect(sent, contains('"port": 3000'));
      expect(sent, contains(hiddenValue('ANTHROPIC_API_KEY')));
      expect(sent, isNot(contains(_anthropicKey)));
    },
  );

  test('senza progetto si nascondono le righe NOME= delle quattro chiavi', () {
    expect(
      hideCloudKeys('ANTHROPIC_API_KEY=$_anthropicKey\nPORT=3000\n'),
      'ANTHROPIC_API_KEY=${hiddenValue('ANTHROPIC_API_KEY')}\nPORT=3000\n',
    );
  });
}
