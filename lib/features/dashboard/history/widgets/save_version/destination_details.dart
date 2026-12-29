/// What «Dove va» says of a service once it is chosen: who publishes, where,
/// who can read it, and the one step that is missing when something is
/// (specs 2026-12-27-save-version §3, 2026-12-29-git-connections §6).
library;

import 'package:material_ui/material_ui.dart';

import '../../../../../core/git_history/history_reader.dart';
import '../../../../../core/git_hosts/git_host.dart';
import '../../../../../core/git_hosts/git_host_api.dart';
import '../../../../../core/git_hosts/publish_destination.dart';
import '../../../../../core/l10n/l10n.dart';
import '../history_style.dart';
import 'destination_parts.dart';
import 'new_repository.dart';

/// Everything a state can offer to do. One place, so that who draws does not
/// hand a dozen callbacks down.
class DestinationActions {
  const DestinationActions({
    required this.onSignIn,
    required this.onConnections,
    required this.onConnect,
    required this.onInstallApp,
    required this.onCreateOnGithub,
    required this.onOpenServer,
    required this.onCheckCreated,
    required this.onRecheck,
    required this.onUpdate,
  });

  /// GitHub: the login of its app.
  final VoidCallback onSignIn;
  final VoidCallback onConnections;

  /// A Git server: its token, asked for over this dialog.
  final VoidCallback onConnect;
  final VoidCallback onInstallApp;
  final VoidCallback onCreateOnGithub;

  /// The server's site, where a repository is made by hand.
  final VoidCallback onOpenServer;
  final VoidCallback onCheckCreated;
  final VoidCallback onRecheck;
  final VoidCallback onUpdate;
}

class DestinationDetails extends StatelessWidget {
  const DestinationDetails({
    super.key,
    required this.place,
    required this.destination,
    required this.draft,
    required this.created,
    required this.checking,
    required this.aheadBehind,
    required this.actions,
    this.signInNote,
    this.enabled = true,
  });

  final PublishPlace place;

  /// Null while the service is being asked.
  final PublishDestination? destination;
  final NewRepositoryDraft draft;

  /// The repository the person made on github.com, once checked.
  final PublishDestination? created;
  final bool checking;
  final AheadBehind? aheadBehind;
  final DestinationActions actions;
  final String? signInNote;
  final bool enabled;

  DestinationButtons get _b => DestinationButtons(enabled: enabled);

  /// `github` or `host`: the keys of the states.
  String get _family => place.isGithub ? 'github' : 'host';

  @override
  Widget build(BuildContext context) {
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
            Expanded(
              child: Text(
                l10n.saveVReading(place.name),
                style: TextStyle(color: kTextDim, fontSize: 13),
              ),
            ),
          ],
        ),
      );
    }
    return Column(
      key: ValueKey('hist.save.$_family.${d.state.name}'),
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
                  if (place.isGithub)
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
        ..._state(l10n, d),
      ],
    );
  }

  List<Widget> _state(AppLocalizations l10n, PublishDestination d) {
    final overSsh = [if (d.canPush) destinationText(l10n.saveVOverSsh)];
    final recheck = _b.quiet(
      'hist.save.recheck',
      l10n.ghRecheck,
      actions.onRecheck,
    );
    final otherAccount = place.isGithub
        ? _b.quiet(
            'hist.save.connections',
            l10n.ghcSwitchAccount,
            actions.onConnections,
          )
        : _b.quiet(
            'hist.save.connect',
            l10n.gitcChangeToken,
            actions.onConnect,
          );
    final connect = _b.main(
      'hist.save.connect',
      l10n.saveVConnect(place.name),
      actions.onConnect,
    );
    return switch (d.state) {
      DestinationState.ready => _ready(l10n, d),
      DestinationState.noRepository => [
        NewRepositoryForm(
          destination: d,
          draft: draft,
          created: created,
          checking: checking,
          actions: actions,
          enabled: enabled,
        ),
      ],
      DestinationState.signedOut when !place.isGithub => [
        if (d.repo != null) _repo(l10n, d),
        destinationText(l10n.saveVConnectWhy(place.name)),
        ...overSsh,
        _b.row([connect]),
      ],
      DestinationState.signedOut => [
        destinationText(l10n.saveVSignInWhy),
        if (signInNote != null) destinationWarning(signInNote!),
        ...overSsh,
        _b.row([
          _b.main('hist.save.signIn', l10n.ghcSignInGithub, actions.onSignIn),
          _b.quiet(
            'hist.save.connections',
            l10n.ghcOtherWay,
            actions.onConnections,
          ),
        ]),
      ],
      DestinationState.tokenOver => [
        if (d.repo != null) _repo(l10n, d),
        destinationWarning(l10n.saveVTokenOver(place.name)),
        ...overSsh,
        _b.row([
          _b.main('hist.save.connect', l10n.gitcChangeToken, actions.onConnect),
          recheck,
        ]),
      ],
      DestinationState.ghMissing => [
        destinationText(l10n.saveVGhMissing),
        ...overSsh,
        _b.row([
          _b.main(
            'hist.save.connections',
            l10n.saveVOpenConnections,
            actions.onConnections,
          ),
          recheck,
        ]),
      ],
      DestinationState.appNotAllowed => [
        _repo(l10n, d),
        destinationWarning(l10n.saveVAppNotAllowed(d.repo ?? '')),
        ...overSsh,
        _b.row([
          _b.main(
            'hist.save.installApp',
            l10n.saveVGiveAccess,
            actions.onInstallApp,
          ),
          recheck,
        ]),
      ],
      DestinationState.notFound => [
        _repo(l10n, d),
        destinationWarning(
          l10n.saveVNoSuchRepo(place.name, d.repo ?? '', d.login ?? ''),
        ),
        ...overSsh,
        _b.row([otherAccount, recheck]),
      ],
      DestinationState.readOnly => [
        _repo(l10n, d),
        destinationWarning(l10n.saveVReadOnly(d.login ?? '')),
        ...overSsh,
        _b.row([otherAccount, recheck]),
      ],
      DestinationState.archived => [
        _repo(l10n, d),
        destinationWarning(l10n.saveVReadOnlyThere(place.name)),
        _b.row([recheck]),
      ],
      DestinationState.elsewhere => [
        if (d.host == null)
          destinationWarning(l10n.saveVNoServer)
        else ...[
          destinationWarning(
            d.canPush
                ? l10n.saveVElsewhereSsh(d.host!)
                : l10n.saveVNotConnected(d.host!),
          ),
          if (!place.isGithub) _b.row([connect]),
        ],
      ],
      DestinationState.notEncrypted => [
        destinationWarning(l10n.saveVPlainHttp(d.host ?? '…')),
      ],
      DestinationState.unreachable => [
        destinationWarning(l10n.saveVSilent(place.name)),
        ...overSsh,
        _b.row([recheck]),
      ],
      DestinationState.notARepository => [
        destinationWarning(l10n.saveVNotRepo),
      ],
    };
  }

  Widget _repo(AppLocalizations l10n, PublishDestination d) => FactRow(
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
        VisibilityBadge(d.visibility),
      ],
    ),
  );

  List<Widget> _ready(AppLocalizations l10n, PublishDestination d) {
    final ab = aheadBehind;
    final request = d.request;
    final label = requestLabel(l10n, place);
    return [
      _repo(l10n, d),
      if (d.visibility case final v? when v != RepoVisibility.private)
        visibilityNote(l10n, place, v),
      FactRow(
        l10n.saveVBranch,
        Text(
          d.branch == null
              ? l10n.saveVNoBranch
              : ab == null
              ? l10n.saveVBranchNewOn(d.branch!, place.name)
              : d.branch!,
        ),
      ),
      if (request != null)
        FactRow(
          label,
          Text(l10n.saveVPrUpdates('${request.number}', request.title)),
        )
      else if (d.canOpenRequest)
        FactRow(label, Text(l10n.saveVPrLater(d.defaultBranch!))),
      if (ab != null && ab.ahead > 0)
        FactRow(l10n.saveVWaiting, Text(l10n.saveVAlready(ab.ahead))),
      if (ab != null && ab.behind > 0) ...[
        destinationWarning(l10n.saveVMissing(ab.behind, place.name)),
        _b.row([
          _b.main(
            'hist.save.update',
            l10n.historyPullFrom(place.name),
            actions.onUpdate,
          ),
        ]),
      ],
    ];
  }
}

/// The owner a new repository goes under when nobody has chosen.
GitHostOwner? firstOwner(PublishDestination? d) =>
    d?.owners.where((o) => o.isPerson).firstOrNull ?? d?.owners.firstOrNull;
