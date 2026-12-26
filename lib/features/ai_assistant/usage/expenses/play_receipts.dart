/// The subscriptions that the receipts of Google Play tell of.
///
/// Google writes the receipts in the account's language, so what is looked
/// for is what does not change with it: the order number, «name (app)» and a
/// price with its period. What cannot be read is counted, never guessed.
library;

import '../../../../core/google/gmail_receipts.dart';
import 'expense.dart';
import 'google_subscriptions.dart';

class PlayReading {
  const PlayReading(this.found, {this.unread = 0});

  final List<GoogleSubscription> found;

  /// Mails about a subscription that were not understood.
  final int unread;
}

/// How long after the renewal day a receipt may still come (the card was
/// refused, Google tries again) before the subscription counts as over.
const _grace = 5;

PlayReading readPlayReceipts(List<PlayMail> mails, DateTime now) {
  final byTitle = <String, List<_Receipt>>{};
  final ends = <_End>[];
  var unread = 0;
  for (final mail in mails) {
    final about = _subscription.hasMatch(mail.subject);
    if (_refund.hasMatch(mail.subject)) continue;
    if (about && _cancel.hasMatch(mail.subject)) {
      ends.add(_End(mail));
      continue;
    }
    final receipts = _receipts(mail);
    if (receipts.isNotEmpty) {
      for (final r in receipts) {
        (byTitle[r.title] ??= []).add(r);
      }
    } else if (mail.texts.any(
      (t) => _order.hasMatch(t) && _renewing.hasMatch(t),
    )) {
      unread++;
    }
  }
  // Every cancellation speaks of one subscription; the newest one counts.
  final endOf = <String, _End>{};
  for (final end in ends) {
    final title = end.of(byTitle.keys);
    if (title == null) {
      unread++;
    } else if (endOf[title]?.received.isAfter(end.received) != true) {
      endOf[title] = end;
    }
  }
  return PlayReading([
    for (final MapEntry(key: title, value: all) in byTitle.entries)
      _subscriptionOf(title, all, endOf[title], now),
  ], unread: unread);
}

GoogleSubscription _subscriptionOf(
  String title,
  List<_Receipt> all,
  _End? end,
  DateTime now,
) {
  all.sort((a, b) => a.received.compareTo(b.received));
  final last = all.last;
  final today = _dayOf(now);
  // A trial is not a payment: the first one comes when it ends.
  var renews = last.trialEnds ?? last.every.occurrence(last.day, 1);
  String? state;
  DateTime? expires;
  if (end != null && end.received.isAfter(last.received)) {
    state = 'CANCELLED';
    expires = _before(end.lasts ?? renews);
  } else if (renews.isBefore(today)) {
    final late = DateTime(renews.year, renews.month, renews.day + _grace);
    if (late.isBefore(today)) {
      state = 'EXPIRED';
      expires = _before(renews);
    } else {
      renews = last.every.occurrence(last.trialEnds ?? last.day, 2);
    }
  }
  final paid = all.where((r) => r.trialEnds == null);
  return GoogleSubscription(
    title: title,
    amount: last.amount,
    currency: last.currency,
    every: last.every,
    renews: state == null ? renews : null,
    expires: expires,
    state: state,
    since: _since(paid.toList(), last.every),
  );
}

/// The first of the payments that follow one another up to the last.
DateTime? _since(List<_Receipt> paid, Recurrence every) {
  if (paid.isEmpty) return null;
  final last = paid.last.day;
  for (final r in paid) {
    for (var n = 0; n <= 400; n++) {
      final d = every.occurrence(r.day, n);
      if (d == last) return r.day;
      if (d.isAfter(last)) break;
    }
  }
  return last;
}

class _Receipt {
  const _Receipt({
    required this.title,
    required this.amount,
    required this.currency,
    required this.every,
    required this.received,
    this.trialEnds,
  });

  final String title;
  final double amount;
  final String currency;
  final Recurrence every;
  final DateTime received;
  final DateTime? trialEnds;

  DateTime get day => _dayOf(received);
}

/// A mail that says that a subscription ends.
class _End {
  _End(PlayMail mail)
    : received = mail.received,
      text = [
        mail.subject,
        for (final t in mail.texts) ..._lines(t).take(12),
      ].join('\n').toLowerCase(),
      lasts = mail.texts
          .map((t) => _dayAfter(_lines(t).take(12).join('\n'), mail.received))
          .nonNulls
          .firstOrNull;

  final DateTime received;
  final String text;
  final DateTime? lasts;

  /// Which one it names: by its whole name, or by the app when only one of
  /// them is of that app. Null when it is not sure.
  String? of(Iterable<String> titles) {
    bool names(String s) => s.length > 1 && text.contains(s.toLowerCase());
    for (final part in [(String t) => t, _nameOf, _appOf]) {
      final which = titles.where((t) => names(part(t))).toList();
      if (which.length == 1) return which.single;
      if (which.isNotEmpty) return null;
    }
    return null;
  }
}

final _order = RegExp(r'\bGPA\.\d');
final _app = RegExp(r'[(（]([^()（）]{1,80})[)）]$');

String _appOf(String title) => _app.firstMatch(title)?[1]?.trim() ?? title;
String _nameOf(String title) => title.replaceFirst(_app, '').trim();

/// «Telegram Premium (Telegram)» → «Telegram Premium»: the app only when the
/// name does not say it already.
String _short(String title) {
  final name = _nameOf(title);
  return name.toLowerCase().contains(_appOf(title).toLowerCase())
      ? name
      : title;
}

/// Bounded: a mail is written by others.
List<String> _lines(String text) => [
  for (final line in text.split('\n').take(2000))
    if (line.replaceAll(RegExp(r'[\s*]+'), ' ').trim() case final l
        when l.isNotEmpty)
      l.length > 300 ? l.substring(0, 300) : l,
].take(400).toList();

const _sign = r'(?:[A-Z]{0,3}\p{Sc}|[A-Z]{3}|Rp|RM|zł|Kč|kr|Ft|lei|TL)';
final _price = RegExp(
  '((?:$_sign\\s?)?\\d[\\d.,\\s]*(?:$_sign)?)\\s*'
  r"(?:/|\b(?:al|all['’]|per|every|ogni|por|pro|par|cada)(?=\s|\p{L}|\d)|每)\s*"
  r'(\d{1,3}\s*)?'
  '(${_units.keys.join('|')})'
  r'(?![\p{L}])',
  unicode: true,
  caseSensitive: false,
);

/// The words of a period in the languages Google writes in; the longer ones
/// first, where one begins like another.
const _units = {
  'months?|mesi|mese|meses|mes|mês|mois|monate?|个月|個月|月': RecurrenceUnit.month,
  'years?|yr|anno|anni|años?|anos?|ans?|jahre?|年': RecurrenceUnit.year,
  'weeks?|wk|settiman[ae]|semanas?|semaines?|wochen?|周|週': RecurrenceUnit.week,
  'days?|giorn[oi]|días?|dias?|jours?|tage?|天|日': RecurrenceUnit.day,
};

Recurrence? _every(RegExpMatch m) {
  final word = m[3]!.toLowerCase();
  final count = int.tryParse(m[2]?.trim() ?? '1') ?? 1;
  for (final MapEntry(key: words, value: unit) in _units.entries) {
    if (RegExp('^(?:$words)\$', unicode: true).hasMatch(word) && count > 0) {
      return Recurrence(count, unit);
    }
  }
  return null;
}

List<_Receipt> _receipts(PlayMail mail) {
  for (final text in mail.texts) {
    if (!_order.hasMatch(text)) continue;
    final lines = _lines(text);
    final trial = _trialEnd(lines, mail.received);
    final found = <_Receipt>[];
    // «Total: € 5,39/month»: with one item, what is really paid.
    (double, String, Recurrence)? total;
    for (var i = 0; i < lines.length; i++) {
      final m = _price.allMatches(lines[i]).lastOrNull;
      if (m == null || !hasGoogleCurrency(m[1]!)) continue;
      final price = parseGooglePrice(m[1]);
      final every = _every(m);
      if (price == null || every == null) continue;
      final title = _title(lines, i, lines[i].substring(0, m.start).trim());
      if (title == null) {
        total = (price.$1, price.$2, every);
        continue;
      }
      if (found.any((r) => r.title == title)) continue;
      found.add(
        _Receipt(
          title: title,
          amount: price.$1,
          currency: price.$2,
          every: every,
          received: mail.received,
          trialEnds: trial,
        ),
      );
    }
    if (found.isEmpty) continue;
    if (found case [final r] when total != null) {
      final (amount, currency, every) = total;
      // Taxes added to the price, not another figure of the mail.
      if (currency == r.currency &&
          every == r.every &&
          amount > r.amount &&
          amount < r.amount * 1.4) {
        return [
          _Receipt(
            title: r.title,
            amount: amount,
            currency: currency,
            every: every,
            received: r.received,
            trialEnds: r.trialEnds,
          ),
        ];
      }
    }
    return found;
  }
  return const [];
}

/// The name that the price of line [i] belongs to: before it on the same
/// line, or on one of those above. Always «name (app)», as Google writes it:
/// a sentence or a label is not a name.
String? _title(List<String> lines, int i, String before) {
  bool isTitle(String s) => s.length <= 160 && _app.hasMatch(s);
  if (before.isNotEmpty) return isTitle(before) ? _short(before) : null;
  for (var k = i - 1; k >= 0 && k >= i - 3; k--) {
    if (isTitle(lines[k])) return _short(lines[k]);
    if (_price.hasMatch(lines[k]) || lines[k].endsWith(':')) return null;
  }
  return null;
}

DateTime? _trialEnd(List<String> lines, DateTime received) {
  for (var i = 0; i < lines.length; i++) {
    if (!_trial.hasMatch(lines[i])) continue;
    // The day may be on the next line.
    final text = lines.skip(i).take(2).join(' ');
    if (_dayAfter(text, received) case final d?) return d;
  }
  return null;
}

/// The first day written in [text] that is after [from].
DateTime? _dayAfter(String text, DateTime from) {
  final days = <(int, DateTime)>[];
  void add(int at, String y, int? month, String d) {
    if (month == null) return;
    final day = DateTime(int.parse(y), month, int.parse(d));
    if (day.isAfter(from) && day.difference(from).inDays < 800) {
      days.add((at, day));
    }
  }

  for (final m in _dayFirst.allMatches(text)) {
    add(m.start, m[3]!, _month(m[2]!), m[1]!);
  }
  for (final m in _monthFirst.allMatches(text)) {
    add(m.start, m[3]!, _month(m[1]!), m[2]!);
  }
  for (final m in _yearFirst.allMatches(text)) {
    add(m.start, m[1]!, int.parse(m[2]!), m[3]!);
  }
  days.sort((a, b) => a.$1.compareTo(b.$1));
  return days.firstOrNull?.$2;
}

final _dayFirst = RegExp(
  r'(?<!\d)(\d{1,2})[º°.]?\s(?:de\s)?(\p{L}{3,10})\.?,?\s(?:de\s)?(20\d\d)',
  unicode: true,
);
final _monthFirst = RegExp(
  r'(\p{L}{3,10})\.?\s(\d{1,2}),?\s(20\d\d)',
  unicode: true,
);
final _yearFirst = RegExp(
  r'(20\d\d)\s?[年/-]\s?(\d{1,2})\s?[月/-]\s?(\d{1,2})(?!\d)',
);

/// English, Italian, Spanish and Portuguese: the first three letters do.
int? _month(String word) => const {
  'jan': 1, 'gen': 1, 'ene': 1, //
  'feb': 2, 'fev': 2,
  'mar': 3,
  'apr': 4, 'abr': 4,
  'may': 5, 'mag': 5, 'mai': 5,
  'jun': 6, 'giu': 6,
  'jul': 7, 'lug': 7,
  'aug': 8, 'ago': 8,
  'sep': 9, 'set': 9,
  'oct': 10, 'ott': 10, 'out': 10,
  'nov': 11,
  'dec': 12, 'dic': 12, 'dez': 12,
}[word.toLowerCase().substring(0, 3)];

RegExp _words(String any) => RegExp(any, caseSensitive: false, unicode: true);

final _subscription = _words(
  'abbonament|subscription|suscripci|assinatura|订阅|訂閱',
);
final _cancel = _words(
  'cancel|annullat|annullament|disdett|disdic|interrott|terminat|scadut|'
  'expired|will end|ended|取消|到期',
);
final _refund = _words('refund|rimbors|reembols|退款');
final _renewing = _words(
  r'auto-?\s?renew|has renewed|subscription from|rinnov|abbonamento a|'
  'renovaci|renovaç|se renueva|自动续|自動續|续订|續訂',
);
final _trial = _words(
  r'\btrial|\bprova\b|\bprueba\b|\bteste\b|avaliação|试用|試用',
);

DateTime _dayOf(DateTime d) => DateTime(d.year, d.month, d.day);
DateTime _before(DateTime d) => DateTime(d.year, d.month, d.day - 1);
