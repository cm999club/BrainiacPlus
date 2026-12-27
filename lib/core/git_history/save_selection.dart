/// What goes into a version and what stays out: the list of «Salva
/// versione», without a widget (spec 2026-12-27-save-version §2). Pure Dart.
library;

import 'package:path/path.dart' as p;

import 'diff_model.dart';
import 'history_reader.dart';

enum ChangeFilter { all, modified, added, deleted }

/// A row of the list.
sealed class SaveRow {
  const SaveRow();
}

/// The files of one folder; `''` is the project's own.
class FolderRow extends SaveRow {
  const FolderRow(this.folder, this.changes, {required this.closed});
  final String folder;
  final List<WorkingChange> changes;
  final bool closed;

  /// Nothing in it is in git yet: `.gitignore` can cover it whole.
  bool get allNew => changes.every((c) => c.untracked);
}

class FileRow extends SaveRow {
  const FileRow(this.change);
  final WorkingChange change;
}

/// The title of what stays out, with what is under it.
class LeftOutRow extends SaveRow {
  const LeftOutRow({required this.ignored, required this.secrets});
  final List<WorkingChange> ignored;
  final List<WorkingChange> secrets;
}

/// The person's choices over [changes]. Only what differs from the default
/// is kept, so a file that appears while the dialog is open (a `.gitignore`
/// just written) comes in by itself.
class SaveSelection {
  SaveSelection(this.changes, {Map<String, bool> choices = const {}})
    : _choices = choices;

  final List<WorkingChange> changes;
  final Map<String, bool> _choices;

  /// The same choices over the changes read again.
  SaveSelection over(List<WorkingChange> changes) =>
      SaveSelection(changes, choices: _choices);

  /// Cannot be ticked: a secret, or a file with a conflict still to solve
  /// (saving it would save git's marks inside it).
  static bool locked(WorkingChange c) =>
      c.secret || c.kind == ChangeKind.conflict;

  /// Shown apart, at the bottom: secrets and files `.gitignore` covers.
  static bool leftOut(WorkingChange c) => c.secret || c.ignored;

  bool isIn(WorkingChange c) => !locked(c) && (_choices[c.path] ?? !leftOut(c));

  SaveSelection put(Iterable<WorkingChange> which, bool inside) =>
      SaveSelection(
        changes,
        choices: {
          ..._choices,
          for (final c in which)
            if (!locked(c)) c.path: inside,
        },
      );

  /// Only [c], nothing else.
  SaveSelection only(WorkingChange c) => put(changes, false).put([c], true);

  /// True, false, or null when some are and some are not; null also for a
  /// group with nothing to tick.
  bool? stateOf(Iterable<WorkingChange> which) {
    final free = [
      for (final c in which)
        if (!locked(c)) c,
    ];
    if (free.isEmpty) return false;
    final n = free.where(isIn).length;
    return n == 0
        ? false
        : n == free.length
        ? true
        : null;
  }

  List<WorkingChange> get chosen => [
    for (final c in changes)
      if (isIn(c)) c,
  ];

  /// Files git follows although `.gitignore` covers them, and that the
  /// person did not put in by hand.
  List<WorkingChange> get ignoredOut => [
    for (final c in changes)
      if (c.ignored && !c.secret && !isIn(c)) c,
  ];

  /// What [SaveAndUpdate.save] takes. [stopFollowing]: the ignored files
  /// leave git with this version, and stay on the disk.
  ({List<String> paths, List<String> renamedFrom, List<String> unfollow})
  toSave({required bool stopFollowing}) => (
    paths: [
      for (final c in chosen)
        if (!c.unfollowed) c.path,
    ],
    renamedFrom: [for (final c in chosen) ?c.oldPath],
    unfollow: [
      for (final c in chosen)
        if (c.unfollowed) c.path,
      if (stopFollowing)
        for (final c in ignoredOut) c.path,
    ],
  );
}

bool _passes(WorkingChange c, ChangeFilter filter, List<String> words) {
  final ok = switch (filter) {
    ChangeFilter.all => true,
    ChangeFilter.added => c.kind == ChangeKind.added,
    ChangeFilter.deleted => c.kind == ChangeKind.deleted,
    ChangeFilter.modified =>
      c.kind == ChangeKind.modified ||
          c.kind == ChangeKind.renamed ||
          c.kind == ChangeKind.conflict,
  };
  if (!ok) return false;
  final path = '${c.path}\n${c.oldPath ?? ''}'.toLowerCase();
  return words.every(path.contains);
}

/// The changes that pass [filter] and hold every word of [query] in their
/// path, whatever the case.
List<WorkingChange> visibleChanges(
  List<WorkingChange> changes, {
  ChangeFilter filter = ChangeFilter.all,
  String query = '',
}) {
  final words = query.toLowerCase().split(RegExp(r'\s+'))
    ..removeWhere((w) => w.isEmpty);
  return [
    for (final c in changes)
      if (_passes(c, filter, words)) c,
  ];
}

/// The rows of [visible]: the project's own files first, then folder by
/// folder in order, and at the end what stays out. A folder in [closed]
/// shows only its title.
List<SaveRow> saveRows(
  List<WorkingChange> visible, {
  Set<String> closed = const {},
}) {
  final folders = <String, List<WorkingChange>>{};
  final ignored = <WorkingChange>[];
  final secrets = <WorkingChange>[];
  for (final c in visible) {
    if (c.secret) {
      secrets.add(c);
    } else if (c.ignored) {
      ignored.add(c);
    } else {
      final dir = p.posix.dirname(c.path);
      (folders[dir == '.' ? '' : dir] ??= []).add(c);
    }
  }
  int byPath(WorkingChange a, WorkingChange b) =>
      a.path.toLowerCase().compareTo(b.path.toLowerCase());
  final names = folders.keys.toList()
    ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  return [
    for (final name in names) ...[
      FolderRow(
        name,
        folders[name]!..sort(byPath),
        closed: closed.contains(name),
      ),
      if (!closed.contains(name))
        for (final c in folders[name]!) FileRow(c),
    ],
    if (ignored.isNotEmpty || secrets.isNotEmpty) ...[
      LeftOutRow(ignored: ignored..sort(byPath), secrets: secrets),
      for (final c in ignored) FileRow(c),
      for (final c in secrets..sort(byPath)) FileRow(c),
    ],
  ];
}

/// Lines added and removed by [chosen], from the numbers of [stats].
({int added, int removed}) linesOf(
  Iterable<WorkingChange> chosen,
  Map<String, FileStat> stats,
) {
  var added = 0;
  var removed = 0;
  for (final c in chosen) {
    added += stats[c.path]?.added ?? 0;
    removed += stats[c.path]?.removed ?? 0;
  }
  return (added: added, removed: removed);
}

/// The model's message as the two fields of the dialog: the first line is
/// the name, the rest the details. The quotes and code fences some models
/// add around it are taken off.
({String title, String details}) splitMessage(String text) {
  var t = text.trim();
  final fence = RegExp(r'^```[a-z]*\n([\s\S]*?)\n?(?:```)?$').firstMatch(t);
  if (fence != null) t = fence.group(1)!.trim();
  final cut = t.indexOf('\n');
  var title = (cut < 0 ? t : t.substring(0, cut)).trim();
  final details = cut < 0 ? '' : t.substring(cut + 1).trim();
  for (final (a, b) in const [('"', '"'), ('`', '`'), ('«', '»')]) {
    if (title.length > 1 && title.startsWith(a) && title.endsWith(b)) {
      title = title.substring(1, title.length - 1).trim();
    }
  }
  return (title: title, details: details);
}

/// The commit message of a name and its details.
String joinMessage(String title, String details) {
  final d = details.trim();
  return d.isEmpty ? title.trim() : '${title.trim()}\n\n$d';
}
