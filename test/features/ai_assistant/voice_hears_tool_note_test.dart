import 'package:brainiac_plus/core/services/ambient_listening.dart';
import 'package:brainiac_plus/core/services/audio_source.dart';
import 'package:brainiac_plus/core/services/voice_output_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/ai_chat_panel.dart'
    show voiceOutputServiceProvider;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_send_harness.dart';

/// In Agent or Plan mode a spoken request runs as a conversation, without
/// tools, and the chat says so in a note before the reply. The person who
/// spoke is not looking at the chat: piper (or the phone) said only the
/// reply, so whether they learnt that nothing ran was up to the model.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('the person who spoke hears the note before the reply', () async {
    final speaker = _FakeSpeaker();
    final h = ChatHarness.create(
      extra: [
        ambientListenerProvider.overrideWith(
          (ref) => AmbientListener(
            source: _SilentSource(),
            transcribe: (_) async => null,
          ),
        ),
        voiceOutputServiceProvider.overrideWithValue(speaker),
      ],
    );
    addTearDown(h.dispose);
    await h.ready();

    await h.container
        .read(ambientListeningProvider.notifier)
        .handleHeard(
          const AmbientHeard(
            'Brainiac, correggi gli errori di build.',
            addressed: true,
          ),
        );
    await h.settle();

    expect(h.agent.calls, isEmpty, reason: 'a spoken request ran a task');
    expect(speaker.spoken, hasLength(1));
    final said = speaker.spoken.single;
    expect(said, contains('senza strumenti'));
    expect(said, endsWith('Per applicare serve la macchina.'));
  });

  group('spokenReply', () {
    AiMessage msg(
      String id,
      String role,
      String content, {
      String? intent,
      String? agentId,
    }) => AiMessage(
      id: id,
      role: role,
      content: content,
      timestamp: DateTime(2026, 10, 12),
      intent: intent,
      agentId: agentId,
    );
    final greeting = msg('g', 'assistant', 'In ascolto.');
    final note = msg(
      'n',
      'assistant',
      'Modalità Agent attiva, ma dalla voce il messaggio parte come '
          'conversazione, senza strumenti.',
      intent: 'note',
      agentId: 'coordinator',
    );

    test('the note posted for this request, then the reply', () {
      expect(
        spokenReply([
          greeting,
          note,
          msg('u', 'user', 'correggi'),
          msg('r', 'assistant', 'Serve la macchina.'),
        ]),
        '${note.content}\n\nServe la macchina.',
      );
    });

    test('a later request in the same conversation: the reply only', () {
      expect(
        spokenReply([
          greeting,
          note,
          msg('u1', 'user', 'correggi'),
          msg('r1', 'assistant', 'Serve la macchina.'),
          msg('u2', 'user', 'e adesso?'),
          msg('r2', 'assistant', 'Scrivilo nella chat.'),
        ]),
        'Scrivilo nella chat.',
      );
    });

    test('no reply yet: nothing to say', () {
      expect(spokenReply([greeting, note, msg('u', 'user', 'ciao')]), isNull);
      expect(spokenReply(const []), isNull);
    });

    test('without a note: the reply, as before', () {
      expect(
        spokenReply([
          greeting,
          msg('u', 'user', 'ciao'),
          msg('r', 'assistant', 'Ciao!'),
        ]),
        'Ciao!',
      );
    });
  });
}

class _SilentSource implements AudioSource {
  bool _open = false;
  @override
  String get label => 'sorgente finta';
  @override
  Stream<List<int>> get frames => const Stream.empty();
  @override
  bool get isOpen => _open;
  @override
  Future<bool> open() async => _open = true;
  @override
  Future<void> close() async => _open = false;
}

class _FakeSpeaker extends VoiceOutputService {
  _FakeSpeaker() : super(home: '/fake');
  final spoken = <String>[];
  @override
  Future<bool> speak(String text) async {
    spoken.add(text);
    return true;
  }
}
