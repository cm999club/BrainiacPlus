import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../git_hosts/git_host.dart' show RepoVisibility;
import '../../git_hosts/publish_destination.dart' show PublishPlace, isRepoPath;
import '../env_vault/age_cli.dart' show isAgeFile;
import '../git/safe_git.dart';
import '../../web_images/image_credits.dart';
import '../process_runner.dart';
import 'gh_client.dart' show GhCallFailed, isGithubRepoName, isGithubWebUrl;
import 'gh_process.dart';
import 'project_repo.dart';

/// The email of the commits the agent writes; kept here so the publisher
/// can tell the agent's commits from the person's without importing the
/// agent.
const String kAgentCommitEmail = 'brainiacplus@local';

/// A repo name GitHub accepts, without an owner: `publish` always creates
/// under the active personal account (spec 2026-11-05 §8). It never starts
/// with `-` (it would read as a flag) and is at most 100 characters.
bool isGithubNewRepoName(String name) =>
    name.length <= 100 &&
    name != '.' &&
    name != '..' &&
    RegExp(r'^[A-Za-z0-9._][A-Za-z0-9._-]*$').hasMatch(name);

/// Tracked files that must never reach a first push (spec §4.7): `.env`
/// and `.env.*` but `.env.example`, `*.key`, `*.pem`, `key.properties`,
/// `id_rsa*`.
List<String> trackedSecrets(Iterable<String> trackedPaths) => [
  for (final path in trackedPaths)
    if (_isSecret(p.posix.basename(path.trim()))) path.trim(),
];

/// [trackedSecrets], with the encrypted copy of the .env set apart (spec
/// 2026-11-23-env-github §6.7, post-merge review GH-2): a `.env.age` that
/// is a plain file in [root] with the whole shape of an age file
/// ([isAgeFile]) is no secret. The file on disk is read, since that is what
/// a save commits; a link or anything else is still a secret.
List<String> secretsAmong(String root, Iterable<String> paths) => [
  for (final path in trackedSecrets(paths))
    if (!(p.posix.basename(path) == '.env.age' &&
        isAgeCopyFile(p.join(root, path))))
      path,
];

/// Whether [path] is a plain file, not a link, with the whole shape of an
/// age file, armored or binary ([isAgeFile]). A copy over
/// [kMaxAgeCopyBytes] is not one: a .env is small.
bool isAgeCopyFile(String path) {
  try {
    if (FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.file) {
      return false;
    }
    final file = File(path).openSync();
    try {
      final bytes = file.readSync(kMaxAgeCopyBytes + 1);
      return bytes.length <= kMaxAgeCopyBytes && isAgeFile(bytes);
    } finally {
      file.closeSync();
    }
  } on FileSystemException {
    return false;
  }
}

/// The largest encrypted copy of a .env read as one.
const int kMaxAgeCopyBytes = 1 << 20;

bool _isSecret(String name) {
  if (name.isEmpty) return false;
  if (name == '.env.example') return false;
  if (name == '.env' || name.startsWith('.env.')) return true;
  if (name.endsWith('.key') || name.endsWith('.pem')) return true;
  if (name == 'key.properties') return true;
  return name.startsWith('id_rsa');
}

/// What a publish or push is about to do, in the words the person
/// confirms: service, account, repo (or new repo with its visibility),
/// branch, how many commits, and notes on old or unexpected authors. The
/// text of the agent's `github` tool. [visibility] of a push is who reads
/// the repository there; null when the service has not said.
String describeOutgoing(
  OutgoingFacts f, {
  required bool first,
  String? login,
  String? newName,
  RepoVisibility? visibility,
  PublishPlace place = PublishPlace.github,
}) {
  final count = f.commits.length;
  final commits = count == 1 ? '1 commit' : '$count commit';
  final who = login == null ? '' : ' come $login';
  final readers = switch (visibility) {
    RepoVisibility.public => 'PUBBLICO',
    RepoVisibility.internal =>
      'interno (lo legge chi ha un account su ${place.name})',
    _ => 'privato',
  };
  final what = first
      ? 'Pubblica su ${place.name}$who: nuovo repo $readers '
            '«${newName ?? ''}», branch ${f.branch}, $commits.'
      : 'Push su ${place.name}$who: ${outgoingRepoName(f)}'
            '${visibility == null ? '' : ' ($readers)'}, branch '
            '${f.branch}, $commits.';
  return [what, ...outgoingNotes(f)].join(' ');
}

/// The repository a push goes to, as the person reads it: its path, or
/// `origin` for one that is not made like a path (the project writes it, not
/// the person).
String outgoingRepoName(OutgoingFacts f) {
  final path = f.repo.repo ?? f.repo.remote?.path;
  return path == null || !isRepoPath(path) ? 'origin' : path;
}

/// What the person should know of what leaves, beyond where it goes: old or
/// unexpected authors, pictures still to authorise.
List<String> outgoingNotes(OutgoingFacts f) => [
  if (f.oldAgentCommits.isNotEmpty)
    '${f.oldAgentCommits.length} commit hanno l\'autore vecchio '
        '«BrainiacPlus <$kAgentCommitEmail>», senza motore né modello: '
        'escono così.',
  if (f.unexpected.isNotEmpty)
    'Autore o committer inattesi in: '
        '${f.unexpected.map((c) => c.sha.substring(0, 7)).join(', ')}.',
  if (f.draftImages.isNotEmpty) f.draftImages,
];

/// What a `git push` adds to the environment: no terminal prompt. Without
/// a credential helper git would otherwise ask for a username on a terminal
/// nobody sees and wait for the whole timeout; with it, it fails at once
/// with «terminal prompts disabled». A graphical askpass still works.
/// It does not reach `ssh`: with a `git@github.com:` remote a passphrase
/// asked on the terminal still waits, but only until the push timeout.
const Map<String, String> kGitPushEnvironment = {'GIT_TERMINAL_PROMPT': '0'};

/// How [GhPublisher.system] runs git, always an argument list, always
/// through [SafeGit] (fix/app-git-hardening): the repository's config runs
/// nothing, and a push gets exactly the gh credential helper.
///
/// A `push` runs like `gh` ([runGhProcess]): stdin closed at once, no
/// terminal prompt, killed at [pushTimeout] and reported as exit 124
/// «timeout». Every other call (reads: `log`, `config`, `ls-files`…) is
/// killed after ten seconds, and bytes that are not UTF-8 (a binary age
/// copy read with `cat-file`) read as U+FFFD instead of throwing.
/// [executable] stands for the git of the system in tests, [safeGit] for
/// the app's [SafeGit].
Future<ProcessRunResult> runPublisherGit(
  List<String> args, {
  String executable = 'git',
  Duration pushTimeout = const Duration(minutes: 2),
  SafeGit? safeGit,
}) async {
  final safe =
      safeGit ??
      (executable == 'git' ? appSafeGit : appSafeGit.withGit(executable));
  // The verb, not any argument: `-C ROOT push …` is what push() builds.
  final verb = args.length > 2 && args[0] == '-C' ? args[2] : args.firstOrNull;
  if (verb == 'push') {
    final SafeGitCall call;
    try {
      call = await safe.plan(args);
    } on GitRefusal catch (e) {
      return e.result;
    }
    return call.runAndFinish(
      () => runGhProcess(
        call.arguments,
        executable: call.executable,
        timeout: pushTimeout,
        environment: call.environment,
        includeParentEnvironment: false,
      ),
    );
  }
  return runSafeGit(
    args,
    safeGit: safe,
    allowMalformed: true,
    timeout: const Duration(seconds: 10),
  );
}

/// The `gh` that publishes [root], run as [run] with [kGhEnvironment] on top
/// of what [SafeGit] gives a push there (`gh repo create --push` runs git
/// itself), and the private config copy finished after it. A SafeGit
/// refusal comes back instead of running gh.
Future<ProcessRunResult> withPublishEnvironment(
  String root,
  Future<ProcessRunResult> Function(Map<String, String> environment) run, {
  SafeGit? safeGit,
}) async {
  final SafeGitCall call;
  try {
    call = await (safeGit ?? appSafeGit).plan([
      '-C',
      root,
      'push',
    ], access: GitAccess.network);
  } on GitRefusal catch (e) {
    return e.result;
  }
  return call.runAndFinish(() => run({...call.environment, ...kGhEnvironment}));
}

/// One commit about to leave the machine.
class OutgoingCommit {
  const OutgoingCommit({
    required this.sha,
    required this.authorName,
    required this.authorEmail,
    required this.committerEmail,
    this.subject = '',
  });

  final String sha;

  /// The first line of its message: the name of the version.
  final String subject;
  final String authorName;
  final String authorEmail;
  final String committerEmail;

  /// The agent's, from before the signature carried engine and model
  /// (`BrainiacPlus <brainiacplus@local>`, the ferrostudio_roma commit).
  bool get isOldAgentCommit =>
      authorEmail == kAgentCommitEmail && !authorName.contains('(');

  /// Author or committer not what the app sets: the agent's email with a
  /// name the app did not write, or a committer that is the agent.
  bool get isUnexpected =>
      committerEmail == kAgentCommitEmail ||
      (authorEmail == kAgentCommitEmail &&
          !authorName.startsWith('BrainiacPlus'));
}

/// What a project would publish or push, read before anyone confirms.
class OutgoingFacts {
  const OutgoingFacts({
    required this.repo,
    required this.branch,
    required this.commits,
    this.refusal,
    this.draftImages = '',
  });

  factory OutgoingFacts.refused(String refusal) => OutgoingFacts(
    repo: ProjectRepo.none,
    branch: '',
    commits: const [],
    refusal: refusal,
  );

  final ProjectRepo repo;
  final String branch;
  final List<OutgoingCommit> commits;

  /// The warning about pictures still to authorise ([draftImagesNote]);
  /// empty when there are none.
  final String draftImages;

  /// Why it cannot go out, in words for the agent; null when it can.
  final String? refusal;

  List<OutgoingCommit> get oldAgentCommits => [
    for (final c in commits)
      if (c.isOldAgentCommit) c,
  ];

  List<OutgoingCommit> get unexpected => [
    for (final c in commits)
      if (c.isUnexpected) c,
  ];
}

/// The two writes of the GitHub link (spec 2026-11-05 §4.3): create the
/// repo with its first push, and push. Argument lists only, never
/// `--force`, never a token flag. Whether they may run is not decided here:
/// the executor asks the person first, with [inspect]'s facts.
class GhPublisher {
  GhPublisher({required this.gh, required this.git});

  /// Runs `gh` (in the project folder: `--source` reads it).
  final Future<ProcessRunResult> Function(List<String> args, String root) gh;

  final GitRunner git;

  /// The real `gh` and `git` ([runPublisherGit] for git). Pushing can take
  /// a while: two minutes.
  factory GhPublisher.system() => GhPublisher(
    gh: (args, root) => withPublishEnvironment(
      root,
      (environment) => runGhProcess(
        args,
        workingDirectory: root,
        timeout: const Duration(minutes: 2),
        environment: environment,
        includeParentEnvironment: false,
      ),
    ),
    git: runPublisherGit,
  );

  /// The project's repo, its branch and the commits that would go out:
  /// every commit for a first publish, those not on `origin` for a push.
  Future<OutgoingFacts> inspect(String root, {required bool first}) async {
    final repo = await readProjectRepo(root, git);
    if (!repo.isGitRoot) {
      return OutgoingFacts.refused(
        'Questo progetto non è la radice di un repository git suo: '
        'prima `git init` nella sua cartella.',
      );
    }
    final branch = await git(['-C', root, 'branch', '--show-current']);
    final name = branch.stdout.trim();
    if (!branch.ok || name.isEmpty) {
      return OutgoingFacts.refused(
        'Nessun branch corrente (HEAD staccato o nessun commit): fai prima '
        'un commit su un branch.',
      );
    }
    final range = first ? ['HEAD'] : ['HEAD', '--not', '--remotes=origin'];
    // Replace refs off: `git push` sends the real commits (review of
    // 7a8aa9c6, P2), and the card counts those.
    final log = await git([
      '-C',
      root,
      '--no-replace-objects',
      'log',
      '--format=%H%x09%an%x09%ae%x09%ce%x09%s',
      ...range,
    ]);
    if (!log.ok) {
      return OutgoingFacts.refused(
        'Nessun commit da pubblicare: fai prima un commit.',
      );
    }
    final commits = <OutgoingCommit>[
      for (final line in log.stdout.split('\n'))
        if (line.split('\t') case [
          final sha,
          final name,
          final email,
          final committer,
          ...final subject,
        ])
          OutgoingCommit(
            sha: sha,
            authorName: name,
            authorEmail: email,
            committerEmail: committer,
            subject: subject.join('\t'),
          ),
    ];
    return OutgoingFacts(
      repo: repo,
      branch: name,
      commits: commits,
      draftImages: draftImagesNote(draftImages(root)),
    );
  }

  /// Why [root] cannot be published as [name], or null. Checks the name,
  /// that there is no `origin` yet, that the user has a `user.email` (the
  /// committer is never invented) and that no secret is tracked.
  Future<String?> publishRefusal(
    String root,
    String name,
    OutgoingFacts f,
  ) async {
    if (f.refusal != null) return f.refusal;
    if (!isGithubNewRepoName(name)) {
      return 'Nome di repo non valido: «$name». Solo lettere, cifre, '
          '«.», «_» e «-», senza owner e senza «-» iniziale.';
    }
    return firstPushRefusal(root, f);
  }

  /// Why [root] cannot leave this computer for the first time, on any
  /// service, or null: the checks of [publishRefusal] but the name's.
  Future<String?> firstPushRefusal(String root, OutgoingFacts f) async {
    if (f.refusal != null) return f.refusal;
    if (f.repo.hasOrigin) {
      return 'Il progetto ha già un remote origin: usa action "push".';
    }
    if (f.commits.isEmpty) {
      return 'Nessun commit da pubblicare: fai prima un commit.';
    }
    final email = await git(['-C', root, 'config', 'user.email']);
    if (!email.ok || email.stdout.trim().isEmpty) {
      return 'git non ha user.email: la persona lo imposta con '
          '`git config --global user.email <email>` (il committer non si '
          'inventa).';
    }
    // `gh repo create --push` sends HEAD with all of its history: a secret
    // in any commit HEAD reaches goes out, even one untracked since.
    final inHistory = await _secretsInHistory(root);
    if (inHistory == null) {
      return 'git non elenca i file dei commit che partono: non pubblico.';
    }
    if (inHistory.isNotEmpty) {
      return 'File segreti nella storia che parte: ${inHistory.join(', ')}. '
          'Il primo push manda tutti i commit del branch, non solo '
          "l'ultimo: toglierli dal tracciamento e fare un commit non basta, "
          'vanno tolti dalla storia prima di pubblicare (lo decide la '
          'persona).';
    }
    // -z: a path with a newline or a quote stays whole (review P7).
    final files = await git(['-C', root, 'ls-files', '-z']);
    if (!files.ok) return 'git non elenca i file tracciati: non pubblico.';
    final secrets = <String>[
      for (final path in trackedSecrets(files.stdout.split('\x00')))
        // The encrypted copy of the .env may go (spec 2026-11-23-env-github,
        // §6.7); a .env.age that is not an age file is a .env by another
        // name. Staged, not committed: it does not go out now, but the next
        // commit would carry it.
        if (!(p.posix.basename(path) == '.env.age' &&
            await _isAgeBlob(root, ':$path')))
          path,
    ];
    if (secrets.isNotEmpty) {
      final names = secrets.map((s) => s.replaceAll('\n', r'\n'));
      return 'File segreti tracciati da git: ${names.join(', ')}. Toglili '
          'dal tracciamento (`git rm --cached <file>`, poi aggiungili a '
          '.gitignore e fai un commit) prima di pubblicare.';
    }
    return null;
  }

  /// The secret files ([trackedSecrets]' names) of every commit HEAD
  /// reaches, by path, each once: a `.env.age` counts only in a version
  /// that is not an age file. Null when git cannot list them.
  ///
  /// `log -m --root --raw` names every version of every file HEAD reaches:
  /// each one is added or changed by some commit, a merge against each of
  /// its parents. `-z` keeps a path with a newline whole (review of
  /// 7a8aa9c6, P7: `rev-list --objects` cut it there), and replace refs are
  /// off (P2: `git push` sends the real objects, not the replaced ones).
  Future<List<String>?> _secretsInHistory(String root) async {
    final log = await git([
      '-C',
      root,
      '--no-replace-objects',
      'log',
      '-m',
      '--root',
      '--raw',
      '-z',
      '--no-abbrev',
      '--no-renames',
      '--format=',
      'HEAD',
    ]);
    if (!log.ok) return null;
    final fields = log.stdout.split('\x00');
    final found = <String>{};
    for (var i = 0; i + 1 < fields.length; i++) {
      // `:<mode> <mode> <sha> <sha> <status>`, then the path.
      final colon = fields[i].indexOf(':');
      if (colon < 0) continue;
      final parts = fields[i].substring(colon + 1).split(' ');
      if (parts.length < 5) continue;
      final path = fields[++i];
      final mode = parts[1];
      final sha = parts[3];
      // A submodule is not pushed; a deleted file has no new version.
      if (mode == '160000' || RegExp(r'^0+$').hasMatch(sha)) continue;
      final name = p.posix.basename(path);
      if (!_isSecret(name)) continue;
      if (name == '.env.age' && await _isAgeBlob(root, sha)) continue;
      found.add(path.replaceAll('\n', r'\n'));
    }
    return found.toList()..sort();
  }

  /// Whether the blob [rev] names (a sha, or `:path` for the index) is an
  /// age file ([isAgeFile]), read as it would go out: replace refs off.
  /// A blob the runner cannot give back as text (a strict UTF-8 reader on
  /// binary bytes) is no copy: the check fails closed, it does not stop.
  Future<bool> _isAgeBlob(String root, String rev) async {
    final ProcessRunResult r;
    try {
      r = await git([
        '-C',
        root,
        '--no-replace-objects',
        'cat-file',
        'blob',
        rev,
      ]);
    } on FormatException {
      return false;
    }
    return r.ok && isAgeFile(utf8.encode(r.stdout));
  }

  /// Why [root] cannot be pushed, or null.
  String? pushRefusal(OutgoingFacts f) {
    if (f.refusal != null) return f.refusal;
    if (!f.repo.hasOrigin) {
      return 'Il progetto non ha un remote origin: usa action "publish" per '
          'crearlo.';
    }
    if (f.commits.isEmpty) return 'Niente da pushare: è tutto su origin.';
    return null;
  }

  /// `gh repo create NAME --private|--public --source ROOT --remote origin
  /// --push`.
  Future<ProcessRunResult> publish(
    String root,
    String name, {
    required bool private,
  }) {
    if (!isGithubNewRepoName(name)) {
      throw ArgumentError.value(name, 'name', 'not a repo name');
    }
    return gh([
      'repo',
      'create',
      name,
      private ? '--private' : '--public',
      '--source',
      root,
      '--remote',
      'origin',
      '--push',
    ], root);
  }

  /// `POST /user/repos`, then [connect] and the first push. For the login
  /// of the GitHub App, whose token GitHub does not let through
  /// `gh repo create` (GraphQL): it works only when the app may create
  /// repositories ([GhInstallation.canCreateRepos]).
  Future<ProcessRunResult> publishThroughApi(
    String root,
    String name,
    String branch, {
    required String owner,
    required bool private,
  }) async {
    if (!isGithubNewRepoName(name)) {
      throw ArgumentError.value(name, 'name', 'not a repo name');
    }
    final made = await gh([
      'api',
      '-X',
      'POST',
      'user/repos',
      '-f',
      'name=$name',
      '-F',
      'private=$private',
    ], root);
    if (!made.ok) return made;
    final connected = await connect(root, '$owner/$name');
    if (!connected.ok) return connected;
    return push(root, branch);
  }

  /// `git remote add origin https://github.com/OWNER/NAME.git`: the project
  /// goes there from now on. Git refuses when there is an `origin` already.
  Future<ProcessRunResult> connect(String root, String repo) {
    if (!isGithubRepoName(repo)) {
      throw ArgumentError.value(repo, 'repo', 'not owner/name');
    }
    return connectTo(root, Uri.parse('https://github.com/$repo.git'));
  }

  /// `git remote add origin REMOTE`, on any service: https, with no user
  /// and no password in it.
  Future<ProcessRunResult> connectTo(String root, Uri remote) {
    if (!remote.isScheme('https') ||
        remote.host.isEmpty ||
        remote.userInfo.isNotEmpty) {
      throw ArgumentError.value(remote.host, 'remote', 'not a plain https URL');
    }
    return git(['-C', root, 'remote', 'add', 'origin', '$remote']);
  }

  /// Opens a pull request from [head] into [base], both branches of [repo];
  /// answers its page, or why not.
  Future<({String? url, String? error})> openPullRequest(
    String root,
    String repo, {
    required String head,
    required String base,
    required String title,
    String body = '',
  }) async {
    if (!isGithubRepoName(repo)) {
      throw ArgumentError.value(repo, 'repo', 'not owner/name');
    }
    final r = await gh([
      'api',
      '-X',
      'POST',
      'repos/$repo/pulls',
      '-f',
      'title=$title',
      '-f',
      'head=$head',
      '-f',
      'base=$base',
      '-f',
      'body=$body',
    ], root);
    if (!r.ok) return (url: null, error: GhCallFailed.from(r).line);
    try {
      final url = (jsonDecode(r.stdout) as Map)['html_url'];
      if (url is String && isGithubWebUrl(url)) return (url: url, error: null);
    } catch (_) {}
    return (url: null, error: 'gh: unexpected answer');
  }

  /// `git -C ROOT push -u origin BRANCH`. Never `--force`.
  Future<ProcessRunResult> push(String root, String branch) {
    if (branch.isEmpty || branch.startsWith('-') || branch.contains(':')) {
      throw ArgumentError.value(branch, 'branch', 'not a branch name');
    }
    return git(['-C', root, 'push', '-u', 'origin', branch]);
  }
}
