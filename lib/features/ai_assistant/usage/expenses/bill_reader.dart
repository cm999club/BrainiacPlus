/// What an Italian utility bill says, found in the words of its PDF: who
/// sent it, how much, by when, and what one more kWh costs. Everything here
/// is a proposal that the person confirms before it is saved.
library;

import 'dart:math' as math;

import '../../../../core/pdf/pdf_text.dart';
import 'expense.dart';

/// A bill as it was read: null is «not found», never a guess.
class BillReading {
  const BillReading({
    this.supplier,
    this.category,
    this.total,
    this.due,
    this.issued,
    this.number,
    this.from,
    this.to,
    this.kwh,
    this.smc,
    this.netPrice,
    this.excise,
    this.vat,
  });

  final String? supplier;
  final ExpenseCategory? category;
  final double? total;
  final DateTime? due;
  final DateTime? issued;
  final String? number;
  final DateTime? from;
  final DateTime? to;
  final double? kwh;
  final double? smc;

  /// €/kWh of the «Quota per consumi», before taxes.
  final double? netPrice;

  /// The excise on a kWh, in €, and the VAT as a share (0.10).
  final double? excise;
  final double? vat;

  /// What one more kWh costs with its taxes: the price for the page's
  /// electricity. Not the total divided by the kWh, which would also charge
  /// the computer with the standing charges.
  double? get tariff {
    final net = netPrice;
    if (net == null) return null;
    final full = (net + (excise ?? 0)) * (1 + (vat ?? 0));
    return (full * 10000).round() / 10000;
  }

  bool get withTaxes => vat != null;

  /// Nothing worth proposing was found.
  bool get empty => total == null && due == null && supplier == null;
}

BillReading readBill(PdfText text) {
  final page = _Page(text.segments);
  final plain = text.plain;
  final lower = plain.toLowerCase();
  final supplier = _supplier(plain);
  final category = _category(lower, supplier?.$2);
  final electric = category == ExpenseCategory.electricity;

  final total = page.find(_totalLabels, _money, after: _moneyOf);
  final due = page.find(_dueLabels, _date, after: _dateOf);
  final issued = page.find(_issuedLabels, _date, after: _dateOf);
  final number = page.find(
    [
      RegExp(
        r'(?:numero|n\.?|nr\.?|n°)\s*(?:della\s+|di\s+)?(?:fattura|bolletta|documento)[^:]{0,60}:?|(?:fattura|bolletta)[^:\d]{0,30}(?:n\.|nr\.?|n°|numero)\s*:?',
        caseSensitive: false,
      ),
    ],
    RegExp(r'\b(?=[A-Z\d/-]*\d{3})[A-Z\d][A-Z\d/-]{4,24}\b'),
    after: (m) => _dateOf(_date.firstMatch(m[0]!)) == null ? m[0] : null,
  );
  final (from, to) = _period(page) ?? (null, null);
  final price = electric ? _netPrice(page) : null;
  return BillReading(
    supplier: supplier?.$1,
    category: category,
    total: total,
    due: due,
    issued: issued,
    number: number,
    from: from,
    to: to,
    kwh: electric
        ? page.find(
            _consumption,
            RegExp(
              r'(\d[\d.]*(?:,\d+)?)\s*kwh\b(?!\s*/)',
              caseSensitive: false,
            ),
            after: (m) => parseItalian(m[1]!),
          )
        : null,
    smc: category == ExpenseCategory.gas
        ? page.find(
            _consumption,
            RegExp(r'(\d[\d.]*(?:,\d+)?)\s*smc\b', caseSensitive: false),
            after: (m) => parseItalian(m[1]!),
          )
        : null,
    netPrice: price,
    excise: price == null
        ? null
        : _first(
            RegExp(
              r'accis[ae][^\n]{0,60}?(\d[\d.]*,\d+)\s*€\s*/\s*kwh',
              caseSensitive: false,
            ),
            plain,
            max: 0.1,
          ),
    vat: price == null ? null : _vat(plain),
  );
}

/// «1.234,56» as a number; null when it is not one.
double? parseItalian(String text) {
  final t = text.trim();
  if (!RegExp(r'^\d{1,3}(?:\.\d{3})*(?:,\d+)?$|^\d+(?:,\d+)?$').hasMatch(t)) {
    return null;
  }
  return double.tryParse(t.replaceAll('.', '').replaceAll(',', '.'));
}

double? _first(RegExp re, String text, {double max = double.infinity}) {
  for (final m in re.allMatches(text)) {
    final v = parseItalian(m[1]!);
    if (v != null && v > 0 && v <= max) return v;
  }
  return null;
}

double? _vat(String plain) {
  // «IVA 10%» or «10% IVA»; the rate most of the bill is taxed at is the
  // first one that the bill names.
  final m = RegExp(
    r'iva[^\n%]{0,40}?\b(4|5|10|22)\s?(?:,00)?\s?%|\b(4|5|10|22)\s?(?:,00)?\s?%[^\n]{0,20}iva',
    caseSensitive: false,
  ).firstMatch(plain);
  if (m == null) return null;
  return int.parse(m[1] ?? m[2]!) / 100;
}

// ---------------------------------------------------------------- figures

/// «€ 84,20», «84,20», «84 €»: a bare figure needs its cents, or every
/// number of the page would be money.
final _money = RegExp(
  r'(?:€|eur(?:o)?)\s*(-?\d{1,3}(?:\.\d{3})+(?:,\d{2})?|-?\d+(?:,\d{2})?)(?![\d,])'
  r'|(?<![\d,.])(-?\d{1,3}(?:\.\d{3})*,\d{2}|-?\d+,\d{2})(?!\d)(?!\s*(?:%|kw|smc|€\s*/|euro\s*/))'
  r'|(?<![\d,.])(-?\d{1,3}(?:\.\d{3})+|-?\d+)\s*€(?!\s*/)',
  caseSensitive: false,
);

double? _moneyOf(RegExpMatch m) {
  final text = (m[1] ?? m[2] ?? m[3])!;
  final v = parseItalian(text.replaceFirst('-', ''));
  // A credit is not something to pay, and a zero is an empty box.
  return v == null || v == 0 || text.startsWith('-') ? null : v;
}

const _months = [
  'gennaio', 'febbraio', 'marzo', 'aprile', 'maggio', 'giugno', //
  'luglio', 'agosto', 'settembre', 'ottobre', 'novembre', 'dicembre',
];
final _monthNames = _months.join('|');

final _date = RegExp(
  r'(?<!\d)(\d{1,2})[/.\-](\d{1,2})[/.\-](\d{4}|\d{2})(?!\d)|(?<!\d)(\d{1,2})°?\s+('
  '$_monthNames'
  r')\s+(\d{4})',
  caseSensitive: false,
);

DateTime? _dateOf(RegExpMatch? m) {
  if (m == null) return null;
  final byName = m[5] != null;
  final day = int.parse(byName ? m[4]! : m[1]!);
  final month = byName
      ? _months.indexOf(m[5]!.toLowerCase()) + 1
      : int.parse(m[2]!);
  var year = int.parse(byName ? m[6]! : m[3]!);
  if (year < 100) year += 2000;
  if (year < 2000 || year > 2100 || month < 1 || month > 12) return null;
  final d = DateTime(year, month, day);
  return d.month == month && d.day == day ? d : null;
}

// ----------------------------------------------------------------- labels

RegExp _i(String s) => RegExp(s, caseSensitive: false);

/// From the surest to the vaguest: the first that finds a value wins.
final _totalLabels = [
  _i(r'(?:importo\s+)?totale\s+da\s+pagare'),
  _i(r'importo\s+da\s+pagare|quanto\s+devo\s+pagare|da\s+pagare\s+entro'),
  _i(r'totale\s+(?:della\s+)?(?:bolletta|fattura|documento)'),
  _i(r'importo\s+(?:totale|bolletta|fattura)|\bda\s+pagare\b'),
  _i(r'^\s*totale\b'),
];

final _dueLabels = [
  _i(r'termine\s+di\s+pagamento|scadenza\s+(?:del\s+)?pagamento'),
  _i(r'da\s+pagare\s+entro|pagare\s+entro|entro\s+il'),
  _i(r'data\s+(?:di\s+)?scadenza(?!\s+(?:del|delle))|\bscade\b'),
  _i(r'^\s*scadenza\s*:?\s*$|scadenza\s*:|scadenza\s+(?:il\s+)?\d'),
  _i(r'addebit\w+[^\n]{0,60}\bil\b|addebito'),
];

final _issuedLabels = [
  _i(r'data\s+(?:di\s+)?emissione|emess[ao]\s+il'),
  _i(r'data\s+(?:della\s+)?(?:fattura|bolletta|documento)'),
  _i(r'(?:fattura|bolletta)[^\n]{0,60}\bdel\b'),
];

final _consumption = [
  _i(r'consumo\s+totale\s+fatturato|totale\s+consumi?\s+fatturat'),
  _i(r'consumi?\s+fatturat[oi]'),
  _i(r'quota\s+(?:per\s+)?(?:i\s+)?consumi'),
  _i(r'\bconsum[oi]\b(?!\s+annu)'),
];

/// «Quota per consumi»: 180 kWh x 0,18 €/kWh. The first price beside or just
/// under the label, not the ones it is made of («di cui…»).
double? _netPrice(_Page page) => page.find(
  [_i(r'^quota\s+(?:per\s+)?(?:i\s+)?consumi\b')],
  row: true,
  RegExp(r'(\d[\d.]*,\d+)\s*(?:€|euro)\s*/\s*kwh', caseSensitive: false),
  after: (m) {
    final v = parseItalian(m[1]!);
    return v == null || v <= 0.01 || v > 2 ? null : v;
  },
);

(DateTime, DateTime)? _period(_Page page) {
  final labels = [
    _i(
      r'periodo\s+(?:oggetto\s+)?(?:di\s+)?(?:fatturazione|riferimento|fatturato)',
    ),
    _i(r'\bperiodo\b|competenza'),
  ];
  final range = RegExp(
    '(?:dal\\s+)?(${_date.pattern})\\s*(?:al|-|–|a)\\s*(${_date.pattern})',
    caseSensitive: false,
  );
  final dates = page.find(
    labels,
    range,
    after: (m) {
      final both = _date.allMatches(m[0]!).map(_dateOf).toList();
      if (both.length < 2 || both[0] == null || both[1] == null) return null;
      return both[0]!.isAfter(both[1]!) ? null : (both[0]!, both[1]!);
    },
  );
  if (dates != null) return dates;
  return page.find(
    labels,
    RegExp(
      '\\b($_monthNames)(?:\\s+(\\d{4}))?(?:\\s*[-–/]\\s*($_monthNames))?\\s*(\\d{4})?',
      caseSensitive: false,
    ),
    after: (m) {
      final last = m[4] ?? m[2];
      if (last == null) return null;
      final toYear = int.parse(last);
      final a = _months.indexOf(m[1]!.toLowerCase()) + 1;
      final b = m[3] == null ? a : _months.indexOf(m[3]!.toLowerCase()) + 1;
      final fromYear = m[2] != null
          ? int.parse(m[2]!)
          : (a > b ? toYear - 1 : toYear);
      return (DateTime(fromYear, a), DateTime(toYear, b + 1, 0));
    },
  );
}

// ---------------------------------------------------------- who and what

/// Who sends bills in Italy, by the names written on them.
const _suppliers = <(String, String, ExpenseCategory?)>[
  ('Servizio Elettrico Nazionale', 'servizio elettrico nazionale', null),
  ('Enel Energia', r'enel\s+energia|enel\.it', null),
  ('Plenitude', r'plenitude|eni\s+gas\s+e\s+luce', null),
  ('A2A Energia', r'a2a', null),
  ('Edison Energia', r'edison', null),
  ('Hera Comm', r'hera\s*comm|gruppo\s+hera', null),
  ('Iren', r'iren\s+mercato|\biren\b', null),
  ('Acea Energia', r'acea\s+energia', null),
  ('Acea ATO 2', r'acea\s+ato', ExpenseCategory.water),
  ('Sorgenia', r'sorgenia', null),
  ('Octopus Energy', r'octopus', null),
  ('Illumia', r'illumia', null),
  ('Pulsee', r'pulsee', null),
  ('NeN', r'\bnen\s+(?:energia|srl|s\.r\.l)|nen\.it', null),
  ('E.ON', r'\be\.on\b|eon-energia', null),
  ('Engie', r'\bengie\b', null),
  ('Wekiwi', r'wekiwi', null),
  ('Dolomiti Energia', r'dolomiti\s+energia', null),
  ('AGSM AIM', r'agsm', null),
  ('Axpo', r'\baxpo\b', null),
  ('Alperia', r'alperia', null),
  ('Duferco Energia', r'duferco', null),
  ('Optima', r'optima\s+italia', null),
  ('Poste Energia', r'poste\s*(?:pay|italiane)?\s+energia|postepay', null),
  ('Tate', r'tate\.it', null),
  ('Fastweb', r'fastweb', ExpenseCategory.internet),
  (
    'TIM',
    r'\btim\s+s\.?p\.?a|telecom\s+italia|tim\.it',
    ExpenseCategory.internet,
  ),
  ('Vodafone', r'vodafone', ExpenseCategory.internet),
  ('WINDTRE', r'wind\s?tre', ExpenseCategory.internet),
  ('iliad', r'\biliad\b', ExpenseCategory.internet),
  ('Sky', r'sky\s+italia|sky\s+wifi', ExpenseCategory.internet),
  ('Tiscali', r'tiscali', ExpenseCategory.internet),
  ('EOLO', r'\beolo\s+s\.?p\.?a|eolo\.it', ExpenseCategory.internet),
  ('MM', r'mm\s+s\.?p\.?a\.?|mmspa', ExpenseCategory.water),
  ('SMAT', r'\bsmat\b', ExpenseCategory.water),
  ('Publiacqua', r'publiacqua', ExpenseCategory.water),
  ('Acquedotto Pugliese', r'acquedotto\s+pugliese', ExpenseCategory.water),
  ('ABC Napoli', r'abc\s+napoli', ExpenseCategory.water),
];

(String, ExpenseCategory?)? _supplier(String plain) {
  (String, ExpenseCategory?)? best;
  var most = 0;
  for (final (name, pattern, category) in _suppliers) {
    final n = _i(pattern).allMatches(plain).length;
    if (n > most) {
      most = n;
      best = (name, category);
    }
  }
  if (best != null) return best;
  // An unknown one still signs itself with its legal form.
  final company = RegExp(
    r'^(.{2,40}?)\s*,?\s*(?:s\.?\s?p\.?\s?a|s\.?\s?r\.?\s?l)\b',
    caseSensitive: false,
    multiLine: true,
  );
  for (final m in company.allMatches(plain)) {
    final name = m[1]!.trim();
    // The network's company is on every bill, for the faults.
    if (!_i(r'distribuzione|areti|unareti|ireti').hasMatch(name)) {
      return (name, null);
    }
  }
  return null;
}

ExpenseCategory? _category(String lower, ExpenseCategory? supplier) {
  int n(String pattern) => RegExp(pattern).allMatches(lower).length;
  final scores = {
    ExpenseCategory.electricity: n(r'\bkwh\b|\bpod\b|energia elettrica'),
    ExpenseCategory.gas: n(r'\bsmc\b|\bpdr\b|gas naturale'),
    ExpenseCategory.water: n(
      r'servizio idrico|acquedotto|fognatura|depurazione',
    ),
    ExpenseCategory.internet: n(r'\bfibra\b|\binternet\b|\badsl\b'),
    ExpenseCategory.phone: n(r'\bsim\b|\bgiga\b|traffico voce'),
  };
  if (supplier != null) return supplier;
  final best = scores.entries.reduce((a, b) => b.value > a.value ? b : a);
  return best.value < 2 ? null : best.key;
}

// ---------------------------------------------------------------- finding

/// The words of a bill as they stand on the paper. A value is looked for
/// where an eye would: after its label, beside it, under it.
class _Page {
  _Page(this.segments);
  final List<PdfSegment> segments;

  T? find<T extends Object>(
    List<RegExp> labels,
    RegExp value, {
    required T? Function(RegExpMatch m) after,
    bool row = false,
  }) {
    T? inside(String text) {
      for (final m in value.allMatches(text)) {
        final v = after(m);
        if (v != null) return v;
      }
      return null;
    }

    for (final label in labels) {
      for (final s in segments) {
        final m = label.firstMatch(s.text);
        if (m == null) continue;
        // A due date reads «scadenza 12/01»: the label may have eaten part
        // of the value, so the rest starts from the label's last word.
        final rest = s.text.substring(
          math.max(m.start, m.end - (RegExp(r'\d$').hasMatch(m[0]!) ? 1 : 0)),
        );
        final own = inside(rest);
        if (own != null) return own;

        final near = [
          for (final o in segments)
            if (o != s && o.page == s.page)
              if (_distance(s, o, row) case final d?) (d, o),
        ]..sort((a, b) => a.$1.compareTo(b.$1));
        for (final (_, o) in near) {
          final v = inside(o.text);
          if (v != null) return v;
        }
      }
    }
    return null;
  }

  /// How far [o] is from the label [s] for the eye; null when it is not
  /// where a value would be. With [row] the label is the title of the row
  /// under it, whose figures may be on the other side of the page.
  double? _distance(PdfSegment s, PdfSegment o, bool row) {
    final size = math.max(s.size, o.size);
    final down = o.y - s.y;
    if (down.abs() <= size * 0.6 && o.x >= s.right - 1) {
      return (o.x - s.right) / 6;
    }
    // Under it, in its column: a few lines at most.
    if (down > 0 && down <= math.max(size * 2, s.size * 3.6)) {
      final overlap = math.min(s.right, o.right) - math.max(s.x, o.x);
      final aside = overlap > 0 ? 0.0 : -overlap;
      if (row) return down * 1.5 + aside / 1000;
      if (aside > s.size * 14) return null;
      return down * 1.5 + aside;
    }
    return null;
  }
}
