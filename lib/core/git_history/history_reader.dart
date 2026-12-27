/// Read-only questions to git for the project history (spec 2026-11-10
/// §6.2). Argument lists only; a failed call reads as empty or null and
/// never throws. Where «empty» is a real answer that someone acts on
/// ([HistoryReader.workingChanges]), a failure is null, never empty.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../services/github/gh_publisher.dart' show secretsAmong;
import '../services/github/project_repo.dart' show GitRunner;
import 'diff_model.dart';
import 'history_log.dart';

/// The «to» side meaning the files on disk, saved or not.
const String kWorkingTree = '';

/// Git's empty tree: what the first commit is compared with.
const String kEmptyTree = '4b825dc642cb6eb9a060e54bf8d69288fbee4904';

class AheadBehind {
  const AheadBehind({
    required this.ahead,
    required this.behind,
    required this.upstream,
  });

  /// Commits here that GitHub does not have (↑).
  final int ahead;

  /// Commits on GitHub that are not here (↓).
  final int behind;
  final String? upstream;
}

/// What happened to a file since the last saved version, in one word.
enum ChangeKind { added, modified, deleted, renamed, conflict }

class WorkingChange {
  const WorkingChange({
    required this.path,
    required this.code,
    required this.untracked,
    required this.secret,
    this.oldPath,
    this.ignored = false,
    this.unfollowed = false,
  });
  final String path;

  /// For a rename or copy, the path it came from; null otherwise.
  final String? oldPath;

  /// The two letters of `git status --porcelain`.
  final String code;
  final bool untracked;

  /// A file that must never be saved by the app (`.env`, keys…).
  final bool secret;

  /// `.gitignore` covers it, but git follows it already: ignoring does not
  /// stop git from following a file, so it keeps showing up among the
  /// changes until someone takes it out ([SaveAndUpdate.save] with
  /// `unfollow`).
  final bool ignored;

  /// Already taken out of git (`git rm --cached`) and still on the disk:
  /// saving it means the next version does not hold it any more.
  final bool unfollowed;

  /// The unmerged codes of `git status`: both sides touched the file.
  static const _conflicts = {'DD', 'AU', 'UD', 'UA', 'DU', 'AA', 'UU'};

  ChangeKind get kind {
    if (_conflicts.contains(code)) return ChangeKind.conflict;
    if (untracked || code[0] == 'A' || code == ' A') return ChangeKind.added;
    if (oldPath != null) return ChangeKind.renamed;
    if (code.contains('D')) return ChangeKind.deleted;
    return ChangeKind.modified;
  }
}

class HistoryReader {
  const HistoryReader(this.git);

  final GitRunner git;

  Future<String?> _out(String root, List<String> args) async {
    try {
      final r = await git(['-C', root, ...args]);
      return r.ok ? r.stdout : null;
    } catch (_) {
      return null;
    }
  }

  Future<List<HistoryCommit>> page(
    String root, {
    int skip = 0,
    int count = 200,
  }) async {
    try {
      final r = await git(logArgs(root, skip: skip, count: count));
      return r.ok ? parseLog(r.stdout) : const [];
    } catch (_) {
      return const [];
    }
  }

  Future<Set<String>> filesMatching(String root, String query) async {
    final q = query.trim();
    if (q.isEmpty) return const {};
    try {
      final r = await git(fileSearchArgs(root, q));
      if (!r.ok) return const {};
      return r.stdout
          .split('\n')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toSet();
    } catch (_) {
      return const {};
    }
  }

  /// The current branch, or null when HEAD is detached (or no repo).
  Future<String?> headBranch(String root) async {
    final out = await _out(root, ['symbolic-ref', '-q', '--short', 'HEAD']);
    final b = out?.trim();
    return b == null || b.isEmpty ? null : b;
  }

  /// HEAD's sha, or null in a repo with no commit yet.
  Future<String?> headSha(String root) async {
    final out = await _out(root, ['rev-parse', '--verify', '-q', 'HEAD']);
    final s = out?.trim();
    return s == null || s.isEmpty ? null : s;
  }

  /// The first parent of [sha], or [kEmptyTree] for a root commit.
  Future<String> parentOf(String root, String sha) async {
    final out = await _out(root, ['rev-parse', '--verify', '-q', '$sha^']);
    final s = out?.trim();
    return s == null || s.isEmpty ? kEmptyTree : s;
  }

  Future<AheadBehind?> aheadBehind(String root) async {
    final up = await _out(root, [
      'rev-parse',
      '--abbrev-ref',
      '--symbolic-full-name',
      '@{upstream}',
    ]);
    if (up == null || up.trim().isEmpty) return null;
    final counts = await _out(root, [
      'rev-list',
      '--left-right',
      '--count',
      'HEAD...@{upstream}',
    ]);
    final parts = counts?.trim().split(RegExp(r'\s+')) ?? const [];
    if (parts.length != 2) return null;
    return AheadBehind(
      ahead: int.tryParse(parts[0]) ?? 0,
      behind: int.tryParse(parts[1]) ?? 0,
      upstream: up.trim(),
    );
  }

  /// The files changed between [from] and [to]; [to] == [kWorkingTree]
  /// compares with the disk, new files included.
  Future<List<FileStat>> files(String root, String from, String to) async {
    final out = await _out(root, [
      'diff',
      '--numstat',
      '-z',
      '--find-renames',
      from,
      if (to != kWorkingTree) to,
    ]);
    final stats = out == null ? <FileStat>[] : parseNumstatZ(out);
    if (to != kWorkingTree) return stats;
    for (final path in await _untracked(root)) {
      stats.add(await _untrackedStat(root, path));
    }
    return stats;
  }

  Future<List<String>> _untracked(String root) async {
    final out = await _out(root, [
      'ls-files',
      '--others',
      '--exclude-standard',
      '-z',
    ]);
    if (out == null) return const [];
    return out.split('\x00').where((s) => s.isNotEmpty).toList();
  }

  Future<FileStat> _untrackedStat(String root, String path) async {
    try {
      final f = File(p.join(root, path));
      if (await f.length() > kMaxDiffBytes) {
        return FileStat(path: path, added: kMaxDiffLines + 1, removed: 0);
      }
      final bytes = await f.readAsBytes();
      if (bytes.contains(0)) return FileStat(path: path);
      final text = utf8.decode(bytes, allowMalformed: true);
      return FileStat(path: path, added: _lineCount(text), removed: 0);
    } on FileSystemException {
      return FileStat(path: path, added: 0, removed: 0);
    }
  }

  /// The diff of one file; binary and too-big files come back without
  /// text, with [FileDiff.binary] or [FileDiff.tooBig] set.
  Future<FileDiff?> fileDiff(
    String root,
    String from,
    String to,
    FileStat stat, {
    int context = 3,
  }) async {
    final guess = stat.oldPath != null
        ? FileChange.renamed
        : FileChange.modified;
    if (isTooBig(stat)) {
      return FileDiff(
        oldPath: stat.oldPath ?? stat.path,
        newPath: stat.path,
        change: guess,
        tooBig: true,
      );
    }
    final out = await _out(root, [
      'diff',
      '--no-color',
      '--no-ext-diff',
      '--find-renames',
      '-U$context',
      from,
      if (to != kWorkingTree) to,
      '--',
      ?stat.oldPath,
      stat.path,
    ]);
    final parsed = out == null ? const <FileDiff>[] : parseUnifiedDiff(out);
    final hit = parsed.where((d) => d.path == stat.path).firstOrNull;
    if (hit != null) return hit;
    if (to == kWorkingTree) return await _untrackedDiff(root, stat);
    return parsed.firstOrNull;
  }

  /// A new file shown as all added. Read as bytes and decoded leniently
  /// (a Latin-1 file still shows its lines, with U+FFFD for bad bytes);
  /// one that grew past [kMaxDiffBytes] since [stat] comes back tooBig.
  Future<FileDiff> _untrackedDiff(String root, FileStat stat) async {
    FileDiff summary({bool binary = false, bool tooBig = false}) => FileDiff(
      oldPath: stat.path,
      newPath: stat.path,
      change: FileChange.added,
      binary: binary,
      tooBig: tooBig,
    );
    if (stat.binary) return summary(binary: true);
    String text;
    try {
      final f = File(p.join(root, stat.path));
      if (await f.length() > kMaxDiffBytes) return summary(tooBig: true);
      final bytes = await f.readAsBytes();
      if (bytes.contains(0)) return summary(binary: true);
      text = utf8.decode(bytes, allowMalformed: true);
    } on FileSystemException {
      text = '';
    }
    final split = splitDiffLines(text);
    final ended = text.endsWith('\n');
    // Only a CR followed by `\n` is a CRLF end; on an unended last line
    // it is content.
    final lines = [
      for (var i = 0; i < split.length; i++)
        i == split.length - 1 && !ended ? (split[i], false) : stripCr(split[i]),
    ];
    return FileDiff(
      oldPath: stat.path,
      newPath: stat.path,
      change: FileChange.added,
      newNoNewline: text.isNotEmpty && !text.endsWith('\n'),
      hunks: [
        if (lines.isNotEmpty)
          Hunk(
            oldStart: 0,
            oldCount: 0,
            newStart: 1,
            newCount: lines.length,
            section: '',
            lines: [
              for (var i = 0; i < lines.length; i++)
                DiffLine(
                  LineKind.added,
                  lines[i].$1,
                  newNo: i + 1,
                  crlf: lines[i].$2,
                ),
            ],
          ),
      ],
    );
  }

  Future<String> commitBody(String root, String sha) async =>
      (await _out(root, ['log', '-1', '--format=%B', sha]))?.trim() ?? '';

  Future<List<String>> recentSubjects(String root, {int count = 10}) async {
    final out = await _out(root, ['log', '-n', '$count', '--format=%s']);
    if (out == null) return const [];
    return out.split('\n').where((s) => s.trim().isNotEmpty).toList();
  }

  /// The unsaved changes in [root], new files included: `[]` when there
  /// are none, null when `git status` failed (so «I could not look» is
  /// never mistaken for «nothing to put away»).
  Future<List<WorkingChange>?> workingChanges(String root) async {
    final out = await _out(root, [
      'status',
      '--porcelain=v1',
      '-z',
      '--untracked-files=all',
    ]);
    if (out == null) return null;
    final parts = out.split('\x00');
    final entries = <String, ({String code, String? oldPath})>{};
    for (var i = 0; i < parts.length; i++) {
      final e = parts[i];
      if (e.length < 4) continue;
      final code = e.substring(0, 2);
      final path = e.substring(3);
      // A rename or copy carries its old path in the next field.
      final moved = code.contains('R') || code.contains('C');
      final oldPath = moved && i + 1 < parts.length ? parts[++i] : null;
      // Taken out of the index but still there and not ignored, git lists
      // a file twice (`D ` and `??`): for the person it is one change.
      entries[path] = entries.containsKey(path)
          ? (code: ' M', oldPath: null)
          : (code: code, oldPath: oldPath);
    }
    final ignored = entries.isEmpty
        ? const <String>{}
        : await trackedIgnored(root);
    return [
      for (final MapEntry(key: path, value: e) in entries.entries)
        WorkingChange(
          path: path,
          code: e.code,
          untracked: e.code == '??',
          secret: secretsAmong(root, [path]).isNotEmpty,
          oldPath: e.oldPath,
          ignored: ignored.contains(path),
          unfollowed: e.code == 'D ' && _onDisk(root, path),
        ),
    ];
  }

  /// The files git follows although `.gitignore` covers them.
  Future<Set<String>> trackedIgnored(String root) async {
    final out = await _out(root, [
      'ls-files',
      '--cached',
      '--ignored',
      '--exclude-standard',
      '-z',
    ]);
    if (out == null) return const {};
    return out.split('\x00').where((s) => s.isNotEmpty).toSet();
  }

  /// The text of [path] as the last saved version holds it; null when it
  /// is not there or is not text.
  Future<String?> savedText(String root, String path) async {
    final out = await _out(root, ['show', 'HEAD:$path']);
    return out == null || out.contains('\x00') ? null : out;
  }

  static bool _onDisk(String root, String path) =>
      FileSystemEntity.typeSync(p.join(root, path), followLinks: false) !=
      FileSystemEntityType.notFound;
}

int _lineCount(String text) {
  if (text.isEmpty) return 0;
  final n = '\n'.allMatches(text).length;
  return text.endsWith('\n') ? n : n + 1;
}
