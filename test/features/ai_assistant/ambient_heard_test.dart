import 'dart:async';
import 'package:brainiac_plus/core/services/ambient_listening.dart';
import 'package:brainiac_plus/core/services/audio_source.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Sorgente muta: nessun processo, nessun microfono — il controller si
/// esercita senza hardware, come in ambient_rebind_test.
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

ProviderContainer _container() {
  final container = ProviderContainer(
    overrides: [
      ambientListenerProvider.overrideWith(
        (ref) => AmbientListener(
          source: _SilentSource(),
          transcribe: (_) async => null,
        ),
      ),
    ],
  );
  return container;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('handleHeard pubblica OGNI frase sentita, anche non indirizzata — '
      'è la materia prima del bottone Invia', () async {
    final container = _container();
    addTearDown(container.dispose);
    final controller = container.read(ambientListeningProvider.notifier);

    await controller.handleHeard(
      const AmbientHeard('sto parlando con un amico', addressed: false),
    );

    final entry = container.read(ambientHeardProvider);
    expect(entry, isNotNull);
    expect(entry!.transcript, 'sto parlando con un amico');
    expect(entry.addressed, isFalse);
  });

  test('sendHeard senza niente di sentito: no-op onesto', () async {
    final container = _container();
    addTearDown(container.dispose);
    final controller = container.read(ambientListeningProvider.notifier);

    expect(await controller.sendHeard(), isFalse);
  });

  test('sendHeard col solo nome: niente da inviare', () async {
    final container = _container();
    addTearDown(container.dispose);
    final controller = container.read(ambientListeningProvider.notifier);
    var sent = 0;
    controller.sendAndSpeak = (_) async => sent++;

    await controller.handleHeard(
      const AmbientHeard('brainiac', addressed: false),
    );

    expect(await controller.sendHeard(), isFalse);
    expect(sent, 0);
  });

  test('sendHeard invia l\'ultima frase nel condotto della chat '
      '(sendAndSpeak iniettato)', () async {
    final container = _container();
    addTearDown(container.dispose);
    final controller = container.read(ambientListeningProvider.notifier);
    final sent = <String>[];
    controller.sendAndSpeak = (request) async => sent.add(request);

    await controller.handleHeard(
      const AmbientHeard('che tempo fa domani', addressed: false),
    );

    expect(await controller.sendHeard(), isTrue);
    expect(sent, ['che tempo fa domani']);
    // A orecchio chiuso non si resta appesi su «answering».
    expect(container.read(ambientListeningProvider), AmbientState.off);
  });

  test(
    'una frase indirizzata passa dallo stesso condotto senza bottone',
    () async {
      final container = _container();
      addTearDown(container.dispose);
      final controller = container.read(ambientListeningProvider.notifier);
      final sent = <String>[];
      controller.sendAndSpeak = (request) async => sent.add(request);

      await controller.handleHeard(
        const AmbientHeard('brainiac che ore sono', addressed: true),
      );

      expect(sent, ['che ore sono']);
    },
  );

  test('a finestra fredda apre una sessione vocale dedicata, PRIMA di '
      'inviare', () async {
    final container = _container();
    addTearDown(container.dispose);
    final controller = container.read(ambientListeningProvider.notifier);
    final calls = <String>[];
    controller.startVoiceConversation = (r) async => calls.add('start:$r');
    controller.sendAndSpeak = (r) async => calls.add('send:$r');

    await controller.handleHeard(
      const AmbientHeard('brainiac scrivi una poesia', addressed: true),
    );

    expect(calls, ['start:scrivi una poesia', 'send:scrivi una poesia']);
  });

  test('dentro la stessa conversazione i follow-up restano nella sessione '
      'già aperta — una sola creazione', () async {
    final container = _container();
    addTearDown(container.dispose);
    final controller = container.read(ambientListeningProvider.notifier);
    final calls = <String>[];
    controller.startVoiceConversation = (r) async => calls.add('start:$r');
    controller.sendAndSpeak = (r) async => calls.add('send:$r');

    await controller.handleHeard(
      const AmbientHeard('brainiac scrivi una poesia', addressed: true),
    );
    await controller.handleHeard(
      const AmbientHeard('e adesso continuala', addressed: false),
    );

    expect(calls, [
      'start:scrivi una poesia',
      'send:scrivi una poesia',
      'send:e adesso continuala',
    ]);
  });

  test('REGRESSIONE (revisione VOX): dopo la chiamata a nome nuda, la '
      'richiesta vera apre comunque la sessione vocale — la finestra non '
      'è la prova che una sessione esista', () async {
    final container = _container();
    addTearDown(container.dispose);
    final controller = container.read(ambientListeningProvider.notifier);
    final calls = <String>[];
    controller.startVoiceConversation = (r) async => calls.add('start:$r');
    controller.sendAndSpeak = (r) async => calls.add('send:$r');

    // «Brainiac» da solo: apre la finestra e risponde «Dimmi.», senza
    // creare nessuna sessione.
    await controller.handleHeard(
      const AmbientHeard('brainiac', addressed: true),
    );
    // La richiesta vera, dentro la finestra.
    await controller.handleHeard(
      const AmbientHeard('che ore sono', addressed: false),
    );

    expect(calls, ['start:che ore sono', 'send:che ore sono']);
  });

  test('REGRESSIONE (revisione VOX): il bottone Invia non normalizza un '
      'trascritto senza wake word — accenti e punteggiatura restano', () async {
    final container = _container();
    addTearDown(container.dispose);
    final controller = container.read(ambientListeningProvider.notifier);
    final sent = <String>[];
    controller.startVoiceConversation = (_) async {};
    controller.sendAndSpeak = (r) async => sent.add(r);

    await controller.handleHeard(
      const AmbientHeard('Però, perché non funziona?', addressed: false),
    );
    await controller.sendHeard();

    expect(sent, ['Però, perché non funziona?']);
  });

  test('REGRESSIONE (revisione VOX): una richiesta alla volta — il '
      'secondo segmento arrivato mentre il Core parla viene scartato, '
      'non sovrapposto', () async {
    final container = _container();
    addTearDown(container.dispose);
    final controller = container.read(ambientListeningProvider.notifier);
    final sent = <String>[];
    final gate = Completer<void>();
    controller.startVoiceConversation = (_) async {};
    controller.sendAndSpeak = (r) async {
      sent.add(r);
      await gate.future;
    };

    final first = controller.handleHeard(
      const AmbientHeard('brainiac racconta una storia lunga', addressed: true),
    );
    // Arriva mentre la prima è ancora in volo (eco della risposta, o
    // l'utente che parla sopra).
    await controller.handleHeard(
      const AmbientHeard('brainiac e poi?', addressed: true),
    );
    gate.complete();
    await first;

    expect(sent, ['racconta una storia lunga']);
  });

  test('REGRESSIONE (revisione VOX): il progetto attivo parcheggiato '
      'dalla voce torna quando la conversazione finisce', () async {
    final container = _container();
    addTearDown(container.dispose);
    container.read(activeProjectProvider.notifier).state = '/home/x/progetto';
    final controller = container.read(ambientListeningProvider.notifier);
    controller.sendAndSpeak = (_) async {};

    await controller.handleHeard(
      const AmbientHeard('brainiac che ore sono', addressed: true),
    );
    expect(container.read(activeProjectProvider), isNull);

    controller.endVoiceConversation();
    expect(container.read(activeProjectProvider), '/home/x/progetto');
  });
}
