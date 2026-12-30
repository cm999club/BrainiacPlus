import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/l10n.dart';
import '../../core/platform/host_os.dart';
import '../../core/platform/system_install.dart';
import '../../core/services/github/gh_client.dart';
import '../../core/services/github/github_app.dart';
import '../../core/services/service_logo.dart';
import '../../core/theme/app_icons.dart';
import '../../core/widgets/glass/glass_kit.dart';
import '../../core/widgets/install/system_install_flow.dart';
import 'git/git_parts.dart';
import 'git/git_providers.dart' show githubRecentProvider;
import 'git_github_info.dart';
import 'github_app_login.dart';

/// The GitHub tab of «Git, GitHub e GitLab» (spec 2026-11-05 §4.8, redone in
/// glass 2026-12-29): what `gh` says on this machine, read from
/// [ghAuthProvider]. Never the token, never the raw output of `gh auth
/// status`: only the active login and how many accounts `gh` knows. The
/// person logs in either with `gh auth login` in a terminal or, once the
/// BrainiacPlus GitHub App is registered, with «Accedi con GitHub»
/// ([GithubAppLoginSection], spec 2026-11-24-github-app-design): then `gh`
/// runs with the app's token.
///
/// It stands on a [GlassPane]: the section's in Connessioni, its own in the
/// first run.
class GithubConnectionCard extends ConsumerStatefulWidget {
  const GithubConnectionCard({super.key});

  @override
  ConsumerState<GithubConnectionCard> createState() =>
      _GithubConnectionCardState();
}

class _GithubConnectionCardState extends ConsumerState<GithubConnectionCard> {
  /// What the last install or login ended with, until the next
  /// «Ricontrolla».
  String? _note;

  /// «Cambia account» opened: the command to run in the terminal shows.
  bool _switching = false;

  /// «Altro modo: dal terminale» opened: the gh commands show.
  bool _otherWay = false;

  /// The app login is running, started from the card's main button.
  bool _signingIn = false;

  void _recheck() {
    setState(() => _note = null);
    ref.invalidate(ghAuthProvider);
  }

  /// The main way in (user's choice of 2026-12-17): the BrainiacPlus
  /// GitHub App's login, the terminal only behind «Altro modo».
  Future<void> _signIn() async {
    setState(() {
      _signingIn = true;
      _note = null;
    });
    final note = await runGithubAppLogin(context, ref);
    if (!mounted) return;
    setState(() {
      _signingIn = false;
      _note = note;
    });
  }

  /// No gh yet: one click installs it and, once gh is there, opens the
  /// login. A refused or failed install stops there and says why.
  Future<void> _installAndSignIn() async {
    if (!await _install()) return;
    final auth = await ref
        .read(ghAuthProvider.future)
        .catchError((Object _) => const GhAuth(installed: false));
    if (!mounted || !auth.installed || auth.loggedIn) return;
    await _signIn();
  }

  /// Installs gh the way of this system, after a yes on the very command;
  /// true when it went through.
  Future<bool> _install() async {
    setState(() => _note = null);
    final said = await runSystemInstall(
      context,
      ref,
      ids: const ['gh'],
      name: kInstallables['gh']!.name,
    );
    if (!mounted || said == null) return false;
    setState(
      () => _note = said.ok
          ? null
          : said.cancelled
          ? context.l10n.ghcInstallCancelled
          : said.message,
    );
    // Installato o no, si chiede di nuovo a gh: la card crede a lui, non
    // all'esito dell'installazione.
    ref.invalidate(ghAuthProvider);
    return said.ok;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final auth = ref.watch(ghAuthProvider);
    final value = auth.valueOrNull;
    // With the app registered its login is the way in; gh's own login
    // stays behind «Altro modo».
    final appFirst = ref.watch(githubAppClientIdProvider).isNotEmpty;
    final installing = ref.watch(systemInstallRunningProvider);
    final loading = auth.isLoading && value == null;
    // A «Ricontrolla» over a value read before: the card keeps that state
    // but says gh is being asked again, and takes no second Ricontrolla.
    final rechecking = auth.isLoading && value != null;
    // A «Ricontrolla» that failed keeps the value read before (Riverpod
    // carries it into the error): say it is not fresh instead of showing
    // «Collegato come X» as if gh had just confirmed it. While the next
    // «Ricontrolla» runs the card says «Verifica in corso…» instead (the
    // button is disabled), still never green; the warning comes back if
    // that read fails too.
    final stale = value != null && auth.hasError;
    final linked = value != null && value.loggedIn;
    final login = value?.activeLogin;
    final (String title, String body) = switch (value) {
      _ when loading => ('GitHub', t.cnChecking),
      null => (t.ghcStateUnread, t.ghcNoAnswer),
      GhAuth(installed: false) => (
        t.ghcNotInstalled,
        appFirst ? t.ghcNotInstalledAppBody : t.ghcNotInstalledBody,
      ),
      GhAuth(loggedIn: false) => (
        t.ghcNotLinked,
        appFirst ? t.ghcLinkBodyApp : t.ghcLinkBody,
      ),
      _ => (t.ghcLinkedAs('$login'), t.ghcLinkedBody),
    };
    final tone = linked && !stale ? GlassInk.done : GlassInk.warn;
    return GlassSection(
      key: const ValueKey('gh.card'),
      tone: loading || (linked && !stale) ? null : GlassInk.warn,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GitAccountHead(
            logo: ServiceLogo.github,
            title: title,
            titleKey: const ValueKey('gh.title'),
            line: body,
            pill: loading
                ? null
                : GlassPill(
                    linked && !stale ? t.ghcStatusLinked : t.ghcStatusTodo,
                    color: tone,
                  ),
            actions: [
              const GitInfoButton(GitInfoTopic.github, size: 18),
              IconButton(
                key: const ValueKey('gh.recheck'),
                onPressed: loading || rechecking || installing
                    ? null
                    : _recheck,
                icon: const Icon(AppIcons.refresh, size: 18),
                tooltip: t.cnRecheck,
              ),
            ],
          ),
          if (rechecking)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                t.cnChecking,
                key: const ValueKey('gh.rechecking'),
                style: TextStyle(color: GlassInk.soft, fontSize: 12.5),
              ),
            ),
          if (stale && !rechecking)
            GitSaid(t.ghcStale, key: const ValueKey('gh.stale')),
          if (linked && login != null)
            ..._linked(t, login, value.accounts, appFirst: appFirst),
          if (value != null && !linked)
            ..._way(
              t,
              installed: value.installed,
              appFirst: appFirst,
              busy: installing || _signingIn,
            ),
          if (_note case final note?)
            GitSaid(note, key: const ValueKey('gh.note')),
          if (linked && login != null)
            GitRecent(
              ref.watch(githubRecentProvider).valueOrNull,
              title: t.gitcRecent,
            ),
        ],
      ),
    );
  }

  // ── Linked ─────────────────────────────────────────────────────────────

  List<Widget> _linked(
    AppLocalizations t,
    String login,
    int accounts, {
    required bool appFirst,
  }) {
    // gh acts with the app's token when the app holds a live one for the
    // account gh reports (runGhProcess passes it as GH_TOKEN).
    final token = ref.watch(githubAppTokenProvider);
    final viaApp =
        token != null &&
        token.login == login &&
        !token.expiredAt(DateTime.now());
    return [
      const SizedBox(height: 14),
      GitFacts([
        GitFact(
          key: const ValueKey('gh.row.account'),
          icon: AppIcons.agents,
          label: t.ghcRowAccount,
          value: '@$login',
        ),
        GitFact(
          key: const ValueKey('gh.row.access'),
          icon: AppIcons.key,
          label: t.ghcRowAccess,
          value: viaApp ? t.ghcAccessApp : t.ghcAccessGh,
        ),
        if (viaApp)
          GitFact(
            key: const ValueKey('gh.row.expires'),
            icon: AppIcons.history,
            label: t.ghcRowExpires,
            value: token.expiresAt == null
                ? t.ghcNoExpiry
                : MaterialLocalizations.of(
                    context,
                  ).formatMediumDate(token.expiresAt!.toLocal()),
          ),
        if (accounts > 1)
          GitFact(
            key: const ValueKey('gh.accounts'),
            icon: AppIcons.people,
            label: t.ghcRowAccounts,
            value: '$accounts',
          ),
      ]),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          TextButton.icon(
            key: const ValueKey('gh.profile'),
            onPressed: () =>
                gitOpen(ref, Uri.parse('https://github.com/$login')),
            icon: const Icon(AppIcons.externalLink, size: 15),
            label: Text(t.ghcOpenProfile),
          ),
          TextButton.icon(
            key: const ValueKey('gh.manage'),
            onPressed: () =>
                gitOpen(ref, Uri.parse(kGithubAppAuthorizationsUrl)),
            icon: const Icon(AppIcons.externalLink, size: 15),
            label: Text(t.ghcManageAccess),
          ),
          TextButton.icon(
            key: const ValueKey('gh.switch'),
            onPressed: () => setState(() => _switching = !_switching),
            icon: const Icon(AppIcons.repeat, size: 15),
            label: Text(t.ghcSwitchAccount),
          ),
        ],
      ),
      if (_switching) ...[
        GitHint(t.ghcSwitchHint, top: 10),
        const SizedBox(height: 6),
        GitCode(accounts > 1 ? 'gh auth switch' : 'gh auth login'),
      ],
      // Linked with gh's own login: the app's sign-in is offered as the
      // better way, in plain sight (user's request of 2026-12-18).
      if (appFirst && token == null)
        Padding(
          key: const ValueKey('gh.switch-to-app'),
          padding: const EdgeInsets.only(top: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GitHint(t.ghcSwitchBody),
              const SizedBox(height: 10),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: GlassButton(
                  key: const ValueKey('gh.signin'),
                  icon: AppIcons.shieldCheck,
                  label: t.ghcSwitchToApp,
                  primary: true,
                  busy: _signingIn,
                  onPressed: _signingIn ? null : _signIn,
                ),
              ),
            ],
          ),
        ),
      if (appFirst && token != null) const GithubAppLoginSection(),
    ];
  }

  // ── The way in ─────────────────────────────────────────────────────────

  List<Widget> _way(
    AppLocalizations t, {
    required bool installed,
    required bool appFirst,
    required bool busy,
  }) {
    // The command of this system: apt here, Homebrew or winget elsewhere.
    final install = installed
        ? null
        : kInstallables['gh']!.on(ref.watch(hostOsProvider))?.command;
    final commands = [?install, 'gh auth login'];
    // A login made with the app that ran out: gh is logged out again.
    final token = ref.watch(githubAppTokenProvider);
    final over = token != null && token.expiredAt(DateTime.now())
        ? token.login
        : null;
    return [
      if (installed && appFirst && over != null)
        GitSaid(t.ghAppExpired(over), key: const ValueKey('ghapp.status')),
      const SizedBox(height: 14),
      if (!installed || appFirst)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: installed
              ? GlassButton(
                  key: const ValueKey('gh.signin'),
                  icon: AppIcons.gitBranch,
                  label: t.ghcSignInGithub,
                  primary: true,
                  busy: _signingIn,
                  onPressed: busy ? null : _signIn,
                )
              : GlassButton(
                  key: ValueKey(appFirst ? 'gh.install-signin' : 'gh.install'),
                  icon: AppIcons.download,
                  label: appFirst ? t.ghcInstallSignIn : t.commonInstall,
                  primary: true,
                  busy: busy,
                  onPressed: busy
                      ? null
                      : appFirst
                      ? _installAndSignIn
                      : _install,
                ),
        ),
      if (appFirst)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: TextButton.icon(
              key: const ValueKey('gh.other'),
              onPressed: () => setState(() => _otherWay = !_otherWay),
              icon: Icon(
                _otherWay ? AppIcons.chevronDown : AppIcons.chevronRight,
                size: 15,
              ),
              label: Text(t.ghcOtherWay),
            ),
          ),
        ),
      if (_otherWay || !appFirst)
        for (final command in commands)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: GitCode(command),
          ),
    ];
  }
}
