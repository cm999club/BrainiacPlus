import 'dart:async';
import 'dart:math' as math;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../core/instagram/instagram_post.dart';
import '../../../core/instagram/instagram_store.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/dialogs/room_dialog.dart';
import '../../../core/widgets/install/system_install_banner.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../google/google_parts.dart';
import '../google/google_setup.dart' show googleField, googleQuietButton;
import 'instagram_preview.dart';
import 'instagram_progress.dart';
import 'instagram_providers.dart';
import 'instagram_publisher.dart';
import 'instagram_words.dart';

/// Asks for the person's yes to this exact [post], drawn whole. [before] is
/// the last time the same video went out on the same profile.
Future<bool> confirmInstagramPost(
  BuildContext context,
  InstagramPost post, {
  InstagramRecord? before,
}) {
  final t = context.l10n;
  final name = post.account.username;
  return roomConfirm(
    context,
    dialogKey: const ValueKey('instagram.confirm'),
    icon: AppIcons.send,
    title: switch (post.kind) {
      InstagramPostKind.reel => t.igConfirmReel(name),
      InstagramPostKind.story => t.igConfirmStory(name),
    },
    body: t.igConfirmBody,
    detail: Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (before != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _Line(
                key: const ValueKey('instagram.confirm.twice'),
                icon: AppIcons.triangleAlert,
                color: HudTheme.amber,
                words: t.igConfirmTwice(instagramWhen(context, before.at)),
              ),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 96,
                child: AspectRatio(
                  aspectRatio: 9 / 16,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: ColoredBox(
                      color: Colors.black,
                      child: InstagramStill(post: post),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(child: InstagramPostWords(post: post)),
            ],
          ),
        ],
      ),
    ),
    keepKey: const ValueKey('instagram.confirm.no'),
    keepLabel: t.commonCancel,
    go: RoomAction(
      key: const ValueKey('instagram.confirm.yes'),
      label: t.igConfirmGo,
      icon: AppIcons.send,
      tone: RoomActionTone.primary,
      onPressed: () {},
    ),
  );
}

/// A day and an hour, as the person's language writes them.
String instagramWhen(BuildContext context, DateTime at) {
  final words = MaterialLocalizations.of(context);
  final time = words.formatTimeOfDay(
    TimeOfDay.fromDateTime(at),
    alwaysUse24HourFormat: true,
  );
  return '${words.formatMediumDate(at)}, $time';
}

/// The post the person is putting together on the left, how it looks on the
/// right. While one is on its way its steps take the place of the fields.
class InstagramComposer extends ConsumerStatefulWidget {
  const InstagramComposer({super.key, required this.onChangeKey});

  final VoidCallback onChangeKey;

  @override
  ConsumerState<InstagramComposer> createState() => _InstagramComposerState();
}

class _InstagramComposerState extends ConsumerState<InstagramComposer> {
  late final TextEditingController _caption;
  late final TextEditingController _names;
  bool _dragging = false;

  /// The cover while the slider moves: the still is made when it stops.
  Duration? _sliding;

  @override
  void initState() {
    super.initState();
    final draft = ref.read(instagramDraftProvider);
    _caption = TextEditingController(text: draft.caption);
    _names = TextEditingController(text: draft.collaborators);
  }

  @override
  void dispose() {
    _caption.dispose();
    _names.dispose();
    super.dispose();
  }

  InstagramDraftNotifier get _draft =>
      ref.read(instagramDraftProvider.notifier);
  InstagramPublisher get _publisher =>
      ref.read(instagramPublisherProvider.notifier);

  Future<void> _pick() async {
    final path = await ref.read(instagramPickVideoProvider)(
      context.l10n.igPickTitle,
    );
    if (path != null && mounted) await _draft.choose(path);
  }

  void _drop(DropDoneDetails details) {
    setState(() => _dragging = false);
    final file = details.files.firstOrNull;
    if (file != null) unawaited(_draft.choose(file.path));
  }

  /// The person's yes, then out.
  Future<void> _publish(InstagramPost post) async {
    final before = ref
        .read(instagramLogProvider)
        .where(
          (r) =>
              r.username == post.account.username &&
              r.sha256 == post.video.sha256,
        )
        .firstOrNull;
    if (!await confirmInstagramPost(context, post, before: before)) return;
    _go(post);
  }

  void _go(InstagramPost post, {bool trial = false, bool fromChat = false}) {
    // One may have started from the chat in the meantime.
    if (!mounted || _publisher.busy) return;
    unawaited(_publisher.go(post, trial: trial, fromChat: fromChat));
  }

  void _new(InstagramPost done) {
    _publisher.dismiss();
    final accounts = ref.read(instagramLinkProvider).accounts;
    final mine = ref.read(instagramDraftProvider).on(accounts);
    // One asked in the chat leaves the draft of the page alone.
    if (mine == null || mine.sameAs(done)) _draft.startOver();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final link = ref.watch(instagramLinkProvider);
    final draft = ref.watch(instagramDraftProvider);
    final job = ref.watch(instagramPublisherProvider);
    ref.listen(instagramDraftProvider, (_, now) {
      if (now.caption != _caption.text) _caption.text = now.caption;
      if (now.collaborators != _names.text) _names.text = now.collaborators;
    });
    final post = draft.on(link.accounts);
    final Widget left;
    Widget? actions;
    if (job != null) {
      left = InstagramProgress(
        job: job,
        onPublish: () => unawaited(_publish(job.post)),
        onAgain: () => _go(job.post, trial: job.trial, fromChat: job.fromChat),
        onBack: _publisher.dismiss,
        onNew: () => _new(job.post),
        onChangeKey: widget.onChangeKey,
      );
    } else {
      left = _fields(link, draft, post);
      actions = _actions(link, draft, post);
    }
    final shown = job?.post ?? post;
    final noStills = shown != null && !ref.watch(instagramFfmpegReadyProvider)
        ? Padding(
            padding: const EdgeInsets.only(top: 14),
            child: SystemInstallBanner(
              key: const ValueKey('instagram.ffmpeg'),
              id: 'ffmpeg',
              name: 'FFmpeg',
              message: t.igPreviewFfmpeg,
              onInstalled: () {
                ref.invalidate(instagramFfmpegReadyProvider);
                ref.invalidate(instagramFrameProvider);
              },
            ),
          )
        : null;
    final panel = GooglePanel(
      title: job == null ? t.igNewPost : null,
      child: LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth < 640) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                left,
                const SizedBox(height: 18),
                Center(
                  child: InstagramPreview(
                    post: shown,
                    width: math.min(264, box.maxWidth),
                  ),
                ),
                ?noStills,
                if (actions != null) ...[const SizedBox(height: 18), actions],
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    left,
                    ?noStills,
                    if (actions != null) ...[
                      const SizedBox(height: 18),
                      actions,
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 26),
              InstagramPreview(post: shown),
            ],
          );
        },
      ),
    );
    if (job != null) return panel;
    return DropTarget(
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: _drop,
      child: panel,
    );
  }

  // ── The fields ─────────────────────────────────────────────────────────

  Widget _fields(
    InstagramLink link,
    InstagramDraft draft,
    InstagramPost? post,
  ) {
    final t = context.l10n;
    final account = draft.accountIn(link.accounts);
    final reel = draft.kind == InstagramPostKind.reel;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GoogleTileGrid(
          minWidth: 200,
          children: [
            for (final one in link.accounts)
              _ProfileTile(
                account: one,
                quota: link.quotas[one.id],
                refused: link.refused.contains(one.id),
                chosen: one == account,
                onTap: link.accounts.length < 2
                    ? null
                    : () => _draft.edit((d) => d.but(account: one)),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (final kind in InstagramPostKind.values)
              roomChoiceChip(
                key: ValueKey('instagram.kind.${kind.name}'),
                label: kind == InstagramPostKind.reel ? t.igReel : t.igStory,
                selected: draft.kind == kind,
                onSelected: (_) => _draft.edit((d) => d.but(kind: kind)),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(reel ? t.igReelHelp : t.igStoryHelp, style: googleMuted(12)),
        const SizedBox(height: 16),
        _file(draft, post),
        if (reel) ...[
          const SizedBox(height: 18),
          _captionField(draft),
          const SizedBox(height: 16),
          ..._collaborators(link, draft, account),
          if (draft.video?.facts case final facts?
              when facts.duration > _coverLimit) ...[
            const SizedBox(height: 14),
            _cover(draft, facts.duration),
          ],
        ],
        const SizedBox(height: 12),
        _ai(draft),
      ],
    );
  }

  Widget _file(InstagramDraft draft, InstagramPost? post) {
    final t = context.l10n;
    final video = draft.video;
    if (video == null) return _dropZone(draft);
    final issues = post?.videoIssuesFound ?? const [];
    final stopped = issues.any((i) => i.kind.stops);
    return Container(
      key: const ValueKey('instagram.file'),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: _dragging
              ? HudTheme.violetSoft
              : stopped
              ? HudTheme.danger.withValues(alpha: 0.6)
              : Colors.white.withValues(alpha: 0.14),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                AppIcons.fileVideo,
                size: 22,
                color: HudTheme.violetSoft,
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      video.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(instagramVideoFacts(t, video), style: googleMuted(12)),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              TextButton(
                key: const ValueKey('instagram.pick'),
                onPressed: () => unawaited(_pick()),
                child: Text(
                  t.igPickOther,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                ),
              ),
            ],
          ),
          for (final issue in issues)
            Padding(
              padding: const EdgeInsets.only(top: 9),
              child: _Line(
                key: ValueKey('instagram.issue.${issue.kind.name}'),
                icon: issue.kind.stops
                    ? AppIcons.xCircle
                    : issue.kind == VideoIssueKind.indexLast
                    ? AppIcons.info
                    : AppIcons.triangleAlert,
                color: issue.kind.stops
                    ? const Color(0xFFFCA5A5)
                    : issue.kind == VideoIssueKind.indexLast
                    ? Colors.white.withValues(alpha: 0.6)
                    : HudTheme.amber,
                words: instagramVideoWords(t, issue, draft.kind),
              ),
            ),
        ],
      ),
    );
  }

  Widget _dropZone(InstagramDraft draft) {
    final t = context.l10n;
    final reading = draft.reading;
    final unreadable = draft.unreadable;
    return AnimatedContainer(
      key: const ValueKey('instagram.drop'),
      duration: const Duration(milliseconds: 150),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 22),
      decoration: BoxDecoration(
        color: HudTheme.violetSoft.withValues(alpha: _dragging ? 0.16 : 0.05),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: HudTheme.violetSoft.withValues(alpha: _dragging ? 1 : 0.35),
          width: 1.5,
        ),
      ),
      child: Column(
        children: [
          if (reading != null)
            const SizedBox.square(
              dimension: 26,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            )
          else
            Icon(
              AppIcons.fileVideo,
              size: 28,
              color: HudTheme.violetSoft.withValues(alpha: 0.95),
            ),
          const SizedBox(height: 10),
          Text(
            reading != null ? t.igReading(p.basename(reading)) : t.igDrop,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white, fontSize: 13.5),
          ),
          const SizedBox(height: 2),
          Text(
            t.igDropHint,
            textAlign: TextAlign.center,
            style: googleMuted(12),
          ),
          if (unreadable != null) ...[
            const SizedBox(height: 10),
            _Line(
              key: const ValueKey('instagram.unreadable'),
              icon: AppIcons.xCircle,
              color: const Color(0xFFFCA5A5),
              words: t.igUnreadable(p.basename(unreadable)),
            ),
          ],
          const SizedBox(height: 14),
          OutlinedButton(
            key: const ValueKey('instagram.pick'),
            onPressed: reading != null ? null : () => unawaited(_pick()),
            style: googleQuietButton,
            child: Text(t.igPick),
          ),
        ],
      ),
    );
  }

  Widget _captionField(InstagramDraft draft) {
    final t = context.l10n;
    final text = draft.caption.trim();
    final chars = text.runes.length;
    final tags = hashtagsIn(text), mentions = mentionsIn(text);
    Text count(String words, bool over) => Text(
      words,
      style: over
          ? const TextStyle(color: Color(0xFFFCA5A5), fontSize: 11.5)
          : googleMuted(11.5),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          key: const ValueKey('instagram.caption'),
          controller: _caption,
          minLines: 4,
          maxLines: 10,
          style: _fieldText,
          decoration: googleField(t.igCaption).copyWith(
            hintText: t.igCaptionHint,
            hintStyle: googleMuted(13.5),
            alignLabelWithHint: true,
          ),
          onChanged: (v) => _draft.edit((d) => d.but(caption: v)),
        ),
        const SizedBox(height: 6),
        Wrap(
          key: const ValueKey('instagram.counts'),
          spacing: 14,
          runSpacing: 2,
          children: [
            count(t.igChars(chars), chars > kInstagramCaptionMax),
            if (tags > 0) count(t.igTags(tags), tags > kInstagramHashtagsMax),
            if (mentions > 0)
              count(t.igMentions(mentions), mentions > kInstagramMentionsMax),
          ],
        ),
      ],
    );
  }

  List<Widget> _collaborators(
    InstagramLink link,
    InstagramDraft draft,
    InstagramAccount? account,
  ) {
    final t = context.l10n;
    final names = collaboratorsIn(draft.collaborators);
    // The person's other profiles, one press away.
    final others = link.accounts.where(
      (a) => a != account && !names.contains(a.username.toLowerCase()),
    );
    return [
      TextField(
        key: const ValueKey('instagram.collaborators'),
        controller: _names,
        style: _fieldText,
        decoration: googleField(
          t.igCollab,
          helper: t.igCollabHelp,
          error: names.length > kInstagramCollaboratorsMax
              ? t.igCollabMany
              : names.every(isInstagramName)
              ? null
              : t.igCollabBad,
        ),
        onChanged: (v) => _draft.edit((d) => d.but(collaborators: v)),
      ),
      if (names.length < kInstagramCollaboratorsMax && others.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final other in others)
                ActionChip(
                  key: ValueKey('instagram.invite.${other.username}'),
                  avatar: const Icon(
                    AppIcons.add,
                    size: 15,
                    color: Colors.white,
                  ),
                  label: Text(
                    '@${other.username}',
                    style: const TextStyle(color: Colors.white, fontSize: 12.5),
                  ),
                  backgroundColor: Colors.transparent,
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.28)),
                  onPressed: () => _draft.edit(
                    (d) => d.but(
                      collaborators: [
                        ...names,
                        other.username,
                      ].map((n) => '@$n').join(' '),
                    ),
                  ),
                ),
            ],
          ),
        ),
    ];
  }

  /// The last instant is not a cover: Instagram wants it before the end.
  static const _coverLimit = Duration(milliseconds: 200);

  Widget _cover(InstagramDraft draft, Duration length) {
    final t = context.l10n;
    final last = (length - _coverLimit).inMilliseconds.toDouble();
    final at = _sliding ?? draft.cover;
    return Row(
      children: [
        Text(
          t.igCover,
          style: const TextStyle(color: Colors.white, fontSize: 13.5),
        ),
        Expanded(
          child: Slider(
            key: const ValueKey('instagram.cover'),
            max: last,
            value: at.inMilliseconds.toDouble().clamp(0, last),
            activeColor: HudTheme.violetSoft,
            inactiveColor: Colors.white.withValues(alpha: 0.18),
            semanticFormatterCallback: (v) =>
                '${t.igCover}, ${_moment(Duration(milliseconds: v.round()))}',
            onChanged: (v) =>
                setState(() => _sliding = Duration(milliseconds: v.round())),
            onChangeEnd: (v) {
              setState(() => _sliding = null);
              _draft.edit(
                (d) => d.but(cover: Duration(milliseconds: v.round())),
              );
            },
          ),
        ),
        Text(
          _moment(at),
          style: googleMuted(
            12.5,
          ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
        ),
      ],
    );
  }

  /// `0:02.5`.
  static String _moment(Duration at) {
    final tenths = at.inMilliseconds ~/ 100;
    final seconds = (tenths ~/ 10) % 60;
    return '${tenths ~/ 600}:${'$seconds'.padLeft(2, '0')}.${tenths % 10}';
  }

  Widget _ai(InstagramDraft draft) {
    final t = context.l10n;
    void set(bool on) => _draft.edit((d) => d.but(madeWithAi: on));
    return MergeSemantics(
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => set(!draft.madeWithAi),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t.igAi,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                      ),
                    ),
                    Text(t.igAiHelp, style: googleMuted(12)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Switch(
                key: const ValueKey('instagram.ai'),
                value: draft.madeWithAi,
                onChanged: set,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── What to do with it ─────────────────────────────────────────────────

  Widget _actions(
    InstagramLink link,
    InstagramDraft draft,
    InstagramPost? post,
  ) {
    final t = context.l10n;
    final account = draft.accountIn(link.accounts);
    final good =
        post != null &&
        post.canGo &&
        !link.refused.contains(post.account.id) &&
        !link.keyIsOver;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            FilledButton.icon(
              key: const ValueKey('instagram.publish'),
              onPressed: good ? () => unawaited(_publish(post)) : null,
              icon: const Icon(AppIcons.send, size: 15),
              label: Text(t.igPublish(account?.username ?? '')),
            ),
            OutlinedButton(
              key: const ValueKey('instagram.try'),
              onPressed: good ? () => _go(post, trial: true) : null,
              style: googleQuietButton,
              child: Text(t.igTry),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (post != null && !post.canGo)
          Text(
            t.igFixFirst,
            key: const ValueKey('instagram.fix'),
            style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 12),
          )
        else
          Text(t.igTryWhy, style: googleMuted(12)),
      ],
    );
  }
}

const _fieldText = TextStyle(color: Colors.white, fontSize: 14, height: 1.4);

/// A profile the post can go to, with the day's count.
class _ProfileTile extends StatelessWidget {
  const _ProfileTile({
    required this.account,
    required this.quota,
    required this.refused,
    required this.chosen,
    required this.onTap,
  });

  final InstagramAccount account;
  final ({int used, int total})? quota;
  final bool refused;
  final bool chosen;

  /// Null when there is nothing to choose.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final radius = BorderRadius.circular(14);
    final quota = this.quota;
    final full = quota != null && quota.used >= quota.total;
    final line = refused
        ? t.igNoPublish
        : quota == null
        ? null
        : t.igToday(quota.used, quota.total);
    return Semantics(
      selected: chosen,
      button: onTap != null,
      label: ['@${account.username}', ?line].join('. '),
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: chosen
            ? HudTheme.violetSoft.withValues(alpha: 0.09)
            : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
            color: chosen
                ? HudTheme.violetSoft.withValues(alpha: 0.5)
                : Colors.white.withValues(alpha: 0.12),
          ),
        ),
        child: InkWell(
          key: ValueKey('instagram.account.${account.username}'),
          borderRadius: radius,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(11),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: HudTheme.violet.withValues(
                      alpha: chosen ? 0.9 : 0.4,
                    ),
                  ),
                  child: Text(
                    account.username.characters.first.toUpperCase(),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '@${account.username}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (line != null)
                        Text(
                          line,
                          style: refused || full
                              ? const TextStyle(
                                  color: HudTheme.amber,
                                  fontSize: 11.5,
                                  height: 1.45,
                                )
                              : googleMuted(11.5),
                        ),
                    ],
                  ),
                ),
                if (chosen) ...[
                  const SizedBox(width: 8),
                  const Icon(
                    AppIcons.checkCircle,
                    size: 18,
                    color: HudTheme.violetSoft,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A sign and a sentence.
class _Line extends StatelessWidget {
  const _Line({
    super.key,
    required this.icon,
    required this.color,
    required this.words,
  });

  final IconData icon;
  final Color color;
  final String words;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 1.5),
        child: Icon(icon, size: 15, color: color),
      ),
      const SizedBox(width: 9),
      Expanded(
        child: Text(
          words,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12.5,
            height: 1.4,
          ),
        ),
      ),
    ],
  );
}
