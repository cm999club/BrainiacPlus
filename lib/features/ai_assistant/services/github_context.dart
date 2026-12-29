import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/git_hosts/git_host.dart';
import '../../../core/git_hosts/publish_destination.dart';
import '../../../core/services/github/gh_client.dart';
import '../../../core/services/github/project_repo.dart';
import '../../connections/git/git_providers.dart';
import '../models/publish_ask.dart' show placeLabel;

/// The GITHUB block of a project run's prompt (spec 2026-11-05 §4.2): who
/// `gh` acts as, and whether the project has a repo. A machine state, not
/// something the user wrote: it sits beside the project context, never in
/// it (`projectAssistantContext` is also what the MCP server hands out).
///
/// [auth] null: not known yet (the first read is still running) — the block
/// says nothing about the account rather than guess. Never a token, never a
/// remote URL: only the login and `owner/name`.
///
/// [accounts] are the Git servers the person connected: with one, or with a
/// project that is on another service, a second block GIT says them (spec
/// 2026-12-29-git-connections §7). Who only has GitHub pays nothing for it.
String githubBlock({
  required GhAuth? auth,
  required ProjectRepo? repo,
  required bool offersTool,
  List<GitHostAccount> accounts = const [],
  DateTime? now,
}) => [
  _githubLines(auth, repo, offersTool),
  ?_gitLines(repo, offersTool, accounts, now ?? DateTime.now()),
].join('\n');

String? _gitLines(
  ProjectRepo? repo,
  bool offersTool,
  List<GitHostAccount> accounts,
  DateTime now,
) {
  final place = _elsewhere(repo, accounts);
  if (accounts.isEmpty && place?.server == null) return null;
  final here = accounts.where((a) => a.server == place?.server).firstOrNull;
  final path = here == null ? null : repo!.remote!.pathOn(here.server);
  return [
    'GIT',
    for (final a in accounts)
      '- ${placeLabel(PublishPlace.host(a.server, a.kind))}: account '
          '${a.username}'
          '${a.expiredAt(now) ? ', token scaduto (la persona lo rinnova in Connessioni → Git)' : ''}.',
    if (place?.server != null)
      '- Questo progetto è su ${placeLabel(place!)}'
          '${path != null && isRepoPath(path) ? ': $path' : ''}'
          '${here == null ? ', dove nessun account è collegato (si collega in Connessioni → Git)' : ''}.',
    if (offersTool && accounts.isNotEmpty)
      '- Anche qui si pubblica con lo strumento github: «server» è uno di '
          'questi nomi. Non chiedere token né URL.',
  ].join('\n');
}

/// Where the project is, when it is not on GitHub.
PublishPlace? _elsewhere(ProjectRepo? repo, List<GitHostAccount> accounts) {
  if (repo == null || !repo.hasOrigin || repo.repo != null) return null;
  final place = placeOfRemote(repo.remote, accounts);
  return place.isGithub ? null : place;
}

String _githubLines(GhAuth? auth, ProjectRepo? repo, bool offersTool) {
  final lines = <String>['GITHUB'];
  if (auth == null) {
    lines.add('- Account: non ancora letto.');
  } else if (!auth.installed) {
    lines.add(
      '- GitHub non disponibile: `gh` non è installato su questa macchina.',
    );
  } else if (!auth.loggedIn) {
    lines.add(
      '- GitHub non collegato: la persona accede da Connessioni → Git, o con '
      '`gh auth login` nel terminale. Non chiedere token né URL con '
      'credenziali.',
    );
  } else {
    lines.add('- Account: ${auth.activeLogin} (gh, attivo).');
  }
  if (repo != null) {
    if (!repo.isGitRoot) {
      lines.add('- Questo progetto: non è la radice di un repository git suo.');
    } else if (repo.repo != null) {
      lines.add('- Questo progetto: repo ${repo.repo}.');
    } else if (repo.hasOrigin) {
      lines.add('- Questo progetto: ha un remote origin, non su GitHub.');
    } else {
      lines.add('- Questo progetto: nessun remote origin.');
    }
  }
  if (offersTool && auth != null && auth.loggedIn) {
    lines.add(
      '- Per pubblicare o fare push usa lo strumento github '
      '(chiede conferma alla persona). Non chiedere l\'URL di un repo.',
    );
  }
  return lines.join('\n');
}

/// The [githubBlock] of the project at [projectPath]: the account from the
/// cached [ghAuthProvider] (`gh auth status` reads the keyring, so it runs
/// once per cache), the repo read again each time from two local gits (a
/// remote the user added by hand must show). A machine nobody is logged in
/// on is read again next time: `gh auth login` in the terminal is the very
/// thing the block asks for. A `gh` that could not be read (timeout, no
/// network) gives the «not read» block, never a logout, and is asked again
/// next time too.
Future<String?> Function() githubBriefVia(
  ProviderContainer container,
  String projectPath, {
  required bool offersTool,
}) => () async {
  GhAuth? auth;
  try {
    auth = await container.read(ghAuthProvider.future);
  } on GhCallFailed {
    auth = null;
  }
  if (auth == null || !auth.loggedIn) container.invalidate(ghAuthProvider);
  final repo = await readProjectRepo(
    projectPath,
    container.read(projectRepoGitProvider),
  );
  return githubBlock(
    auth: auth,
    repo: repo,
    offersTool: offersTool,
    accounts: container.read(gitHostsProvider),
    now: container.read(gitClockProvider)(),
  );
};
