/// The repository a project does not have yet: its name, who can read it
/// and, on the Git servers, in which space it goes. Where the app may not
/// create it, the person makes it on the service's site and comes back.
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/git_hosts/git_host.dart';
import '../../../../../core/git_hosts/git_host_api.dart';
import '../../../../../core/git_hosts/publish_destination.dart';
import '../../../../../core/l10n/l10n.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../../core/widgets/dialogs/room_dialog.dart';
import '../../../../connections/git/git_words.dart';
import '../../../widgets/hud/hud_theme.dart';
import '../history_style.dart';
import 'destination_details.dart';
import 'destination_parts.dart';

/// What the person has chosen for it so far.
class NewRepositoryDraft {
  const NewRepositoryDraft({
    required this.name,
    required this.address,
    required this.visibility,
    required this.onVisibility,
    required this.owner,
    required this.onOwner,
  });

  final TextEditingController name;

  /// The address of one made by hand on the server's site.
  final TextEditingController address;
  final RepoVisibility visibility;
  final ValueChanged<RepoVisibility> onVisibility;

  /// Null until someone chooses: the person's own space.
  final GitHostOwner? owner;
  final ValueChanged<GitHostOwner> onOwner;

  /// [visibility] on [place], which may not offer it.
  RepoVisibility on(PublishPlace place) =>
      visibilitiesOf(place).contains(visibility)
      ? visibility
      : RepoVisibility.private;
}

class NewRepositoryForm extends StatelessWidget {
  const NewRepositoryForm({
    super.key,
    required this.destination,
    required this.draft,
    required this.created,
    required this.checking,
    required this.actions,
    required this.enabled,
  });

  final PublishDestination destination;
  final NewRepositoryDraft draft;
  final PublishDestination? created;
  final bool checking;
  final DestinationActions actions;
  final bool enabled;

  PublishPlace get _place => destination.place;
  DestinationButtons get _b => DestinationButtons(enabled: enabled);

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: !_place.isGithub && !destination.canCreate
          ? _pasted(l10n)
          : _made(l10n),
    );
  }

  // Made here.

  List<Widget> _made(AppLocalizations l10n) {
    final d = destination;
    final done = created?.state == DestinationState.ready;
    final bad = !isNewRepoName(_place, draft.name.text.trim());
    final owner = draft.owner ?? firstOwner(d);
    final under = _place.isGithub ? d.login : owner?.path;
    final visibility = draft.on(_place);
    return [
      destinationText(l10n.saveVNewOn(_place.name)),
      const SizedBox(height: 6),
      if (d.owners.length > 1) ...[
        FactRow(l10n.saveVOwner, _owners(l10n, owner!), centred: true),
        const SizedBox(height: 12),
      ],
      TextField(
        key: const ValueKey('hist.save.repoName'),
        controller: draft.name,
        enabled: enabled && !done,
        style: const TextStyle(color: kText, fontSize: 14),
        inputFormatters: [
          // A space is what everyone types and the services refuse.
          TextInputFormatter.withFunction(
            (_, now) => now.copyWith(text: now.text.replaceAll(' ', '-')),
          ),
        ],
        decoration: destinationField(
          label: l10n.saveVRepoName,
          prefix: under == null ? null : '$under/',
          error: bad ? l10n.saveVRepoNameBad : null,
        ),
      ),
      if (!done) ...[
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final v in visibilitiesOf(_place))
              roomChoiceChip(
                key: ValueKey(
                  'hist.save.repo${v.name[0].toUpperCase()}'
                  '${v.name.substring(1)}',
                ),
                label: gitVisibilityWord(l10n, v),
                avatar: Icon(switch (v) {
                  RepoVisibility.private => AppIcons.lock,
                  RepoVisibility.internal => AppIcons.people,
                  RepoVisibility.public => AppIcons.globe,
                }, size: 14),
                selected: visibility == v,
                onSelected: enabled ? (_) => draft.onVisibility(v) : null,
              ),
          ],
        ),
        const SizedBox(height: 6),
        visibilityNote(l10n, _place, visibility),
      ],
      if (!d.canCreate) ..._byHand(l10n, bad),
    ];
  }

  Widget _owners(AppLocalizations l10n, GitHostOwner owner) {
    String words(GitHostOwner o) =>
        o.isPerson ? l10n.saveVOwnerMine(o.path) : o.path;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: IgnorePointer(
        ignoring: !enabled,
        child: RoomMenuButton<GitHostOwner>(
          key: const ValueKey('hist.save.owner'),
          current: owner,
          entries: [
            for (final o in destination.owners)
              RoomMenuEntry(
                key: ValueKey('hist.save.owner.${o.path}'),
                value: o,
                label: words(o),
                checked: o == owner,
              ),
          ],
          onSelected: draft.onOwner,
          child: Container(
            padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: HudTheme.violetSoft.withValues(alpha: 0.7),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(words(owner), overflow: TextOverflow.ellipsis),
                ),
                const SizedBox(width: 6),
                const Icon(AppIcons.chevronDown, size: 14, color: kText),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The GitHub App may not create repositories: the person makes it on
  /// github.com, already filled in, and comes back.
  List<Widget> _byHand(AppLocalizations l10n, bool bad) {
    final made = created;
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
            VisibilityBadge(made.visibility),
          ],
        ),
        if (made.visibility == RepoVisibility.public)
          destinationWarning(l10n.saveVPublicWhy),
      ];
    }
    return [
      _step(
        1,
        l10n.saveVStepCreate,
        _b.outlined(
          'hist.save.createOnGithub',
          l10n.saveVOpenNewRepo,
          bad ? null : actions.onCreateOnGithub,
          AppIcons.externalLink,
        ),
      ),
      _step(
        2,
        l10n.saveVStepAccess,
        _b.outlined(
          'hist.save.installApp',
          l10n.saveVGiveAccess,
          actions.onInstallApp,
          AppIcons.externalLink,
        ),
      ),
      _step(
        3,
        l10n.saveVStepBack,
        _b.outlined(
          'hist.save.checkCreated',
          checking ? l10n.saveVReading(_place.name) : l10n.ghRecheck,
          checking || bad ? null : actions.onCheckCreated,
          AppIcons.refresh,
        ),
      ),
      if (made != null)
        destinationWarning(switch (made.state) {
          DestinationState.unreachable => l10n.saveVSilent(_place.name),
          DestinationState.readOnly => l10n.saveVReadOnly(
            destination.login ?? '',
          ),
          DestinationState.archived => l10n.saveVReadOnlyThere(_place.name),
          _ => l10n.saveVNotThereYet(made.repo ?? ''),
        }),
    ];
  }

  Widget _step(int n, String text, Widget button) => Padding(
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

  // Made on the server's site.

  List<Widget> _pasted(AppLocalizations l10n) {
    final typed = draft.address.text.trim();
    final bad = typed.isNotEmpty && pastedRepository(_place, typed) == null;
    return [
      destinationText(l10n.saveVPasteWhy(_place.name)),
      const SizedBox(height: 6),
      TextField(
        key: const ValueKey('hist.save.repoAddress'),
        controller: draft.address,
        enabled: enabled,
        style: const TextStyle(color: kText, fontSize: 14),
        decoration: destinationField(
          label: l10n.saveVPasteLabel,
          hint: '${_place.server!.base}/…',
          error: bad ? l10n.saveVPasteBad(_place.name) : null,
        ),
      ),
      const SizedBox(height: 4),
      _b.row([
        _b.outlined(
          'hist.save.openServer',
          l10n.saveVOpenOn(_place.name),
          actions.onOpenServer,
          AppIcons.externalLink,
        ),
      ]),
    ];
  }
}
