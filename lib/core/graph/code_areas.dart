/// The folders a project's code lives in, at a depth a model reads in one
/// line (F7 spec §3.8, §4.1). Pure Dart, over a [SourceGraph].
///
/// La mappa del codice nel contesto dell'agente non può elencare 214 file:
/// dice dove stanno, per aree. Un'area è una cartella del progetto con i
/// file di codice che ci stanno sotto (test, documenti e piattaforme no).
/// La profondità è la più profonda con al più [budget] cartelle; poi
/// l'area che tiene più di [splitShare] del codice si apre di un livello,
/// finché la lista resta entro [cap]: così in bp `lib/presentation/screens/`
/// (metà del codice) si apre nelle sue foglie, e `screens/cart/` è sulla
/// mappa (F7-Q8).
library;

import 'source_graph.dart';

/// One folder of a project's code and the code files under it.
class CodeArea {
  const CodeArea(this.folder, this.files);

  /// Project-relative, `/`-separated, without a trailing slash; `.` for the
  /// project root.
  final String folder;

  /// Indices into the graph's files, ascending: the code files under
  /// [folder] that no deeper area takes.
  final List<int> files;

  @override
  String toString() => 'CodeArea($folder, ${files.length})';
}

/// The areas of [source]'s code files ([SourceKind.code]), the largest
/// first, then by folder path; empty without code.
///
/// - The depth is the deepest at which the code's folders, cut to it, are
///   at most [budget] (at least the top level): a file less deep than it
///   stays in its own folder.
/// - Then, up to [maxSplits] times, the largest area holding more than
///   [splitShare] of the code files opens one level: its subfolders become
///   areas, and the files directly in it stay in it. A folder with a
///   single subfolder opens through it, as one opening. An area whose
///   files all sit directly in it cannot open (it stays, whatever its
///   size), nor one whose opening would make the list longer than [cap]:
///   the next largest is tried.
/// - Deterministic: the result depends only on the graph's files.
List<CodeArea> codeAreas(
  SourceGraph source, {
  int budget = 14,
  int cap = 40,
  double splitShare = 0.35,
  int maxSplits = 4,
}) {
  final code = <int>[];
  final segments = <List<String>>[];
  var deepest = 0;
  for (var i = 0; i < source.fileCount; i++) {
    if (source.kindOf(i) != SourceKind.code) continue;
    final path = source.files[i];
    final slash = path.lastIndexOf('/');
    final folder = slash < 0
        ? const <String>[]
        : path.substring(0, slash).split('/');
    code.add(i);
    segments.add(folder);
    if (folder.length > deepest) deepest = folder.length;
  }
  if (code.isEmpty) return const [];

  String prefix(List<String> folder, int depth) =>
      depth == 0 ? '.' : folder.take(depth).join('/');

  var depth = 1;
  for (var d = 1; d <= deepest; d++) {
    final distinct = {
      for (final s in segments) prefix(s, s.length < d ? s.length : d),
    };
    if (distinct.length > budget) break;
    depth = d;
  }

  final opened = <String>{};
  Map<String, List<int>> group() {
    final out = <String, List<int>>{};
    for (var k = 0; k < code.length; k++) {
      final s = segments[k];
      var d = s.length < depth ? s.length : depth;
      var key = prefix(s, d);
      // Un'area aperta passa i suoi file al livello sotto.
      while (d < s.length && opened.contains(key)) {
        d++;
        key = prefix(s, d);
      }
      (out[key] ??= <int>[]).add(code[k]);
    }
    return out;
  }

  var areas = group();
  final stuck = <String>{};
  for (var split = 0; split < maxSplits; split++) {
    final candidates =
        [
          for (final MapEntry(key: folder, value: files) in areas.entries)
            if (files.length > splitShare * code.length &&
                !stuck.contains(folder))
              (folder, files),
        ]..sort(
          (a, b) => a.$2.length != b.$2.length
              ? b.$2.length.compareTo(a.$2.length)
              : a.$1.compareTo(b.$1),
        );
    Map<String, List<int>>? next;
    for (final (folder, files) in candidates) {
      final added = <String>[];
      var key = folder;
      Map<String, List<int>>? grouped;
      while (true) {
        opened.add(key);
        added.add(key);
        final g = group();
        if (g.length > areas.length) {
          grouped = g;
          break;
        }
        // Stesso numero di aree: i file stanno tutti in una sola
        // sottocartella (si apre anche quella) o tutti qui (indivisibile).
        final child = g.entries
            .firstWhere((e) => e.value.contains(files.first))
            .key;
        if (child == key) break;
        key = child;
      }
      if (grouped == null || grouped.length > cap) {
        opened.removeAll(added);
        stuck.add(folder);
        continue;
      }
      next = grouped;
      break;
    }
    if (next == null) break;
    areas = next;
  }

  final out = [
    for (final MapEntry(key: folder, value: files) in areas.entries)
      CodeArea(folder, List.unmodifiable(files..sort())),
  ];
  out.sort(
    (a, b) => a.files.length != b.files.length
        ? b.files.length.compareTo(a.files.length)
        : a.folder.compareTo(b.folder),
  );
  return List.unmodifiable(out);
}
