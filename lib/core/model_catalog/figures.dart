/// The numbers of the IMMAGINI rows, in the app's units: sizes are GiB
/// written «GB» with a decimal comma (as `ModelSuggestionsService.formatGb`),
/// the source's decimal gigabytes only where the source is quoted.
///
/// Pure Dart, no locale to initialise: the month names are a const list.
library;

import 'dart:math' as math;

/// One binary gigabyte.
const gib = 1073741824;

String _comma(double value) => value.toStringAsFixed(1).replaceAll('.', ',');

/// A model's size: one decimal under 10 GB, an integer from 10.
String sizeGb(int bytes) {
  final gb = bytes / gib;
  return gb >= 10 ? gb.round().toString() : _comma(gb);
}

/// VRAM, always with one decimal («31,9», «22,2»).
String vramGb(int bytes) => _comma(bytes / gib);

/// [value] rounded down to one decimal, with a comma.
String _commaDown(double value) =>
    ((value * 10).floor() / 10).toStringAsFixed(1).replaceAll('.', ',');

/// Free space, as [sizeGb] but rounded down: a figure rounded up would
/// promise room the disk does not have («18,9» is «18», not «19»).
String freeGb(int bytes) {
  final gb = bytes / gib;
  return gb >= 10 ? gb.floor().toString() : _commaDown(gb);
}

/// Free disk: «1,8 TB» from one TiB, else as [freeGb] with « GB»; both
/// rounded down.
String diskGb(int bytes) => bytes >= 1024 * gib
    ? '${_commaDown(bytes / (1024 * gib))} TB'
    : '${freeGb(bytes)} GB';

/// RAM, as an integer («121»).
String ramGb(int bytes) => (bytes / gib).round().toString();

/// The source's figure: billions of bytes, one decimal («3,3»).
String decimalGb(int bytes) => _comma(bytes / 1e9);

/// How long is left, in words: «meno di un minuto», «circa 3 min»,
/// «circa 2 h» (rounded, at least 1).
String etaWords(Duration left) {
  if (left.inSeconds < 60) return 'meno di un minuto';
  final minutes = (left.inMilliseconds / Duration.millisecondsPerMinute)
      .round();
  if (minutes < 60) return 'circa ${math.max(1, minutes)} min';
  final hours = (left.inMilliseconds / Duration.millisecondsPerHour).round();
  return 'circa ${math.max(1, hours)} h';
}

/// A download's line: «2,1 di 5,8 GB · 36 % · circa 1 min».
///
/// The percent is floored (100 % only at the end). The time left paces
/// only the bytes that came in [elapsed]: [base] of [done] were on the
/// disk already (a resumed `.part`, a file in place, what Ollama kept),
/// and counting them would make a resume look many times faster. None
/// before 3 seconds or before a new byte, when the rate means nothing yet.
/// Without a total, only what arrived: «2,1 GB».
String progressLine({
  required int done,
  int? total,
  required Duration elapsed,
  int base = 0,
}) {
  if (total == null || total <= 0) return '${sizeGb(done)} GB';
  final percent = (done * 100 ~/ total).clamp(0, 100);
  final head = '${sizeGb(done)} di ${sizeGb(total)} GB · $percent %';
  final brought = done - base;
  if (brought <= 0 || elapsed < const Duration(seconds: 3)) return head;
  final perMicrosecond = brought / elapsed.inMicroseconds;
  final left = math.max(0, total - done);
  final eta = Duration(microseconds: (left / perMicrosecond).round());
  return '$head · ${etaWords(eta)}';
}

const _months = [
  'gennaio',
  'febbraio',
  'marzo',
  'aprile',
  'maggio',
  'giugno',
  'luglio',
  'agosto',
  'settembre',
  'ottobre',
  'novembre',
  'dicembre',
];

/// '2026-11-20' → «20 novembre 2026»; anything else comes back as it was.
String checkedOnIt(String iso) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(iso);
  if (m == null) return iso;
  final month = int.parse(m.group(2)!);
  if (month < 1 || month > 12) return iso;
  return '${int.parse(m.group(3)!)} ${_months[month - 1]} ${m.group(1)}';
}

/// The day of [d] and its month, without the year: «23 novembre».
String dayMonthIt(DateTime d) => '${d.day} ${_months[d.month - 1]}';
