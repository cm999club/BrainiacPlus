import 'package:material_ui/material_ui.dart';

import '../../../../core/git_hosts/git_host.dart' show RepoVisibility;
import '../../../../core/l10n/l10n.dart';
import '../../../../core/services/service_logo.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../connections/git/git_words.dart';
import '../../../connections/google/results/google_box_parts.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../models/publish_ask.dart';

/// The logo of the service a publish goes to.
ServiceLogo publishLogo(PublishAsk ask) =>
    ask.place.isGithub ? ServiceLogo.github : gitKindLogo(ask.place.kind!);

/// What leaves, in a card that waits for a yes: the repository, who will
/// read it, the branch and how many versions, then what to look at twice,
/// and last the command that runs.
class PublishAskView extends StatelessWidget {
  const PublishAskView(this.ask, {super.key});

  final PublishAsk ask;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final edge = ask.opensToAll ? HudTheme.danger : HudTheme.amber;
    return Container(
      key: const ValueKey('approval.publish'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SelectableText(
                ask.repo,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (ask.first)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: HudTheme.violetSoft.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    t.publishAskNew,
                    style: const TextStyle(
                      color: HudTheme.violetSoft,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 16,
            runSpacing: 6,
            children: [
              if (ask.visibility case final readers?)
                BoxFact(
                  switch (readers) {
                    RepoVisibility.public => AppIcons.globe,
                    RepoVisibility.internal => AppIcons.people,
                    RepoVisibility.private => AppIcons.lock,
                  },
                  switch (readers) {
                    RepoVisibility.public => t.abxPublic,
                    RepoVisibility.internal => t.abxInternal(ask.place.name),
                    RepoVisibility.private => t.abxPrivate,
                  },
                  color: readers == RepoVisibility.public ? edge : null,
                  maxLines: 2,
                ),
              BoxFact(AppIcons.gitBranch, ask.branch),
              BoxFact(AppIcons.upload, t.abxCommits(ask.commits)),
            ],
          ),
          for (final note in ask.notes) ...[
            const SizedBox(height: 8),
            BoxFact(AppIcons.warning, note, color: HudTheme.amber, maxLines: 8),
          ],
          const SizedBox(height: 12),
          SelectableText(
            ask.command,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.55),
              fontFamily: 'monospace',
              fontSize: 11.5,
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }
}
