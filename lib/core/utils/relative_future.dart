import 'package:brainiac_plus/core/l10n/l10n.dart';

/// «tra 5 min», «oggi alle 20:00», «domani alle 08:00», «mercoledì alle
/// 08:00», «il 12/11 alle 08:00»: quando succederà una cosa, in italiano e
/// breve. È il gemello di `formatRelativeTime`, che dice quanto tempo fa:
/// la prossima esecuzione di un'automazione si legge qui, così la stessa
/// distanza non si scrive in due modi su due schermate.
///
/// Ora locale, 24 ore, sempre con lo zero davanti. Il nome del giorno vale
/// fino a sei giorni avanti: al settimo sarebbe lo stesso giorno di oggi, e
/// «mercoledì» non direbbe quale. Un orario già passato non diventa mai
/// «tra -3 min»: si dice con il giorno («oggi alle 07:00», «ieri alle
/// 08:00»).
String formatWhen(DateTime when, {DateTime? now, AppLocalizations? l10n}) {
  final t = l10n ?? italianL10n;
  final at = when.toLocal();
  final current = (now ?? DateTime.now()).toLocal();
  // Minuti d'orologio, non durate: alle 07:55:10 le 08:00 sono «tra 5
  // min», come le legge chi guarda l'ora.
  final minutes = _minuteIndex(at) - _minuteIndex(current);
  if (minutes == 0) return t.whenNow;
  if (minutes > 0 && minutes < 60) return t.whenInMin(minutes);
  final clock = formatClock(at);
  return switch (_dayIndex(at) - _dayIndex(current)) {
    0 => t.whenToday(clock),
    1 => t.whenTomorrow(clock),
    -1 => t.whenYesterday(clock),
    >= 2 && <= 6 => t.whenWeekday(t.weekdayName('${at.weekday}'), clock),
    _ => t.whenDate(
      _date(at, current),
      clock,
      // «l'8», «l'11»: davanti a «otto» e «undici» l'articolo si elide.
      at.day == 8 || at.day == 11 ? 'yes' : 'no',
    ),
  };
}

/// «08:00»: l'ora di [t] in ora locale, 24 ore, con lo zero davanti.
String formatClock(DateTime t) {
  final local = t.toLocal();
  return '${_two(local.hour)}:${_two(local.minute)}';
}

/// «12/11», «03/01/2027»: l'anno solo quando non è quello corrente.
String _date(DateTime at, DateTime current) {
  final year = at.year == current.year ? '' : '/${at.year}';
  return '${_two(at.day)}/${_two(at.month)}$year';
}

String _two(int n) => n.toString().padLeft(2, '0');

/// Il minuto d'orologio di [t], contato dal 1970. I minuti locali e quelli
/// UTC cominciano allo stesso istante, perché i fusi spostano di minuti
/// interi.
int _minuteIndex(DateTime t) =>
    _floorDiv(t.millisecondsSinceEpoch, Duration.millisecondsPerMinute);

/// Il giorno di calendario di [t], contato dal 1970. In UTC, dove nessun
/// cambio dell'ora accorcia o allunga un giorno.
int _dayIndex(DateTime t) => _floorDiv(
  DateTime.utc(t.year, t.month, t.day).millisecondsSinceEpoch,
  Duration.millisecondsPerDay,
);

int _floorDiv(int a, int b) => (a - a % b) ~/ b;
