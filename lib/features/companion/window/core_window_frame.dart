import 'dart:convert';

import '../companion_frame.dart';

/// The frame as the Core's own window reads it back (see
/// [companionFrameOf]). Anything missing or odd becomes its calm value: the
/// two ends are the same build, but a frame is still text.
class CoreFrame {
  final CompanionMood mood;
  final String label;
  final double level;
  final int agents;
  final bool hands;
  final bool ear;
  final int calls;
  final String? route;
  final String? caption;
  final bool captionFromYou;
  final Map<String, String> words;
  final List<CoreFrameNotice> notices;
  final List<({bool you, String text})> talk;
  final CoreFramePlace? place;

  const CoreFrame({
    this.mood = CompanionMood.idle,
    this.label = '',
    this.level = 0,
    this.agents = 0,
    this.hands = false,
    this.ear = false,
    this.calls = 0,
    this.route,
    this.caption,
    this.captionFromYou = false,
    this.words = const {},
    this.notices = const [],
    this.talk = const [],
    this.place,
  });

  String word(String id) => words[id] ?? '';

  /// Something «stop» can stop.
  bool get stoppable => const {
    CompanionMood.listening,
    CompanionMood.thinking,
    CompanionMood.speaking,
  }.contains(mood);

  /// Null: off, or not a frame of this version.
  static CoreFrame? parse(Object? raw) {
    if (raw is! String) return null;
    final Object? j;
    try {
      j = jsonDecode(raw);
    } on FormatException {
      return null;
    }
    if (j is! Map || j['v'] != kCompanionFrameVersion || j['on'] != true) {
      return null;
    }
    String? text(Object? v) => v is String && v.isNotEmpty ? v : null;
    final level = j['level'];
    final place = j['place'];
    return CoreFrame(
      mood: CompanionMood.values.asNameMap()[j['mood']] ?? CompanionMood.idle,
      label: text(j['label']) ?? '',
      level: level is num ? level.toDouble().clamp(0.0, 1.0) : 0,
      agents: j['agents'] is int ? j['agents'] as int : 0,
      hands: j['hands'] == true,
      ear: j['ear'] == true,
      calls: j['calls'] is int ? j['calls'] as int : 0,
      route: text(j['route']),
      caption: text(j['caption']),
      captionFromYou: j['from'] == CompanionSpeaker.you.name,
      words: {
        if (j['menu'] case final Map m)
          for (final e in m.entries)
            if (e.value is String) '${e.key}': e.value as String,
      },
      notices: [
        if (j['notices'] case final List all)
          for (final n in all)
            if (n is Map && text(n['id']) != null)
              CoreFrameNotice(
                id: n['id'] as String,
                kind: text(n['kind']) ?? '',
                head: text(n['head']) ?? '',
                title: text(n['title']) ?? '',
                detail: text(n['detail']) ?? '',
                act: text(n['act']) ?? '',
                request: text(n['request']),
                options: [
                  if (n['options'] case final List o) ...o.whereType<String>(),
                ],
                approve: CoreFrameApproval.of(n['approve']),
              ),
      ],
      talk: [
        if (j['talk'] case final List all)
          for (final l in all)
            if (l is Map && text(l['text']) != null)
              (you: l['you'] == true, text: l['text'] as String),
      ],
      place: place is Map ? CoreFramePlace.of(place) : null,
    );
  }
}

class CoreFrameNotice {
  final String id;
  final String kind;
  final String head;
  final String title;
  final String detail;
  final String act;

  /// Set only for a plain question, which may be answered here.
  final String? request;
  final List<String> options;

  /// Set only for an approval that may be decided here.
  final CoreFrameApproval? approve;

  const CoreFrameNotice({
    required this.id,
    required this.kind,
    required this.head,
    required this.title,
    required this.detail,
    required this.act,
    this.request,
    this.options = const [],
    this.approve,
  });

  bool get waits => kind == 'ask';
}

/// What the person says yes or no to, whole (see [CompanionApprovalWords]).
class CoreFrameApproval {
  final String request;
  final String title;
  final String text;
  final String note;
  final String yes;
  final String no;

  const CoreFrameApproval({
    required this.request,
    required this.title,
    required this.text,
    required this.note,
    required this.yes,
    required this.no,
  });

  /// A piece missing: nothing to decide here, the app has the card.
  static CoreFrameApproval? of(Object? raw) {
    if (raw is! Map) return null;
    String? text(String k) => raw[k] is String && (raw[k] as String).isNotEmpty
        ? raw[k] as String
        : null;
    final request = text('request');
    final title = text('title');
    final body = text('text');
    final yes = text('yes');
    final no = text('no');
    if (request == null ||
        title == null ||
        body == null ||
        yes == null ||
        no == null) {
      return null;
    }
    return CoreFrameApproval(
      request: request,
      title: title,
      text: body,
      note: text('note') ?? '',
      yes: yes,
      no: no,
    );
  }
}

/// How the person keeps the Core: its closed brain's centre from the corner
/// of the work area (null: never moved), open or closed, quiet or not.
class CoreFramePlace {
  final double? x;
  final double? y;
  final bool open;
  final bool quiet;

  const CoreFramePlace({this.x, this.y, this.open = false, this.quiet = false});

  static CoreFramePlace of(Map<Object?, Object?> j) {
    double? number(Object? v) =>
        v is num && v.isFinite && v.abs() < 1e5 ? v.toDouble() : null;
    return CoreFramePlace(
      x: number(j['x']),
      y: number(j['y']),
      open: j['open'] == true,
      quiet: j['quiet'] == true,
    );
  }

  Map<String, Object?> toJson() => {
    'x': x,
    'y': y,
    'open': open,
    'quiet': quiet,
  };
}
