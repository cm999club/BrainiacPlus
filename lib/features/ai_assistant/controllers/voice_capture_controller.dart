import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/voice_input_service.dart';
import '../../settings/providers/extended_settings_provider.dart';
import 'ai_chat_controller.dart' show composerPrefillProvider;

/// The machine-local voice pipeline. A Provider so tests inject a fake and
/// no test ever touches a microphone.
final voiceInputServiceProvider = Provider<VoiceInputService>(
  (ref) => VoiceInputService(),
);

/// Outcome of one toggle, for the UI to react honestly.
enum VoiceToggleResult {
  started,
  transcribed,
  empty,
  missingTooling,

  /// The machine has no microphone to record from — recording anyway would
  /// capture the speakers (a monitor source) or nothing at all.
  noMicrophone,
  busy,
}

/// A capture that ended on its own, for the app to say so.
class VoiceCaptureEnded {
  const VoiceCaptureEnded(this.end, {required this.wordsInChat});

  final VoiceCaptureEnd end;

  /// Whether something was heard: it waits in the composer, never sent.
  final bool wordsInChat;
}

final voiceCaptureEndedProvider = StateProvider<VoiceCaptureEnded?>(
  (ref) => null,
);

/// One shared capture flow: the mic button and the Ctrl+M hotkey are the
/// SAME action. The transcript travels through [composerPrefillProvider] —
/// the handoff the composer already listens to — so voice lands in the
/// field, is reviewable, and never auto-sends.
class VoiceCaptureController extends StateNotifier<VoiceCaptureState> {
  final Ref _ref;

  /// Captured at construction, NOT read in dispose(): reading a provider
  /// from a container that is being torn down throws.
  final VoiceInputService _svc;

  /// The last hardware verdict, for the UI to explain itself.
  MicDiagnosis? lastDiagnosis;

  /// The words from the most recent successful transcription. Focus mode
  /// consumes these directly instead of routing through the composer.
  String? lastTranscript;

  VoiceCaptureController(Ref ref)
    : _ref = ref,
      _svc = ref.read(voiceInputServiceProvider),
      super(VoiceCaptureState.idle) {
    _svc.onCaptureEnded = _endedAlone;
  }

  /// When the capture in progress began; null when there is none.
  DateTime? get recordingSince =>
      state == VoiceCaptureState.recording ? _since : null;
  DateTime? _since;

  /// The microphone closed and nobody asked: the state follows it, and the
  /// words go to the composer whatever had started the capture. Nobody said
  /// «done», so nothing leaves on its own.
  Future<void> _endedAlone(VoiceCaptureEnd end) async {
    if (!mounted || state != VoiceCaptureState.recording) return;
    final text = await _finish();
    if (!mounted) return;
    final heard = text != null && text.isNotEmpty;
    if (heard) _ref.read(composerPrefillProvider.notifier).state = text;
    _ref.read(voiceCaptureEndedProvider.notifier).state = VoiceCaptureEnded(
      end,
      wordsInChat: heard,
    );
  }

  /// Closes the capture and transcribes it; idle again when it returns.
  Future<String?> _finish() async {
    state = VoiceCaptureState.transcribing;
    // La lingua è decisa dall'utente, non indovinata dalla clip.
    final text = await _svc.stopAndTranscribe(
      language: _ref.read(extendedSettingsProvider).voiceInputLanguage,
    );
    if (mounted) state = VoiceCaptureState.idle;
    return text;
  }

  /// Back to idle without transcribing — the capture was abandoned.
  void reset() => state = VoiceCaptureState.idle;

  @override
  void dispose() {
    // Never leave the microphone open: a recorder that outlives the app
    // holds the device and grows a WAV in /tmp forever.
    _svc.onCaptureEnded = null;
    _svc.cancel();
    super.dispose();
  }

  /// Stops a capture without transcribing: Esc on the voice key. Nothing is
  /// heard, the microphone closes, the WAV goes.
  Future<void> cancel() async {
    if (state != VoiceCaptureState.recording) return;
    await _svc.cancel();
    if (mounted) state = VoiceCaptureState.idle;
  }

  /// First call starts listening; the second stops, transcribes and hands
  /// the words to the composer.
  ///
  /// [toComposer] false leaves the composer alone and only publishes the
  /// words on [lastTranscript] — focus mode is a spoken conversation, so it
  /// takes the transcript itself rather than filling a text field the user
  /// is not looking at.
  Future<VoiceToggleResult> toggle({bool toComposer = true}) async {
    final svc = _svc;
    switch (state) {
      case VoiceCaptureState.transcribing:
        return VoiceToggleResult.busy;
      case VoiceCaptureState.recording:
        final text = await _finish();
        if (!mounted) return VoiceToggleResult.busy;
        if (text == null || text.isEmpty) return VoiceToggleResult.empty;
        lastTranscript = text;
        if (toComposer) {
          _ref.read(composerPrefillProvider.notifier).state = text;
        }
        return VoiceToggleResult.transcribed;
      case VoiceCaptureState.idle:
        if (!svc.detect().ready) return VoiceToggleResult.missingTooling;
        var target = _ref.read(extendedSettingsProvider).voiceInputDeviceId;
        // No explicit choice: check there is something real to record from.
        // Recording a monitor by accident captures the speakers, which is
        // both useless and a privacy surprise. An explicit choice is
        // honoured as-is — the user knows what they asked for.
        if (target == null) {
          lastDiagnosis = await svc.diagnose();
          if (lastDiagnosis!.health != MicHealth.ok) {
            return VoiceToggleResult.noMicrophone;
          }
          // Name the real input rather than falling back to the system
          // default, which can still point at an HDMI monitor after a
          // headset is plugged in.
          target = lastDiagnosis!.preferred?.id;
        }
        final started = await svc.startRecording(deviceId: target);
        if (!mounted) return VoiceToggleResult.busy;
        if (!started) return VoiceToggleResult.missingTooling;
        _since = DateTime.now();
        state = VoiceCaptureState.recording;
        return VoiceToggleResult.started;
    }
  }
}

final voiceCaptureProvider =
    StateNotifierProvider<VoiceCaptureController, VoiceCaptureState>(
      VoiceCaptureController.new,
    );
