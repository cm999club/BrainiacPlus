import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../../core/git_hosts/git_host.dart';
import '../../../core/git_hosts/git_host_api.dart';
import '../../../core/git_hosts/gitlab_api.dart';
import '../../../core/git_hosts/io/git_host_store.dart';
import '../../../core/git_hosts/io/ssh_folder.dart';
import '../../../core/git_hosts/ssh/known_hosts.dart';
import '../../../core/services/git/safe_git.dart';
import '../../../core/services/github/gh_client.dart';
import '../github_app_login.dart' show githubAppHomeProvider;

/// The three things the section «Git» of Connessioni manages.
enum GitTab { git, github, gitlab }

/// The one open, kept while the app runs: whoever comes back finds it.
final gitTabProvider = StateProvider<GitTab>((_) => GitTab.git);

/// How the app reaches a Git server. A seam for the tests.
final gitHttpProvider = Provider<http.Client Function()>(
  (_) => http.Client.new,
);

/// The clock of the tokens' ends. A seam for the tests.
final gitClockProvider = Provider<DateTime Function()>((_) => DateTime.now);

// ── The accounts ────────────────────────────────────────────────────────

/// Null when the person's home is not known (and under `flutter test`).
final gitHostStoreProvider = Provider<GitHostStore?>((ref) {
  final home = ref.watch(githubAppHomeProvider);
  return home == null ? null : GitHostStore(home);
});

/// The accounts on GitLab, on the Gitea family and on the other servers.
final gitHostsProvider = NotifierProvider<GitHosts, List<GitHostAccount>>(
  GitHosts.new,
);

/// The change could not be written on disk.
class GitHostNotSaved implements Exception {
  const GitHostNotSaved();
}

class GitHosts extends Notifier<List<GitHostAccount>> {
  @override
  List<GitHostAccount> build() =>
      ref.watch(gitHostStoreProvider)?.read() ?? const [];

  GitHostStore? get _store => ref.read(gitHostStoreProvider);

  /// Keeps [account] in the place of the one its server had.
  void keep(GitHostAccount account) {
    final store = _store;
    if (store == null || !store.put(account)) throw const GitHostNotSaved();
    state = store.read();
  }

  /// Forgets the account of [server] on this computer.
  void forget(GitServer server) {
    final store = _store;
    if (store == null || !store.remove(server)) throw const GitHostNotSaved();
    state = store.read();
  }

  /// A new token in the place of [account]'s (GitLab only), good for as long
  /// as the server allows. The old one stops at once, so the file is tried
  /// first: a token that cannot be kept would lock the person out.
  Future<void> renew(GitHostAccount account) async {
    keep(account);
    final api = GitlabApi(
      account.server,
      token: account.token,
      open: ref.read(gitHttpProvider),
    );
    try {
      final next = await api.renew(ref.read(gitClockProvider)());
      keep(
        account.copyWith(token: next.token, expiresAt: () => next.expiresAt),
      );
    } finally {
      api.close();
    }
  }
}

/// What a connected server says when asked now.
typedef GitHostLive = ({GitHostSelf self, List<GitHostRepo> recent});

/// Asks the server of an account who the token is and what the person works
/// on there; null when that server has no API. Fails with a
/// [GitHostException].
final gitHostLiveProvider = FutureProvider.autoDispose
    .family<GitHostLive?, GitServer>((ref, server) async {
      final account = ref.watch(
        gitHostsProvider.select(
          (all) => all.where((a) => a.server == server).firstOrNull,
        ),
      );
      if (account == null) return null;
      final api = GitHostApi.of(account, open: ref.watch(gitHttpProvider));
      if (api == null) return null;
      try {
        final self = await api.self();
        // A token made only to push cannot list: the account is good anyway.
        final recent = await api
            .recent(limit: 4)
            .onError<GitHostException>((_, _) => const []);
        return (self: self, recent: recent);
      } finally {
        api.close();
      }
    });

/// The person's last projects on GitHub, as the other servers show theirs;
/// null while nobody is signed in or GitHub does not answer.
final githubRecentProvider = FutureProvider.autoDispose<List<GitHostRepo>?>((
  ref,
) async {
  final who = await ref.watch(ghAuthProvider.future);
  if (!who.loggedIn) return null;
  try {
    return await ref.watch(ghClientProvider).recentRepos(limit: 4);
  } on GhCallFailed {
    return null;
  }
});

/// How long before its end a token asks to be renewed.
const int kGitTokenSoonDays = 14;

/// How a token is doing, from what is known here.
enum GitTokenHealth { good, soon, over }

GitTokenHealth gitTokenHealth(GitHostAccount a, DateTime now) =>
    a.expiredAt(now)
    ? GitTokenHealth.over
    : (a.daysLeftAt(now) ?? kGitTokenSoonDays) < kGitTokenSoonDays
    ? GitTokenHealth.soon
    : GitTokenHealth.good;

// ── Who signs ───────────────────────────────────────────────────────────

/// How the person's global git config is read and written: [SafeGit], which
/// writes only name, email and first branch. A seam for the tests.
typedef GitGlobal = ({
  Future<Map<String, String>> Function() read,
  Future<void> Function(String key, String value) write,
});

final gitGlobalProvider = Provider<GitGlobal>(
  (_) => Platform.environment['FLUTTER_TEST'] == 'true'
      ? (
          read: () async => throw const GitRefusal(
            'git disabilitato nei test',
            exitCode: 127,
          ),
          write: (_, _) async => throw const GitRefusal(
            'git disabilitato nei test',
            exitCode: 127,
          ),
        )
      : (read: appSafeGit.readGlobal, write: appSafeGit.setGlobal),
);

/// Who signs the versions saved on this computer.
class GitSigner {
  const GitSigner({
    this.installed = true,
    this.name = '',
    this.email = '',
    this.branch = '',
    this.unread,
  });

  /// Whether git is on this computer.
  final bool installed;
  final String name;
  final String email;

  /// The first branch of a new project; empty for git's own choice.
  final String branch;

  /// Why git's configuration did not read, in git's words.
  final String? unread;

  bool get complete => name.isNotEmpty && email.isNotEmpty;
}

final gitSignerProvider = FutureProvider<GitSigner>((ref) async {
  try {
    final said = await ref.watch(gitGlobalProvider).read();
    return GitSigner(
      name: said['user.name'] ?? '',
      email: said['user.email'] ?? '',
      branch: said['init.defaultbranch'] ?? '',
    );
  } on GitRefusal catch (e) {
    return e.exitCode == 127
        ? const GitSigner(installed: false)
        : GitSigner(unread: e.message);
  }
});

/// The address GitHub gives to the commits of who keeps theirs private; null
/// when nobody is signed in or GitHub does not answer.
final githubPrivateEmailProvider = FutureProvider.autoDispose<String?>((
  ref,
) async {
  final who = await ref.watch(ghAuthProvider.future);
  if (!who.loggedIn) return null;
  try {
    return await ref.watch(ghClientProvider).privateEmail();
  } on GhCallFailed {
    return null;
  }
});

// ── The keys ────────────────────────────────────────────────────────────

/// The person's `~/.ssh`; null when the home is not known.
final sshFolderProvider = Provider<SshFolder?>((ref) {
  final home = ref.watch(githubAppHomeProvider);
  return home == null ? null : SshFolder(home);
});

/// The key pairs there, read again when someone invalidates it.
final sshKeysProvider = Provider<List<SshKeyFile>>(
  (ref) => ref.watch(sshFolderProvider)?.keys() ?? const [],
);

/// How this computer stands with a server, read again when someone
/// invalidates it.
final sshTrustProvider = Provider.family<SshTrust, SshPlace>(
  (ref, place) =>
      ref.watch(sshFolderProvider)?.trustOf(place) ?? SshTrust.unknown,
);

/// The servers typed under «Server che riconosci», while the app runs.
final sshTypedPlacesProvider = StateProvider<List<SshPlace>>((_) => const []);

/// The servers worth a line: the two big ones, those of the accounts (where
/// they answer ssh is in the address of their repositories) and the typed
/// ones.
final sshPlacesProvider = Provider.autoDispose<List<SshPlace>>((ref) {
  final out = <SshPlace>[
    const SshPlace('github.com'),
    const SshPlace('gitlab.com'),
  ];
  void add(SshPlace? place) {
    if (place != null && !out.contains(place)) out.add(place);
  }

  for (final a in ref.watch(gitHostsProvider)) {
    final said = ref
        .watch(gitHostLiveProvider(a.server))
        .valueOrNull
        ?.recent
        .map((r) => r.sshUrl)
        .nonNulls
        .firstOrNull;
    add(
      said == null
          ? SshPlace.tryParse(a.server.base.host)
          : SshPlace.tryParse(said),
    );
  }
  ref.watch(sshTypedPlacesProvider).forEach(add);
  return out;
});
