/// «Dove va» of «Salva versione»: only on this computer, or on a service
/// too. A project that is already somewhere has one service, its own; one
/// that is nowhere yet can go on GitHub, on GitLab or on any connected
/// server.
library;

import 'package:material_ui/material_ui.dart';

import '../../../../../core/git_history/history_reader.dart';
import '../../../../../core/git_hosts/publish_destination.dart';
import '../../../../../core/l10n/l10n.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../widgets/hud/hud_theme.dart';
import '../history_style.dart';
import 'destination_details.dart';
import 'destination_parts.dart';
import 'new_repository.dart';

class DestinationCard extends StatelessWidget {
  const DestinationCard({
    super.key,
    required this.places,
    required this.chosen,
    required this.onChosen,
    required this.destinationOf,
    required this.loginOf,
    required this.draft,
    required this.created,
    required this.checking,
    required this.aheadBehind,
    required this.actions,
    this.signInNote,
    this.enabled = true,
  });

  /// Where the project can go; empty while its address is being read.
  final List<PublishPlace> places;

  /// Null for «Solo su questo computer».
  final PublishPlace? chosen;
  final ValueChanged<PublishPlace?> onChosen;

  /// What a service says; null while it is being asked, or when nobody has
  /// chosen it yet.
  final PublishDestination? Function(PublishPlace place) destinationOf;

  /// The account on a server, known here without asking it.
  final String? Function(PublishPlace place) loginOf;

  final NewRepositoryDraft draft;
  final PublishDestination? created;
  final bool checking;
  final AheadBehind? aheadBehind;
  final DestinationActions actions;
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
          chosen: chosen == null,
          onTap: () => onChosen(null),
          mark: const Icon(AppIcons.machine, size: 20, color: kText),
          title: l10n.saveVWhereLocal,
          line: l10n.saveVWhereLocalHint,
        ),
        for (final place in places) ...[
          const SizedBox(height: 8),
          _online(l10n, place),
        ],
      ],
    );
  }

  Widget _online(AppLocalizations l10n, PublishPlace place) {
    final on = chosen == place;
    final d = destinationOf(place);
    return _choice(
      key: ValueKey('hist.save.where.${placeKey(place)}'),
      chosen: on,
      onTap: () => onChosen(place),
      mark: PlaceMark(place),
      title: place == PublishPlace.unknown
          ? l10n.saveVWhereOnline
          : l10n.saveVWhereOn(place.name),
      line: _short(l10n, place, d),
      // Open, the card says it beside the repository.
      badge: !on && d?.repo != null && d?.visibility != null
          ? VisibilityBadge(d!.visibility)
          : null,
      below: on
          ? DestinationDetails(
              place: place,
              destination: d,
              draft: draft,
              created: created,
              checking: checking,
              aheadBehind: aheadBehind,
              actions: actions,
              signInNote: signInNote,
              enabled: enabled,
            )
          : null,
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
  String _short(
    AppLocalizations l10n,
    PublishPlace place,
    PublishDestination? d,
  ) {
    if (d == null) {
      // A server is asked only once it is chosen: the account is known here.
      final login = loginOf(place);
      return chosen == place || place.isGithub
          ? l10n.saveVReading(place.name)
          : login == null
          ? l10n.saveVShortAccess(place.name)
          : l10n.saveVShortNew(login);
    }
    return switch (d.state) {
      DestinationState.ready ||
      DestinationState.readOnly ||
      DestinationState.archived ||
      DestinationState.appNotAllowed ||
      DestinationState.notFound => d.repo ?? l10n.saveVWhereOnHint,
      DestinationState.noRepository =>
        d.login == null
            ? l10n.saveVShortNotYet(place.name)
            : l10n.saveVShortNew(d.login!),
      DestinationState.signedOut ||
      DestinationState.ghMissing => d.repo ?? l10n.saveVShortAccess(place.name),
      DestinationState.tokenOver => l10n.saveVShortTokenOver,
      DestinationState.elsewhere => l10n.saveVShortUnknown,
      DestinationState.notEncrypted => l10n.saveVShortPlain,
      DestinationState.unreachable => l10n.saveVUnread(place.name),
      DestinationState.notARepository => l10n.saveVShortNotRepo,
    };
  }
}

/// How the keys of a service are called: `github`, `gitlab.com`.
String placeKey(PublishPlace place) =>
    place.isGithub ? 'github' : place.server?.label ?? 'unknown';
