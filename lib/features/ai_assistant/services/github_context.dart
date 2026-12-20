import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/github/gh_client.dart';
import '../../../core/services/github/project_repo.dart';

/// The GITHUB block of a project run's prompt (spec 2026-11-05 §4.2): who
/// `gh` acts as, and whether the project has a repo. A machine state, not
/// something the user wrote: it sits beside the project context, never in
/// it (`projectAssistantContext` is also what the MCP server hands out).
///
/// [auth] null: not known yet (the first read is still running) — the block
/// says nothing about the account rather than guess. Never a token, never a
/// remote URL: only the login and `owner/name`.
String githubBlock({
  required GhAuth? auth,
  required ProjectRepo? repo,
  required bool offersTool,
}) {
  final lines = <String>['GITHUB'];
  if (auth == null) {
    lines.add('- Account: non ancora letto.');
  } else if (!auth.installed) {
    lines.add(
      '- GitHub non disponibile: `gh` non è installato su questa macchina.',
    );
  } else if (!auth.loggedIn) {
    lines.add(
      '- GitHub non collegato: la persona deve eseguire `gh auth login` nel '
      'terminale. Non chiedere token né URL con credenziali.',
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
  return githubBlock(auth: auth, repo: repo, offersTool: offersTool);
};
