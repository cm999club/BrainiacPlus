/// «Dove va» of «Salva versione»: only on this computer, or on GitHub too;
/// and for GitHub who publishes, where, who can read it, and the one step
/// that is missing when something is (spec 2026-12-27-save-version §3).
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/git_history/history_reader.dart';
import '../../../../../core/l10n/l10n.dart';
import '../../../../../core/services/github/gh_publisher.dart'
    show isGithubNewRepoName;
import '../../../../../core/services/github/github_destination.dart';
import '../../../../../core/services/service_logo.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../../core/widgets/dialogs/room_dialog.dart';
import '../../../../../core/widgets/service_mark.dart';
import '../../../widgets/hud/hud_theme.dart';
import '../history_style.dart';

/// Who can read a repository. Public is the word that must not be missed:
/// amber, with the globe; unknown is said, never guessed as private.
class VisibilityBadge extends StatelessWidget {
  const VisibilityBadge(this.isPrivate, {super.key});
  final bool? isPrivate;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final (icon, word, color) = switch (isPrivate) {
      true => (AppIcons.lock, l10n.saveVPrivate, HudTheme.ok),
      false => (AppIcons.globe, l10n.saveVPublic, HudTheme.amber),
      null => (AppIcons.info, l10n.saveVVisibilityUnknown, HudTheme.amber),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 5),
          Text(
            word,
            style: const TextStyle(
              color: kText,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

/// A label and what it says: «Ramo · main».
class FactRow extends StatelessWidget {
  const FactRow(this.label, this.child, {super.key});
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 92,
          child: Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Text(
              label,
              style: TextStyle(color: kTextDim, fontSize: 12.5),
            ),
          ),
        ),
        Expanded(
          child: DefaultTextStyle.merge(
            style: const TextStyle(color: kText, fontSize: 13.5, height: 1.35),
            child: child,
          ),
        ),
      ],
    ),
  );
}

class DestinationCard extends StatelessWidget {
  const DestinationCard({
    super.key,
    required this.github,
    required this.onGithub,
    required this.destination,
    required this.created,
    required this.checking,
    required this.aheadBehind,
    required this.name,
    required this.private,
    required this.onPrivate,
    required this.onSignIn,
    required this.onConnections,
    required this.onInstallApp,
    required this.onCreateOnGithub,
    required this.onCheckCreated,
    required this.onRecheck,
    required this.onUpdate,
    this.signInNote,
    this.enabled = true,
  });

  /// Whether «Anche su GitHub» is chosen.
  final bool github;
  final ValueChanged<bool> onGithub;

  /// Null while GitHub is being asked.
  final GithubDestination? destination;

  /// The repository the person made on github.com, once checked.
  final GithubDestination? created;
  final bool checking;
  final AheadBehind? aheadBehind;

  /// The new repository.
  final TextEditingController name;
  final bool private;
  final ValueChanged<bool> onPrivate;

  final VoidCallback onSignIn;
  final VoidCallback onConnections;
  final VoidCallback onInstallApp;
  final VoidCallback onCreateOnGithub;
  final VoidCallback onCheckCreated;
  final VoidCallback onRecheck;
  final VoidCallback onUpdate;
  final String? signInNote;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _choice(
          key: const ValueKey('hist.save.where.local'),
          chosen: !github,
          onTap: () => onGithub(false),
          mark: const Icon(AppIcons.machine, size: 20, color: kText),
          title: l10n.saveVWhereLocal,
          line: l10n.saveVWhereLocalHint,
        ),
        const SizedBox(height: 8),
        _choice(
          key: const ValueKey('hist.save.where.github'),
          chosen: github,
          onTap: () => onGithub(true),
          mark: const ServiceMark(logos: [ServiceLogo.github], size: 20),
          title: l10n.saveVWhereGithub,
          line: _short(l10n),
          // Open, the card says it beside the repository.
          badge:
              !github &&
                  destination?.repo != null &&
                  destination?.isPrivate != null
              ? VisibilityBadge(destination!.isPrivate)
              : null,
          below: github ? _details(context) : null,
        ),
      ],
    );
  }

  Widget _choice({
    required Key key,
    required bool chosen,
    required VoidCallback onTap,
    required Widget mark,
    required String title,
    required String line,
    Widget? badge,
    Widget? below,
  }) => Material(
    color: chosen
        ? HudTheme.violet.withValues(alpha: 0.16)
        : Colors.white.withValues(alpha: 0.035),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: BorderSide(
        color: chosen ? HudTheme.violetSoft : kLine,
        width: chosen ? 1.4 : 1,
      ),
    ),
    clipBehavior: Clip.antiAlias,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          inMutuallyExclusiveGroup: true,
          selected: chosen,
          child: InkWell(
            key: key,
            onTap: enabled ? onTap : null,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Row(
                children: [
                  mark,
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            color: kText,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          line,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.72),
                            fontSize: 12.5,
                            height: 1.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (badge != null) ...[const SizedBox(width: 8), badge],
                  const SizedBox(width: 10),
                  Icon(
                    chosen ? AppIcons.radioOn : AppIcons.radioOff,
                    size: 18,
                    color: chosen ? HudTheme.violetSoft : kTextDim,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (below != null) ...[
          Divider(height: 1, color: kLine),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
            child: below,
          ),
        ],
      ],
    ),
  );

  /// The state in one line, readable before choosing.
  String _short(AppLocalizations l10n) {
    final d = destination;
    if (d == null) return l10n.ghReading;
    return switch (d.state) {
      DestinationState.ready ||
      DestinationState.readOnly ||
      DestinationState.archived ||
      DestinationState.appNotAllowed ||
      DestinationState.notFound => d.repo ?? l10n.saveVWhereGithubHint,
      DestinationState.noRepository => l10n.saveVShortNoRepo,
      DestinationState.signedOut ||
      DestinationState.ghMissing => d.repo ?? l10n.saveVShortSignIn,
      DestinationState.elsewhere => l10n.saveVShortElsewhere(d.host ?? '…'),
      DestinationState.unreachable => l10n.ghUnreadable,
      DestinationState.notARepository => l10n.saveVShortNotRepo,
    };
  }

  Widget _details(BuildContext context) {
    final l10n = context.l10n;
    final d = destination;
    if (d == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            const SizedBox(
              width: 15,
              height: 15,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 10),
            Text(
              l10n.ghReading,
              style: TextStyle(color: kTextDim, fontSize: 13),
            ),
          ],
        ),
      );
    }
    return Column(
      key: ValueKey('hist.save.github.${d.state.name}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (d.login != null)
          FactRow(
            l10n.ghcRowAccount,
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: d.login,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  TextSpan(
                    text: d.viaApp
                        ? '  ${l10n.saveVViaApp}'
                        : '  ${l10n.saveVViaGh}',
                    style: TextStyle(color: kTextDim, fontSize: 12.5),
                  ),
                ],
              ),
            ),
          ),
        ..._state(context, d),
      ],
    );
  }

  List<Widget> _state(BuildContext context, GithubDestination d) {
    final l10n = context.l10n;
    final overSsh = [if (d.canPush) _text(l10n.saveVOverSsh)];
    return switch (d.state) {
      DestinationState.ready => _ready(l10n, d),
      DestinationState.noRepository => _newRepo(l10n, d),
      DestinationState.signedOut => [
        _text(l10n.saveVSignInWhy),
        if (signInNote != null) _warn(signInNote!),
        ...overSsh,
        _buttons([
          _main('hist.save.signIn', l10n.ghcSignInGithub, onSignIn),
          _quiet('hist.save.connections', l10n.ghcOtherWay, onConnections),
        ]),
      ],
      DestinationState.ghMissing => [
        _text(l10n.saveVGhMissing),
        ...overSsh,
        _buttons([
          _main(
            'hist.save.connections',
            l10n.saveVOpenConnections,
            onConnections,
          ),
          _recheck(l10n),
        ]),
      ],
      DestinationState.appNotAllowed => [
        _repo(l10n, d),
        _warn(l10n.saveVAppNotAllowed(d.repo ?? '')),
        ...overSsh,
        _buttons([
          _main('hist.save.installApp', l10n.saveVGiveAccess, onInstallApp),
          _recheck(l10n),
        ]),
      ],
      DestinationState.notFound => [
        _repo(l10n, d),
        _warn(l10n.saveVNotFound(d.repo ?? '', d.login ?? '')),
        ...overSsh,
        _buttons([
          _quiet('hist.save.connections', l10n.ghcSwitchAccount, onConnections),
          _recheck(l10n),
        ]),
      ],
      DestinationState.readOnly => [
        _repo(l10n, d),
        _warn(l10n.saveVReadOnly(d.login ?? '')),
        ...overSsh,
        _buttons([
          _quiet('hist.save.connections', l10n.ghcSwitchAccount, onConnections),
          _recheck(l10n),
        ]),
      ],
      DestinationState.archived => [
        _repo(l10n, d),
        _warn(l10n.saveVArchived),
        _buttons([_recheck(l10n)]),
      ],
      DestinationState.elsewhere => [
        _warn(
          d.canPush
              ? l10n.saveVElsewhereSsh(d.host ?? '…')
              : l10n.saveVElsewhere(d.host ?? '…'),
        ),
      ],
      DestinationState.unreachable => [
        _warn(l10n.saveVUnreachable),
        ...overSsh,
        _buttons([_recheck(l10n)]),
      ],
      DestinationState.notARepository => [_warn(l10n.saveVNotRepo)],
    };
  }

  Widget _repo(AppLocalizations l10n, GithubDestination d) => FactRow(
    l10n.ghRepository,
    Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          d.repo ?? '…',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        VisibilityBadge(d.isPrivate),
      ],
    ),
  );

  List<Widget> _ready(AppLocalizations l10n, GithubDestination d) {
    final ab = aheadBehind;
    final pr = d.pr;
    return [
      _repo(l10n, d),
      if (d.isPrivate == false) _warn(l10n.saveVPublicWhy),
      FactRow(
        l10n.saveVBranch,
        Text(
          d.branch == null
              ? l10n.saveVNoBranch
              : ab == null
              ? l10n.saveVBranchNew(d.branch!)
              : d.branch!,
        ),
      ),
      if (pr != null)
        FactRow(
          l10n.saveVPr,
          Text(l10n.saveVPrUpdates('${pr.number}', pr.title)),
        )
      else if (d.canOpenPr)
        FactRow(l10n.saveVPr, Text(l10n.saveVPrLater(d.defaultBranch!))),
      if (ab != null && ab.ahead > 0)
        FactRow(l10n.saveVWaiting, Text(l10n.saveVAlready(ab.ahead))),
      if (ab != null && ab.behind > 0) ...[
        _warn(l10n.saveVBehind(ab.behind)),
        _buttons([
          _main('hist.save.update', l10n.historyPullFromGithub, onUpdate),
        ]),
      ],
    ];
  }

  List<Widget> _newRepo(AppLocalizations l10n, GithubDestination d) {
    final made = created;
    final done = made?.state == DestinationState.ready;
    final bad = !isGithubNewRepoName(name.text.trim());
    return [
      _text(l10n.saveVNewRepoWhy),
      const SizedBox(height: 6),
      TextField(
        key: const ValueKey('hist.save.repoName'),
        controller: name,
        enabled: enabled && !done,
        style: const TextStyle(color: kText, fontSize: 14),
        inputFormatters: [
          // A space is what everyone types and GitHub refuses.
          TextInputFormatter.withFunction(
            (_, now) => now.copyWith(text: now.text.replaceAll(' ', '-')),
          ),
        ],
        decoration: InputDecoration(
          isDense: true,
          labelText: l10n.saveVRepoName,
          prefixText: d.login == null ? null : '${d.login}/',
          prefixStyle: TextStyle(color: kTextDim, fontSize: 14),
          errorText: bad ? l10n.saveVRepoNameBad : null,
          errorMaxLines: 2,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
      if (!done) ...[
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            roomChoiceChip(
              key: const ValueKey('hist.save.repoPrivate'),
              label: l10n.saveVMakePrivate,
              avatar: const Icon(AppIcons.lock, size: 14),
              selected: private,
              onSelected: enabled ? (_) => onPrivate(true) : null,
            ),
            roomChoiceChip(
              key: const ValueKey('hist.save.repoPublic'),
              label: l10n.saveVMakePublic,
              avatar: const Icon(AppIcons.globe, size: 14),
              selected: !private,
              onSelected: enabled ? (_) => onPrivate(false) : null,
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (private)
          _text(l10n.saveVPrivateWhy)
        else
          _warn(l10n.saveVPublicWhy),
      ],
      if (!d.canCreate) ..._byHand(l10n, d, made, bad),
    ];
  }

  /// The app may not create repositories: the person makes it on
  /// github.com, already filled in, and comes back.
  List<Widget> _byHand(
    AppLocalizations l10n,
    GithubDestination d,
    GithubDestination? made,
    bool bad,
  ) {
    if (made?.state == DestinationState.ready) {
      return [
        const SizedBox(height: 8),
        Row(
          key: const ValueKey('hist.save.repoFound'),
          children: [
            const Icon(AppIcons.checkCircle, size: 16, color: HudTheme.ok),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                l10n.saveVRepoFound(made!.repo ?? ''),
                style: const TextStyle(color: kText, fontSize: 13),
              ),
            ),
            VisibilityBadge(made.isPrivate),
          ],
        ),
        if (made.isPrivate == false) _warn(l10n.saveVPublicWhy),
      ];
    }
    Widget step(int n, String text, Widget button) => Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: HudTheme.violet.withValues(alpha: 0.5),
            ),
            child: Text(
              '$n',
              style: const TextStyle(
                color: kText,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  text,
                  style: const TextStyle(
                    color: kText,
                    fontSize: 13,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 6),
                button,
              ],
            ),
          ),
        ],
      ),
    );
    return [
      step(
        1,
        l10n.saveVStepCreate,
        _outlined(
          'hist.save.createOnGithub',
          l10n.saveVOpenNewRepo,
          bad ? null : onCreateOnGithub,
          AppIcons.externalLink,
        ),
      ),
      step(
        2,
        l10n.saveVStepAccess,
        _outlined(
          'hist.save.installApp',
          l10n.saveVGiveAccess,
          onInstallApp,
          AppIcons.externalLink,
        ),
      ),
      step(
        3,
        l10n.saveVStepBack,
        _outlined(
          'hist.save.checkCreated',
          checking ? l10n.ghReading : l10n.ghRecheck,
          checking || bad ? null : onCheckCreated,
          AppIcons.refresh,
        ),
      ),
      if (made != null)
        _warn(switch (made.state) {
          DestinationState.unreachable => l10n.saveVUnreachable,
          DestinationState.readOnly => l10n.saveVReadOnly(d.login ?? ''),
          DestinationState.archived => l10n.saveVArchived,
          _ => l10n.saveVNotThereYet(made.repo ?? ''),
        }),
    ];
  }

  Widget _text(String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Text(
      text,
      style: TextStyle(
        color: Colors.white.withValues(alpha: 0.78),
        fontSize: 13,
        height: 1.4,
      ),
    ),
  );

  Widget _warn(String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 2),
          child: Icon(AppIcons.warning, size: 14, color: HudTheme.amber),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(color: kText, fontSize: 13, height: 1.4),
          ),
        ),
      ],
    ),
  );

  Widget _buttons(List<Widget> children) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Wrap(spacing: 6, runSpacing: 6, children: children),
  );

  Widget _main(String key, String label, VoidCallback onPressed) =>
      OutlinedButton(
        key: ValueKey(key),
        style: OutlinedButton.styleFrom(
          foregroundColor: Colors.white,
          backgroundColor: HudTheme.violet.withValues(alpha: 0.35),
          side: const BorderSide(color: HudTheme.violetSoft),
        ),
        onPressed: enabled ? onPressed : null,
        child: Text(label),
      );

  Widget _outlined(
    String key,
    String label,
    VoidCallback? onPressed,
    IconData icon,
  ) => OutlinedButton.icon(
    key: ValueKey(key),
    style: OutlinedButton.styleFrom(
      foregroundColor: Colors.white,
      side: BorderSide(color: HudTheme.violetSoft.withValues(alpha: 0.7)),
    ),
    onPressed: enabled ? onPressed : null,
    icon: Icon(icon, size: 14),
    label: Text(label),
  );

  Widget _quiet(String key, String label, VoidCallback onPressed) => TextButton(
    key: ValueKey(key),
    style: TextButton.styleFrom(foregroundColor: Colors.white),
    onPressed: enabled ? onPressed : null,
    child: Text(label),
  );

  Widget _recheck(AppLocalizations l10n) =>
      _quiet('hist.save.recheck', l10n.ghRecheck, onRecheck);
}
