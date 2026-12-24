/// How the consumption page writes its figures.
library;

import '../models/answer_stats.dart' show formatTokens;

String _decimal(double v, int digits) =>
    v.toStringAsFixed(digits).replaceAll('.', ',');

String _grouped(String digits) =>
    digits.replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]}.');

/// «€ 12,34»; below a cent, «< € 0,01» instead of a misleading zero.
String formatEur(double v) {
  if (v.abs() > 0 && v.abs() < 0.01) return v < 0 ? '> -€ 0,01' : '< € 0,01';
  final [whole, cents] = _decimal(v.abs(), 2).split(',');
  return '${v < 0 ? '-' : ''}€ ${_grouped(whole)},$cents';
}

/// «950», «1,2k», then «20,2 M»: a year of work is not «20228k».
String formatTokenCount(int n) {
  if (n < 1000000) return formatTokens(n);
  final m = n / 1e6;
  return '${m >= 100 ? _grouped(m.round().toString()) : _decimal(m, 1).replaceAll(',0', '')} M';
}

/// «0,31 kWh», «42 Wh» under a tenth of it.
String formatEnergy(double wh) {
  if (wh >= 100) return '${_decimal(wh / 1000, 2)} kWh';
  return '${wh >= 10 || wh == 0 ? wh.round() : _decimal(wh, 1)} Wh';
}

/// «45 s», «12 min», «18 h 7 min».
String formatSpan(int ms) {
  final s = (ms / 1000).round();
  if (s < 60) return '$s s';
  final min = s ~/ 60;
  if (min < 60) return '$min min';
  return min % 60 == 0 ? '${min ~/ 60} h' : '${min ~/ 60} h ${min % 60} min';
}

/// A price or a rate as it is written by hand: «0,30», «10», «0,125».
String formatPlain(double v) {
  if (v == v.roundToDouble()) return v.toStringAsFixed(0);
  final [whole, digits] = '$v'.split('.');
  return '$whole,${digits.padRight(2, '0')}';
}

/// What the person typed; null when it is not a number from zero up.
double? parsePlain(String text) {
  final v = double.tryParse(text.trim().replaceAll(',', '.'));
  return v == null || !v.isFinite || v < 0 ? null : v;
}
