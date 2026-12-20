import 'dart:io';

import 'package:path/path.dart' as p;

import '../heretic_job.dart';
import '../heretic_local_models.dart';

/// Where to look for models on this machine.
class HereticScanRoots {
  const HereticScanRoots({required this.hfHub, required this.folders});

  /// From the environment as Hugging Face reads it: `HF_HUB_CACHE`, else
  /// `HF_HOME/hub`, else `XDG_CACHE_HOME/huggingface/hub`, else
  /// `~/.cache/huggingface/hub`; the folders are the app's model folders
  /// and Heretic's own saved models.
  factory HereticScanRoots.of(String home, Map<String, String> env) {
    String? nonEmpty(String? v) => v == null || v.isEmpty ? null : v;
    final hub =
        nonEmpty(env['HF_HUB_CACHE']) ??
        (nonEmpty(env['HF_HOME']) == null
            ? null
            : p.join(env['HF_HOME']!, 'hub')) ??
        p.join(
          nonEmpty(env['XDG_CACHE_HOME']) ?? p.join(home, '.cache'),
          'huggingface',
          'hub',
        );
    return HereticScanRoots(
      hfHub: hub,
      folders: [
        (
          path: HereticPaths(home).modelsRoot,
          source: HereticModelSource.heretic,
        ),
        (path: p.join(home, 'ai', 'models'), source: HereticModelSource.folder),
        (path: p.join(home, 'models'), source: HereticModelSource.folder),
      ],
    );
  }

  final String hfHub;
  final List<({String path, HereticModelSource source})> folders;
}

/// How deep a folder walk goes, and how many folders it reads at most: a
/// model folder is `models/<engine>/<name>` or so, and the walk must end
/// fast on a home full of other things.
const _maxDepth = 4;
const _maxDirs = 3000;

/// Folder names a walk never enters: Ollama's store (blobs without names,
/// never safetensors), virtual environments, caches and version control.
const _skipped = {
  'ollama',
  'blobs',
  'manifests',
  '.venv',
  'venv',
  'node_modules',
  '__pycache__',
  '.git',
  '.cache',
};

/// Every model the roots hold, sorted as the card lists them. Runs well in
/// an isolate: it reads the disk and returns values.
Future<List<HereticLocalModel>> scanHereticModels(
  HereticScanRoots roots,
) async {
  final found = <HereticLocalModel>[];
  found.addAll(await _scanHub(roots.hfHub));
  final seen = <String>{};
  for (final root in roots.folders) {
    final budget = _Budget(_maxDirs);
    await _walk(root.path, root.source, 0, budget, found, seen);
  }
  return sortHereticModels(found);
}

/// What one folder the person chose is: a model, or why not. Null when the
/// folder does not exist.
Future<HereticLocalModel?> inspectHereticFolder(String path) async {
  final dir = Directory(path);
  if (!await dir.exists()) return null;
  return _model(
    path,
    name: p.basename(path),
    source: HereticModelSource.folder,
    ref: HereticModelRef.parse(path),
  );
}

class _Budget {
  _Budget(this.left);
  int left;
}

Future<void> _walk(
  String path,
  HereticModelSource source,
  int depth,
  _Budget budget,
  List<HereticLocalModel> out,
  Set<String> seen,
) async {
  if (budget.left-- <= 0) return;
  final dir = Directory(path);
  List<FileSystemEntity> entries;
  try {
    if (!await dir.exists()) return;
    // A folder reached twice (a link, a root inside another) counts once.
    final real = await dir.resolveSymbolicLinks();
    if (!seen.add(real)) return;
    entries = await dir.list(followLinks: false).toList();
  } on FileSystemException {
    return;
  }
  final names = [for (final e in entries) p.basename(e.path)];
  final hasConfig = names.contains('config.json');
  final hasGguf = names.any((n) => n.toLowerCase().endsWith('.gguf'));
  if (hasConfig || hasGguf) {
    final model = await _model(
      path,
      name: p.basename(path),
      source: source,
      ref: HereticModelRef.parse(path),
      entries: entries,
    );
    if (model != null) out.add(model);
    return;
  }
  if (depth >= _maxDepth) return;
  for (final e in entries) {
    if (e is! Directory) continue;
    final name = p.basename(e.path);
    if (name.startsWith('.') || _skipped.contains(name)) continue;
    await _walk(e.path, source, depth + 1, budget, out, seen);
  }
}

/// The models of the Hugging Face cache: one per `models--owner--name`,
/// read in the snapshot `refs/main` points at (else the newest).
Future<List<HereticLocalModel>> _scanHub(String hub) async {
  final out = <HereticLocalModel>[];
  final dir = Directory(hub);
  try {
    if (!await dir.exists()) return out;
    await for (final e in dir.list(followLinks: false)) {
      if (e is! Directory) continue;
      final id = hfIdOfCacheFolder(p.basename(e.path));
      if (id == null) continue;
      final snapshot = await _snapshotOf(e.path);
      if (snapshot == null) continue;
      final model = await _model(
        snapshot,
        name: id,
        source: HereticModelSource.hfCache,
        ref: HereticModelRef.parse(id),
      );
      if (model != null) out.add(model);
    }
  } on FileSystemException {
    return out;
  }
  return out;
}

Future<String?> _snapshotOf(String repo) async {
  final snapshots = Directory(p.join(repo, 'snapshots'));
  if (!await snapshots.exists()) return null;
  final main = File(p.join(repo, 'refs', 'main'));
  if (await main.exists()) {
    final rev = (await main.readAsString()).trim();
    if (RegExp(r'^[0-9a-f]{40}$').hasMatch(rev)) {
      final d = p.join(snapshots.path, rev);
      if (await Directory(d).exists()) return d;
    }
  }
  Directory? newest;
  DateTime? when;
  await for (final e in snapshots.list(followLinks: false)) {
    if (e is! Directory) continue;
    final m = (await e.stat()).modified;
    if (when == null || m.isAfter(when)) {
      newest = e;
      when = m;
    }
  }
  return newest?.path;
}

/// The model in [path]: its verdict from `config.json` and its files, and
/// the size of its weights (links followed: the cache's files are links to
/// its blobs). A GGUF folder counts its `.gguf` files.
Future<HereticLocalModel?> _model(
  String path, {
  required String name,
  required HereticModelSource source,
  required HereticModelRef? ref,
  List<FileSystemEntity>? entries,
}) async {
  try {
    final list =
        entries ?? await Directory(path).list(followLinks: false).toList();
    final names = [for (final e in list) p.basename(e.path)];
    String? config;
    if (names.contains('config.json')) {
      final f = File(p.join(path, 'config.json'));
      // A config.json is a few KB; a huge one is not a model's.
      if (await f.length() < 1024 * 1024) config = await f.readAsString();
    }
    final v = hereticVerdictOf(configText: config, fileNames: names);
    final weightExt = v.verdict == HereticModelVerdict.gguf
        ? '.gguf'
        : '.safetensors';
    var bytes = 0;
    for (final n in names) {
      if (!n.toLowerCase().endsWith(weightExt)) continue;
      try {
        bytes += (await File(p.join(path, n)).stat()).size;
      } on FileSystemException {
        continue;
      }
    }
    final usable = v.verdict == HereticModelVerdict.usable && ref != null;
    return HereticLocalModel(
      name: name,
      path: path,
      source: source,
      verdict: v.verdict,
      ref: usable ? ref : null,
      bytes: bytes,
      architecture: v.architecture,
      dtype: v.dtype,
    );
  } on FileSystemException {
    return null;
  }
}
