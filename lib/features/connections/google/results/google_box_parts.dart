import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/google/google_product.dart';
import '../../../../core/google/google_remote_mcp.dart';
import '../../../../core/google/google_workspace.dart';
import '../../../../core/l10n/l10n.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/colors.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../github_app_login.dart' show githubOpenUrlProvider;
import '../google_parts.dart';

/// The pieces the boxes share. They only draw: what is in them was read
/// before (`google_result.dart`).

/// Which Google service answered.
sealed class GoogleSource {
  const GoogleSource();

  /// The product's name, not translated.
  String get name;
  GoogleProduct get product;
}

class GoogleSuiteSource extends GoogleSource {
  const GoogleSuiteSource(this.service);
  final GoogleService service;

  @override
  String get name => switch (service) {
    GoogleService.gmail => 'Gmail',
    GoogleService.appscript => 'Apps Script',
    _ => 'Google ${service.label}',
  };

  @override
  GoogleProduct get product => GoogleProduct.ofService(service);
}

class GoogleHostedSource extends GoogleSource {
  const GoogleHostedSource(this.service);
  final GoogleRemoteService service;

  @override
  String get name => switch (service) {
    GoogleRemoteService.colab ||
    GoogleRemoteService.maps ||
    GoogleRemoteService.analytics => 'Google ${service.label}',
    GoogleRemoteService.developerDocs => 'Google Developers',
    _ => service.label,
  };

  @override
  GoogleProduct get product => GoogleProduct.ofRemote(service);
}

const boxTitle = TextStyle(
  color: Colors.white,
  fontSize: 14,
  fontWeight: FontWeight.w600,
  height: 1.35,
);

TextStyle boxQuiet([double size = 12.5]) => googleMuted(size);

/// The frame: who answered, what in one line, the content, and an honest
/// foot when something is missing.
class GoogleBoxFrame extends StatelessWidget {
  const GoogleBoxFrame({
    super.key,
    required this.source,
    required this.headline,
    required this.child,
    this.link,
    this.more = false,
    this.product,
    this.status,
  });

  final GoogleSource source;
  final String headline;
  final Uri? link;
  final bool more;

  /// In place of the service's own: Drive that hands over a sheet.
  final GoogleProduct? product;

  /// How it went, before the headline.
  final (IconData, Color)? status;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final light = Theme.of(context).brightness == Brightness.light;
    final night = AppTheme.darkTheme;
    return Semantics(
      container: true,
      label: '${source.name}: $headline',
      child: Theme(
        data: night,
        child: Material(
          // White text on both themes: with the light one the box brings
          // its own night.
          color: light
              ? AppColors.gradientDarkStart
              : Colors.white.withValues(alpha: 0.05),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
          ),
          clipBehavior: Clip.antiAlias,
          child: DefaultTextStyle.merge(
            style: const TextStyle(color: Colors.white),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
                  child: Row(
                    children: [
                      GoogleArt.product(product ?? source.product, size: 34),
                      const SizedBox(width: 11),
                      Expanded(
                        child: ExcludeSemantics(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(source.name, style: boxQuiet(11.5)),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (status case (final sign, final tone)) ...[
                                    Padding(
                                      padding: const EdgeInsets.only(top: 2),
                                      child: Icon(sign, size: 16, color: tone),
                                    ),
                                    const SizedBox(width: 6),
                                  ],
                                  Flexible(
                                    child: Text(
                                      headline,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: boxTitle.copyWith(fontSize: 15),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (link case final url?)
                        BoxLink(
                          url: url,
                          tooltip: t.ggrOpenIn(source.name),
                          icon: AppIcons.externalLink,
                        ),
                    ],
                  ),
                ),
                if (child case final body?) ...[
                  Divider(
                    height: 1,
                    thickness: 1,
                    color: Colors.white.withValues(alpha: 0.08),
                  ),
                  body,
                ],
                if (more)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
                    child: Text(t.ggrMore, style: boxQuiet(11.5)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// An icon that opens a page of Google.
class BoxLink extends ConsumerWidget {
  const BoxLink({
    super.key,
    required this.url,
    required this.tooltip,
    required this.icon,
  });

  final Uri url;
  final String tooltip;
  final IconData icon;

  @override
  Widget build(BuildContext context, WidgetRef ref) => IconButton(
    tooltip: tooltip,
    onPressed: () => unawaited(ref.read(githubOpenUrlProvider)(url)),
    icon: Icon(icon, size: 17, color: Colors.white.withValues(alpha: 0.7)),
  );
}

/// A small button with words that opens a page of Google.
class BoxButton extends ConsumerWidget {
  const BoxButton({
    super.key,
    required this.url,
    required this.label,
    required this.icon,
  });

  final Uri url;
  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context, WidgetRef ref) => OutlinedButton.icon(
    onPressed: () => unawaited(ref.read(githubOpenUrlProvider)(url)),
    style: OutlinedButton.styleFrom(
      foregroundColor: Colors.white,
      side: BorderSide(color: HudTheme.violetSoft.withValues(alpha: 0.5)),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      minimumSize: const Size(0, 34),
      textStyle: const TextStyle(fontFamily: 'Inter', fontSize: 12.5),
    ),
    icon: Icon(icon, size: 15, color: HudTheme.violetSoft),
    label: Text(label),
  );
}

/// A line of the box: opens [link] when it has one.
class BoxTap extends ConsumerWidget {
  const BoxTap({
    super.key,
    required this.child,
    this.link,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
  });

  final Uri? link;
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final body = Padding(padding: padding, child: child);
    final url = link;
    if (url == null) return body;
    return InkWell(
      hoverColor: Colors.white.withValues(alpha: 0.05),
      onTap: () => unawaited(ref.read(githubOpenUrlProvider)(url)),
      child: body,
    );
  }
}

/// The first [first] lines, and the rest on request.
class BoxLines extends StatefulWidget {
  const BoxLines({super.key, required this.children, this.first = 5});

  final List<Widget> children;
  final int first;

  @override
  State<BoxLines> createState() => _BoxLinesState();
}

class _BoxLinesState extends State<BoxLines> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    // One more line costs as much as the button that hides it.
    final fits = widget.children.length <= widget.first + 1;
    final shown = _all || fits
        ? widget.children
        : widget.children.sublist(0, widget.first);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ...shown,
          if (!fits)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: TextButton.icon(
                  onPressed: () => setState(() => _all = !_all),
                  style: TextButton.styleFrom(
                    foregroundColor: HudTheme.violetSoft,
                    textStyle: const TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 12.5,
                    ),
                  ),
                  icon: Icon(
                    _all ? AppIcons.chevronUp : AppIcons.chevronDown,
                    size: 15,
                  ),
                  label: Text(
                    _all
                        ? t.ggrShowLess
                        : t.ggrShowMore(widget.children.length - widget.first),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A round mark with the first letter of a person.
class BoxInitial extends StatelessWidget {
  const BoxInitial(this.name, {super.key, this.size = 34});

  final String name;
  final double size;

  static const _inks = [
    HudTheme.violetSoft,
    HudTheme.accentGlow,
    HudTheme.ok,
    Color(0xFF7DD3FC),
    Color(0xFFF9A8D4),
  ];

  @override
  Widget build(BuildContext context) {
    final letter = RegExp(r'[\p{L}\p{N}]', unicode: true).stringMatch(name);
    final ink = _inks[name.runes.fold(0, (a, r) => a + r) % _inks.length];
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: ink.withValues(alpha: 0.18),
          shape: BoxShape.circle,
        ),
        child: Text(
          (letter ?? '·').toUpperCase(),
          style: TextStyle(
            color: ink,
            fontSize: size * 0.42,
            fontWeight: FontWeight.w600,
            height: 1,
          ),
        ),
      ),
    );
  }
}

/// A fact with its icon: a place, a clip, a person.
class BoxFact extends StatelessWidget {
  const BoxFact(
    this.icon,
    this.text, {
    super.key,
    this.color,
    this.maxLines = 1,
  });

  final IconData icon;
  final String text;
  final Color? color;
  final int maxLines;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 2.5),
        child: Icon(
          icon,
          size: 13,
          color: color ?? Colors.white.withValues(alpha: 0.5),
        ),
      ),
      const SizedBox(width: 6),
      Flexible(
        child: Text(
          text,
          maxLines: maxLines,
          overflow: TextOverflow.ellipsis,
          style: boxQuiet(12).copyWith(color: color),
        ),
      ),
    ],
  );
}

// ------------------------------------------------------------------- Words

String clockOf(BuildContext context, int hour, int minute) =>
    MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay(hour: hour, minute: minute),
      alwaysUse24HourFormat:
          MediaQuery.maybeAlwaysUse24HourFormatOf(context) ?? false,
    );

int _daysFromToday(DateTime day) {
  final now = DateTime.now();
  return DateTime.utc(
    day.year,
    day.month,
    day.day,
  ).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
}

/// «Oggi», «Domani», or the day itself.
String dayOf(BuildContext context, DateTime day) =>
    switch (_daysFromToday(day)) {
      0 => context.l10n.ggrToday,
      1 => context.l10n.ggrTomorrow,
      _ => longDay(context, day),
    };

/// «dom 27 dic», with the year when it is not this one.
String longDay(BuildContext context, DateTime day) {
  final words = MaterialLocalizations.of(context);
  return day.year == DateTime.now().year
      ? words.formatMediumDate(day)
      : words.formatShortDate(day);
}

/// When something was written: the hour today, the day before that.
String stampOf(BuildContext context, DateTime when) => _daysFromToday(when) == 0
    ? clockOf(context, when.hour, when.minute)
    : longDay(context, when);

String sizeOf(int bytes) {
  if (bytes < 1000) return '$bytes B';
  var n = bytes / 1000, unit = 0;
  while (n >= 1000 && unit < 3) {
    n /= 1000;
    unit++;
  }
  return '${n.toStringAsFixed(n < 10 ? 1 : 0)} ${const ['KB', 'MB', 'GB', 'TB'][unit]}';
}
