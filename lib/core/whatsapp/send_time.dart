/// When a scheduled WhatsApp message goes out, from the person's words
/// (Italian or English), without a model: «domani alle 9», «oggi alle
/// 18:30», «lunedì alle 8», «tra 20 minuti», «in 2 hours», «24/12 alle 10»,
/// «2026-12-24 10:00». Anything else is null: the card then never shows a
/// guessed time. A time already past today moves nothing: it is refused by
/// the caller, never pushed to tomorrow silently.
DateTime? parseSendTime(String text, {required DateTime now}) {
  final s = text.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  if (s.isEmpty) return null;

  // «tra 20 minuti», «fra 2 ore», «in 3 hours».
  final rel = RegExp(
    r'^(?:tra|fra|in) (\d{1,4}) ?(minuti|minuto|min|minutes|minute|ore|ora|hours|hour|h)$',
  ).firstMatch(s);
  if (rel != null) {
    final n = int.parse(rel.group(1)!);
    final unit = rel.group(2)!;
    final minutes = unit.startsWith('m') ? n : n * 60;
    if (minutes <= 0 || minutes > 60 * 24 * 60) return null;
    return now.add(Duration(minutes: minutes));
  }

  // ISO: 2026-12-24 10:00 (or with a T).
  final iso = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})[ t](\d{1,2})[:.](\d{2})$',
  ).firstMatch(s);
  if (iso != null) {
    return _at(
      int.parse(iso.group(1)!),
      int.parse(iso.group(2)!),
      int.parse(iso.group(3)!),
      iso.group(4)!,
      iso.group(5),
    );
  }

  // The time part: «alle 9», «alle 18:30», «at 9», «at 6:30pm», «ore 9».
  final timeRe = RegExp(
    r'(?:alle|all\x27|ore|at) ?(\d{1,2})(?:[:.](\d{2}))? ?(am|pm)?$',
  );
  final tm = timeRe.firstMatch(s);
  if (tm == null) return null;
  var hour = int.parse(tm.group(1)!);
  final ampm = tm.group(3);
  if (ampm != null) {
    if (hour < 1 || hour > 12) return null;
    hour = hour % 12 + (ampm == 'pm' ? 12 : 0);
  }
  final minute = tm.group(2);
  final day = s.substring(0, tm.start).trim();

  DateTime? base;
  const today = {'', 'oggi', 'today', 'stasera', 'tonight'};
  const tomorrow = {'domani', 'tomorrow'};
  const afterTomorrow = {'dopodomani'};
  if (today.contains(day)) {
    base = now;
  } else if (tomorrow.contains(day)) {
    base = now.add(const Duration(days: 1));
  } else if (afterTomorrow.contains(day)) {
    base = now.add(const Duration(days: 2));
  } else if (_weekdays[day.replaceFirst(RegExp(r'^(?:il |next |on )'), '')]
      case final wd?) {
    var add = (wd - now.weekday) % 7;
    if (add == 0) add = 7;
    base = now.add(Duration(days: add));
  } else {
    final dm = RegExp(
      r'^(\d{1,2})[/.](\d{1,2})(?:[/.](\d{2,4}))?$',
    ).firstMatch(day);
    if (dm == null) return null;
    var year = dm.group(3) == null ? now.year : int.parse(dm.group(3)!);
    if (year < 100) year += 2000;
    final d = _at(
      year,
      int.parse(dm.group(2)!),
      int.parse(dm.group(1)!),
      '$hour',
      minute,
    );
    // «24/12» already gone this year is next year's.
    if (d != null && dm.group(3) == null && d.isBefore(now)) {
      return _at(year + 1, d.month, d.day, '$hour', minute);
    }
    return d;
  }
  return _at(base.year, base.month, base.day, '$hour', minute);
}

DateTime? _at(int y, int mo, int d, String h, String? mi) {
  final hour = int.parse(h);
  final minute = mi == null ? 0 : int.parse(mi);
  if (hour > 23 || minute > 59 || mo < 1 || mo > 12 || d < 1 || d > 31) {
    return null;
  }
  final t = DateTime(y, mo, d, hour, minute);
  // 31/02 rolls over in DateTime: not a date.
  if (t.month != mo || t.day != d) return null;
  return t;
}

const _weekdays = {
  'lunedì': 1,
  'lunedi': 1,
  'monday': 1,
  'martedì': 2,
  'martedi': 2,
  'tuesday': 2,
  'mercoledì': 3,
  'mercoledi': 3,
  'wednesday': 3,
  'giovedì': 4,
  'giovedi': 4,
  'thursday': 4,
  'venerdì': 5,
  'venerdi': 5,
  'friday': 5,
  'sabato': 6,
  'saturday': 6,
  'domenica': 7,
  'sunday': 7,
};
