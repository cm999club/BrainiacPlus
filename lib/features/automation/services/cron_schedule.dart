import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:cron/cron.dart';

import 'schedule_parser.dart';

// Quando parte un'automazione: detto in italiano, e calcolato come lo
// calcola lo scheduler.
//
// Lo scheduler è `package:cron` (TaskSchedulerService): a ogni minuto
// dell'ora locale chiede a `Schedule.parse(cron).shouldRunAt(adesso)` se
// tocca. Il pacchetto non sa dire «quando, la prossima volta», e una pagina
// che non lo dice era il difetto più visibile dell'area: «Pianificata»
// senza un'ora. Qui la risposta si ricava dalle stesse liste che
// `Schedule.parse` produce, così scheduler e interfaccia non possono
// raccontare due orari diversi. Le regole che ne seguono, non tutte da cron
// «classico»:
// - ora locale, risoluzione al minuto;
// - giorno del mese E giorno della settimana devono combaciare entrambi
//   (il cron di Vixie li mette in «o»);
// - 0 e 7 sono entrambi la domenica;
// - `*/N` conta da zero anche sui giorni: `*/2` vuol dire 2, 4, …, 30.

/// Quanto avanti si cerca la prossima esecuzione, in anni.
///
/// Quaranta sembrano tanti, ma sono il caso peggiore vero: il 29 febbraio
/// cade di lunedì nel 2044, poi nel 2072 e nel 2112, quindi «0 0 29 2 1» è
/// raro, non impossibile. Con un limite più corto «mai» sarebbe una bugia.
/// Costa poco: si visitano solo i mesi e i giorni che la pianificazione
/// ammette, e una data che non esiste («0 0 30 2 *») finisce in quaranta
/// passi.
const int _searchYears = 40;

/// Una pianificazione come la legge lo scheduler: le liste che
/// `Schedule.parse` ricava dai cinque campi, ordinate e senza doppioni.
class _CronFields {
  final List<int> minutes;
  final List<int> hours;
  final List<int> days;
  final List<int> months;

  /// 1 = lunedì … 7 = domenica, come [DateTime.weekday]: `package:cron`
  /// porta già lo 0 sul 7.
  final Set<int> weekdays;

  const _CronFields({
    required this.minutes,
    required this.hours,
    required this.days,
    required this.months,
    required this.weekdays,
  });

  bool get everyMinute => minutes.length == 60;
  bool get everyHour => hours.length == 24;
  bool get everyDayOfMonth => days.length == 31;
  bool get everyMonth => months.length == 12;
  bool get everyWeekday => weekdays.length == 7;
}

_CronFields? _parse(String cron) {
  final text = cron.trim();
  // La stessa porta che attraversa ogni cron prima di essere salvato
  // (`AutomationDraft.resolvedCron`, gli argomenti delle rotte, il modello):
  // è più severa di `package:cron` — niente sei campi, niente «1-10/3» — e
  // così `Schedule.parse` non arriva mai al suo assert.
  if (!ScheduleParser.isValidCron(text)) return null;
  final Schedule schedule;
  try {
    schedule = Schedule.parse(text);
  } on FormatException {
    return null;
  }
  List<int> sorted(List<int>? values, int first, int last) => values == null
      ? [for (var v = first; v <= last; v++) v]
      : ({...values}.toList()..sort());
  return _CronFields(
    minutes: sorted(schedule.minutes, 0, 59),
    hours: sorted(schedule.hours, 0, 23),
    days: sorted(schedule.days, 1, 31),
    months: sorted(schedule.months, 1, 12),
    weekdays: {...sorted(schedule.weekdays, 1, 7)},
  );
}

/// Il primo istante strettamente dopo [from] in cui lo scheduler farebbe
/// partire [cron], in ora locale; null se non parte mai — un cron che non
/// si capisce, o una data che non esiste («0 0 30 2 *»).
///
/// Il cambio dell'ora: un orario che quel giorno non esiste (le 02:30 del
/// giorno in cui si passa all'ora legale) non scatta, come per lo scheduler,
/// che quel minuto non lo vede mai. Un orario che l'orologio ripete (le
/// 02:30 quando si torna all'ora solare) conta una volta sola, la prima: lo
/// scheduler fa lo stesso con ogni pianificazione a ora fissa, perché salta
/// un minuto identico all'ultimo in cui è partito. Solo chi parte più volte
/// dentro quell'ora può ripartire nella replica: un'ora l'anno, e qui non si
/// conta.
DateTime? nextFireAfter(String cron, DateTime from) {
  final fields = _parse(cron);
  return fields == null ? null : _nextAfter(fields, from);
}

/// Le prossime [count] esecuzioni dopo [from], dalla più vicina. Meno di
/// [count] (anche nessuna) quando la pianificazione non ne ha altre.
List<DateTime> nextFires(String cron, DateTime from, {int count = 3}) {
  final fields = _parse(cron);
  if (fields == null) return const [];
  final fires = <DateTime>[];
  var cursor = from;
  while (fires.length < count) {
    final next = _nextAfter(fields, cursor);
    if (next == null) break;
    fires.add(next);
    cursor = next;
  }
  return fires;
}

/// True per un cron valido le cui date non esistono mai: «0 0 30 2 *»,
/// «0 0 31 4,6,9,11 *». Il giorno della settimana non conta: ogni data
/// prima o poi cade in ogni giorno della settimana, anche il 29 febbraio.
/// Un cron che non si capisce non è «impossibile»: è da riscrivere, e lo
/// dice [ScheduleParser.isValidCron].
bool isImpossibleCron(String cron) {
  final fields = _parse(cron);
  if (fields == null) return false;
  for (final month in fields.months) {
    // Il febbraio più lungo: 29 giorni, negli anni bisestili.
    final longest = month == 2 ? 29 : DateTime.utc(2001, month + 1, 0).day;
    if (fields.days.any((day) => day <= longest)) return false;
  }
  return true;
}

DateTime? _nextAfter(_CronFields f, DateTime from) {
  final start = from.toLocal();
  // Prima i giorni, poi le ore, poi i minuti, tutti in ordine: il primo
  // candidato che esiste ed è dopo [from] è la risposta. Il giorno della
  // settimana si calcola in UTC, dove nessun cambio dell'ora sposta le date.
  for (var year = start.year; year <= start.year + _searchYears; year++) {
    for (final month in f.months) {
      if (year == start.year && month < start.month) continue;
      final daysInMonth = DateTime.utc(year, month + 1, 0).day;
      final startMonth = year == start.year && month == start.month;
      for (final day in f.days) {
        if (day > daysInMonth) break;
        if (startMonth && day < start.day) continue;
        if (!f.weekdays.contains(DateTime.utc(year, month, day).weekday)) {
          continue;
        }
        final startDay = startMonth && day == start.day;
        for (final hour in f.hours) {
          if (startDay && hour < start.hour) continue;
          for (final minute in f.minutes) {
            // Il minuto di [from] è già cominciato: il suo istante «:00»
            // non viene strettamente dopo.
            if (startDay && hour == start.hour && minute <= start.minute) {
              continue;
            }
            final candidate = DateTime(year, month, day, hour, minute);
            // Un orario che il cambio dell'ora salta non esiste: DateTime lo
            // sposta (02:30 → 03:30), e lo scheduler non lo vede mai.
            if (candidate.day != day ||
                candidate.hour != hour ||
                candidate.minute != minute) {
              continue;
            }
            if (candidate.isAfter(from)) return candidate;
          }
        }
      }
    }
  }
  return null;
}

/// La pianificazione detta in italiano, minuscola, da mettere in una frase:
/// «ogni giorno alle 08:00», «ogni lunedì alle 09:00», «dal lunedì al
/// venerdì alle 17:00», «ogni 5 minuti», «il giorno 1 di ogni mese alle
/// 09:00».
///
/// Dice solo le forme che sa dire senza sbagliare. Per tutto il resto
/// riporta il cron com'è, tra virgolette, invece di inventare una frase che
/// promette un altro orario.
String describeCron(String cron, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  final text = cron.trim().split(RegExp(r'\s+')).join(' ');
  // Senza pianificazione un'automazione si avvia a mano: è l'unica cosa
  // onesta da dire di un campo vuoto.
  if (text.isEmpty) return t.cronManual;
  final fields = _parse(text);
  final described = fields == null
      ? null
      : _describe(text.split(' '), fields, t);
  return described ?? t.cronRaw(text);
}

/// Whether [describeCron] says [cron] in words, not quoted as it is: an
/// empty one («solo a mano») counts as words.
bool cronHasWords(String cron) {
  final text = cron.trim().split(RegExp(r'\s+')).join(' ');
  if (text.isEmpty) return true;
  final fields = _parse(text);
  return fields != null &&
      _describe(text.split(' '), fields, italianL10n) != null;
}

String? _describe(List<String> raw, _CronFields f, AppLocalizations t) {
  // I mesi sono una forma rara: meglio il cron tra virgolette che una frase
  // che sbaglia. I passi su giorni e settimane invece si dicono dalle liste,
  // contati come li conta lo scheduler: «*/10» sui giorni è il 10, il 20 e
  // il 30, «*/1» è ogni giorno.
  if (!f.everyMonth) return null;

  // In quali giorni. Null = tutti. Giorno del mese e della settimana
  // insieme devono combaciare entrambi, e una frase breve lo farebbe
  // sembrare un «o»: si lascia il cron.
  final String? days;
  if (f.everyDayOfMonth && f.everyWeekday) {
    days = null;
  } else if (f.everyDayOfMonth) {
    days = _weekdaysPhrase(f.weekdays, t);
  } else if (f.everyWeekday) {
    days = _monthDaysPhrase(f.days, t);
    if (days == null) return null;
  } else {
    return null;
  }

  // A che ora: un intervallo («ogni 5 minuti», «ogni 2 ore») oppure degli
  // orari («alle 09:00, 15:00 e 21:00»). Un intervallo si dice solo quando
  // divide l'ora o il giorno in parti uguali, letto dalle liste e non dal
  // testo: «*/45» parte alle :00 e alle :45, e «ogni 45 minuti» mentirebbe.
  String? every;
  String? at;
  if (f.everyHour) {
    if (f.everyMinute) {
      every = t.cronEveryMinute;
    } else if (f.minutes.length == 1) {
      final minute = f.minutes.single;
      every = minute == 0 ? t.cronEveryHour : t.cronEveryHourAt('$minute');
    } else if (_evenStep(f.minutes, 60) case final step?) {
      every = t.cronEveryNMinutes('$step');
    } else if (f.minutes.length <= 4) {
      every = t.cronEveryHourAtMinutes(_list(f.minutes.map((m) => '$m'), t));
    } else if (_stepOf(raw[0]) case final step?) {
      // «*/7»: dopo le :56 si riparte dalle :00, quattro minuti dopo.
      every = t.cronEveryNMinutesRestart('$step');
    }
  } else if (!f.everyMinute) {
    final minute = f.minutes.length == 1 ? f.minutes.single : null;
    final hourStep = _evenStep(f.hours, 24);
    if (minute != null && hourStep != null) {
      every = minute == 0
          ? t.cronEveryNHours('$hourStep')
          : t.cronEveryNHoursAt('$hourStep', '$minute');
    } else {
      final times = [
        for (final h in f.hours)
          for (final m in f.minutes) _hhmm(h, m),
      ];
      if (times.length <= 6) {
        at = t.cronAt(_list(times, t));
      } else if (minute != null && _isRun(f.hours)) {
        every = t.cronHourlyFromTo(
          _hhmm(f.hours.first, minute),
          _hhmm(f.hours.last, minute),
        );
      }
    }
  }

  if (at != null) {
    // Un giorno solo si dice con le parole del chip «Ogni lunedì», e di chi
    // scrive «ogni lunedì alle 9:30» nel campo libero.
    if (f.everyDayOfMonth && f.weekdays.length == 1) {
      return '${t.cronEveryWeekday('${f.weekdays.single}')} $at';
    }
    return '${days ?? t.cronEveryDay} $at';
  }
  if (every != null) return days == null ? every : '$every, $days';
  return null;
}

/// «il lunedì», «la domenica»: con l'articolo è l'abitudine, ogni lunedì.

/// «dal lunedì al venerdì», «dal venerdì alla domenica». Per tre giorni di
/// fila o più; due si dicono uno per uno.
String _weekdaysPhrase(Set<int> weekdays, AppLocalizations t) {
  final sorted = weekdays.toList()..sort();
  final parts = <String>[];
  var i = 0;
  while (i < sorted.length) {
    var j = i;
    while (j + 1 < sorted.length && sorted[j + 1] == sorted[j] + 1) {
      j++;
    }
    if (j - i >= 2) {
      final last = sorted[j];
      parts.add(
        t.cronWeekdayRange(
          t.weekdayName('${sorted[i]}'),
          t.weekdayName('$last'),
          last == DateTime.sunday ? 'yes' : 'no',
        ),
      );
    } else {
      for (var k = i; k <= j; k++) {
        parts.add(t.cronOnWeekday('${sorted[k]}'));
      }
    }
    i = j + 1;
  }
  return _list(parts, t);
}

/// «il giorno 1 di ogni mese», «i giorni 1 e 15 di ogni mese». Dopo il 28
/// un giorno non c'è in ogni mese, e lì lo scheduler non parte: «il giorno
/// 31 dei mesi che lo hanno». Oltre quattro giorni la frase diventa un
/// elenco che nessuno legge: null.
String? _monthDaysPhrase(List<int> days, AppLocalizations t) {
  if (days.length > 4) return null;
  // [days] è ordinata: l'ultimo è il più alto.
  final inEveryMonth = days.last <= 28;
  if (days.length == 1) {
    final day = '${days.single}';
    return inEveryMonth ? t.cronMonthDay(day) : t.cronMonthDayMaybe(day);
  }
  final list = _list(days.map((d) => '$d'), t);
  return inEveryMonth ? t.cronMonthDays(list) : t.cronMonthDaysMaybe(list);
}

/// N per un campo scritto `*/N`, altrimenti null.
int? _stepOf(String field) {
  final match = RegExp(r'^\*/(\d+)$').firstMatch(field);
  return match == null ? null : int.parse(match.group(1)!);
}

/// Il passo di una lista che parte da zero e divide il giro in parti
/// uguali («0,30» sui minuti = ogni 30 minuti), altrimenti null.
int? _evenStep(List<int> values, int period) {
  if (values.length < 2 || values.first != 0) return null;
  final step = values[1];
  if (period % step != 0 || values.length != period ~/ step) return null;
  for (var i = 0; i < values.length; i++) {
    if (values[i] != i * step) return null;
  }
  return step;
}

/// Tre valori o più, consecutivi: «dalle 09:00 alle 17:00».
bool _isRun(List<int> values) {
  if (values.length < 3) return false;
  for (var i = 1; i < values.length; i++) {
    if (values[i] != values[i - 1] + 1) return false;
  }
  return true;
}

String _hhmm(int hour, int minute) =>
    '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

/// «a», «a e b», «a, b e c».
String _list(Iterable<String> items, AppLocalizations t) {
  final all = items.toList();
  if (all.length <= 1) return all.join();
  return t.listAnd(all.sublist(0, all.length - 1).join(', '), all.last);
}

/// Le scelte rapide di «Quando», in quest'ordine nei chip dell'editor.
enum SchedulePreset { manual, hourly, morning, evening, monday, custom }

/// Un'ora del giorno, senza data.
typedef ClockTime = ({int hour, int minute});

/// L'ora di «Ogni mattina» quando non ne scegli un'altra.
const ClockTime kMorning = (hour: 8, minute: 0);

/// L'ora di «Ogni sera» quando non ne scegli un'altra.
const ClockTime kEvening = (hour: 20, minute: 0);

/// L'ora di «Ogni lunedì» quando non ne scegli un'altra.
const ClockTime kMonday = (hour: 9, minute: 0);

/// Da quest'ora un orario quotidiano è «Ogni sera», prima è «Ogni mattina».
///
/// Una regola sola per due posti: [matchPreset] la usa per aprire l'editor
/// sulla scelta giusta, il campo «Quando» (`ScheduleChoice.problem`) per
/// rifiutare un'ora dell'altra metà. Con due regole un'ora accettata da una
/// scelta si riaprirebbe sull'altra: prima «Ogni sera» alle 7 si salvava, e
/// si riapriva su «Ogni mattina».
const int kEveningFromHour = 12;

/// Il cron di una scelta rapida, all'ora [at] (o a quella di base).
///
/// Null per «Solo a mano», che non ha pianificazione, e per «Altro…», il
/// cui testo lo scrivi tu nel campo libero.
String? presetCron(SchedulePreset preset, {ClockTime? at}) {
  String daily(ClockTime time, {String weekday = '*'}) {
    RangeError.checkValueInInterval(time.hour, 0, 23, 'hour');
    RangeError.checkValueInInterval(time.minute, 0, 59, 'minute');
    return '${time.minute} ${time.hour} * * $weekday';
  }

  return switch (preset) {
    SchedulePreset.manual => null,
    SchedulePreset.hourly => '0 * * * *',
    SchedulePreset.morning => daily(at ?? kMorning),
    SchedulePreset.evening => daily(at ?? kEvening),
    SchedulePreset.monday => daily(at ?? kMonday, weekday: '1'),
    SchedulePreset.custom => null,
  };
}

/// La scelta rapida che corrisponde a [cron], con la sua ora, per aprire
/// l'editor sul chip giusto.
///
/// Si confronta il significato, non il testo: «0 8 * * 1-7» è «Ogni
/// mattina» alle 08:00 quanto «0 8 * * *». Un orario quotidiano prima di
/// mezzogiorno è «Ogni mattina», da mezzogiorno in poi «Ogni sera»
/// ([kEveningFromHour]: la stessa metà del giorno che il campo «Quando»
/// chiede a ognuna delle due scelte). Vuoto = «Solo a mano»; tutto il resto
/// è «Altro…», con il testo salvato.
({SchedulePreset preset, ClockTime? at}) matchPreset(String? cron) {
  const custom = (preset: SchedulePreset.custom, at: null);
  final text = cron?.trim() ?? '';
  if (text.isEmpty) return (preset: SchedulePreset.manual, at: null);
  final f = _parse(text);
  if (f == null || !f.everyDayOfMonth || !f.everyMonth) return custom;
  if (f.minutes.length != 1) return custom;
  final minute = f.minutes.single;
  if (f.everyHour) {
    return minute == 0 && f.everyWeekday
        ? (preset: SchedulePreset.hourly, at: null)
        : custom;
  }
  if (f.hours.length != 1) return custom;
  final at = (hour: f.hours.single, minute: minute);
  if (f.everyWeekday) {
    return (
      preset: at.hour < kEveningFromHour
          ? SchedulePreset.morning
          : SchedulePreset.evening,
      at: at,
    );
  }
  if (f.weekdays.length == 1 && f.weekdays.single == DateTime.monday) {
    return (preset: SchedulePreset.monday, at: at);
  }
  return custom;
}
