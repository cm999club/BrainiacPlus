/// The programs of others BrainiacPlus runs, and which version of each
/// (spec 2026-12-24-external-tools-design). Pure Dart: what a tool is, the
/// rule that says how its version stands, and the edits that move it. The
/// network and the processes are in `io/`.
///
/// The rule the user chose (2026-12-24): BrainiacPlus fixes a version of
/// every tool, says when a newer one exists, and never moves on its own.
/// Going past our version is a click of the person, and so is coming back.
///
/// The pins stay where they are used (a template, a catalogue, a constant):
/// this file reads them, it does not copy them.
library;

/// Where a tool is published, and so who knows its newest version.
enum ToolRegistry { npm, pypi, crates, github }

/// One package on a registry.
class ToolSource {
  const ToolSource(this.registry, this.name);

  final ToolRegistry registry;

  /// The package name, or `owner/name` on GitHub.
  final String name;

  /// The page a person reads: what changed, who publishes it.
  Uri get page => switch (registry) {
    ToolRegistry.npm => Uri.https('www.npmjs.com', '/package/$name'),
    ToolRegistry.pypi => Uri.https('pypi.org', '/project/$name/'),
    ToolRegistry.crates => Uri.https('crates.io', '/crates/$name'),
    ToolRegistry.github => Uri.https('github.com', '/$name/releases'),
  };

  @override
  bool operator ==(Object other) =>
      other is ToolSource && other.registry == registry && other.name == name;

  @override
  int get hashCode => Object.hash(registry, name);

  @override
  String toString() => '${registry.name}:$name';
}

/// How the version of a tool changes.
enum ToolChange {
  /// The version is in the arguments of a configured MCP server: changing
  /// it edits that server, and the next start fetches the new one.
  mcpServer,

  /// `npx` fetches the version the app asks for at each use.
  npx,

  /// A Python environment of its own: `pip` installs the version in it.
  venv,

  /// A language that keeps several versions side by side and says which one
  /// is in use when a project does not name its own: moving installs the
  /// other and leaves the ones that are there.
  toolchain,

  /// A Docker image in a compose file of the app. Only up to our version:
  /// its data moves to the new format and an older image may not read it,
  /// so there is no way back to offer.
  image,

  /// Part of how the app works (a safety check, a file format, a SHA-256):
  /// it changes only with BrainiacPlus.
  app,

  /// Installed and updated outside the app.
  outside,
}

/// One tool as it stands on this machine.
class ExternalTool {
  const ExternalTool({
    required this.id,
    required this.name,
    required this.change,
    this.source,
    this.ours,
    this.tried = false,
    this.inUse,
    this.present = true,
    this.floating = false,
    this.previous,
    this.server,
    this.command,
  });

  /// Stable id, for keys and for what the app remembers.
  final String id;
  final String name;
  final ToolChange change;

  /// Null when no registry can say what is newest.
  final ToolSource? source;

  /// The version BrainiacPlus fixes; null for a tool the person added.
  final String? ours;

  /// Whether [ours] was run by us, not only chosen ([kTriedVersions]).
  final bool tried;

  /// The version in use; null when it is not known or not there.
  final String? inUse;

  /// Whether it is on this machine (or configured).
  final bool present;

  /// A server with no version in its arguments: it takes whatever was
  /// published last, at each start.
  final bool floating;

  /// The version before the last change made here.
  final String? previous;

  /// The configured MCP server it belongs to.
  final String? server;

  /// The command that brings it to [ours], for the person to copy.
  final String? command;
}

/// What a tool's version is, compared with ours.
enum ToolStanding {
  absent,

  /// Exactly the version BrainiacPlus fixes.
  ours,

  /// Older than ours: BrainiacPlus has moved on.
  behind,

  /// Newer than ours: the person's choice.
  ahead,

  /// The person's own tool: we have no version of it.
  own,

  /// No fixed version at all ([ExternalTool.floating]).
  floating,

  /// On this machine, version not readable.
  unknown,
}

ToolStanding standingOf(ExternalTool t) {
  if (!t.present) return ToolStanding.absent;
  if (t.floating) return ToolStanding.floating;
  final now = t.inUse;
  if (now == null) return ToolStanding.unknown;
  final ours = t.ours;
  if (ours == null) return ToolStanding.own;
  if (now == ours) return ToolStanding.ours;
  // An image tagged with a commit («main-a67387f») has no order: a file of
  // the app that names another one was written before the pin moved.
  if (!isToolVersion(ours)) return ToolStanding.behind;
  final c = compareToolVersions(now, ours);
  if (c == 0) return ToolStanding.ours;
  return c < 0 ? ToolStanding.behind : ToolStanding.ahead;
}

/// The versions one click can move [t] to, given the [latest] published.
class ToolMoves {
  const ToolMoves({this.toOurs, this.toLatest, this.back});

  /// Our version: forwards when the tool is behind, backwards when ahead.
  final String? toOurs;

  /// The newest published, which we have not tried.
  final String? toLatest;

  /// For a tool we have no version of: the one it had before.
  final String? back;

  bool get none => toOurs == null && toLatest == null && back == null;
}

ToolMoves movesOf(ExternalTool t, String? latest) {
  final standing = standingOf(t);
  if (standing == ToolStanding.absent) return const ToolMoves();
  final free = switch (t.change) {
    ToolChange.mcpServer ||
    ToolChange.npx ||
    ToolChange.venv ||
    ToolChange.toolchain => true,
    ToolChange.image || ToolChange.app || ToolChange.outside => false,
  };
  final toOurs = switch (standing) {
    ToolStanding.behind when free || t.change == ToolChange.image => t.ours,
    ToolStanding.ahead || ToolStanding.floating when free => t.ours,
    _ => null,
  };
  if (!free) return ToolMoves(toOurs: toOurs);
  final now = t.inUse;
  final newer =
      latest != null &&
      isToolVersion(latest) &&
      (now == null || compareToolVersions(latest, now) > 0) &&
      (t.ours == null || compareToolVersions(latest, t.ours!) > 0);
  return ToolMoves(
    toOurs: toOurs,
    toLatest: newer && standing != ToolStanding.unknown ? latest : null,
    back: t.ours == null && t.previous != null && t.previous != now
        ? t.previous
        : null,
  );
}

// ── Versions ─────────────────────────────────────────────────────────────

final _version = RegExp(r'^v?\d[0-9A-Za-z]*([.+_-][0-9A-Za-z]+)*$');

/// Whether [v] is a version and nothing else. A version comes from the
/// network and goes into an argument: no space, no slash, no leading dash.
bool isToolVersion(String v) => v.length <= 64 && _version.hasMatch(v);

/// Orders two versions: numbers part by part, then a pre-release before
/// its release («1.0.0-beta.2», «1.0.0rc1» < «1.0.0»). A leading «v» does
/// not count.
int compareToolVersions(String a, String b) {
  final (na, ta) = _split(a);
  final (nb, tb) = _split(b);
  for (var i = 0; i < na.length || i < nb.length; i++) {
    final x = i < na.length ? na[i] : 0;
    final y = i < nb.length ? nb[i] : 0;
    if (x != y) return x.compareTo(y);
  }
  if (ta == tb) return 0;
  // A «post» release comes after, anything else before.
  int rank(String t) => t.isEmpty
      ? 1
      : t.startsWith('post')
      ? 2
      : 0;
  if (rank(ta) != rank(tb)) return rank(ta).compareTo(rank(tb));
  final pa = _pieces.allMatches(ta).map((m) => m[0]!).toList();
  final pb = _pieces.allMatches(tb).map((m) => m[0]!).toList();
  for (var i = 0; i < pa.length && i < pb.length; i++) {
    final x = int.tryParse(pa[i]);
    final y = int.tryParse(pb[i]);
    final c = x != null && y != null ? x.compareTo(y) : pa[i].compareTo(pb[i]);
    if (c != 0) return c;
  }
  return pa.length.compareTo(pb.length);
}

final _pieces = RegExp(r'\d+|[A-Za-z]+');

(List<int>, String) _split(String version) {
  var v = version.trim();
  if (v.startsWith('v')) v = v.substring(1);
  v = v.split('+').first; // build metadata never orders
  final m = RegExp(r'^\d+(\.\d+)*').firstMatch(v);
  if (m == null) return (const [], v);
  return (
    [for (final p in m[0]!.split('.')) int.tryParse(p) ?? 0],
    v.substring(m.end).replaceFirst(RegExp(r'^[._-]'), ''),
  );
}

// ── The package in a server's arguments ──────────────────────────────────

/// The package a launcher (`npx`, `uvx`…) runs, found in its arguments.
class LaunchedPackage {
  const LaunchedPackage({
    required this.source,
    required this.index,
    required this.prefix,
    required this.separator,
    this.version,
  });

  final ToolSource source;

  /// Which argument it is.
  final int index;

  /// The argument up to the version («workspace-mcp[extra]»).
  final String prefix;

  /// `@` or `==`.
  final String separator;

  /// The version, when the argument fixes one. Null for none, and for a
  /// moving one (`@latest`, a range).
  final String? version;

  /// [args] with this package at [version].
  List<String> at(String version, List<String> args) => [
    for (final (i, a) in args.indexed)
      i == index ? '$prefix$separator$version' : a,
  ];
}

final _npm = RegExp(
  r'^((?:@[a-z0-9~][a-z0-9._~-]*/)?[a-z0-9~][a-z0-9._~-]*)(?:@(.+))?$',
);
final _pypi = RegExp(
  r'^([A-Za-z0-9][A-Za-z0-9._-]*)(\[[A-Za-z0-9._,-]*\])?(?:(==|@)(.+))?$',
);

/// Flags of `npx`, `bunx` and `uvx` that take no value.
const _switches = {
  '-y', '--yes', '--no-install', '--quiet', '-q', '--bun', '--isolated', //
  '--no-cache', '--refresh', '--offline', '--native-tls',
};

/// The package [command] launches with [args]; null when it is not a
/// package launcher, or when the arguments say something this rule cannot
/// read for sure (a git address, a folder, an unknown flag): then the app
/// does not touch them.
LaunchedPackage? launchedPackage(String command, List<String> args) {
  final program = command
      .split(RegExp(r'[/\\]'))
      .last
      .toLowerCase()
      .replaceFirst(RegExp(r'\.(exe|cmd)$'), '');
  final npm = switch (program) {
    'npx' || 'bunx' => true,
    'uvx' => false,
    _ => null,
  };
  if (npm == null) return null;
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (_switches.contains(a)) continue;
    if (a == '-p' || a == '--package' || a == '--from') {
      // For uvx `-p` is the Python to use.
      if (!npm && a == '-p') {
        i++;
        continue;
      }
      return i + 1 < args.length ? _read(args[i + 1], i + 1, npm) : null;
    }
    if (!npm && (a == '--python' || a == '--with')) {
      i++;
      continue;
    }
    if (a.startsWith('-')) return null;
    return _read(a, i, npm);
  }
  return null;
}

LaunchedPackage? _read(String arg, int index, bool npm) {
  final String name;
  final String prefix;
  final String separator;
  final String? raw;
  if (npm) {
    final m = _npm.firstMatch(arg);
    if (m == null) return null;
    name = prefix = m[1]!;
    separator = '@';
    raw = m[2];
  } else {
    final m = _pypi.firstMatch(arg);
    if (m == null) return null;
    name = m[1]!;
    prefix = '$name${m[2] ?? ''}';
    separator = m[3] ?? '==';
    raw = m[4];
  }
  // `pkg@git+https://…`, `pkg@github:owner/x`: not from a registry.
  if (raw != null && (raw.contains('/') || raw.contains(':'))) return null;
  return LaunchedPackage(
    source: ToolSource(npm ? ToolRegistry.npm : ToolRegistry.pypi, name),
    index: index,
    prefix: prefix,
    separator: separator,
    version: raw != null && isToolVersion(raw) ? raw : null,
  );
}

/// Splits a constant like `sculta-3d@0.5.0` or `crawl4ai==0.9.6`.
({String name, String version}) splitPin(String pin) {
  final at = pin.lastIndexOf(pin.contains('==') ? '==' : '@');
  return (
    name: pin.substring(0, at),
    version: pin.substring(at + (pin.contains('==') ? 2 : 1)),
  );
}

// ── Reading what the machine has ─────────────────────────────────────────

/// The version of [package] among the names in a `site-packages` folder:
/// its `<name>-<version>.dist-info`, where pip writes `-` as `_`.
String? distInfoVersion(Iterable<String> names, String package) {
  String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[-_.]+'), '_');
  final want = norm(package);
  for (final n in names) {
    if (!n.endsWith('.dist-info')) continue;
    final stem = n.substring(0, n.length - '.dist-info'.length);
    final dash = stem.lastIndexOf('-');
    if (dash > 0 && norm(stem.substring(0, dash)) == want) {
      return stem.substring(dash + 1);
    }
  }
  return null;
}

/// The version of [crate] in cargo's own list (`~/.cargo/.crates.toml`,
/// lines like `"blender-mcp-rs 1.9.0 (registry+…)" = ["blender-mcp-rs"]`).
String? cargoInstalledVersion(String cratesToml, String crate) => RegExp(
  '^"${RegExp.escape(crate)} ([0-9][^ "]*) \\(',
  multiLine: true,
).firstMatch(cratesToml)?[1];

/// The image of [repository] in a compose file: tag and digest as written.
({String line, String tag})? composeImage(String text, String repository) {
  final m = RegExp(
    '^\\s*image:\\s*["\']?(${RegExp.escape(repository)}:([^\\s@"\']+)[^\\s"\']*)',
    multiLine: true,
  ).firstMatch(text);
  return m == null ? null : (line: m[1]!, tag: m[2]!);
}

/// The versions we ran ourselves, as `registry:name version`, and when.
/// For an MCP server «ran» is: started at that version, answered, listed
/// its tools. A pin that moves without its line here is shown as «chosen»,
/// never as «tried» (guard in the test).
const kTriedOn = '2026-12-28';
const kTriedVersions = {
  'npm:@bitbonsai/mcpvault 0.20.0',
  'npm:@brightdata/mcp 5.3.0',
  'npm:@bytebase/dbhub 2.9.0',
  'npm:@iwe-org/mcp 0.41.1',
  'npm:@mobilenext/mobile-mcp 1.0.24',
  'npm:@modelcontextprotocol/server-filesystem 2.6.0',
  'npm:@modelcontextprotocol/server-memory 2.2.4',
  'npm:@modelcontextprotocol/server-sequential-thinking 2.2.2',
  'npm:@next-ai-drawio/mcp-server 0.4.17',
  'npm:@notionhq/notion-mcp-server 2.7.0',
  'npm:@playwright/mcp 0.0.88',
  'npm:@softeria/ms-365-mcp-server 0.208.4',
  'npm:@toolbox-sdk/server 1.21.0',
  'npm:@wonderwhy-er/desktop-commander 0.3.9',
  'npm:@zereight/mcp-gitlab 3.5.3',
  'npm:awwwards-mcp 1.25.0',
  'npm:chrome-devtools-mcp 1.17.0',
  'npm:ffmpeg-skill 5.5.2',
  'npm:figma-developer-mcp 0.13.3',
  'npm:firecrawl-mcp 3.47.0',
  'npm:mcp-searxng 2.15.0',
  'npm:meigen 4.0.1',
  'npm:mongodb-mcp-server 3.6.0',
  'npm:n8n-mcp 2.109.0',
  'npm:sculta-3d 0.5.1',
  'pypi:aktools 0.1.15',
  'pypi:arxiv-mcp-server 0.8.3',
  'pypi:crawl4ai 0.9.7',
  'pypi:duckduckgo-mcp-server 0.8.0',
  'pypi:excel-mcp-server 2.6.2',
  'pypi:freecad-mcp 0.1.35',
  'pypi:ida-mcp 20261222.0.1',
  'pypi:jupyter-mcp-server 2.3.2',
  'pypi:mcp-atlassian 0.25.2',
  'pypi:mcp-feedback-enhanced 2.9.3',
  'pypi:mcp-for-blender 2.7.0',
  'pypi:mcp-grafana 2.10.0',
  'pypi:mcp-memory-service 14.1.0',
  'pypi:mcp-server-fetch 2026.12.25',
  'pypi:mcp-server-git 2026.12.25',
  'pypi:mcp-server-qdrant 0.9.0',
  'pypi:mcp-server-time 2026.12.25',
  'pypi:mysql_mcp_server 0.5.1',
  'pypi:postgres-mcp 0.4.0',
  'pypi:unifi-network-mcp 0.64.1',
  // Tried earlier, each by the work that brought it in.
  'npm:@playwright/mcp 0.0.83',
  'npm:chrome-devtools-mcp 1.13.0',
  'npm:unlighthouse 0.20.0',
  'npm:supabase 3.8.0',
  'pypi:workspace-mcp 2.10.2',
  'pypi:lophius 1.0.0',
  'pypi:heretic-llm 2.1.0',
  'github:lycheeverse/lychee 0.24.2',
  'github:h4ckf0r0day/obscura 0.3.0',
  'github:anomalyco/blood 0.0.28',
};

bool wasTried(ToolSource source, String version) =>
    kTriedVersions.contains('$source $version');
