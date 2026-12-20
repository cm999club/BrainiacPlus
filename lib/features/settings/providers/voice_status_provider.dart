import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/voice_input_service.dart';
import '../../../core/services/voice_output_service.dart';
import '../../ai_assistant/controllers/voice_capture_controller.dart'
    show voiceInputServiceProvider;
import '../../ai_assistant/widgets/chat/ai_chat_panel.dart'
    show voiceOutputServiceProvider;
import 'extended_settings_provider.dart';

/// Everything that decides whether you can hold a spoken conversation with
/// BrainiacPlus: what is installed, and what the machine can actually hear.
///
/// Kept as one value because the two halves are useless apart — "whisper is
/// installed" means nothing if no microphone is connected, and the user asks
/// one question ("does the voice work?"), not three.
class VoiceStatus {
  /// Recorder + whisper.cpp + model.
  final VoiceTooling input;

  /// piper + voice model + player.
  final TtsTooling output;

  /// What PipeWire offers as capture sources right now.
  final MicDiagnosis mic;

  /// The source the user pinned, if any. Null means "system default", which
  /// is only safe when [mic] found a real microphone.
  final String? chosenDeviceId;

  const VoiceStatus({
    required this.input,
    required this.output,
    required this.mic,
    this.chosenDeviceId,
  });

  /// True when speaking to the app would actually be recorded and understood.
  /// An explicit device choice is trusted: the user picked it knowingly, even
  /// if it is a monitor.
  bool get canListen =>
      input.ready && (chosenDeviceId != null || mic.health == MicHealth.ok);

  /// True when la trascrizione può lavorare, a prescindere dal microfono
  /// locale. È il requisito giusto quando la sorgente è il telefono: il
  /// telefono È il microfono, e pretendere anche quello locale teneva la
  /// porta chiusa proprio nel caso per cui il telefono esiste — nessun
  /// microfono in questa stanza.
  bool get canTranscribe => input.whisper != null && input.model != null;

  /// True when the Core can answer out loud.
  bool get canSpeak => output.ready;

  /// One sentence describing the state of the conversation, in the terms the
  /// user cares about: can I talk to it, can it talk back.
  ///
  /// Prima diceva «il Core risponde a voce», ma qui si guardano solo gli
  /// strumenti: con «Leggi le risposte ad alta voce» spento le risposte in
  /// chat restavano scritte sotto un titolo verde che prometteva il
  /// contrario. Il titolo dice ciò che gli strumenti permettono; cosa fa la
  /// chat lo aggiunge la scheda, che legge l'interruttore.
  String get headline => headlineIn(italianL10n);

  /// [headline] in [t].
  String headlineIn(AppLocalizations t) {
    if (canListen && canSpeak) return t.vsReady;
    if (canListen) return t.vsListenOnly;
    if (canSpeak) return t.vsSpeakOnly;
    return t.vsNone;
  }

  /// The sources to offer in a picker, without duplicates and always
  /// including the pinned one.
  ///
  /// Two separate ways this used to crash the whole Voice panel: a device
  /// saved in settings and since unplugged left the dropdown with a value
  /// matching no item, and a node listed twice left it matching two. Both
  /// are assertion failures in Flutter, and both are ordinary Tuesday
  /// events for audio hardware.
  List<AudioSource> get pickableSources => pickableSourcesIn(italianL10n);

  /// [pickableSources], the absent one named in [t].
  List<AudioSource> pickableSourcesIn(AppLocalizations t) {
    final byId = <String, AudioSource>{};
    for (final source in mic.sources) {
      byId.putIfAbsent(source.id, () => source);
    }
    final pinned = chosenDeviceId;
    if (pinned != null && pinned.isNotEmpty && !byId.containsKey(pinned)) {
      // Shown as absent rather than dropped: the user chose it, and seeing
      // "non collegata" explains why voice stopped working.
      byId[pinned] = AudioSource(
        id: pinned,
        label: t.vsNotConnected(pinned),
        isMonitor: false,
      );
    }
    return byId.values.toList();
  }
}

/// How often the audio hardware is re-read while someone is looking at it.
///
/// Plugging in a headset produces no event we can subscribe to from here, so
/// the panel polls. Overridden to something long in tests, where a live timer
/// would outlive the test and trip the "a Timer is still pending" check.
final voiceStatusRefreshProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 4),
);

/// Re-read while watched: connecting a headset shows up on its own, without
/// a manual refresh and without restarting the app. autoDispose means the
/// polling stops the moment nobody is looking.
final voiceStatusProvider = FutureProvider.autoDispose<VoiceStatus>((
  ref,
) async {
  final timer = Timer.periodic(
    ref.watch(voiceStatusRefreshProvider),
    (_) => ref.invalidateSelf(),
  );
  ref.onDispose(timer.cancel);

  final input = ref.watch(voiceInputServiceProvider);
  final output = ref.watch(voiceOutputServiceProvider);
  final chosen = ref.watch(
    extendedSettingsProvider.select((s) => s.voiceInputDeviceId),
  );

  return VoiceStatus(
    input: input.detect(),
    output: output.detect(),
    mic: await input.diagnose(),
    chosenDeviceId: chosen,
  );
});
