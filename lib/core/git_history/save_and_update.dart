/// «Salva versione» and «Aggiorna da GitHub» (spec 2026-11-10 §2.6, §6.7):
/// they take the place of the old «Sincronizza». Saving commits only the
/// files the person ticked; updating downloads only when nothing has to be
/// rewritten (`merge --ff-only`), never a rebase, never a merge commit.
library;

import 'dart:convert';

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
  Future<TravelOutcome> save(
    String root,
    List<String> paths,
    String message,
  ) async {
    if (gitDirAt(root) == null) return const TravelRefused(kNotRepoRoot);
    if (message.trim().isEmpty) {
      return const TravelRefused('Scrivi un messaggio per questa versione.');
    }
    if (paths.isEmpty) {
      return const TravelRefused('Scegli almeno un file da salvare.');
    }
    // Git refuses an empty pathspec, but `:(literal)` with nothing after
    // it is the whole tree, secrets included.
    if (paths.any((p) => p.isEmpty)) {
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
    final literal = [for (final p in paths) '$_literalMagic$p'];
    final added = await _run(git, root, ['add', '-A', '--', ...literal]);
    if (!added.ok) return TravelRefused(_gitSays(added.err));
    final committed = await _run(git, root, [
      'commit',
      '-q',
      '-m',
      message,
      '--',
      ...literal,
    ]);
    return committed.ok
        ? const TravelOk()
        : TravelRefused(_gitSays(committed.err));
  }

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
