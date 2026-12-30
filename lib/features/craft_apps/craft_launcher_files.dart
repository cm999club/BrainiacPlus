/// What the ArtCraft Launcher writes on disk, read as data (plan
/// `docs/superpowers/plans/2026-11-15-artcraft-launcher-sync.md`).
///
/// Pure: text in, values out. Every parser treats a malformed file as
/// «nothing known» and never throws: these files belong to another program,
/// which may change their shape with any update.
library;

import 'dart:convert';

import 'craft_suite.dart';

final _slug = RegExp(r'^[a-z0-9][a-z0-9-]{0,40}$');
final _flatpakId = RegExp(r'^[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+){2,}$');
final _repo = RegExp(r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$');
final _version = RegExp(r'^[0-9][0-9A-Za-z.+~_-]*$');
final _sha256 = RegExp(r'^[0-9a-fA-F]{64}$');

/// Italian lines for the apps the Launcher offers beyond the twelve written
/// here; an app not listed keeps the catalogue's English tagline.
const Map<String, String> craftLabelsIt = {
  'anicraft': 'Animazione vettoriale 2D',
  'figcraft': 'Design di interfacce e prototipi',
  'materialcraft': 'Materiali procedurali',
  'texturecraft': 'Texture painting 3D',
  'craft-anything': 'Scopri come funziona un software, poi creane uno tuo',
  'solidcraft': 'CAD 3D parametrico',
  'mailcraft': 'Posta, calendario e contatti',
};

Object? _decode(String text) {
  try {
    return jsonDecode(text);
  } on FormatException {
    return null;
  }
}

/// `~/.cache/artcraft-launcher/launcher-catalog.json`: a JSON envelope
/// `{catalog: <TOML>, signature}` around the catalogue the Launcher serves
/// at getartcraft.com/launcher-catalog.toml.
///
/// Reads only the flat keys of each `[[apps]]` block (nested tables such as
/// `[apps.details]` are skipped). The signature is not checked: nothing read
/// here is executed, the catalogue only names and colours the cards.
List<CraftApp> parseLauncherCatalog(String text) {
  final json = _decode(text);
  final toml = json is Map ? json['catalog'] : null;
  if (toml is! String) return const [];
  final out = <CraftApp>[];
  final seen = <String>{};
  for (final block in _tomlAppBlocks(toml)) {
    final app = _appFromBlock(block);
    if (app != null && seen.add(app.id)) out.add(app);
  }
  return out;
}

CraftApp? _appFromBlock(Map<String, Object?> b) {
  final id = b['id'];
  final name = b['name'];
  final repo = b['repo'];
  if (id is! String || !_slug.hasMatch(id) || id == craftLauncher.id) {
    return null;
  }
  final cleanName = name is String ? _oneLine(name, 40) : '';
  if (cleanName.isEmpty) return null;
  if (repo is! String || !_repo.hasMatch(repo)) return null;
  final flatpak = b['flatpak_id'];
  final tagline = b['tagline'];
  final publisher = b['publisher'];
  final color = b['color'];
  int? argb;
  if (color is List && color.length == 3 && color.every((c) => c is int)) {
    final c = [for (final v in color) (v as int).clamp(0, 255)];
    argb = 0xFF000000 | (c[0] << 16) | (c[1] << 8) | c[2];
  }
  // Third-party text that reaches the agent's context (`apps list`): one
  // short line, no control characters.
  final line = tagline is String ? _oneLine(tagline, 80) : null;
  final app = CraftApp(
    id: id,
    name: cleanName,
    labelIt:
        craftLabelsIt[id] ?? (line == null || line.isEmpty ? cleanName : line),
    repo: repo,
    tagline: line,
    publisher: publisher is String ? _oneLine(publisher, 40) : null,
    community: b['kind'] == 'community',
    color: argb,
    curated: false,
    flatpakId: flatpak is String && _flatpakId.hasMatch(flatpak)
        ? flatpak
        : null,
  );
  for (final known in craftLauncherApps) {
    if (known.id == id) return known.withLauncherInfo(app);
  }
  return app;
}

final _spaceLike = RegExp(r'[\t\n\r\v\f]+');
final _control = RegExp('[\u0000-\u001f\u007f-\u009f\u2028\u2029]');

/// [text] as one line: tabs and line breaks become spaces, other control
/// characters go, runs of spaces shrink, and it is cut at [max] characters.
String _oneLine(String text, int max) {
  final flat = text
      .replaceAll(_spaceLike, ' ')
      .replaceAll(_control, '')
      .replaceAll(RegExp(' {2,}'), ' ')
      .trim();
  return flat.length <= max ? flat : '${flat.substring(0, max - 1)}…';
}

/// The flat `key = value` pairs of every top-level `[[apps]]` block.
/// Values: basic strings, integers, arrays of those; anything else is
/// skipped.
Iterable<Map<String, Object?>> _tomlAppBlocks(String toml) sync* {
  Map<String, Object?>? current;
  var inApp = false;
  for (final raw in const LineSplitter().convert(toml)) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    if (line.startsWith('[')) {
      if (line == '[[apps]]') {
        if (current != null) yield current;
        current = <String, Object?>{};
        inApp = true;
      } else {
        inApp = false;
      }
      continue;
    }
    if (!inApp || current == null) continue;
    final eq = line.indexOf('=');
    if (eq <= 0) continue;
    final key = line.substring(0, eq).trim();
    final value = _tomlValue(line.substring(eq + 1).trim());
    if (value != null) current[key] = value;
  }
  if (current != null) yield current;
}

Object? _tomlValue(String v) {
  if (v.startsWith('"')) return _tomlString(v);
  if (v.startsWith('[') && v.endsWith(']')) {
    final inner = v.substring(1, v.length - 1).trim();
    if (inner.isEmpty) return const <Object>[];
    // Arrays of plain values only (no nested arrays, no commas in strings
    // that matter here: colours are numbers).
    final items = <Object>[];
    for (final part in inner.split(',')) {
      final item = _tomlValue(part.trim());
      if (item == null) return null;
      items.add(item);
    }
    return items;
  }
  return int.tryParse(v);
}

/// A TOML basic string on one line: its escapes are JSON's.
String? _tomlString(String v) {
  var end = 1;
  while (end < v.length) {
    if (v[end] == r'\') {
      end += 2;
      continue;
    }
    if (v[end] == '"') break;
    end++;
  }
  if (end >= v.length) return null;
  final decoded = _decode(v.substring(0, end + 1));
  return decoded is String ? decoded : null;
}

/// The twelve apps written here, enriched with what the Launcher's
/// catalogue says about them, then the apps only the Launcher knows (in its
/// order), then the Launcher itself.
List<CraftApp> mergeCraftCatalogue(List<CraftApp> launcherCatalogue) {
  final byId = {for (final a in launcherCatalogue) a.id: a};
  final curatedIds = {for (final a in craftSuite) a.id};
  return [
    for (final a in craftSuite)
      byId[a.id] == null ? a : a.withLauncherInfo(byId[a.id]!),
    for (final a in launcherCatalogue)
      if (!curatedIds.contains(a.id)) a,
    craftLauncher,
  ];
}

/// `~/.local/share/artcraft-launcher/installed.json`: the apps the Launcher
/// installed as AppImages. Only entries of kind AppImage with an absolute
/// path to a `.AppImage` and a version count; whether the file is still
/// there is the caller's check.
Map<String, CraftInstall> parseLauncherInstalled(String text) {
  final json = _decode(text);
  final apps = json is Map ? json['apps'] : null;
  if (apps is! Map) return const {};
  final out = <String, CraftInstall>{};
  apps.forEach((id, entry) {
    if (id is! String || !_slug.hasMatch(id) || entry is! Map) return;
    final kind = entry['kind'];
    final path = entry['path'];
    final version = entry['version'];
    if (kind != 'AppImage') return;
    if (path is! String || !path.startsWith('/') || path.contains('/../')) {
      return;
    }
    if (!path.endsWith('.AppImage')) return;
    out[id] = CraftInstall(
      version: version is String && _version.hasMatch(version) ? version : '',
      installation: 'user',
      kind: CraftInstallKind.appImage,
      path: path,
    );
  });
  return out;
}

/// One downloadable file of a release, as the ArtCraft feed lists it.
class CraftFeedAsset {
  const CraftFeedAsset({
    required this.name,
    required this.url,
    required this.sha256,
    required this.size,
  });

  final String name;

  /// Always HTTPS.
  final Uri url;

  /// Lowercase hex.
  final String sha256;

  /// Bytes; 0 when the feed does not say.
  final int size;
}

/// The latest release of one app in the ArtCraft feed.
class CraftLatest {
  const CraftLatest({required this.version, this.assets = const []});

  final String version;

  /// Only assets with an HTTPS url and a SHA-256: nothing else is ever
  /// downloaded.
  final List<CraftFeedAsset> assets;

  /// `<id>-<version>-linux-x86_64.AppImage`, if the release has one.
  CraftFeedAsset? get linuxAppImage {
    for (final a in assets) {
      if (a.name.endsWith('-$version-linux-x86_64.AppImage')) return a;
    }
    return null;
  }
}

/// The ArtCraft feed: the latest stable version of every app, with the
/// SHA-256 of every file. Three shapes, the same answer:
///
/// - the catalogue at `https://getartcraft.com/launcher-catalog.toml`, TOML
///   with a `releases` table per app;
/// - the Launcher's copy of it in `~/.cache/artcraft-launcher/feed.json`,
///   a JSON envelope `{catalog: <TOML>, signature}`;
/// - the JSON older Launchers cached there (`release_info.apps`), from an
///   address that answers 404 (seen 2026-12-26).
Map<String, CraftLatest> parseLauncherFeed(String text) {
  final json = _decode(text);
  final info = json is Map ? json['release_info'] : null;
  final toml = json is Map ? json['catalog'] : (json == null ? text : null);
  final apps = toml is String
      ? _tomlStableReleases(toml)
      : (info is Map ? info['apps'] : null);
  if (apps is! Map) return const {};
  final out = <String, CraftLatest>{};
  apps.forEach((id, entry) {
    if (id is! String || !_slug.hasMatch(id) || entry is! Map) return;
    final release = entry['latest_release'];
    if (release is! Map) return;
    final version = release['version'];
    if (version is! String || !_version.hasMatch(version)) return;
    final assets = <CraftFeedAsset>[];
    final raw = release['assets'];
    if (raw is List) {
      for (final a in raw) {
        final asset = _asset(a);
        if (asset != null) assets.add(asset);
      }
    }
    out[id] = CraftLatest(version: version, assets: assets);
  });
  return out;
}

/// `releases.stable` of `[launcher]` and of every `[[apps]]` block, in the
/// shape of the old JSON feed: id → `{latest_release: {…, assets: […]}}`.
/// Nightly and pre-release channels are not updates to offer: skipped.
Map<String, Object?> _tomlStableReleases(String toml) {
  final out = <String, Object?>{};
  var app = <String, Object?>{};
  var release = <String, Object?>{};
  var assets = <Object?>[];
  // The table the next `key = value` lines belong to; null = not ours.
  Map<String, Object?>? table;
  void close() {
    final id = app['id'];
    if (id is String && release.isNotEmpty) {
      out[id] = {'latest_release': release};
    }
  }

  for (final raw in const LineSplitter().convert(toml)) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    if (line.startsWith('[')) {
      switch (line) {
        case '[launcher]' || '[[apps]]':
          close();
          release = <String, Object?>{};
          assets = <Object?>[];
          table = app = <String, Object?>{};
        case '[launcher.releases.stable]' || '[apps.releases.stable]':
          table = release;
        case '[[launcher.releases.stable.assets]]' ||
            '[[apps.releases.stable.assets]]':
          table = <String, Object?>{};
          assets.add(table);
          release['assets'] = assets;
        default:
          table = null;
      }
      continue;
    }
    if (table == null) continue;
    final eq = line.indexOf('=');
    if (eq <= 0) continue;
    final value = _tomlValue(line.substring(eq + 1).trim());
    if (value != null) table[line.substring(0, eq).trim()] = value;
  }
  close();
  return out;
}

CraftFeedAsset? _asset(Object? a) {
  if (a is! Map) return null;
  final name = a['name'];
  final url = a['download_url'];
  final sha = a['sha256'];
  final size = a['size_bytes'];
  if (name is! String || name.contains('/')) return null;
  final uri = url is String ? Uri.tryParse(url) : null;
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return null;
  if (sha is! String || !_sha256.hasMatch(sha)) return null;
  return CraftFeedAsset(
    name: name,
    url: uri,
    sha256: sha.toLowerCase(),
    size: size is num ? size.toInt() : 0,
  );
}

/// `~/.cache/artcraft-launcher/releases.json`: the Launcher's own GitHub
/// cache for the apps the feed does not carry, keyed by repo. Mapped back
/// to app ids through [catalogue]; versions only (no checksums here).
Map<String, String> parseLauncherReleases(
  String text,
  List<CraftApp> catalogue,
) {
  final json = _decode(text);
  final entries = json is Map ? json['entries'] : null;
  if (entries is! Map) return const {};
  final byRepo = {for (final a in catalogue) a.repo.toLowerCase(): a.id};
  final out = <String, String>{};
  entries.forEach((repo, entry) {
    if (repo is! String || entry is! Map) return;
    final id = byRepo[repo.toLowerCase()];
    final release = entry['release'];
    final version = release is Map ? release['version'] : null;
    if (id == null || version is! String || !_version.hasMatch(version)) {
      return;
    }
    out[id] = version;
  });
  return out;
}

/// The program of the `Exec=` key of a desktop entry's `[Desktop Entry]`
/// group: the first word, unquoted, without field codes. Null when there is
/// none.
String? desktopExecPath(String text) {
  var inMain = false;
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    if (line.startsWith('[')) {
      inMain = line == '[Desktop Entry]';
      continue;
    }
    if (!inMain || !line.startsWith('Exec=')) continue;
    final exec = line.substring('Exec='.length).trim();
    if (exec.isEmpty) return null;
    if (exec.startsWith('"')) {
      final end = exec.indexOf('"', 1);
      if (end <= 1) return null;
      return exec.substring(1, end).replaceAll(r'\\', r'\');
    }
    return exec.split(RegExp(r'\s+')).first;
  }
  return null;
}
