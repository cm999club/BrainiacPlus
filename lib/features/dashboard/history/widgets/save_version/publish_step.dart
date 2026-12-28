/// The second and third step of «Anche su GitHub»: what is about to leave,
/// with a yes that is asked every time, and how it went (spec
/// 2026-12-27-save-version §4).
library;

import 'package:material_ui/material_ui.dart';

import '../../../../../core/l10n/l10n.dart';
import '../../../../../core/services/github/gh_publisher.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../widgets/hud/hud_theme.dart';
import '../history_style.dart';
import 'destination_card.dart';

/// Everything a publish needs, fixed before the person says yes: what they
/// read is what happens.
class PublishPlan {
  const PublishPlan({
    required this.facts,
    required this.repo,
    required this.isPrivate,
    required this.isNew,
    this.login,
    this.prBase,
    this.prNumber,
  });

  final OutgoingFacts facts;

  /// `owner/name`, or the server when it is not GitHub.
  final String repo;
  final bool? isPrivate;

  /// The repository is made, or connected, by this publish.
  final bool isNew;
  final String? login;

  /// The branch a pull request can go to; null when there is none to open.
  final String? prBase;

  /// The pull request this publish updates.
  final int? prNumber;
}

const int _kShown = 6;

class PublishStep extends StatelessWidget {
  const PublishStep({
    super.key,
    required this.plan,
    required this.openPr,
    required this.onOpenPr,
  });
  final PublishPlan plan;
  final bool openPr;
  final ValueChanged<bool>? onOpenPr;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final f = plan.facts;
    final notes = outgoingNotes(f);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FactRow(
          l10n.saveVWhere,
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                plan.repo,
                key: const ValueKey('hist.publish.repo'),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              VisibilityBadge(plan.isPrivate),
              if (plan.isNew)
                Text(
                  l10n.saveVNewRepoTag,
                  style: TextStyle(color: kTextDim, fontSize: 12.5),
                ),
            ],
          ),
        ),
        FactRow(
          l10n.saveVWhoReads,
          Text(switch (plan.isPrivate) {
            true => l10n.saveVReadersPrivate,
            false => l10n.saveVReadersPublic,
            null => l10n.saveVReadersUnknown,
          }),
        ),
        FactRow(l10n.saveVBranch, Text(f.branch)),
        if (plan.login != null) FactRow(l10n.ghcRowAccount, Text(plan.login!)),
        if (plan.prNumber != null)
          FactRow(l10n.saveVPr, Text(l10n.saveVPrUpdated('${plan.prNumber}'))),
        FactRow(
          l10n.saveVLeaves,
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.saveVVersions(f.commits.length),
                key: const ValueKey('hist.publish.count'),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              for (final c in f.commits.take(_kShown))
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 6, right: 8),
                        child: Container(
                          width: 6,
                          height: 6,
                          decoration: const BoxDecoration(
                            color: HudTheme.violetSoft,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          c.subject.isEmpty ? c.sha : c.subject,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              if (f.commits.length > _kShown)
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Text(
                    l10n.historyAndMore('${f.commits.length - _kShown}'),
                    style: TextStyle(color: kTextDim),
                  ),
                ),
            ],
          ),
        ),
        for (final n in notes)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 2),
                  child: Icon(
                    AppIcons.warning,
                    size: 14,
                    color: HudTheme.amber,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    n,
                    style: const TextStyle(
                      color: kText,
                      fontSize: 13,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (plan.prBase != null)
          CheckboxListTile(
            key: const ValueKey('hist.publish.pr'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            dense: true,
            value: openPr,
            onChanged: onOpenPr == null ? null : (v) => onOpenPr!(v == true),
            title: Text(
              l10n.saveVOpenPr(plan.prBase!),
              style: const TextStyle(color: kText, fontSize: 13.5),
            ),
            subtitle: Text(
              l10n.saveVOpenPrHint(plan.prBase!),
              style: TextStyle(color: kTextDim, fontSize: 12.5),
            ),
          ),
      ],
    );
  }
}

/// How the publish went.
class PublishResult {
  const PublishResult.ok({required this.url, this.prUrl, this.note})
    : ok = true;

  /// The version is saved; why it did not leave.
  const PublishResult.failed(this.note) : ok = false, url = null, prUrl = null;

  final bool ok;
  final Uri? url;
  final Uri? prUrl;
  final String? note;
}

class ResultStep extends StatelessWidget {
  const ResultStep({
    super.key,
    required this.result,
    required this.onOpen,
    this.repo,
  });
  final PublishResult result;
  final String? repo;
  final ValueChanged<Uri> onOpen;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final r = result;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 20, 12, 12),
      child: Column(
        children: [
          Icon(
            r.ok ? AppIcons.checkCircle : AppIcons.warning,
            size: 40,
            color: r.ok ? HudTheme.ok : HudTheme.amber,
          ),
          const SizedBox(height: 14),
          Text(
            r.ok
                ? repo == null
                      ? l10n.historySavedAndPublished
                      : l10n.saveVPublishedOn(repo!)
                : l10n.saveVSavedNotSent,
            key: ValueKey(r.ok ? 'hist.publish.ok' : 'hist.publish.failed'),
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: kText,
              fontSize: 16,
              fontWeight: FontWeight.w700,
              height: 1.35,
            ),
          ),
          if (r.note != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: SelectableText(
                r.note!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.82),
                  fontSize: 13.5,
                  height: 1.45,
                ),
              ),
            ),
          if (r.url != null) ...[
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('hist.publish.open'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: HudTheme.violetSoft),
                  ),
                  onPressed: () => onOpen(r.url!),
                  icon: const Icon(AppIcons.externalLink, size: 14),
                  label: Text(l10n.ghOpenOnGithub),
                ),
                if (r.prUrl != null)
                  OutlinedButton.icon(
                    key: const ValueKey('hist.publish.openPr'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: HudTheme.violetSoft),
                    ),
                    onPressed: () => onOpen(r.prUrl!),
                    icon: const Icon(AppIcons.gitBranch, size: 14),
                    label: Text(l10n.saveVSeePr),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
