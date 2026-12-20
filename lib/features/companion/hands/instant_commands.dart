/// Instant commands for the Core's hands: a small grammar, Italian and
/// English, matched **before** any model call. «Scorri giù», «scheda
/// successiva», «premi ctrl+s», «apri Firefox» become hands steps in a
/// millisecond, with no model, no GPU and no network.
///
/// The idea comes from Freefall's `instant.py` (MIT,
/// github.com/walidboulanouar/freefall, read on 2026-12-19); the grammar
/// here is our own, rewritten for Italian and for the ops of `hands.js`.
///
/// Anything that only looks like a command («apri le impostazioni e
/// accendi il tema scuro», «scrivi una risposta a Marco») returns null and
/// goes on to the model as before. Dart puro: no Flutter, no IO.
library;

/// One step for the hands: an op of `hands.js` and its arguments.
class HandsStep {
  const HandsStep(this.op, [this.args = const {}]);
  final String op;
  final Map<String, Object?> args;

  @override
  bool operator ==(Object other) =>
      other is HandsStep &&
      other.op == op &&
      other.args.length == args.length &&
      other.args.entries.every((e) => args[e.key] == e.value);

  @override
  int get hashCode => Object.hash(
    op,
    Object.hashAllUnordered(
      args.entries.map((e) => Object.hash(e.key, e.value)),
    ),
  );

  @override
  String toString() => 'HandsStep($op, $args)';
}

enum InstantKind {
  scroll,
  again,
  page,
  tab,
  zoom,
  shortcut,
  press,
  click,
  type,
  open,
}

class InstantCommand {
  const InstantCommand({
    required this.kind,
    required this.steps,
    required this.label,
    this.browserOnly = false,
    this.scroll,
  });

  final InstantKind kind;
  final List<HandsStep> steps;

  /// What the Core says it did, in Italian («Scorro giù.»).
  final String label;

  /// Keys that mean something else outside a browser (ctrl+r, alt+←,
  /// ctrl+f, ctrl+t): run only when the focused window is a browser.
  final bool browserOnly;

  /// For a scroll: what «ancora» repeats.
  final LastScroll? scroll;
}

/// The last scroll, for «ancora» and «ancora un po'».
class LastScroll {
  const LastScroll(this.direction, this.amount, this.at);
  final String direction;
  final int amount;
  final DateTime at;
}

/// «Ancora» repeats a scroll only this soon after it.
const kInstantRepeatWindow = Duration(seconds: 15);
const kDefaultNotches = 3;
const kMaxNotches = 20; // hands.js caps a scroll at 20 notches
const kMaxTypeChars = 200;
const kMaxOpenChars = 40;

/// Removes accents and apostrophes, lowercases, squeezes spaces: «Scorri
/// giù un po'.» → «scorri giu un po.».
String normalizeSpoken(String text) {
  const from = 'àáâäèéêëìíîïòóôöùúûüÀÁÂÄÈÉÊËÌÍÎÏÒÓÔÖÙÚÛÜ';
  const to = 'aaaaeeeeiiiioooouuuuaaaaeeeeiiiioooouuuu';
  final out = StringBuffer();
  for (final rune in text.runes) {
    final ch = String.fromCharCode(rune);
    final i = from.indexOf(ch);
    if (i >= 0) {
      out.write(to[i]);
    } else if (ch == "'" || ch == '’') {
      out.write(' ');
    } else {
      out.write(ch.toLowerCase());
    }
  }
  return out.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

final _polite = RegExp(
  r'^(?:(?:per\s*favore|ehi\s+brainiac|ok\s+brainiac|brainiac|puoi|potresti|'
  r'please|hey\s+brainiac|can\s+you|could\s+you)[,\s]+)+',
  caseSensitive: false,
);
final _politeEnd = RegExp(
  r'[,\s]+(?:per\s*favore|grazie|please)\s*$',
  caseSensitive: false,
);
final _endPunct = RegExp(r'[.!?…\s]+$');

/// Strips «per favore», «Brainiac,» and the final full stop.
String _bare(String text) {
  var s = text.trim().replaceAll(_endPunct, '');
  var prev = '';
  while (prev != s) {
    prev = s;
    s = s.replaceFirst(_polite, '').replaceFirst(_politeEnd, '');
    s = s.replaceAll(_endPunct, '').trim();
  }
  return s;
}

/// Words that make a phrase a task for the model, not a command.
final _tasky = RegExp(
  r'\b(?:e|poi|a|al|alla|ai|alle|in|nel|nella|nei|nelle|con|per|da|dal|'
  r'dalla|di|del|della|che|se|dopo|prima|finche|quando|'
  r'and|then|to|into|on|with|for|from|at|about|after|before|until|that|'
  r'which|if)\b|[,;:!?]',
);
final _article = RegExp(
  r'^(?:un|uno|una|il|lo|la|i|gli|le|mio|mia|a|an|the|my)\b',
);

String _dir(String word) => switch (word) {
  'su' || 'in alto' || 'verso l alto' || 'up' || 'sali' => 'up',
  _ => 'down',
};

int? _amount(String? word) {
  if (word == null || word.isEmpty) return kDefaultNotches;
  final n = int.tryParse(word);
  if (n != null) return n < 1 ? null : (n > kMaxNotches ? kMaxNotches : n);
  return switch (word) {
    'un po' ||
    'un pochino' ||
    'poco' ||
    'a bit' ||
    'a little' ||
    'a little bit' => 1,
    'molto' || 'tanto' || 'parecchio' || 'a lot' => 10,
    'more' || 'ancora' => kDefaultNotches,
    _ => null,
  };
}

final _scrollIt = RegExp(
  r'^(?:scorri|vai)\s+(giu|su|in basso|in alto|verso il basso|verso l alto)'
  r'(?:\s+(?:di\s+)?(\d{1,3}|un po|un pochino|poco|molto|tanto|parecchio)'
  r'(?:\s+volte)?)?$',
);
final _scrollShort = RegExp(
  r'^(scendi|sali)(?:\s+(\d{1,3}|un po|un pochino|molto|tanto|parecchio)'
  r'(?:\s+volte)?)?$',
);
final _scrollEn = RegExp(
  r'^scroll\s+(up|down)(?:\s+(?:by\s+)?(\d{1,3}|a bit|a little|a little bit|'
  r'a lot|more)(?:\s+(?:times|notches|steps))?)?$',
);
final _page = RegExp(
  r'^(?:pagina\s+(giu|su)|page\s+(down|up)|'
  r'(?:scorri|vai)\s+(giu|su)\s+di\s+una\s+pagina|'
  r'scroll\s+(down|up)\s+(?:a|one)\s+page)$',
);
final _again = RegExp(
  r'^(?:ancora|di nuovo|ancora una volta|again|once more|more)$',
);
final _againHalf = RegExp(
  r'^(?:ancora un po|ancora un pochino|un altro po|a little more|a bit more)$',
);
final _tab = RegExp(
  r'^(?:(?:vai\s+al(?:la)?\s+)?(?:scheda|tab)\s+(successiva|seguente|precedente)|'
  r'(?:la\s+)?(prossima|successiva)\s+(?:scheda|tab)|'
  r'(?:go\s+to\s+)?(?:the\s+)?(next|previous|prev)\s+tab)$',
);
final _zoom = RegExp(
  r'^(?:zoom\s+(avanti|indietro|in|out)|(ingrandisci|rimpicciolisci|riduci)'
  r'(?:\s+la\s+pagina)?)$',
);
const _shortcuts = <String, (String, String, bool)>{
  // name: (pattern, combo, browser only)
  'find': (
    r'cerca nella pagina|trova nella pagina|apri la ricerca|'
        r'find|find on (?:this|the) page',
    'ctrl+f',
    true,
  ),
  'back': (
    r'indietro|torna indietro|vai indietro|pagina precedente|go back|back',
    'alt+left',
    true,
  ),
  'forward': (r'avanti|vai avanti|torna avanti|go forward', 'alt+right', true),
  'reload': (
    r'ricarica|ricarica la pagina|aggiorna la pagina|reload|refresh|'
        r'reload the page|refresh the page',
    'ctrl+r',
    true,
  ),
  'newTab': (
    r'nuova scheda|apri una nuova scheda|apri nuova scheda|'
        r'new tab|open a new tab|open new tab',
    'ctrl+t',
    true,
  ),
  'undo': (r'annulla|annulla l ultima azione|undo|undo that', 'ctrl+z', false),
};
final _clickIt = RegExp(
  r'^(?:(doppio)\s+)?(?:clic|click|clicca)(?:\s+(?:col\s+)?(destro))?'
  r'(?:\s+(?:qui|li|la|here|there))?$',
);
final _clickEn = RegExp(
  r'^(?:(double|right)[\s-]+)?click(?:\s+(?:here|there|it|that))?$',
);
final _press = RegExp(r'^(?:premi|press)\s+(.+)$');
final _type = RegExp(r'^(?:scrivi|digita|type)\s+(.+)$', caseSensitive: false);
final _open = RegExp(
  r'^(?:apri|avvia|lancia|open)\s+(.+)$',
  caseSensitive: false,
);

/// Spoken key names, Italian and English, to the names `hands.js` knows.
const _keyWords = <String, String>{
  'invio': 'enter',
  'enter': 'enter',
  'return': 'enter',
  'esc': 'esc',
  'escape': 'esc',
  'tab': 'tab',
  'spazio': 'space',
  'space': 'space',
  'canc': 'delete',
  'cancella': 'delete',
  'delete': 'delete',
  'backspace': 'backspace',
  'freccia su': 'up',
  'freccia giu': 'down',
  'freccia sinistra': 'left',
  'freccia destra': 'right',
  'up': 'up',
  'down': 'down',
  'left': 'left',
  'right': 'right',
  'home': 'home',
  'inizio': 'home',
  'fine': 'end',
  'end': 'end',
  'pagina giu': 'pagedown',
  'pagina su': 'pageup',
  'pagedown': 'pagedown',
  'pageup': 'pageup',
};
const _modWords = <String, String>{
  'ctrl': 'ctrl',
  'control': 'ctrl',
  'controllo': 'ctrl',
  'shift': 'shift',
  'maiusc': 'shift',
  'maiuscolo': 'shift',
  'alt': 'alt',
  'super': 'super',
  'windows': 'super',
  'meta': 'super',
};

/// «ctrl più s», «control shift t», «invio», «F5» → `ctrl+s`, ….
String? spokenCombo(String spoken) {
  final s = spoken
      .replaceAll(RegExp(r'\s*(?:\+|\bpiu\b|\bplus\b)\s*'), ' ')
      .trim();
  if (s.isEmpty) return null;
  // The final key may be two words («freccia su»).
  final words = s.split(' ');
  for (final tail in [2, 1]) {
    if (words.length < tail) continue;
    final keyWord = words.sublist(words.length - tail).join(' ');
    final key =
        _keyWords[keyWord] ??
        (tail == 1 &&
                RegExp(r'^(?:[a-z0-9]|f(?:[1-9]|1[0-2]))$').hasMatch(keyWord)
            ? keyWord
            : null);
    if (key == null) continue;
    final mods = <String>[];
    for (final m in words.sublist(0, words.length - tail)) {
      final mod = _modWords[m];
      if (mod == null || mods.contains(mod)) return null;
      mods.add(mod);
    }
    return [...mods, key].join('+');
  }
  return null;
}

/// The instant command [said] asks for, or null: the model takes it.
InstantCommand? matchInstantCommand(
  String said, {
  LastScroll? last,
  required DateTime now,
}) {
  if (said.contains('\n') || said.length > kMaxTypeChars + 20) return null;
  final raw = _bare(said);
  final s = normalizeSpoken(raw);
  if (s.isEmpty) return null;

  InstantCommand scroll(String direction, int amount, InstantKind kind) {
    final word = direction == 'up' ? 'su' : 'giù';
    return InstantCommand(
      kind: kind,
      steps: [
        HandsStep('scroll', {'direction': direction, 'amount': amount}),
      ],
      label: 'Scorro $word.',
      scroll: LastScroll(direction, amount, now),
    );
  }

  InstantCommand key(
    InstantKind kind,
    String combo,
    String label, {
    bool browserOnly = false,
  }) => InstantCommand(
    kind: kind,
    steps: [
      HandsStep('key', {'combo': combo}),
    ],
    label: label,
    browserOnly: browserOnly,
  );

  if (_page.firstMatch(s) case final m?) {
    final which = [1, 2, 3, 4].map(m.group).firstWhere((g) => g != null);
    final down = which != 'su' && which != 'up';
    return key(
      InstantKind.page,
      down ? 'pagedown' : 'pageup',
      down ? 'Pagina giù.' : 'Pagina su.',
    );
  }
  for (final rx in [_scrollIt, _scrollShort, _scrollEn]) {
    final m = rx.firstMatch(s);
    if (m == null) continue;
    final amount = _amount(m.group(2));
    if (amount == null) return null;
    return scroll(_dir(m.group(1)!), amount, InstantKind.scroll);
  }
  final recent =
      last != null && now.difference(last.at) <= kInstantRepeatWindow;
  if (_again.hasMatch(s)) {
    return recent
        ? scroll(last.direction, last.amount, InstantKind.again)
        : null;
  }
  if (_againHalf.hasMatch(s)) {
    if (!recent) return null;
    final half = (last.amount / 2).ceil();
    return scroll(last.direction, half < 1 ? 1 : half, InstantKind.again);
  }
  if (_tab.firstMatch(s) case final m?) {
    final which = m.group(1) ?? m.group(2) ?? m.group(3)!;
    final back =
        which == 'precedente' || which == 'previous' || which == 'prev';
    return key(
      InstantKind.tab,
      back ? 'ctrl+shift+tab' : 'ctrl+tab',
      back ? 'Scheda precedente.' : 'Scheda successiva.',
    );
  }
  if (_zoom.firstMatch(s) case final m?) {
    final w = m.group(1) ?? m.group(2)!;
    final zoomIn = w == 'avanti' || w == 'in' || w == 'ingrandisci';
    return key(
      InstantKind.zoom,
      zoomIn ? 'ctrl+equal' : 'ctrl+minus',
      zoomIn ? 'Ingrandisco.' : 'Rimpicciolisco.',
    );
  }
  for (final MapEntry(key: name, value: (pattern, combo, browserOnly))
      in _shortcuts.entries) {
    if (RegExp('^(?:$pattern)\$').hasMatch(s)) {
      return key(
        InstantKind.shortcut,
        combo,
        _shortcutLabel[name]!,
        browserOnly: browserOnly,
      );
    }
  }
  if (_clickIt.firstMatch(s) ?? _clickEn.firstMatch(s) case final m?) {
    final double = m.group(1) != null && m.group(1) != 'right';
    final right =
        (m.groupCount > 1 && m.group(2) != null) || m.group(1) == 'right';
    return InstantCommand(
      kind: InstantKind.click,
      steps: [
        HandsStep('click', {
          'button': right ? 'right' : 'left',
          'count': double ? 2 : 1,
        }),
      ],
      label: right ? 'Clic destro.' : (double ? 'Doppio clic.' : 'Clic.'),
    );
  }
  if (_press.firstMatch(s) case final m?) {
    final combo = spokenCombo(m.group(1)!);
    if (combo == null) return null;
    return key(InstantKind.press, combo, 'Premo $combo.');
  }
  if (_type.firstMatch(raw) case final m?) {
    final body = m.group(1)!.trim();
    final plain = normalizeSpoken(body);
    if (body.isEmpty ||
        body.length > kMaxTypeChars ||
        _article.hasMatch(plain) ||
        _tasky.hasMatch(plain)) {
      return null;
    }
    return InstantCommand(
      kind: InstantKind.type,
      steps: [
        HandsStep('type', {'text': body}),
      ],
      label: 'Scrivo.',
    );
  }
  if (_open.firstMatch(raw) case final m?) {
    var name = m.group(1)!.trim();
    name = name.replaceFirst(
      RegExp(
        r"^(?:l['’]\s*|il\s+|lo\s+|la\s+|the\s+|my\s+)",
        caseSensitive: false,
      ),
      '',
    );
    name = name.replaceFirst(
      RegExp(r'^(?:app|applicazione|programma)\s+', caseSensitive: false),
      '',
    );
    name = name
        .replaceFirst(
          RegExp(r'\s+(?:app|application)$', caseSensitive: false),
          '',
        )
        .trim();
    final plain = normalizeSpoken(name);
    if (name.isEmpty ||
        name.length > kMaxOpenChars ||
        _tasky.hasMatch(plain) ||
        !RegExp(r"^[\w .&+~-]+$", unicode: true).hasMatch(name)) {
      return null;
    }
    return InstantCommand(
      kind: InstantKind.open,
      steps: [
        HandsStep('open', {'name': name}),
      ],
      label: 'Apro $name.',
    );
  }
  return null;
}

const _shortcutLabel = <String, String>{
  'find': 'Cerco nella pagina.',
  'back': 'Indietro.',
  'forward': 'Avanti.',
  'reload': 'Ricarico.',
  'newTab': 'Nuova scheda.',
  'undo': 'Annullo.',
};

final _browserFamily = RegExp(
  r'^(?:google chrome|chrome|chromium|microsoft edge|edge|mozilla firefox|'
  r'firefox|brave(?: browser)?|opera|vivaldi|librewolf|floorp|waterfox|'
  r'zen(?: browser)?|epiphany|gnome web|web|tor browser|mullvad browser|'
  r'thorium|konqueror|falkon|midori|brainiacplus web)(?:\s.*)?$',
);

/// True when [app] (the name `hands.js` reports for the focused window)
/// is a known web browser.
bool isBrowserApp(String? app) {
  if (app == null) return false;
  return _browserFamily.hasMatch(normalizeSpoken(app));
}
