import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/instagram/instagram_post.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/platform/system_open.dart';
import '../../../core/theme/app_icons.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../google/google_parts.dart' show googleMuted;
import 'instagram_providers.dart';

/// Opens a video with the system's own player. A seam for the tests.
final instagramWatchProvider = Provider<Future<bool> Function(String path)>(
  (_) => openWithSystem,
);

/// The post before it goes out: a still of the video at the cover's moment,
/// whole, with everything that will be written with it. The drawing is ours
/// and does not copy Instagram's.
class InstagramPreview extends ConsumerWidget {
  const InstagramPreview({super.key, required this.post, this.width = 264});

  /// Null until there is a video.
  final InstagramPost? post;
  final double width;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final post = this.post;
    return SizedBox(
      key: const ValueKey('instagram.preview'),
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.32),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AspectRatio(
                    aspectRatio: 9 / 16,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: ColoredBox(
                        color: post == null
                            ? Colors.white.withValues(alpha: 0.04)
                            : Colors.black,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            InstagramStill(post: post),
                            if (post != null) ..._over(t, ref, post),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (post != null) _words(t, post),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(t.igPreviewNote, style: googleMuted(11)),
        ],
      ),
    );
  }

  List<Widget> _over(AppLocalizations t, WidgetRef ref, InstagramPost post) {
    final length = post.video.facts?.duration ?? Duration.zero;
    return [
      Positioned(
        left: 8,
        top: 8,
        child: _Tag(switch (post.kind) {
          InstagramPostKind.reel => t.igReel,
          InstagramPostKind.story => t.igStory,
        }),
      ),
      if (length > Duration.zero)
        Positioned(right: 8, top: 8, child: _Tag(videoLength(length))),
      Positioned(
        right: 6,
        bottom: 6,
        child: IconButton(
          key: const ValueKey('instagram.watch'),
          tooltip: t.igWatch,
          onPressed: () =>
              unawaited(ref.read(instagramWatchProvider)(post.video.path)),
          style: IconButton.styleFrom(
            backgroundColor: Colors.black.withValues(alpha: 0.62),
          ),
          icon: const Icon(AppIcons.play, size: 18, color: Colors.white),
        ),
      ),
    ];
  }

  Widget _words(AppLocalizations t, InstagramPost post) => Padding(
    padding: const EdgeInsets.fromLTRB(6, 10, 6, 6),
    child: InstagramPostWords(post: post, lines: 12),
  );
}

/// Everything that is written with the video: where it goes, with whom, the
/// text, the label.
class InstagramPostWords extends StatelessWidget {
  const InstagramPostWords({super.key, required this.post, this.lines});

  final InstagramPost post;

  /// The most lines of text shown; null for all of them.
  final int? lines;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final reel = post.kind == InstagramPostKind.reel;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '@${post.account.username}',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13,
            fontWeight: FontWeight.w600,
            height: 1.35,
          ),
        ),
        if (post.collaborators.isNotEmpty)
          Text(
            t.igWith([for (final c in post.collaborators) '@$c'].join(', ')),
            style: googleMuted(12),
          ),
        if (reel)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: post.caption.isEmpty
                ? Text(t.igNoCaption, style: googleMuted(12.5))
                : Text(
                    post.caption,
                    maxLines: lines,
                    overflow: lines == null ? null : TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12.5,
                      height: 1.4,
                    ),
                  ),
          ),
        if (post.madeWithAi)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  AppIcons.sparkles,
                  size: 13,
                  color: HudTheme.violetSoft,
                ),
                const SizedBox(width: 5),
                Flexible(child: Text(t.igAi, style: googleMuted(12))),
              ],
            ),
          ),
      ],
    );
  }
}

/// The still alone. While the next one is made the last one stays, so the
/// cover changes without a flash.
class InstagramStill extends ConsumerStatefulWidget {
  const InstagramStill({super.key, required this.post});

  final InstagramPost? post;

  @override
  ConsumerState<InstagramStill> createState() => _InstagramStillState();
}

class _InstagramStillState extends ConsumerState<InstagramStill> {
  ({String video, String still})? _last;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final post = widget.post;
    if (post == null) {
      return _empty(AppIcons.fileVideo, t.igPreviewEmpty);
    }
    final video = post.video.path;
    final length = post.video.facts?.duration ?? Duration.zero;
    // A reel shows its cover; a story has none, and its first instant is
    // often black.
    final at = switch (post.kind) {
      InstagramPostKind.reel => post.cover,
      InstagramPostKind.story when length < const Duration(seconds: 2) =>
        Duration.zero,
      InstagramPostKind.story => const Duration(seconds: 1),
    };
    final still = ref.watch(instagramFrameProvider((path: video, at: at)));
    if (still.valueOrNull case final path?) {
      _last = (video: video, still: path);
    }
    final shown = _last;
    if (shown != null && shown.video == video) {
      return Image.file(
        File(shown.still),
        fit: BoxFit.contain,
        gaplessPlayback: true,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => _empty(AppIcons.fileVideo, t.igPreviewNone),
      );
    }
    return still.isLoading
        ? const Center(
            child: SizedBox.square(
              dimension: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          )
        : _empty(AppIcons.fileVideo, t.igPreviewNone);
  }

  Widget _empty(IconData icon, String words) => LayoutBuilder(
    builder: (context, box) {
      final sign = Icon(
        icon,
        size: 30,
        color: Colors.white.withValues(alpha: 0.4),
      );
      // Beside the question there is only room for the sign.
      if (box.maxWidth < 140) {
        return Semantics(
          label: words,
          child: Center(child: sign),
        );
      }
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              sign,
              const SizedBox(height: 10),
              Text(words, textAlign: TextAlign.center, style: googleMuted(12)),
            ],
          ),
        ),
      );
    },
  );
}

/// A word over the picture, readable on anything.
class _Tag extends StatelessWidget {
  const _Tag(this.words);

  final String words;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.62),
      borderRadius: BorderRadius.circular(99),
    ),
    child: Text(
      words,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}
