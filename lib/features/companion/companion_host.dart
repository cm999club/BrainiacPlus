import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/l10n.dart' show AppLocalizations, appL10nProvider;
import '../../core/services/notification_service.dart' show navigatorKey;
import '../../core/services/voice_input_service.dart' show VoiceCaptureState;
import '../../routes/app_routes.dart';
import '../ai_assistant/controllers/ai_chat_controller.dart'
    show activeProjectProvider, aiChatControllerProvider;
import '../ai_assistant/controllers/ambient_listening_provider.dart';
import '../ai_assistant/controllers/background_agents_provider.dart';
import '../ai_assistant/controllers/chat_scope.dart'
    show chatTaskRunningProvider;
import '../ai_assistant/controllers/chat_sessions_controller.dart';
import '../ai_assistant/controllers/interaction_broker_provider.dart';
import '../ai_assistant/controllers/voice_capture_controller.dart';
import '../ai_assistant/models/background_task.dart';
import '../ai_assistant/models/interaction.dart';
import '../ai_assistant/widgets/chat/ai_chat_panel.dart'
    show voiceOutputServiceProvider;
import '../dashboard/control_center/control_center_host.dart'
    show controlCenterHostProvider;
import '../dashboard/controllers/chat_overlay_request_provider.dart';
import '../settings/providers/extended_settings_provider.dart';
import '../voice/voice_key.dart' show voiceTranscriptHandlerProvider;
import '../ai_assistant/services/outgoing_scrub.dart';
import '../dashboard/control_center/control_center_wire.dart';
import 'companion_frame.dart';
import 'core_notices.dart';
import 'core_providers.dart';
import 'core_talk.dart';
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

  /// Something the frame is made of changed. [atMost]: a longer pace for
  /// what comes in a stream, as the words of an answer.
  void changed({Duration? atMost}) {
    if (_pending != null) return;
    final wait = (atMost ?? minGap) - DateTime.now().difference(_lastAt);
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
  final chat = ref.read(aiChatControllerProvider);
  final now = DateTime.now();
  return CompanionInputs(
    on: settings.coreOnScreen,
    hands: settings.computerControl,
    speaking: ref.read(voiceOutputServiceProvider).isSpeaking,
    recording: capture == VoiceCaptureState.recording,
    transcribing: capture == VoiceCaptureState.transcribing,
    level: ref.read(ambientLevelProvider).valueOrNull ?? 0,
    chatBusy: chat.isLoading,
    agentsRunning: tasks.where((t) => t.status == TaskStatus.running).length,
    needsYou: tasks.any((t) => t.status == TaskStatus.needsInput),
    asked: ref
        .read(coreNoticesProvider)
        .any((n) => n.target == CoreNoticeTarget.chat && n.waits),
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
    notices: ref.read(coreNoticesProvider),
    talk: [
      for (final l in coreTalkOf(chat.messages, running: chat.isLoading))
        CoreLine(you: l.you, text: _outside(l.text)),
    ],
    ear: ref.read(ambientListeningProvider) != AmbientState.off,
    calls: ref.read(coreCallsProvider),
    place: coreHasOwnWindow ? ref.read(corePlaceProvider) : null,
  );
}

/// How many times the app asked for the Core (see [callCore]).
final coreCallsProvider = StateProvider<int>((ref) => 0);

/// Bring the Core up, open and ready to be written to: the button that took
/// its place in the app. False when there is none out there to call.
bool callCore(T Function<T>(ProviderListenable<T>) read) {
  if (!read(coreOutsideProvider)) return false;
  read(coreCallsProvider.notifier).state++;
  return true;
}

/// [n] in the app's language.
CompanionNoticeWords companionNoticeWords(AppLocalizations t, CoreNotice n) {
  final at = n.at;
  final project = n.projectPath;
  final approval = n.approval;
  return CompanionNoticeWords(
    head: [
      t.coreNoticeKind(n.kind.name),
      if (project != null && project.isNotEmpty) projectNameOf(project),
      if (at != null)
        '${at.hour.toString().padLeft(2, '0')}:'
            '${at.minute.toString().padLeft(2, '0')}',
    ].join(' · '),
    title: n.kind == CoreNoticeKind.update
        ? t.coreNoticeUpdate(n.detail ?? '')
        : _outside(n.title),
    detail: n.kind == CoreNoticeKind.update || approval != null
        ? ''
        : _outside(companionCaptionText(n.detail ?? '')),
    act: approval != null
        ? t.coreSeeInApp
        : n.waits
        ? t.coreDecide
        : t.coreSee,
    approve: approval == null
        ? null
        : CompanionApprovalWords(
            title: n.title,
            text: approval.text,
            note: [
              if (approval.askedBy case final job?)
                t.coreAskedBy(_outside(job)),
              if (approval.note.isNotEmpty) _outside(approval.note),
            ].join('\n'),
            yes: approval.subject == InteractionSubject.whatsapp
                ? t.pqWaSend
                : t.interactionAllowOnce,
            no: approval.subject == InteractionSubject.whatsapp
                ? t.pqWaDeny
                : t.interactionDeny,
          ),
  );
}

/// Words that leave the app for the desktop: without secrets, like every
/// other way out (rules/segreti-in-uscita.md). The same few texts come back
/// at every frame, so what they became is kept.
String _outside(String text) {
  final known = _scrubbed[text];
  if (known != null) return known;
  if (_scrubbed.length > 200) _scrubbed.clear();
  return _scrubbed[text] = scrubSecretValues(text);
}

final _scrubbed = <String, String>{};

/// The words of the Core's menu, buttons and panel.
Map<String, String> companionWords(AppLocalizations t, int unread) => {
  'talk': t.companionMenuTalk,
  'chat': t.companionMenuChat,
  'agents': t.companionMenuAgents,
  'stop': t.companionMenuStop,
  'open': t.companionMenuOpen,
  'close': t.companionMenuClose,
  'notices': t.coreNoticesTitle,
  'with': t.coreTalkTitle,
  'waiting': t.coreWaiting,
  'news': t.coreNews,
  'none': t.coreNoNotices,
  'silence': t.coreNoTalk,
  'readAll': t.coreReadAll,
  'read': t.coreMarkRead,
  'later': t.coreLater,
  'unread': unread == 0 ? '' : t.coreUnread(unread),
  'hint': t.coreWriteHint,
  'send': t.coreSend,
  'project': t.coreCreateProject,
  'newChat': t.coreCreateChat,
  'work': t.coreAgents,
  'mute': t.coreMute,
  'unmute': t.coreUnmute,
  'ear': t.coreEarOpen,
  'earOff': t.coreEarClose,
};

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
        wordsOf: (n) => companionNoticeWords(t, n),
        menu: companionWords(t, inputs.notices.length),
      );
    },
    hosted: () => ref.read(controlCenterHostProvider).hosted,
  );
  ref.onDispose(host.dispose);
  return host;
});

/// Eager-init, kept alive by the dashboard like the control center: on
/// Linux for the GNOME extension, on macOS and Windows for the Core's own
/// window. Never on the phones, never in a test.
final companionStartProvider = Provider<void>((ref) {
  if (!(Platform.isLinux || coreHasOwnWindow) ||
      Platform.environment['FLUTTER_TEST'] == 'true') {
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
  ref.listen(
    aiChatControllerProvider.select((s) => s.messages),
    (_, _) => host.changed(atMost: const Duration(milliseconds: 300)),
  );
  ref.listen(coreNoticesProvider, (_, _) => changed());
  ref.listen(coreCallsProvider, (_, _) => changed());
  if (coreHasOwnWindow) {
    ref.listen(corePlaceProvider, (_, _) => changed());
  }
  ref.listen(ambientListeningProvider, (_, _) => changed());
  // While the Core is out there it shows what waits: a question asked with
  // no chat on the screen has someone who sees it.
  final broker = ref.read(interactionBrokerProvider);
  var watching = false;
  void watch(bool outside) {
    if (outside == watching) return;
    watching = outside;
    outside ? broker.addViewer() : broker.removeViewer();
  }

  ref.listen(
    coreOutsideProvider,
    (_, outside) => watch(outside),
    fireImmediately: true,
  );
  ref.onDispose(() => watch(false));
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

/// Bring the app's window in front.
void companionShowApp() {
  const MethodChannel(
    ControlCenterWire.channel,
  ).invokeMethod<void>(ControlCenterWire.showMain).catchError((_) {});
}

/// Show the app's window with the chat open.
void companionOpenChat(Ref ref) {
  companionShowApp();
  ref.read(chatOverlayRequestProvider.notifier).state++;
}

/// What was written to the Core: the same road as what is said to it (the
/// commands of the screen, then the chat), but answered in writing.
Future<void> companionSay(Ref ref, String text) async {
  final words = text.trim();
  if (words.isEmpty) return;
  final said = await ref.read(voiceTranscriptHandlerProvider)(words);
  if (said.trim().isEmpty) return;
  ref.read(companionCaptionProvider.notifier).state = CompanionCaption(
    text: said,
    from: CompanionSpeaker.core,
    at: DateTime.now(),
  );
}

/// Answer the question [request] with [option], one of its own. Checked here
/// again and not only when it was shown: the ask crosses the session bus.
void companionAnswer(Ref ref, String request, String option) {
  final broker = ref.read(interactionBrokerProvider);
  for (final r in broker.pending) {
    if (r.id != request || !answerableHere(r)) continue;
    final question = r.questions.single;
    if (!question.options.any((o) => o.label == option)) return;
    broker.answer(
      r.id,
      InteractionAnswer(
        choices: {
          question.question: [option],
        },
      ),
    );
    return;
  }
}

/// A click on one of the two buttons of an approval, with the words the
/// person had in front of them.
class CoreVerdict {
  final String request;
  final bool yes;
  final String title;
  final String text;

  const CoreVerdict({
    required this.request,
    required this.yes,
    required this.title,
    required this.text,
  });

  static CoreVerdict? of(Map<Object?, Object?> j) =>
      j['request'] is String &&
          j['yes'] is bool &&
          j['title'] is String &&
          j['text'] is String
      ? CoreVerdict(
          request: j['request']! as String,
          yes: j['yes']! as bool,
          title: j['title']! as String,
          text: j['text']! as String,
        )
      : null;
}

/// Decide an approval from the Core. A yes counts only for what was read:
/// the title and the text the person had in front of them are compared with
/// what waits now.
void companionDecide(Ref ref, CoreVerdict verdict) {
  final broker = ref.read(interactionBrokerProvider);
  for (final r in broker.pending) {
    if (r.id != verdict.request) continue;
    final here = approvalHere(
      r,
      isClean: (text) => scrubSecretValues(text) == text,
    );
    if (here == null) return;
    if (verdict.yes &&
        (verdict.title != r.title || verdict.text != here.text)) {
      return;
    }
    broker.answer(
      r.id,
      InteractionAnswer(
        approval: verdict.yes ? ApprovalScope.once : ApprovalScope.never,
      ),
    );
    return;
  }
}

/// «A button was pressed» on [args]. From the Core's own window (macOS and
/// Windows) it comes with the answer: the channel is inside the app. On
/// Linux it came over the session bus, where anyone can speak, so it is only
/// a nudge: the app goes and asks the desktop's shell what was pressed.
Future<void> companionVerdict(Ref ref, Map<Object?, Object?> args) async {
  if (coreHasOwnWindow) {
    if (CoreVerdict.of(args) case final v?) companionDecide(ref, v);
    return;
  }
  final request = args['request'];
  if (request is! String || request.isEmpty) return;
  final told = await ref.read(coreVerdictReaderProvider)(request);
  final verdict = told == null ? null : CoreVerdict.of(told);
  if (verdict != null && verdict.request == request) {
    companionDecide(ref, verdict);
  }
}

/// Show in the app what the notice [id] is about, and count it as read.
void companionOpenNotice(Ref ref, String id) {
  final notice = ref
      .read(coreNoticesProvider)
      .where((n) => n.id == id)
      .firstOrNull;
  if (notice == null) return;
  if (!notice.waits) ref.read(coreSeenProvider.notifier).read([id]);
  switch (notice.target) {
    case CoreNoticeTarget.chat:
      companionOpenChat(ref);
    case CoreNoticeTarget.agents:
      companionShowApp();
      navigatorKey.currentState?.pushNamed(AppRoutes.agentRuns);
    case CoreNoticeTarget.updates:
      companionShowApp();
      navigatorKey.currentState?.pushNamed(AppRoutes.settingsSystem);
  }
}

/// A new conversation where the app is, with the chat open on it.
Future<void> companionNewChat(Ref ref) async {
  final scope = ref.read(activeProjectProvider);
  // A run keeps its own conversation: the chat's header refuses it too.
  if (!ref.read(chatTaskRunningProvider)) {
    await ref.read(chatSessionsProvider(scope).notifier).newSession();
  }
  companionOpenChat(ref);
}
