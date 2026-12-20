import 'dart:math' as math;

/// Da una frase italiana o inglese a un cron, senza modello: «ogni mattina
/// alle 8», «every monday at 2:30pm», «ogni 2 ore».
///
/// La usa AutomationAssistantService prima di chiedere al modello: è
/// istantanea e funziona con Ollama spento. Legge solo le forme che i suoi
/// rami sanno tenere, e per tutto il resto dice null invece di tirare a
/// indovinare: un'ora che non esiste («alle 24», «alle 8:75»), un elenco o un
/// intervallo di giorni o di ore («lunedì e giovedì», «dal lunedì al
/// venerdì», «dalle 9 alle 18», «alle 8 e alle 20»), i giorni lavorativi e
/// il fine settimana, la notte di un giorno e un'ora dopo la mezzanotte
/// della sua sera («ogni lunedì notte», «ogni domenica a mezzanotte»: quale
/// giorno è?). Prima ognuna diventava un cron qualunque, di solito alle 09:00,
/// sotto un «Capito» verde. Con `strict` rifiuta anche una frase che dice
/// altro oltre al quando; senza, un elenco, un intervallo o il fine
/// settimana contano solo dove toccano il quando ([tryParse]).
///
/// [isValidCron] controlla inoltre quello che restituisce il modello.
class ScheduleParser {
  static const _weekdays = <String, int>{
    // Cron: 0 = Sunday.
    'domenica': 0, 'sunday': 0,
    'lunedì': 1, 'lunedi': 1, 'monday': 1,
    'martedì': 2, 'martedi': 2, 'tuesday': 2,
    'mercoledì': 3, 'mercoledi': 3, 'wednesday': 3,
    'giovedì': 4, 'giovedi': 4, 'thursday': 4,
    'venerdì': 5, 'venerdi': 5, 'friday': 5,
    'sabato': 6, 'saturday': 6,
  };

  /// Hour used when a daily/weekly phrase carries no explicit time.
  static const _defaultHour = 9;

  /// I giorni della settimana, come alternativa di un'espressione regolare.
  static final _dayNames = _weekdays.keys.join('|');

  /// Una parola intera: niente lettere né cifre attaccate prima o dopo. Il
  /// `\b` di Dart conosce solo le lettere ASCII, e «lunedì» non finiva mai.
  static RegExp _words(String pattern) =>
      RegExp('(?<![\\p{L}\\d])(?:$pattern)(?![\\p{L}\\d])', unicode: true);

  /// Momenti della giornata: l'ora che si intende quando non è detta, e da
  /// quale ora nuda in poi si intende il pomeriggio.
  ///
  /// `pmFrom` esiste perché «ogni sera alle 9» sono le 21, ma «ogni notte
  /// alle 2» sono le 2: la notte scavalca la mezzanotte, quindi solo le ore
  /// alte diventano serali. `null` = l'ora si prende com'è.
  static final _partsOfDay = <RegExp, _Part>{
    _words(r'ogni\s+mattina|tutte\s+le\s+mattine|every\s+morning'): _morning,
    _words(r'ogni\s+pomeriggio|every\s+afternoon'): _afternoon,
    _words(r'ogni\s+sera|tutte\s+le\s+sere|every\s+evening'): _evening,
    // «every night» è la notte, come «ogni notte», ed è così che la chat
    // traduce «ogni notte»: le ore piccole restano quelle. Prima stava con
    // la sera, e «every night at 2» erano le 14.
    _words(r'ogni\s+notte|tutte\s+le\s+notti|every\s+night'): _night,
  };

  /// La parte del giorno di una parola: quella dopo un giorno della
  /// settimana («ogni domenica sera») o dopo un'ora («alle 9 di sera»).
  static const _partWords = <String, _Part>{
    'mattina': _morning,
    'mattino': _morning,
    'morning': _morning,
    'pomeriggio': _afternoon,
    'afternoon': _afternoon,
    'sera': _evening,
    'evening': _evening,
    'notte': _night,
  };

  // I rami, nell'ordine in cui si provano. Ognuno è una parola intera: prima
  // «ogni orario» era «ogni ora», e «ogni 5 minutini» ogni 5 minuti.
  static final _everyMinutes = _words(
    r'(?:ogni|every)\s+(\d+)\s+(?:minut[oi]|minutes?|mins?)',
  );
  static final _everyHours = _words(r'(?:ogni|every)\s+(\d+)\s+(?:ore|hours?)');
  static final _hourly = _words(r'ogni\s+ora|every\s+hour|oraria');
  static final _everyMinute = _words(r'ogni\s+minuto|every\s+minute');
  static final _twice = _words(r'due\s+volte\s+al\s+giorno|twice\s+a\s+day');

  /// «ogni lunedì», «every monday», con la parte del giorno se la dice
  /// subito dopo: «ogni domenica sera».
  static final _weekday = _words(
    '(?:ogni|every)\\s+($_dayNames)'
    '(?:\\s+(?:di\\s+)?(mattina|pomeriggio|sera|notte|'
    'morning|afternoon|evening|night))?',
  );

  static final _daily = _words(
    r'ogni\s+giorno|tutti\s+i\s+giorni|every\s+day|daily',
  );

  /// Un'ora detta: «alle 21:30», «alle ore 8», «at 2:30pm», «a
  /// mezzanotte», con dopo, se c'è, la parte del giorno: «alle 9 di sera».
  /// Le cifre si prendono tutte: «alle 123» è un'ora che non esiste, non le
  /// 12 e un 3 avanzato. Dopo le cifre può restare una lettera («alle
  /// 21h»): l'ora si legge, e il modo severo vede la lettera in più.
  static final _clock = RegExp(
    r'(?<![\p{L}\d])'
    r'(?:(?:alle(?:\s+ore)?|at)\s+(\d+)(?:[:.](\d+))?(?:\s*(am|pm)(?!\p{L}))?'
    r'|a\s+(mezzanotte|mezzogiorno)(?!\p{L}))'
    r'(?:\s+(?:di|del|della)\s+(mattina|mattino|pomeriggio|sera|notte)'
    r'(?!\p{L}))?',
    unicode: true,
  );

  /// Dopo l'ora, un'altra ora o un pezzo d'ora: «alle 8 e alle 20», «alle 8
  /// e 30», «alle 8 e mezza», «alle 8 e un quarto».
  static final _moreClock = RegExp(
    r'^\s*,?\s*(?:e|and)\s+(?:\d|mezz|un\s+quarto|tre\s+quarti|alle|at)',
  );

  /// Le forme che nessun ramo sa tenere: il ramo ne terrebbe solo un pezzo,
  /// e il cron direbbe un'altra cosa. Il modo severo le rifiuta ovunque;
  /// quello indulgente solo dove toccano quello che il ramo ha letto
  /// ([tryParse]): più avanti, nella frase della chat, sono l'istruzione
  /// («… mi prepara un riepilogo per il weekend»).
  static final _unheld = [
    // Due giorni della settimana in fila: un elenco («lunedì e giovedì»,
    // «lunedì, mercoledì e venerdì», «monday and thursday») o un intervallo
    // («dal lunedì al venerdì»). Un ramo ne tiene uno solo.
    _words(
      '($_dayNames)\\s*(?:,|-|–|(?:e|ed|o|and|or|al|alla|a|to)(?![\\p{L}]))'
      '\\s*(?:(?:il|la|ogni|every|on)\\s+)?($_dayNames)',
    ),
    _words(r'ferial[ei]|lavorativ[aeio]|weekend|fine\s*-?\s*settimana'),
    // Un intervallo di ore: «dalle 9 alle 18», «dall'1 alle 5».
    RegExp("(?<![\\p{L}\\d])dall(?:e|['’])\\s*\\d", unicode: true),
  ];

  /// Le parole che legano i pezzi letti, e che il modo severo lascia
  /// passare: «alle 7 di ogni mattina», «ogni giorno e alle 9».
  static final _connectors = _words(r'e|ed|di|and');

  /// Le parole che legano un pezzo al quando senza dire altro: congiunzioni,
  /// articoli e preposizioni, «ogni», i giorni e le parti del giorno. Una
  /// forma che nessun ramo sa tenere ([_unheld]), o un'altra ora, con in
  /// mezzo solo queste (e spazi e punteggiatura) fa parte del quando: «ogni
  /// mattina nel weekend», «ogni giorno alle 8, alle 20», «ogni lunedì alle
  /// 9 e ogni venerdì alle 18». Con un'altra parola in mezzo è l'istruzione:
  /// «ogni venerdì alle 18 mi prepara un riepilogo per il weekend».
  static const _glue = {
    'e', 'ed', 'o', 'and', 'or', //
    'di', 'del', 'dello', 'della', 'dei', 'degli', 'delle',
    'nel', 'nello', 'nella', 'nei', 'negli', 'nelle',
    'dal', 'dallo', 'dalla', 'dai', 'dagli', 'dalle',
    'il', 'lo', 'la', 'i', 'gli', 'le', 'in', 'a', 'al', 'alla', 'ai',
    'su', 'sul', 'sui', 'per', 'the', 'on', 'of', 'at',
    'ogni', 'every', 'tutti', 'tutte', 'giorno', 'giorni', 'day', 'days',
    'mattina', 'mattino', 'pomeriggio', 'sera', 'notte',
    'morning', 'afternoon', 'evening', 'night',
    'domenica', 'sunday', 'lunedì', 'lunedi', 'monday', 'martedì',
    'martedi', 'tuesday', 'mercoledì', 'mercoledi', 'wednesday', 'giovedì',
    'giovedi', 'thursday', 'venerdì', 'venerdi', 'friday', 'sabato',
    'saturday',
  };

  static final _letterOrDigit = RegExp(r'[\p{L}\p{N}]', unicode: true);

  /// Una parola o un numero, per contare quello che sta fra due pezzi.
  static final _wordRun = RegExp(r'[\p{L}\p{N}]+', unicode: true);

  /// Il cron che dice [text], o null quando la frase non è una delle forme
  /// che i rami sanno tenere.
  ///
  /// Di base, indulgente, legge quello che riconosce dentro una frase anche
  /// più lunga: la chat (ActionAgent) le passa la richiesta intera («crea
  /// un'automazione che ogni sera mi riassume i commit»), e dopo il quando
  /// viene l'istruzione. Lì un elenco o un intervallo di giorni, i giorni
  /// lavorativi, il fine settimana o un'altra ora contano solo dove toccano
  /// il quando, dal primo all'ultimo pezzo che il ramo ha letto, con in
  /// mezzo al più spazi, punteggiatura e legami ([_glue]): «ogni mattina
  /// alle 8 nel weekend» è null, «ogni venerdì alle 18 mi prepara un
  /// riepilogo per il weekend» parte il venerdì alle 18. Prima una di quelle
  /// forme dovunque nella frase toglieva il cron, e l'editor si apriva su
  /// «Solo a mano» con «Ogni …» rimasto in «Cosa deve fare».
  ///
  /// Con [strict] la frase deve dire solo quando: una di quelle forme
  /// dovunque, o una seconda ora, e non si capisce; e tolto quello che il
  /// ramo ha letto (il quando, l'ora con la sua parte del giorno, i legami e
  /// la punteggiatura) non deve restare né una lettera né una cifra. È il
  /// modo del campo «Altro…» e di tutto quello che finisce in
  /// un'automazione (`AutomationDraft.resolvedCron`): «ogni giorno alle 9
  /// per favore» non è «Capito: ogni giorno alle 09:00».
  String? tryParse(String text, {bool strict = false}) {
    final input = text.trim().toLowerCase();
    if (input.isEmpty) return null;
    if (strict && _unheld.any((shape) => shape.hasMatch(input))) return null;
    final read = _read(input, strict: strict);
    if (read == null) return null;
    if (strict) return _saysMore(input, read.used) ? null : read.cron;
    return _touchesWhen(input, read) ? null : read.cron;
  }

  /// Il primo ramo che riconosce [input]: il cron e i pezzi che ha letto.
  /// [strict] va a [_clockIn].
  _Read? _read(String input, {required bool strict}) {
    // "ogni 5 minuti" / "every 15 minutes". Un numero fuori scala non passa
    // al ramo dopo: «ogni 90 minuti» non è un'altra frase.
    var m = _everyMinutes.firstMatch(input);
    if (m != null) {
      final n = int.tryParse(m.group(1)!);
      if (n == null || n < 1 || n > 59) return null;
      return (cron: '*/$n * * * *', used: [m], clocked: false);
    }

    // "ogni 2 ore" / "every 6 hours"
    m = _everyHours.firstMatch(input);
    if (m != null) {
      final n = int.tryParse(m.group(1)!);
      if (n == null || n < 1 || n > 23) return null;
      return (cron: '0 */$n * * *', used: [m], clocked: false);
    }

    m = _hourly.firstMatch(input);
    if (m != null) return (cron: '0 * * * *', used: [m], clocked: false);
    m = _everyMinute.firstMatch(input);
    if (m != null) return (cron: '* * * * *', used: [m], clocked: false);
    m = _twice.firstMatch(input);
    if (m != null) return (cron: '0 9,18 * * *', used: [m], clocked: false);

    // "ogni lunedì [sera] [alle 14:30]" / "every monday at 2:30pm"
    m = _weekday.firstMatch(input);
    if (m != null) {
      final day = _weekdays[m.group(1)!]!;
      final partWord = m.group(2);
      // La notte di un giorno non si sa a quale giorno appartenga: «ogni
      // lunedì notte» è quella fra domenica e lunedì, o fra lunedì e
      // martedì?
      if (partWord == 'notte' || partWord == 'night') return null;
      final part = partWord == null ? null : _partWords[partWord];
      final clock = _clockIn(input, strict: strict);
      if (clock == null) return null;
      final time = clock.time;
      final hour = time == null
          ? part?.defaultHour ?? _defaultHour
          : clock.fixed || part == null
          ? time.hour
          : _inPart(time.hour, part);
      // La mezzanotte della sera di un giorno è l'inizio del giorno dopo, e
      // le ore piccole che seguono sono già la sua notte: «ogni lunedì sera
      // alle 12», «ogni domenica a mezzanotte», «ogni lunedì alle 2 di
      // notte». Nessuno sa dire quale giorno si intenda, come per «ogni
      // lunedì notte». Prima diventava l'ora 0 del giorno detto, quella che
      // lo comincia, e l'automazione partiva ventiquattr'ore prima. Null, e
      // non il giorno dopo: il «Capito» direbbe «ogni martedì» a chi ha
      // scritto lunedì. Un'ora detta com'è («alle 0:30», «at 12am») resta.
      final evening = partWord == 'sera' || partWord == 'evening';
      if (hour <= 5 && (evening || clock.night)) return null;
      return (
        cron: '${time?.minute ?? 0} $hour * * $day',
        used: [m, ?clock.span],
        clocked: true,
      );
    }

    // "ogni giorno [alle 21:30]" / "tutti i giorni ..." / "every day at 9am"
    m = _daily.firstMatch(input);
    if (m != null) {
      final clock = _clockIn(input, strict: strict);
      if (clock == null) return null;
      final time = clock.time ?? (hour: _defaultHour, minute: 0);
      return (
        cron: '${time.minute} ${time.hour} * * *',
        used: [m, ?clock.span],
        clocked: true,
      );
    }

    // "ogni mattina [alle 8]" / "ogni sera" / "every morning" — quotidiane
    // quanto "ogni giorno", e in italiano si dicono più spesso. Senza un
    // orario esplicito, ogni momento della giornata ha la sua ora.
    for (final MapEntry(key: pattern, value: part) in _partsOfDay.entries) {
      m = pattern.firstMatch(input);
      if (m == null) continue;
      final clock = _clockIn(input, strict: strict);
      if (clock == null) return null;
      final time = clock.time;
      if (time == null) {
        return (cron: '0 ${part.defaultHour} * * *', used: [m], clocked: true);
      }
      // «Ogni sera alle 9» sono le 21, non le 9: un'ora nuda dentro una
      // frase che dichiara già metà giornata eredita quella metà. Prima
      // l'ora vinceva e l'automazione partiva dodici ore prima. Un am/pm, o
      // «di mattina» dopo l'ora, decidono loro.
      final hour = clock.fixed ? time.hour : _inPart(time.hour, part);
      return (
        cron: '${time.minute} $hour * * *',
        used: [m, ?clock.span],
        clocked: true,
      );
    }

    return null;
  }

  /// L'ora che dice [input], per i rami che ne leggono una: la prima.
  /// `time` null se non ne dice nessuna (vale l'ora di base). Null se ne
  /// dice una che non esiste («alle 24», «alle 8:75», «at 13pm») o se
  /// subito dopo viene un'altra ora o un pezzo d'ora («alle 8 e alle 20»,
  /// «alle 8 e 30»): mai l'ora di base al posto di quella detta, mai un
  /// pezzo solo. Con [strict] anche una seconda ora qualunque; senza, una
  /// più avanti nella frase è dell'istruzione («… mi ricorda di chiamare
  /// Marco alle 15»), e [tryParse] guarda se tocca il quando.
  ///
  /// `fixed`: l'ora è già decisa — un am/pm, «a mezzanotte», «alle 9 di
  /// sera» — e la parte del giorno della frase non la sposta. `night`: l'ora
  /// viene dalla sera o dalla notte, «a mezzanotte», «alle 12 di sera»,
  /// «alle 2 di notte».
  static _Clock? _clockIn(String input, {required bool strict}) {
    final all = _clock.allMatches(input).toList();
    if (all.isEmpty) {
      return (time: null, fixed: false, night: false, span: null);
    }
    final m = all.first;
    if ((strict && all.length > 1) ||
        _moreClock.hasMatch(input.substring(m.end))) {
      return null;
    }
    switch (m.group(4)) {
      case 'mezzanotte':
        return (time: (hour: 0, minute: 0), fixed: true, night: true, span: m);
      case 'mezzogiorno':
        return (
          time: (hour: 12, minute: 0),
          fixed: true,
          night: false,
          span: m,
        );
    }
    var hour = int.tryParse(m.group(1)!);
    final minutes = m.group(2);
    // Due cifre, i minuti: «8:5» può essere le 8:05 o le 8:50.
    final minute = minutes == null
        ? 0
        : minutes.length == 2
        ? int.parse(minutes)
        : null;
    if (hour == null || minute == null || minute > 59) return null;
    final meridiem = m.group(3);
    if (meridiem != null) {
      if (hour < 1 || hour > 12) return null;
      if (meridiem == 'pm' && hour < 12) hour += 12;
      if (meridiem == 'am' && hour == 12) hour = 0;
      return (
        time: (hour: hour, minute: minute),
        fixed: true,
        night: false,
        span: m,
      );
    }
    if (hour > 23) return null;
    final part = m.group(5);
    if (part != null) {
      // «alle 9 di sera»: la parte del giorno detta con l'ora.
      hour = _inPart(hour, _partWords[part]!);
      return (
        time: (hour: hour, minute: minute),
        fixed: true,
        night: part == 'sera' || part == 'notte',
        span: m,
      );
    }
    return (
      time: (hour: hour, minute: minute),
      fixed: false,
      night: false,
      span: m,
    );
  }

  /// Indulgente: quello che il ramo ha letto ([read]) è solo un pezzo del
  /// quando. Una forma che nessun ramo sa tenere ([_unheld]) lo tocca, e
  /// per i rami che leggono un'ora anche un'altra ora: «ogni mattina alle 8
  /// nel weekend», «ogni giorno alle 8, alle 20». Il quando va dal primo
  /// all'ultimo pezzo letto; toccarlo vuol dire starci dentro, o averci in
  /// mezzo solo spazi, punteggiatura e legami ([_glue]). L'ora letta è la
  /// prima della frase ([_clockIn]): le altre sono dell'istruzione, se non
  /// lo toccano.
  static bool _touchesWhen(String input, _Read read) {
    final start = read.used.map((m) => m.start).reduce(math.min);
    final end = read.used.map((m) => m.end).reduce(math.max);
    bool near(Match m) => _touches(input, start, end, m.start, m.end);
    if (_unheld.any((shape) => shape.allMatches(input).any(near))) {
      return true;
    }
    return read.clocked && _clock.allMatches(input).skip(1).any(near);
  }

  /// I pezzi [start]–[end] e [from]–[to] di [input] si toccano: si
  /// sovrappongono, o fra l'uno e l'altro ci sono solo spazi, punteggiatura
  /// e legami ([_glue]).
  static bool _touches(String input, int start, int end, int from, int to) {
    if (from < end && start < to) return true;
    final gap = to <= start
        ? input.substring(to, start)
        : input.substring(end, from);
    return _wordRun.allMatches(gap).every((w) => _glue.contains(w[0]));
  }

  /// [hour], detta nuda in una frase che dichiara [part]: il pomeriggio e la
  /// sera dall'una alle undici sono dodici ore dopo, la notte dalle sei
  /// alle undici; nella sera e nella notte le 12 sono la mezzanotte («ogni
  /// notte alle 12» era mezzogiorno).
  static int _inPart(int hour, _Part part) {
    if (hour == 12 && part.midnightAt12) return 0;
    final pmFrom = part.pmFrom;
    if (pmFrom != null && hour >= pmFrom && hour <= 11) return hour + 12;
    return hour;
  }

  /// [input] dice altro oltre a quello che il ramo ha letto ([used]), ai
  /// legami e alla punteggiatura: una lettera o una cifra che resta.
  static bool _saysMore(String input, List<Match> used) {
    final spans = [...used]..sort((a, b) => a.start.compareTo(b.start));
    final rest = StringBuffer();
    var from = 0;
    for (final span in spans) {
      if (span.start > from) rest.write(input.substring(from, span.start));
      rest.write(' ');
      if (span.end > from) from = span.end;
    }
    rest.write(input.substring(from));
    return _letterOrDigit.hasMatch(
      rest.toString().replaceAll(_connectors, ' '),
    );
  }

  /// Validates a standard 5-field cron expression
  /// (minute hour day month weekday), including numeric ranges.
  static bool isValidCron(String expr) {
    final fields = expr.trim().split(RegExp(r'\s+'));
    if (fields.length != 5) return false;

    const bounds = <({int min, int max})>[
      (min: 0, max: 59), // minute
      (min: 0, max: 23), // hour
      (min: 1, max: 31), // day of month
      (min: 1, max: 12), // month
      (min: 0, max: 7), // weekday (7 = Sunday, like 0)
    ];

    for (var i = 0; i < 5; i++) {
      if (!_isValidField(fields[i], bounds[i].min, bounds[i].max)) {
        return false;
      }
    }
    return true;
  }

  /// Un campo del cron dentro [min]–[max]. Un numero che non sta in un int
  /// (venti cifre) è un campo che non va: prima `int.parse` lanciava, e
  /// l'editor che lo mostrava diventava un ErrorWidget.
  static bool _isValidField(String field, int min, int max) {
    for (final part in field.split(',')) {
      if (part.isEmpty) return false;
      if (part == '*') continue;

      // */N step
      final step = RegExp(r'^\*/(\d+)$').firstMatch(part);
      if (step != null) {
        final n = int.tryParse(step.group(1)!);
        if (n == null || n < 1 || n > max) return false;
        continue;
      }

      // N or N-M
      final range = RegExp(r'^(\d+)(?:-(\d+))?$').firstMatch(part);
      if (range == null) return false;
      final lo = int.tryParse(range.group(1)!);
      final hi = range.group(2) != null ? int.tryParse(range.group(2)!) : lo;
      if (lo == null || hi == null) return false;
      if (lo < min || hi > max || lo > hi) return false;
    }
    return true;
  }
}

/// Quello che un ramo ha letto: il cron, i pezzi della frase che l'hanno
/// detto (il quando e la sua ora), e se il ramo legge un'ora (`clocked`:
/// un giorno della settimana, ogni giorno, una parte del giorno).
typedef _Read = ({String cron, List<Match> used, bool clocked});

/// L'ora letta da `ScheduleParser._clockIn`: `time` null se la frase non ne
/// dice; `fixed` se la parte del giorno della frase non la sposta più;
/// `night` se viene dalla sera o dalla notte; `span` il pezzo che la dice.
typedef _Clock = ({
  ({int hour, int minute})? time,
  bool fixed,
  bool night,
  Match? span,
});

/// Un momento della giornata: l'ora che si intende quando non è detta, da
/// quale ora nuda in poi si intende il pomeriggio (null: l'ora com'è), e se
/// le 12 nude sono la mezzanotte.
typedef _Part = ({int defaultHour, int? pmFrom, bool midnightAt12});

const _Part _morning = (defaultHour: 8, pmFrom: null, midnightAt12: false);
const _Part _afternoon = (defaultHour: 15, pmFrom: 1, midnightAt12: false);
const _Part _evening = (defaultHour: 21, pmFrom: 1, midnightAt12: true);
const _Part _night = (defaultHour: 3, pmFrom: 6, midnightAt12: true);
