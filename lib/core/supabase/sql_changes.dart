/// What a migration does to a database, in a few lines a person can read:
/// the chat shows them under the answer that wrote the file. Pure Dart.
library;

import 'supabase_cloud.dart' show sqlLosesData;

enum SqlDoes { add, change, remove, protect, data }

/// One thing the SQL does: «crea la tabella clienti, 5 colonne».
class SqlChange {
  const SqlChange(this.does, this.what, this.name, {this.of, this.count});

  final SqlDoes does;

  /// `table`, `column`, `index`, `view`, `function`, `trigger`, `type`,
  /// `policy`, `rls` or `rows`.
  final String what;
  final String name;

  /// The table it belongs to, when [name] is not a table.
  final String? of;

  /// The columns of a new table.
  final int? count;

  Map<String, Object?> toJson() => {
    'do': does.name,
    'what': what,
    'name': name,
    'of': ?of,
    'count': ?count,
  };

  static SqlChange? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final does = SqlDoes.values.asNameMap()[raw['do']];
    final (what, name, of, count) = (
      raw['what'],
      raw['name'],
      raw['of'],
      raw['count'],
    );
    if (does == null || what is! String || name is! String) return null;
    return SqlChange(
      does,
      what,
      name,
      of: of is String ? of : null,
      count: count is int ? count : null,
    );
  }
}

/// The changes of a whole file. [losesData]: something in it takes data away
/// ([sqlLosesData], judged on the whole text).
class SqlChanges {
  const SqlChanges(this.changes, {this.losesData = false});

  final List<SqlChange> changes;
  final bool losesData;

  /// A file with more than this many changes says the first ones.
  static const maxChanges = 40;

  static SqlChanges read(String sql) => SqlChanges([
    for (final s in _statements(sql)) ..._changesOf(s),
  ], losesData: sqlLosesData(sql));

  Map<String, Object?> toJson() => {
    'changes': [for (final c in changes.take(maxChanges)) c.toJson()],
    'total': changes.length,
    if (losesData) 'losesData': true,
  };
}

/// The statements, without comments, split on the `;` that end one: not
/// those inside a string or the body of a function.
List<String> _statements(String sql) {
  final out = <String>[];
  final now = StringBuffer();
  final skip = RegExp(
    r"--[^\n]*|/\*[\s\S]*?\*/|'(?:[^']|'')*'"
    r'|\$([A-Za-z_]*)\$[\s\S]*?\$\1\$',
  );
  var at = 0;
  void take(String text) {
    final parts = text.split(';');
    for (final (i, part) in parts.indexed) {
      if (i > 0) {
        out.add(now.toString());
        now.clear();
      }
      now.write(part);
    }
  }

  for (final m in skip.allMatches(sql)) {
    take(sql.substring(at, m.start));
    // A string keeps its place, not its text: a «drop table» written in a
    // comment of the data is not a change.
    now.write(m[0]!.startsWith("'") ? "''" : ' ');
    at = m.end;
  }
  take(sql.substring(at));
  out.add(now.toString());
  return [
    for (final s in out)
      if (s.trim().isNotEmpty) s.trim().replaceAll(RegExp(r'\s+'), ' '),
  ];
}

const _id = r'((?:"[^"]+"|[\w$]+)(?:\.(?:"[^"]+"|[\w$]+))?)';
RegExp _re(String s) => RegExp(s, caseSensitive: false);

final _createTable = _re(
  '^create (?:unlogged )?table (?:if not exists )?$_id ?(\\()?',
);
final _createOther = _re(
  '^create (?:or replace )?(?:unique )?(materialized view|view|index|function'
  '|trigger|type)(?: concurrently)?(?: if not exists)? $_id',
);
final _policy = _re('^create policy ("[^"]+"|[\\w\$]+) on (?:table )?$_id');
final _drop = _re(
  '^drop (table|materialized view|view|index|function|trigger|type|policy)'
  '(?: concurrently)?(?: if exists)? ("[^"]+"(?:\\."[^"]+")?|[\\w\$.]+)'
  '(?: on (?:table )?$_id)?',
);
final _alter = _re('^alter table (?:if exists )?(?:only )?$_id (.*)\$');
final _rows = _re('^(insert into|update|delete from|truncate(?: table)?) $_id');
final _addColumn = _re(
  '^add (?:column )?(?:if not exists )?("[^"]+"|[\\w\$]+) ',
);
final _dropColumn = _re('^drop (?:column )?(?:if exists )?("[^"]+"|[\\w\$]+)');
final _alterColumn = _re('^alter (?:column )?("[^"]+"|[\\w\$]+) ');
final _notColumns = _re(
  r'^(constraint|primary|foreign|unique|check|exclude|like)\b',
);
final _dropsRule = _re(r'^drop (constraint|default|not|identity|expression)\b');

/// `public.clienti` and `"clienti"` are both «clienti»: `public` is where
/// everything is.
String _name(String raw) {
  final clean = raw.replaceAll('"', '');
  return clean.startsWith('public.') ? clean.substring(7) : clean;
}

/// [text] split on the commas that are not inside brackets.
List<String> _top(String text) {
  final out = <String>[];
  var depth = 0, from = 0;
  for (var i = 0; i < text.length; i++) {
    switch (text[i]) {
      case '(':
        depth++;
      case ')':
        depth--;
        if (depth < 0) return out..add(text.substring(from, i).trim());
      case ',' when depth == 0:
        out.add(text.substring(from, i).trim());
        from = i + 1;
    }
  }
  return out..add(text.substring(from).trim());
}

Iterable<SqlChange> _changesOf(String s) sync* {
  if (_createTable.firstMatch(s) case final m?) {
    final columns = m[2] == null
        ? null
        : _top(
            s.substring(m.end),
          ).where((c) => c.isNotEmpty && !_notColumns.hasMatch(c)).length;
    yield SqlChange(SqlDoes.add, 'table', _name(m[1]!), count: columns);
  } else if (_policy.firstMatch(s) case final m?) {
    yield SqlChange(SqlDoes.protect, 'policy', _name(m[1]!), of: _name(m[2]!));
  } else if (_createOther.firstMatch(s) case final m?) {
    final what = m[1]!.toLowerCase();
    yield SqlChange(
      SqlDoes.add,
      what == 'materialized view' ? 'view' : what,
      _name(m[2]!),
    );
  } else if (_drop.firstMatch(s) case final m?) {
    final what = m[1]!.toLowerCase();
    yield SqlChange(
      SqlDoes.remove,
      what == 'materialized view' ? 'view' : what,
      _name(m[2]!),
      of: m[3] == null ? null : _name(m[3]!),
    );
  } else if (_alter.firstMatch(s) case final m?) {
    final table = _name(m[1]!);
    if (_re(r'^(enable|force) row level security').hasMatch(m[2]!)) {
      yield SqlChange(SqlDoes.protect, 'rls', table);
      return;
    }
    for (final part in _top(m[2]!)) {
      if (_re(
            r'^add (constraint|primary|foreign|unique|check)\b',
          ).hasMatch(part) ||
          _dropsRule.hasMatch(part)) {
        yield SqlChange(SqlDoes.change, 'table', table);
      } else if (_addColumn.firstMatch(part) case final c?) {
        yield SqlChange(SqlDoes.add, 'column', _name(c[1]!), of: table);
      } else if (_dropColumn.firstMatch(part) case final c?) {
        yield SqlChange(SqlDoes.remove, 'column', _name(c[1]!), of: table);
      } else if (_alterColumn.firstMatch(part) case final c?) {
        yield SqlChange(SqlDoes.change, 'column', _name(c[1]!), of: table);
      } else {
        yield SqlChange(SqlDoes.change, 'table', table);
      }
    }
  } else if (_rows.firstMatch(s) case final m?) {
    final verb = m[1]!.toLowerCase();
    yield SqlChange(
      verb.startsWith('insert')
          ? SqlDoes.add
          : verb == 'update'
          ? SqlDoes.data
          : SqlDoes.remove,
      'rows',
      _name(m[2]!),
    );
  }
}

final _migration = RegExp(r'(?:^|/)supabase/migrations/(?:\d+_)?([^/]+)\.sql$');

/// The name of the migration at [path] («crea_clienti»), or null when it is
/// not one.
String? migrationName(String path) =>
    _migration.firstMatch(path.replaceAll(r'\', '/'))?.group(1);
