/// The boxes of the chat as a phone reads them. Android draws with the same
/// widgets as the computer and only needs the arguments of each call
/// ([messageArgsJson]); the iPhone has its own drawing, so it gets the
/// content already read ([messageBoxesJson]) and only words it. Pure of
/// widgets.
library;

import 'dart:convert';
import 'dart:math' show max;

import '../../../core/google/google_product.dart';
import '../../../core/google/google_remote_mcp.dart';
import '../../../core/google/google_workspace.dart';
import '../../ai_assistant/models/agent_tool_call.dart';
import '../../ai_assistant/models/ai_message.dart';
import '../../ai_assistant/models/tool_outcome.dart';
import '../../ai_assistant/services/agent_turn.dart';
import '../../ai_assistant/services/outgoing_scrub.dart';
import '../../ai_assistant/tool_boxes/app_results.dart';
import '../../connections/google/results/google_box_parts.dart'
    show GoogleSource;
import '../../connections/google/results/google_result.dart';
import '../../connections/google/results/google_tool_presenter.dart';

/// Rows a box carries at most: a phone shows the first ones, and says when
/// there are more.
const kPhoneBoxRows = 30;
const _maxColumns = 12;
const _maxCell = 300;
const _maxText = 1500;

/// If [o] is a call whose answer has a box: only then its arguments leave
/// the computer. Those of any other server stay here.
bool _hasBox(ToolOutcome o) =>
    o.server == kGoogleMcpServerName ||
    GoogleRemoteService.values.any((s) => s.server == o.server) ||
    isDatabaseOutcome(o) ||
    const {
      ToolType.whatsapp,
      ToolType.instagram,
      ToolType.search,
      ToolType.github,
    }.contains(o.tool);

/// The calls of step [m] with a box, their arguments free of secrets. Empty
/// for any other message.
List<ToolOutcome> _boxed(AiMessage m) {
  if (m.agentId != 'action' || m.isError) return const [];
  final outcomes = parseAgentStep(m).outcomes;
  if (!outcomes.any(_hasBox)) return const [];
  return [
    for (final o in outcomes)
      _hasBox(o)
          ? o.withArgs(_scrub(o.args) as Map<String, Object?>)
          : o.withArgs(const {}),
  ];
}

Object? _scrub(Object? v) => switch (v) {
  String() => scrubOutgoing(v),
  List() => [for (final e in v) _scrub(e)],
  Map() => <String, Object?>{
    for (final e in v.entries) '${e.key}': _scrub(e.value),
  },
  _ => v,
};

/// The arguments of the calls of [m], one for each of its results; null when
/// no box needs them.
List<Map<String, Object?>>? messageArgsJson(AiMessage m) {
  final args = [for (final o in _boxed(m)) o.args];
  return args.every((a) => a.isEmpty) ? null : args;
}

/// The boxes of [m], in the order of its results; null when there are none.
List<Map<String, Object?>>? messageBoxesJson(AiMessage m) {
  final boxes = [
    for (final o in _boxed(m))
      if (o.ok && _hasBox(o)) ?_box(o),
  ];
  return boxes.isEmpty ? null : boxes;
}

/// The same call made again has the same key: the phone keeps the last
/// answer, as the chat of the computer does.
String _key(ToolOutcome o) {
  var h = 0x811c9dc5;
  final call =
      '${o.tool.name}|${o.server}|${o.name}|${o.target}|${jsonEncode(o.args)}';
  for (final b in utf8.encode(call)) {
    h = ((h ^ b) * 0x01000193) & 0xffffffff;
  }
  return h.toRadixString(16);
}

Map<String, Object?>? _box(ToolOutcome o) {
  if (GoogleToolPresenter.sourceOf(o) case final source?) {
    final result = GoogleToolPresenter.resultOf(o);
    return result == null ? null : {'key': _key(o), ..._google(source, result)};
  }
  final result = readAppResult(o);
  return result == null ? null : {'key': _key(o), ..._app(result)};
}

String _clip(String s, [int max = _maxCell]) =>
    s.length <= max ? s : '${s.substring(0, max)}…';

String _two(int n) => n.toString().padLeft(2, '0');

/// «2026-12-27» or «2026-12-27T11:00»: a clock as it is written, with no
/// zone to move it by.
String _stamp(DateTime at) {
  final d = at.isUtc ? at.toLocal() : at;
  return '${_day(d)}T${_two(d.hour)}:${_two(d.minute)}';
}

String _day(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';

String _moment(GoogleMoment m) => m.allDay
    ? _day(m.day)
    : '${_day(m.day)}T${_two(m.hour!)}:${_two(m.minute!)}';

/// One line of a box. [facts]: small truths with an icon, `kind` → value;
/// the phone words those that are a number.
Map<String, Object?> _row(
  String? title, {
  String? detail,
  String? note,
  String? at,
  String? until,
  String? mark,
  Uri? link,
  ({String kind, Uri link})? action,
  Map<String, Object?> facts = const {},
  List<String> flags = const [],
}) => {
  if (title != null) 'title': _clip(title),
  if (detail != null && detail.isNotEmpty) 'detail': _clip(detail),
  if (note != null && note.isNotEmpty) 'note': _clip(note, 600),
  'at': ?at,
  'until': ?until,
  'mark': ?mark,
  if (link != null) 'link': '$link',
  if (action != null) 'action': {'kind': action.kind, 'link': '${action.link}'},
  if (facts.isNotEmpty)
    'facts': [
      for (final e in facts.entries) {'kind': e.key, 'value': '${e.value}'},
    ],
  if (flags.isNotEmpty) 'flags': flags,
};

Map<String, Object?> _rows(Iterable<Map<String, Object?>> all) {
  final rows = all.toList();
  return {
    'count': rows.length,
    'rows': rows.take(kPhoneBoxRows).toList(),
    if (rows.length > kPhoneBoxRows) 'more': true,
  };
}

Map<String, Object?> _table(
  List<String> columns,
  List<List<String>> rows,
  Set<int> numeric,
) => {
  'count': rows.length,
  'table': {
    'columns': [for (final c in columns.take(_maxColumns)) _clip(c, 80)],
    'rows': [
      for (final r in rows.take(kPhoneBoxRows))
        [for (final c in r.take(_maxColumns)) _clip(c)],
    ],
    'numeric': [
      for (final n in numeric)
        if (n < _maxColumns) n,
    ],
  },
  if (rows.length > kPhoneBoxRows || columns.length > _maxColumns) 'more': true,
};

Map<String, Object?> _google(GoogleSource source, GoogleResult r) {
  final product = r is GoogleDocument
      ? switch (r.kind) {
          GoogleFileKind.doc => GoogleProduct.docs,
          GoogleFileKind.sheet => GoogleProduct.sheets,
          GoogleFileKind.slides => GoogleProduct.slides,
          GoogleFileKind.form => GoogleProduct.forms,
          _ => source.product,
        }
      : source.product;
  return {
    'source': source.name,
    'icon': product.asset.split('/').last.split('.').first,
    ..._googleBody(r),
    if (r.more) 'more': true,
    if (r.link != null) 'link': '${r.link}',
  };
}

Map<String, Object?> _mail(GoogleMail m, {bool thread = false}) => _row(
  mailName(m.from),
  detail: thread ? null : m.subject ?? '',
  note: m.text,
  at: m.date == null ? null : _stamp(m.date!),
  mark: 'person',
  link: m.link,
  flags: [if (m.unread) 'unread'],
  facts: {
    if (m.attachments.isNotEmpty)
      'attachment': m.attachments
          .map((a) => '${a.name} · ${a.size}')
          .take(4)
          .join('\n'),
  },
);

Map<String, Object?> _googleBody(GoogleResult result) => switch (result) {
  final GoogleEvents r => {
    'kind': 'events',
    ..._rows([
      for (final e in r.events)
        _row(
          e.title,
          at: _moment(e.start),
          until: switch (e.end) {
            null => null,
            final end => end.allDay ? _day(e.lastDay) : _moment(end),
          },
          link: e.link,
          action: e.meet == null || e.cancelled
              ? null
              : (kind: 'meet', link: e.meet!),
          flags: [if (e.cancelled) 'cancelled'],
          facts: {'place': ?e.place, if (e.guests > 1) 'guests': e.guests},
        ),
    ]),
  },
  final GoogleBusy r => {
    'kind': 'busy',
    ..._rows([
      for (final c in r.calendars)
        if (c.busy.isEmpty)
          _row(c.name, flags: ['free'])
        else
          for (final (from, to) in c.busy)
            _row(c.name, at: _moment(from), until: _moment(to)),
    ]),
  },
  final GoogleMails r => {
    'kind': 'mails',
    'title': ?r.subject,
    ..._rows([for (final m in r.mails) _mail(m, thread: r.subject != null)]),
  },
  final GoogleLetter r => {
    'kind': 'mail',
    'title': r.mail.subject ?? '',
    ..._rows([
      {
        ..._mail(r.mail, thread: true)..remove('note'),
        if (r.mail.to != null) 'detail': _clip(mailName(r.mail.to)),
      },
    ]),
    if (r.mail.text case final s?) 'text': _clip(s, _maxText),
  },
  final GoogleFiles r => {
    'kind': 'files',
    ..._rows([
      for (final f in r.files)
        _row(
          f.name,
          at: f.modified == null ? null : _stamp(f.modified!),
          mark: f.kind.name,
          link: f.link,
          facts: {'size': ?f.bytes},
          flags: [if (f.shared) 'shared'],
        ),
    ]),
  },
  final GoogleDocument r => {
    'kind': 'document',
    'title': r.name,
    if (r.text.isNotEmpty) 'text': _clip(r.text, _maxText),
  },
  final GoogleTable r => {
    'kind': r.columns.first == '@who' ? 'answers' : 'table',
    'title': ?r.title,
    ..._table(r.columns, r.rows, r.numeric),
    'count': ?r.total,
  },
  final GoogleDeck r => {
    'kind': 'slides',
    'title': r.title,
    ..._rows([
      for (final s in r.slides) _row(s.title ?? '', mark: '${s.number}'),
    ]),
    'count': r.total,
  },
  final GoogleForm r => {
    'kind': 'form',
    'title': r.title,
    if (r.description != null) 'text': _clip(r.description!, _maxText),
    ..._rows([
      for (final (i, q) in r.questions.indexed)
        _row(q.title, mark: '${i + 1}', flags: [if (q.required) 'required']),
    ]),
    if (r.answerLink != null)
      'action': {'kind': 'fill', 'link': '${r.answerLink}'},
  },
  final GoogleTasks r => {
    'kind': 'tasks',
    ..._rows([
      for (final t in r.tasks)
        _row(
          t.title,
          note: t.notes,
          at: t.due == null ? null : _day(t.due!),
          flags: [if (t.done) 'done', if (t.sub) 'sub'],
        ),
    ]),
    'count': r.tasks.where((t) => !t.done).length,
  },
  final GooglePeople r => {
    'kind': 'people',
    ..._rows([
      for (final p in r.people)
        _row(
          p.name,
          detail: p.work
              ?.replaceFirst(RegExp('^at '), '')
              .replaceFirst(' at ', ' · '),
          note: [...p.emails, ...p.phones].join('\n'),
          mark: 'person',
        ),
    ]),
  },
  final GoogleDone r => {
    'kind': 'done',
    'change': r.change.name,
    if (r.title != null || r.detail != null || r.start != null)
      ..._rows([
        _row(
          r.title,
          detail: r.detail,
          at: r.start == null ? null : _moment(r.start!),
          until: r.end == null || r.end!.allDay ? null : _moment(r.end!),
        ),
      ]),
  },
  final GooglePlaces r => {
    'kind': 'places',
    ..._rows([
      for (final (i, p) in r.places.indexed)
        _row(
          p.name ?? '',
          detail: p.about,
          mark: '${i + 1}',
          link: p.link,
          action: p.directions == null
              ? null
              : (kind: 'directions', link: p.directions!),
        ),
    ]),
  },
  final GoogleRoutes r => {
    'kind': 'route',
    'title': ?r.to,
    ..._rows([
      if (r.from case final from?) _row(null, facts: {'from': from}),
      for (final x in r.routes)
        _row(null, facts: {'seconds': x.time.inSeconds, 'meters': x.meters}),
    ]),
  },
  final GoogleWeather r => {
    'kind': 'weather',
    'title': ?r.place,
    'text': ?r.sky,
    ..._rows([
      _row(
        null,
        facts: {
          'now': ?_round(r.now ?? r.max),
          'min': ?_round(r.min),
          'max': ?_round(r.max),
          'feels': ?_round(r.feels),
          'rain': ?r.rain,
          'humidity': ?r.humidity,
          'wind': ?r.wind,
        },
        flags: [if (r.fahrenheit) 'fahrenheit'],
      ),
    ]),
  },
  final GoogleRun r => {
    'kind': 'code',
    if (r.output.isNotEmpty)
      // The last lines are the result.
      'text': r.output.length <= _maxText
          ? r.output
          : '…${r.output.substring(r.output.length - _maxText)}',
    if (r.error != null) 'error': _clip(r.error!, 600),
  },
  final GoogleRows r => {
    'kind': 'results',
    ..._rows([
      for (final x in r.rows) _row(x.title, detail: x.detail, link: x.link),
    ]),
  },
};

int? _round(double? v) => v?.round();

Map<String, Object?> _app(AppResult result) => switch (result) {
  final WaChats r => {
    ..._whatsapp,
    'kind': 'chats',
    ..._rows([
      for (final c in r.chats)
        _row(
          c.name,
          detail: c.last,
          at: c.at == null ? null : _stamp(c.at!),
          mark: 'person',
          link: c.link,
          facts: {if (c.unread > 0) 'unread': c.unread},
          flags: [if (c.group) 'group'],
        ),
    ]),
  },
  final WaConversation r => {
    ..._whatsapp,
    'kind': 'conversation',
    'title': r.name,
    // The latest ones, the oldest first: what matters is how it ends.
    'count': r.messages.length,
    'rows': [
      for (final m in r.messages.skip(
        max(0, r.messages.length - kPhoneBoxRows),
      ))
        _row(
          r.group ? m.author : null,
          note: m.text,
          at: m.at == null ? null : _stamp(m.at!),
          flags: [if (m.mine) 'mine'],
        ),
    ],
  },
  final WaOutgoing r => {
    ..._whatsapp,
    'kind': 'message',
    'title': r.name,
    'change': r.how.name,
    if (r.text != null) 'text': _clip(r.text!, _maxText),
    if (r.at != null) 'at': _stamp(r.at!),
  },
  final IgPublished r => {
    ..._instagram,
    'kind': 'done',
    'change': 'published',
    'link': '${r.opens}',
    ..._rows([
      _row(
        '@${r.account}',
        detail: r.text,
        facts: {
          r.story ? 'story' : 'reel': r.file,
          if (r.collaborators.isNotEmpty)
            'with': [for (final c in r.collaborators) '@$c'].join(', '),
        },
      ),
    ]),
    if (r.captionLost) 'flags': ['captionLost'],
  },
  final IgPosts r => {
    ..._instagram,
    'kind': 'results',
    'title': '@${r.account}',
    'link': '${r.profile}',
    ..._rows([
      for (final p in r.posts)
        _row(
          p.reel ? 'Reel' : 'Post',
          detail: p.text,
          at: p.at == null ? null : _stamp(p.at!),
          link: p.link,
          facts: {'likes': ?p.likes, 'comments': ?p.comments},
        ),
    ]),
  },
  final DbMigration r => {
    'source': 'Supabase',
    'icon': 'supabase',
    'kind': 'migration',
    'title': r.name,
    ..._rows([
      for (final c in r.changes)
        _row(
          c.name,
          mark: c.does.name,
          facts: {'what': c.what, 'table': ?c.of, 'columns': ?c.count},
        ),
    ]),
    'count': r.total,
    if (r.losesData) 'flags': ['losesData'],
  },
  final DbRows r => {
    'source': r.label,
    'icon': r.server.toLowerCase().contains('supabase')
        ? 'supabase'
        : 'database',
    'kind': r.tables ? 'tables' : 'table',
    ..._table(r.columns, r.rows, r.numeric),
    if (r.cut) 'more': true,
  },
  final WebHits r => {
    'source': '',
    'icon': 'web',
    'kind': 'web',
    'title': r.query,
    ..._rows([
      for (final h in r.hits)
        _row(h.title, detail: h.site, note: h.about, link: h.url),
    ]),
  },
  // The kind stays `github`, which the phones know for «put online».
  final PublishDone r => {
    'source': r.where,
    'icon': r.service.name,
    'kind': 'github',
    'title': r.repo,
    'change': r.published ? 'published' : 'pushed',
    if (r.link != null) 'link': '${r.link}',
    ..._rows([
      _row(
        null,
        facts: {
          'branch': r.branch,
          'commits': r.commits,
          'visibility': ?r.visibility?.name,
        },
      ),
    ]),
  },
};

const _whatsapp = {'source': 'WhatsApp', 'icon': 'whatsapp'};
const _instagram = {'source': 'Instagram', 'icon': 'instagram'};
