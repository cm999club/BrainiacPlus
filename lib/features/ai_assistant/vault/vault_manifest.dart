import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'vault_fingerprint.dart';

// The vault's ownership manifest and its journal (F6 spec §8.1, §8.3, D4).
// Pure Dart (D20): `dart:io` only, it runs in the export's isolate.
//
// The manifest is the proof of what the app wrote: for every file, its
// kind, its source in the memory and its three fingerprints. It is the one
// thing in the vault the app reads back (D1), so it is saved atomically —
// a copy in `tmp/`, flushed, renamed over the old one — and an interrupted
// save leaves the old one whole. Every write of an export is first a line
// in the journal, flushed, and only then renamed into place: an export cut
// short picks its finished writes up from the journal (§8.3).

/// The app's hidden folder in the vault: not `.brainiac/`, which already
/// means a project's folder to the app (§3.2).
const String vaultHiddenDir = '.brainiac-vault';

/// The manifest's schema; a manifest of any other is unreadable.
const int vaultManifestSchema = 1;

/// The kinds of file the manifest knows (§3.2).
const Set<String> vaultEntryKinds = {
  'home',
  'run',
  'file',
  'code',
  'project',
  'recap',
  'canvas',
  'base',
};

/// One file the app wrote.
class VaultEntry {
  const VaultEntry({
    required this.kind,
    required this.source,
    required this.raw,
    required this.content,
    required this.own,
    this.gone = false,
    this.touched,
    this.runs,
    this.ownVersion,
  });

  /// One of [vaultEntryKinds].
  final String kind;

  /// What in the memory the file comes from (`task:…`, `file:/abs`,
  /// `rel:<path>`, `project:/abs`, `recap:<day>`, `canvas:/abs`,
  /// `base:<name>`, `home`): the key its frozen name is found by (D6).
  final String source;

  /// The fingerprints of what the app last wrote or adopted (§8.2).
  final String raw;
  final String content;
  final String own;

  /// The file is no longer where the manifest has it, and no rename was
  /// found: it is not written again until the user asks (§8.3).
  final bool gone;

  /// For a `file` or `code` note: a run wrote the file at least once.
  final bool? touched;

  /// For a recap: the runs it counts, so it only grows (D14).
  final List<String>? runs;

  /// The version of the fingerprints [own] was computed by, when it is
  /// older than this build's ([vaultFingerprintVersion]): an entry of an
  /// older manifest whose file the writer could not check yet — not there,
  /// or changed. Null: this build's.
  final int? ownVersion;

  VaultFingerprints get fingerprints =>
      VaultFingerprints(raw: raw, content: content, own: own);

  /// [fingerprints] are this build's: given, they end [ownVersion], unless
  /// one is given too.
  VaultEntry copyWith({
    String? kind,
    String? source,
    VaultFingerprints? fingerprints,
    bool? gone,
    bool? touched,
    List<String>? runs,
    int? ownVersion,
  }) => VaultEntry(
    kind: kind ?? this.kind,
    source: source ?? this.source,
    raw: fingerprints?.raw ?? raw,
    content: fingerprints?.content ?? content,
    own: fingerprints?.own ?? own,
    gone: gone ?? this.gone,
    touched: touched ?? this.touched,
    runs: runs ?? this.runs,
    ownVersion: ownVersion ?? (fingerprints == null ? this.ownVersion : null),
  );

  Map<String, Object?> toJson() => {
    'kind': kind,
    'source': source,
    'raw': raw,
    'content': content,
    'own': own,
    'gone': gone,
    'touched': ?touched,
    'runs': ?runs,
    'ownVersion': ?ownVersion,
  };

  /// Throws a [FormatException] when [json] is not an entry.
  factory VaultEntry.fromJson(Object? json) {
    if (json is! Map) throw const FormatException('an entry is an object');
    final kind = _string(json, 'kind');
    if (!vaultEntryKinds.contains(kind)) {
      throw FormatException('an unknown kind of entry: $kind');
    }
    final runs = json['runs'];
    if (runs != null && (runs is! List || runs.any((r) => r is! String))) {
      throw const FormatException('runs is a list of ids');
    }
    return VaultEntry(
      kind: kind,
      source: _string(json, 'source'),
      raw: _string(json, 'raw'),
      content: _string(json, 'content'),
      own: _string(json, 'own'),
      gone: _bool(json, 'gone') ?? false,
      touched: _bool(json, 'touched'),
      runs: runs == null ? null : List<String>.unmodifiable(runs),
      ownVersion: _version(json, 'ownVersion'),
    );
  }
}

/// What the last export that rescanned a project of the code layer said
/// of it (§8.5): an export that leaves the project out of scope says it
/// again, in the project's note and in the links to its code notes.
class VaultCodeVerdict {
  const VaultCodeVerdict({required this.inVault, this.files});

  /// Its code notes are in the vault: written, and linked to. False when
  /// the layer held the project back (a scan it does not believe, too many
  /// files or notes): its notes stay where they are, unlinked.
  final bool inVault;

  /// The files of its scan; null when the scan failed.
  final int? files;

  Map<String, Object?> toJson() => {'inVault': inVault, 'files': ?files};

  factory VaultCodeVerdict.fromJson(Object? json) {
    if (json is Map && json['inVault'] is bool) {
      final files = json['files'];
      if (files == null || files is int) {
        return VaultCodeVerdict(
          inVault: json['inVault'] as bool,
          files: files as int?,
        );
      }
    }
    throw const FormatException('a verdict is inVault, and files if known');
  }

  @override
  bool operator ==(Object other) =>
      other is VaultCodeVerdict &&
      other.inVault == inVault &&
      other.files == files;

  @override
  int get hashCode => Object.hash(inVault, files);

  @override
  String toString() => 'VaultCodeVerdict(inVault: $inVault, files: $files)';
}

/// The manifest of a vault: which memory it projects, what the app wrote.
class VaultManifest {
  const VaultManifest({
    required this.memory,
    required this.createdAt,
    this.app = 'BrainiacPlus',
    this.fingerprints = vaultFingerprintVersion,
    this.preseeded = false,
    this.exportedAt,
    this.dirs = const [],
    this.scans = const {},
    this.verdicts = const {},
    this.entries = const {},
  });

  /// Informative: which app wrote it.
  final String app;

  /// The version of the fingerprints its entries hold (§8.2): 1 for a
  /// manifest without it, which the F6 as shipped wrote. An entry computed
  /// by an older one says so ([VaultEntry.ownVersion]).
  final int fingerprints;

  /// The memory file this vault projects, its path resolved (D11).
  final String memory;

  /// `.obsidian/` was seeded once, at creation (D9).
  final bool preseeded;

  final DateTime createdAt;
  final DateTime? exportedAt;

  /// The folders the app created, to remove only when empty (§8.4).
  final List<String> dirs;

  /// The files of each project's last trusted scan, by its path: the guard
  /// of the code notes' deletions (§8.4).
  final Map<String, int> scans;

  /// What the last export that rescanned each project of the code layer
  /// said of it, by its path: what an export that leaves it out of scope
  /// says (§8.5). A manifest of the F6 as shipped has none: there, [scans]
  /// stands in for it until the project's next rescan.
  final Map<String, VaultCodeVerdict> verdicts;

  /// Every file the app wrote, by its path in the vault.
  final Map<String, VaultEntry> entries;

  VaultManifest copyWith({
    String? memory,
    int? fingerprints,
    bool? preseeded,
    DateTime? exportedAt,
    List<String>? dirs,
    Map<String, int>? scans,
    Map<String, VaultCodeVerdict>? verdicts,
    Map<String, VaultEntry>? entries,
  }) => VaultManifest(
    app: app,
    fingerprints: fingerprints ?? this.fingerprints,
    memory: memory ?? this.memory,
    preseeded: preseeded ?? this.preseeded,
    createdAt: createdAt,
    exportedAt: exportedAt ?? this.exportedAt,
    dirs: dirs ?? this.dirs,
    scans: scans ?? this.scans,
    verdicts: verdicts ?? this.verdicts,
    entries: entries ?? this.entries,
  );

  /// The JSON of §8.1: `schema` first, folders and entries sorted by path,
  /// so the same manifest is always the same bytes.
  Map<String, Object?> toJson() {
    final paths = entries.keys.toList()..sort();
    final scanned = scans.keys.toList()..sort();
    final judged = verdicts.keys.toList()..sort();
    return {
      'schema': vaultManifestSchema,
      'fingerprints': fingerprints,
      'app': app,
      'memory': memory,
      'preseeded': preseeded,
      'createdAt': createdAt.toUtc().toIso8601String(),
      'exportedAt': ?exportedAt?.toUtc().toIso8601String(),
      'dirs': [...dirs]..sort(),
      'scans': {
        for (final s in scanned) s: {'files': scans[s]},
      },
      if (judged.isNotEmpty)
        'verdicts': {for (final v in judged) v: verdicts[v]!.toJson()},
      'entries': {for (final path in paths) path: entries[path]!.toJson()},
    };
  }

  /// Throws a [FormatException] when [json] is not a manifest of
  /// [vaultManifestSchema].
  factory VaultManifest.fromJson(Map<String, Object?> json) {
    final schema = json['schema'];
    if (schema != vaultManifestSchema) {
      throw FormatException('schema $schema, not $vaultManifestSchema');
    }
    final dirs = json['dirs'] ?? const [];
    if (dirs is! List || dirs.any((d) => d is! String)) {
      throw const FormatException('dirs is a list of paths');
    }
    final scans = json['scans'] ?? const {};
    if (scans is! Map) throw const FormatException('scans is an object');
    final verdicts = json['verdicts'] ?? const {};
    if (verdicts is! Map) {
      throw const FormatException('verdicts is an object');
    }
    final entries = json['entries'] ?? const {};
    if (entries is! Map) throw const FormatException('entries is an object');
    final exported = json['exportedAt'];
    return VaultManifest(
      app: json['app'] is String ? json['app']! as String : 'BrainiacPlus',
      fingerprints: _version(json, 'fingerprints') ?? 1,
      memory: _string(json, 'memory'),
      preseeded: _bool(json, 'preseeded') ?? false,
      createdAt: _date(_string(json, 'createdAt')),
      exportedAt: exported == null ? null : _date(_string(json, 'exportedAt')),
      dirs: List<String>.unmodifiable(dirs),
      scans: Map.unmodifiable({
        for (final MapEntry(:key, :value) in scans.entries)
          '$key': switch (value) {
            {'files': final int files} => files,
            _ => throw FormatException('a scan without files: $key'),
          },
      }),
      verdicts: Map.unmodifiable({
        for (final MapEntry(:key, :value) in verdicts.entries)
          '$key': VaultCodeVerdict.fromJson(value),
      }),
      entries: Map.unmodifiable({
        for (final MapEntry(:key, :value) in entries.entries)
          '$key': VaultEntry.fromJson(value),
      }),
    );
  }
}

String _string(Map<dynamic, dynamic> json, String key) {
  final v = json[key];
  if (v is! String) throw FormatException('$key is not a string');
  return v;
}

bool? _bool(Map<dynamic, dynamic> json, String key) {
  final v = json[key];
  if (v == null || v is bool) return v as bool?;
  throw FormatException('$key is not true or false');
}

/// A version of the fingerprints: a whole number from 1, or none.
int? _version(Map<dynamic, dynamic> json, String key) {
  final v = json[key];
  if (v == null || (v is int && v >= 1)) return v as int?;
  throw FormatException('$key is not a version');
}

DateTime _date(String s) {
  final d = DateTime.tryParse(s);
  if (d == null) throw FormatException('not a date: $s');
  return d;
}

// ── Reading and saving ─────────────────────────────────────────────────

/// What reading a vault's manifest found.
sealed class VaultManifestRead {
  const VaultManifestRead();
}

/// There is no manifest: a new vault, or one whose manifest was removed.
class ManifestMissing extends VaultManifestRead {
  const ManifestMissing();
}

/// There is a file, and it is not a manifest this app reads: another
/// schema, broken JSON, wrong shapes, not a file at all.
class ManifestUnreadable extends VaultManifestRead {
  const ManifestUnreadable(this.reason);
  final String reason;
}

class ManifestLoaded extends VaultManifestRead {
  const ManifestLoaded(this.manifest);
  final VaultManifest manifest;
}

/// `<root>/.brainiac-vault/manifest.json`.
String vaultManifestPath(String vaultRoot) =>
    p.join(vaultRoot, vaultHiddenDir, 'manifest.json');

/// `<root>/.brainiac-vault/tmp/`: where every file is written before its
/// rename; emptied at the start of every export (§8.3).
String vaultTmpDir(String vaultRoot) =>
    p.join(vaultRoot, vaultHiddenDir, 'tmp');

/// The folder [rel] of the vault at [vaultRoot] — a relative path, such as
/// `.brainiac-vault/tmp` — made one level at a time where missing, never
/// the vault's folder itself: a vault moved or deleted meanwhile is not
/// made again where it was (§3.1). Throws a [FileSystemException] when the
/// vault's folder is not there, or something that is not a folder is on
/// the way.
Directory makeVaultDir(String vaultRoot, String rel) {
  var dir = vaultRoot;
  for (final part in p.split(rel)) {
    dir = p.join(dir, part);
    Directory(dir).createSync();
  }
  return Directory(dir);
}

/// Whether the folder at [vaultRoot] holds the app's records of a vault:
/// its manifest, readable or not, or — the manifest lost — the journal or
/// `tmp/` every export leaves in `.brainiac-vault/`. Such a folder is the
/// app's vault, its manifest rebuilt by adoption (§8.3, §13). «Togli le
/// note dell'app» removes all three: the copies in `backup/` alone are not
/// a vault (§19.4). Never throws.
bool holdsVaultRecords(String vaultRoot) =>
    [
      vaultManifestPath(vaultRoot),
      VaultJournal(vaultRoot).path,
      vaultTmpDir(vaultRoot),
    ].any(
      (path) =>
          FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound,
    );

/// The manifest of the vault at [vaultRoot]. Never throws.
VaultManifestRead readVaultManifest(String vaultRoot) {
  final path = vaultManifestPath(vaultRoot);
  try {
    if (FileSystemEntity.typeSync(path) == FileSystemEntityType.notFound) {
      return const ManifestMissing();
    }
    final json = jsonDecode(File(path).readAsStringSync());
    if (json is! Map<String, Object?>) {
      return const ManifestUnreadable('not a JSON object');
    }
    return ManifestLoaded(VaultManifest.fromJson(json));
  } on FormatException catch (e) {
    return ManifestUnreadable(e.message);
  } on FileSystemException catch (e) {
    return ManifestUnreadable(e.message);
  } catch (e) {
    return ManifestUnreadable('$e');
  }
}

var _saves = 0;

/// Saves [manifest] in the vault at [vaultRoot], atomically: a copy in
/// `tmp/`, flushed, renamed over the old one. [beforeRename] runs between
/// the two, for the tests of an interrupted save. Throws a
/// [FileSystemException] when the disk refuses, or the vault's folder is
/// not there (it is not made again); the old manifest is then still whole.
void saveVaultManifest(
  String vaultRoot,
  VaultManifest manifest, {
  void Function()? beforeRename,
}) {
  final tmp = makeVaultDir(vaultRoot, p.join(vaultHiddenDir, 'tmp'));
  final copy = File(
    p.join(
      tmp.path,
      'manifest-$pid-${DateTime.now().microsecondsSinceEpoch}-${_saves++}.json',
    ),
  );
  copy.writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert(manifest.toJson())}\n',
    flush: true,
  );
  beforeRename?.call();
  copy.renameSync(vaultManifestPath(vaultRoot));
}

// ── The journal ────────────────────────────────────────────────────────

/// One write of an export, recorded before its rename.
class VaultJournalEntry {
  const VaultJournalEntry({
    required this.path,
    required this.kind,
    required this.source,
    required this.raw,
    required this.content,
    required this.own,
    this.touched,
    this.runs,
  });

  /// The file's path in the vault.
  final String path;
  final String kind;
  final String source;
  final String raw;
  final String content;
  final String own;
  final bool? touched;
  final List<String>? runs;

  Map<String, Object?> toJson() => {
    'path': path,
    'kind': kind,
    'source': source,
    'raw': raw,
    'content': content,
    'own': own,
    'touched': ?touched,
    'runs': ?runs,
  };

  /// Throws a [FormatException] when [json] is not a journal line.
  factory VaultJournalEntry.fromJson(Object? json) {
    if (json is! Map) throw const FormatException('a line is an object');
    final entry = VaultEntry.fromJson(json);
    return VaultJournalEntry(
      path: _string(json, 'path'),
      kind: entry.kind,
      source: entry.source,
      raw: entry.raw,
      content: entry.content,
      own: entry.own,
      touched: entry.touched,
      runs: entry.runs,
    );
  }
}

/// The journal of the vault at [vaultRoot]: `journal.jsonl`, one JSON line
/// per write.
class VaultJournal {
  VaultJournal(this.vaultRoot);

  final String vaultRoot;

  String get path => p.join(vaultRoot, vaultHiddenDir, 'journal.jsonl');

  /// Adds [entry] as one line, flushed to the disk before it returns. A
  /// last line torn by a crash or a full disk is ended first, so it never
  /// swallows this one: [read] skips the torn line alone. Never makes the
  /// vault's folder again ([makeVaultDir]).
  void append(VaultJournalEntry entry) {
    makeVaultDir(vaultRoot, vaultHiddenDir);
    final file = File(path).openSync(mode: FileMode.append);
    try {
      final length = file.lengthSync();
      var torn = false;
      if (length > 0) {
        file.setPositionSync(length - 1);
        torn = file.readByteSync() != 0x0A;
      }
      file
        ..setPositionSync(length)
        ..writeFromSync(
          utf8.encode('${torn ? '\n' : ''}${jsonEncode(entry.toJson())}\n'),
        )
        ..flushSync();
    } finally {
      file.closeSync();
    }
  }

  /// Every whole line, in order. A line that does not read — torn by a
  /// crash or a full disk, even inside a letter that is not ASCII; the last
  /// one, or one [append] ended — is skipped: each line is decoded on its
  /// own. Empty when there is no journal.
  List<VaultJournalEntry> read() {
    final file = File(path);
    if (!file.existsSync()) return const [];
    final bytes = file.readAsBytesSync();
    final out = <VaultJournalEntry>[];
    var start = 0;
    while (start < bytes.length) {
      var end = bytes.indexOf(0x0A, start);
      if (end < 0) end = bytes.length;
      final line = bytes.sublist(start, end);
      start = end + 1;
      try {
        final text = utf8.decode(line);
        if (text.trim().isEmpty) continue;
        out.add(VaultJournalEntry.fromJson(jsonDecode(text)));
      } on FormatException {
        continue;
      }
    }
    return out;
  }

  /// Empties the journal, flushed: its writes are in a saved manifest.
  void truncate() {
    makeVaultDir(vaultRoot, vaultHiddenDir);
    final file = File(path);
    file.writeAsStringSync('', flush: true);
  }
}

/// [manifest] with the writes [lines] record whose file still has their
/// bytes ([rawOnDisk] gives a path's `raw`, or null when it is not there):
/// the writes an interrupted export finished. A file changed since is left
/// out; the last line about a path wins; what the journal does not say of
/// an entry it replaces (`touched`, `runs`) is kept.
VaultManifest replayJournal(
  VaultManifest manifest,
  Iterable<VaultJournalEntry> lines, {
  required String? Function(String path) rawOnDisk,
}) {
  final last = <String, VaultJournalEntry>{};
  for (final line in lines) {
    last[line.path] = line;
  }
  final entries = Map<String, VaultEntry>.of(manifest.entries);
  for (final line in last.values) {
    if (rawOnDisk(line.path) != line.raw) continue;
    final before = entries[line.path];
    entries[line.path] = VaultEntry(
      kind: line.kind,
      source: line.source,
      raw: line.raw,
      content: line.content,
      own: line.own,
      touched: line.touched ?? before?.touched,
      runs: line.runs ?? before?.runs,
    );
  }
  return manifest.copyWith(entries: entries);
}

/// The `raw` fingerprint of the file at [path] in the vault at
/// [vaultRoot], or null when there is no such file or it does not read.
String? rawOfVaultFile(String vaultRoot, String path) {
  try {
    final file = File(p.join(vaultRoot, path));
    if (!file.existsSync()) return null;
    return sha256Hex(file.readAsBytesSync());
  } on FileSystemException {
    return null;
  }
}
