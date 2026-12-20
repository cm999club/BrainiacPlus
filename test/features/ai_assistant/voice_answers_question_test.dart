import 'package:brainiac_plus/core/services/ambient_listening.dart';
import 'package:brainiac_plus/core/services/audio_source.dart';
import 'package:brainiac_plus/core/services/voice_output_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/interaction_broker_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/services/interaction_broker.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/ai_chat_panel.dart'
    show voiceOutputServiceProvider;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Sorgente muta: il controller dell'orecchio si esercita senza hardware.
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
  Future<void> close() async {
    _open = false;
  }
}

/// La voce finta: ricorda cosa le si fa dire.
class _FakeSpeaker extends VoiceOutputService {
  _FakeSpeaker() : super(home: '/fake');

  final spoken = <String>[];

  @override
  Future<bool> speak(String text) async {
    spoken.add(text);
    return true;
  }
}

// The agent asked «Colore?» and waits: «brainiac, la seconda» picks Rosso
// on the card, and the Core says so in two words.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('a spoken ordinal answers the pending question', (tester) async {
    final speaker = _FakeSpeaker();
    final broker = InteractionBroker();
    final container = ProviderContainer(
      overrides: [
        ambientListenerProvider.overrideWith(
          (ref) => AmbientListener(
            source: _SilentSource(),
            transcribe: (_) async => null,
          ),
        ),
        voiceOutputServiceProvider.overrideWithValue(speaker),
        interactionBrokerProvider.overrideWithValue(broker),
        chatInteractionKeyProvider.overrideWithValue('-::s'),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Text('page')),
      ),
    );
    final answer = broker.request(
      const InteractionRequest(
        id: 'q',
        kind: InteractionKind.question,
        title: 'Colore?',
        sessionId: '-::s',
        questions: [
          InteractionQuestion(
            header: 'Tema',
            question: 'Colore?',
            options: [
              InteractionOption(label: 'Blu'),
              InteractionOption(label: 'Rosso'),
            ],
          ),
        ],
      ),
    );
    // The panel's stream has to see the request before the voice does.
    container.listen(pendingForChatProvider, (_, _) {});
    await tester.pump();

    final heard = container
        .read(ambientListeningProvider.notifier)
        .handleHeard(
          const AmbientHeard('brainiac la seconda', addressed: true),
        );
    await tester.pump(const Duration(milliseconds: 500));
    await heard;

    expect(broker.pending, isEmpty);
    expect((await answer)!.choices['Colore?'], ['Rosso']);
    expect(speaker.spoken, ['Ok, Rosso.']);

    await tester.pumpWidget(const SizedBox());
    container.dispose();
  });
}
