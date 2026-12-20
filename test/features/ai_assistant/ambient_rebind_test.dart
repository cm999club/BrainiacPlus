import 'dart:async';

import 'package:brainiac_plus/core/services/ambient_listening.dart';
import 'package:brainiac_plus/core/services/audio_source.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/core/services/voice_input_service.dart'
    show VoiceTooling, MicDiagnosis, MicHealth;
import 'package:brainiac_plus/core/services/voice_output_service.dart'
    show TtsTooling;
import 'package:brainiac_plus/features/settings/providers/voice_status_provider.dart'
    as vs;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NamedSource implements AudioSource {
  @override
  final String label;
  bool opened = false;
  bool closed = false;

  _NamedSource(this.label);

  @override
  Stream<List<int>> get frames => const Stream.empty();
  @override
  bool get isOpen => opened && !closed;
  @override
  Future<bool> open() async => opened = true;
  @override
  Future<void> close() async {
    closed = true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('rebind molla il listener vecchio e adotta il nuovo', () async {
    // Il bug visto dal vivo: il controller leggeva il listener UNA volta;
    // scegliere «telefono» come sorgente ricostruiva il listener nel
    // provider ma la porta non si apriva mai — il telefono riceveva
    // «Non riesco a raggiungere …:9465» finché non si riavviava l'app.
    final sourceA = _NamedSource('microfono locale');
    final sourceB = _NamedSource('telefono appaiato');
    final listenerA = AmbientListener(
      source: sourceA,
      transcribe: (_) async => null,
    );
    final listenerB = AmbientListener(
      source: sourceB,
      transcribe: (_) async => null,
    );

    final container = ProviderContainer(
      overrides: [ambientListenerProvider.overrideWith((ref) => listenerA)],
    );
    addTearDown(container.dispose);

    final controller = container.read(ambientListeningProvider.notifier);
    expect(controller.sourceLabel, 'microfono locale');

    await controller.rebind(listenerB);
    expect(controller.sourceLabel, 'telefono appaiato');

    // Rebind sullo stesso listener: nessun lavoro, nessun reset.
    await controller.rebind(listenerB);
    expect(controller.sourceLabel, 'telefono appaiato');
  });

  group('earUsable — il requisito dipende dalla sorgente', () {
    const transcriptionOnly = vs.VoiceStatus(
      // Il caso del collaudo reale: cuffie scollegate, solo monitor HDMI —
      // ma whisper e modello ci sono, e il telefono fa da microfono.
      input: VoiceTooling(whisper: '/w/cli', model: '/w/ggml.bin'),
      output: TtsTooling(),
      mic: MicDiagnosis(health: MicHealth.none, sources: []),
    );

    test('via telefono basta la trascrizione: il mic locale è irrilevante', () {
      expect(earUsable(viaPhone: true, status: transcriptionOnly), isTrue);
      // Via microfono locale lo stesso stato NON basta: non c'è da dove
      // registrare.
      expect(earUsable(viaPhone: false, status: transcriptionOnly), isFalse);
    });

    test('senza whisper non si apre niente, nemmeno via telefono', () {
      const noWhisper = vs.VoiceStatus(
        input: VoiceTooling(recorder: '/usr/bin/pw-record'),
        output: TtsTooling(),
        mic: MicDiagnosis(health: MicHealth.none, sources: []),
      );
      expect(earUsable(viaPhone: true, status: noWhisper), isFalse);
      expect(earUsable(viaPhone: true, status: null), isFalse);
    });
  });
}
