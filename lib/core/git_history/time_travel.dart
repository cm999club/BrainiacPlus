/// «Prova questa versione» and the way back (spec 2026-11-10 §6.3, §6.6).
///
/// The rule this file exists for: no action loses work. Unsaved changes go
/// into a stash **before** anything moves, the stash is found again by its
/// sha (the stash list is shared with other worktrees and sessions), and
/// it is dropped only after it was applied back.
///
/// Files git ignores (`.env`, local configs) are the person's too, and a
/// stash does not hold them: no move here may overwrite or delete one.
/// Every `switch` runs with `--no-overwrite-ignore`, and a version that
/// tracks a path where an ignored file sits is refused up front
/// ([ignoredFilesInTheWay]).
library;

import 'dart:convert';
import 'dart:io';

import '../services/github/gh_publisher.dart' show secretsAmong;
import '../services/github/project_repo.dart' show GitRunner;
import 'history_reader.dart';
import 'time_travel_state.dart';

/// Messages of the stashes the app makes; the only ones it shows or
/// touches.
const String kAppStashPrefix = 'brainiac:';

/// Why a write is refused on a folder that is not the root of its own
/// repository: git would act on the repository that contains it.
const String kNotRepoRoot =
    'Questa cartella non è la radice di un progetto git: non tocco niente.';

sealed class TravelOutcome {
  const TravelOutcome();
}

class TravelOk extends TravelOutcome {
  const TravelOk();
}

class TravelRefused extends TravelOutcome {
  const TravelRefused(this.reason);
  final String reason;
}

/// Back on the branch, but the changes did not go back on by themselves:
/// they are still in the stash [stashSha].
class TravelConflict extends TravelOutcome {
  const TravelConflict(this.stashSha, this.reason);
  final String stashSha;
  final String reason;
}

/// The person changed [files] files while in the past: save or cancel.
class TravelDirty extends TravelOutcome {
  const TravelDirty(this.files);
  final int files;
}

class AppStash {
  const AppStash({required this.sha, required this.message, required this.at});
  final String sha;
  final String message;
  final DateTime at;
}

String _stamp(DateTime t) =>
    '${t.year.toString().padLeft(4, '0')}-'
    '${t.month.toString().padLeft(2, '0')}-'
    '${t.day.toString().padLeft(2, '0')}-'
    '${t.hour.toString().padLeft(2, '0')}'
    '${t.minute.toString().padLeft(2, '0')}';

/// Where changes made while trying an old version are saved.
String trialBranchName(DateTime at) => 'prova/${_stamp(at)}';

/// How many file names a refusal spells out before «e altri N».
const int _namedFiles = 3;

/// The refusal for ignored [files] that a move would overwrite, naming the
/// first few.
String ignoredFilesRefusal(List<String> files) {
  final list = _namedList(files);
  return files.length == 1
      ? 'Non lo faccio: $list è un file ignorato da git che c\'è solo qui '
            'e verrebbe sovrascritto o cancellato. Spostalo o rinominalo '
            'prima.'
      : 'Non lo faccio: $list sono file ignorati da git che ci sono solo '
            'qui e verrebbero sovrascritti o cancellati. Spostali o '
            'rinominali prima.';
}

/// The first few of [files] in «», then «e altri N».
String _namedList(List<String> files) {
  final named = [for (final f in files.take(_namedFiles)) '«$f»'].join(', ');
  final rest = files.length - _namedFiles;
  return rest > 0 ? '$named e altri $rest' : named;
}

/// The refusal for a git error about files not in the repo that a move
/// would overwrite or delete («untracked working tree files would be
/// overwritten», «would lose untracked files»), naming the ones git lists;
/// null for any other error.
String? untrackedRefusalFromGit(String stderr) {
  if (!stderr.contains('untracked working tree files would be overwritten') &&
      !stderr.contains('would lose untracked files')) {
    return null;
  }
  final names = [
    for (final line in stderr.split('\n'))
      if (line.startsWith('\t') && line.trim().isNotEmpty) line.trim(),
  ];
  // git does not say whether they are ignored or just new.
  return names.isEmpty
      ? 'Non lo faccio: dei file che non sono nel progetto (nuovi o '
            'ignorati) verrebbero sovrascritti o cancellati. Spostali prima.'
      : names.length == 1
      ? 'Non lo faccio: ${_namedList(names)} non è nel progetto (nuovo o '
            'ignorato) e verrebbe sovrascritto o cancellato. Spostalo o '
            'rinominalo prima.'
      : 'Non lo faccio: ${_namedList(names)} non sono nel progetto (nuovi '
            'o ignorati) e verrebbero sovrascritti o cancellati. Spostali '
            'o rinominali prima.';
}

/// [ignoredFilesRefusal] for what [ignoredFilesInTheWay] finds on the way
/// to [target], a refusal when git could not check, or null when the way
/// is clear.
Future<String?> ignoredFilesProblem(
  GitRunner git,
  String root,
  String target,
) async {
  final hit = await ignoredFilesInTheWay(git, root, target);
  if (hit == null) {
    return 'Non riesco a controllare i file ignorati da git: non mi muovo.';
  }
  return hit.isEmpty ? null : ignoredFilesRefusal(hit);
}

/// Ignored files on disk at [root] that moving the work tree to [target]
/// would overwrite or delete. A path [target] tracks is in the way when:
/// - it is an ignored file here;
/// - here it is a folder holding ignored files (`build/` on disk, a file
///   `build` in [target]): the folder would go;
/// - one of its parents is an ignored file here;
/// - it lies in an ignored folder and something is already on disk at it,
///   or a parent of it inside that folder is not a folder.
///
/// Null when git could not tell (callers then refuse to move).
///
/// `reset --keep` has no `--no-overwrite-ignore`, and git's own check
/// misses the folder cases: this is the guard. For `switch`, `checkout`
/// and `merge` it also gives the refusal its words before git does.
Future<List<String>?> ignoredFilesInTheWay(
  GitRunner git,
  String root,
  String target,
) async {
  Future<String?> out(List<String> args) async {
    try {
      final r = await git(['-C', root, ...args]);
      return r.ok ? r.stdout : null;
    } catch (_) {
      return null;
    }
  }

  final ignoredOut = await out([
    'ls-files',
    '-z',
    '--others',
    '--ignored',
    '--exclude-standard',
    '--directory',
  ]);
  if (ignoredOut == null) return null;
  final ignored = ignoredOut.split('\x00').where((s) => s.isNotEmpty).toList();
  if (ignored.isEmpty) return const [];
  final trackedOut = await out(['ls-tree', '-r', '-z', '--name-only', target]);
  if (trackedOut == null) return null;

  final files = <String>{};
  final folders = <String>[];
  // Every folder on disk that holds an ignored entry (an ignored folder
  // holds itself), with one such entry to name.
  final holders = <String, String>{};
  for (final e in ignored) {
    final folder = e.endsWith('/');
    final bare = folder ? e.substring(0, e.length - 1) : e;
    (folder ? folders.add : files.add)(e);
    final parts = bare.split('/');
    for (var i = 1; i < parts.length + (folder ? 1 : 0); i++) {
      holders.putIfAbsent(parts.take(i).join('/'), () => e);
    }
  }

  final hit = <String>{};
  for (final path in trackedOut.split('\x00')) {
    if (path.isEmpty) continue;
    if (files.contains(path)) {
      hit.add(path);
      continue;
    }
    final holder = holders[path];
    if (holder != null) {
      hit.add(holder);
      continue;
    }
    final parts = path.split('/');
    final parent = [
      for (var i = 1; i < parts.length; i++) parts.take(i).join('/'),
    ].where(files.contains).firstOrNull;
    if (parent != null) {
      hit.add(parent);
      continue;
    }
    final inFolder = folders.where(path.startsWith).firstOrNull;
    if (inFolder == null) continue;
    final depth = inFolder.split('/').length - 1;
    for (var i = depth + 1; i <= parts.length; i++) {
      final at = parts.take(i).join('/');
      final type = FileSystemEntity.typeSync('$root/$at', followLinks: false);
      if (type == FileSystemEntityType.notFound) break;
      if (i == parts.length || type != FileSystemEntityType.directory) {
        hit.add(at);
        break;
      }
    }
  }
  return hit.toList()..sort();
}

const String _conflict =
    'Le tue modifiche non si riapplicano da sole: sono al sicuro in '
    '«Modifiche messe da parte».';

/// How many paths one `git add` gets, to stay under the argument limit.
const int _addBatch = 200;

const String _noStatus =
    'Non riesco a leggere lo stato dei file: non mi sposto.';

class TimeTravel {
  TimeTravel(this.git, {DateTime Function()? now})
    : _now = now ?? DateTime.now,
      _reader = HistoryReader(git);

  final GitRunner git;
  final DateTime Function() _now;
  final HistoryReader _reader;

  Future<({bool ok, String out, String err})> _git(
    String root,
    List<String> args,
  ) async {
    try {
      final r = await git(['-C', root, ...args]);
      return (ok: r.ok, out: r.stdout, err: r.stderr);
    } catch (e) {
      return (ok: false, out: '', err: '$e');
    }
  }

  /// How many files are unsaved, or null when git could not tell.
  Future<int?> _dirtyCount(String root) async =>
      (await _reader.workingChanges(root))?.length;

  Future<String?> _ignoredRefusal(String root, String target) =>
      ignoredFilesProblem(git, root, target);

  /// Leaves the branch for [sha], with the unsaved changes put away first.
  /// Refused, with nothing moved, when [sha] tracks a path where an ignored
  /// file of the person sits (the stash would not hold it).
  ///
  /// Refused, with nothing moved, when the unsaved changes cannot be read
  /// or put away. If git then fails to move and the changes do not go
  /// back on, the answer is a [TravelConflict] naming the stash that
  /// holds them.
  Future<TravelOutcome> enter(String root, String sha) async {
    if (readTimeTravelSync(root) != null) {
      return const TravelRefused(
        'Stai già provando una versione: torna al presente prima.',
      );
    }
    final head = await _reader.headSha(root);
    if (head == null) {
      return const TravelRefused('Non ci sono ancora versioni salvate.');
    }
    final branch = await _reader.headBranch(root);
    if (branch == null) {
      return const TravelRefused(
        'Sei già su una versione staccata: torna a un ramo prima.',
      );
    }
    final target = await _git(root, [
      'rev-parse',
      '--verify',
      '-q',
      '$sha^{commit}',
    ]);
    if (!target.ok || target.out.trim().isEmpty) {
      return const TravelRefused('Questa versione non esiste più.');
    }
    final trial = target.out.trim();
    final ignored = await _ignoredRefusal(root, trial);
    if (ignored != null) return TravelRefused(ignored);
    final at = _now();

    final dirty = await _dirtyCount(root);
    if (dirty == null) return const TravelRefused(_noStatus);
    String? stashSha;
    if (dirty > 0) {
      stashSha = await stashAway(root, 'time-travel');
      if (stashSha == null) {
        return const TravelRefused(
          'Non sono riuscito a mettere al sicuro le modifiche: non mi muovo.',
        );
      }
    }

    final state = TimeTravelState(
      branch: branch,
      headSha: head,
      trialSha: trial,
      stashSha: stashSha,
      at: at,
    );
    if (!_writeState(root, state)) {
      const why = 'Non riesco a scrivere nella cartella .git.';
      if (stashSha != null && !await _applyAndDrop(root, stashSha)) {
        return TravelConflict(stashSha, '$why $_conflict');
      }
      return const TravelRefused(why);
    }

    final moved = await _git(root, [
      'switch',
      '--no-overwrite-ignore',
      '--detach',
      trial,
    ]);
    if (!moved.ok) {
      _deleteState(root);
      var err = moved.err.trim();
      while (err.endsWith('.')) {
        err = err.substring(0, err.length - 1).trimRight();
      }
      final why =
          untrackedRefusalFromGit(moved.err) ??
          (err.isEmpty
              ? 'git non si è spostato'
              : 'git non si è spostato: $err');
      if (stashSha != null && !await _applyAndDrop(root, stashSha)) {
        final sentence = why.endsWith('.') ? why : '$why.';
        return TravelConflict(stashSha, '$sentence $_conflict');
      }
      return TravelRefused(why);
    }
    return const TravelOk();
  }

  /// Back to the branch, with the changes put away by [enter]. Changes
  /// made in the past are never thrown away: without [saveDirtyAs] the
  /// answer is [TravelDirty]; with it they become a commit on that branch.
  /// Secrets among them (`.env`, `*.pem`…) are refused as by a save: the
  /// answer is a [TravelRefused] naming them, nothing is committed and the
  /// trial goes on.
  /// Ignored files made in the past that the branch tracks are not
  /// overwritten: the answer is a [TravelRefused] naming them, and the
  /// trial goes on.
  /// Refused, trial kept, when the unsaved changes cannot be read.
  Future<TravelOutcome> returnToPresent(
    String root, {
    String? saveDirtyAs,
  }) async {
    final state = readTimeTravelSync(root);
    if (state == null) {
      return const TravelRefused('Non stai provando nessuna versione.');
    }
    final ignored = await _ignoredRefusal(root, state.branch);
    if (ignored != null) return TravelRefused(ignored);
    final changes = await _reader.workingChanges(root);
    if (changes == null) return const TravelRefused(_noStatus);
    if (changes.isNotEmpty) {
      if (saveDirtyAs == null) return TravelDirty(changes.length);
      final saved = await _saveTo(root, saveDirtyAs, state.trialSha, changes);
      if (saved != null) return TravelRefused(saved);
    } else if (await _reader.headBranch(root) == null &&
        await _reader.headSha(root) != state.trialSha) {
      // Commits made in the past (here or in a terminal) would be left
      // behind by the switch: a branch keeps them.
      final keep = await _git(root, [
        'branch',
        await freeBranchName(root, trialBranchName(_now())),
        'HEAD',
      ]);
      if (!keep.ok) {
        return TravelRefused(
          'Non riesco a tenere i commit fatti nel passato: '
          '${keep.err.trim()}',
        );
      }
    }
    final back = await _git(root, [
      'switch',
      '--no-overwrite-ignore',
      state.branch,
    ]);
    if (!back.ok) {
      return TravelRefused(
        untrackedRefusalFromGit(back.err) ??
            'Non riesco a tornare su ${state.branch}: ${back.err.trim()}',
      );
    }
    _deleteState(root);
    final stash = state.stashSha;
    if (stash != null && !await _applyAndDrop(root, stash)) {
      return TravelConflict(stash, _conflict);
    }
    return const TravelOk();
  }

  /// Commits [changes] (the ones made in the past, as read once by the
  /// caller) on a new branch [name]; null when done, else the refusal.
  /// Secrets (the same rule as `SaveAndUpdate.save`, via
  /// [WorkingChange.secret]) are refused before anything moves: no branch,
  /// no commit, the files stay on disk. Only the checked paths are staged
  /// (a file born after the check stays out), taken literally and in
  /// batches so a long list fits on the command line; the index is checked
  /// again before the commit. When staging, the check or the commit fails,
  /// HEAD goes back where it was and [name] is deleted.
  Future<String?> _saveTo(
    String root,
    String name,
    String trialSha,
    List<WorkingChange> changes,
  ) async {
    final secrets = [
      for (final c in changes)
        if (c.secret) c.path,
    ];
    if (secrets.isNotEmpty) {
      return 'Questi file non si salvano: ${_namedList(secrets)}.';
    }
    final before = await _reader.headSha(root);
    if (before == null) return _noStatus;
    final created = await _git(root, ['switch', '-c', name]);
    if (!created.ok) {
      return 'Non riesco a creare il ramo $name: ${created.err.trim()}';
    }
    // From here every failure goes back to [before] and drops [name], so a
    // retry starts clean. The index keeps what was added: same content.
    Future<String> undo(String why) async {
      await _git(root, ['switch', '--detach', before]);
      await _git(root, ['branch', '-D', name]);
      return why;
    }

    final paths = [
      for (final c in changes) ...[
        // Only what differs in the work tree: the index already holds the
        // rest (a `git rm` is `D `, and git refuses a path that matches
        // nothing), and the commit takes the whole index.
        if (c.code[1] != ' ') c.path,
        // A rename only in the work tree (` R`) still has its old path in
        // the index; a staged one (`R `) already records the deletion.
        if (c.code[1] == 'R') ?c.oldPath,
      ],
    ];
    for (var i = 0; i < paths.length; i += _addBatch) {
      final added = await _git(root, [
        '--literal-pathspecs',
        'add',
        '-A',
        '--',
        ...paths.skip(i).take(_addBatch),
      ]);
      if (!added.ok) {
        return undo('Non riesco a salvare le modifiche: ${added.err.trim()}');
      }
    }
    // Whatever reached the index meanwhile (a terminal) is checked too.
    final staged = await _git(root, ['diff', '--cached', '--name-only', '-z']);
    if (!staged.ok) return undo(_noStatus);
    final late = secretsAmong(
      root,
      staged.out.split('\x00').where((s) => s.isNotEmpty),
    );
    if (late.isNotEmpty) {
      return undo('Questi file non si salvano: ${_namedList(late)}.');
    }
    final short = trialSha.length > 7 ? trialSha.substring(0, 7) : trialSha;
    final committed = await _git(root, [
      'commit',
      '-q',
      '-m',
      'chore: changes made while trying $short',
    ]);
    if (!committed.ok) {
      return undo('Non riesco a salvare le modifiche: ${committed.err.trim()}');
    }
    return null;
  }

  /// «Tienila (nuovo ramo)»: a branch [name] at the version being tried,
  /// with the changes put away by [enter] applied on top.
  Future<TravelOutcome> keepAsBranch(String root, String name) async {
    final state = readTimeTravelSync(root);
    if (state == null) {
      return const TravelRefused('Non stai provando nessuna versione.');
    }
    final created = await _git(root, ['switch', '-c', name]);
    if (!created.ok) {
      return TravelRefused(
        'Non riesco a creare il ramo $name: ${created.err.trim()}',
      );
    }
    _deleteState(root);
    final stash = state.stashSha;
    if (stash != null && !await _applyAndDrop(root, stash)) {
      return TravelConflict(stash, _conflict);
    }
    return const TravelOk();
  }

  /// After a crash: if the state was written but git never left the
  /// branch, put the changes back and forget the trial. Otherwise the
  /// trial goes on and the banner shows it.
  Future<TravelOutcome> resume(String root) async {
    final state = readTimeTravelSync(root);
    if (state == null) return const TravelOk();
    final branch = await _reader.headBranch(root);
    final head = await _reader.headSha(root);
    if (branch != state.branch || head != state.headSha) {
      return const TravelOk();
    }
    _deleteState(root);
    final stash = state.stashSha;
    if (stash != null &&
        await _stashIndex(root, stash) != null &&
        !await _applyAndDrop(root, stash)) {
      return TravelConflict(stash, _conflict);
    }
    return const TravelOk();
  }

  /// The stashes the app made (`brainiac:` messages), newest first.
  Future<List<AppStash>> appStashes(String root) async {
    final r = await _git(root, ['stash', 'list', '--format=%H%x00%gs%x00%ct']);
    if (!r.ok) return const [];
    final out = <AppStash>[];
    for (final line in const LineSplitter().convert(r.out)) {
      final f = line.split('\x00');
      if (f.length < 3) continue;
      final message = _messageOf(f[1]);
      if (!message.startsWith(kAppStashPrefix)) continue;
      out.add(
        AppStash(
          sha: f[0],
          message: message,
          at: DateTime.fromMillisecondsSinceEpoch(
            (int.tryParse(f[2]) ?? 0) * 1000,
          ),
        ),
      );
    }
    return out;
  }

  /// Puts every unsaved change, new files included, into a stash whose
  /// message is `brainiac:<kind>:<time>`; returns its sha, or null when
  /// nothing was put away (or it failed).
  Future<String?> stashAway(String root, String kind) async {
    final message = '$kAppStashPrefix$kind:${_now().toIso8601String()}';
    final pushed = await _git(root, [
      'stash',
      'push',
      '--include-untracked',
      '-m',
      message,
    ]);
    return pushed.ok ? _stashByMessage(root, message) : null;
  }

  /// [base], or `base-2`, `base-3`… when a branch already has that name.
  Future<String> freeBranchName(String root, String base) async {
    var name = base;
    for (
      var n = 2;
      (await _git(root, [
        'rev-parse',
        '--verify',
        '-q',
        'refs/heads/$name',
      ])).ok;
      n++
    ) {
      name = '$base-$n';
    }
    return name;
  }

  /// «Riapplica»: the changes of [stashSha] back on the files; dropped only
  /// when they went on cleanly.
  Future<TravelOutcome> reapply(String root, String stashSha) async =>
      await _applyAndDrop(root, stashSha)
      ? const TravelOk()
      : TravelConflict(stashSha, _conflict);

  /// «Vedi»: the patch of [stashSha], new files included.
  Future<String> showStash(String root, String stashSha) async {
    final r = await _git(root, [
      'stash',
      'show',
      '-p',
      '--include-untracked',
      '--no-color',
      stashSha,
    ]);
    return r.ok ? r.out : '';
  }

  /// Drops the stash entry with [sha], wherever it is in the list now.
  Future<bool> dropBySha(String root, String sha) async {
    final index = await _stashIndex(root, sha);
    if (index == null) return false;
    final r = await _git(root, ['stash', 'drop', '-q', 'stash@{$index}']);
    if (!r.ok) return false;
    return await _stashIndex(root, sha) == null;
  }

  Future<bool> _applyAndDrop(String root, String sha) async {
    final applied = await _git(root, ['stash', 'apply', '-q', sha]);
    if (!applied.ok) return false;
    await dropBySha(root, sha);
    return true;
  }

  Future<int?> _stashIndex(String root, String sha) async {
    final r = await _git(root, ['stash', 'list', '--format=%H']);
    if (!r.ok) return null;
    final shas = const LineSplitter().convert(r.out);
    final i = shas.indexOf(sha);
    return i < 0 ? null : i;
  }

  Future<String?> _stashByMessage(String root, String message) async {
    final r = await _git(root, ['stash', 'list', '--format=%H%x00%gs']);
    if (!r.ok) return null;
    for (final line in const LineSplitter().convert(r.out)) {
      final f = line.split('\x00');
      if (f.length == 2 && _messageOf(f[1]) == message) return f[0];
    }
    return null;
  }

  /// `On main: <message>` → `<message>`.
  static String _messageOf(String subject) {
    final i = subject.indexOf(': ');
    return i < 0 ? subject : subject.substring(i + 2);
  }

  bool _writeState(String root, TimeTravelState state) {
    try {
      final path = timeTravelFile(root);
      if (path == null) return false;
      final f = File(path);
      f.parent.createSync(recursive: true);
      final tmp = File('$path.tmp')
        ..writeAsStringSync(jsonEncode(state.toJson()), flush: true);
      tmp.renameSync(f.path);
      return true;
    } on FileSystemException {
      return false;
    }
  }

  void _deleteState(String root) {
    try {
      final path = timeTravelFile(root);
      if (path != null) File(path).deleteSync();
    } on FileSystemException {
      // Already gone.
    }
  }
}
