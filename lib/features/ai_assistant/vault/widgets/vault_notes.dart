import 'dart:isolate';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../knowledge/knowledge_graph.dart';
import '../obsidian_app.dart';
import '../vault_bases.dart' show runsBaseName;
import '../vault_manifest.dart';
import '../vault_plan.dart' show projectSource;
import '../vault_settings.dart';
import '../vault_sync.dart';
import '../vault_writer.dart' show resolveMemoryPath;

// Where the «Obsidian» buttons look (F6 spec §9.4, §16 commit 22): the
// vault's own manifest, read off the UI thread after every export. A
// button shows only with the vault on, on Linux, with Obsidian installed,
// and only where the manifest has the note and the user did not remove it
// (`gone`) — in a vault of this memory: another's notes are not this
// memory's runs (D11).

/// The app's notes in the vault, by their source in the memory (§8.1):
/// what an «Obsidian» button opens.
class VaultNotes {
  const VaultNotes(this.bySource);

  /// The path in the vault of each note the manifest has, by source; the
  /// ones the user removed are not here.
  final Map<String, String> bySource;

  /// The note of the run whose node is [runId].
  String? ofRun(String runId) => bySource[runId];

  /// `Esecuzioni.base`, wherever its name is frozen.
  String? get runs => bySource['base:$runsBaseName'];

  /// The note of the file at [absolutePath]: one a run touched, or one of
  /// the code layer (both are `file:` and the path).
  String? ofFile(String absolutePath) => p.posix.isAbsolute(absolutePath)
      ? bySource['file:${p.posix.normalize(absolutePath)}']
      : null;

  /// The note of a node of the memory: a run; a file, by its absolute id,
  /// or — a relative one — as recorded without a folder (`rel:`); a
  /// project, by its folder, or by a name only one project note has.
  String? ofNode(GraphNode node) {
    switch (node.type) {
      case NodeType.task:
        return ofRun(node.id);
      case NodeType.file:
        final path = _after(node.id, 'file:');
        if (path == null) return null;
        if (p.posix.isAbsolute(path)) return ofFile(path);
        return bySource['rel:${node.props['path'] ?? path}'];
      case NodeType.project:
        final key = _after(node.id, 'project:');
        if (key == null) return null;
        if (p.posix.isAbsolute(key)) {
          return bySource[projectSource(p.posix.normalize(key))];
        }
        String? found;
        for (final MapEntry(key: source, value: path) in bySource.entries) {
          final folder = _after(source, 'project:');
          if (folder == null || p.posix.basename(folder) != key) continue;
          // Two projects of that name: which one is not known.
          if (found != null) return null;
          found = path;
        }
        return found;
      case NodeType.config ||
          NodeType.command ||
          NodeType.agent ||
          NodeType.note ||
          NodeType.unknown:
        return null;
    }
  }

  static String? _after(String id, String prefix) =>
      id.startsWith(prefix) && id.length > prefix.length
      ? id.substring(prefix.length)
      : null;
}

/// The notes of the vault at [root], whose instance records into
/// [memory]: null without a manifest that reads, or when the vault is
/// another memory's. Reads the manifest and nothing else; never throws.
VaultNotes? readVaultNotes(String root, {String? memory}) {
  try {
    final read = readVaultManifest(root);
    if (read is! ManifestLoaded) return null;
    final manifest = read.manifest;
    if (memory != null &&
        resolveMemoryPath(manifest.memory) != resolveMemoryPath(memory)) {
      return null;
    }
    final bySource = <String, String>{};
    for (final path in manifest.entries.keys.toList()..sort()) {
      final entry = manifest.entries[path]!;
      if (!entry.gone) bySource.putIfAbsent(entry.source, () => path);
    }
    return VaultNotes(Map.unmodifiable(bySource));
  } catch (_) {
    return null;
  }
}

/// Reads [VaultNotes] in an isolate: a seam for the tests.
final vaultNotesReaderProvider =
    Provider<Future<VaultNotes?> Function(String root, String? memory)>(
      (ref) =>
          (root, memory) =>
              Isolate.run(() => readVaultNotes(root, memory: memory)),
    );

/// The notes an «Obsidian» button can open, read again after every export;
/// null — no button — with the vault off, not on Linux, without Obsidian,
/// or without a vault of this memory.
final vaultNotesProvider = FutureProvider.autoDispose<VaultNotes?>((ref) async {
  if (!ref.watch(vaultSupportedProvider)) return null;
  final (enabled, chosen) = ref.watch(
    vaultSettingsProvider.select((s) => (s.enabled, s.root)),
  );
  if (!enabled) return null;
  ref.watch(vaultSyncProvider.select((s) => s.at));
  final memory = ref.watch(vaultMemoryPathProvider);
  final read = ref.watch(vaultNotesReaderProvider);
  final installed = ref.watch(obsidianInstalledProvider.future);
  final places = ref.watch(vaultPlacesFutureProvider.future);
  if (!await installed) return null;
  final root = VaultSettings(root: chosen).rootIn((await places).documents);
  return read(root, memory);
});
