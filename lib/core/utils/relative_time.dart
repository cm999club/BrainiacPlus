/// The words of [formatRelativeTime]: Italian by default. Pure Dart on
/// purpose: the MCP server (`tool/brainiac_mcp_server.dart`, built with
/// `dart compile exe`) reaches this file, and `AppLocalizations` would
/// bring Flutter in. A widget passes `relativeWordsOf(context.l10n)`
/// (`core/l10n/l10n.dart`).
class RelativeWords {
  const RelativeWords({
    this.now = 'ora',
    this.minutes = _minutes,
    this.hours = _hours,
    this.days = _days,
  });

  final String now;
  final String Function(int n) minutes;
  final String Function(int n) hours;
  final String Function(int n) days;

  static String _minutes(int n) => '$n min fa';
  static String _hours(int n) => '$n h fa';
  static String _days(int n) => '$n g fa';
}

/// «ora», «5 min fa», «3 h fa», «2 g fa», poi la data: quanto tempo fa,
/// breve. Una sola funzione per tutte le liste dell'app, così la stessa
/// distanza non si legge in due modi su due schermate.
String formatRelativeTime(
  DateTime when, {
  DateTime? now,
  RelativeWords words = const RelativeWords(),
}) {
  final current = now ?? DateTime.now();
  final diff = current.difference(when);
  if (diff.isNegative || diff.inMinutes < 1) return words.now;
  if (diff.inMinutes < 60) return words.minutes(diff.inMinutes);
  if (diff.inHours < 24) return words.hours(diff.inHours);
  if (diff.inDays < 7) return words.days(diff.inDays);
  return '${when.day}/${when.month}/${when.year}';
}
