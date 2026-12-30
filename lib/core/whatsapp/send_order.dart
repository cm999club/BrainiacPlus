import 'openwa_client.dart';

/// Whether the person's own words order a WhatsApp message to a chat (spec
/// 2026-12-30-background-connector-approvals): «manda a Marco su WhatsApp
/// che arrivo alle 8» does, and that message goes out without a card.
///
/// A small grammar, not a model, and it only ever says yes to what is
/// written plainly: a send verb that opens the sentence, not denied, no «if»
/// before it, no word that asks to look first, and after «a / to» the whole
/// name of exactly one chat. Everything else is a card. Pure Dart.
class SendOrder {
  const SendOrder._(this.chatIds, this.typed, this.timed);

  static const none = SendOrder._({}, null, false);

  /// The chats the words name, whole and without doubt.
  final Set<String> chatIds;

  /// What was written where the recipient goes, as typed, when it is not the
  /// name of a chat: «Hai scritto …» on the card. Null when all matched.
  final String? typed;

  /// The words give the send a time of its own («manda domani alle 9 a …»),
  /// not one the message talks about («… che arrivo alle 8»).
  final bool timed;

  bool covers(WaChat chat) => chatIds.contains(chat.id);

  /// The words name WhatsApp and order a send: a job that ends without one
  /// owes the person a reason.
  static bool asksToSend(String words) {
    final t = _tokens(words);
    return _namesWhatsapp(t) && !_hold(t) && _verb(t) >= 0;
  }

  /// Reads [words] against the chats of the person's WhatsApp.
  static SendOrder read(String words, List<WaChat> chats) {
    final t = _tokens(words);
    if (!_namesWhatsapp(t) || _hold(t)) return none;
    final verb = _verb(t);
    if (verb < 0) return none;
    var at = _destination(t, verb);
    if (at < 0) return none;

    final ids = <String>{};
    String? typed;
    while (at < t.length) {
      var groupsOnly = false;
      while (at < t.length && _beforeName.contains(t[at].word)) {
        groupsOnly |= _groupWords.contains(t[at].word);
        at++;
      }
      final hit = _chatAt(t, at, chats, groupsOnly: groupsOnly);
      if (hit == null) {
        typed = _slot(t, at);
        break;
      }
      ids.add(hit.chat.id);
      at = hit.end;
      if (at >= t.length || !_joins.contains(t[at].word)) break;
      at++;
      // «a Marco e al gruppo Calcetto»; after «e» something that is no chat
      // is the message going on, not a name spelled badly.
      final again = at < t.length && _prepositions.contains(t[at].word);
      if (again) at++;
      var name = at;
      while (name < t.length && _beforeName.contains(t[name].word)) {
        name++;
      }
      if (!again && _chatAt(t, name, chats, groupsOnly: false) == null) break;
    }
    return SendOrder._(ids, typed, _timed(t, verb));
  }

  static const _wa = {'whatsapp', 'whatsap', 'watsapp', 'whattsapp', 'wa'};

  static const _verbs = {
    // it
    'manda', 'mandagli', 'mandale', 'invia', 'inviagli', 'inviale',
    'spedisci', 'scrivi', 'scrivigli', 'scrivile',
    // en
    'send', 'message', 'text', 'write',
    // es, pt
    'envia', 'enviale', 'escribe', 'escribele', 'escreve',
    'escreva', 'envie', 'mande',
  };

  /// What may stand between the start of a sentence and its verb.
  static const _leads = {
    'e', 'ed', 'and', 'y', 'poi', 'then', 'please', 'per', 'favore', 'favor',
    'por', 'ora', 'adesso', 'now', 'ok', 'subito', 'ciao', 'core', 'brainiac',
    'brainiacplus', 'quindi', 'allora', 'luego', 'su', 'via', 'con', 'on',
    'en', ..._wa, //
  };

  static const _denials = {
    'non', 'not', 'dont', 'never', 'mai', 'no', 'nao', 'nunca', 'senza',
    'without', 'sin', 'sem', //
  };

  static const _conditions = {
    'se', 'if', 'si', 'quando', 'when', 'cuando', 'appena', 'finche',
    'unless', 'until', 'dopo', 'after', //
  };

  /// Words that ask to look before anything goes out, or for a draft.
  static const _holds = {
    'bozza', 'bozze', 'draft', 'borrador', 'rascunho', 'conferma',
    'confermo', 'confermare', 'confirm', 'confirmar', 'confirmo', 'chiedimi',
    'preguntame', 'approvo', 'approve', 'approvare', 'mostrami', 'mostramelo',
    'fammi', 'fammelo', 'muestrame', 'controllo', 'rileggo', 'aspetta',
    'wait', 'espera', 'prepara', 'preparami', 'prepare', //
  };

  static const _prepositions = {
    'a', 'ad', 'al', 'allo', 'alla', 'all', 'ai', 'agli', 'alle', //
    'to', 'para', 'ao', 'aos', 'as',
  };

  static const _groupWords = {'gruppo', 'group', 'grupo'};

  static const _beforeName = {
    ..._groupWords, 'chat', 'contatto', 'contact', 'numero', 'number', 'the',
    'mio', 'mia', 'my', 'o', 'el', 'la', //
  };

  static const _joins = {',', 'e', 'ed', 'and', 'y', '&'};

  /// Where the message begins: what comes after is what to say, not whom to.
  static const _content = {
    'che', 'dicendo', 'dicendogli', 'dicendole', 'dire', 'scritto', 'testo',
    'that', 'saying', 'que', 'diciendo', 'dizendo', '|', ',', //
  };

  /// What may follow a whole name. Anything else («Marco Rossi» when only
  /// «Marco» is a chat) means the name goes on, so it is not that chat.
  static const _after = {
    '|', ',', '&', 'e', 'ed', 'and', 'y', 'su', 'via', 'con', 'on', 'en',
    'un', 'una', 'uno', 'il', 'lo', 'i', 'gli', 'le', 'questo', 'questa',
    'che', 'dicendo', 'that', 'this', 'a', 'an', 'saying', 'que', 'este',
    'esta', 'um', 'uma', 'domani', 'oggi', 'stasera', 'alle', 'tomorrow',
    'today', 'at', 'now', 'ora', 'adesso', 'subito', 'inoltre', 'per',
    'por', ..._wa, //
  };

  static List<({String word, String raw})> _tokens(String words) {
    // What stands between quotes is somebody's words, or the message: a verb
    // in there orders nothing. A name in quotes is still read as a name.
    final out = <({String word, String raw})>[];
    final parts = RegExp(
      r'''[\p{L}\p{N}\p{M}'’+]+|[;.:!?\n\r()"«»“”]|,|&''',
      unicode: true,
    ).allMatches(words);
    for (final m in parts) {
      final raw = m.group(0)!;
      if (raw == ',' || raw == '&') {
        out.add((word: raw, raw: raw));
        continue;
      }
      if (RegExp(r'^[;.:!?\n\r()"«»“”]$').hasMatch(raw)) {
        final quote = '"«»“”'.contains(raw);
        out.add((word: quote ? '"' : '|', raw: raw));
        continue;
      }
      final folded = foldName(raw.replaceAll(RegExp("['’]"), ' '));
      if (folded == 'don t') {
        out.add((word: 'dont', raw: raw));
        continue;
      }
      for (final w in folded.split(' ')) {
        if (w.isNotEmpty) out.add((word: w, raw: raw));
      }
    }
    return out;
  }

  static bool _namesWhatsapp(List<({String word, String raw})> t) =>
      t.any((e) => _wa.contains(e.word));

  static bool _hold(List<({String word, String raw})> t) =>
      t.any((e) => _holds.contains(e.word)) ||
      [
        for (var i = 0; i + 1 < t.length; i++)
          (t[i].word == 'prima' && t[i + 1].word == 'di') ||
              (t[i].word == 'antes' && t[i + 1].word == 'de') ||
              (t[i].word == 'before' && t[i + 1].word == 'sending') ||
              (t[i].word == 'ask' && t[i + 1].word == 'me') ||
              (t[i].word == 'show' && t[i + 1].word == 'me'),
      ].any((x) => x);

  /// The first send verb that opens a sentence; -1 when there is none, or
  /// when a condition or a denial comes before it.
  static int _verb(List<({String word, String raw})> t) {
    var quoted = false;
    for (var i = 0; i < t.length; i++) {
      final w = t[i].word;
      if (w == '"') {
        quoted = !quoted;
        continue;
      }
      if (quoted) continue;
      if (_conditions.contains(w) || _denials.contains(w)) return -1;
      if (!_verbs.contains(w)) continue;
      var opens = true;
      for (var j = i - 1; j >= 0 && t[j].word != '|'; j--) {
        if (t[j].word == ',') break;
        if (!_leads.contains(t[j].word)) {
          opens = false;
          break;
        }
      }
      // The first one decides: a second «scrivi a …» may be part of what
      // the message says.
      return opens ? i : -1;
    }
    return -1;
  }

  /// Where the recipient starts after the verb at [verb]; -1 if unsaid.
  static int _destination(List<({String word, String raw})> t, int verb) {
    for (var i = verb + 1; i < t.length; i++) {
      final w = t[i].word;
      // «alle 9», «a 100 persone»: an hour or a count, unless a phone
      // number follows.
      if (_prepositions.contains(w)) {
        final next = i + 1 < t.length ? t[i + 1].word : '';
        final after = i + 2 < t.length ? t[i + 2].word : '';
        if (RegExp(r'^\d{1,2}$').hasMatch(next) &&
            !RegExp(r'^\d{2}').hasMatch(after)) {
          continue;
        }
        return i + 1;
      }
      if (_content.contains(w) || w == '"') return -1;
      // «scrivi di venire a casa»: from here on it is the message.
      if (w == 'di' &&
          i + 1 < t.length &&
          RegExp(r'(are|ere|ire|rsi)$').hasMatch(t[i + 1].word)) {
        return -1;
      }
    }
    return -1;
  }

  static const _days = {
    'domani', 'dopodomani', 'stasera', 'stanotte', 'tomorrow', 'tonight',
    'manana', 'amanha', 'lunedi', 'martedi', 'mercoledi', 'giovedi',
    'venerdi', 'sabato', 'domenica', 'monday', 'tuesday', 'wednesday',
    'thursday', 'friday', 'saturday', 'sunday', //
  };

  static bool _timed(List<({String word, String raw})> t, int verb) {
    for (var i = verb + 1; i < t.length; i++) {
      final w = t[i].word;
      if (_content.contains(w) && w != ',' || w == '"') return false;
      if (_days.contains(w)) return true;
      if (const {'alle', 'ore', 'at', 'tra', 'fra', 'in'}.contains(w) &&
          i + 1 < t.length &&
          RegExp(r'^\d').hasMatch(t[i + 1].word)) {
        return true;
      }
    }
    return false;
  }

  static ({WaChat chat, int end})? _chatAt(
    List<({String word, String raw})> t,
    int start,
    List<WaChat> chats, {
    required bool groupsOnly,
  }) {
    var at = start;
    final quoted = at < t.length && t[at].word == '"';
    if (quoted) at++;
    if (at >= t.length) return null;

    bool ends(int end) => quoted
        ? end < t.length && t[end].word == '"'
        : end >= t.length || _after.contains(t[end].word);

    // A number, in as many pieces as it was written.
    var end = at;
    final digits = StringBuffer();
    while (end < t.length && RegExp(r'^\d+$').hasMatch(t[end].word)) {
      digits.write(t[end].word);
      end++;
    }
    if (digits.length >= 9 && ends(end)) {
      final same = [
        for (final c in chats)
          if (c.canReceive &&
              (c.phone ?? '').replaceAll(RegExp(r'\D'), '').isNotEmpty &&
              (c.phone ?? '').replaceAll(RegExp(r'\D'), '').endsWith('$digits'))
            c,
      ];
      return same.length == 1
          ? (chat: same.single, end: quoted ? end + 1 : end)
          : null;
    }

    // The longest name wins: «Marco Rossi» over «Marco».
    var best = 0;
    final hits = <WaChat>[];
    for (final c in chats) {
      final name = foldName(c.name).split(' ');
      if (name.first.isEmpty || at + name.length > t.length) continue;
      if (name.join().length < 2) continue;
      var same = true;
      for (var i = 0; i < name.length && same; i++) {
        same = t[at + i].word == name[i];
      }
      if (!same || !ends(at + name.length) || name.length < best) continue;
      if (name.length > best) hits.clear();
      best = name.length;
      hits.add(c);
    }
    // «al gruppo» leaves the people out. Two chats left with one name: a
    // card.
    if (groupsOnly) hits.removeWhere((c) => !c.isGroup);
    if (hits.length != 1) return null;
    final chat = hits.single;
    if (!chat.canReceive) return null;
    return (chat: chat, end: at + best + (quoted ? 1 : 0));
  }

  static String? _slot(List<({String word, String raw})> t, int start) {
    final out = <String>[];
    for (var i = start; i < t.length && out.length < 4; i++) {
      if (t[i].word == '"') {
        if (out.isEmpty) continue;
        break;
      }
      if (_after.contains(t[i].word)) break;
      out.add(t[i].raw);
    }
    return out.isEmpty ? null : out.join(' ');
  }
}

/// [name] without case, accents, emoji and punctuation, one space between
/// words: how two spellings of a chat's name are compared.
String foldName(String name) {
  final b = StringBuffer();
  for (final r in name.toLowerCase().runes) {
    final c = String.fromCharCode(r);
    if (r >= 0x300 && r <= 0x36F) continue;
    final plain = _accents[c] ?? c;
    b.write(
      RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(plain) ? plain : ' ',
    );
  }
  return b.toString().trim().replaceAll(RegExp(r'\s+'), ' ');
}

const _accents = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', //
  'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', 'ì': 'i', 'í': 'i', 'î': 'i',
  'ï': 'i', 'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', 'ù': 'u',
  'ú': 'u', 'û': 'u', 'ü': 'u', 'ç': 'c', 'ñ': 'n',
};

/// The chats whose name is one slip of the fingers away from [who]: one
/// letter in a name of four to seven, two in a longer one, wherever the
/// spaces are. Never the recipient of an automatic send: they fill the card.
List<WaChat> nearChats(List<WaChat> all, String who) {
  final q = foldName(
    who,
  ).replaceFirst(RegExp(r'^(?:il |the |el |o )?(?:gruppo|group|grupo) '), '');
  final words = q.split(' ').length;
  final want = q.replaceAll(' ', '');
  if (want.length < 4) return const [];
  final slack = want.length < 8 ? 1 : 2;
  var best = slack + 1;
  final hits = <WaChat>[];
  for (final c in all) {
    if (!c.canReceive) continue;
    final name = foldName(c.name).split(' ');
    var d = editDistance(want, name.join());
    for (var i = 0; i + words <= name.length; i++) {
      final part = editDistance(want, name.sublist(i, i + words).join());
      if (part < d) d = part;
    }
    if (d > best || d > slack) continue;
    if (d < best) hits.clear();
    best = d;
    hits.add(c);
  }
  return hits;
}

/// How many slips (a letter more, less, wrong, or two swapped) are between
/// [a] and [b].
int editDistance(String a, String b) {
  if ((a.length - b.length).abs() > 2) return 99;
  final d = [
    for (var i = 0; i <= a.length; i++)
      [for (var j = 0; j <= b.length; j++) i == 0 ? j : (j == 0 ? i : 0)],
  ];
  for (var i = 1; i <= a.length; i++) {
    for (var j = 1; j <= b.length; j++) {
      var v = d[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1);
      if (d[i - 1][j] + 1 < v) v = d[i - 1][j] + 1;
      if (d[i][j - 1] + 1 < v) v = d[i][j - 1] + 1;
      if (i > 1 &&
          j > 1 &&
          a[i - 1] == b[j - 2] &&
          a[i - 2] == b[j - 1] &&
          d[i - 2][j - 2] + 1 < v) {
        v = d[i - 2][j - 2] + 1;
      }
      d[i][j] = v;
    }
  }
  return d[a.length][b.length];
}
