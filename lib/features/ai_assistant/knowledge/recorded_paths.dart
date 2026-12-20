import 'package:path/path.dart' as p;

// Dart puro di proposito (F7 spec, commit 1): le esecuzioni lette da
// `run_touches.dart` e dalla migrazione degli id usano solo queste tre
// funzioni del registratore, e il registratore arriva a Flutter. Qui da
// sole, le leggono anche il server MCP e gli strumenti di `tool/`, che
// girano con `dart`.

/// The path a written file shows, relative to the folder the run worked in.
///
/// Prima il path restava com'era emesso dal modello, relativo o assoluto
/// (l'esecutore accetta entrambi): `lib/x.dart` e `/p/lib/x.dart` erano due
/// nodi per lo stesso file, e la futura chiave di unione fra run e codice
/// nasceva sporca. Ora, dentro il progetto [projectRoot] il path è relativo
/// alla radice, POSIX, con `.` e `..` risolti; fuori dal progetto è
/// assoluto e normalizzato. Senza progetto (la sandbox) si normalizza solo
/// la sintassi: un relativo resta relativo, un assoluto resta assoluto.
///
/// Since the F4 spec's commit 14 this is only the node's `path` prop, for
/// the view (`path:lib/` in the memory's query); the node's id is
/// [fileNodeId], absolute whenever there is a base.
String normalizeRecordedPath(String path, String? projectRoot) {
  if (projectRoot == null || projectRoot.isEmpty) {
    return p.posix.normalize(path);
  }
  final root = p.posix.normalize(projectRoot);
  final absolute = p.posix.normalize(
    p.posix.isAbsolute(path) ? path : p.posix.join(root, path),
  );
  return p.posix.isWithin(root, absolute)
      ? p.posix.relative(absolute, from: root)
      : absolute;
}

/// The base a run's written paths resolve against (F4 spec, D1): the
/// folder its executor worked in ([RunMeta.root]) or, for a run recorded
/// before roots were kept, its project. Null without either: such a run's
/// folder is unknown, and nothing guesses it (D2).
///
/// Null too when that folder is a relative path (a root typed as
/// «progetti»): relative to what is unknown, so it is no base. Before, the
/// id came out relative, the touches joined the base onto it a second
/// time, and the migration took it for a legacy id and nested it one
/// more level at every launch. A base is absolute or none: an id with a
/// base is always absolute, and the migration idempotent by construction.
String? recordBase(String? root, String? project) {
  final base = (root != null && root.isNotEmpty)
      ? root
      : (project != null && project.isNotEmpty)
      ? project
      : null;
  if (base == null || !p.posix.isAbsolute(base)) return null;
  return base;
}

/// The id of a file node (F4 spec, commit 14): `file:` and the absolute
/// POSIX path, normalised, whenever there is a [base] — so `lib/main.dart`
/// of two projects is two nodes, and the sandbox and rete7 (under it)
/// writing the same file is one. Without a base the path stays as written,
/// syntax normalised: relative paths of an unknown folder stay relative.
String fileNodeId(String path, String? base) {
  // A relative base is no base: see [recordBase].
  if (base == null || !p.posix.isAbsolute(base)) {
    return 'file:${p.posix.normalize(path)}';
  }
  final absolute = p.posix.isAbsolute(path) ? path : p.posix.join(base, path);
  return 'file:${p.posix.normalize(absolute)}';
}
