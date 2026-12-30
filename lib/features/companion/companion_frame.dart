/// What the Core on the screen shows, decided by the app (spec
/// 2026-12-16-core-companion-design).
///
/// The Core is drawn by the GNOME extension (linux/gnome-extension, core.js),
/// inside the shell, in another language: it holds no rule of the app. Its
/// mood, how wide its rings open and the words in its bubble arrive here
/// already decided, as one small JSON object, the «frame».
library;

import 'core_notices.dart';
import 'core_talk.dart';

/// Raised when a field changes meaning: the extension hides the Core rather
/// than draw a frame it does not understand.
const kCompanionFrameVersion = 1;

/// Longer than this, a caption is a page: the bubble shows the start and
/// the chat has the rest.
const kCompanionCaptionMax = 180;

/// What the Core is doing, in the order it wins: a Core that speaks is
/// speaking even while agents work behind it.
enum CompanionMood {
  /// Nothing going on: it breathes slowly.
  idle,

  /// An agent has just finished its task.
  done,

  /// An agent has just stopped on an error.
  failed,

  /// Something needs the person (a card waits in the chat).
  ask,

  /// Agents or the chat are working.
  working,

  /// The model is writing an answer, or a phrase is being transcribed.
  thinking,

  /// The microphone hears a voice, or a capture is recording.
  listening,

  /// The Core's voice is playing.
  speaking,
}

/// Who said the words in the bubble.
enum CompanionSpeaker { you, core }

class CompanionCaption {
  final String text;
  final CompanionSpeaker from;
  final DateTime at;

  const CompanionCaption({
    required this.text,
    required this.from,
    required this.at,
  });
}

/// Everything the frame is made from, read by the host from the app.
class CompanionInputs {
  /// The person turned the Core on (Settings → Sistema → Estensioni).
  final bool on;

  /// The person turned on «Controllo del PC»: the Core shows a ring of
  /// another colour while its hands are free.
  final bool hands;

  final bool speaking;
  final bool recording;
  final bool transcribing;

  /// Loudness of the voice the ear hears now, 0..1.
  final double level;

  final bool chatBusy;
  final int agentsRunning;
  final bool needsYou;

  /// A card waits for a yes or a no: it wins over the chat that waits with
  /// it.
  final bool asked;

  /// An agent finished, or broke, less than [kCompanionNewsLife] ago.
  final bool justDone;
  final bool justFailed;
  final CompanionCaption? caption;

  /// What there is to tell, what waits first, and the last exchanges.
  final List<CoreNotice> notices;
  final List<CoreLine> talk;

  /// The always-on ear is open.
  final bool ear;

  /// How many times the app asked for her: a new number opens her panel.
  final int calls;

  /// Where the Core's own window was left (macOS and Windows); null where the
  /// desktop's shell remembers it by itself.
  final Map<String, Object?>? place;

  const CompanionInputs({
    this.on = false,
    this.hands = false,
    this.speaking = false,
    this.recording = false,
    this.transcribing = false,
    this.level = 0,
    this.chatBusy = false,
    this.agentsRunning = 0,
    this.needsYou = false,
    this.asked = false,
    this.justDone = false,
    this.justFailed = false,
    this.caption,
    this.notices = const [],
    this.talk = const [],
    this.ear = false,
    this.calls = 0,
    this.place,
  });
}

/// A voice under this is the room, not someone talking.
const kCompanionVoiceFloor = 0.06;

/// How long the bubble stays after the words were said.
const kCompanionCaptionLife = Duration(seconds: 12);

/// How long the end of a task stays on her face.
const kCompanionNewsLife = Duration(seconds: 10);

/// Whether something that ended at [at] is still news.
bool companionIsNews(DateTime? at, DateTime now) =>
    at != null && now.difference(at).abs() < kCompanionNewsLife;

CompanionMood companionMoodOf(CompanionInputs x) {
  if (x.speaking) return CompanionMood.speaking;
  if (x.recording || x.level >= kCompanionVoiceFloor) {
    return CompanionMood.listening;
  }
  if (x.asked) return CompanionMood.ask;
  if (x.transcribing || x.chatBusy) return CompanionMood.thinking;
  if (x.needsYou) return CompanionMood.ask;
  // The end of a task is told even while other agents go on.
  if (x.justFailed) return CompanionMood.failed;
  if (x.justDone) return CompanionMood.done;
  if (x.agentsRunning > 0) return CompanionMood.working;
  return CompanionMood.idle;
}

/// The frame the extension draws. Off: `{v, on: false}` and nothing else,
/// so not even a stale caption crosses the bus.
///
/// [menu] holds the words of the Core's menu and buttons (`talk`, `chat`,
/// `agents`, `stop`, `open`, `close`) and [labelOf] the name of a mood, in
/// the app's language: the extension has none of its own. [agentsRoute] is
/// the page where the agents are: the frame carries it only when she has
/// something to show there.
Map<String, Object?> companionFrameOf(
  CompanionInputs x, {
  DateTime? now,
  Map<String, String> menu = const {},
  String Function(CompanionMood mood)? labelOf,
  String? agentsRoute,
  CompanionNoticeWords Function(CoreNotice notice)? wordsOf,
}) {
  if (!x.on) return {'v': kCompanionFrameVersion, 'on': false};
  final at = now ?? DateTime.now();
  final caption = x.caption;
  final mood = companionMoodOf(x);
  final fresh =
      caption != null &&
      caption.text.trim().isNotEmpty &&
      at.difference(caption.at) < kCompanionCaptionLife;
  return {
    'v': kCompanionFrameVersion,
    'on': true,
    'mood': mood.name,
    'label': labelOf?.call(mood),
    'agents': x.agentsRunning,
    'route': switch (mood) {
      CompanionMood.ask ||
      CompanionMood.working ||
      CompanionMood.done ||
      CompanionMood.failed => agentsRoute,
      _ => null,
    },
    // Two decimals: the rings cannot show more, and a frame that differs
    // only in the third is not sent again.
    'level': (x.level.clamp(0.0, 1.0) * 100).round() / 100,
    'caption': fresh ? companionCaptionText(caption.text) : null,
    'from': fresh ? caption.from.name : null,
    'hands': x.hands,
    'menu': menu,
    'ear': x.ear,
    'calls': x.calls,
    'place': ?x.place,
    'notices': [
      for (final n in x.notices)
        {
          'id': n.id,
          'kind': n.kind.name,
          ...?wordsOf?.call(n).toJson(),
          // Only what the Core may answer itself; the rest opens the app.
          if (n.requestId != null && n.approval == null) ...{
            'request': n.requestId,
            'options': n.options,
          },
          // Its own key: an extension that does not know it leaves the
          // button that opens the app.
          if (n.requestId != null && n.approval != null)
            'approve': {
              'request': n.requestId,
              ...?wordsOf?.call(n).approve?.toJson(),
            },
        },
    ],
    'talk': [
      for (final l in x.talk) {'you': l.you, 'text': l.text},
    ],
  };
}

/// An approval as the Core shows it. [title] and [text] are what the person
/// says yes to: the answer comes back with them, and they must be the same
/// (companion_host.dart, companionDecide).
class CompanionApprovalWords {
  final String title;
  final String text;
  final String note;
  final String yes;
  final String no;

  const CompanionApprovalWords({
    required this.title,
    required this.text,
    required this.note,
    required this.yes,
    required this.no,
  });

  Map<String, Object?> toJson() => {
    'title': title,
    'text': text,
    'note': note,
    'yes': yes,
    'no': no,
  };
}

/// A notice in the app's language: the head («Finito · Sito · 14:32»), the
/// title, a line of detail and what its button says.
class CompanionNoticeWords {
  final String head;
  final String title;
  final String detail;
  final String act;
  final CompanionApprovalWords? approve;

  const CompanionNoticeWords({
    required this.head,
    required this.title,
    required this.detail,
    required this.act,
    this.approve,
  });

  Map<String, Object?> toJson() => {
    'head': head,
    'title': title,
    'detail': detail,
    'act': act,
  };
}

/// [text] as the bubble shows it: one paragraph, no markdown furniture,
/// at most [kCompanionCaptionMax] characters.
String companionCaptionText(String text) {
  var t = text.replaceAll(RegExp(r'```[\s\S]*?```'), ' … ');
  t = t.replaceAll(RegExp(r'[*_#>`|]'), ' ');
  t = t.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (t.length <= kCompanionCaptionMax) return t;
  return '${t.substring(0, kCompanionCaptionMax - 1).trimRight()}…';
}
