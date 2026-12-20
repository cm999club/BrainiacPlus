import 'snapshot_nodes.dart';

/// La pagina come la legge il modello (spec 2026-11-21 lettura compatta,
/// §7.2–7.3): una riga per elemento, in ordine di pagina, entro un tetto.
/// Dart puro.
///
/// Oggi lo strumento `browser` passava lo YAML di Playwright (o il testo di
/// Chrome DevTools) tagliato alla cieca: contenitori, `/url:` e
/// `[cursor=pointer]` si mangiavano lo spazio. Qui restano i landmark, ciò che
/// si clicca o si compila (con il suo ref), i titoli e il testo; se la pagina
/// non ci sta, l'ultima riga dice cosa è rimasto fuori.

/// Lo spazio che si tiene per la riga finale coi conteggi.
const kCompactTailReserve = 120;

const _landmarks = {
  'main',
  'navigation',
  'banner',
  'contentinfo',
  'complementary',
  'search',
  'form',
  'dialog',
  'alertdialog',
};

/// I ruoli di controllo, con i nomi che Chrome DevTools dà a `<summary>` e
/// agli input di data, ora e colore.
const _controls = {
  'link',
  'button',
  'textbox',
  'searchbox',
  'combobox',
  'checkbox',
  'radio',
  'menuitem',
  'menuitemcheckbox',
  'menuitemradio',
  'tab',
  'option',
  'switch',
  'slider',
  'spinbutton',
  'treeitem',
  'listbox',
  // Le celle di una griglia (un calendario, una tabella d'ordini): spesso si
  // cliccano (seconda revisione, 7).
  'gridcell',
  'DisclosureTriangle',
  'DateTime',
  'Date',
  'InputTime',
  'ColorWell',
};

/// I controlli che hanno un valore da mostrare (` = "…"`).
const _fields = {
  'textbox',
  'searchbox',
  'combobox',
  'listbox',
  'spinbutton',
  'slider',
  'DateTime',
  'Date',
  'InputTime',
  'ColorWell',
};

/// Gli stati che contano per agire, nell'ordine in cui si scrivono.
const _flags = ['checked', 'disabled', 'selected', 'expanded', 'pressed'];

/// Ruoli il cui nome è il loro testo (le celle di una tabella, un orario, un
/// prezzo), quando non c'è testo dopo i due punti.
const _namedText = {'cell', 'columnheader', 'rowheader', 'figure', 'tooltip'};

const _images = {'img', 'image'};

final _spaces = RegExp(r'\s+');

const _empty = 'Nessun contenuto leggibile in questa lettura della pagina.';

enum _Kind { landmark, control, field, heading, text, note }

/// Il segno davanti a ogni riga di testo della pagina.
const kTextMark = '› ';

typedef _Line = ({_Kind kind, String text});

/// [snapshot] (nel formato di [backend]) come righe compatte, mai più lunghe
/// di [maxChars] in tutto: testata `Pagina:` / `URL:`, poi le righe in ordine
/// di pagina, e se non ci stanno tutte la riga finale coi conteggi.
String compactPage(String snapshot, String backend, {required int maxChars}) =>
    compactNodes(
      parseSnapshotNodes(snapshot, backend),
      snapshotHeader(snapshot, backend),
      maxChars: maxChars,
    );

/// Le righe compatte di [nodes] già letti (dal testo di un motore o
/// dall'albero JSON di Chrome DevTools), con la testata [header].
String compactNodes(
  List<SnapshotNode> nodes,
  ({String title, String url, String status}) header, {
  required int maxChars,
}) {
  // Un titolo o un indirizzo lunghissimi (un redirect SAML, un titolo messo
  // apposta) non devono mangiarsi la lettura (seconda revisione).
  final head = [
    'Pagina: ${compactTitle(header.title)}',
    'URL: ${compactUrl(header.url)}',
    if (header.status.isNotEmpty) 'Stato: ${_cut(header.status, 80)}',
  ].join('\n');
  final lines = _render(nodes);
  if (lines.isEmpty) return _cut('$head\n$_empty', maxChars);

  var total = head.length;
  for (final l in lines) {
    total += 1 + l.text.length;
  }
  if (total <= maxChars) {
    return [head, for (final l in lines) l.text].join('\n');
  }

  final room = maxChars - kCompactTailReserve;
  var used = head.length;
  var kept = 0;
  for (final l in lines) {
    if (used + 1 + l.text.length > room) break;
    used += 1 + l.text.length;
    kept++;
  }
  final out = [
    head,
    for (final l in lines.take(kept)) l.text,
    _tail(lines.skip(kept)),
  ].join('\n');
  return _cut(out, maxChars);
}

List<_Line> _render(List<SnapshotNode> nodes) {
  final out = <_Line>[];
  final selected = _selectedOptions(nodes);
  // Il rientro del controllo aperto (il più esterno): sotto di lui il testo
  // è il suo nome. Le opzioni di un menu si mostrano fino a
  // [_maxOptions], poi una riga dice quante ne restano.
  var controlIndent = -1;
  var options = 0;
  var hiddenOptions = 0;
  void closeOptions() {
    if (hiddenOptions > 0) {
      out.add((
        kind: _Kind.note,
        text:
            '… altre $hiddenOptions ${hiddenOptions == 1 ? 'opzione' : 'opzioni'}',
      ));
    }
    options = 0;
    hiddenOptions = 0;
  }

  // Il rientro di un sottoalbero `aria-hidden`: non si mostra niente.
  var hiddenIndent = -1;
  var lastText = '';
  // I rientri dei riquadri aperti: il loro testo sta fra `[iframe …]` e
  // `[/iframe]`, e non sembra della pagina (quinta revisione).
  final frames = <int>[];
  void closeFrames(int indent) {
    while (frames.isNotEmpty && indent <= frames.last) {
      frames.removeLast();
      out.add((kind: _Kind.landmark, text: '[/iframe]'));
    }
  }

  for (var i = 0; i < nodes.length; i++) {
    final n = nodes[i];
    closeFrames(n.indent);
    if (hiddenIndent >= 0) {
      if (n.indent > hiddenIndent) continue;
      hiddenIndent = -1;
    }
    if (controlIndent >= 0 && n.indent <= controlIndent) {
      controlIndent = -1;
      closeOptions();
    }
    if (n.attrs.containsKey('aria-hidden')) {
      hiddenIndent = n.indent;
      continue;
    }
    if (n.role == 'RootWebArea') continue;

    final roleControl = n.ref != null && _controls.contains(n.role);
    final pointer = _clickable(n);
    if (controlIndent >= 0 && !roleControl) continue;
    if (controlIndent >= 0 && n.role == 'option' && ++options > _maxOptions) {
      hiddenOptions++;
      continue;
    }

    // Un riquadro (iframe): da qui un altro documento, spesso di un altro
    // sito. Il suo host, se il motore lo dà, sta nel primo nodo sotto
    // (quarta revisione).
    if (n.role == 'iframe' || n.role == 'Iframe') {
      final name = _squash(n.name);
      final below = i + 1 < nodes.length && nodes[i + 1].indent > n.indent
          ? nodes[i + 1].frame ?? ''
          : '';
      out.add((
        kind: _Kind.landmark,
        text:
            '[iframe${name.isEmpty ? '' : ' "${_fenced(_cut(name, 60))}"'}'
            '${below.isEmpty ? '' : ' $below'}]',
      ));
      frames.add(n.indent);
      continue;
    }

    if (_landmarks.contains(n.role)) {
      final name = _squash(n.name);
      out.add((
        kind: _Kind.landmark,
        text:
            '[${n.role}${name.isEmpty ? '' : ' "${_fenced(_cut(name, 60))}"'}'
            '${n.ref == null ? '' : ' ${n.ref}'}]',
      ));
      continue;
    }

    if (roleControl || pointer) {
      final field = _fields.contains(n.role);
      final name = elementLabel(nodes, i);
      var value = field ? _squash(n.attrs['value'] ?? n.inline) : '';
      // Con un placeholder, Playwright scrive il valore in una riga `text`
      // figlia del campo; un menu lo dice solo con l'opzione scelta.
      if (field && value.isEmpty) value = _childText(nodes, i);
      if (field && value.isEmpty) value = selected[i] ?? '';
      final flags = [
        for (final f in _flags)
          if (n.attrs.containsKey(f))
            n.attrs[f]!.isEmpty || n.attrs[f] == 'true'
                ? ' [$f]'
                : ' [$f=${n.attrs[f]}]',
      ].join();
      // Un controllo di un riquadro lo dice su ogni riga (quarta revisione).
      final frame = switch (n.frame) {
        null => '',
        '' => ' [iframe]',
        final host => ' [iframe $host]',
      };
      out.add((
        kind: field ? _Kind.field : _Kind.control,
        text:
            '${n.ref} ${n.role}'
            '${name.isEmpty ? '' : ' "${_quoted(_cut(name, 100))}"'}'
            '${value.isEmpty ? '' : ' = "${_quoted(_cut(value, 80))}"'}'
            '$flags$frame',
      ));
      if (controlIndent < 0) controlIndent = n.indent;
      lastText = name;
      continue;
    }

    if (n.role == 'heading') {
      final text = _squash(n.name.isEmpty ? n.inline : n.name);
      if (text.isEmpty) continue;
      final level = (int.tryParse(n.attrs['level'] ?? '') ?? 2).clamp(1, 6);
      out.add((kind: _Kind.heading, text: '${'#' * level} ${_cut(text, 120)}'));
      lastText = text;
      continue;
    }

    if (_images.contains(n.role)) continue;

    final raw = n.inline.isNotEmpty
        ? n.inline
        : (n.role == 'text' || _namedText.contains(n.role) ? n.name : '');
    final text = _squash(raw);
    if (text.isEmpty || !hasWordChar(text) || text == lastText) continue;
    // Il segno `› ` davanti: una riga di testo della pagina non può fingersi
    // un controllo, un landmark, un titolo o la testata (seconda revisione).
    out.add((kind: _Kind.text, text: '$kTextMark${_cut(text, 200)}'));
    lastText = text;
  }
  closeOptions();
  closeFrames(-1);
  return out;
}

/// Quante opzioni di un menu si mostrano, aperto o chiuso.
const _maxOptions = 20;

/// Un nodo con ref che la pagina fa cliccare (un `div` col puntatore, un
/// elemento attivabile da tastiera) anche senza un ruolo di controllo.
bool _clickable(SnapshotNode n) =>
    n.ref != null &&
    (n.attrs['cursor'] == 'pointer' ||
        n.attrs.containsKey('clickable') ||
        n.attrs.containsKey('focusable'));

/// Quanti caratteri, in tutto, guarda l'etichetta di un controllo senza nome.
const _labelBudget = 2000;

/// L'etichetta del nodo [i] di [nodes], la stessa nella lettura e nella card
/// (quarta revisione): il nome; senza nome, un campo non ne ha (il testo
/// sotto un campo è il suo valore); un controllo o un cliccabile prende il
/// suo testo e quello dei nodi sotto di lui, in ordine (un `img` con alt, un
/// testo; di un campo dentro, solo il nome); gli altri il loro testo. Su una
/// riga, al massimo 100 unità; si guardano al più 200 nodi sotto.
String elementLabel(List<SnapshotNode> nodes, int i) {
  final n = nodes[i];
  final name = _squash(n.name);
  if (name.isNotEmpty) return _cut(name, 100);
  if (_fields.contains(n.role)) return '';
  final parts = <String>[];
  var length = 0;
  // Ogni pezzo si taglia prima di _squash: l'etichetta ne tiene 100, e un
  // figlio di testo da 60.000 caratteri, per 200 figli e due letture, teneva
  // fermo l'isolate (revisione di DEV B+ su c3533134). E l'etichetta guarda
  // al più [_labelBudget] caratteri in tutto: un testo di sola punteggiatura
  // non la allunga, e coi controlli annidati ogni antenato rifaceva lo stesso
  // lavoro, 14,6 s a ogni lettura (DEV B+, DOS-LABEL-NEST).
  var budget = _labelBudget;
  void add(String raw) {
    final piece = raw.length <= 400 ? raw : raw.substring(0, 400);
    budget -= piece.length;
    final t = _squash(piece);
    if (!hasWordChar(t) || (parts.isNotEmpty && parts.last == t)) return;
    parts.add(t);
    length += t.length + 1;
  }

  add(n.inline);
  if (n.ref != null && (_controls.contains(n.role) || _clickable(n))) {
    // Il rientro di un sottoalbero da saltare: nascosto, o il valore di un
    // campo.
    var skipIndent = -1;
    for (
      var j = i + 1, seen = 0;
      j < nodes.length &&
          nodes[j].indent > n.indent &&
          length <= 100 &&
          budget > 0 &&
          seen < 200;
      j++, seen++
    ) {
      final d = nodes[j];
      if (skipIndent >= 0 && d.indent > skipIndent) continue;
      skipIndent = -1;
      if (d.attrs.containsKey('aria-hidden')) {
        skipIndent = d.indent;
        continue;
      }
      if (_fields.contains(d.role)) {
        add(d.name);
        skipIndent = d.indent;
        continue;
      }
      add(d.name.isNotEmpty ? d.name : d.inline);
    }
  }
  return _cut(parts.join(' '), 100);
}

/// Il testo di un figlio diretto `text` del nodo [i] (il valore di un campo
/// col placeholder, in Playwright).
String _childText(List<SnapshotNode> nodes, int i) {
  final indent = nodes[i].indent;
  // Al più 200 nodi sotto, come per l'etichetta: su un albero profondissimo
  // ogni campo scorreva tutto il resto della pagina.
  final end = i + 1 + 200;
  for (
    var j = i + 1;
    j < nodes.length && j < end && nodes[j].indent > indent;
    j++
  ) {
    final d = nodes[j];
    if (d.indent != indent + 2 || d.role != 'text') continue;
    final t = _squash(d.inline.isNotEmpty ? d.inline : d.name);
    if (t.isNotEmpty) return t;
  }
  return '';
}

/// Per ogni nodo, il nome della prima `option` `selected` nel suo
/// sottoalbero (l'opzione scelta sotto un menu), in un passaggio solo. Una
/// ricerca per nodo era quadratica su un albero profondo, e il suo tetto di
/// 1.000 nodi perdeva la scelta di un menu lungo quando stava in fondo
/// (DEV B+ su 641da6f4).
List<String?> _selectedOptions(List<SnapshotNode> nodes) {
  final out = List<String?>.filled(nodes.length, null);
  // I nodi aperti, dal più esterno; quelli da [waiting] in su non hanno
  // ancora un'opzione scelta sotto. Ognuno la riceve una volta sola.
  final open = <int>[];
  var waiting = 0;
  for (var j = 0; j < nodes.length; j++) {
    final d = nodes[j];
    while (open.isNotEmpty && nodes[open.last].indent >= d.indent) {
      open.removeLast();
    }
    if (waiting > open.length) waiting = open.length;
    if (d.role == 'option' && d.attrs.containsKey('selected')) {
      final name = _squash(d.name);
      for (var k = waiting; k < open.length; k++) {
        out[open[k]] = name;
      }
      waiting = open.length;
    }
    open.add(j);
  }
  return out;
}

/// La riga finale: quanti controlli, campi, righe di testo e titoli sono
/// rimasti fuori. I landmark non si contano.
String _tail(Iterable<_Line> omitted) {
  int count(_Kind k) => omitted.where((l) => l.kind == k).length;
  final controls = count(_Kind.control);
  final fields = count(_Kind.field);
  final texts = count(_Kind.text);
  final headings = count(_Kind.heading);
  final parts = [
    if (controls > 0) '$controls ${controls == 1 ? 'controllo' : 'controlli'}',
    if (fields > 0) '$fields ${fields == 1 ? 'campo' : 'campi'}',
    if (texts > 0) '$texts ${texts == 1 ? 'riga' : 'righe'} di testo',
    if (headings > 0) '$headings ${headings == 1 ? 'titolo' : 'titoli'}',
  ];
  return parts.isEmpty
      ? '[… pagina tagliata]'
      : '[… pagina tagliata: non mostrati ${parts.join(', ')}]';
}

/// [s] su una riga, senza controlli di direzione. Guarda al più
/// [_squashLimit] caratteri: la lettura ne mostra al massimo 200 per riga, e
/// le RegExp non devono lavorare su un nome da un mega (DEV B+ dopo il
/// tredicesimo giro).
String _squash(String s) => stripBidi(
  s.length <= _squashLimit ? s : s.substring(0, _squashLimit),
).replaceAll(_spaces, ' ').trim();

const _squashLimit = 8192;

/// [s] senza i controlli della direzione del testo (U+061C, U+200E–F,
/// U+202A–E, U+2066–9): un'etichetta col «rovescia da destra» faceva leggere
/// al contrario il resto della card, l'host compreso (sesta revisione).
String stripBidi(String s) => s.replaceAll(_bidi, '');

final _bidi = RegExp('[\u061C\u200E\u200F\u202A-\u202E\u2066-\u2069]');

/// [raw] su una riga, al massimo [max] unità.
String oneLine(String raw, int max) => _cut(_squash(raw), max);

/// Un nome fra virgolette nella lettura: le sue `"` non chiudono quelle
/// della riga (ottava revisione).
String _quoted(String s) => s.replaceAll('"', "'");

/// Il nome di un landmark o di un riquadro: neanche le parentesi quadre,
/// che disegnerebbero un `[/iframe]` o un altro landmark finto.
String _fenced(String s) =>
    _quoted(s).replaceAll('[', '(').replaceAll(']', ')');

/// Il titolo della pagina per il modello: su una riga, al massimo 200 unità.
/// Coi valori segreti di un indirizzo coperti: Playwright dà come titolo
/// «Loading» e l'indirizzo in attesa, query compresa (decimo giro).
String compactTitle(String raw) =>
    oneLine(maskSecretParams(_cut(raw, 200 + _maskMargin)), 200);

/// Quanto oltre ciò che si mostra si guarda per coprire i segreti di un
/// titolo o di un pezzo di indirizzo: una coppia a cavallo del taglio si
/// vede intera, e più in là non arriva comunque al modello (tredicesimo
/// giro). Prima erano 4.096 caratteri per pezzo, coppia per coppia: cento
/// schede costruite contro le chiavi tenevano ferma l'app 1,2 s (DEV B+,
/// R16-DOS-TABS-MASK).
const _maskMargin = 256;

/// L'indirizzo della pagina per il modello, al massimo [max] unità più la
/// nota. Da qui il modello legge dove si trova, quindi l'host arriva intero:
/// nome utente e password si tolgono (un `https://banca.example…@evil.example/`
/// lunghissimo spingeva l'host vero oltre il taglio), e lo si dice; un host
/// più lungo di 253 tiene la fine, dove sta il dominio vero; si taglia solo il
/// resto. Un indirizzo senza host (`about:blank`, `file:`, `data:`) o che non
/// si legge si taglia, coi segreti coperti come nel testo (terza revisione;
/// DEV B+, F8).
String compactUrl(String raw, {int max = 300}) {
  // Ogni pezzo si taglia prima di coprire i segreti: oltre [max] non si
  // mostra comunque (tredicesimo giro).
  final window = max + _maskMargin;
  final uri = Uri.tryParse(raw);
  // Una porta oltre gli int fa lanciare Uri.port (DEV B+ su 641da6f4, SL-5):
  // un indirizzo così si tratta come uno che non si legge.
  final port = uri == null ? null : portOf(uri);
  if (uri == null || uri.host.isEmpty || (uri.hasPort && port == null)) {
    return _cut(maskSecretParams(_cut(raw, window)), max);
  }
  var host = uri.host.contains(':') ? '[${uri.host}]' : uri.host;
  if (host.length > 253) host = '…${host.substring(host.length - 252)}';
  final origin = '${uri.scheme}://$host${port != null ? ':$port' : ''}';
  final rest = [
    // Anche i parametri del percorso (`;jsessionid=…`, decimo giro).
    maskSecretParams(_cut(uri.path, window)),
    if (uri.hasQuery) '?${_maskSecrets(_cut(uri.query, window))}',
    if (uri.hasFragment) '#${_maskSecrets(_cut(uri.fragment, window))}',
  ].join();
  final line = '$origin${_cut(rest, max - origin.length)}';
  return uri.userInfo.isEmpty ? line : '$line (nome utente nascosto)';
}

/// La query o il frammento [part] coi valori segreti coperti: una chiave da
/// password, PIN, codice usa e getta, carta, token o sessione tiene il nome e
/// perde il valore (nono giro: un modulo inviato in GET metteva la password
/// nell'indirizzo che il modello legge). Le altre coppie restano come sono.
///
/// Le coppie si dividono su `&` e su `;`, e la chiave comincia dopo l'ultimo
/// `?` o `#`: una route dopo `#` (`#/cb?sid=…`) ha le sue coppie. Un valore
/// che porta una coppia segreta, com'è o codificato, si copre intero: un
/// indirizzo di ritorno (`next=/cb?token=…`, DEV B+, F3).
String _maskSecrets(String part) =>
    part.splitMapJoin(_pairEnd, onNonMatch: _maskPair);

final _pairEnd = RegExp('[&;]');

String _maskPair(String pair) {
  final i = pair.indexOf('=');
  if (i <= 0) return pair;
  final raw = pair.substring(0, i);
  final q = raw.lastIndexOf('?');
  final h = raw.lastIndexOf('#');
  final key = raw.substring((q > h ? q : h) + 1);
  return key.isNotEmpty && _secretPair(key, pair.substring(i + 1))
      ? '$raw=•••'
      : pair;
}

/// Se la coppia [key]=[value] di un indirizzo va coperta: una chiave da
/// segreto, salvo il TAN di un mutuo ([_rateTan]), un valore che non può
/// essere un segreto ([_plainValue]) e i pin delle mappe o i pan di uno zoom
/// ([_mapPinOrPan]); oppure una coppia segreta dentro il valore
/// ([_nestedSecret]).
bool _secretPair(String key, String value) =>
    (_isSecretKey(key) &&
        !_rateTan(key, value) &&
        !_plainValue(value) &&
        !_mapPinOrPan(key)) ||
    _nestedSecret(value);

/// Un valore che non porta un segreto: un interruttore (`true`, `off`) o un
/// carattere solo (`isOneTime=true`, `showPin=1`, DEV B+, F7).
bool _plainValue(String value) =>
    value.length <= 1 || _switchWords.contains(value.toLowerCase());

const _switchWords = {
  'true',
  'false',
  'yes',
  'no',
  'on',
  'off',
  'null',
  'undefined',
};

/// Una chiave che è da segreto solo per «pin» accanto a una parola di mappa
/// (`mapPin`, `pinLat`, `pinId`) o per «pan» accanto a uno zoom o a un asse
/// (`panX`, `zoomPan`): non è un PIN né il numero di una carta (DEV B+, F7).
/// `pinCode` resta coperto: può essere un PIN.
bool _mapPinOrPan(String key) {
  final k = _decoded(key);
  if (k.length > _keyLimit) return false;
  final words = _words(k).toLowerCase().split(_notAlnum);
  final pin = words.contains('pin') && words.any(_pinContext.contains);
  final pan = words.contains('pan') && words.any(_panContext.contains);
  if (!pin && !pan) return false;
  return !_isSecretKey(
    words.where((w) => w != (pin ? 'pin' : 'pan')).join(' '),
  );
}

final _notAlnum = RegExp('[^a-z0-9]+');

const _pinContext = {
  'map',
  'lat',
  'lng',
  'lon',
  'latitude',
  'longitude',
  'geo',
  'drop',
  'marker',
  'location',
  'id',
  'icon',
  'color',
};

const _panContext = {'x', 'y', 'z', 'zoom', 'tilt'};

/// Una chiave che è da segreto solo per «tan» (`tan`, `tan_fisso`) con un
/// valore da tasso (`3,5`, `4%`): in italiano e in portoghese è il tasso
/// annuo nominale, e un codice TAN non ha virgola né `%` (DEV B+, F6).
bool _rateTan(String key, String value) {
  if (!_rateValue.hasMatch(value)) return false;
  final k = _decoded(key);
  if (k.length > _keyLimit) return false;
  final words = _words(k);
  final rest = words.toLowerCase().replaceAll(_tanWord, ' ');
  return rest != words.toLowerCase() && !_isSecretKey(rest);
}

final _tanWord = RegExp('(?<![a-z])m?tan(?![a-z])');

/// Un tasso: una o due cifre, al più quattro decimali, forse `%`.
final _rateValue = RegExp(r'^\d{1,2}([.,]\d{1,4})?(%|%25)?$');

/// Vero se [value], com'è o decodificato fino a tre volte, porta una coppia
/// con una chiave da segreto: un indirizzo di ritorno (`next=/cb?token=…`,
/// anche `next=%2Fcb%3Ftoken%3D…` o codificato due volte, DEV B+, F3). Le
/// sequenze `%` rotte restano come sono. Lineare.
bool _nestedSecret(String value) {
  var v = value;
  for (var depth = 0; ; depth++) {
    if (v.split(_pairSeparator).any(_isSecretPair)) return true;
    if (depth == 3 || !v.contains('%')) return false;
    final decoded = _percentDecoded(v);
    if (decoded == v) return false;
    v = decoded;
  }
}

/// I separatori delle coppie dentro un valore: `&`, `;`, `?`, `#`.
final _pairSeparator = RegExp('[&;?#]');

bool _isSecretPair(String piece) {
  final i = piece.indexOf('=');
  return i > 0 && _isSecretKey(piece.substring(0, i));
}

/// [s] con le sequenze `%XX` dei caratteri ASCII decodificate; le altre, e
/// quelle rotte, restano come sono. Serve solo a guardare dentro un valore.
String _percentDecoded(String s) {
  final out = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c == 0x25 && i + 2 < s.length) {
      final hi = _hexDigit(s.codeUnitAt(i + 1));
      final lo = _hexDigit(s.codeUnitAt(i + 2));
      if (hi >= 0 && hi < 8 && lo >= 0) {
        out.writeCharCode(hi * 16 + lo);
        i += 2;
        continue;
      }
    }
    out.writeCharCode(c);
  }
  return out.toString();
}

int _hexDigit(int c) => switch (c) {
  >= 0x30 && <= 0x39 => c - 0x30,
  >= 0x41 && <= 0x46 => c - 0x37,
  >= 0x61 && <= 0x66 => c - 0x57,
  _ => -1,
};

/// Nel testo [text] (un errore del motore, una lettura grezza), i valori
/// delle coppie `chiave=valore` di un indirizzo con una chiave da segreto, o
/// con una coppia segreta dentro il valore ([_nestedSecret]), diventano
/// `•••`, come nella riga URL (DEV B+, nono giro e F3).
///
/// Guarda al più [_maskTextLimit] caratteri: chi chiama ne mostra meno.
String maskSecretParams(String text) =>
    (text.length <= _maskTextLimit ? text : _cut(text, _maskTextLimit))
        .replaceAllMapped(
          _urlParam,
          (m) => _secretPair(m[2]!, m[3]!) ? '${m[1]}${m[2]}=•••' : m[0]!,
        );

const _maskTextLimit = 64 * 1024;

final _urlParam = RegExp('([?&#;])([^=&#;?\\s"<>]+)=([^&#;\\s"<>]*)');

/// Se la chiave [raw] di un indirizzo è da segreto. Una chiave più lunga di
/// [_keyLimit] si copre senza guardarla: la sceglie la pagina, e una chiave
/// enorme faceva lavorare la regola per secondi (tredicesimo giro).
///
/// Le parole in camelCase si separano prima, come nei nomi dei campi
/// (`userPin`, `smsTan`, tredicesimo giro).
///
/// La regola guarda la chiave in minuscolo così com'è e anche divisa: divisa
/// sola, `sessId`, `sId` e `pWd` uscivano in chiaro (quattordicesimo giro).
bool _isSecretKey(String raw) {
  final key = _decoded(raw);
  if (key.length > _keyLimit) return true;
  final split = _words(key);
  return _secretKey.hasMatch(split.toLowerCase()) ||
      _joinedKey.hasMatch(key.toLowerCase()) ||
      _upperRun
          .allMatches(key)
          .any((m) => _secretKey.hasMatch(m[0]!.toLowerCase())) ||
      hasPasswordWord(split);
}

/// Una sequenza di maiuscole (un acronimo: `SAMLart`, `OTPcode`, `CVVcode`):
/// la divisione degli acronimi la spezza male («SAM Lart»), e da sola una
/// parola corta non passa il confine fra due parole.
final _upperRun = RegExp('[A-Z0-9]{2,}');

/// La chiave così com'è, in minuscolo: serve quando la divisione in
/// camelCase spezza una parola (`sessId`, `pAssword`, `kennWort`, `pIN`,
/// quattordicesimo giro). Solo parole lunghe o chiavi intere: con tutta
/// [_secretKey], otp, auth, pass, psw, csc e pword passavano il confine fra
/// due parole e coprivano rootPath, authorId, appAssets, docScan e helpWord
/// (DEV B+ su 279ad7a2, E5).
final _joinedKey = RegExp(
  r'^(pin|tan|code|sid|key|pw|pwd|pword|psw|2fa|mfa)$|^m?(pin|tan)|'
  r'sessid|sessionid|password|passwort|passcode|passphrase|kennwort|'
  r'wachtwoord|kartennummer|verif[a-z]*.?code|^(2fa|mfa).?code|'
  r'(security|sms|card)code|accesstoken|authtoken|apikey|secretkey',
);

const _keyLimit = 64;

final _camel = RegExp('([a-z0-9])([A-Z])');

/// Le parole di una chiave divise da uno spazio: camelCase (`userPin`) e
/// acronimi (`PINCode`, `userPINCode`: la sola divisione in camelCase li
/// lasciava attaccati, e il PIN in chiaro, DEV B+ su 279ad7a2).
String _words(String key) => key
    .replaceAllMapped(_camel, (m) => '${m[1]} ${m[2]}')
    .replaceAllMapped(_acronym, (m) => '${m[1]} ${m[2]}');

final _acronym = RegExp('([A-Z])([A-Z][a-z])');

String _decoded(String key) {
  try {
    return Uri.decodeQueryComponent(key);
  } catch (_) {
    return key;
  }
}

final _secretKey = RegExp(
  // DEV B+ su 5f0a9218: «pass» da solo, in fondo, con un prefisso noto o
  // seguito da una parola da password; non dentro passive, passport,
  // compass, bypass, passengers.
  r'(^|[^a-z])(new|old|confirm|current|user|login|re|repeat|verify|my|db|'
  r'admin)?pass([^a-z]|$|w|phrase|code|wort)|mot.?de.?passe|'
  r'pwd|secret|token|otp|cvv|cvc|csc|card.?(num|no)|cc.?(num|no)|'
  r'api.?key|auth(?!ors?([^a-z]|$))|session|^(pin|code|sid|key)$|'
  // Tredicesimo giro: anche mPIN e i codici TAN (mTAN, SMS-TAN). DEV B+,
  // F2: anche attaccati a un prefisso (smstan, pushtan, cardpin, userpin);
  // su 279ad7a2: anche attaccati a code o number (pincode, PINCODE,
  // tannumber). Un pincode indiano (un CAP) costa solo un valore coperto.
  // Lo stesso motivo della regola nella pagina ([kPinTanPattern]).
  '$kPinTanPattern|'
  // Decimo giro: pw, senha, PHPSESSID, ticket, JWT e le firme degli URL.
  // DEV B+, F4: anche user_pw, newPw, pw2 e MFA da solo.
  r'(^|[^a-z])(new|old|confirm|current|user|login|re|repeat|verify|my)?'
  r'pw[0-9]*([^a-z]|$)|(^|[^a-z0-9])mfa([^a-z]|$)|'
  // «senha» anche attaccata (novasenha), ma non «resenha», la recensione
  // (DEV B+, r18, R18-MASK-RESENHA-KEY). «parola» resta: in turco è la
  // password, e coprire un valore italiano costa poco.
  r'(?<!re)senha|sessid|ticket|jwt|^sig$|signature|credential|'
  // Undicesimo giro: abbreviazioni, altre lingue, chiavi di accesso, SAML.
  r'psw|pword|^mdp$|kennwort|contrase|wachtwoord|has[lł]o|parola|^clave$|'
  r'access.?key|saml|'
  // Dodicesimo giro: le stesse parole delle etichette e dei nomi dei campi.
  // Tredicesimo: `verif` con un `*` era lento su una chiave enorme; ora una
  // chiave oltre [_keyLimit] non arriva qui, e il tetto di 12 lettere
  // lasciava in chiaro verificationaccountcode (DEV B+, F5).
  r'(security|sms|verif[a-z]*|card|mfa|2fa|auth).?code|'
  r'(^|[^a-z])one.?time|'
  r'(^|[^a-z0-9])(cid|pan|cvn|ccv|2fa)([^a-z]|$)|two.?factor|numero.?carta|'
  r'kartennummer|codice.?(sicurezza|verifica)|heslo|jelszo|salasana|'
  r'losenord|sifre|lozinka|parool',
);

/// [s] in al massimo [max] unità, con `…` in fondo se si taglia: mai a metà
/// di una coppia surrogata (un'emoji).
String _cut(String s, int max) {
  if (s.length <= max) return s;
  if (max <= 0) return '';
  var end = max - 1;
  if (end > 0) {
    final last = s.codeUnitAt(end - 1);
    if (last >= 0xD800 && last <= 0xDBFF) end--;
  }
  return '${s.substring(0, end)}…';
}
