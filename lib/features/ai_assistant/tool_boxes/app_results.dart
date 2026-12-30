/// What the app's own tools answered, read back from their text: the shapes
/// the boxes of the chat draw, on the computer and on the phones. Pure Dart.
/// A text that is not understood gives null, and the step's line stays.
library;

import 'dart:convert';

import '../../../core/git_hosts/git_host.dart' show RepoVisibility;
import '../../../core/services/service_logo.dart';
import '../../../core/supabase/sql_changes.dart';
import '../models/agent_tool_call.dart';
import '../models/tool_outcome.dart';
import '../services/instagram_tool.dart' show InstagramAsk;

sealed class AppResult {
  const AppResult();
}

// ---------------------------------------------------------------- WhatsApp

class WaChatLine {
  const WaChatLine({
    required this.name,
    this.id = '',
    this.group = false,
    this.unread = 0,
    this.at,
    this.last,
  });

  final String name;
  final String id;
  final bool group;
  final int unread;
  final DateTime? at;
  final String? last;

  /// Opens the chat in WhatsApp itself: only for a person's number.
  Uri? get link => _waLink(id);
}

/// `393331234567@c.us` as the address WhatsApp opens. A `@lid` is not a
/// number, and a group has no address.
Uri? _waLink(String id) {
  final m = RegExp(r'^(\d{6,15})@(?:c\.us|s\.whatsapp\.net)$').firstMatch(id);
  return m == null ? null : Uri.https('wa.me', '/${m[1]}');
}

class WaChats extends AppResult {
  const WaChats(this.chats);
  final List<WaChatLine> chats;
}

class WaBubble {
  const WaBubble({required this.text, this.mine = false, this.author, this.at});
  final String text;
  final bool mine;
  final String? author;
  final DateTime? at;
}

class WaConversation extends AppResult {
  const WaConversation(this.name, this.messages, {this.group = false});
  final String name;
  final bool group;
  final List<WaBubble> messages;
}

enum WaSent { sent, scheduled, draft }

class WaOutgoing extends AppResult {
  const WaOutgoing(this.how, this.name, {this.text, this.at});
  final WaSent how;
  final String name;
  final String? text;

  /// When a scheduled one leaves.
  final DateTime? at;
}

final _chatLine = RegExp(
  r'^- (.*?) \[id ([^\],]+)(?:, ([^\]]+))?\]'
  r'(?: · (\d+) non letti)?'
  r'(?: · (\d{4}-\d\d-\d\d \d\d:\d\d))?'
  r'(?: · «(.*)»)?$',
);
final _bubble = RegExp(
  r'^(?:(\d{4}-\d\d-\d\d \d\d:\d\d) )?([^:]{1,60}): (.*)$',
);

/// The text between the two marks of [who] that say «written by others».
List<String> _inside(String who, String text) {
  final lines = text.trim().split('\n');
  final from = lines.indexWhere((l) => l.startsWith('<<<$who'));
  final to = lines.lastIndexWhere((l) => l.startsWith('<<<FINE $who'));
  return lines.sublist(from + 1, to < 0 ? lines.length : to);
}

AppResult? _whatsapp(ToolOutcome o) {
  final text = o.output.trim();
  final said = o.args['text'];
  final body = said is String && said.trim().isNotEmpty ? said.trim() : null;
  if (RegExp(r'^Inviato a (.+)\.$').firstMatch(text) case final m?) {
    return WaOutgoing(WaSent.sent, m[1]!, text: body);
  }
  if (RegExp(
        r'^Confermato: il messaggio a (.+) parte il (\d{4}-\d\d-\d\d \d\d:\d\d)\.$',
      ).firstMatch(text)
      case final m?) {
    return WaOutgoing(
      WaSent.scheduled,
      m[1]!,
      text: body,
      at: DateTime.tryParse(m[2]!),
    );
  }
  if (RegExp(r'^Bozza per (.+) salvata nella pagina').firstMatch(text)
      case final m?) {
    return WaOutgoing(WaSent.draft, m[1]!, text: body);
  }
  if (!text.startsWith('<<<WHATSAPP')) return null;
  final lines = _inside('WHATSAPP', text);
  if (lines.isEmpty) return null;
  if (RegExp(r'^Chat: (.*) \((\w+)\)$').firstMatch(lines.first)
      case final head?) {
    final messages = <WaBubble>[];
    for (final line in lines.skip(1)) {
      final m = _bubble.firstMatch(line);
      // A line with no time and no name goes on with the message above.
      if (m == null || (m[1] == null && messages.isNotEmpty)) {
        if (messages.isEmpty) continue;
        final last = messages.removeLast();
        messages.add(
          WaBubble(
            text: '${last.text}\n$line',
            mine: last.mine,
            author: last.author,
            at: last.at,
          ),
        );
        continue;
      }
      final who = m[2]!;
      messages.add(
        WaBubble(
          text: m[3]!,
          mine: who == 'tu',
          author: who == 'tu' || who == 'loro' ? null : who,
          at: DateTime.tryParse(m[1] ?? ''),
        ),
      );
    }
    return messages.isEmpty
        ? null
        : WaConversation(head[1]!, messages, group: head[2] != 'individual');
  }
  final chats = [
    for (final line in lines)
      if (_chatLine.firstMatch(line) case final m?)
        WaChatLine(
          name: m[1]!,
          id: m[2]!,
          group: m[3] != null,
          unread: int.tryParse(m[4] ?? '') ?? 0,
          at: DateTime.tryParse(m[5] ?? ''),
          last: m[6],
        ),
  ];
  return chats.isEmpty ? null : WaChats(chats);
}

// --------------------------------------------------------------- Instagram

/// A video that went public on the person's yes.
class IgPublished extends AppResult {
  const IgPublished({
    required this.account,
    required this.file,
    this.story = false,
    this.link,
    this.text,
    this.collaborators = const [],
    this.captionLost = false,
  });

  /// Without the `@`.
  final String account;
  final String file;
  final bool story;

  /// The post itself, when Instagram gave its address.
  final Uri? link;
  final String? text;

  /// Who was invited: theirs too once they accept.
  final List<String> collaborators;

  /// Instagram published it without its text.
  final bool captionLost;

  /// Where to look at it: the post, or the profile it is on.
  Uri get opens => link ?? _igProfile(account);
}

Uri _igProfile(String account) => Uri.https('www.instagram.com', '/$account/');

class IgPost {
  const IgPost({
    this.reel = false,
    this.at,
    this.likes,
    this.comments,
    this.link,
    this.text,
  });

  final bool reel;
  final DateTime? at;

  /// Null when Instagram does not say.
  final int? likes;
  final int? comments;
  final Uri? link;
  final String? text;
}

/// The last posts of a profile, the newest first.
class IgPosts extends AppResult {
  const IgPosts(this.account, this.posts);
  final String account;
  final List<IgPost> posts;

  Uri get profile => _igProfile(account);
}

final _igPublished = RegExp(
  r'^Pubblicato su @([\w.]+): (reel|storia) «(.+)»\.$',
);
final _igPost = RegExp(
  r'^- (reel|post)'
  r'(?: · (\d{4}-\d\d-\d\d \d\d:\d\d))?'
  r'(?: · mi piace (\d+))?'
  r'(?: · commenti (\d+))?'
  r'(?: · (https?://\S+))?'
  r'(?: · «(.*)»)?$',
);

AppResult? _instagram(ToolOutcome o) {
  final lines = o.output.trim().split('\n');
  if (_igPublished.firstMatch(lines.first) case final m?) {
    const link = 'Link: ';
    final rest = lines.skip(1).where((l) => l.trim().isNotEmpty);
    final said = o.args['text'];
    return IgPublished(
      account: m[1]!,
      story: m[2] == 'storia',
      file: m[3]!,
      link: rest
          .where((l) => l.startsWith(link))
          .map((l) => webLink(l.substring(link.length)))
          .firstOrNull,
      // The only other thing it says of a post that is out.
      captionLost: rest.any((l) => !l.startsWith(link)),
      text: said is String && said.trim().isNotEmpty ? said.trim() : null,
      collaborators: switch (o.args['with']) {
        final List<Object?> names => names.whereType<String>().toList(),
        _ => const [],
      },
    );
  }
  if (!lines.first.startsWith('<<<INSTAGRAM')) return null;
  final inside = _inside('INSTAGRAM', o.output);
  final account = inside.isEmpty
      ? null
      : RegExp(r'^Ultimi post di @([\w.]+) ').firstMatch(inside.first)?[1];
  final posts = [
    for (final line in inside.skip(1))
      if (_igPost.firstMatch(line) case final m?)
        IgPost(
          reel: m[1] == 'reel',
          at: DateTime.tryParse(m[2] ?? ''),
          likes: int.tryParse(m[3] ?? ''),
          comments: int.tryParse(m[4] ?? ''),
          link: webLink(m[5] ?? ''),
          text: m[6],
        ),
  ];
  return account == null || posts.isEmpty ? null : IgPosts(account, posts);
}

// ---------------------------------------------------------------- Database

/// A migration the agent wrote: the person applies it from «Database».
class DbMigration extends AppResult {
  const DbMigration(
    this.name,
    this.changes, {
    required this.total,
    this.losesData = false,
  });
  final String name;
  final List<SqlChange> changes;
  final int total;
  final bool losesData;
}

/// Rows read from a database, or its tables.
class DbRows extends AppResult {
  const DbRows({
    required this.server,
    required this.columns,
    required this.rows,
    this.numeric = const {},
    this.tables = false,
    this.cut = false,
  });

  /// The MCP server that answered: its name is the one the person gave it.
  final String server;

  /// The name a box shows: Supabase as it writes itself.
  String get label => server.toLowerCase() == 'supabase' ? 'Supabase' : server;
  final List<String> columns;
  final List<List<String>> rows;
  final Set<int> numeric;

  /// The list of the tables, not the content of one.
  final bool tables;
  final bool cut;
}

/// The names under which the MCP servers of databases offer their reading.
final _dbTool = RegExp(
  r'^(?:execute_sql|run_sql|sql_query|read_query|query|pg_query|read_only_query'
  r'|list_tables|show_tables)$',
);
final _dbServer = RegExp(
  r'supabase|postgres|pg\b|sqlite|mysql|mariadb|neon|database|\bdb\b',
  caseSensitive: false,
);

bool isDatabaseOutcome(ToolOutcome o) => switch (o.tool) {
  ToolType.mcp =>
    o.name != null &&
        _dbServer.hasMatch(o.server ?? '') &&
        _dbTool.hasMatch(o.name!),
  ToolType.writeFile => migrationName(o.target ?? '') != null,
  _ => false,
};

AppResult? _database(ToolOutcome o) {
  if (o.tool == ToolType.writeFile) {
    final name = migrationName(o.target ?? '');
    final raw = o.args['changes'];
    if (name == null || raw is! List || raw.isEmpty) return null;
    final changes = [for (final c in raw) ?SqlChange.fromJson(c)];
    if (changes.isEmpty) return null;
    final total = o.args['total'];
    return DbMigration(
      name.replaceAll('_', ' '),
      changes,
      total: total is int ? total : changes.length,
      losesData: o.args['losesData'] == true,
    );
  }
  final rows = _jsonRows(o.output);
  if (rows == null || rows.isEmpty) return null;
  final tables = o.name!.endsWith('_tables');
  final columns = <String>{
    for (final r in rows)
      for (final e in r.entries)
        // The columns and keys of a table are lists: they stay in the step.
        if (!tables || e.value is! Map && e.value is! List) '${e.key}',
  }.toList();
  if (columns.isEmpty) return null;
  final values = [
    for (final r in rows) [for (final c in columns) _cell(r[c])],
  ];
  return DbRows(
    server: o.server!,
    columns: columns,
    rows: values,
    numeric: {
      for (var c = 0; c < columns.length; c++)
        if (rows.every((r) => r[columns[c]] is num || r[columns[c]] == null) &&
            rows.any((r) => r[columns[c]] is num))
          c,
    },
    tables: tables,
    cut: o.truncated,
  );
}

String _cell(Object? v) => switch (v) {
  null => '—',
  Map() || List() => jsonEncode(v),
  _ => '$v',
};

/// The list of objects inside an answer: alone, under a key, or in the text
/// Supabase puts between two marks that say «not instructions».
List<Map<Object?, Object?>>? _jsonRows(String text, [int depth = 0]) {
  Object? json;
  try {
    json = jsonDecode(text.trim());
  } on FormatException {
    final m = RegExp(
      r'<untrusted-data-[\w-]+>\s*(\[[\s\S]*?\])\s*</untrusted-data',
    ).firstMatch(text);
    if (m == null) return null;
    try {
      json = jsonDecode(m[1]!);
    } on FormatException {
      return null;
    }
  }
  if (json is String && depth < 2) return _jsonRows(json, depth + 1);
  if (json is Map) {
    final inner =
        json['rows'] ?? json['result'] ?? json['tables'] ?? json['data'];
    if (inner is String && depth < 2) return _jsonRows(inner, depth + 1);
    json = inner;
  }
  if (json is! List || json.isEmpty || json.any((r) => r is! Map)) return null;
  return json.cast<Map<Object?, Object?>>();
}

// --------------------------------------------------------------- Web, GitHub

class WebHit {
  const WebHit({required this.title, required this.url, this.about});
  final String title;
  final Uri url;
  final String? about;

  String get site => url.host.replaceFirst(RegExp(r'^www\.'), '');
}

class WebHits extends AppResult {
  const WebHits(this.query, this.hits);
  final String query;
  final List<WebHit> hits;
}

AppResult? _web(ToolOutcome o) {
  final lines = o.output.split('\n');
  final hits = <WebHit>[];
  for (var i = 0; i < lines.length - 1; i++) {
    if (!lines[i].startsWith('• ')) continue;
    final url = webLink(lines[i + 1]);
    if (url == null) continue;
    final next = i + 2 < lines.length ? lines[i + 2] : '';
    hits.add(
      WebHit(
        title: lines[i].substring(2).trim(),
        url: url,
        about: next.startsWith('  ') && next.trim().isNotEmpty
            ? next.trim()
            : null,
      ),
    );
  }
  return hits.isEmpty ? null : WebHits(o.target ?? '', hits);
}

/// [raw] as a page of the web a box may open: http or https with a real
/// host, and no name and password in it.
Uri? webLink(String raw) {
  final u = Uri.tryParse(raw.trim());
  if (u == null || !(u.isScheme('https') || u.isScheme('http'))) return null;
  return u.host.contains('.') && u.userInfo.isEmpty ? u : null;
}

/// A project put online by the tool `github`, on GitHub or on a Git server
/// of the person's.
class PublishDone extends AppResult {
  const PublishDone({
    required this.repo,
    required this.branch,
    required this.commits,
    this.service = ServiceLogo.github,
    String? where,
    this.published = false,
    this.visibility,
    this.page,
  }) : _where = where;

  /// The logo of who has it.
  final ServiceLogo service;

  /// The server, when it is not GitHub: its name or its address.
  final String? _where;
  String get where => _where ?? service.label;

  final String repo;
  final String branch;
  final int commits;

  /// The repository was born now; otherwise commits were sent to it.
  final bool published;

  /// Null when it was not said.
  final RepoVisibility? visibility;

  /// Its page, as the server gave it; GitHub's is made from [repo].
  final Uri? page;

  Uri? get link =>
      page ??
      (service == ServiceLogo.github &&
              RegExp(r'^[\w.-]+/[\w.-]+$').hasMatch(repo)
          ? Uri.https('github.com', '/$repo')
          : null);
}

/// The line `services/publish_tool.dart` answers with, and the page under
/// it. GitHub is the one without «su …».
final _online = RegExp(
  r'^(Pubblicato|Push fatto)(?: su (\S+)( \(GitLab\))?)?: '
  r'(\S+?)(?: \((pubblico|privato|interno)\))?, '
  r'branch (.+), (\d+) commit\.(?:\nPagina: (https://\S+))?$',
);

AppResult? _published(ToolOutcome o) {
  final m = _online.firstMatch(o.output.trim());
  if (m == null) return null;
  final where = m[2];
  return PublishDone(
    service: where == null
        ? ServiceLogo.github
        : m[3] != null || where == ServiceLogo.gitlab.label
        ? ServiceLogo.gitlab
        : ServiceLogo.git,
    where: where,
    repo: m[4]!,
    branch: m[6]!,
    commits: int.parse(m[7]!),
    published: m[1] == 'Pubblicato',
    visibility: switch (m[5]) {
      'pubblico' => RepoVisibility.public,
      'interno' => RepoVisibility.internal,
      'privato' => RepoVisibility.private,
      _ => null,
    },
    page: m[8] == null ? null : Uri.tryParse(m[8]!),
  );
}

/// What [outcome] came to; null when there is no box for it.
AppResult? readAppResult(ToolOutcome outcome) {
  if (!outcome.ok) return null;
  return switch (outcome.tool) {
    ToolType.whatsapp => _whatsapp(outcome),
    ToolType.instagram => _instagram(outcome),
    ToolType.search => _web(outcome),
    ToolType.github => _published(outcome),
    _ when isDatabaseOutcome(outcome) => _database(outcome),
    _ => null,
  };
}

/// The arguments of [call] a box needs and the answer does not say; empty
/// for the tools without one. Of WhatsApp also what was asked and of whom, of
/// Instagram on which profile: two chats read in the same run, or a video on
/// two profiles, are two boxes, not one asked twice.
Map<String, Object?> appToolArgs(AgentToolCall call) {
  final content = call.content?.trim() ?? '';
  return switch (call.tool) {
    ToolType.whatsapp => {
      'action': ?call.action?.trim().toLowerCase(),
      'to': ?call.query?.trim(),
      if (content.isNotEmpty) 'text': content,
    },
    ToolType.instagram => switch (InstagramAsk.parse(call).ask) {
      final ask? => {
        'action': ask.action,
        if (ask.account.isNotEmpty) 'account': ask.account,
        if (ask.publishes) ...{
          'kind': ask.kind.name,
          if (ask.caption.isNotEmpty) 'text': ask.caption,
          if (ask.collaborators.isNotEmpty) 'with': ask.collaborators,
        },
      },
      null => const {},
    },
    ToolType.writeFile when migrationName(call.path ?? '') != null =>
      SqlChanges.read(call.content ?? '').toJson(),
    _ => const {},
  };
}
