/// The one door through which the app runs `git` (fix/app-git-hardening).
///
/// The agent's `run` writes the project folder, `.git/` included, and git
/// executes what a repository's configuration names: `core.fsmonitor`,
/// hooks, clean/smudge/process filters, `diff.external`, diff and merge
/// drivers, `core.pager`, `credential.helper`, `core.sshCommand`,
/// `gpg.program`, `core.alternateRefsCommand`… A `git status` of the
/// dashboard ran them outside the sandbox, where the tokens are. Every git
/// the app starts goes through here instead (a guard test refuses any other
/// `Process.run('git', …)` in `lib/`).
///
/// **The approach.** git always loads `$GIT_COMMON_DIR/config` and nothing
/// switches that off (no `GIT_DIR` trick avoids it: the config lives in the
/// common dir), so the repository's config is *read first and neutralised*:
///
/// 1. **The repository is pinned.** The app finds it the way git does
///    (walking up to the nearest `.git`, a folder or a `gitdir:` file) and
///    passes `GIT_DIR`, `GIT_COMMON_DIR` and `GIT_WORK_TREE` explicitly, so
///    the configuration read in step 2 is the one the command reads: a
///    `commondir` file planted in `.git` is refused, `core.worktree` is
///    ignored. No repository found: nothing runs (exit 128, as git says).
/// 1b. **The config is copied once** ([ConfigSnapshot]): read through one
///    descriptor (a link is refused), written in a private common dir under
///    `~/.brainiac/safe_git/`, and `GIT_COMMON_DIR` points there, so the
///    config listed in step 2 is byte for byte the one the command reads,
///    whatever a `run` in another project does to the real file meanwhile
///    (review of this branch, CRITICAL 1). A bind of bwrap over the file
///    would not do: a rename from another mount namespace detaches it.
/// 2. **The effective config is listed** (`git config --list --show-scope
///    --includes -z`, which runs nothing) and every key of the repository's
///    scopes (`local`, `worktree`) that can start a program gets an
///    override of the same name and higher rank (command scope, through
///    `GIT_CONFIG_COUNT`): filters emptied, diff drivers to `cat`/`false`,
///    merge drivers and `gpg.program` to `false`, `protocol.<x>.allow` to
///    `never`, `submodule.<x>.ignore` to `all`… An `include.path` or
///    `includeIf` in the repository's config is refused: what it includes
///    is not covered by the `run` sandbox and could change between the
///    listing and the command.
/// 3. **Static overrides** for the rest, whatever the listing says:
///    `core.fsmonitor=false`, `core.hooksPath=/dev/null`, `core.pager=cat`,
///    `core.askPass=`, `core.sshCommand`, `core.attributesFile=/dev/null`,
///    `credential.helper=` (it clears every helper read before it, URL
///    ones included), signing off, `gc.auto=0`, no submodule recursion,
///    `protocol.allow=never` (and `file`, `ext`, `git` never).
/// 4. **The environment** is the app's without any `GIT_*` variable, plus
///    `GIT_CONFIG_NOSYSTEM=1`, `GIT_CONFIG_GLOBAL=/dev/null`,
///    `GIT_TERMINAL_PROMPT=0`, `GIT_ASKPASS=`, `SSH_ASKPASS=`,
///    `SSH_ASKPASS_REQUIRE=never`, `GIT_PAGER=cat`, `PAGER=cat`,
///    `GIT_EDITOR=:`, `GIT_SEQUENCE_EDITOR=:`, `GIT_PROTOCOL_FROM_USER=0`,
///    `GIT_SSH_COMMAND` and (locally) `GIT_NO_LAZY_FETCH=1`;
///    `GIT_EXTERNAL_DIFF` is never set. git runs from its system path
///    ([trustedTool]), with `--no-pager`; `status` and `diff` get
///    `--ignore-submodules=all`, `diff`/`log`/`show` `--no-ext-diff
///    --no-textconv`.
/// 5. **The global config is never loaded** by the command: the home is
///    writable from `run` (a `~/.gitconfig` can be created there). The few
///    values the app needs are read from the listing and passed one by one
///    — `user.name`, `user.email` (only when the repository does not set
///    them), `init.defaultBranch`, `core.excludesFile`, `core.autocrlf`,
///    `core.eol`, `core.safecrlf`, `core.quotePath` — and Git LFS, only in
///    its standard form and with a `git-lfs` from the system folders,
///    rewritten with that absolute path.
///
/// **Two classes of calls.** *Local* (status, log, diff, show, rev-parse,
/// ls-files, branch, config reads; and commit, add, stash, switch, reset,
/// merge, init) never touch the network nor any credential. *Network*
/// (push, fetch, pull, ls-remote) adds `protocol.https.allow` and
/// `protocol.ssh.allow`, the ssh of the system, and one credential helper
/// for each server the person has connected: `!… auth git-credential` with
/// the gh of the system for `https://github.com` (publishing uses the user's `gh`
/// login, which lives in `~/.config/gh` and the keyring, never in the
/// project), and for a GitLab, a Gitea or another server named by one of the
/// repository's remotes ([GitHostStore]) a line of shell that prints the
/// token from this process's own environment ([_hostCredentials]): never in
/// an argument, in a file or in a URL. A repository
/// config with `http.*`, `url.*` or a remote's `proxy`/`vcs`/
/// `uploadpack`/`receivepack` is refused for those.
///
/// `add` and `stash` are refused in a repository with submodules (gitlinks
/// in the index): they start `git status` inside each submodule, whose own
/// config the listing does not see.
///
/// Limits: [GitSafety.residuals].
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../git_hosts/git_host.dart';
import '../../git_hosts/io/git_host_store.dart';
import '../posix_fd.dart';
import '../process_runner.dart';
import '../trusted_tools.dart';
import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Where a call may reach: the disk, or the network too.
enum GitAccess { local, network }

/// Where a repository lives, as git would find it from a folder.
class GitLayout {
  const GitLayout({
    required this.workTree,
    required this.gitDir,
    required this.commonDir,
  });

  /// The folder holding `.git`.
  final String workTree;

  /// The repository: `.git`, or the folder a `gitdir:` file names.
  final String gitDir;

  /// Where config, hooks, objects and refs are: [gitDir], or what its
  /// `commondir` names (a linked worktree).
  final String commonDir;
}

/// Why the app does not run git on a repository: refused before it starts.
class GitRefusal implements Exception {
  const GitRefusal(this.message, {this.exitCode = 128});
  final String message;
  final int exitCode;

  ProcessRunResult get result =>
      ProcessRunResult.failed('fatal: $message', exitCode: exitCode);

  @override
  String toString() => message;
}

/// Finds the repository of [start] the way git does: the nearest `.git`
/// from [start] up. Null when there is none. Throws [GitRefusal] when a
/// `.git` is there but is not a plain repository the app can pin (a
/// `gitdir:` file that does not parse, a `commondir` in a `.git` folder).
GitLayout? discoverGitLayout(String start) {
  String dir;
  try {
    dir = Directory(start).resolveSymbolicLinksSync();
  } on FileSystemException {
    return null;
  }
  while (true) {
    final dotGit = '$dir${dir == '/' ? '' : '/'}.git';
    final type = FileSystemEntity.typeSync(dotGit);
    if (type == FileSystemEntityType.directory) {
      final gitDir = _real(dotGit);
      if (_looksLikeGitDir(gitDir)) {
        if (File('$gitDir/commondir').existsSync()) {
          throw GitRefusal(
            '$dotGit ha un file commondir: un repository vero non lo ha, '
            "l'app non ci lancia git",
          );
        }
        return GitLayout(workTree: dir, gitDir: gitDir, commonDir: gitDir);
      }
    } else if (type == FileSystemEntityType.file) {
      final gitDir = _readGitFile(dotGit);
      if (gitDir == null) {
        throw GitRefusal('$dotGit non è un file gitdir che git legge');
      }
      return GitLayout(
        workTree: dir,
        gitDir: gitDir,
        commonDir: _commonDirOf(gitDir),
      );
    }
    final up = p.dirname(dir);
    // The top: `/`, or a drive (`C:\`) on Windows.
    if (up == dir) return null;
    dir = up;
  }
}

String _real(String path) {
  try {
    return Directory(path).resolveSymbolicLinksSync();
  } on FileSystemException {
    return path;
  }
}

/// Enough of git's `is_git_directory`: HEAD, objects and refs.
bool _looksLikeGitDir(String dir) =>
    File('$dir/HEAD').existsSync() &&
    Directory('$dir/objects').existsSync() &&
    Directory('$dir/refs').existsSync();

/// The gitdir a `.git` file names (`gitdir: <path>`, relative to the
/// file's folder), resolved; null when it does not parse or leads nowhere.
String? _readGitFile(String path) {
  final String text;
  try {
    text = File(path).readAsStringSync();
  } on FileSystemException {
    return null;
  }
  final first = text.split('\n').first.trim();
  if (!first.startsWith('gitdir:')) return null;
  final named = first.substring('gitdir:'.length).trim();
  if (named.isEmpty) return null;
  final abs = p.normalize(p.join(p.dirname(path), named));
  if (!Directory(abs).existsSync()) return null;
  return _real(abs);
}

/// The common dir of [gitDir]: what its `commondir` file names (relative
/// to [gitDir]), or [gitDir] itself.
String _commonDirOf(String gitDir) {
  final f = File('$gitDir/commondir');
  if (!f.existsSync()) return gitDir;
  try {
    final named = f.readAsStringSync().trim();
    if (named.isEmpty) return gitDir;
    return _real(p.normalize(p.join(gitDir, named)));
  } on FileSystemException {
    return gitDir;
  }
}

/// One git the app is about to start: what [SafeGit.plan] decided.
class SafeGitCall {
  SafeGitCall({
    required this.executable,
    required this.arguments,
    required this.environment,
    ConfigSnapshot? snapshot,
    this.worktreeAdded,
  }) : _snapshot = snapshot;

  /// The new worktree of a `worktree add`, checked by [finish].
  final String? worktreeAdded;

  final String executable;
  final List<String> arguments;

  /// The whole environment: start it with `includeParentEnvironment: false`.
  final Map<String, String> environment;

  final ConfigSnapshot? _snapshot;

  /// After the process has ended (or was killed): what git wrote in the
  /// private common dir goes back to the repository, and the snapshot is
  /// removed. Always call it, once.
  ///
  /// False when a write-back could not be made safely (the common dir is no
  /// longer where it was): the caller reports a failure, never a success.
  Future<bool> finish() async {
    final realCommon = _snapshot?.realCommon;
    final ok = await _snapshot?.finish() ?? true;
    final added = worktreeAdded;
    if (added != null && realCommon != null) {
      _pinWorktree(added, realCommon);
    }
    return ok;
  }

  /// A worktree added through the private copy may name the copy in its
  /// `.git` file (git writes the common dir it was given, or a path
  /// relative to it): pointed back at the real `worktrees/<name>`, which
  /// must name this worktree back. Nothing to do when it already does.
  static void _pinWorktree(String path, String realCommon) {
    final dotGit = File('$path/.git');
    if (FileSystemEntity.typeSync(dotGit.path, followLinks: false) !=
        FileSystemEntityType.file) {
      return;
    }
    final first = dotGit.readAsStringSync().split('\n').first.trim();
    if (!first.startsWith('gitdir:')) return;
    final named = first.substring('gitdir:'.length).trim();
    final name = p.basename(named);
    final real = '$realCommon/worktrees/$name';
    if (named == real) return;
    final back = File('$real/gitdir');
    if (!back.existsSync() ||
        p.normalize(p.join(real, back.readAsStringSync().trim())) !=
            '$path/.git') {
      return;
    }
    dotGit.writeAsStringSync('gitdir: $real\n');
  }

  /// Runs [run], then [finish]: a write-back that could not be made turns a
  /// success into a failure (exit 1) with the reason, never a silent
  /// success. [finish] runs on every path, a throw included.
  Future<ProcessRunResult> runAndFinish(
    Future<ProcessRunResult> Function() run,
  ) async {
    final ProcessRunResult r;
    try {
      r = await run();
    } catch (_) {
      await finish();
      rethrow;
    }
    if (await finish()) return r;
    return ProcessRunResult(
      exitCode: r.exitCode == 0 ? 1 : r.exitCode,
      stdout: r.stdout,
      stderr:
          '${r.stderr.trimRight()}\nSafeGit: quello che git ha scritto non è '
          'tornato nel repository (la sua cartella .git non è più dov\'era).',
    );
  }
}

/// The private common dir of one call (fix wave, CRITICAL 1): a folder in
/// `~/.brainiac/safe_git/` (read-only inside `run`) holding `config`, the
/// bytes of the repository's config read once through one descriptor, and a
/// link for every other entry of the real common dir (objects, refs,
/// packed-refs, logs, info, hooks, worktrees…), the layout of git's own
/// `git-new-workdir`. git runs with `GIT_COMMON_DIR` there: the config it
/// reads is the config SafeGit listed, whatever a run does meanwhile to the
/// real one. A file git replaces there by rename (`config`, `packed-refs`,
/// `shallow`) goes back to the repository in [finish], through a `.lock`
/// like git's own, opened with `openat` and renamed with `renameat`
/// relative to the common dir's descriptor held since [take], and only while
/// that descriptor still leads to the common dir (otherwise dropped, and the
/// call reports a failure).
class ConfigSnapshot {
  ConfigSnapshot._(this.dir, this.realCommon, this.config, this._commonFd);

  /// The real common dir, held (O_PATH|O_DIRECTORY) from [take] to [finish]:
  /// every write-back goes through `openat`/`renameat` relative to it, and
  /// only while its `/proc` path still is [realCommon] (re-review N1).
  final int _commonFd;

  /// The private common dir.
  final String dir;

  /// The repository's real common dir.
  final String realCommon;

  /// The bytes of the config as read.
  final Uint8List config;

  bool _done = false;

  /// Takes the snapshot of [layout] under [base] (created 0700, never a
  /// link). Throws [GitRefusal] when the config is a link or not a file,
  /// or changes path under the read.
  static ConfigSnapshot take(GitLayout layout, String base) {
    _realFolder(p.dirname(base));
    _realFolder(base);
    final common = layout.commonDir;
    final int commonFd;
    try {
      commonFd = openFd(common, oPath | oDirectory | oCloexec);
    } on FileSystemException catch (e) {
      throw GitRefusal('$common non si apre come cartella (${e.message})');
    }
    if (fdRealPath(commonFd) != common) {
      closeFd(commonFd);
      throw GitRefusal('$common non è più dov\'era: l\'app non ci lancia git');
    }
    try {
      return _take(layout, base, commonFd);
    } catch (_) {
      closeFd(commonFd);
      rethrow;
    }
  }

  static ConfigSnapshot _take(GitLayout layout, String base, int commonFd) {
    final common = layout.commonDir;
    final path = '$common/config';
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    final Uint8List bytes;
    if (type == FileSystemEntityType.notFound) {
      bytes = Uint8List(0);
    } else if (type != FileSystemEntityType.file) {
      throw GitRefusal(
        '$path non è un file (è un link o una cartella): '
        "l'app non ci lancia git",
      );
    } else {
      bytes = _readOnce(path);
    }
    _refuseLinks(common);
    final dir = Directory(base).createTempSync('c').path;
    try {
      final fd = openFd(
        '$dir/config',
        oWronly | oCreat | oExcl | oCloexec,
        0x180,
      );
      try {
        writeFd(fd, bytes, '$dir/config');
      } finally {
        closeFd(fd);
      }
      for (final e in Directory(common).listSync(followLinks: false)) {
        final name = p.basename(e.path);
        if (name == 'config') continue;
        Link('$dir/$name').createSync('$common/$name');
      }
    } catch (e) {
      _remove(dir);
      if (e is GitRefusal) rethrow;
      throw GitRefusal('la copia della configurazione non si prepara ($e)');
    }
    return ConfigSnapshot._(dir, common, bytes, commonFd);
  }

  /// What git reads from or writes into, in the common dir [common], may
  /// not be a link (light check of 9c613e77, G1-G3): every entry but
  /// `hooks` (never run: `core.hooksPath=/dev/null`), every child of
  /// `objects/`, and everything under `objects/info/`, `refs/` and `logs/`.
  /// A `run` can plant them, the sandbox leaves them writable, and the
  /// app's git, outside the sandbox, followed them: `objects/info/
  /// alternates` printed every line of any file in its errors, `shallow`
  /// the first one, and a link in `logs/` or `refs/` wrote into
  /// `~/.brainiac`. Linked in, they would be followed the same way.
  static void _refuseLinks(String common) {
    Never refuse(String path) =>
        throw GitRefusal('$path è un link: l\'app non ci lancia git');
    void walk(String dir) {
      if (FileSystemEntity.typeSync(dir, followLinks: false) !=
          FileSystemEntityType.directory) {
        return;
      }
      for (final e in Directory(dir).listSync(followLinks: false)) {
        if (e is Link) refuse(e.path);
        if (e is Directory) walk(e.path);
      }
    }

    for (final e in Directory(common).listSync(followLinks: false)) {
      final name = p.basename(e.path);
      if (name == 'hooks' || name == 'config') continue;
      if (e is Link) refuse(e.path);
    }
    final objects = '$common/objects';
    if (FileSystemEntity.typeSync(objects, followLinks: false) ==
        FileSystemEntityType.directory) {
      for (final e in Directory(objects).listSync(followLinks: false)) {
        if (e is Link) refuse(e.path);
      }
    }
    walk('$objects/info');
    walk('$common/refs');
    walk('$common/logs');
  }

  /// [path], read through one descriptor that must lead to [path] itself
  /// (a link swapped in after the check is refused).
  static Uint8List _readOnce(String path) {
    final int fd;
    try {
      // O_NONBLOCK (0x800 on Linux): a FIFO swapped in does not hang.
      fd = openFd(path, oRdonly | oCloexec | oNonblock);
    } on FileSystemException catch (e) {
      throw GitRefusal('$path non si legge (${e.message})');
    }
    try {
      final real = fdRealPath(fd);
      // `(deleted)`: renamed over after the open, the bytes read are still
      // one whole version of the file.
      if (real != null && real != path && real != '$path (deleted)') {
        throw GitRefusal(
          '$path è diventato un link durante la lettura: '
          "l'app non ci lancia git",
        );
      }
      return readAllFd(fd, path);
    } finally {
      closeFd(fd);
    }
  }

  /// [path] as a real folder of its own (0700): created when missing,
  /// refused when it is a link or a file.
  static void _realFolder(String path) {
    final t = FileSystemEntity.typeSync(path, followLinks: false);
    if (t == FileSystemEntityType.notFound) {
      Directory(path).createSync();
      trustedChmodSync(path, '700');
      return;
    }
    if (t != FileSystemEntityType.directory) {
      throw GitRefusal(
        '$path non è una cartella vera: la copia della configurazione '
        'di git non ha dove stare',
      );
    }
  }

  /// Copies back what git rewrote, then removes the snapshot and closes the
  /// held descriptor. False when a write-back was dropped or failed.
  Future<bool> finish() async {
    if (_done) return true;
    _done = true;
    var ok = true;
    try {
      // A link git replaced by rename (or a new file): `packed-refs`,
      // `shallow`, the main worktree's `HEAD` (a branch rename updates it
      // through the common dir).
      for (final e in Directory(dir).listSync(followLinks: false)) {
        final name = p.basename(e.path);
        if (name == 'config' || name.endsWith('.lock')) continue;
        if (e is File) ok &= _writeBack(name, e.readAsBytesSync());
      }
      final cfg = '$dir/config';
      if (FileSystemEntity.typeSync(cfg, followLinks: false) ==
          FileSystemEntityType.file) {
        final now = File(cfg).readAsBytesSync();
        if (!_same(now, config)) ok &= _writeBack('config', now);
      }
    } catch (_) {
      ok = false;
    } finally {
      closeFd(_commonFd);
      _remove(dir);
    }
    return ok;
  }

  /// [bytes] to `<name>.lock` and then `<name>`, both through the held
  /// descriptor; nothing when the descriptor no longer leads to
  /// [realCommon] (false), or a git holds the lock (EEXIST: its write wins,
  /// true). Any other failure is false, and a lock already made is removed
  /// through the descriptor.
  bool _writeBack(String name, List<int> bytes) {
    if (fdRealPath(_commonFd) != realCommon) return false;
    final lock = '$name.lock';
    final int fd;
    try {
      fd = openAtFd(
        _commonFd,
        lock,
        oWronly | oCreat | oExcl | oCloexec,
        0x1a4,
      );
    } on FileSystemException catch (e) {
      return e.osError?.errorCode == errnoExist;
    }
    try {
      try {
        writeFd(fd, bytes, lock);
      } finally {
        closeFd(fd);
      }
      if (fdRealPath(_commonFd) != realCommon) {
        unlinkAt(_commonFd, lock);
        return false;
      }
      renameAt(_commonFd, lock, _commonFd, name);
      return true;
    } catch (_) {
      unlinkAt(_commonFd, lock);
      return false;
    }
  }

  static bool _same(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static void _remove(String dir) {
    try {
      for (final e in Directory(dir).listSync(followLinks: false)) {
        if (e is Link) e.deleteSync();
      }
      Directory(dir).deleteSync(recursive: true);
    } catch (_) {}
  }
}

/// The words of every limit, for the docs and the report.
abstract final class GitSafety {
  static const residuals = [
    'git-lfs (standard form, from the system folders) still runs as a '
        "filter and reads the repository's .lfsconfig, which git-lfs itself "
        'restricts to a safe list of keys',
    'without the run sandbox (no bubblewrap) a run can write ~/.brainiac, '
        'where the config copy lives (and read the tokens directly)',
    'a repository with extensions.worktreeConfig is refused: '
        'config.worktree is not copied',
    'a new folder git creates in the common dir during a call (a first '
        'logs/) stays in the copy and is lost',
    'tools the app starts for a project outside SafeGit (a new project '
        'verify through ShellService, go build stamping with git status) '
        'start git their own way',
    'hooks never run from the app: Git LFS pre-push (upload of LFS objects) '
        'included',
    'the git that `gh repo create --push` starts itself is found through '
        'PATH; it gets the environment of SafeGit (overrides, pinned '
        'repository, one credential helper)',
  ];
}

/// Global options the app's own calls put before the verb, and how many
/// words each takes.
const Map<String, int> _globalOptions = {
  '-C': 2,
  '-c': 2,
  '--no-replace-objects': 1,
  '--literal-pathspecs': 1,
  '--no-optional-locks': 1,
  '--no-pager': 1,
};

/// The `-c` keys an app call may pass itself (they outrank every override).
const Set<String> _callerConfigKeys = {
  'core.quotepath',
  'user.name',
  'user.email',
  'color.ui',
  'log.showsignature',
};

const Set<String> _networkVerbs = {'push', 'fetch', 'pull', 'ls-remote'};

/// The one folder where the app keeps the linked worktrees of the
/// project threads (spec 2026-12-02-project-threads, phase 5): outside
/// `~/.brainiac`, which is read-only inside `run`, so a thread's agent can
/// write in its copy. `git worktree` goes through SafeGit only with a
/// target in here.
String threadWorktreeRoot(String home) => '$home/BrainiacPlus/thread';

/// A thread's branch name: `thread/` and safe characters, never an option.
final RegExp threadBranchPattern = RegExp(
  r'^thread/[a-z0-9][a-z0-9_.-]{0,63}$',
);

/// Verbs that need no repository.
const Set<String> _repoFreeVerbs = {'init', 'version', '--version'};

/// Verbs that start `git status` inside every submodule, whatever the
/// ignore settings say.
const Set<String> _submoduleRecursingVerbs = {'add', 'stash'};

/// Values git-lfs writes with `git lfs install`.
const Map<String, String> _lfsStandard = {
  'clean': 'git-lfs clean -- %f',
  'smudge': 'git-lfs smudge -- %f',
  'process': 'git-lfs filter-process',
  'required': 'true',
};

/// From the user's global config, the only keys the app passes on.
const Set<String> _globalWhitelist = {
  'user.name',
  'user.email',
  'init.defaultbranch',
  'core.excludesfile',
  'core.autocrlf',
  'core.eol',
  'core.safecrlf',
  'core.quotepath',
};

/// One entry of `git config --list --show-scope -z`.
typedef GitConfigEntry = ({String scope, String key, String? value});

/// The keys of the person's global config [SafeGit.setGlobal] may write: who
/// signs the versions, and the name of a new repository's first branch.
const Set<String> kWritableGlobalKeys = {
  'user.name',
  'user.email',
  'init.defaultbranch',
};

/// [path] as one word for the shell git starts helpers and ssh with (`sh` on
/// Windows too, the one Git brings): a path there has spaces and backslashes
/// (`C:\Program Files\GitHub CLI\gh.exe`).
String gitShellWord(String path) =>
    path.isNotEmpty && !_needsQuotes.hasMatch(path)
    ? path
    : "'${path.replaceAll("'", r"'\''")}'";
final _needsQuotes = RegExp(r'[^A-Za-z0-9_./+-]');

/// The door. [environment] is the app's (tests hand their own); [git],
/// [gh], [gitLfs], [ssh], [trueTool], [falseTool] and [cat] are the
/// absolute programs, found with [trustedTool] when not given; [accounts]
/// are the servers the person has connected, read again at every network
/// call ([GitHostStore] of the environment's home when not given).
class SafeGit {
  SafeGit({
    Map<String, String>? environment,
    String? git,
    String? gh,
    String? gitLfs,
    String? ssh,
    String? trueTool,
    String? falseTool,
    String? cat,
    List<GitHostAccount> Function()? accounts,
    this.listTimeout = const Duration(seconds: 10),
    this.networkProtocols = const {'https', 'ssh'},
    HostOs? os,
  }) : _environment = environment ?? Platform.environment,
       _os = os ?? hostOsFrom(Platform.operatingSystem),
       _git = git,
       _gh = gh,
       _gitLfs = gitLfs,
       _ssh = ssh,
       _true = trueTool,
       _false = falseTool,
       _cat = cat,
       _accounts = accounts;

  final Map<String, String> _environment;
  final List<GitHostAccount> Function()? _accounts;

  /// Windows has no descriptors to hold a folder with and no links without
  /// a privilege, so there git runs in «plain mode»: the same pinned
  /// repository, the same overrides and environment, but straight on the
  /// real common dir, with no private copy of the config ([plainMode]).
  /// The race the copy closes needs a `run` rewriting `.git/config` during
  /// the call, and on Windows `run` has no sandbox to begin with.
  final HostOs _os;

  /// True where a call runs without [ConfigSnapshot] (Windows).
  bool get plainMode => _os == HostOs.windows;
  final String? _git;
  final String? _gh;
  final String? _gitLfs;
  final String? _ssh;
  final String? _true;
  final String? _false;
  final String? _cat;
  final Duration listTimeout;

  /// This SafeGit with [git] as its git (a test's fake), the rest kept: the
  /// environment (HOME) of the one it comes from.
  SafeGit withGit(String git) => SafeGit(
    environment: _environment,
    git: git,
    gh: _gh,
    gitLfs: _gitLfs,
    ssh: _ssh,
    trueTool: _true,
    falseTool: _false,
    cat: _cat,
    accounts: _accounts,
    listTimeout: listTimeout,
    networkProtocols: networkProtocols,
    os: _os,
  );

  /// The transports a network call may use: `https` and `ssh`. Tests add
  /// `file` for a remote on the disk.
  final Set<String> networkProtocols;

  String? get gitPath => _git ?? trustedTool('git');
  String? get _ghPath => _gh ?? trustedTool('gh');
  String? get _lfsPath => _gitLfs ?? trustedTool('git-lfs');
  String get _sshPath => _ssh ?? trustedTool('ssh') ?? _falsePath;
  String get _truePath => _true ?? trustedTool('true') ?? '/bin/true';
  String get _falsePath => _false ?? trustedTool('false') ?? '/bin/false';
  String get _catPath => _cat ?? trustedTool('cat') ?? '/bin/cat';

  /// The app's environment without any git variable: none of them reaches
  /// a git the app starts unless set here.
  Map<String, String> get _baseEnvironment => {
    for (final e in _environment.entries)
      if (!e.key.startsWith('GIT_') &&
          e.key != 'SSH_ASKPASS' &&
          e.key != 'PAGER')
        e.key: e.value,
  };

  /// What to start for `git [args]`, or a [GitRefusal] thrown. [access]
  /// defaults to the verb's ([_networkVerbs] are network).
  Future<SafeGitCall> plan(List<String> args, {GitAccess? access}) async {
    final git = gitPath;
    if (git == null) {
      throw const GitRefusal(
        'git non è nelle cartelle di sistema che tiene root '
        '(/usr/bin, /bin, /usr/local/bin)',
        exitCode: 127,
      );
    }
    final parsed = _parse(args);
    final verb = parsed.verb;
    final home = userHomeFrom(_environment);
    String? worktreeAdded;
    if (verb == 'worktree') {
      worktreeAdded = _checkWorktree(parsed.rest, home);
    }
    final kind =
        access ??
        (_networkVerbs.contains(verb) ? GitAccess.network : GitAccess.local);
    GitLayout? layout;
    if (!_repoFreeVerbs.contains(verb)) {
      layout = discoverGitLayout(parsed.start);
      if (layout == null) {
        throw const GitRefusal(
          'not a git repository (or any of the parent directories): .git',
        );
      }
    }
    ConfigSnapshot? snapshot;
    if (layout != null && !plainMode) {
      if (home == null || !home.startsWith('/')) {
        throw const GitRefusal('HOME non è un percorso: niente copia');
      }
      if (worktreeAdded != null) _ensureWorktreesDir(layout.commonDir);
      snapshot = ConfigSnapshot.take(layout, '$home/.brainiac/safe_git');
    }
    try {
      final env = environmentFor(layout, kind, snapshot: snapshot);
      final overrides = <(String, String)>[..._staticOverrides(kind)];
      if (layout != null) {
        final entries = await _listConfig(git, layout, snapshot: snapshot);
        if (entries.any(
          (e) =>
              e.scope == 'local' &&
              e.key.toLowerCase() == 'extensions.worktreeconfig' &&
              (e.value ?? 'true').toLowerCase() != 'false',
        )) {
          throw const GitRefusal(
            'il repository legge anche config.worktree '
            '(extensions.worktreeConfig): quel file non si copia, l\'app non '
            'ci lancia git (usa il terminale)',
          );
        }
        overrides.addAll(_dynamicOverrides(entries, kind));
        if (kind == GitAccess.network) {
          overrides.addAll(_hostCredentials(entries, env));
        }
        if (_submoduleRecursingVerbs.contains(verb) &&
            await _hasGitlinks(git, layout, env, overrides)) {
          throw GitRefusal(
            'il repository ha dei sottomoduli: «git $verb» li '
            "attraverserebbe con la loro configurazione, l'app non lo lancia "
            '(usa il terminale)',
          );
        }
        if (kind == GitAccess.network && verb == 'push' && _usesLfs(layout)) {
          throw const GitRefusal(
            'il repository usa Git LFS: dall\'app gli hook non girano, e il '
            'push non manderebbe i file LFS. Pubblica dal terminale',
          );
        }
      } else {
        overrides.addAll(_globalPicks(await _listConfig(git, null), const {}));
      }
      _putOverrides(env, overrides);
      return SafeGitCall(
        executable: git,
        arguments: ['--no-pager', ...parsed.withFlags],
        environment: env,
        snapshot: snapshot,
        worktreeAdded: worktreeAdded,
      );
    } catch (_) {
      await snapshot?.finish();
      rethrow;
    }
  }

  /// The only `git worktree` the app runs: `list --porcelain`, `prune`,
  /// `add -b thread/<x> <path> <commit>` and `remove [--force] <path>`, the
  /// path inside [threadWorktreeRoot]. Returns the path of an `add` (its
  /// `.git` file is checked in [SafeGitCall.finish]).
  static String? _checkWorktree(List<String> rest, String? home) {
    Never refuse() => throw const GitRefusal(
      "questo «git worktree» non passa dall'app: solo le copie dei thread in "
      '~/BrainiacPlus/thread (usa il terminale)',
    );
    if (home == null || !home.startsWith('/')) refuse();
    final root = threadWorktreeRoot(home);
    String inRoot(String path) {
      if (!p.isAbsolute(path) ||
          p.normalize(path) != path ||
          !p.isWithin(root, path)) {
        refuse();
      }
      // Nothing from the root down may be a link: git would follow it.
      var at = root;
      for (final part in p.split(p.relative(path, from: root))) {
        at = p.join(at, part);
        final t = FileSystemEntity.typeSync(at, followLinks: false);
        if (t == FileSystemEntityType.link) {
          throw GitRefusal("$at è un link: l'app non ci lancia git");
        }
        if (t == FileSystemEntityType.notFound) break;
      }
      if (FileSystemEntity.typeSync(root, followLinks: false) ==
          FileSystemEntityType.link) {
        throw GitRefusal("$root è un link: l'app non ci lancia git");
      }
      return path;
    }

    bool word(String w) => w.isNotEmpty && !w.startsWith('-');
    switch (rest) {
      case ['list', '--porcelain']:
      case ['prune']:
        return null;
      case ['add', '-b', final branch, final path, final commit]
          when threadBranchPattern.hasMatch(branch) && word(commit):
        if (FileSystemEntity.typeSync(path, followLinks: false) !=
            FileSystemEntityType.notFound) {
          throw GitRefusal('$path esiste già: la copia del thread non va lì');
        }
        return inRoot(path);
      case ['remove', final path]:
      case ['remove', '--force', final path]:
        inRoot(path);
        return null;
      default:
        refuse();
    }
  }

  /// `worktrees/` in the real common dir, before the snapshot: the copy
  /// links it, so what `worktree add` writes there lands in the repository
  /// (a folder git made in the copy would be lost with it, re-review N3).
  static void _ensureWorktreesDir(String commonDir) {
    final dir = '$commonDir/worktrees';
    final t = FileSystemEntity.typeSync(dir, followLinks: false);
    if (t == FileSystemEntityType.directory) return;
    if (t != FileSystemEntityType.notFound) {
      throw GitRefusal("$dir non è una cartella: l'app non ci lancia git");
    }
    Directory(dir).createSync();
  }

  /// Whether [layout] uses Git LFS: its `lfs/` folder, or `filter=lfs` in
  /// the worktree's `.gitattributes`.
  static bool _usesLfs(GitLayout layout) {
    if (Directory('${layout.commonDir}/lfs').existsSync()) return true;
    try {
      return File(
        '${layout.workTree}/.gitattributes',
      ).readAsStringSync().contains('filter=lfs');
    } catch (_) {
      return false;
    }
  }

  /// The environment of a call in [layout] ([kind]): pinned repository and
  /// no prompt, no pager, no editor, no global or system config.
  Map<String, String> environmentFor(
    GitLayout? layout,
    GitAccess kind, {
    ConfigSnapshot? snapshot,
  }) => {
    ..._baseEnvironment,
    'GIT_CONFIG_NOSYSTEM': '1',
    'GIT_CONFIG_GLOBAL': '/dev/null',
    'GIT_TERMINAL_PROMPT': '0',
    'GIT_ASKPASS': '',
    'SSH_ASKPASS': '',
    'SSH_ASKPASS_REQUIRE': 'never',
    'GCM_INTERACTIVE': 'never',
    'GIT_PAGER': 'cat',
    'PAGER': 'cat',
    'GIT_EDITOR': ':',
    'GIT_SEQUENCE_EDITOR': ':',
    'GIT_PROTOCOL_FROM_USER': '0',
    'GIT_SSH_COMMAND': _sshCommand(kind),
    if (kind == GitAccess.local) 'GIT_NO_LAZY_FETCH': '1',
    if (layout != null) ...{
      'GIT_DIR': layout.gitDir,
      'GIT_COMMON_DIR': snapshot?.dir ?? layout.commonDir,
      'GIT_WORK_TREE': layout.workTree,
    },
  };

  List<(String, String)> _staticOverrides(GitAccess kind) => [
    ('core.fsmonitor', 'false'),
    ('core.hooksPath', '/dev/null'),
    ('core.pager', 'cat'),
    ('core.askPass', ''),
    ('core.sshCommand', _sshCommand(kind)),
    ('core.attributesFile', '/dev/null'),
    ('credential.helper', ''),
    ('log.showSignature', 'false'),
    ('merge.verifySignatures', 'false'),
    ('gpg.program', _falsePath),
    ('gpg.openpgp.program', _falsePath),
    ('gpg.x509.program', _falsePath),
    ('gpg.ssh.program', _falsePath),
    ('commit.gpgSign', 'false'),
    ('tag.gpgSign', 'false'),
    ('push.gpgSign', 'false'),
    ('gc.auto', '0'),
    ('maintenance.auto', 'false'),
    ('submodule.recurse', 'false'),
    ('diff.ignoreSubmodules', 'all'),
    ('status.submoduleSummary', 'false'),
    ('diff.submodule', 'short'),
    ('fetch.recurseSubmodules', 'false'),
    ('push.recurseSubmodules', 'no'),
    ('protocol.allow', 'never'),
    for (final p in const ['file', 'ext', 'git'])
      if (kind != GitAccess.network || !networkProtocols.contains(p))
        ('protocol.$p.allow', 'never'),
    if (kind == GitAccess.network) ...[
      for (final p in networkProtocols) ('protocol.$p.allow', 'always'),
      if (_ghPath case final gh?)
        (
          'credential.https://github.com.helper',
          '!${gitShellWord(gh)} auth git-credential',
        ),
    ],
  ];

  String _sshCommand(GitAccess kind) =>
      gitShellWord(kind == GitAccess.network ? _sshPath : _falsePath);

  /// The person's accounts, or none when their file does not read: the push
  /// then says it has no password.
  List<GitHostAccount> _connected() {
    if (_accounts case final own?) return own();
    final home = userHomeFrom(_environment);
    return home == null ? const [] : GitHostStore(home).read();
  }

  /// One credential helper for each connected server that one of the
  /// repository's remotes names over https. Name and token go in [env], the
  /// environment of this git alone; the helper only prints them.
  List<(String, String)> _hostCredentials(
    List<GitConfigEntry> entries,
    Map<String, String> env,
  ) {
    final named = {
      for (final e in entries)
        if (_remoteUrl.hasMatch(e.key)) ?_httpsAuthority(e.value),
    };
    if (named.isEmpty) return const [];
    final now = DateTime.now();
    final out = <(String, String)>[];
    for (final a in _connected()) {
      final at = a.server.authority;
      // GitHub's password is gh's.
      if (at == 'github.com' || !named.contains(at) || a.expiredAt(now)) {
        continue;
      }
      final n = out.length;
      env['BRAINIAC_GIT_USER_$n'] = a.username;
      env['BRAINIAC_GIT_TOKEN_$n'] = a.token;
      out.add((
        'credential.https://$at.helper',
        r'!f() { if test "$1" = get; then '
            r"printf 'username=%s\npassword=%s\n' "
            '"\$BRAINIAC_GIT_USER_$n" "\$BRAINIAC_GIT_TOKEN_$n"; fi; }; f',
      ));
    }
    return out;
  }

  static final _remoteUrl = RegExp(r'^remote\..+\.(?:push)?url$');

  static String? _httpsAuthority(String? url) {
    final uri = Uri.tryParse(url ?? '');
    if (uri == null || !uri.isScheme('https') || uri.host.isEmpty) return null;
    final host = uri.host.toLowerCase();
    return uri.hasPort && uri.port != 443 ? '$host:${uri.port}' : host;
  }

  /// What the person's global config says of the keys the app passes on
  /// (`user.name`, `init.defaultbranch`…), the names in lower case. Throws
  /// [GitRefusal] when git is not there or the file does not read.
  Future<Map<String, String>> readGlobal() async {
    final git = gitPath;
    if (git == null) {
      throw const GitRefusal(
        'git non è nelle cartelle di sistema',
        exitCode: 127,
      );
    }
    return {
      for (final (key, value) in _globalPicks(
        await _listConfig(git, null),
        const {},
      ))
        key: value,
    };
  }

  /// Writes one of [kWritableGlobalKeys] in the person's global config: the
  /// only file outside a repository the app's git changes, and only on a
  /// click of theirs. Throws [GitRefusal].
  Future<void> setGlobal(String key, String value) async {
    final git = gitPath;
    if (git == null) {
      throw const GitRefusal(
        'git non è nelle cartelle di sistema',
        exitCode: 127,
      );
    }
    if (!kWritableGlobalKeys.contains(key)) {
      throw GitRefusal("l'app non scrive $key");
    }
    if (!isCredentialWord(value)) {
      throw GitRefusal('valore non valido per $key');
    }
    final env = environmentFor(null, GitAccess.local)
      ..remove('GIT_CONFIG_GLOBAL');
    if (_environment['GIT_CONFIG_GLOBAL'] case final own?) {
      env['GIT_CONFIG_GLOBAL'] = own;
    }
    final ProcessResult r;
    try {
      r = await Process.run(
        git,
        ['--no-pager', 'config', '--global', '--replace-all', key, value],
        environment: env,
        includeParentEnvironment: false,
        stderrEncoding: const Utf8Codec(allowMalformed: true),
      ).timeout(listTimeout);
    } on TimeoutException {
      throw const GitRefusal('git non risponde');
    } on ProcessException catch (e) {
      throw GitRefusal('git non parte (${e.message})', exitCode: 127);
    }
    if (r.exitCode != 0) {
      throw GitRefusal(
        '${r.stderr}'.trim().split('\n').first,
        exitCode: r.exitCode,
      );
    }
  }

  /// `git config --list --show-scope --includes -z` in [layout] (only the
  /// global config without one), with the default global files: only read,
  /// the command itself never loads them.
  Future<List<GitConfigEntry>> _listConfig(
    String git,
    GitLayout? layout, {
    ConfigSnapshot? snapshot,
  }) async {
    // The global files: git's defaults, or the one the app's own
    // environment names (never the project's choice).
    final env = environmentFor(layout, GitAccess.local, snapshot: snapshot)
      ..remove('GIT_CONFIG_GLOBAL');
    final appGlobal = _environment['GIT_CONFIG_GLOBAL'];
    if (appGlobal != null) env['GIT_CONFIG_GLOBAL'] = appGlobal;
    final ProcessResult r;
    try {
      r = await Process.run(
        git,
        [
          '--no-pager',
          'config',
          if (layout == null) '--global',
          '--list',
          '--show-scope',
          '--includes',
          '-z',
        ],
        environment: env,
        includeParentEnvironment: false,
        stdoutEncoding: const Utf8Codec(allowMalformed: true),
        stderrEncoding: const Utf8Codec(allowMalformed: true),
      ).timeout(listTimeout);
    } on TimeoutException {
      throw const GitRefusal('la configurazione del repository non si legge');
    } on ProcessException catch (e) {
      throw GitRefusal('git non parte (${e.message})', exitCode: 127);
    }
    // No global config at all: nothing to pick.
    if (layout == null && r.exitCode != 0) return const [];
    if (r.exitCode != 0) {
      final why = '${r.stderr}'.trim().split('\n').first;
      throw GitRefusal('la configurazione del repository non si legge ($why)');
    }
    return parseConfigList('${r.stdout}');
  }

  /// Whether the index of [layout] holds a gitlink (a submodule).
  Future<bool> _hasGitlinks(
    String git,
    GitLayout layout,
    Map<String, String> env,
    List<(String, String)> overrides,
  ) async {
    if (File('${layout.workTree}/.gitmodules').existsSync() ||
        Directory('${layout.commonDir}/modules').existsSync()) {
      return true;
    }
    final probe = {...env};
    _putOverrides(probe, overrides);
    try {
      final r = await Process.start(
        git,
        ['--no-pager', 'ls-files', '--stage', '-z'],
        environment: probe,
        includeParentEnvironment: false,
      );
      unawaited(r.stdin.close().catchError((_) {}));
      unawaited(r.stderr.drain<void>().catchError((_) {}));
      var found = false;
      var carry = '';
      await for (final chunk in r.stdout.transform(
        const Utf8Decoder(allowMalformed: true),
      )) {
        final text = carry + chunk;
        final parts = text.split('\x00');
        carry = parts.removeLast();
        if (parts.any((e) => e.startsWith('160000 '))) found = true;
      }
      if (carry.startsWith('160000 ')) found = true;
      final code = await r.exitCode.timeout(listTimeout);
      // An index git cannot read: refuse, it is the side that loses nothing.
      return found || code != 0;
    } catch (_) {
      return true;
    }
  }

  /// The overrides the repository's own keys ask for, then the picks of
  /// the global config. Throws [GitRefusal] for an include, and for a
  /// network call, for the keys that steer where it goes.
  List<(String, String)> _dynamicOverrides(
    List<GitConfigEntry> entries,
    GitAccess kind,
  ) {
    final repo = [
      for (final e in entries)
        if (e.scope == 'local' || e.scope == 'worktree') e,
    ];
    final out = <(String, String)>[];
    final filters = <String>{};
    final repoKeys = <String>{};
    for (final e in repo) {
      final key = e.key;
      final lower = key.toLowerCase();
      repoKeys.add(lower);
      if (lower == 'include.path' || lower.startsWith('includeif.')) {
        throw GitRefusal(
          'la configurazione del repository include altri file ($key): '
          "l'app non ci lancia git",
        );
      }
      if (kind == GitAccess.network && _steersNetwork(lower)) {
        throw GitRefusal(
          'la configurazione del repository decide la rete ($key): '
          "l'app non ci fa push né fetch (usa il terminale)",
        );
      }
      final m = _subKey.firstMatch(key);
      final section = m?.group(1)?.toLowerCase();
      final sub = m?.group(2);
      final name = m?.group(3)?.toLowerCase();
      if (section != null && sub != null && name != null) {
        switch ((section, name)) {
          case ('filter', _):
            filters.add(sub);
          case ('diff', 'command'):
            out.add((key, _falsePath));
          case ('diff', 'textconv'):
            out.add((key, _catPath));
          case ('merge', 'driver'):
            out.add((key, _falsePath));
          case ('gpg', 'program' || 'defaultkeycommand'):
            out.add((key, _falsePath));
          case ('protocol', 'allow'):
            final allowed =
                kind == GitAccess.network &&
                networkProtocols.contains(sub.toLowerCase());
            out.add((key, allowed ? 'always' : 'never'));
          case ('submodule', 'ignore'):
            out.add((key, 'all'));
          case ('trailer', 'cmd' || 'command'):
            out.add((key, _truePath));
          case ('lfs', 'path')
              when key.toLowerCase().startsWith('lfs.customtransfer.'):
            out.add((key, _falsePath));
          case ('lfs', 'clean' || 'smudge')
              when key.toLowerCase().startsWith('lfs.extension.'):
            out.add((key, _catPath));
          default:
            break;
        }
        continue;
      }
      switch (lower) {
        case 'diff.external':
          out.add((key, _falsePath));
        case 'gpg.program':
          out.add((key, _falsePath));
        case 'core.alternaterefscommand':
          out.add((key, _truePath));
        case 'core.gitproxy':
          out.add((key, _falsePath));
        case 'gc.recentobjectshook':
          out.add((key, _truePath));
        case 'lfs.standalonetransferagent':
          out.add((key, ''));
        default:
          break;
      }
    }
    // Filters: emptied, unless it is Git LFS in its standard form with a
    // git-lfs of the system, rewritten with that path.
    final lfsOk = _lfsAllowed(entries);
    for (final f in filters) {
      if (f == 'lfs' && lfsOk) continue;
      out
        ..add(('filter.$f.clean', ''))
        ..add(('filter.$f.smudge', ''))
        ..add(('filter.$f.process', ''))
        ..add(('filter.$f.required', 'false'));
    }
    if (lfsOk) out.addAll(_lfsOverrides());
    out.addAll(_globalPicks(entries, repoKeys));
    return out;
  }

  /// `section.subsection.name`: section, subsection, name.
  static final _subKey = RegExp(r'^([^.]+)\.(.+)\.([^.]+)$');

  static bool _steersNetwork(String lower) =>
      lower.startsWith('http.') ||
      lower.startsWith('url.') ||
      (lower.startsWith('remote.') &&
          RegExp(
            r'\.(proxy|proxyauthmethod|vcs|uploadpack|receivepack)$',
          ).hasMatch(lower));

  /// Whether Git LFS may run as the filter: its four keys (from the
  /// repository or the global config) are exactly what `git lfs install`
  /// writes, none of its program-running keys is set by the repository,
  /// and a git-lfs of the system exists.
  bool _lfsAllowed(List<GitConfigEntry> entries) {
    final lfs = <String, String?>{};
    for (final e in entries) {
      if (e.scope == 'command') continue;
      final lower = e.key.toLowerCase();
      if (lower.startsWith('filter.lfs.')) {
        lfs[lower.substring('filter.lfs.'.length)] = e.value;
      }
      if ((e.scope == 'local' || e.scope == 'worktree') &&
          (lower.startsWith('lfs.customtransfer.') ||
              lower.startsWith('lfs.extension.') ||
              lower == 'lfs.standalonetransferagent')) {
        return false;
      }
    }
    if (lfs.isEmpty) return false;
    for (final e in _lfsStandard.entries) {
      if (lfs[e.key] != e.value) return false;
    }
    if (lfs.keys.any((k) => !_lfsStandard.containsKey(k))) return false;
    return _lfsPath != null;
  }

  List<(String, String)> _lfsOverrides() {
    final lfs = gitShellWord(_lfsPath!);
    return [
      ('filter.lfs.clean', '$lfs clean -- %f'),
      ('filter.lfs.smudge', '$lfs smudge -- %f'),
      ('filter.lfs.process', '$lfs filter-process'),
      ('filter.lfs.required', 'true'),
    ];
  }

  /// The [_globalWhitelist] keys of the global config, passed on; the
  /// repository's own `user.name`/`user.email` win (not passed then).
  List<(String, String)> _globalPicks(
    List<GitConfigEntry> entries,
    Set<String> repoKeys,
  ) {
    final picked = <String, String>{};
    for (final e in entries) {
      if (e.scope != 'global') continue;
      final lower = e.key.toLowerCase();
      if (!_globalWhitelist.contains(lower) || e.value == null) continue;
      if (repoKeys.contains(lower)) continue;
      picked[lower] = e.value!;
    }
    return [for (final e in picked.entries) (e.key, e.value)];
  }

  static void _putOverrides(
    Map<String, String> env,
    List<(String, String)> overrides,
  ) {
    env['GIT_CONFIG_COUNT'] = '${overrides.length}';
    for (var i = 0; i < overrides.length; i++) {
      env['GIT_CONFIG_KEY_$i'] = overrides[i].$1;
      env['GIT_CONFIG_VALUE_$i'] = overrides[i].$2;
    }
  }

  /// The start folder (`-C`s from the current folder), the verb, and the
  /// arguments with the verb's safety flags. Throws [GitRefusal] for a
  /// global option the app does not use (`--git-dir`, `--exec-path`…) or
  /// a `-c` outside [_callerConfigKeys].
  static ({
    String start,
    String verb,
    List<String> rest,
    List<String> withFlags,
  })
  _parse(List<String> args) {
    var start = Directory.current.path;
    var i = 0;
    while (i < args.length && args[i].startsWith('-') && args[i] != '--') {
      final opt = args[i];
      if (opt == '--version') break;
      final width = _globalOptions[opt];
      if (width == null) {
        throw GitRefusal("opzione di git che l'app non usa: $opt");
      }
      if (width == 2) {
        if (i + 1 >= args.length) {
          throw GitRefusal('opzione di git senza valore: $opt');
        }
        final value = args[i + 1];
        if (opt == '-C') {
          start = p.normalize(p.join(start, value));
        } else {
          final key = value.split('=').first.toLowerCase();
          if (!_callerConfigKeys.contains(key)) {
            throw GitRefusal("-c $key non è fra quelli che l'app passa");
          }
        }
      }
      i += width;
    }
    final verb = i < args.length ? args[i] : '';
    final head = args.sublist(0, i < args.length ? i + 1 : i);
    final rest = i < args.length ? args.sublist(i + 1) : const <String>[];
    final flags = switch (verb) {
      'status' => const ['--ignore-submodules=all'],
      'diff' => const [
        '--no-ext-diff',
        '--no-textconv',
        '--ignore-submodules=all',
      ],
      'log' ||
      'show' ||
      'whatchanged' => const ['--no-ext-diff', '--no-textconv'],
      _ => const <String>[],
    };
    return (
      start: start,
      verb: verb,
      rest: rest,
      withFlags: [...head, ...flags, ...rest],
    );
  }
}

/// The entries of `git config --list --show-scope -z`: `scope NUL key LF
/// value NUL`, or `scope NUL key NUL` for a key without a value.
List<GitConfigEntry> parseConfigList(String out) {
  final parts = out.split('\x00');
  final entries = <GitConfigEntry>[];
  for (var i = 0; i + 1 < parts.length; i += 2) {
    final scope = parts[i];
    final kv = parts[i + 1];
    final nl = kv.indexOf('\n');
    entries.add(
      nl < 0
          ? (scope: scope, key: kv, value: null)
          : (
              scope: scope,
              key: kv.substring(0, nl),
              value: kv.substring(nl + 1),
            ),
    );
  }
  return entries;
}

/// The [SafeGit] of the app.
/// Tests hand their own (a temporary HOME, never the real global config).
SafeGit appSafeGit = SafeGit();

/// Starts [call] with exactly its environment.
Future<Process> startSafeGitCall(
  SafeGitCall call, {
  String? workingDirectory,
}) => Process.start(
  call.executable,
  call.arguments,
  environment: call.environment,
  includeParentEnvironment: false,
  workingDirectory: workingDirectory,
);

/// `git [args]` through [safeGit] (the app's by default), killed after
/// [timeout] (a [TimeoutException], like [KillOnTimeoutProcessRunner]). A
/// refused call comes back as its exit code (128, or 127 with no git of the
/// system) and the reason, never thrown.
Future<ProcessRunResult> runSafeGit(
  List<String> args, {
  Duration? timeout,
  bool allowMalformed = false,
  SafeGit? safeGit,
}) async {
  final SafeGitCall call;
  try {
    call = await (safeGit ?? appSafeGit).plan(args);
  } on GitRefusal catch (e) {
    return e.result;
  }
  return call.runAndFinish(
    () => KillOnTimeoutProcessRunner(
      allowMalformed: allowMalformed,
      start: (executable, arguments, {environment}) => startSafeGitCall(call),
    ).run(call.executable, call.arguments, timeout: timeout),
  );
}

/// [runSafeGit] answering with a [ProcessResult], for the callers that
/// read one.
Future<ProcessResult> runSafeGitProcessResult(
  List<String> args, {
  SafeGit? safeGit,
}) async {
  final r = await runSafeGit(args, safeGit: safeGit);
  return ProcessResult(0, r.exitCode, r.stdout, r.stderr);
}
