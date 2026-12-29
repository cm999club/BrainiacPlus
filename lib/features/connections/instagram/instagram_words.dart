import 'package:material_ui/material_ui.dart' show Color, Colors;

import '../../../core/instagram/instagram_api.dart';
import '../../../core/instagram/instagram_key.dart';
import '../../../core/instagram/instagram_post.dart';
import '../../../core/instagram/instagram_publication.dart';
import '../../../core/instagram/video_facts.dart';
import '../../../core/l10n/l10n.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import 'instagram_providers.dart';
import 'instagram_publisher.dart' show InstagramLeaving;

/// What the page, the chat and the menu beside them say of Instagram: one
/// rule each, so two places never tell two stories.

/// The state of the section in two words.
(String, Color) instagramStatus(
  AppLocalizations t,
  InstagramLink link, {
  InstagramLeaving? leaving,
}) => switch (link) {
  _ when leaving != null => (
    leaving == InstagramLeaving.trial ? t.igStatusTrial : t.igStatusBusy,
    HudTheme.violetSoft,
  ),
  InstagramLink(connected: false) => (
    t.igStatusTodo,
    Colors.white.withValues(alpha: 0.5),
  ),
  InstagramLink(keyIsOver: true) => (t.igStatusKey, HudTheme.amber),
  InstagramLink(needsAttention: true) => (t.gglStatusAttention, HudTheme.amber),
  InstagramLink(:final accounts) => (
    t.igStatusReady(accounts.length),
    HudTheme.ok,
  ),
};

/// What went wrong and what to do about it. For [InstagramProblem.other] the
/// second part is Meta's own words, when it said any.
({String title, String? how}) instagramProblemWords(
  AppLocalizations t,
  InstagramProblem problem, {
  String detail = '',
}) => switch (problem) {
  InstagramProblem.network => (title: t.igErrNetwork, how: t.igErrNetworkHow),
  InstagramProblem.keyExpired => (title: t.igErrKey, how: t.igErrKeyHow),
  InstagramProblem.notAllowed => (
    title: t.igErrNotAllowed,
    how: t.igErrNotAllowedHow,
  ),
  InstagramProblem.needsSecret => (title: t.igErrSecret, how: t.igErrSecretHow),
  InstagramProblem.tooManyCalls => (title: t.igErrCalls, how: t.igErrCallsHow),
  InstagramProblem.dailyLimit => (title: t.igErrDaily, how: t.igErrDailyHow),
  InstagramProblem.restricted => (
    title: t.igErrRestricted,
    how: t.igErrRestrictedHow,
  ),
  InstagramProblem.videoFormat => (title: t.igErrVideo, how: t.igErrVideoHow),
  InstagramProblem.captionTooLong => (
    title: t.igErrCaption,
    how: t.igErrCaptionHow,
  ),
  InstagramProblem.tooManyMentions => (
    title: t.igErrMentions,
    how: t.igErrMentionsHow,
  ),
  InstagramProblem.coverTooLate => (title: t.igErrCover, how: t.igErrCoverHow),
  InstagramProblem.notReady => (
    title: t.igErrNotReady,
    how: t.igErrNotReadyHow,
  ),
  InstagramProblem.expired => (title: t.igErrExpired, how: t.igErrExpiredHow),
  InstagramProblem.temporary => (
    title: t.igErrTemporary,
    how: t.igErrTemporaryHow,
  ),
  InstagramProblem.tooSlow => (title: t.igErrSlow, how: t.igErrSlowHow),
  InstagramProblem.fileChanged => (
    title: t.igErrChanged,
    how: t.igErrChangedHow,
  ),
  InstagramProblem.fileUnreadable => (title: t.igErrFile, how: t.igErrFileHow),
  InstagramProblem.unclear => (title: t.igErrUnclear, how: t.igErrUnclearHow),
  InstagramProblem.other => (
    title: t.igErrOther,
    how: detail.isEmpty ? null : detail,
  ),
};

/// Why the pasted text is not the key, or null when it is.
({String title, String how})? instagramKeyWords(
  AppLocalizations t,
  InstagramKeyKind kind,
) => switch (kind) {
  InstagramKeyKind.unified => null,
  InstagramKeyKind.empty => (title: t.igKeyEmpty, how: t.igKeyHow),
  InstagramKeyKind.instagramLogin => (title: t.igKeyOld, how: t.igKeyOldHow),
  InstagramKeyKind.appSecret => (title: t.igKeySecret, how: t.igKeyHow),
  InstagramKeyKind.number => (title: t.igKeyNumber, how: t.igKeyHow),
  InstagramKeyKind.other => (title: t.igKeyOther, how: t.igKeyHow),
};

/// One thing about the video that Instagram does not want, with the video's
/// own value and Instagram's limit.
String instagramVideoWords(
  AppLocalizations t,
  VideoIssue issue,
  InstagramPostKind kind,
) => switch (issue.kind) {
  VideoIssueKind.notVideo => t.igVidNotVideo,
  VideoIssueKind.incomplete => t.igVidIncomplete,
  VideoIssueKind.noPicture => t.igVidNoPicture,
  VideoIssueKind.tooShort => t.igVidTooShort(issue.value),
  VideoIssueKind.tooLong => t.igVidTooLong(
    issue.value,
    videoLength(kind.longest),
  ),
  VideoIssueKind.tooBig => t.igVidTooBig(
    issue.value,
    '${kind.heaviest >> 20} MB',
  ),
  VideoIssueKind.noLength => t.igVidNoLength,
  VideoIssueKind.codec => t.igVidCodec(issue.value),
  VideoIssueKind.audioCodec => t.igVidAudio(issue.value),
  VideoIssueKind.tooWide => t.igVidWide(issue.value),
  VideoIssueKind.frameRate => t.igVidFps(issue.value),
  VideoIssueKind.bitRate => t.igVidRate(issue.value),
  VideoIssueKind.shape => t.igVidShape(issue.value),
  VideoIssueKind.indexLast => t.igVidIndex,
};

/// What stops the text around the video, with the limit.
String instagramPostWords(AppLocalizations t, PostIssue issue) =>
    switch (issue) {
      PostIssue.captionTooLong => t.igErrCaption,
      PostIssue.tooManyHashtags => t.igErrTags,
      PostIssue.tooManyMentions => t.igErrMentions,
      PostIssue.tooManyCollaborators => t.igCollabMany,
      PostIssue.badCollaborator => t.igCollabBad,
      PostIssue.coverTooLate => t.igErrCover,
    };

/// A step of a post on its way out.
String instagramStageWords(AppLocalizations t, InstagramStage stage) =>
    switch (stage) {
      InstagramStage.checking => t.igStageChecking,
      InstagramStage.sending => t.igStageSending,
      InstagramStage.processing => t.igStageProcessing,
      InstagramStage.ready => t.igStageReady,
      InstagramStage.publishing ||
      InstagramStage.published => t.igStagePublishing,
    };

/// `0:32 · 1080×1920 · 30 fps · H.264 · 18 MB`: numbers and names, the same
/// in every language.
String instagramVideoFacts(AppLocalizations t, VideoFile video) {
  final facts = video.facts;
  final fps = facts?.fps.toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '');
  return [
    if (facts != null && facts.duration > Duration.zero)
      videoLength(facts.duration),
    if (facts != null && facts.width > 0) '${facts.width}×${facts.height}',
    if (facts != null && facts.fps > 0) '$fps fps',
    if (facts?.hasPicture ?? false) facts!.videoCodecName,
    if (facts != null && facts.hasPicture && facts.audioCodec == null)
      t.igNoSound,
    videoWeight(video.bytes),
  ].join(' · ');
}

/// [post] in words, one thing a line: what is left of a card in the chat once
/// the person has answered it.
String instagramPostText(AppLocalizations t, InstagramPost post) => [
  '${post.video.name} · ${instagramVideoFacts(t, post.video)}',
  if (post.kind == InstagramPostKind.reel)
    post.caption.isEmpty ? t.igNoCaption : post.caption,
  if (post.collaborators.isNotEmpty)
    t.igWith([for (final c in post.collaborators) '@$c'].join(', ')),
  post.madeWithAi ? t.igAi : t.igNoAi,
  for (final issue in post.videoIssuesFound)
    instagramVideoWords(t, issue, post.kind),
].join('\n');
