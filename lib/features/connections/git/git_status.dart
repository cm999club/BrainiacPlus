import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/git_hosts/git_host.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/services/github/gh_client.dart';
import '../../../core/widgets/glass/glass_kit.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../github_app_login.dart' show githubAppTokenProvider;
import 'git_providers.dart';

/// How one of the three is doing, in a line and a colour. Read from what is
/// on this computer: no server is asked.
(String, Color) gitTabStatus(WidgetRef ref, GitTab tab) {
  final t = ref.context.l10n;
  switch (tab) {
    case GitTab.git:
      return switch (ref.watch(gitSignerProvider).valueOrNull) {
        null => (t.cnChecking, GlassInk.soft),
        GitSigner(installed: false) => (t.gitcGitMissing, GlassInk.warn),
        GitSigner(unread: _?) => (t.gitcGitUnread, GlassInk.warn),
        final s when !s.complete => (t.gitcNoSigner, GlassInk.warn),
        final s => (t.gitcSignedBy(s.name), GlassInk.done),
      };
    case GitTab.github:
      final gh = ref.watch(ghAuthProvider);
      return switch (gh.valueOrNull) {
        null when gh.isLoading => (t.cnChecking, GlassInk.soft),
        null => (t.ghcStateUnread, GlassInk.warn),
        GhAuth(activeLogin: final login?) => (
          '@$login',
          gh.hasError ? GlassInk.warn : GlassInk.done,
        ),
        _ => (t.cnGhNone, GlassInk.soft),
      };
    case GitTab.gitlab:
      return gitAccountsStatus(t, [
        for (final a in ref.watch(gitHostsProvider))
          if (a.kind == GitHostKind.gitlab) a,
      ], ref.watch(gitClockProvider)());
  }
}

/// The accounts of one kind in a line: the one that needs something first.
(String, Color) gitAccountsStatus(
  AppLocalizations t,
  List<GitHostAccount> accounts,
  DateTime now,
) {
  if (accounts.isEmpty) return (t.cnGhNone, GlassInk.soft);
  final worst = accounts.reduce(
    (a, b) =>
        gitTokenHealth(b, now).index > gitTokenHealth(a, now).index ? b : a,
  );
  return switch (gitTokenHealth(worst, now)) {
    GitTokenHealth.over => (t.gitcTokenOver(worst.server.label), GlassInk.warn),
    GitTokenHealth.soon => (
      t.gitcSoon(worst.daysLeftAt(now) ?? 0),
      GlassInk.warn,
    ),
    GitTokenHealth.good => (
      accounts.length == 1
          ? t.gitcAt(worst.username, worst.server.label)
          : t.gitcServers(accounts.length),
      GlassInk.done,
    ),
  };
}

/// The three in one line, for the menu of Connessioni and the grid of
/// Impostazioni: what needs the person first, who is connected otherwise.
/// Read from this computer, like [gitTabStatus].
(String, Color) gitSectionStatus(WidgetRef ref) {
  final t = ref.context.l10n;
  final quiet = Colors.white.withValues(alpha: 0.5);
  final gh = ref.watch(ghAuthProvider);
  final accounts = ref.watch(gitHostsProvider);
  final now = ref.watch(gitClockProvider)();
  for (final a in accounts) {
    if (gitTokenHealth(a, now) == GitTokenHealth.over) {
      return (t.gitcTokenOver(a.server.label), HudTheme.amber);
    }
  }
  final signer = ref.watch(gitSignerProvider).valueOrNull;
  if (signer != null && !signer.installed) {
    return (t.gitcGitMissing, HudTheme.amber);
  }
  final onGithub =
      ref.watch(githubAppTokenProvider)?.login ?? gh.valueOrNull?.activeLogin;
  final connected = [
    if (onGithub != null) 'GitHub',
    if (accounts.any((a) => a.kind == GitHostKind.gitlab)) 'GitLab',
    for (final a in accounts)
      if (a.kind != GitHostKind.gitlab) a.server.label,
  ];
  if (connected.isEmpty) {
    return gh.isLoading ? (t.cnChecking, quiet) : (t.cnGhNone, HudTheme.amber);
  }
  if (signer != null && signer.unread == null && !signer.complete) {
    return (t.gitcNoSigner, HudTheme.amber);
  }
  return (t.gitcConnected(connected.join(' · ')), HudTheme.ok);
}
