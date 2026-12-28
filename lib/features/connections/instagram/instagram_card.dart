import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/instagram/instagram_api.dart';
import '../../../core/instagram/instagram_post.dart';
import '../../../core/instagram/instagram_store.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/services/service_logo.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/dialogs/room_dialog.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../github_app_login.dart' show githubOpenUrlProvider;
import '../google/google_parts.dart';
import '../google/google_setup.dart' show googleQuietButton;
import 'instagram_composer.dart';
import 'instagram_progress.dart' show kInstagramMetaApps;
import 'instagram_preview.dart' show instagramWhen;
import 'instagram_providers.dart';
import 'instagram_publisher.dart';
import 'instagram_setup.dart';
import 'instagram_words.dart';

/// «Instagram» in Connessioni: reels and video stories from a file on this
/// computer to the person's own profiles, through Meta's own API and with
/// the person's own key.
///
/// One thing at a time: the way in ([InstagramSetup]) until there is a key,
/// then the post ([InstagramComposer]) and what went out. Nothing becomes
/// public without the person's yes to that exact post.
///
/// Design: docs/superpowers/specs/2026-12-28-instagram-publishing-design.md
class InstagramCard extends ConsumerStatefulWidget {
  const InstagramCard({super.key});

  @override
  ConsumerState<InstagramCard> createState() => _InstagramCardState();
}

class _InstagramCardState extends ConsumerState<InstagramCard> {
  /// A new key in the place of one that is there.
  bool _changing = false;
  bool _wholeLog = false;

  @override
  void initState() {
    super.initState();
    // The day's count, and whether the key still works: at most every ten
    // minutes.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _check(force: false);
    });
  }

  void _check({bool force = true}) =>
      unawaited(ref.read(instagramLinkProvider.notifier).check(force: force));

  void _open(Uri url) => unawaited(ref.read(githubOpenUrlProvider)(url));

  Future<void> _disconnect() async {
    final t = context.l10n;
    final sure = await roomConfirm(
      context,
      dialogKey: const ValueKey('instagram.off'),
      icon: AppIcons.unlink,
      title: t.igOffTitle,
      body: t.igOffBody,
      keepLabel: t.commonCancel,
      go: RoomAction(
        key: const ValueKey('instagram.off.yes'),
        label: t.igMenuOff,
        icon: AppIcons.unlink,
        tone: RoomActionTone.danger,
        onPressed: () {},
      ),
    );
    if (!sure || !mounted) return;
    if (ref.read(instagramPublisherProvider)?.running ?? false) return;
    ref.read(instagramPublisherProvider.notifier).dismiss();
    ref.read(instagramLinkProvider.notifier).disconnect();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final link = ref.watch(instagramLinkProvider);
    // How it ended is said aloud too: nobody watches a bar for minutes.
    ref.listen(instagramPublisherProvider, (before, now) {
      if (now == null || now.running || !(before?.running ?? false)) return;
      roomSay(
        context,
        now.result != null
            ? t.igDone(now.post.account.username)
            : now.waiting
            ? t.igReadyTitle
            : instagramProblemWords(t, now.problem!.problem).title,
      );
    });
    final setup = !link.connected || _changing;
    return GoogleNight(
      child: Column(
        key: const ValueKey('instagram.card'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _header(link),
          const SizedBox(height: 16),
          if (setup)
            InstagramSetup(
              changing: link.connected,
              onDone: () => setState(() => _changing = false),
              onCancel: _changing
                  ? () => setState(() => _changing = false)
                  : null,
            )
          else ...[
            ..._notice(link),
            InstagramComposer(
              onChangeKey: () => setState(() => _changing = true),
            ),
          ],
          ..._log(),
          const SizedBox(height: 14),
          Text(
            t.igLegal,
            key: const ValueKey('instagram.legal'),
            style: googleMuted(11.5),
          ),
        ],
      ),
    );
  }

  // ── The profiles ───────────────────────────────────────────────────────

  Widget _header(InstagramLink link) {
    final t = context.l10n;
    final leaving = ref.watch(
      instagramPublisherProvider.select((j) => j?.leaving),
    );
    final running = leaving != null;
    final (label, color) = instagramStatus(t, link, leaving: leaving);
    final line = switch (link) {
      InstagramLink(connected: false) => t.igHeadIntro,
      InstagramLink(busy: true) => t.igChecking,
      InstagramLink(
        problem: InstagramProblem.network || InstagramProblem.temporary,
      ) =>
        t.igOffline,
      InstagramLink(checkedAt: final at?) => t.igCheckedAt(
        MaterialLocalizations.of(context).formatTimeOfDay(
          TimeOfDay.fromDateTime(at),
          alwaysUse24HourFormat: true,
        ),
      ),
      _ => t.igHeadIntro,
    };
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          t.igHeadTitle,
          key: const ValueKey('instagram.head'),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.w600,
            height: 1.3,
          ),
        ),
        const SizedBox(height: 2),
        Text(line, style: googleMuted()),
      ],
    );
    final trailing = Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        GooglePill(
          key: const ValueKey('instagram.pill'),
          label: label,
          color: color,
        ),
        if (link.connected && !_changing) ...[
          IconButton(
            key: const ValueKey('instagram.check'),
            tooltip: t.gglCheckNow,
            onPressed: link.busy ? null : _check,
            icon: link.busy
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(AppIcons.refresh, size: 18, color: Colors.white),
          ),
          PopupMenuButton<void Function()>(
            key: const ValueKey('instagram.menu'),
            tooltip: t.gglMenu,
            icon: const Icon(AppIcons.moreVert, size: 18, color: Colors.white),
            onSelected: (go) => go(),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: () => _open(kInstagramMetaApps),
                child: Text(t.igMenuApp),
              ),
              // Never under a post that is on its way.
              PopupMenuItem(
                key: const ValueKey('instagram.menu.key'),
                enabled: !running,
                value: () => setState(() => _changing = true),
                child: Text(t.igMenuKey),
              ),
              PopupMenuItem(
                key: const ValueKey('instagram.menu.off'),
                enabled: !running,
                value: () => unawaited(_disconnect()),
                child: Text(t.igMenuOff),
              ),
            ],
          ),
        ],
      ],
    );
    final mark = GoogleArt(ServiceLogo.instagram.asset, size: 48);
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 560;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                mark,
                const SizedBox(width: 14),
                Expanded(child: words),
                if (wide) ...[const SizedBox(width: 12), trailing],
              ],
            ),
            if (!wide) ...[const SizedBox(height: 10), trailing],
          ],
        );
      },
    );
  }

  /// What only the person can put right, before anything else.
  List<Widget> _notice(InstagramLink link) {
    final t = context.l10n;
    final problem = link.problem;
    if (problem == null ||
        problem == InstagramProblem.network ||
        problem == InstagramProblem.temporary) {
      return const [];
    }
    final words = instagramProblemWords(t, problem);
    return [
      GoogleNotice(
        key: const ValueKey('instagram.notice'),
        tone: HudTheme.amber,
        title: words.title,
        body: words.how,
        actions: [
          if (link.keyIsOver || problem == InstagramProblem.notAllowed)
            FilledButton(
              key: const ValueKey('instagram.notice.key'),
              onPressed: () => setState(() => _changing = true),
              child: Text(t.igMenuKey),
            ),
          if (problem == InstagramProblem.needsSecret)
            OutlinedButton.icon(
              onPressed: () => _open(kInstagramMetaApps),
              style: googleQuietButton,
              icon: const Icon(AppIcons.externalLink, size: 14),
              label: Text(t.igStep1Open),
            ),
        ],
      ),
      const SizedBox(height: 14),
    ];
  }

  // ── What went out ──────────────────────────────────────────────────────

  static const _shortLog = 4;

  List<Widget> _log() {
    final t = context.l10n;
    final all = ref.watch(instagramLogProvider);
    if (all.isEmpty) return const [];
    final shown = _wholeLog ? all : all.take(_shortLog);
    return [
      const SizedBox(height: 16),
      GooglePanel(
        key: const ValueKey('instagram.log'),
        title: t.igLog,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final one in shown) _logLine(one),
            if (shown.length < all.length)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: TextButton(
                  key: const ValueKey('instagram.log.all'),
                  onPressed: () => setState(() => _wholeLog = true),
                  child: Text(
                    t.igLogAll(all.length),
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                  ),
                ),
              ),
          ],
        ),
      ),
    ];
  }

  Widget _logLine(InstagramRecord one) {
    final t = context.l10n;
    final reel = one.kind == InstagramPostKind.reel;
    final caption = one.caption.split('\n').first.trim();
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 9),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
      ),
      child: Row(
        children: [
          Icon(
            reel ? AppIcons.fileVideo : AppIcons.timer,
            size: 18,
            color: HudTheme.violetSoft,
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  caption.isEmpty ? one.fileName : caption,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                ),
                Text(
                  [
                    '@${one.username}',
                    reel ? t.igReel : t.igStory,
                    instagramWhen(context, one.at),
                    if (one.fromChat) t.igLogChat,
                  ].join(' · '),
                  style: googleMuted(11.5),
                ),
              ],
            ),
          ),
          if (one.link case final link?)
            IconButton(
              tooltip: t.igOpen,
              onPressed: () => _open(link),
              icon: const Icon(
                AppIcons.externalLink,
                size: 16,
                color: Colors.white,
              ),
            ),
        ],
      ),
    );
  }
}
