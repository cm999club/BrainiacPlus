import 'package:material_ui/material_ui.dart';

import '../../../core/git_hosts/git_host.dart' show RepoVisibility;
import '../../../core/l10n/l10n.dart';
import '../../../core/services/service_logo.dart';
import '../../../core/supabase/sql_changes.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/service_mark.dart';
import '../../connections/google/results/google_box_parts.dart';
import '../../connections/google/results/google_box_table.dart';
import '../../connections/google/results/google_result.dart' show GoogleTable;
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../models/agent_tool_call.dart';
import '../models/tool_outcome.dart';
import '../widgets/chat/tool_presenter.dart';
import 'app_results.dart';
import 'tool_box_frame.dart';

/// The boxes of the app's own tools: WhatsApp, Instagram, the database, the
/// search on the web and GitHub.
class AppToolPresenter extends ToolPresenter {
  const AppToolPresenter();

  @override
  bool handles(ToolOutcome outcome) =>
      const {
        ToolType.whatsapp,
        ToolType.instagram,
        ToolType.search,
        ToolType.github,
      }.contains(outcome.tool) ||
      isDatabaseOutcome(outcome);

  @override
  Widget? icon(BuildContext context, ToolOutcome outcome, double size) {
    final logo = switch (outcome.tool) {
      ToolType.whatsapp => ServiceLogo.whatsApp,
      ToolType.instagram => ServiceLogo.instagram,
      // Where it went, once it went; else the tool that sends.
      ToolType.github => switch (readAppResult(outcome)) {
        PublishDone(:final service) => service,
        _ => ServiceLogo.git,
      },
      _ => null,
    };
    return logo == null ? null : ServiceMark(logos: [logo], size: size);
  }

  @override
  Widget? card(BuildContext context, ToolOutcome outcome) =>
      switch (readAppResult(outcome)) {
        null => null,
        final result => AppResultBox(result),
      };
}

/// One result, drawn the way its service looks.
class AppResultBox extends StatelessWidget {
  const AppResultBox(this.result, {super.key});

  final AppResult result;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return switch (result) {
      final WaChats r => _whatsapp(
        context,
        t.abxChats(r.chats.length),
        BoxLines(children: [for (final c in r.chats) _ChatLine(c)]),
      ),
      final WaConversation r => _whatsapp(context, r.name, _Conversation(r)),
      final WaOutgoing r => _outgoing(context, r),
      final IgPublished r => _instagram(
        t.igDone(r.account),
        (r.opens, r.link == null ? t.igOpenProfile : t.igOpen),
        _Published(r),
        status: (AppIcons.check, HudTheme.ok),
      ),
      final IgPosts r => _instagram(t.igLast(r.account), (
        r.profile,
        t.igOpenProfile,
      ), BoxLines(children: [for (final one in r.posts) _PostLine(one)])),
      final DbMigration r => _Migration(r),
      final DbRows r => ToolBoxFrame(
        name: r.label,
        mark: _databaseMark(r.server),
        headline: r.tables
            ? t.abxDbTables(r.rows.length)
            : t.ggrRows(r.rows.length),
        more: r.cut,
        child: GoogleGrid(
          GoogleTable(columns: r.columns, rows: r.rows, numeric: r.numeric),
        ),
      ),
      final WebHits r => ToolBoxFrame(
        name: t.abxWeb,
        mark: const _IconTile(AppIcons.globe),
        headline: r.query.isEmpty ? t.ggrResults(r.hits.length) : r.query,
        child: BoxLines(
          first: 4,
          children: [for (final h in r.hits) _HitLine(h)],
        ),
      ),
      final PublishDone r => ToolBoxFrame(
        name: r.where,
        mark: ServiceMark(logos: [r.service], size: 34),
        headline: r.published ? t.abxPublished(r.repo) : t.abxPushed(r.repo),
        status: (AppIcons.check, HudTheme.ok),
        action: switch (r.link) {
          final url? => BoxLink(
            url: url,
            tooltip: t.ggrOpenIn(r.where),
            icon: AppIcons.externalLink,
          ),
          null => null,
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 11, 14, 13),
          child: Wrap(
            spacing: 16,
            runSpacing: 6,
            children: [
              BoxFact(AppIcons.gitBranch, r.branch),
              BoxFact(AppIcons.check, t.abxCommits(r.commits)),
              if (r.visibility case final readers?)
                BoxFact(
                  switch (readers) {
                    RepoVisibility.public => AppIcons.globe,
                    RepoVisibility.internal => AppIcons.people,
                    RepoVisibility.private => AppIcons.lock,
                  },
                  switch (readers) {
                    RepoVisibility.public => t.abxPublic,
                    RepoVisibility.internal => t.abxInternal(r.where),
                    RepoVisibility.private => t.abxPrivate,
                  },
                  color: readers == RepoVisibility.public
                      ? HudTheme.amber
                      : null,
                ),
            ],
          ),
        ),
      ),
    };
  }
}

class _IconTile extends StatelessWidget {
  const _IconTile(this.icon);
  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
    width: 34,
    height: 34,
    decoration: BoxDecoration(
      color: HudTheme.violetSoft.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(9),
    ),
    child: Icon(icon, size: 18, color: HudTheme.violetSoft),
  );
}

// ---------------------------------------------------------------- WhatsApp

Widget _whatsapp(
  BuildContext context,
  String headline,
  Widget? child, {
  (IconData, Color)? status,
}) => ToolBoxFrame(
  name: ServiceLogo.whatsApp.label,
  mark: const ServiceMark(logos: [ServiceLogo.whatsApp], size: 34),
  headline: headline,
  status: status,
  child: child,
);

class _ChatLine extends StatelessWidget {
  const _ChatLine(this.chat);
  final WaChatLine chat;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final last = chat.last;
    return BoxTap(
      child: Row(
        children: [
          BoxInitial(chat.name, size: 38),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        chat.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: boxTitle,
                      ),
                    ),
                    if (chat.at case final at?)
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Text(
                          stampOf(context, at),
                          style: boxQuiet(11.5),
                        ),
                      ),
                  ],
                ),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        last ?? (chat.group ? t.abxGroup : ''),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: boxQuiet(),
                      ),
                    ),
                    if (chat.unread > 0)
                      Semantics(
                        label: t.abxUnread(chat.unread),
                        excludeSemantics: true,
                        child: Container(
                          margin: const EdgeInsets.only(left: 8),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: HudTheme.ok,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '${chat.unread}',
                            style: const TextStyle(
                              color: Color(0xFF06240F),
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (chat.link case final url?)
            BoxLink(
              url: url,
              tooltip: t.abxOpenWhatsapp,
              icon: AppIcons.externalLink,
            ),
        ],
      ),
    );
  }
}

/// The latest messages of one chat, as bubbles. The oldest are behind a
/// button: what matters is how it ends.
class _Conversation extends StatefulWidget {
  const _Conversation(this.chat);
  final WaConversation chat;

  static const latest = 6;

  @override
  State<_Conversation> createState() => _ConversationState();
}

class _ConversationState extends State<_Conversation> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final all = widget.chat.messages;
    final hidden = _all ? 0 : all.length - _Conversation.latest;
    final shown = hidden <= 1 ? all : all.sublist(hidden);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (shown.length < all.length)
            TextButton(
              onPressed: () => setState(() => _all = true),
              style: TextButton.styleFrom(foregroundColor: HudTheme.violetSoft),
              child: Text(context.l10n.ggrShowMore(all.length - shown.length)),
            ),
          for (final (i, m) in shown.indexed) ...[
            if (m.at case final at?
                when i == 0 || !_sameDay(shown[i - 1].at, at))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                  dayOf(context, DateTime(at.year, at.month, at.day)),
                  textAlign: TextAlign.center,
                  style: boxQuiet(11.5),
                ),
              ),
            _Bubble(
              m,
              named:
                  widget.chat.group &&
                  (i == 0 || shown[i - 1].author != m.author),
            ),
          ],
        ],
      ),
    );
  }

  static bool _sameDay(DateTime? a, DateTime b) =>
      a != null && a.year == b.year && a.month == b.month && a.day == b.day;
}

class _Bubble extends StatelessWidget {
  const _Bubble(this.message, {this.named = false});
  final WaBubble message;
  final bool named;

  @override
  Widget build(BuildContext context) {
    final m = message;
    final at = m.at;
    return Align(
      alignment: m.mine
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      child: FractionallySizedBox(
        widthFactor: 0.84,
        alignment: m.mine
            ? AlignmentDirectional.centerEnd
            : AlignmentDirectional.centerStart,
        child: Align(
          alignment: m.mine
              ? AlignmentDirectional.centerEnd
              : AlignmentDirectional.centerStart,
          child: Container(
            margin: const EdgeInsets.only(bottom: 5),
            padding: const EdgeInsets.fromLTRB(11, 7, 11, 7),
            decoration: BoxDecoration(
              color: m.mine
                  ? HudTheme.ok.withValues(alpha: 0.2)
                  : Colors.white.withValues(alpha: 0.09),
              borderRadius: BorderRadiusDirectional.only(
                topStart: const Radius.circular(14),
                topEnd: const Radius.circular(14),
                bottomStart: Radius.circular(m.mine ? 14 : 4),
                bottomEnd: Radius.circular(m.mine ? 4 : 14),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (named && m.author != null)
                  Text(
                    m.author!,
                    style: boxQuiet(12).copyWith(color: HudTheme.violetSoft),
                  ),
                Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.end,
                  spacing: 10,
                  children: [
                    Semantics(
                      label: m.mine ? context.l10n.abxMe : m.author,
                      child: Text(
                        m.text,
                        style: const TextStyle(fontSize: 13.5, height: 1.4),
                      ),
                    ),
                    if (at != null)
                      Text(
                        clockOf(context, at.hour, at.minute),
                        style: boxQuiet(10.5),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Widget _outgoing(BuildContext context, WaOutgoing r) {
  final t = context.l10n;
  final (headline, sign, tone) = switch (r.how) {
    WaSent.sent => (t.abxSentTo(r.name), AppIcons.check, HudTheme.ok),
    WaSent.scheduled => (
      t.abxScheduledTo(r.name),
      AppIcons.clock,
      HudTheme.violetSoft,
    ),
    WaSent.draft => (t.abxDraftTo(r.name), AppIcons.edit, HudTheme.amber),
  };
  final foot = switch (r) {
    WaOutgoing(how: WaSent.draft) => t.abxDraftWhere,
    WaOutgoing(at: final at?) => t.abxLeaves(
      '${dayOf(context, DateTime(at.year, at.month, at.day))}, '
      '${clockOf(context, at.hour, at.minute)}',
    ),
    _ => null,
  };
  return _whatsapp(
    context,
    headline,
    r.text == null && foot == null
        ? null
        : Padding(
            padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (r.text case final text?)
                  _Bubble(WaBubble(text: text, mine: true)),
                if (foot != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(2, 4, 2, 0),
                    child: Text(foot, style: boxQuiet()),
                  ),
              ],
            ),
          ),
    status: (sign, tone),
  );
}

// --------------------------------------------------------------- Instagram

Widget _instagram(
  String headline,
  (Uri, String) open,
  Widget child, {
  (IconData, Color)? status,
}) => ToolBoxFrame(
  name: ServiceLogo.instagram.label,
  mark: const ServiceMark(logos: [ServiceLogo.instagram], size: 34),
  headline: headline,
  status: status,
  action: BoxLink(url: open.$1, tooltip: open.$2, icon: AppIcons.externalLink),
  child: child,
);

const _postText = TextStyle(fontSize: 13.5, height: 1.4);

/// What went public: its words, the file, who was invited.
class _Published extends StatelessWidget {
  const _Published(this.post);
  final IgPublished post;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final p = post;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Its words are under it all the same: they are to be added there.
          if (p.captionLost)
            Padding(
              padding: const EdgeInsets.only(bottom: 9),
              child: BoxFact(
                AppIcons.warning,
                t.igCaptionLost,
                color: HudTheme.amber,
                maxLines: 3,
              ),
            ),
          if (p.text case final text?)
            Padding(
              padding: const EdgeInsets.only(bottom: 9),
              child: Text(
                text,
                maxLines: p.captionLost ? null : 4,
                overflow: p.captionLost ? null : TextOverflow.ellipsis,
                style: _postText,
              ),
            ),
          Wrap(
            spacing: 16,
            runSpacing: 6,
            children: [
              BoxFact(
                p.story ? AppIcons.timer : AppIcons.fileVideo,
                '${p.story ? t.igStory : t.igReel} · ${p.file}',
              ),
              if (p.collaborators.isNotEmpty)
                BoxFact(
                  AppIcons.people,
                  t.igWith([for (final c in p.collaborators) '@$c'].join(', ')),
                  maxLines: 2,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PostLine extends StatelessWidget {
  const _PostLine(this.post);
  final IgPost post;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final p = post;
    Widget count(IconData icon, int n, String said) => Semantics(
      label: said,
      excludeSemantics: true,
      child: BoxFact(icon, MaterialLocalizations.of(context).formatDecimal(n)),
    );
    return BoxTap(
      link: p.link,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _IconTile(p.reel ? AppIcons.fileVideo : AppIcons.fileImage),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  p.text ?? t.igNoCaption,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: p.text == null ? boxQuiet(13.5) : _postText,
                ),
                const SizedBox(height: 3),
                Wrap(
                  spacing: 13,
                  runSpacing: 4,
                  children: [
                    Text(
                      [
                        p.reel ? t.igReel : t.igPlainPost,
                        if (p.at case final at?) stampOf(context, at),
                      ].join(' · '),
                      style: boxQuiet(12),
                    ),
                    if (p.likes case final n?)
                      count(AppIcons.likes, n, t.igLikes(n)),
                    if (p.comments case final n?)
                      count(AppIcons.comments, n, t.igComments(n)),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- Database

Widget _databaseMark(String server) => server.toLowerCase().contains('supabase')
    ? const ServiceMark(logos: [ServiceLogo.supabase], size: 34)
    : const _IconTile(AppIcons.database);

class _Migration extends StatelessWidget {
  const _Migration(this.migration);
  final DbMigration migration;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final m = migration;
    final hidden = m.total - m.changes.length;
    return ToolBoxFrame(
      name: '${ServiceLogo.supabase.label} · ${t.abxDatabase}',
      mark: _databaseMark('supabase'),
      headline: m.name,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BoxLines(
            first: 6,
            children: [for (final c in m.changes) _ChangeLine(c)],
          ),
          if (hidden > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
              child: Text(t.abxDbMore(hidden), style: boxQuiet()),
            ),
          if (m.losesData)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
              child: BoxFact(
                AppIcons.warning,
                t.abxDbLoses,
                color: HudTheme.amber,
                maxLines: 3,
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 13),
            child: Text(t.abxDbApply, style: boxQuiet()),
          ),
        ],
      ),
    );
  }
}

class _ChangeLine extends StatelessWidget {
  const _ChangeLine(this.change);
  final SqlChange change;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final c = change;
    final (sign, tone) = switch (c.does) {
      SqlDoes.add => (AppIcons.add, HudTheme.ok),
      SqlDoes.change || SqlDoes.data => (AppIcons.edit, HudTheme.amber),
      SqlDoes.remove => (AppIcons.delete, HudTheme.danger),
      SqlDoes.protect => (AppIcons.shieldCheck, HudTheme.violetSoft),
    };
    final facts = [
      t.abxDbWhat(c.what),
      if (c.of case final table?) t.abxDbOf(table),
      if (c.count case final n?) t.abxDbColumns(n),
    ].join(' · ');
    return Semantics(
      label: '${t.abxDbDoes(c.does.name)} ${c.name}, $facts',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Row(
          children: [
            Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                color: tone.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(sign, size: 14, color: tone),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    c.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: boxTitle.copyWith(fontSize: 13.5),
                  ),
                  Text(facts, style: boxQuiet(12)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// --------------------------------------------------------------------- Web

class _HitLine extends StatelessWidget {
  const _HitLine(this.hit);
  final WebHit hit;

  @override
  Widget build(BuildContext context) => BoxTap(
    link: hit.url,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        BoxInitial(hit.site, size: 26),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                hit.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: boxTitle.copyWith(fontSize: 13.5),
              ),
              Text(
                hit.site,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: boxQuiet(12).copyWith(color: HudTheme.violetSoft),
              ),
              if (hit.about case final a?)
                Text(
                  a,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: boxQuiet(12),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}
