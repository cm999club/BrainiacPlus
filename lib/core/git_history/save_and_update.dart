/// «Salva versione» and «Aggiorna da GitHub» (spec 2026-11-10 §2.6, §6.7):
/// they take the place of the old «Sincronizza». Saving commits only the
/// files the person ticked; updating downloads only when nothing has to be
/// rewritten (`merge --ff-only`), never a rebase, never a merge commit.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../services/github/gh_publisher.dart' show secretsAmong;
import '../services/github/project_repo.dart' show GitRunner;
import 'git_dir.dart';
import 'history_log.dart';
import 'history_reader.dart';
import 'time_travel.dart';

const String kDivergedText =
    "Qui e su GitHub ci sono commit diversi: unirli è un'operazione che "
    'questa pagina non fa.';

const String kPushBehindText =
    'GitHub ha commit che qui non ci sono: prima «Aggiorna da GitHub».';

/// What a failed `git push` means, in words; never a hint to force it.
String explainPushFailure(String stderr) {
  final low = stderr.toLowerCase();
  if (low.contains('without `workflows` permission') ||
      low.contains('without `workflow` scope')) {
    return 'GitHub non accetta modifiche ai file di `.github/workflows` da '
        'questo accesso: gli manca il permesso «Workflows». La versione '
        'resta salvata sul computer.';
  }
  if (low.contains('gh013') || low.contains('push protection')) {
    return 'GitHub ha trovato una chiave o una password in quello che parte '
        'e ha fermato tutto. Toglila dalle versioni prima di pubblicare.';
  }
  if (low.contains('gh006') || low.contains('protected branch')) {
    return 'Questo ramo su GitHub è protetto: pubblica su un ramo nuovo e '
        'apri una pull request.';
  }
  if (low.contains('repository not found') ||
      low.contains('error: 403') ||
      low.contains('permission to ') ||
      low.contains('permission denied')) {
    return 'GitHub non fa scrivere questo accesso nel repository: controlla '
        "l'account e che l'app BrainiacPlus sia accesa su quel repository.";
  }
  if (low.contains('could not read username') ||
      low.contains('authentication failed') ||
      low.contains('error: 401')) {
    return 'GitHub non ti riconosce: accedi di nuovo e riprova.';
  }
  if (low.contains('could not resolve host') ||
      low.contains('failed to connect') ||
      low.trim() == 'timeout') {
    return 'GitHub non risponde: controlla la rete e riprova. La versione '
        'resta salvata sul computer.';
  }
  if (stderr.contains('non-fast-forward') ||
      stderr.contains('fetch first') ||
      stderr.contains('[rejected]')) {
    return kPushBehindText;
  }
  final line = stderr
      .split('\n')
      .map((l) => l.trim())
      .firstWhere((l) => l.isNotEmpty, orElse: () => '');
  return 'Push non riuscito: $line';
}

class UpdatePreview {
  const UpdatePreview({
    this.noUpstream = false,
    this.upToDate = false,
    this.diverged = false,
    this.incoming = const [],
    this.thrownAway = const [],
    this.error,
  });

  /// The branch follows nothing on GitHub.
  final bool noUpstream;

  /// Nothing to download.
  final bool upToDate;

  /// Commits on both sides: this page does not join them.
  final bool diverged;

  /// What would arrive, newest first.
  final List<HistoryCommit> incoming;

  /// Shas among [incoming] that a `riserva/*` branch holds: commits thrown
  /// away with «Butta via» that the update would bring back.
  final List<String> thrownAway;
  final String? error;
}

class SaveAndUpdate {
  SaveAndUpdate(this.git, {required this.network})
    : _reader = HistoryReader(git);

  final GitRunner git;

  /// The runner for `fetch`: it may wait on the network for minutes. The
  /// app's runner disables git's HTTPS credential prompt; an ssh passphrase
  /// or host-key question on /dev/tty still waits until its timeout. A
  /// failure, a timeout included (exit 124 «timeout»), comes back as
  /// [UpdatePreview.error].
  final GitRunner network;
  final HistoryReader _reader;

  Future<({bool ok, String out, String err})> _run(
    GitRunner runner,
    String root,
    List<String> args,
  ) async {
    try {
      final r = await runner(['-C', root, ...args]);
      return (ok: r.ok, out: r.stdout, err: r.stderr);
    } catch (e) {
      return (ok: false, out: '', err: '$e');
    }
  }

  /// A commit of [paths] only, written by the person (their git config,
  /// no agent environment). Secrets are refused, not skipped in silence.
  /// Refused with [kNotRepoRoot] when [root] is not the root of its own
  /// repository (git would commit in the one that contains it).
  ///
  /// [renamedFrom]: where the renamed files among [paths] came from, so
  /// that the version holds the whole move and the old name does not stay
  /// behind, half removed. [unfollow]: files that git stops following from
  /// this version on; they stay on the disk, untouched.
  Future<TravelOutcome> save(
    String root,
    List<String> paths,
    String message, {
    List<String> renamedFrom = const [],
    List<String> unfollow = const [],
  }) async {
    if (gitDirAt(root) == null) return const TravelRefused(kNotRepoRoot);
    if (message.trim().isEmpty) {
      return const TravelRefused('Scrivi un messaggio per questa versione.');
    }
    if (paths.isEmpty && unfollow.isEmpty) {
      return const TravelRefused('Scegli almeno un file da salvare.');
    }
    // Git refuses an empty pathspec, but `:(literal)` with nothing after
    // it is the whole tree, secrets included.
    if ([...paths, ...renamedFrom, ...unfollow].any((p) => p.isEmpty)) {
      return const TravelRefused('Un file senza nome non si salva.');
    }
    final secrets = secretsAmong(root, paths);
    if (secrets.isNotEmpty) {
      return TravelRefused(
        'Questi file non si salvano: ${secrets.join(', ')}.',
      );
    }
    // Literal pathspecs: a file named `a[1].txt`, `*.md` or `:x` is that
    // file, not a pattern that also takes in others. One by one, never
    // with `--literal-pathspecs`: git hands that flag on in the
    // environment, and the project's commit hooks and clean filters would
    // read their own `*.dart` as a file name.
    //
    // `git add` refuses a name that is neither on the disk nor in the
    // index (a file already removed with `git rm`): the commit still
    // takes its removal.
    final gone = [
      for (final p in paths)
        if (!_onDisk(root, p)) p,
    ];
    final indexed = await _indexed(root, gone);
    if (indexed == null) {
      return const TravelRefused('git non elenca i file: non salvo.');
    }
    final toAdd = [
      for (final p in paths)
        if (!gone.contains(p) || indexed.contains(p)) p,
    ];
    if (unfollow.isNotEmpty) {
      return _saveUnfollowing(root, paths, toAdd, message, {
        ...renamedFrom,
      }, unfollow);
    }
    if (toAdd.isNotEmpty) {
      final added = await _run(git, root, [
        'add',
        '-A',
        '--',
        ..._literal(toAdd),
      ]);
      if (!added.ok) return TravelRefused(_gitSays(added.err));
    }
    final committed = await _run(git, root, [
      'commit',
      '-q',
      '-m',
      message,
      '--',
      ..._literal([...paths, ...renamedFrom]),
    ]);
    return committed.ok
        ? const TravelOk()
        : TravelRefused(_gitSays(committed.err));
  }

  /// A version that also stops following some files. `git commit -- <file>`
  /// would read them back from the disk, so this one commits the index as
  /// it is: refused when the index holds something the person did not
  /// choose here (a `git add` from the terminal).
  Future<TravelOutcome> _saveUnfollowing(
    String root,
    List<String> paths,
    List<String> toAdd,
    String message,
    Set<String> renamedFrom,
    List<String> unfollow,
  ) async {
    final staged = await _run(git, root, [
      'diff',
      '--cached',
      '--name-only',
      '--no-renames',
      '-z',
      'HEAD',
    ]);
    if (!staged.ok) return TravelRefused(_gitSays(staged.err));
    final chosen = {...paths, ...renamedFrom, ...unfollow};
    final others = [
      for (final p in staged.out.split('\x00'))
        if (p.isNotEmpty && !chosen.contains(p)) p,
    ];
    if (others.isNotEmpty) {
      return TravelRefused(
        'Altri file sono già pronti per un commit (git add): '
        '${others.take(3).join(', ')}'
        '${others.length > 3 ? ' e altri ${others.length - 3}' : ''}. '
        'Aggiungili a questa versione, oppure salvala senza togliere file '
        'da git.',
      );
    }
    final followed = await _indexed(root, unfollow);
    if (followed == null) {
      return const TravelRefused('git non elenca i file: non salvo.');
    }
    final add = [
      for (final p in toAdd)
        if (!unfollow.contains(p)) p,
    ];
    if (add.isNotEmpty) {
      final added = await _run(git, root, [
        'add',
        '-A',
        '--',
        ..._literal(add),
      ]);
      if (!added.ok) return TravelRefused(_gitSays(added.err));
    }
    if (followed.isNotEmpty) {
      final out = await _run(git, root, [
        'rm',
        '-q',
        '--cached',
        '--',
        ..._literal(followed),
      ]);
      if (!out.ok) return TravelRefused(_gitSays(out.err));
    }
    final committed = await _run(git, root, ['commit', '-q', '-m', message]);
    if (committed.ok) return const TravelOk();
    // Back to where it was: git follows them again.
    if (followed.isNotEmpty) {
      await _run(git, root, ['reset', '-q', '--', ..._literal(followed)]);
    }
    return TravelRefused(_gitSays(committed.err));
  }

  static List<String> _literal(Iterable<String> paths) => [
    for (final p in paths) '$_literalMagic$p',
  ];

  /// Which of [paths] git's index holds; null when git did not answer.
  Future<Set<String>?> _indexed(String root, List<String> paths) async {
    if (paths.isEmpty) return const {};
    final r = await _run(git, root, [
      'ls-files',
      '-z',
      '--',
      ..._literal(paths),
    ]);
    if (!r.ok) return null;
    return r.out.split('\x00').where((s) => s.isNotEmpty).toSet();
  }

  static bool _onDisk(String root, String path) =>
      FileSystemEntity.typeSync(p.join(root, path), followLinks: false) !=
      FileSystemEntityType.notFound;

  static const String _literalMagic = ':(literal)';

  /// Git's refusal, with the file names as the person knows them.
  static String _gitSays(String err) =>
      'git dice: ${err.trim().replaceAll(_literalMagic, '')}';

  /// Fetches, then says what «Aggiorna da GitHub» would bring. Nothing is
  /// fetched when [root] is not the root of its own repository: the
  /// answer's [UpdatePreview.error] is [kNotRepoRoot].
  Future<UpdatePreview> previewUpdate(String root) async {
    if (gitDirAt(root) == null) {
      return const UpdatePreview(error: kNotRepoRoot);
    }
    final up = await _run(git, root, [
      'rev-parse',
      '--abbrev-ref',
      '--symbolic-full-name',
      '@{upstream}',
    ]);
    if (!up.ok || up.out.trim().isEmpty) {
      return const UpdatePreview(noUpstream: true);
    }
    final fetched = await _run(network, root, ['fetch', '--quiet']);
    if (!fetched.ok) {
      return UpdatePreview(
        error: 'Non riesco a leggere GitHub: ${fetched.err.trim()}',
      );
    }
    final ab = await _reader.aheadBehind(root);
    if (ab == null) return const UpdatePreview(noUpstream: true);
    final log = await _run(git, root, [
      'log',
      '--format=$kLogFormat',
      'HEAD..@{upstream}',
    ]);
    final incoming = log.ok ? parseLog(log.out) : const <HistoryCommit>[];
    final backups = await _run(git, root, [
      'rev-list',
      '--branches=riserva/*',
      '^HEAD',
    ]);
    final held = backups.ok
        ? const LineSplitter().convert(backups.out).toSet()
        : <String>{};
    return UpdatePreview(
      upToDate: ab.behind == 0,
      diverged: ab.ahead > 0 && ab.behind > 0,
      incoming: incoming,
      thrownAway: [
        for (final c in incoming)
          if (held.contains(c.sha)) c.sha,
      ],
    );
  }

  /// Moves the branch forward to its upstream, only when that rewrites
  /// nothing and overwrites no ignored file of the person (refused, naming
  /// them; `--no-overwrite-ignore` guards the merge too). Refused with
  /// [kNotRepoRoot] when [root] is not the root of its own repository.
  Future<TravelOutcome> fastForward(String root) async {
    if (gitDirAt(root) == null) return const TravelRefused(kNotRepoRoot);
    final ab = await _reader.aheadBehind(root);
    if (ab == null) {
      return const TravelRefused(
        'Questo ramo non segue nessun ramo su GitHub.',
      );
    }
    if (ab.ahead > 0 && ab.behind > 0) {
      return const TravelRefused(kDivergedText);
    }
    final ignored = await ignoredFilesProblem(git, root, '@{upstream}');
    if (ignored != null) return TravelRefused(ignored);
    final r = await _run(git, root, [
      'merge',
      '--ff-only',
      '--no-overwrite-ignore',
      '-q',
      '@{upstream}',
    ]);
    return r.ok
        ? const TravelOk()
        : TravelRefused(
            untrackedRefusalFromGit(r.err) ?? 'git dice: ${r.err.trim()}',
          );
  }
}
