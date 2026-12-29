/// The small pieces of «Dove va» and of the question before publishing: who
/// can read, a labelled fact, the words of a service.
library;

import 'package:material_ui/material_ui.dart';

import '../../../../../core/git_hosts/git_host.dart';
import '../../../../../core/git_hosts/publish_destination.dart';
import '../../../../../core/l10n/l10n.dart';
import '../../../../../core/services/service_logo.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../../core/widgets/service_mark.dart';
import '../../../../connections/git/git_words.dart';
import '../../../widgets/hud/hud_theme.dart';
import '../history_style.dart';

/// The logo of the service a project goes to.
class PlaceMark extends StatelessWidget {
  const PlaceMark(this.place, {super.key, this.size = 20});
  final PublishPlace place;
  final double size;

  @override
  Widget build(BuildContext context) => ServiceMark(
    logos: [place.isGithub ? ServiceLogo.github : gitKindLogo(place.kind!)],
    size: size,
  );
}

/// What the service calls a request to join a branch.
String requestWord(AppLocalizations l10n, PublishPlace place) =>
    place.kind == GitHostKind.gitlab
    ? l10n.saveVMergeRequest
    : l10n.saveVPullRequest;

/// [requestWord] as the label of a row.
String requestLabel(AppLocalizations l10n, PublishPlace place) {
  final word = requestWord(l10n, place);
  return '${word[0].toUpperCase()}${word.substring(1)}';
}

/// Who can read a repository. Public is the word that must not be missed:
/// amber, with the globe; unknown is said, never guessed as private.
class VisibilityBadge extends StatelessWidget {
  const VisibilityBadge(this.visibility, {super.key});
  final RepoVisibility? visibility;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final (icon, word, color) = switch (visibility) {
      RepoVisibility.private => (AppIcons.lock, l10n.saveVPrivate, HudTheme.ok),
      RepoVisibility.internal => (
        AppIcons.people,
        l10n.gitcInternal,
        HudTheme.amber,
      ),
      RepoVisibility.public => (
        AppIcons.globe,
        l10n.saveVPublic,
        HudTheme.amber,
      ),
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
  const FactRow(this.label, this.child, {this.centred = false, super.key});
  final String label;
  final Widget child;

  /// For a child taller than a line of text: a menu.
  final bool centred;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: centred
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 104,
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

Widget destinationText(String text) => Padding(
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

Widget destinationWarning(String text) => Padding(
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

/// What [visibility] means for who publishes; public and internal are said
/// as a warning.
Widget visibilityNote(
  AppLocalizations l10n,
  PublishPlace place,
  RepoVisibility visibility,
) => switch (visibility) {
  RepoVisibility.private => destinationText(l10n.saveVPrivateWhy),
  RepoVisibility.internal => destinationWarning(
    l10n.saveVInternalWhy(place.name),
  ),
  RepoVisibility.public => destinationWarning(l10n.saveVPublicWhy),
};

/// The buttons of a state: the one to press first, a second one, a quiet one.
class DestinationButtons {
  const DestinationButtons({required this.enabled});
  final bool enabled;

  Widget row(List<Widget> children) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Wrap(spacing: 6, runSpacing: 6, children: children),
  );

  Widget main(String key, String label, VoidCallback onPressed) =>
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

  Widget outlined(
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

  Widget quiet(String key, String label, VoidCallback onPressed) => TextButton(
    key: ValueKey(key),
    style: TextButton.styleFrom(foregroundColor: Colors.white),
    onPressed: enabled ? onPressed : null,
    child: Text(label),
  );
}

/// The look of a field in the card. The one written in has a violet edge:
/// the app's coral would read as a mistake.
InputDecoration destinationField({
  required String label,
  String? hint,
  String? prefix,
  String? error,
}) => InputDecoration(
  isDense: true,
  labelText: label,
  hintText: hint,
  prefixText: prefix,
  prefixStyle: TextStyle(color: kTextDim, fontSize: 14),
  errorText: error,
  errorMaxLines: 2,
  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
  focusedBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: const BorderSide(color: HudTheme.violetSoft, width: 1.6),
  ),
  floatingLabelStyle: WidgetStateTextStyle.resolveWith(
    (s) => TextStyle(
      color: s.contains(WidgetState.error) ? HudTheme.danger : kText,
    ),
  ),
);
