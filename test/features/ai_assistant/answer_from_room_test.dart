import 'package:brainiac_plus/core/services/ambient_listening.dart';
import 'package:brainiac_plus/core/services/audio_source.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_scope.dart'
    show chatTasksInFlightProvider;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SilentSource implements AudioSource {
  @override
  String get label => 'sorgente finta';
  @override
  Stream<List<int>> get frames => const Stream.empty();
  @override
  bool get isOpen => false;
  @override
  Future<bool> open() async => true;
  @override
  Future<void> close() async {}
}

/// Una richiesta detta a un Echo: la strada della voce di sempre, con la
/// risposta che torna a chi l'ha chiesta.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  late ProviderContainer container;
  late AmbientListeningController controller;
  late List<String> asked;
  late int sessions;

  setUp(() {
    container = ProviderContainer(
      overrides: [
        ambientListenerProvider.overrideWith(
          (ref) => AmbientListener(
            source: _SilentSource(),
            transcribe: (_) async => null,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    asked = [];
    sessions = 0;
    controller = container.read(ambientListeningProvider.notifier)
      ..startVoiceConversation = ((_) async => sessions++)
      ..askChat = (r) async {
        asked.add(r);
        return 'Sono le otto.';
      };
  });

  test('la risposta torna a chi ha chiesto, nella stessa chat', () async {
    expect(await controller.answerFromRoom(' che ore sono '), 'Sono le otto.');
    expect(await controller.answerFromRoom('e domani?'), 'Sono le otto.');
    expect(asked, ['che ore sono', 'e domani?']);
    expect(sessions, 1);
    // Davanti al computer nessuno ha aperto una conversazione.
    expect(controller.window.isOpen, isFalse);
    expect(container.read(ambientListeningProvider), AmbientState.off);
  });

  test('un comando non arriva al modello', () async {
    expect(
      await controller.answerFromRoom('come sta il sistema'),
      contains('per cento'),
    );
    expect(await controller.answerFromRoom('taci'), isNull);
    // L'orecchio del computer non si chiude da un'altra stanza.
    expect(
      await controller.answerFromRoom('smetti di ascoltare'),
      contains('Echo'),
    );
    expect(asked, isEmpty);
  });

  test('un compito in corso tiene la chat', () async {
    container.read(chatTasksInFlightProvider.notifier).state = 1;
    expect(
      await controller.answerFromRoom('che ore sono'),
      AmbientListeningController.roomBusyWithTask,
    );
    expect(asked, isEmpty);
  });

  test('una chat che fallisce non lascia il Core occupato', () async {
    controller.askChat = (_) async => throw StateError('giù');
    await expectLater(controller.answerFromRoom('ciao'), throwsStateError);
    controller.askChat = (_) async => 'Eccomi.';
    expect(await controller.answerFromRoom('ciao'), 'Eccomi.');
  });
}
