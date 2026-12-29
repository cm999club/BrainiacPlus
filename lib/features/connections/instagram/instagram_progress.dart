import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/instagram/instagram_api.dart';
import '../../../core/instagram/instagram_post.dart';
import '../../../core/instagram/instagram_publication.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_icons.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../github_app_login.dart' show githubOpenUrlProvider;
import '../google/google_parts.dart';
import '../google/google_setup.dart' show googleQuietButton;
import 'instagram_publisher.dart';
import 'instagram_words.dart';

/// The page of the person's apps on Meta.
final kInstagramMetaApps = Uri.parse('https://developers.facebook.com/apps/');

/// Where a new tester accepts the invitation, signed in to Instagram.
final kInstagramInvites = Uri.parse(
  'https://www.instagram.com/accounts/manage_access/',
);

/// A profile as everyone sees it.
Uri instagramProfile(InstagramAccount account) =>
    Uri.https('www.instagram.com', '/${account.username}/');

/// A post on its way out, step by step, and how it ended with what to do
/// next.
class InstagramProgress extends ConsumerWidget {
  const InstagramProgress({
    super.key,
    required this.job,
    required this.onPublish,
    required this.onAgain,
    required this.onBack,
    required this.onNew,
    required this.onChangeKey,
  });

  final InstagramJob job;

  /// The person wants what a trial left ready: asks for their yes.
  final VoidCallback onPublish;

  /// Goes on with the same post: after an error, or to look again whether it
  /// is out.
  final VoidCallback onAgain;

  /// Back to the post as it was.
  final VoidCallback onBack;

  /// It is out: an empty post in its place.
  final VoidCallback onNew;
  final VoidCallback onChangeKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final name = job.post.account.username;
    final steps = [
      InstagramStage.checking,
      InstagramStage.sending,
      InstagramStage.processing,
      job.trial ? InstagramStage.ready : InstagramStage.publishing,
    ];
    return Column(
      key: const ValueKey('instagram.progress'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          job.trial ? t.igTrying(name) : t.igGoing(name),
          style: googleTitleStyle,
        ),
        const SizedBox(height: 3),
        Text(
          '${job.post.video.name} · ${instagramVideoFacts(t, job.post.video)}',
          style: googleMuted(12),
        ),
        const SizedBox(height: 14),
        for (final step in steps) _step(t, step),
        const SizedBox(height: 12),
        ..._ending(context, ref),
      ],
    );
  }

  Widget _step(AppLocalizations t, InstagramStage step) {
    final over = job.result != null || job.waiting;
    final done = over || step.index < job.stage.index;
    final here = !done && step.index == job.stage.index;
    final broken = here && job.problem != null;
    final sending = here && !broken && step == InstagramStage.sending;
    final percent = (job.sent * 100).floor();
    final words = instagramStageWords(t, step);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox.square(
            dimension: 20,
            child: switch (null) {
              _ when done => const Icon(
                AppIcons.checkCircle,
                size: 20,
                color: HudTheme.ok,
              ),
              _ when broken => const Icon(
                AppIcons.xCircle,
                size: 20,
                color: HudTheme.danger,
              ),
              _ when here => const Padding(
                padding: EdgeInsets.all(2),
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: HudTheme.violetSoft,
                ),
              ),
              _ => Icon(
                AppIcons.circle,
                size: 20,
                color: Colors.white.withValues(alpha: 0.28),
              ),
            },
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        words,
                        style: TextStyle(
                          color: Colors.white.withValues(
                            alpha: done || here ? 1 : 0.55,
                          ),
                          fontSize: 13.5,
                          fontWeight: here ? FontWeight.w600 : FontWeight.w400,
                          height: 1.4,
                        ),
                      ),
                    ),
                    if (sending)
                      Text(
                        '$percent %',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                  ],
                ),
                // Minutes with nothing moving: said, so nobody closes it.
                if (here && !broken && step == InstagramStage.processing)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      t.igStageProcessingWait,
                      key: const ValueKey('instagram.wait'),
                      style: googleMuted(12),
                    ),
                  ),
                if (sending)
                  Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 2),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        key: const ValueKey('instagram.sent'),
                        value: job.sent,
                        minHeight: 5,
                        color: HudTheme.violetSoft,
                        backgroundColor: Colors.white.withValues(alpha: 0.12),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _ending(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    void open(Uri url) => unawaited(ref.read(githubOpenUrlProvider)(url));
    Widget quiet(String id, String words, VoidCallback go, {IconData? icon}) =>
        OutlinedButton.icon(
          key: ValueKey('instagram.$id'),
          onPressed: go,
          style: googleQuietButton,
          icon: icon == null ? null : Icon(icon, size: 14),
          label: Text(words),
        );
    final profile = instagramProfile(job.post.account);

    if (job.result case final result?) {
      return [
        GoogleNotice(
          key: const ValueKey('instagram.done'),
          tone: result.captionLost ? HudTheme.amber : HudTheme.ok,
          title: t.igDone(job.post.account.username),
          body: result.captionLost ? t.igCaptionLost : t.igDoneBody,
          actions: [
            FilledButton.icon(
              key: const ValueKey('instagram.open'),
              onPressed: () => open(result.link ?? profile),
              icon: const Icon(AppIcons.externalLink, size: 14),
              label: Text(result.link == null ? t.igOpenProfile : t.igOpen),
            ),
            quiet('new', t.igAnother, onNew),
          ],
        ),
      ];
    }

    if (job.waiting) {
      return [
        GoogleNotice(
          key: const ValueKey('instagram.ready'),
          tone: HudTheme.violetSoft,
          title: t.igReadyTitle,
          body: t.igReadyBody,
          actions: [
            FilledButton(
              key: const ValueKey('instagram.ready.publish'),
              onPressed: onPublish,
              child: Text(t.igReadyGo),
            ),
            quiet('back', t.igReadyLeave, onBack),
          ],
        ),
      ];
    }

    if (job.problem case final problem?) {
      final words = instagramProblemWords(
        t,
        problem.problem,
        detail: problem.detail,
      );
      final again = switch (problem.problem) {
        // Nothing changes until the person changes the key, the file or the
        // text.
        InstagramProblem.keyExpired ||
        InstagramProblem.notAllowed ||
        InstagramProblem.videoFormat ||
        InstagramProblem.captionTooLong ||
        InstagramProblem.tooManyMentions ||
        InstagramProblem.coverTooLate ||
        InstagramProblem.fileChanged => null,
        InstagramProblem.unclear => t.igCheckAgain,
        _ => t.commonRetry,
      };
      return [
        GoogleNotice(
          key: const ValueKey('instagram.problem'),
          tone: problem.problem == InstagramProblem.unclear
              ? HudTheme.amber
              : HudTheme.danger,
          title: words.title,
          body: words.how,
          actions: [
            if (again != null)
              FilledButton(
                key: const ValueKey('instagram.again'),
                onPressed: onAgain,
                child: Text(again),
              ),
            ...switch (problem.problem) {
              InstagramProblem.keyExpired || InstagramProblem.notAllowed => [
                FilledButton(
                  key: const ValueKey('instagram.key'),
                  onPressed: onChangeKey,
                  child: Text(t.igMenuKey),
                ),
              ],
              InstagramProblem.needsSecret => [
                quiet(
                  'app',
                  t.igStep1Open,
                  () => open(kInstagramMetaApps),
                  icon: AppIcons.externalLink,
                ),
              ],
              InstagramProblem.unclear || InstagramProblem.restricted => [
                quiet(
                  'profile',
                  t.igOpenProfile,
                  () => open(profile),
                  icon: AppIcons.externalLink,
                ),
              ],
              _ => const [],
            },
            quiet('back', t.igBackToPost, onBack),
          ],
        ),
      ];
    }

    final late = job.stage.index >= InstagramStage.publishing.index;
    return [
      if (late)
        Text(t.igTooLate, style: googleMuted())
      else
        OutlinedButton.icon(
          key: const ValueKey('instagram.stop'),
          onPressed: () => ref.read(instagramPublisherProvider.notifier).stop(),
          style: googleQuietButton,
          icon: const Icon(AppIcons.circleStop, size: 15),
          label: Text(t.commonStop),
        ),
    ];
  }
}
