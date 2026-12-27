import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/l10n.dart' show AppLocalizations, appL10nProvider;
import '../../core/services/voice_input_service.dart' show VoiceCaptureState;
import '../../routes/app_routes.dart';
import '../ai_assistant/controllers/ai_chat_controller.dart'
    show aiChatControllerProvider;
import '../ai_assistant/controllers/ambient_listening_provider.dart';
import '../ai_assistant/controllers/background_agents_provider.dart';
import '../ai_assistant/controllers/voice_capture_controller.dart';
import '../ai_assistant/models/background_task.dart';
import '../ai_assistant/widgets/chat/ai_chat_panel.dart'
    show voiceOutputServiceProvider;
import '../dashboard/control_center/control_center_host.dart'
    show controlCenterHostProvider;
import '../dashboard/control_center/control_center_wire.dart';
import '../dashboard/controllers/chat_overlay_request_provider.dart';
import '../settings/providers/extended_settings_provider.dart';
import '../voice/voice_key.dart' show voiceTranscriptHandlerProvider;
import 'companion_frame.dart';
import 'hands/hands_client.dart';
import 'hands/instant_runner.dart';

/// The words in the Core's bubble: what you said to it, or what it says.
/// Written by the ear, by the Core's own listening and by the voice.
final companionCaptionProvider = StateProvider<CompanionCaption?>(
  (ref) => null,
);

/// The Core's voice is playing.
final companionSpeakingProvider = StreamProvider<String?>((ref) async* {
  final voice = ref.watch(voiceOutputServiceProvider);
  yield voice.saying;
  yield* voice.sayingChanges;
});

/// Sends the frame of the Core on the screen to the runner (spec
/// 2026-12-16-core-companion-design).
///
/// A frame crosses only when it differs from the last one, and at most
/// [minGap] after the previous: fifteen a second while a voice moves the
/// rings, none while nothing changes. Nothing is sent while the GNOME
/// extension is not there ([hosted] false): the runner would drop it.
class CompanionHost {
  CompanionHost({
    required Map<String, Object?> Function() readFrame,
    required bool Function() hosted,
    MethodChannel? channel,
    this.minGap = const Duration(milliseconds: 66),
    this.captionTick = const Duration(seconds: 2),
  }) : _readFrame = readFrame,
       _hosted = hosted,
       _channel = channel ?? const MethodChannel(ControlCenterWire.channel);

  final Map<String, Object?> Function() _readFrame;
  final bool Function() _hosted;
  final MethodChannel _channel;
  final Duration minGap;

  /// A bubble must go away by itself: the frame is read again this often
  /// even when nothing else changes.
  final Duration captionTick;

  String? _last;
  DateTime _lastAt = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _pending;
  Timer? _tick;
  bool _deaf = false;

  /// Frames actually sent; for the tests.
  int sent = 0;

  void start() {
    _tick = Timer.periodic(captionTick, (_) => changed());
    changed();
  }

  void dispose() {
    _pending?.cancel();
    _tick?.cancel();
  }

  /// Something the frame is made of changed.
  void changed() {
    if (_pending != null) return;
    final wait = minGap - DateTime.now().difference(_lastAt);
    if (wait > Duration.zero) {
      _pending = Timer(wait, () {
        _pending = null;
        _send();
      });
      return;
    }
    _send();
  }

  /// The extension just arrived: it has seen nothing yet.
  void rehost() {
    _last = null;
    changed();
  }

  void _send() {
    if (_deaf || !_hosted()) return;
    final String encoded;
    try {
      encoded = jsonEncode(_readFrame());
    } catch (_) {
      return;
    }
    if (encoded == _last) return;
    _last = encoded;
    _lastAt = DateTime.now();
    sent++;
    _channel.invokeMethod<void>(ControlCenterWire.core, encoded).catchError((
      Object e,
    ) {
      if (e is MissingPluginException) _deaf = true;
    });
  }
}

CompanionInputs readCompanionInputs(Ref ref) {
  final settings = ref.read(extendedSettingsProvider);
  final capture = ref.read(voiceCaptureProvider);
  final tasks = ref.read(backgroundAgentQueueProvider).tasks;
  final now = DateTime.now();
  return CompanionInputs(
    on: settings.coreOnScreen,
    hands: settings.computerControl,
    speaking: ref.read(voiceOutputServiceProvider).isSpeaking,
    recording: capture == VoiceCaptureState.recording,
    transcribing: capture == VoiceCaptureState.transcribing,
    level: ref.read(ambientLevelProvider).valueOrNull ?? 0,
    chatBusy: ref.read(aiChatControllerProvider).isLoading,
    agentsRunning: tasks.where((t) => t.status == TaskStatus.running).length,
    needsYou: tasks.any((t) => t.status == TaskStatus.needsInput),
    justDone: tasks.any(
      (t) =>
          t.status == TaskStatus.completed &&
          t.completed &&
          companionIsNews(t.finishedAt, now),
    ),
    justFailed: tasks.any(
      (t) =>
          t.status == TaskStatus.failed && companionIsNews(t.finishedAt, now),
    ),
    caption: ref.read(companionCaptionProvider),
  );
}

/// The name of [mood] under her feet, in the app's language.
String companionLabelOf(AppLocalizations t, CompanionMood mood, int agents) =>
    switch (mood) {
      CompanionMood.idle => t.companionStateIdle,
      CompanionMood.listening => t.companionStateListening,
      CompanionMood.thinking => t.companionStateThinking,
      CompanionMood.speaking => t.companionStateSpeaking,
      CompanionMood.working => t.companionStateWorking(agents),
      CompanionMood.ask => t.companionStateAsk,
      CompanionMood.done => t.companionStateDone,
      CompanionMood.failed => t.companionStateFailed,
    };

final companionHostProvider = Provider<CompanionHost>((ref) {
  final host = CompanionHost(
    readFrame: () {
      final t = ref.read(appL10nProvider);
      final inputs = readCompanionInputs(ref);
      return companionFrameOf(
        inputs,
        labelOf: (mood) => companionLabelOf(t, mood, inputs.agentsRunning),
        agentsRoute: AppRoutes.agentRuns,
        menu: {
          'talk': t.companionMenuTalk,
          'chat': t.companionMenuChat,
          'agents': t.companionMenuAgents,
          'stop': t.companionMenuStop,
          'open': t.companionMenuOpen,
          'close': t.companionMenuClose,
        },
      );
    },
    hosted: () => ref.read(controlCenterHostProvider).hosted,
  );
  ref.onDispose(host.dispose);
  return host;
});

/// Eager-init, kept alive by the dashboard like the control center. Only
/// on Linux, never in a test.
final companionStartProvider = Provider<void>((ref) {
  if (!Platform.isLinux || Platform.environment['FLUTTER_TEST'] == 'true') {
    return;
  }
  final host = ref.read(companionHostProvider);
  void changed() => host.changed();
  ref.listen(
    extendedSettingsProvider.select((s) => (s.coreOnScreen, s.computerControl)),
    (_, _) => changed(),
  );
  ref.listen(voiceCaptureProvider, (_, _) => changed());
  ref.listen(ambientLevelProvider, (_, _) => changed());
  ref.listen(
    aiChatControllerProvider.select((s) => s.isLoading),
    (_, _) => changed(),
  );
  ref.listen(backgroundAgentQueueProvider, (_, _) => changed());
  ref.listen(companionCaptionProvider, (_, _) => changed());
  // What the ear heard you say goes in the bubble.
  ref.listen(ambientHeardProvider, (_, heard) {
    if (heard == null || !heard.addressed) return;
    ref.read(companionCaptionProvider.notifier).state = CompanionCaption(
      text: heard.transcript,
      from: CompanionSpeaker.you,
      at: heard.at,
    );
  });
  // What the Core says goes in the bubble, while it says it.
  ref.listen(companionSpeakingProvider, (_, said) {
    final phrase = said.valueOrNull;
    if (phrase != null) {
      ref.read(companionCaptionProvider.notifier).state = CompanionCaption(
        text: phrase,
        from: CompanionSpeaker.core,
        at: DateTime.now(),
      );
    }
    changed();
  });
  // The extension came (back): send the frame again.
  ref.listen(companionHostedProvider, (_, _) => host.rehost());
  host.start();
});

/// Bumped by the control center when the extension appears.
final companionHostedProvider = StateProvider<int>((ref) => 0);

/// Listen once, as Ctrl+M does, and answer aloud: a click on the Core.
Future<void> companionTalk(Ref ref) async {
  final capture = ref.read(voiceCaptureProvider.notifier);
  final result = await capture.toggle(toComposer: false);
  if (result != VoiceToggleResult.transcribed) return;
  final text = capture.lastTranscript;
  if (text == null || text.trim().isEmpty) return;
  ref.read(companionCaptionProvider.notifier).state = CompanionCaption(
    text: text,
    from: CompanionSpeaker.you,
    at: DateTime.now(),
  );
  // «Scorri giù», «scheda successiva», «premi ctrl+s»: with «Controllo del
  // PC» on, the hands do it at once, no model asked (instant_commands.dart).
  if (ref.read(extendedSettingsProvider).computerControl) {
    final done = await ref.read(instantCommandRunnerProvider).tryRun(text);
    if (done != null) {
      ref.read(companionCaptionProvider.notifier).state = CompanionCaption(
        text: done,
        from: CompanionSpeaker.core,
        at: DateTime.now(),
      );
      return;
    }
  }
  final said = await ref.read(voiceTranscriptHandlerProvider)(text);
  if (said.trim().isEmpty) return;
  // Spoken to the Core: it answers with its voice whatever the chat's
  // switch says, as the ear does when called by name.
  await ref.read(voiceOutputServiceProvider).speak(said);
}

/// Stop everything now: Super+Esc on the desktop, or «Ferma» in the
/// Core's menu.
Future<void> companionStop(Ref ref) async {
  ref.read(handsClientProvider).pause();
  final chat = ref.read(aiChatControllerProvider.notifier);
  if (chat.canStopReply) chat.stopReply();
  if (ref.read(aiChatControllerProvider).isLoading) chat.stopAgentTask();
  if (ref.read(voiceCaptureProvider) == VoiceCaptureState.recording) {
    await ref.read(voiceCaptureProvider.notifier).cancel();
  }
  await ref.read(voiceOutputServiceProvider).stop();
}

/// Show the app's window with the chat open.
void companionOpenChat(Ref ref) {
  const MethodChannel(
    ControlCenterWire.channel,
  ).invokeMethod<void>(ControlCenterWire.showMain).catchError((_) {});
  ref.read(chatOverlayRequestProvider.notifier).state++;
}
