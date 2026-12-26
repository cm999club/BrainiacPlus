import 'package:material_ui/material_ui.dart';

import '../../../../core/google/google_product.dart';
import '../../../../core/l10n/l10n.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../google_parts.dart';
import 'google_box_parts.dart';
import 'google_box_table.dart';
import 'google_result.dart';

/// What a Google service answered, drawn the way that service's things
/// look: days for an agenda, senders for the mail, a grid for a sheet.
class GoogleResultBox extends StatelessWidget {
  const GoogleResultBox({
    super.key,
    required this.source,
    required this.result,
  });

  final GoogleSource source;
  final GoogleResult result;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    Widget frame(
      String headline,
      Widget? child, {
      GoogleProduct? product,
      (IconData, Color)? status,
      Uri? link,
    }) => GoogleBoxFrame(
      source: source,
      headline: headline,
      link: link ?? result.link,
      more: result.more,
      product: product,
      status: status,
      child: child,
    );

    return switch (result) {
      final GoogleEvents r => frame(t.ggrEvents(r.events.length), _Agenda(r)),
      final GoogleBusy r => frame(t.ggrAvailability, _Busy(r)),
      final GoogleMails r => frame(
        r.subject == null
            ? t.ggrMails(r.mails.length)
            : r.subject!.isEmpty
            ? t.ggrNoSubject
            : r.subject!,
        BoxLines(
          children: [
            for (final m in r.mails) _MailLine(m, thread: r.subject != null),
          ],
        ),
      ),
      final GoogleLetter r => frame(
        r.mail.subject ?? t.ggrNoSubject,
        _Letter(r.mail),
      ),
      final GoogleFiles r => frame(
        t.ggrFiles(r.files.length),
        BoxLines(children: [for (final f in r.files) _FileLine(f)]),
      ),
      final GoogleDocument r => frame(
        r.name,
        r.text.isEmpty ? null : _Paper(r.text),
        product: googleFileProduct(r.kind),
      ),
      final GoogleTable r => frame(
        r.title ??
            (r.columns.first == '@who'
                ? t.ggrAnswers(r.total ?? r.rows.length)
                : t.ggrRows(r.total ?? r.rows.length)),
        GoogleGrid(r),
      ),
      final GoogleDeck r => frame(
        r.title.isEmpty ? t.ggrNoTitle : r.title,
        _Deck(r),
      ),
      final GoogleForm r => frame(r.title, _Form(r)),
      final GoogleTasks r => frame(
        _tasksHeadline(t, r.tasks),
        BoxLines(first: 8, children: [for (final x in r.tasks) _TaskLine(x)]),
      ),
      final GooglePeople r => frame(
        t.ggrContacts(r.people.length),
        BoxLines(children: [for (final p in r.people) _PersonLine(p)]),
      ),
      final GoogleDone r => _done(context, r, frame),
      final GooglePlaces r => frame(
        t.ggrPlaces(r.places.length),
        BoxLines(
          children: [
            for (final (i, p) in r.places.indexed) _PlaceLine(i + 1, p),
          ],
        ),
      ),
      final GoogleRoutes r => frame(
        r.to == null ? t.ggrRoute : t.ggrRouteTo(r.to!),
        _Routes(r),
      ),
      final GoogleWeather r => frame(r.place ?? t.ggrWeather, _Weather(r)),
      final GoogleRun r => frame(
        r.error == null ? t.ggrRunOk : t.ggrRunFailed,
        _Run(r),
        status: r.error == null ? null : (AppIcons.warning, HudTheme.amber),
      ),
      final GoogleRows r => frame(
        t.ggrResults(r.rows.length),
        BoxLines(
          children: [
            for (final row in r.rows)
              BoxTap(link: row.link, child: _TwoLines(row.title, row.detail)),
          ],
        ),
      ),
    };
  }

  static String _tasksHeadline(AppLocalizations t, List<GoogleTask> tasks) {
    final open = tasks.where((x) => !x.done).length;
    return open == 0 ? t.ggrTasksAllDone : t.ggrTasksOpen(open);
  }

  Widget _done(
    BuildContext context,
    GoogleDone r,
    Widget Function(
      String headline,
      Widget? child, {
      GoogleProduct? product,
      (IconData, Color)? status,
      Uri? link,
    })
    frame,
  ) {
    final t = context.l10n;
    final when = switch (r.start) {
      final s? => _span(context, s, r.end),
      null => null,
    };
    final lines = [?r.title, ?when, ?r.detail];
    return frame(
      switch (r.change) {
        GoogleChange.created => t.ggrDoneCreated,
        GoogleChange.changed => t.ggrDoneChanged,
        GoogleChange.deleted => t.ggrDoneDeleted,
        GoogleChange.sent => t.ggrDoneSent,
        GoogleChange.draft => t.ggrDoneDraft,
        GoogleChange.shared => t.ggrDoneShared,
        GoogleChange.copied => t.ggrDoneCopied,
        GoogleChange.saved => t.ggrDoneSaved,
        GoogleChange.started => t.ggrDoneStarted,
        GoogleChange.stopped => t.ggrDoneStopped,
      },
      lines.isEmpty
          ? null
          : Padding(
              padding: const EdgeInsets.fromLTRB(14, 11, 14, 13),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (i, line) in lines.indexed)
                    Text(
                      line,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: i == 0 && r.title != null ? boxTitle : boxQuiet(),
                    ),
                ],
              ),
            ),
      status: (AppIcons.check, HudTheme.ok),
    );
  }
}

/// «dom 27 dic, 11:00 – 12:30».
String _span(BuildContext context, GoogleMoment start, GoogleMoment? end) {
  final day = dayOf(context, start.day);
  if (start.allDay) return day;
  return '$day, ${_hours(context, start, end)}';
}

String _hours(BuildContext context, GoogleMoment start, GoogleMoment? end) {
  final from = clockOf(context, start.hour!, start.minute!);
  if (end == null || end.allDay) return from;
  final to = clockOf(context, end.hour!, end.minute!);
  return end.day == start.day
      ? '$from – $to'
      : '$from – ${longDay(context, end.day)}, $to';
}

class _TwoLines extends StatelessWidget {
  const _TwoLines(this.title, this.detail);
  final String title;
  final String? detail;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: boxTitle.copyWith(fontSize: 13.5),
      ),
      if (detail case final d?)
        Text(
          d,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: boxQuiet(12),
        ),
    ],
  );
}

// ---------------------------------------------------------------- Calendar

class _Agenda extends StatelessWidget {
  const _Agenda(this.result);
  final GoogleEvents result;

  @override
  Widget build(BuildContext context) {
    final events = result.events;
    // The zone is worth a word only when the clocks are not the same one.
    final zones = {for (final e in events) ?e.start.zone};
    return BoxLines(
      children: [
        for (final (i, e) in events.indexed)
          _EventLine(
            e,
            newDay: i == 0 || events[i - 1].start.day != e.start.day,
            showZone: zones.length > 1,
          ),
      ],
    );
  }
}

class _EventLine extends StatelessWidget {
  const _EventLine(this.event, {required this.newDay, required this.showZone});

  final GoogleEvent event;
  final bool newDay;
  final bool showZone;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final e = event;
    final start = e.start;
    final time = start.allDay
        ? e.lastDay == start.day
              ? t.ggrAllDay
              : '${longDay(context, start.day)} – ${longDay(context, e.lastDay)}'
        : _hours(context, start, e.end);
    final zone = showZone ? start.zone : null;
    return BoxTap(
      link: e.link,
      padding: EdgeInsets.fromLTRB(14, newDay ? 10 : 4, 14, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 52,
            child: newDay ? _DayTile(start.day) : const SizedBox(),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 9, 10, 10),
              decoration: BoxDecoration(
                color: HudTheme.violetSoft.withValues(
                  alpha: e.cancelled ? 0.05 : 0.12,
                ),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    e.title.isEmpty ? t.ggrNoTitle : e.title,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: boxTitle.copyWith(
                      decoration: e.cancelled
                          ? TextDecoration.lineThrough
                          : null,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [time, ?zone, if (e.cancelled) t.ggrCancelled].join(' · '),
                    style: boxQuiet().copyWith(
                      color: Colors.white.withValues(alpha: 0.85),
                    ),
                  ),
                  if (e.place case final p?) ...[
                    const SizedBox(height: 4),
                    BoxFact(AppIcons.mapPin, p, maxLines: 2),
                  ],
                  if (e.guests > 1) ...[
                    const SizedBox(height: 4),
                    BoxFact(AppIcons.people, t.ggrGuests(e.guests)),
                  ],
                  if (e.meet case final url? when !e.cancelled) ...[
                    const SizedBox(height: 9),
                    BoxButton(
                      url: url,
                      label: t.ggrJoinMeet,
                      icon: AppIcons.videoCall,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The day as a calendar page: «dom 27 dic», with today and tomorrow named.
class _DayTile extends StatelessWidget {
  const _DayTile(this.day);
  final DateTime day;

  @override
  Widget build(BuildContext context) {
    final words = dayOf(context, day);
    final plain = longDay(context, day);
    // «dom 27 dic»: the week day is what comes before the number.
    final week = RegExp(r'^\p{L}+', unicode: true).stringMatch(plain) ?? '';
    return Semantics(
      label: words,
      excludeSemantics: true,
      child: Column(
        children: [
          Text(
            words == plain ? week : words,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: boxQuiet(11).copyWith(color: HudTheme.violetSoft),
          ),
          Text(
            '${day.day}',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 24,
              height: 1.15,
              fontWeight: FontWeight.w600,
            ),
          ),
          Text(
            MaterialLocalizations.of(
              context,
            ).formatShortMonthDay(day).replaceAll(RegExp(r'[\d\s.,]'), ''),
            maxLines: 1,
            style: boxQuiet(11),
          ),
        ],
      ),
    );
  }
}

class _Busy extends StatelessWidget {
  const _Busy(this.result);
  final GoogleBusy result;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return BoxLines(
      children: [
        for (final c in result.calendars)
          BoxTap(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (result.calendars.length > 1 || c.busy.isEmpty)
                  _TwoLines(
                    c.name == 'primary' ? t.ggrYourCalendar : c.name,
                    null,
                  ),
                if (c.busy.isEmpty)
                  BoxFact(AppIcons.check, t.ggrFree, color: HudTheme.ok)
                else
                  for (final (from, to) in c.busy.take(12))
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: BoxFact(
                        AppIcons.clock,
                        '${t.ggrBusy} · ${_span(context, from, to)}',
                      ),
                    ),
              ],
            ),
          ),
      ],
    );
  }
}

// ------------------------------------------------------------------- Gmail

/// The name of a mail header, without the address when there is one.
String _who(String? header) {
  final raw = (header ?? '').trim();
  final m = RegExp(r'^"?(.*?)"?\s*<([^>]+)>$').firstMatch(raw);
  final name = m?.group(1)?.trim() ?? '';
  return name.isNotEmpty ? name : m?.group(2) ?? raw;
}

class _MailLine extends StatelessWidget {
  const _MailLine(this.mail, {required this.thread});
  final GoogleMail mail;
  final bool thread;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final who = _who(mail.from);
    return BoxTap(
      link: mail.link,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          BoxInitial(who),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        who,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: boxTitle.copyWith(fontSize: 13.5),
                      ),
                    ),
                    if (mail.date case final d?)
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Text(stampOf(context, d), style: boxQuiet(11.5)),
                      ),
                    if (mail.unread)
                      Semantics(
                        label: t.ggrUnread,
                        child: Container(
                          key: const ValueKey('ggr.unread'),
                          margin: const EdgeInsets.only(left: 8),
                          width: 8,
                          height: 8,
                          decoration: const BoxDecoration(
                            color: HudTheme.violetSoft,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                  ],
                ),
                if (!thread)
                  Text(
                    mail.subject ?? t.ggrNoSubject,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, height: 1.4),
                  ),
                if (mail.text case final s? when s.isNotEmpty)
                  Text(
                    s.replaceAll('\n', ' '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: boxQuiet(12),
                  ),
                if (mail.attachments.isNotEmpty) _Clips(mail.attachments),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Clips extends StatelessWidget {
  const _Clips(this.files);
  final List<({String name, String size})> files;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Wrap(
      spacing: 14,
      runSpacing: 4,
      children: [
        for (final f in files)
          BoxFact(AppIcons.attached, '${f.name} · ${f.size}'),
      ],
    ),
  );
}

class _Letter extends StatelessWidget {
  const _Letter(this.mail);
  final GoogleMail mail;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final who = _who(mail.from);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              BoxInitial(who),
              const SizedBox(width: 11),
              Expanded(
                child: _TwoLines(
                  who,
                  mail.to == null ? null : t.ggrMailTo(_who(mail.to)),
                ),
              ),
              if (mail.date case final d?)
                Text(stampOf(context, d), style: boxQuiet(11.5)),
            ],
          ),
          if (mail.text case final s? when s.isNotEmpty) ...[
            const SizedBox(height: 11),
            Text(
              s,
              maxLines: 8,
              overflow: TextOverflow.ellipsis,
              style: boxQuiet(
                13,
              ).copyWith(color: Colors.white.withValues(alpha: 0.85)),
            ),
          ],
          if (mail.attachments.isNotEmpty) _Clips(mail.attachments),
        ],
      ),
    );
  }
}

// ------------------------------------------------- Drive, Docs and Slides

/// The app a file belongs to; none for what is not Google's own format.
GoogleProduct? googleFileProduct(GoogleFileKind kind) => switch (kind) {
  GoogleFileKind.doc => GoogleProduct.docs,
  GoogleFileKind.sheet => GoogleProduct.sheets,
  GoogleFileKind.slides => GoogleProduct.slides,
  GoogleFileKind.form => GoogleProduct.forms,
  _ => null,
};

IconData googleFileIcon(GoogleFileKind kind) => switch (kind) {
  GoogleFileKind.folder => AppIcons.folder,
  GoogleFileKind.pdf ||
  GoogleFileKind.doc ||
  GoogleFileKind.sheet ||
  GoogleFileKind.slides ||
  GoogleFileKind.form => AppIcons.fileText,
  GoogleFileKind.image => AppIcons.fileImage,
  GoogleFileKind.video => AppIcons.fileVideo,
  GoogleFileKind.audio => AppIcons.fileAudio,
  GoogleFileKind.other => AppIcons.file,
};

Color _fileInk(GoogleFileKind kind) => switch (kind) {
  GoogleFileKind.folder => Colors.white.withValues(alpha: 0.75),
  GoogleFileKind.pdf => const Color(0xFFFCA5A5),
  _ => HudTheme.violetSoft,
};

class _FileLine extends StatelessWidget {
  const _FileLine(this.file);
  final GoogleFile file;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final facts = [
      if (file.modified case final d?) stampOf(context, d),
      if (file.bytes case final b?) sizeOf(b),
      if (file.shared) t.ggrAnyoneWithLink,
    ];
    return BoxTap(
      link: file.link,
      child: Row(
        children: [
          if (googleFileProduct(file.kind) case final app?)
            GoogleArt.product(app, size: 34)
          else
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: _fileInk(file.kind).withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(
                googleFileIcon(file.kind),
                size: 17,
                color: _fileInk(file.kind),
              ),
            ),
          const SizedBox(width: 11),
          Expanded(
            child: _TwoLines(
              file.name,
              facts.isEmpty ? null : facts.join(' · '),
            ),
          ),
        ],
      ),
    );
  }
}

/// How a document begins.
class _Paper extends StatelessWidget {
  const _Paper(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 11, 14, 13),
    child: Text(
      text,
      maxLines: 7,
      overflow: TextOverflow.ellipsis,
      style: boxQuiet(13).copyWith(color: Colors.white.withValues(alpha: 0.82)),
    ),
  );
}

class _Deck extends StatelessWidget {
  const _Deck(this.deck);
  final GoogleDeck deck;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(t.ggrSlides(deck.total), style: boxQuiet()),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, box) {
              final across = (box.maxWidth / 170).floor().clamp(2, 5);
              final width = (box.maxWidth - 10 * (across - 1)) / across;
              return Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final s in deck.slides.take(across * 3))
                    Container(
                      width: width,
                      height: width * 9 / 16,
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.07),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.12),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${s.number}',
                            style: boxQuiet(
                              10.5,
                            ).copyWith(color: HudTheme.violetSoft, height: 1.2),
                          ),
                          Expanded(
                            child: Text(
                              s.title ?? t.ggrNoTitle,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                height: 1.25,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _Form extends StatelessWidget {
  const _Form(this.form);
  final GoogleForm form;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (form.description case final d?)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 11, 14, 0),
            child: Text(
              d,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: boxQuiet(),
            ),
          ),
        BoxLines(
          children: [
            for (final (i, q) in form.questions.indexed)
              BoxTap(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 6,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 26,
                      child: Text(
                        '${i + 1}',
                        style: boxQuiet(
                          13,
                        ).copyWith(color: HudTheme.violetSoft),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        q.title,
                        style: const TextStyle(fontSize: 13, height: 1.45),
                      ),
                    ),
                    if (q.required)
                      Padding(
                        padding: const EdgeInsets.only(left: 8, top: 1),
                        child: Text(t.ggrRequired, style: boxQuiet(11.5)),
                      ),
                  ],
                ),
              ),
          ],
        ),
        if (form.answerLink case final url?)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 13),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: BoxButton(
                url: url,
                label: t.ggrFillForm,
                icon: AppIcons.externalLink,
              ),
            ),
          ),
      ],
    );
  }
}

// ----------------------------------------------------- Tasks and Contacts

class _TaskLine extends StatelessWidget {
  const _TaskLine(this.task);
  final GoogleTask task;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final today = DateTime.now();
    final late =
        !task.done &&
        (task.due?.isBefore(DateTime(today.year, today.month, today.day)) ??
            false);
    return BoxTap(
      padding: EdgeInsets.fromLTRB(task.sub ? 42 : 14, 7, 14, 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            label: task.done ? t.ggrTaskDone : t.ggrTaskOpen,
            child: Icon(
              task.done ? AppIcons.checkCircle : AppIcons.circle,
              size: 18,
              color: task.done
                  ? HudTheme.ok
                  : Colors.white.withValues(alpha: 0.5),
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  task.title.isEmpty ? t.ggrNoTitle : task.title,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.35,
                    color: Colors.white.withValues(alpha: task.done ? 0.6 : 1),
                    decoration: task.done ? TextDecoration.lineThrough : null,
                  ),
                ),
                if (task.due case final d?)
                  Text(
                    late
                        ? t.ggrLate(dayOf(context, d))
                        : t.ggrDue(dayOf(context, d)),
                    style: boxQuiet(
                      12,
                    ).copyWith(color: late ? HudTheme.amber : null),
                  ),
                if (task.notes case final n?)
                  Text(
                    n,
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
}

class _PersonLine extends StatelessWidget {
  const _PersonLine(this.person);
  final GooglePerson person;

  @override
  Widget build(BuildContext context) => BoxTap(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        BoxInitial(person.name, size: 38),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(person.name, style: boxTitle),
              if (person.work case final w?)
                Text(
                  w
                      .replaceFirst(RegExp('^at '), '')
                      .replaceFirst(' at ', ' · '),
                  style: boxQuiet(12),
                ),
              for (final v in [...person.emails, ...person.phones])
                SelectableText(
                  v,
                  style: boxQuiet(
                    12.5,
                  ).copyWith(color: Colors.white.withValues(alpha: 0.85)),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

// -------------------------------------------------------------------- Maps

class _PlaceLine extends StatelessWidget {
  const _PlaceLine(this.number, this.place);
  final int number;
  final GooglePlace place;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final name = place.name;
    var about = place.about;
    // The sentence often opens with the name: once is enough.
    if (name != null && about != null && about.startsWith(name)) {
      about = about
          .substring(name.length)
          .replaceFirst(RegExp(r'^[\s:,.–-]+'), '');
    }
    return BoxTap(
      link: place.link,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: HudTheme.accent.withValues(alpha: 0.2),
              shape: BoxShape.circle,
            ),
            child: Text(
              '$number',
              style: const TextStyle(
                color: HudTheme.accentGlow,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name ?? t.ggrPlace(number), style: boxTitle),
                if (about != null && about.isNotEmpty)
                  Text(
                    about,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: boxQuiet(),
                  ),
              ],
            ),
          ),
          if (place.directions case final url?)
            BoxLink(url: url, tooltip: t.ggrDirections, icon: AppIcons.route),
        ],
      ),
    );
  }
}

class _Routes extends StatelessWidget {
  const _Routes(this.result);
  final GoogleRoutes result;

  static String _time(Duration d) {
    final h = d.inHours, m = (d.inSeconds % 3600 / 60).round();
    return h == 0 ? '$m min' : '$h h $m min';
  }

  static String _length(int meters) => meters < 1000
      ? '$meters m'
      : '${(meters / 1000).toStringAsFixed(meters < 10000 ? 1 : 0)} km';

  @override
  Widget build(BuildContext context) => BoxLines(
    first: 3,
    children: [
      if (result.from case final from?)
        BoxTap(
          child: BoxFact(AppIcons.mapPin, context.l10n.ggrRouteFrom(from)),
        ),
      for (final (i, r) in result.routes.indexed)
        BoxTap(
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.end,
            spacing: 10,
            children: [
              Text(
                _time(r.time),
                style: TextStyle(
                  fontSize: i == 0 ? 24 : 15,
                  height: 1.25,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(_length(r.meters), style: boxQuiet(13)),
            ],
          ),
        ),
    ],
  );
}

class _Weather extends StatelessWidget {
  const _Weather(this.w);
  final GoogleWeather w;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    String deg(double v) => '${v.round()}°${w.fahrenheit ? 'F' : ''}';
    final big = w.now ?? w.max!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                deg(big),
                style: const TextStyle(
                  fontSize: 40,
                  height: 1.1,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: _TwoLines(w.sky ?? '', switch ((w.max, w.min)) {
                  (final max?, final min?) => '${deg(min)} – ${deg(max)}',
                  _ => w.feels == null ? null : t.ggrFeels(deg(w.feels!)),
                }),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Wrap(
            spacing: 18,
            runSpacing: 6,
            children: [
              if (w.rain case final n?) BoxFact(AppIcons.rain, t.ggrRain(n)),
              if (w.humidity case final n?)
                BoxFact(AppIcons.humidity, t.ggrHumidity(n)),
              if (w.wind case final v?)
                BoxFact(AppIcons.windSpeed, t.ggrWind(v)),
            ],
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------- Colab

class _Run extends StatelessWidget {
  const _Run(this.run);
  final GoogleRun run;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (run.output.isNotEmpty)
          Container(
            constraints: const BoxConstraints(maxHeight: 240),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(10),
            ),
            child: SingleChildScrollView(
              // From the bottom: the last lines are the result.
              reverse: true,
              padding: const EdgeInsets.all(12),
              child: SelectableText(
                run.output,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12,
                  height: 1.5,
                  color: Color(0xFFE5E7EB),
                ),
              ),
            ),
          ),
        if (run.error case final e?)
          Padding(
            padding: EdgeInsets.fromLTRB(2, run.output.isEmpty ? 0 : 10, 2, 2),
            child: SelectableText(
              e,
              style: boxQuiet().copyWith(color: HudTheme.amber),
            ),
          ),
      ],
    ),
  );
}
