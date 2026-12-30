import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/git_hosts/git_host.dart';
import '../../../core/git_hosts/git_host_api.dart';
import '../../../core/git_hosts/gitea_api.dart';
import '../../../core/git_hosts/gitlab_api.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/dialogs/room_dialog.dart';
import '../../../core/widgets/glass/glass_kit.dart';
import 'git_host_form.dart';
import 'git_parts.dart';
import 'git_providers.dart';
import 'git_words.dart';

/// One connected account: who, where, what the token may do and for how
/// long, the last projects there.
class GitHostCard extends ConsumerStatefulWidget {
  const GitHostCard({super.key, required this.account});

  final GitHostAccount account;

  @override
  ConsumerState<GitHostCard> createState() => _GitHostCardState();
}

class _GitHostCardState extends ConsumerState<GitHostCard> {
  bool _renewing = false;
  bool _changing = false;
  (String, bool)? _said;

  GitHostAccount get _account => widget.account;
  String get _where => _account.server.label;

  String _day(DateTime at) =>
      MaterialLocalizations.of(context).formatMediumDate(at.toLocal());

  Future<void> _renew() async {
    if (_renewing) return;
    final t = context.l10n;
    final yes = await roomConfirm(
      context,
      title: t.gitcRenewQ,
      body: t.gitcRenewBody(_where),
      icon: AppIcons.repeat,
      keepLabel: t.commonCancel,
      go: RoomAction(
        key: const ValueKey('git.renew.go'),
        label: t.gitcRenew,
        tone: RoomActionTone.primary,
        onPressed: () {},
      ),
    );
    if (!yes || !mounted) return;
    setState(() {
      _renewing = true;
      _said = null;
    });
    String? error;
    try {
      await ref.read(gitHostsProvider.notifier).renew(_account);
    } on Object catch (e) {
      error = gitProblemWords(t, e, _where);
    }
    if (!mounted) return;
    final until = ref.read(gitHostStoreProvider)?.of(_account.server);
    setState(() {
      _renewing = false;
      _said = error != null
          ? (error, false)
          : (
              until?.expiresAt == null
                  ? t.gitcRenewed
                  : t.gitcRenewedUntil(_day(until!.expiresAt!)),
              true,
            );
    });
  }

  Future<void> _forget() async {
    final t = context.l10n;
    final canRevoke = _account.kind == GitHostKind.gitlab && _account.canUseApi;
    final said = await showRoomDialog<({bool revoke})>(
      context,
      builder: (_) => _ForgetDialog(server: _where, canRevoke: canRevoke),
    );
    if (said == null || !mounted) return;
    final accounts = ref.read(gitHostsProvider.notifier);
    final messenger = ScaffoldMessenger.maybeOf(context);
    String? error;
    if (said.revoke) {
      final api = GitlabApi(
        _account.server,
        token: _account.token,
        open: ref.read(gitHttpProvider),
      );
      try {
        await api.revoke();
      } on Object catch (e) {
        // Taken away here all the same: the person learns what is left.
        error = t.gitcNotRevoked(gitProblemWords(t, e, _where));
      } finally {
        api.close();
      }
    }
    try {
      accounts.forget(_account.server);
    } on GitHostNotSaved catch (e) {
      error = gitProblemWords(t, e, _where);
    }
    // The card is gone with its account: what went wrong is said outside.
    if (error == null) return;
    if (mounted) setState(() => _said = (error!, false));
    messenger?.showSnackBar(SnackBar(content: Text(error)));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final a = _account;
    final now = ref.watch(gitClockProvider)();
    final live = ref.watch(gitHostLiveProvider(a.server));
    final problem = switch (live.error) {
      final GitHostException e when !live.isLoading => e,
      _ => null,
    };
    final health = gitTokenHealth(a, now);
    final days = a.daysLeftAt(now);
    final refused = problem?.problem == GitHostProblem.unauthorized;
    final (String word, Color tone) = switch (health) {
      GitTokenHealth.over => (t.gitcOver, GlassInk.danger),
      _ when refused => (t.gitcRefused, GlassInk.danger),
      _ when problem != null => (t.gitcSilent, GlassInk.warn),
      GitTokenHealth.soon => (t.gitcSoon(days ?? 0), GlassInk.warn),
      GitTokenHealth.good => (t.ghcStatusLinked, GlassInk.done),
    };
    final dead = health == GitTokenHealth.over || refused;
    final name = a.name;
    final version = live.valueOrNull?.self.version ?? a.version;
    return GlassSection(
      key: ValueKey('git.account.$_where'),
      tone: dead ? GlassInk.warn : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GitAccountHead(
            logo: gitKindLogo(a.kind),
            title: '@${a.username}',
            line: [
              _where,
              if (name != null && name != a.username) name,
            ].join(' · '),
            pill: GlassPill(
              word,
              key: ValueKey('git.account.state.$_where'),
              color: tone,
            ),
            actions: [
              if (a.kind.hasApi)
                GlassIconButton(
                  key: ValueKey('git.account.recheck.$_where'),
                  icon: AppIcons.refresh,
                  tooltip: t.cnRecheck,
                  onPressed: live.isLoading
                      ? null
                      : () => ref.invalidate(gitHostLiveProvider(a.server)),
                ),
            ],
          ),
          const SizedBox(height: 14),
          GitFacts([
            GitFact(
              icon: AppIcons.globe,
              label: t.gitcFactServer,
              value: [
                if (a.kind != GitHostKind.other) gitKindName(t, a.kind),
                ?version,
                if (a.kind == GitHostKind.other) _where,
              ].join(' '),
            ),
            GitFact(
              icon: AppIcons.shieldCheck,
              label: t.gitcFactCan,
              value: a.canUseApi ? t.gitcCanAll : t.gitcCanPush,
            ),
            if (a.kind.hasApi)
              GitFact(
                icon: AppIcons.key,
                label: t.gitcToken,
                value: [
                  ?a.tokenName,
                  if (a.expiresAt case final end?)
                    health == GitTokenHealth.over
                        ? t.gitcEnded(_day(end))
                        : t.gitcUntil(_day(end))
                  else
                    t.gitcNoEnd,
                ].join(' · '),
              ),
          ]),
          if (days != null) ...[
            const SizedBox(height: 10),
            GlassMeter(
              value: days / 365,
              label: dead ? null : t.gitcDaysLeft(days),
              tone: switch (health) {
                GitTokenHealth.good => KitTone.done,
                GitTokenHealth.soon => GlassInk.warn,
                GitTokenHealth.over => GlassInk.danger,
              },
            ),
          ],
          if (health == GitTokenHealth.over)
            GitSaid(t.gitcErrOver)
          else if (problem != null)
            GitSaid(gitProblemWords(t, problem, _where))
          else if (!a.canUseApi && a.kind.hasApi)
            GitSaid(t.gitcLimited),
          if (_said case (final text, final good)?) GitSaid(text, good: good),
          if (_changing)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: GitHostForm(
                server: (server: a.server, kind: a.kind),
                onClose: () => setState(() => _changing = false),
                onDone: (_) => setState(() {
                  _changing = false;
                  _said = (t.gitcChanged, true);
                }),
              ),
            )
          else ...[
            const SizedBox(height: 14),
            _actions(t, dead: dead),
          ],
          GitRecent(live.valueOrNull?.recent, title: t.gitcRecent),
        ],
      ),
    );
  }

  Widget _actions(AppLocalizations t, {required bool dead}) {
    final a = _account;
    final change = GlassButton(
      key: ValueKey('git.account.change.$_where'),
      icon: AppIcons.key,
      label: t.gitcChangeToken,
      primary: dead,
      onPressed: () => setState(() {
        _changing = true;
        _said = null;
      }),
    );
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (dead)
          change
        else if (a.canRenew && a.expiresAt != null)
          GlassButton(
            key: ValueKey('git.account.renew.$_where'),
            icon: AppIcons.repeat,
            label: t.gitcRenew,
            busy: _renewing,
            onPressed: _renew,
          ),
        if (!dead) change,
        if (a.kind.hasApi) ...[
          TextButton.icon(
            onPressed: () => gitOpen(ref, a.server.at(a.username)),
            icon: const Icon(AppIcons.externalLink, size: 15),
            label: Text(t.gitcProfile),
          ),
          TextButton.icon(
            onPressed: () => gitOpen(
              ref,
              a.kind == GitHostKind.gitlab
                  ? GitlabApi.tokensPage(a.server)
                  : GiteaApi.tokensPage(a.server),
            ),
            icon: const Icon(AppIcons.externalLink, size: 15),
            label: Text(t.gitcMyTokens),
          ),
        ],
        TextButton.icon(
          key: ValueKey('git.account.forget.$_where'),
          onPressed: _forget,
          icon: const Icon(AppIcons.unlink, size: 15),
          label: Text(t.gitcForget),
        ),
      ],
    );
  }
}

/// «Scollegare?»: what goes and what stays, with the choice of taking the
/// token back on the server too.
class _ForgetDialog extends StatefulWidget {
  const _ForgetDialog({required this.server, required this.canRevoke});

  final String server;
  final bool canRevoke;

  @override
  State<_ForgetDialog> createState() => _ForgetDialogState();
}

class _ForgetDialogState extends State<_ForgetDialog> {
  late bool _revoke = widget.canRevoke;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return RoomDialog(
      title: t.gitcForgetQ(widget.server),
      icon: AppIcons.unlink,
      size: RoomDialogSize.regular,
      body: [
        Text(t.gitcForgetBody),
        if (widget.canRevoke)
          CheckboxListTile(
            key: const ValueKey('git.forget.revoke'),
            contentPadding: const EdgeInsets.only(top: 8),
            controlAffinity: ListTileControlAffinity.leading,
            value: _revoke,
            onChanged: (v) => setState(() => _revoke = v ?? false),
            title: Text(t.gitcForgetRevoke(widget.server)),
            subtitle: Text(t.gitcForgetRevokeHint),
          ),
      ],
      cancel: RoomAction(
        key: const ValueKey('git.forget.keep'),
        label: t.commonCancel,
        onPressed: () => roomClose<({bool revoke})>(context),
      ),
      primary: RoomAction(
        key: const ValueKey('git.forget.go'),
        label: t.gitcForget,
        icon: AppIcons.unlink,
        tone: RoomActionTone.danger,
        onPressed: () => roomClose(context, (revoke: _revoke)),
      ),
    );
  }
}
