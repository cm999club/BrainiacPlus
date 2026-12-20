/// Shared look of the project history: colours from [HudTheme] only.
library;

import 'package:material_ui/material_ui.dart';

import '../../../../core/git_history/ai_context.dart';
import '../../../../core/git_history/history_log.dart';
import '../../widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The six lane colours, in the order lanes are born.
const List<Color> kLanePalette = [
  HudTheme.violetSoft,
  HudTheme.ok,
  HudTheme.accent,
  HudTheme.amber,
  HudTheme.indigo,
  HudTheme.accentGlow,
];

Color laneColor(int i) => kLanePalette[i % kLanePalette.length];

const Color kText = Colors.white;
final Color kTextDim = Colors.white.withValues(alpha: 0.62);
final Color kTextFaint = Colors.white.withValues(alpha: 0.42);
final Color kLine = Colors.white.withValues(alpha: 0.08);
final Color kSurface = HudTheme.panel.withValues(alpha: 0.85);

Color riskColor(Risk r) => switch (r) {
  Risk.low => HudTheme.ok,
  Risk.medium => HudTheme.amber,
  Risk.high => HudTheme.danger,
  Risk.unknown => Colors.white.withValues(alpha: 0.4),
};

String riskLabel(Risk r, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  return switch (r) {
    Risk.low => t.historyRiskLow,
    Risk.medium => t.historyRiskMedium,
    Risk.high => t.historyRiskHigh,
    Risk.unknown => '',
  };
}

/// The time on a row: the hour for today and yesterday, the weekday this
/// week, the date before.
String rowTime(DateTime when, DateTime now, [AppLocalizations? l10n]) {
  String hm() =>
      '${when.hour.toString().padLeft(2, '0')}:'
      '${when.minute.toString().padLeft(2, '0')}';
  return switch (dayBucket(when, now)) {
    DayBucket.today || DayBucket.yesterday => hm(),
    DayBucket.thisWeek => (l10n ?? italianL10n).historyWeekdays.split(
      ',',
    )[when.weekday - 1],
    DayBucket.earlier => '${when.day}/${when.month}/${when.year % 100}',
  };
}

/// «2 h fa», «5 g fa», «adesso».
String ago(DateTime when, DateTime now, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  final d = now.difference(when);
  if (d.inMinutes < 1) return t.historyAgoNow;
  if (d.inHours < 1) return t.historyAgoMinutes('${d.inMinutes}');
  if (d.inDays < 1) return t.historyAgoHours('${d.inHours}');
  return t.historyAgoDays('${d.inDays}');
}

/// A small rounded chip: refs, tags, HEAD.
class RefChip extends StatelessWidget {
  const RefChip(this.label, {super.key, this.color});
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c =
        color ??
        (label == 'HEAD'
            ? HudTheme.accent
            : label.startsWith('tag: ')
            ? HudTheme.violetSoft
            : label.startsWith('origin/')
            ? HudTheme.indigo
            : HudTheme.ok);
    return Container(
      margin: const EdgeInsets.only(left: 6),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label.startsWith('tag: ') ? label.substring(5) : label,
        style: TextStyle(color: c, fontSize: 11, fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// ✦ for the agent, the initial for a person; the tooltip says who.
class AuthorBadge extends StatelessWidget {
  const AuthorBadge(this.commit, {super.key, this.size = 20});
  final HistoryCommit commit;
  final double size;

  @override
  Widget build(BuildContext context) {
    final agent = commit.byAgent;
    final name = commit.authorName.trim();
    return Tooltip(
      message: agent
          ? context.l10n.historyWrittenByAgent
          : context.l10n.historyWrittenBy(name),
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: (agent ? HudTheme.accent : HudTheme.indigo).withValues(
            alpha: 0.22,
          ),
        ),
        child: Text(
          agent ? '✦' : (name.isEmpty ? '?' : name[0].toUpperCase()),
          style: TextStyle(
            color: agent ? HudTheme.accent : HudTheme.violetSoft,
            fontSize: size * 0.55,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

/// The green/red bar of a file's added and removed lines.
class ChangeBar extends StatelessWidget {
  const ChangeBar({super.key, required this.added, required this.removed});
  final int? added;
  final int? removed;

  @override
  Widget build(BuildContext context) {
    final a = added ?? 0;
    final r = removed ?? 0;
    final total = a + r;
    const width = 64.0;
    if (added == null) {
      return Text(
        context.l10n.historyBinary,
        style: TextStyle(color: kTextFaint, fontSize: 11),
      );
    }
    final aw = total == 0 ? 0.0 : width * a / total;
    return Tooltip(
      message: '+$a −$r',
      child: SizedBox(
        width: width,
        height: 5,
        child: Row(
          children: [
            Container(
              width: aw,
              decoration: BoxDecoration(
                color: HudTheme.ok,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: total == 0 ? kLine : HudTheme.danger,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A full-width button of the detail panel.
class HistoryButton extends StatelessWidget {
  const HistoryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.primary = false,
    this.color,
    this.tooltip,
  });
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool primary;
  final Color? color;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final c = color ?? (primary ? HudTheme.accent : Colors.white);
    final child = Row(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 15), const SizedBox(width: 8)],
        Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
      ],
    );
    final button = primary
        ? FilledButton(
            onPressed: onPressed,
            style: FilledButton.styleFrom(
              backgroundColor: c,
              foregroundColor: HudTheme.background,
              minimumSize: const Size.fromHeight(40),
            ),
            child: child,
          )
        : OutlinedButton(
            onPressed: onPressed,
            style: OutlinedButton.styleFrom(
              foregroundColor: c,
              side: BorderSide(color: c.withValues(alpha: 0.35)),
              minimumSize: const Size.fromHeight(40),
            ),
            child: child,
          );
    return tooltip == null ? button : Tooltip(message: tooltip!, child: button);
  }
}
