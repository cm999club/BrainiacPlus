import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/package_service.dart';
import '../../core/platform/system_installer.dart';
import '../../core/services/github/gh_client.dart';
import '../../core/services/github/github_app.dart';
import '../../core/services/service_logo.dart';
import '../../core/theme/app_icons.dart';
import '../../core/widgets/service_mark.dart';
import '../dashboard/widgets/hud/hud_theme.dart';
import 'connections_screen.dart' show CommandBox;
import 'git_github_info.dart';
import 'github_app_login.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// How the card installs `gh`: one `apt install gh` through polkit's own
/// dialog. A seam so tests never reach apt.
final githubInstallerProvider =
    Provider<Future<PackageActionResult> Function()>(
      (ref) =>
          () => SystemInstaller().install(const ['gh']),
    );

/// The GitHub section of «Connessioni» (spec 2026-11-05 §4.8): what `gh`
/// says on this machine, read from [ghAuthProvider]. Never the token,
/// never the raw output of `gh auth status`: only the active login and how
/// many accounts `gh` knows. The person logs in either with `gh auth login`
/// in a terminal or, once the BrainiacPlus GitHub App is registered, with
/// «Accedi con BrainiacPlus» ([GithubAppLoginSection], spec
/// 2026-11-24-github-app-design): then `gh` runs with the app's token.
class GithubConnectionCard extends ConsumerStatefulWidget {
  const GithubConnectionCard({super.key});

  @override
  ConsumerState<GithubConnectionCard> createState() =>
      _GithubConnectionCardState();
}

class _GithubConnectionCardState extends ConsumerState<GithubConnectionCard> {
  bool _installing = false;

  /// What the last install ended with, until the next «Ricontrolla».
  String? _note;

  /// «Cambia account» opened: the command to run in the terminal shows.
  bool _switching = false;

  /// «Altro modo: dal terminale» opened: the gh commands show.
  bool _otherWay = false;

  /// The app login is running, started from the card's main button.
  bool _signingIn = false;

  void _open(String url) => ref.read(githubOpenUrlProvider)(Uri.parse(url));

  Widget _otherWayToggle(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: TextButton.icon(
      key: const ValueKey('gh.other'),
      onPressed: () => setState(() => _otherWay = !_otherWay),
      style: TextButton.styleFrom(
        foregroundColor: Colors.white.withValues(alpha: 0.6),
        padding: const EdgeInsets.symmetric(horizontal: 4),
      ),
      icon: Icon(
        _otherWay ? AppIcons.chevronDown : AppIcons.chevronRight,
        size: 14,
      ),
      label: Text(
        context.l10n.ghcOtherWay,
        style: const TextStyle(fontSize: 12),
      ),
    ),
  );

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

  /// Installs gh after a yes; true when apt said it went through.
  Future<bool> _install() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.ghcInstallQ),
        content: Text(context.l10n.ghcInstallBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.l10n.commonCancel),
          ),
          FilledButton(
            key: const ValueKey('gh.install-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(context.l10n.commonInstall),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return false;
    setState(() {
      _installing = true;
      _note = null;
    });
    final t = context.l10n;
    PackageActionResult result;
    try {
      result = await ref.read(githubInstallerProvider)();
    } catch (e) {
      result = PackageActionResult(
        ok: false,
        message: t.ghcInstallFailed('$e'),
      );
    }
    if (!mounted) return false;
    setState(() {
      _installing = false;
      _note = result.ok
          ? null
          : result.cancelled
          ? context.l10n.ghcInstallCancelled
          : result.message;
    });
    // Installato o no, si chiede di nuovo a gh: la card crede a lui, non
    // all'esito dell'installazione.
    ref.invalidate(ghAuthProvider);
    return result.ok;
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(ghAuthProvider);
    final value = auth.valueOrNull;
    // With the app registered its login is the way in; gh's own login
    // stays behind «Altro modo».
    final appFirst = ref.watch(githubAppClientIdProvider).isNotEmpty;
    final busy = _installing || _signingIn;
    final loading = auth.isLoading && value == null;
    // A «Ricontrolla» over a value read before: the card keeps that state
    // but says gh is being asked again, and takes no second Ricontrolla.
    final rechecking = auth.isLoading && value != null;
    // A «Ricontrolla» that failed keeps the value read before (Riverpod
    // carries it into the error): say it is not fresh instead of showing
    // «Collegato come X» as if gh had just confirmed it.
    // While the next «Ricontrolla» runs the card says «Verifica in
    // corso…» instead (the button is disabled), still never green; the
    // warning comes back if that read fails too.
    final stale = value != null && auth.hasError;

    final (
      Color tone,
      IconData icon,
      String title,
      String body,
    ) = switch (value) {
      _ when loading => (
        Colors.white.withValues(alpha: 0.3),
        AppIcons.refresh,
        'GitHub',
        context.l10n.cnChecking,
      ),
      null => (
        HudTheme.amber,
        AppIcons.gitBranch,
        context.l10n.ghcStateUnread,
        context.l10n.ghcNoAnswer,
      ),
      GhAuth(installed: false) => (
        HudTheme.amber,
        AppIcons.download,
        context.l10n.ghcNotInstalled,
        appFirst
            ? context.l10n.ghcNotInstalledAppBody
            : context.l10n.ghcNotInstalledBody,
      ),
      GhAuth(loggedIn: false) => (
        HudTheme.amber,
        AppIcons.terminal,
        context.l10n.ghcNotLinked,
        appFirst ? context.l10n.ghcLinkBodyApp : context.l10n.ghcLinkBody,
      ),
      final GhAuth a => (
        HudTheme.ok,
        AppIcons.gitBranch,
        context.l10n.ghcLinkedAs('${a.activeLogin}'),
        context.l10n.ghcLinkedBody,
      ),
    };
    final accounts = value?.accounts ?? 0;
    // Never the green of a fresh read for a state gh did not confirm.
    final cardTone = stale ? HudTheme.amber : tone;
    final linked = value != null && value.loggedIn;
    final login = value?.activeLogin;
    // gh acts with the app's token when the app holds a live one for the
    // account gh reports (runGhProcess passes it as GH_TOKEN).
    final appToken = linked ? ref.watch(githubAppTokenProvider) : null;
    // A login made with the app that ran out: gh is logged out again.
    final ownToken = ref.watch(githubAppTokenProvider);
    final expiredLogin = ownToken != null && ownToken.expiredAt(DateTime.now())
        ? ownToken.login
        : null;
    final viaApp =
        appToken != null &&
        appToken.login == login &&
        !appToken.expiredAt(DateTime.now());

    return Container(
      key: const ValueKey('gh.card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cardTone.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cardTone.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // GitHub's official logo (the user's request of 2026-12-06),
              // with the state's icon as a small badge on its corner.
              SizedBox(
                width: 34,
                height: 34,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    const ServiceMark(logos: [ServiceLogo.github], size: 30),
                    Positioned(
                      right: -2,
                      bottom: -2,
                      child: Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          color: HudTheme.background,
                          shape: BoxShape.circle,
                          border: Border.all(color: cardTone, width: 1),
                        ),
                        child: Icon(icon, size: 9, color: cardTone),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      key: const ValueKey('gh.title'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (!loading) ...[
                      const SizedBox(height: 3),
                      _StatusPill(
                        label: linked && !stale
                            ? context.l10n.ghcStatusLinked
                            : context.l10n.ghcStatusTodo,
                        tone: cardTone,
                      ),
                    ],
                  ],
                ),
              ),
              const GitInfoButton(GitInfoTopic.github),
              IconButton(
                key: const ValueKey('gh.recheck'),
                onPressed: loading || rechecking || _installing
                    ? null
                    : _recheck,
                icon: const Icon(AppIcons.refresh, size: 16),
                color: Colors.white.withValues(alpha: 0.45),
                tooltip: context.l10n.cnRecheck,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            body,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.6),
              fontSize: 12,
              height: 1.4,
            ),
          ),
          if (rechecking) ...[
            const SizedBox(height: 6),
            Text(
              context.l10n.cnChecking,
              key: const ValueKey('gh.rechecking'),
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.6),
                fontSize: 12,
                height: 1.4,
              ),
            ),
          ],
          if (stale && !rechecking) ...[
            const SizedBox(height: 6),
            Text(
              context.l10n.ghcStale,
              key: const ValueKey('gh.stale'),
              style: const TextStyle(
                color: HudTheme.amber,
                fontSize: 12,
                height: 1.4,
              ),
            ),
          ],
          if (linked && login != null) ...[
            const SizedBox(height: 10),
            _FactRow(
              key: const ValueKey('gh.row.account'),
              icon: AppIcons.agents,
              label: context.l10n.ghcRowAccount,
              value: '@$login',
            ),
            _FactRow(
              key: const ValueKey('gh.row.access'),
              icon: AppIcons.key,
              label: context.l10n.ghcRowAccess,
              value: viaApp
                  ? context.l10n.ghcAccessApp
                  : context.l10n.ghcAccessGh,
            ),
            if (viaApp)
              _FactRow(
                key: const ValueKey('gh.row.expires'),
                icon: AppIcons.history,
                label: context.l10n.ghcRowExpires,
                value: appToken.expiresAt == null
                    ? context.l10n.ghcNoExpiry
                    : MaterialLocalizations.of(
                        context,
                      ).formatMediumDate(appToken.expiresAt!.toLocal()),
              ),
            if (accounts > 1)
              _FactRow(
                key: const ValueKey('gh.accounts'),
                icon: AppIcons.agents,
                label: context.l10n.ghcRowAccounts,
                value: '$accounts',
              ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 4,
              runSpacing: 2,
              children: [
                TextButton.icon(
                  key: const ValueKey('gh.profile'),
                  onPressed: () => _open('https://github.com/$login'),
                  icon: const Icon(AppIcons.externalLink, size: 14),
                  label: Text(context.l10n.ghcOpenProfile),
                ),
                TextButton.icon(
                  key: const ValueKey('gh.manage'),
                  onPressed: () => _open(kGithubAppAuthorizationsUrl),
                  icon: const Icon(AppIcons.externalLink, size: 14),
                  label: Text(context.l10n.ghcManageAccess),
                ),
                TextButton.icon(
                  key: const ValueKey('gh.switch'),
                  onPressed: () => setState(() => _switching = !_switching),
                  icon: const Icon(AppIcons.repeat, size: 14),
                  label: Text(context.l10n.ghcSwitchAccount),
                ),
              ],
            ),
            if (_switching) ...[
              Text(
                context.l10n.ghcSwitchHint,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.6),
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 4),
              CommandBox(
                command: accounts > 1 ? 'gh auth switch' : 'gh auth login',
              ),
            ],
          ],
          if (value != null && !value.installed && appFirst) ...[
            const SizedBox(height: 10),
            _MainButton(
              key: const ValueKey('gh.install-signin'),
              icon: AppIcons.download,
              label: context.l10n.ghcInstallSignIn,
              busy: busy,
              onPressed: busy ? null : _installAndSignIn,
            ),
            _otherWayToggle(context),
            if (_otherWay) ...[
              const CommandBox(command: 'sudo apt install gh'),
              const SizedBox(height: 6),
              const CommandBox(command: 'gh auth login'),
            ],
          ],
          if (value != null && !value.installed && !appFirst) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                TextButton.icon(
                  key: const ValueKey('gh.install'),
                  onPressed: _installing ? null : _install,
                  icon: _installing
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(AppIcons.download, size: 14),
                  label: Text(context.l10n.ghcInstallApt),
                ),
              ],
            ),
            const CommandBox(command: 'sudo apt install gh'),
          ],
          if (value != null && value.installed && !value.loggedIn) ...[
            if (appFirst) ...[
              if (expiredLogin != null) ...[
                const SizedBox(height: 6),
                Text(
                  context.l10n.ghAppExpired(expiredLogin),
                  key: const ValueKey('ghapp.status'),
                  style: const TextStyle(
                    color: HudTheme.amber,
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              _MainButton(
                key: const ValueKey('gh.signin'),
                icon: AppIcons.gitBranch,
                label: context.l10n.ghcSignInGithub,
                busy: _signingIn,
                onPressed: busy ? null : _signIn,
              ),
              _otherWayToggle(context),
              if (_otherWay) const CommandBox(command: 'gh auth login'),
            ] else ...[
              const SizedBox(height: 8),
              const CommandBox(command: 'gh auth login'),
            ],
          ],
          // Linked with gh's own login: the app's sign-in is offered as the
          // better way, in plain sight (user's request of 2026-12-18).
          if (linked && appFirst && ownToken == null) ...[
            const SizedBox(height: 10),
            Container(
              key: const ValueKey('gh.switch-to-app'),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: HudTheme.violet.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: HudTheme.violetSoft.withValues(alpha: 0.35),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.l10n.ghcSwitchBody,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.75),
                      fontSize: 12,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 10),
                  _MainButton(
                    key: const ValueKey('gh.signin'),
                    icon: AppIcons.gitBranch,
                    label: context.l10n.ghcSwitchToApp,
                    busy: _signingIn,
                    onPressed: busy ? null : _signIn,
                  ),
                ],
              ),
            ),
          ],
          if (linked && appFirst && ownToken != null)
            const GithubAppLoginSection(),
          if (_note != null) ...[
            const SizedBox(height: 6),
            Text(
              _note!,
              key: const ValueKey('gh.note'),
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: HudTheme.amber, fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }
}

/// A small rounded label with the card's state, in the card's tone.
class _MainButton extends StatelessWidget {
  const _MainButton({
    super.key,
    required this.icon,
    required this.label,
    required this.busy,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final bool busy;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: HudTheme.violet,
        foregroundColor: Colors.white,
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
      icon: busy
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white,
              ),
            )
          : Icon(icon, size: 16),
      label: Text(label),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.label, required this.tone});

  final String label;
  final Color tone;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: tone.withValues(alpha: 0.4)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: tone,
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.3,
        ),
      ),
    );
  }
}

/// One fact of the link: [icon], [label] in a column of its own, [value].
class _FactRow extends StatelessWidget {
  const _FactRow({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              icon,
              size: 13,
              color: Colors.white.withValues(alpha: 0.45),
            ),
          ),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 110),
            child: Text(
              label,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.55),
                fontSize: 12,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}
