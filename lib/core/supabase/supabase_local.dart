/// A project's own Supabase on this computer (spec
/// 2026-12-26-project-database-design): what the app writes, asks and reads.
/// Pure Dart; running things is io/supabase_machine.dart.
///
/// Supabase's official program (`supabase`, MIT) starts the database and its
/// services in Docker. Three things are decided here, each learned by
/// running it (2026-12-26, CLI 3.8.0):
///
/// - **Only this computer.** As it comes, Supabase answers the whole network
///   with the password «postgres». It starts on a Docker network of ours
///   ([kSupabaseNetwork]) whose ports are published on 127.0.0.1 only, and
///   the machine checks it did ([isOpenToNetwork]).
/// - **One per project.** Every new Supabase folder asks for the same ports
///   and is named after its folder: ours gets ports and a name from the
///   project's path ([ownConfig]), so several stay on together.
/// - **Never the cloud from here.** No argument list of this file carries
///   `--remote`: since CLI 3 the commands work on this computer without it.
///   The cloud's are in supabase_cloud.dart.
library;

import 'dart:convert';

/// The program, pinned: it also decides which images start.
const kSupabasePackage = 'supabase@3.8.0';

/// The Docker network of every Supabase the app starts.
const kSupabaseNetwork = 'brainiac-supabase';

const _hostBinding = 'com.docker.network.bridge.host_binding_ipv4';

/// What stays off: the logs' database and its shipper (the heaviest part),
/// image resizing and the connection pooler. An app in development uses
/// none of them.
const kSupabaseLeftOut = ['logflare', 'vector', 'imgproxy', 'supavisor'];

/// The environment of every run: no usage data sent, no update check, and
/// the stable way of starting. The experimental one cannot keep Docker's
/// ports on this computer only.
const kSupabaseEnv = {
  'SUPABASE_TELEMETRY_DISABLED': '1',
  'DO_NOT_TRACK': '1',
  'SUPABASE_NO_UPDATE_NOTIFIER': '1',
  'SUPABASE_EXPERIMENTAL_STACK_ENABLED': '0',
};

/// The arguments after `npx`: [command] on the project at [projectPath].
/// `--agent no`: left to guess, the program answers `db query` in one shape
/// to a person and in another to an assistant.
List<String> supabaseArgs(String projectPath, List<String> command) => [
  '-y',
  kSupabasePackage,
  ...command,
  '--workdir',
  projectPath,
  '--output-format',
  'json',
  '--agent',
  'no',
];

const supabaseInit = ['init', '--yes'];
final List<String> supabaseStart = List.unmodifiable([
  'start',
  '--network-id',
  kSupabaseNetwork,
  '--exclude',
  kSupabaseLeftOut.join(','),
]);

/// Stops it and keeps the data: `--no-backup`, which deletes them, is never
/// passed by the app.
const supabaseStop = ['stop'];
const supabaseStatus = ['status'];
const supabaseMigrations = ['migration', 'list'];
const supabaseMigrate = ['migration', 'up'];

/// [sql] in a read-only transaction: the database refuses a write.
List<String> supabaseRead(String sql) => ['db', 'query', '--read-only', sql];

// ── Docker ───────────────────────────────────────────────────────────

/// Prints the address the network publishes its ports on.
const dockerNetworkInspect = [
  'network',
  'inspect',
  kSupabaseNetwork,
  '--format',
  '{{index .Options "$_hostBinding"}}',
];

const dockerNetworkCreate = [
  'network',
  'create',
  '--opt',
  '$_hostBinding=127.0.0.1',
  kSupabaseNetwork,
];

/// The published ports of the running containers of the project named
/// [projectId], one container per line. By name, not by folder: the program
/// writes the folder its own way (links resolved), the name as it is.
List<String> dockerPorts(String projectId) => [
  'ps',
  '--filter',
  'label=com.supabase.cli.project=$projectId',
  '--format',
  '{{.Names}} {{.Ports}}',
];

/// The name written in a configuration, TOML or JSON; null without one.
String? projectIdIn(String config) => RegExp(
  r'''^\s*"?project_id"?\s*[:=]\s*["']([^"']+)["']''',
  multiLine: true,
).firstMatch(config)?[1];

/// Whether a line of [dockerPorts] publishes a port to other computers.
bool isOpenToNetwork(String dockerPs) => RegExp(
  r'(?:^|[\s,])(?!127\.)(?:\d+\.\d+\.\d+\.\d+|\[?[0-9a-fA-F]*:[0-9a-fA-F:]*\]?):[\d-]+->',
  multiLine: true,
).hasMatch(dockerPs);

// ── The project's configuration ──────────────────────────────────────

/// Where its files are, relative to the project.
const supabaseConfigNames = [
  'supabase/config.toml',
  'supabase/config.json',
  'supabase/config.jsonc',
];

/// The ports `supabase init` writes, and their place in a project's ten.
const _ports = {
  54320: 0,
  54321: 1,
  54322: 2,
  54323: 3,
  54324: 4,
  54327: 7,
  8083: 8,
  54329: 9,
};

int _hash(String text) {
  // FNV-1a, 32 bit: the same at every run, unlike hashCode.
  var h = 0x811c9dc5;
  for (final b in utf8.encode(text)) {
    h = ((h ^ b) * 0x01000193) & 0xffffffff;
  }
  return h;
}

/// The first of the ten ports of [projectPath], 15000–18990: below the
/// range systems hand out by themselves, away from every port the app uses.
/// [attempt] moves to the next ten when one of them is taken.
int supabasePortBase(String projectPath, {int attempt = 0}) =>
    15000 + (_hash(projectPath) + attempt) % 400 * 10;

/// The ports a project with this [base] opens on the computer.
List<int> supabasePorts(int base) => [for (final o in _ports.values) base + o];

/// The name its containers carry: the folder's, made safe, plus a piece of
/// its path, so two folders called «app» never share a database.
String supabaseProjectId(String projectPath) {
  final folder = projectPath
      .split(RegExp(r'[\\/]'))
      .lastWhere((s) => s.isNotEmpty, orElse: () => '');
  final safe = folder
      .toLowerCase()
      .replaceAll(RegExp('[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  final short = safe.length > 28 ? safe.substring(0, 28) : safe;
  final tail = _hash(projectPath).toRadixString(16).padLeft(8, '0');
  return '${short.isEmpty ? 'progetto' : short}-$tail';
}

/// The configuration `supabase init` just wrote ([generated]), with the
/// project's own name and ports. Null when it no longer looks like what we
/// know: then nothing starts, rather than on ports that may be another's.
String? ownConfig(
  String generated, {
  required String projectPath,
  required int base,
}) {
  var text = generated;
  final id = RegExp(r'"project_id"\s*:\s*"[^"]*"');
  if (!id.hasMatch(text)) return null;
  text = text.replaceFirst(
    id,
    '"project_id": "${supabaseProjectId(projectPath)}"',
  );
  for (final e in _ports.entries) {
    final port = RegExp(
      '^(\\s*"(?:port|shadow_port|inspector_port)"\\s*:\\s*)${e.key}(?!\\d)',
      multiLine: true,
    );
    if (port.allMatches(text).length != 1) return null;
    text = text.replaceFirstMapped(port, (m) => '${m[1]}${base + e.value}');
  }
  return text;
}

/// Whether [config] turned on the experimental way of starting, whose data
/// live apart from the ones the app would show.
bool usesExperimentalStack(String config) {
  final bare = config
      .split('\n')
      .map((l) => l.trim())
      .where((l) => !l.startsWith('//') && !l.startsWith('#'))
      .join('\n');
  return RegExp(
        r'"stack"\s*:\s*(?:true|\{[^}]*"enabled"\s*:\s*true)',
      ).hasMatch(bare) ||
      RegExp(
        r'\[experimental\][^\[]*\bstack(?:\.enabled)?\s*=\s*(?:true|\{[^}]*enabled\s*=\s*true)',
      ).hasMatch(bare) ||
      RegExp(
        r'\[experimental\.stack\][^\[]*\benabled\s*=\s*true',
      ).hasMatch(bare);
}

// ── What it answers ──────────────────────────────────────────────────

/// Its JSON object: the program also prints notes around it. The rows of a
/// query come as a bare list, and are given back under `rows`.
Map<String, Object?>? supabaseJson(String stdout) {
  if (stdout.trimLeft().startsWith('[')) {
    try {
      final v = jsonDecode(stdout);
      if (v is List) return {'rows': v};
    } on FormatException {
      // A note that starts with a bracket: the object is after it.
    }
  }
  final from = stdout.indexOf('{');
  final to = stdout.lastIndexOf('}');
  if (from < 0 || to < from) return null;
  try {
    final v = jsonDecode(stdout.substring(from, to + 1));
    return v is Map<String, Object?> ? v : null;
  } on FormatException {
    return null;
  }
}

/// The addresses of a running Supabase. The secret key is not kept: nothing
/// in the app needs it.
class SupabaseAddresses {
  const SupabaseAddresses({
    required this.api,
    required this.studio,
    required this.publishableKey,
  });

  final Uri api;
  final Uri studio;

  /// Made to be in the browser; the same on every computer until the cloud.
  final String publishableKey;

  static SupabaseAddresses? tryParse(Map<String, Object?>? json) {
    Uri? local(Object? v) {
      final u = v is String ? Uri.tryParse(v) : null;
      return u != null && u.scheme == 'http' && u.host == '127.0.0.1'
          ? u
          : null;
    }

    final api = local(json?['API_URL']);
    final studio = local(json?['STUDIO_URL']);
    final key = json?['PUBLISHABLE_KEY'];
    if (api == null || studio == null || key is! String) return null;
    return SupabaseAddresses(api: api, studio: studio, publishableKey: key);
  }
}

/// A table of the project.
class DbTable {
  const DbTable({
    required this.name,
    required this.rows,
    required this.protected,
  });

  final String name;
  final int rows;

  /// Whether access rules (RLS) are on. Without them, whoever opens the app
  /// reads and changes every row.
  final bool protected;
}

/// The tables of the app (`public`), with their real number of rows.
const kTablesSql =
    "select c.relname as name, c.relrowsecurity as protected, "
    "(xpath('/row/n/text()', query_to_xml(format("
    "'select count(*) as n from %I.%I', n.nspname, c.relname), "
    "false, true, '')))[1]::text::bigint as rows "
    'from pg_class c join pg_namespace n on n.oid = c.relnamespace '
    "where c.relkind in ('r', 'p') and n.nspname = 'public' "
    'order by c.relname';

/// How many rows the app shows of a table.
const kRowsShown = 50;

/// The first [kRowsShown] rows of [table].
String rowsSql(String table) =>
    'select * from public."${table.replaceAll('"', '""')}" limit $kRowsShown';

List<Map<String, Object?>>? parseRows(Map<String, Object?>? json) {
  final rows = json?['rows'];
  if (rows is! List) return null;
  return [
    for (final r in rows)
      if (r is Map) {for (final e in r.entries) '${e.key}': e.value},
  ];
}

List<DbTable>? parseTables(Map<String, Object?>? json) {
  final rows = parseRows(json);
  if (rows == null) return null;
  return [
    for (final r in rows)
      if (r['name'] case final String name)
        DbTable(
          name: name,
          rows: int.tryParse('${r['rows']}') ?? 0,
          protected: r['protected'] == true,
        ),
  ];
}

/// The changes written in the project and not yet in the database, by
/// their number.
List<String>? parsePending(Map<String, Object?>? json) {
  final all = json?['migrations'];
  if (all is! List) return null;
  return [
    for (final m in all)
      if (m is Map &&
          '${m['local'] ?? ''}'.isNotEmpty &&
          '${m['remote'] ?? ''}'.isEmpty)
        '${m['local']}',
  ];
}

// ── The project's app ────────────────────────────────────────────────

/// The names the project's own code reads the address and the key from,
/// from its `package.json`: Vite and Next only hand the browser the names
/// that start with their prefix.
({String url, String key}) supabaseEnvNames(String? packageJson) {
  final prefix = packageJson == null
      ? ''
      : packageJson.contains('"next"')
      ? 'NEXT_PUBLIC_'
      : packageJson.contains('"vite"')
      ? 'VITE_'
      : '';
  return (
    url: '${prefix}SUPABASE_URL',
    key: '${prefix}SUPABASE_PUBLISHABLE_KEY',
  );
}
