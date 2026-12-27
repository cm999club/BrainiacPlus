import 'dart:convert';
import 'dart:math';

import '../../../core/browser/browser_backend.dart';
import '../../../core/browser/compact_page.dart';
import '../../../core/browser/snapshot_nodes.dart';

/// Clic e scrittura dello strumento `browser` (spec 2026-11-18, fase 2): le
/// parti pure. Il riferimento di un elemento viene dall'ultima lettura della
/// pagina; qui si legge quella lettura, si decide se un clic chiede conferma,
/// si traducono le chiamate per i due motori e si scrivono gli script del
/// puntatore visibile. Lo strumento vero sta in `browser_tool.dart`.
///
/// Nomi verificati con `tools/list` sui pacchetti fissati:
/// - Playwright `@playwright/mcp@0.0.83`: `browser_click(target)`,
///   `browser_type(target, text, submit?)`, `browser_snapshot(target, boxes)`,
///   `browser_run_code_unsafe(code)`.
/// - Chrome DevTools `chrome-devtools-mcp@1.13.0`: `click(pageId, uid)`,
///   `fill(pageId, uid, value)`, `press_key(pageId, key)`,
///   `evaluate_script(pageId, function, args)`.

/// Le azioni che cambiano la pagina. Le altre sono in `kBrowserReadActions`.
const kBrowserWriteActions = {'click', 'type'};

/// Quanto dura lo spostamento del puntatore prima del clic (CSS, 350 ms).
const kPointerTravel = Duration(milliseconds: 350);

/// La chiamata vera a un server del browser: la fornisce `BrowserBackend.call`.
typedef BrowserCaller =
    Future<({String text, bool isError})> Function(
      String tool,
      Map<String, dynamic> arguments,
    );

/// Una chiamata a un server del browser: strumento e argomenti.
typedef BrowserCall = ({String tool, Map<String, dynamic> args});

/// Uno script dello strumento di cui si legge il valore, col suo numero
/// casuale ([nonce]): lo script restituisce `[numero, valore]`, e una
/// risposta senza lo stesso numero non vale (DEV B+, dopo l'ottavo giro: un
/// alert di un riquadro aveva finto il `### Result` del controllo dei campi
/// segreti). Il numero è nuovo a ogni chiamata, e la pagina non lo conosce
/// prima che lo script parta: su Playwright resta nel codice del motore,
/// fuori dalla pagina; su Chrome DevTools lo vede solo il documento dove lo
/// script gira, che risponde già per sé.
typedef ScriptCall = ({String tool, Map<String, dynamic> args, String nonce});

/// 128 bit casuali in esadecimale, da una fonte sicura.
String _newNonce() {
  final random = Random.secure();
  return [
    for (var i = 0; i < 16; i++)
      random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
}

/// Playwright: [code] (una funzione `async (page) => …`) che restituisce
/// `[numero, valore]`. Il numero sta nel codice che gira nel motore, mai in
/// una funzione mandata alla pagina.
ScriptCall _playwrightScript(String code) {
  final nonce = _newNonce();
  return (
    tool: 'browser_run_code_unsafe',
    args: <String, dynamic>{
      'code': 'async (page) => [${jsonEncode(nonce)}, await ($code)(page)]',
    },
    nonce: nonce,
  );
}

/// Chrome DevTools: lo script [function] della pagina, coi suoi elementi
/// [uids], che restituisce `[numero, valore]`.
ScriptCall devtoolsCheckedScript(
  String function, {
  List<String> uids = const [],
  String dialogAction = 'dismiss',
}) {
  final nonce = _newNonce();
  final call = devtoolsScript(
    'async (...a) => [${jsonEncode(nonce)}, await ($function)(...a)]',
    uids: uids,
    dialogAction: dialogAction,
  );
  return (tool: call.tool, args: call.args, nonce: nonce);
}

/// Il valore di `[numero, valore]` in [json], se il numero è [nonce].
({Object? value})? _nonced(String json, String nonce) {
  try {
    final v = jsonDecode(json);
    if (v is List && v.length == 2 && v[0] == nonce) return (value: v[1]);
  } catch (_) {}
  return null;
}

/// Il valore di uno script di Playwright ([_playwrightScript]): la riga dopo
/// il `### Result` in cima, col numero di [nonce]. Null se manca, se c'è un
/// dialogo aperto o se il numero non è quello.
({Object? value})? playwrightScriptValue(String text, String nonce) {
  final line = playwrightResultLine(text);
  return line == null ? null : _nonced(line, nonce);
}

/// Il valore di uno script di Chrome DevTools ([devtoolsCheckedScript]): il
/// blocco ```json col numero di [nonce]. Un blocco senza quel numero (il
/// testo di un dialogo, un messaggio) non vale. Null se non ce n'è.
///
/// Un blocco che non ha il numero si salta intero, fino alla sua chiusura:
/// ripartire dalla riga dopo l'apertura costava il quadrato dei recinti, e
/// la pagina può restituire migliaia di righe ```json (revisione di DEV B+
/// su c3533134).
({Object? value})? devtoolsScriptValue(String text, String nonce) {
  final lines = text.split('\n');
  for (var i = 0; i < lines.length; i++) {
    if (lines[i].trim() != '```json') continue;
    var end = i + 1;
    while (end < lines.length && lines[end].trim() != '```') {
      end++;
    }
    final value = _nonced(lines.sublist(i + 1, end).join('\n'), nonce);
    if (value != null) return value;
    i = end;
  }
  return null;
}

/// Chi conferma un clic su un controllo della pagina (non su un link).
typedef ConfirmBrowserClick = Future<bool> Function(BrowserElement element);

/// Chi conferma la chiusura delle schede col titolo enorme che bloccano le
/// risposte di Playwright (spec 2026-11-23): gli host da mostrare, uno per
/// scheda. Vero le chiude, falso le lascia aperte, null se nessuno ha
/// potuto rispondere (nessuna chat sullo schermo, run fermata).
typedef ConfirmCloseTabs = Future<bool?> Function(List<String> hosts);

/// Gli host di più schede su una riga, raggruppati nell'ordine in cui
/// arrivano: «uno.test (2), due.test». Una scheda senza host è «senza
/// indirizzo»; oltre [max] host, «e altri N».
String tabHostsLabel(List<String> hosts, {int max = 5}) {
  final counts = <String, int>{};
  for (final host in hosts) {
    final key = host.isEmpty ? 'senza indirizzo' : host;
    counts[key] = (counts[key] ?? 0) + 1;
  }
  final shown = [
    for (final e in counts.entries.take(max))
      e.value > 1 ? '${e.key} (${e.value})' : e.key,
  ].join(', ');
  final more = counts.length - max;
  return more > 0 ? '$shown e altri $more' : shown;
}

/// Chi conferma una scrittura che va oltre il campo: Invio che invia il
/// modulo ([submit]), un campo dentro un riquadro, la scelta di un valore in
/// un menu o un cursore ([typeNeedsConfirmation], quarta revisione).
typedef ConfirmBrowserType =
    Future<bool> Function(
      BrowserElement element,
      String text, {
      required bool submit,
    });

/// Il sito di una pagina senza host (`about:blank`, `data:`, `file:`): le
/// card dicono «una pagina senza indirizzo» (quindicesimo giro).
const kSiteWithoutAddress = '(senza indirizzo)';

/// Un elemento dell'ultima lettura: il riferimento con cui lo strumento lo
/// ritrova, il ruolo (`link`, `button`, `textbox`…), il nome e se sta dentro
/// un modulo.
class BrowserElement {
  final String ref;
  final String role;
  final String label;
  final bool inForm;

  /// La lettura non è sicura su questo elemento (un ref visto due volte, uid
  /// fuori ordine, un nome interrotto da una riga `uid=`): il clic chiede
  /// sempre conferma.
  final bool doubtful;

  /// Il ref compare più volte nella stessa lettura: nessun motore onesto lo
  /// scrive due volte, quindi una delle righe è finta. Clic e scrittura lo
  /// rifiutano (seconda revisione, F3).
  final bool ambiguous;

  /// Il riquadro (iframe) dell'elemento: null nella pagina, `''` di indirizzo
  /// ignoto, altrimenti il suo host. Un clic lì chiede sempre (quarta
  /// revisione).
  final String? frame;

  const BrowserElement({
    required this.ref,
    required this.role,
    required this.label,
    required this.inForm,
    this.doubtful = false,
    this.ambiguous = false,
    this.frame,
    this.password = false,
    this.choice = false,
    this.url,
    this.passwordUnknown = false,
    this.pointUnverified = false,
    this.keysExposedTo,
    this.submitAskedAgo,
    this.engineSupervised = false,
    this.site = '',
  });

  /// Il motore può chiudere da solo le finestre del sito mentre lavora
  /// (Chrome DevTools): ogni clic e ogni scrittura chiedono alla persona,
  /// e la card lo dice (proposta di DEV B+ dopo il dodicesimo giro).
  final bool engineSupervised;

  /// L'host della pagina dell'ultima lettura: le card lo dicono, perché dopo
  /// un redirect verso una pagina che somiglia la persona deve sapere dove
  /// approva (quattordicesimo giro). Vuoto se non si sa;
  /// [kSiteWithoutAddress] per una pagina senza host (`about:`, `data:`,
  /// `file:`).
  final String site;

  /// Quanto fa la sessione ha già chiesto un invio da questo sito: la card
  /// di un nuovo invio lo dice, perché il primo può essere già partito (DEV
  /// B+, nono giro). Null se non ce n'è uno recente.
  final Duration? submitAskedAgo;

  /// Chrome DevTools senza script scrive un tasto alla volta: con riquadri di
  /// altri indirizzi nella pagina (questi host), uno di loro può prendersi il
  /// fuoco e il testo. La scrittura chiede (sesta revisione).
  final String? keysExposedTo;

  /// Chrome DevTools clicca al centro dell'elemento senza guardare cosa c'è
  /// sopra (un banner, una pubblicità): se non lo si è potuto controllare, il
  /// clic chiede e la card lo dice (sesta revisione).
  final bool pointUnverified;

  /// Un campo senza verdetto del controllo delle password: prima di
  /// scriverci lo si verifica sul campo (quinta revisione).
  final bool passwordUnknown;

  /// L'indirizzo di un link, come lo scrive il motore (`/url:` di Playwright,
  /// `url` di Chrome DevTools); null se non ne ha.
  final String? url;

  /// Un campo password: lo strumento non ci scrive (spec 2026-11-18, §4).
  final bool password;

  /// `type` qui sceglie un valore (un menu a tendina, un elenco, un cursore)
  /// invece di scrivere testo: chiede, come un clic (quarta revisione).
  final bool choice;

  /// Lo stesso elemento in un riquadro di cui ora si sa l'host.
  BrowserElement withFrame(String? frame) => BrowserElement(
    ref: ref,
    role: role,
    label: label,
    inForm: inForm,
    doubtful: doubtful,
    ambiguous: ambiguous,
    frame: frame,
    password: password,
    choice: choice,
    url: url,
    passwordUnknown: passwordUnknown,
    pointUnverified: pointUnverified,
    keysExposedTo: keysExposedTo,
    submitAskedAgo: submitAskedAgo,
    engineSupervised: engineSupervised,
    site: site,
  );

  /// Lo stesso elemento, come scelta: il DOM dice che è un menu o un
  /// cursore anche se la lettura non lo sapeva (settima revisione).
  BrowserElement asChoice() => BrowserElement(
    ref: ref,
    role: role,
    label: label,
    inForm: inForm,
    doubtful: doubtful,
    ambiguous: ambiguous,
    frame: frame,
    password: password,
    choice: true,
    url: url,
    passwordUnknown: passwordUnknown,
    pointUnverified: pointUnverified,
    keysExposedTo: keysExposedTo,
    submitAskedAgo: submitAskedAgo,
    engineSupervised: engineSupervised,
    site: site,
  );

  /// Lo stesso elemento, col punto del clic non controllato.
  BrowserElement withPointUnverified() => BrowserElement(
    ref: ref,
    role: role,
    label: label,
    inForm: inForm,
    doubtful: doubtful,
    ambiguous: ambiguous,
    frame: frame,
    password: password,
    choice: choice,
    url: url,
    passwordUnknown: passwordUnknown,
    pointUnverified: true,
    keysExposedTo: keysExposedTo,
    submitAskedAgo: submitAskedAgo,
    engineSupervised: engineSupervised,
    site: site,
  );

  /// Lo stesso elemento, coi tasti esposti ai riquadri di [hosts].
  BrowserElement withKeysExposedTo(String hosts) => BrowserElement(
    ref: ref,
    role: role,
    label: label,
    inForm: inForm,
    doubtful: doubtful,
    ambiguous: ambiguous,
    frame: frame,
    password: password,
    choice: choice,
    url: url,
    passwordUnknown: passwordUnknown,
    pointUnverified: pointUnverified,
    keysExposedTo: hosts,
    submitAskedAgo: submitAskedAgo,
    engineSupervised: engineSupervised,
    site: site,
  );

  /// Lo stesso elemento, con un invio da questa pagina chiesto [ago] fa.
  BrowserElement withSubmitAsked(Duration ago) => BrowserElement(
    ref: ref,
    role: role,
    label: label,
    inForm: inForm,
    doubtful: doubtful,
    ambiguous: ambiguous,
    frame: frame,
    password: password,
    choice: choice,
    url: url,
    passwordUnknown: passwordUnknown,
    pointUnverified: pointUnverified,
    keysExposedTo: keysExposedTo,
    submitAskedAgo: ago,
    engineSupervised: engineSupervised,
    site: site,
  );

  /// Lo stesso elemento, su un motore dove ogni azione chiede.
  BrowserElement asSupervised() => BrowserElement(
    ref: ref,
    role: role,
    label: label,
    inForm: inForm,
    doubtful: doubtful,
    ambiguous: ambiguous,
    frame: frame,
    password: password,
    choice: choice,
    url: url,
    passwordUnknown: passwordUnknown,
    pointUnverified: pointUnverified,
    keysExposedTo: keysExposedTo,
    submitAskedAgo: submitAskedAgo,
    engineSupervised: true,
    site: site,
  );

  /// Lo stesso elemento sulla pagina di [site] (per le card). Su una pagina
  /// senza indirizzo ([kSiteWithoutAddress]) la lettura è dubbia: ogni clic e
  /// ogni scrittura chiedono (quindicesimo giro).
  BrowserElement atSite(String site) => BrowserElement(
    ref: ref,
    role: role,
    label: label,
    inForm: inForm,
    doubtful: doubtful || site == kSiteWithoutAddress,
    ambiguous: ambiguous,
    frame: frame,
    password: password,
    choice: choice,
    url: url,
    passwordUnknown: passwordUnknown,
    pointUnverified: pointUnverified,
    keysExposedTo: keysExposedTo,
    submitAskedAgo: submitAskedAgo,
    engineSupervised: engineSupervised,
    site: site,
  );
}

/// L'indirizzo del riquadro che contiene [ref] (Playwright non lo scrive
/// nella lettura): `ownerFrame()` dell'elemento, cioè l'indirizzo che il
/// motore conosce, non uno che la pagina possa dire. Tetto di 2 s.
ScriptCall playwrightFrameUrlRequest(String ref) => _playwrightScript(
  'async (page) => { const h = await page.locator('
  '${jsonEncode('aria-ref=$ref')}).elementHandle({ timeout: 2000 }); '
  'const f = h && await h.ownerFrame(); return f ? f.url() : ""; }',
);

/// L'host del riquadro dalla risposta di [playwrightFrameUrlRequest]: la
/// stringa col numero [nonce] dopo `### Result`. Null se manca o non è una
/// stringa.
String? playwrightFrameHost(String text, String nonce) {
  final v = playwrightScriptValue(text, nonce)?.value;
  return v is String ? urlHost(v) : null;
}

/// Il riferimento come lo scrive il modello: `1_13` o `uid=1_13`, `f3e21` o
/// `[ref=f3e21]`. Via gli spazi, il prefisso e le parentesi.
String normalizeBrowserRef(String raw) =>
    (raw.length <= 256 ? raw : raw.substring(0, 256))
        .trim()
        .replaceFirst(RegExp(r'^\[?(uid|ref)='), '')
        .replaceAll(RegExp(r'[\[\]"\s]'), '');

/// Un clic su un link (`link`: un `<a>` o un `[role=link]`) fuori da un modulo
/// va senza chiedere. Ogni altro controllo — un pulsante, un input submit, un
/// link dentro un modulo o dentro un riquadro — passa dalla conferma della
/// persona, e così ogni elemento dubbio ([BrowserElement.doubtful]). Compilare un campo con
/// [BrowserElement] non chiede mai nulla.
bool clickNeedsConfirmation(BrowserElement element) =>
    element.doubtful ||
    element.role != 'link' ||
    !_navigates(element.url) ||
    element.inForm ||
    element.frame != null ||
    element.engineSupervised;

/// Un link porta a un indirizzo: senza (un pulsante con `role=link`, un
/// `form=` fuori dal modulo) o con `javascript:` è un controllo (quarta
/// revisione).
///
/// Come il parser degli URL: tabulazioni e a capo via dovunque, controlli e
/// spazi via in testa (`java\tscript:` è javascript:). Un indirizzo che
/// comincia con una virgoletta è una lettura tagliata (un href oltre i 64 KB
/// perde la sua chiusura): non si sa dove porta, e il clic chiede (DEV B+ su
/// 641da6f4).
bool _navigates(String? url) {
  if (url == null) return false;
  final u = url
      .replaceAll(_tabsAndBreaks, '')
      .replaceFirst(_leadingControls, '')
      .toLowerCase();
  return u.isNotEmpty &&
      !u.startsWith('"') &&
      !u.startsWith("'") &&
      !u.startsWith('javascript:') &&
      !u.startsWith('vbscript:');
}

final _tabsAndBreaks = RegExp('[\t\n\r]');
final _leadingControls = RegExp('^[\u0000-\u0020]+');

/// Dove sta l'elemento, per le frasi e le card: niente se è nella pagina;
/// dentro un riquadro lo si dice, con l'host se si sa (quarta revisione).
String elementPlace(BrowserElement element) => switch (element.frame) {
  null => '',
  String() when sameSiteFrame(element) =>
    ' dentro un riquadro dello stesso sito',
  '' => ' dentro un riquadro (iframe) della pagina',
  final host => ' dentro un riquadro di $host',
};

/// Il riquadro di [element] ha lo stesso host della pagina: il clic e il
/// testo li riceve il sito, non un altro indirizzo (quindicesimo giro,
/// MCU-9: la card diceva «un riquadro di H, non del sito» su H).
bool sameSiteFrame(BrowserElement element) {
  final frame = element.frame;
  return frame != null && frame.isNotEmpty && frame == element.site;
}

/// Come si nomina l'elemento nelle frasi e nelle card: «button «Log in»».
String describeElement(BrowserElement element) => element.label.isEmpty
    ? element.role
    // Le virgolette della card sono sue: quelle di un'etichetta non la
    // chiudono (sesta revisione).
    : '${element.role} «${element.label.replaceAll('«', '"').replaceAll('»', '"')}»';

/// Gli elementi con riferimento di uno snapshot in testo, per motore
/// ([backend]): ogni nodo con un ref dell'albero intero. Il testo di Chrome
/// DevTools non ha escape nei nomi, quindi una pagina può fingere righe: letto
/// dal testo (senza l'albero JSON, che la lettura chiede sempre), ogni suo
/// elemento è dubbio e il suo clic chiede conferma (seconda revisione).
Map<String, BrowserElement> parseSnapshotElements(
  String snapshot,
  String backend,
) => elementsFromNodes(
  parseSnapshotNodes(snapshot, backend),
  doubtful: backend == kBrowserBackendChromeDevtools,
);

/// Gli elementi con riferimento di [nodes] già letti. Il modulo di un elemento
/// viene dagli antenati. Un ref visto due volte è ambiguo (lo strumento non lo
/// usa); [doubtful] rende dubbi tutti gli elementi (il loro clic chiede).
Map<String, BrowserElement> elementsFromNodes(
  List<SnapshotNode> nodes, {
  bool doubtful = false,
}) {
  final seen = <String, int>{};
  for (final n in nodes) {
    final ref = n.ref;
    if (ref != null) seen[ref] = (seen[ref] ?? 0) + 1;
  }
  final out = <String, BrowserElement>{};
  for (var i = 0; i < nodes.length; i++) {
    final ref = nodes[i].ref;
    if (ref == null) continue;
    out[ref] = BrowserElement(
      ref: ref,
      role: nodes[i].role,
      // La stessa etichetta della lettura (quarta revisione).
      label: elementLabel(nodes, i),
      inForm: nodes[i].inForm,
      doubtful: doubtful,
      ambiguous: seen[ref]! > 1,
      frame: nodes[i].frame,
      password: nodes[i].password,
      choice: _isChoice(nodes, i),
      url: nodes[i].attrs['url'],
      passwordUnknown: nodes[i].passwordUnknown,
    );
  }
  return out;
}

/// Il clic su [ref] per [backend]. [label] è il nome leggibile (Playwright lo
/// usa per chiedere il permesso al server).
BrowserCall browserClickRequest(String backend, String ref, String label) =>
    backend == kBrowserBackendChromeDevtools
    ? (tool: 'click', args: <String, dynamic>{'uid': ref})
    : (
        tool: 'browser_click',
        args: <String, dynamic>{'target': ref, 'element': label},
      );

/// La scrittura nel campo [ref] su Chrome DevTools senza script: `fill`, un
/// tasto alla volta (per questo chiede sempre). Non invia da solo: con
/// [submit] c'è un `press_key` Invio in più.
List<BrowserCall> devtoolsTypeRequests(
  String ref,
  String text, {
  bool submit = false,
}) => [
  (tool: 'fill', args: <String, dynamic>{'uid': ref, 'value': text}),
  if (submit) (tool: 'press_key', args: <String, dynamic>{'key': 'Enter'}),
];

/// Il centro dell'elemento [ref], per il puntatore. Playwright: `boundingBox`
/// sul suo locator, che non legge la pagina (una lettura parziale con
/// `target` sostituiva la mappa dei ref del motore, e il ref dopo falliva:
/// quarta revisione). Chrome DevTools: `evaluate_script` (serve il
/// JavaScript, come il puntatore).
ScriptCall browserBoxRequest(String backend, String ref) =>
    backend == kBrowserBackendChromeDevtools
    ? devtoolsCheckedScript(_centerScript, uids: [ref])
    : _playwrightScript(
        'async (page) => { const b = await page.locator('
        '${jsonEncode('aria-ref=$ref')})'
        '.boundingBox({ timeout: 2000 }); return b && '
        '{ x: b.x + b.width / 2, y: b.y + b.height / 2 }; }',
      );

/// La chiamata che esegue uno script della pagina ([script] è una funzione
/// `() => …`) per [backend]: Playwright lo passa a `page.evaluate`.
BrowserCall browserPageScriptRequest(String backend, String script) =>
    backend == kBrowserBackendChromeDevtools
    ? devtoolsScript(script)
    : (
        tool: 'browser_run_code_unsafe',
        args: <String, dynamic>{
          'code':
              'async (page) => { await page.evaluate($script); '
              "return 'ok'; }",
        },
      );

/// Uno script di BrainiacPlus su Chrome DevTools (`evaluate_script`), coi
/// suoi elementi [uids]. Ogni dialogo che la pagina apre mentre gira si
/// rifiuta: chrome-devtools-mcp 1.13.0 lo accetterebbe da solo
/// (`handleDialog: dialogAction ?? 'accept'`), e un «Sei sicuro?» aperto
/// apposta sarebbe passato senza la persona (verifica di DEV B+, F2-SHAPE-1).
/// Con [dialogAction] `''` il motore non lo tocca: resta alla persona, e lo
/// script finisce con un errore (undicesimo e tredicesimo giro).
BrowserCall devtoolsScript(
  String function, {
  List<String> uids = const [],
  String dialogAction = 'dismiss',
}) => (
  tool: 'evaluate_script',
  args: <String, dynamic>{
    'function': function,
    if (uids.isNotEmpty) 'args': uids,
    'dialogAction': dialogAction,
    // Senza attendere che la pagina stia ferma (fino a 3 s per script): il
    // controllo del punto deve restare a ridosso del clic (settima
    // revisione).
    'waitForStableDom': false,
  },
);

/// Il centro di un elemento passato per uid (Chrome DevTools, `args`).
const _centerScript =
    '(el) => { const r = el.getBoundingClientRect(); '
    'return {x: r.left + r.width / 2, y: r.top + r.height / 2}; }';

/// La riga dopo `### Result` in una risposta di `browser_run_code_unsafe`
/// (Playwright): il valore restituito, in JSON. Null se la sezione manca (un
/// errore).
String? playwrightResultLine(String text) {
  // Solo come prima riga della risposta: un riquadro può aprire un alert col
  // testo «### Result» e un risultato finto, e Playwright risponde col
  // dialogo prima del risultato vero (ottava revisione). Un dialogo aperto
  // dopo il risultato vero non lo cancella (nono giro): un valore finto non
  // avrebbe il numero della chiamata ([playwrightScriptValue]).
  final lines = text.split('\n');
  final i = lines.indexWhere((l) => l.trim().isNotEmpty);
  if (i < 0 || lines[i].trimRight() != '### Result' || i + 1 >= lines.length) {
    return null;
  }
  return lines[i + 1].trim();
}

/// Il centro dato da `boundingBox` (Playwright): l'oggetto `{x, y}` col
/// numero [nonce] dopo `### Result`. Null se manca (elemento sparito,
/// errore).
({double x, double y})? playwrightCenter(String text, String nonce) =>
    _centerOf(playwrightScriptValue(text, nonce)?.value);

/// Il centro dato da `evaluate_script` di Chrome DevTools: l'oggetto
/// `{"x":…,"y":…}` col numero [nonce] nel blocco ```json. Null se manca.
({double x, double y})? devtoolsCenter(String text, String nonce) =>
    _centerOf(devtoolsScriptValue(text, nonce)?.value);

({double x, double y})? _centerOf(Object? o) {
  if (o is! Map) return null;
  final x = o['x'];
  final y = o['y'];
  if (x is! num || y is! num) return null;
  return (x: x.toDouble(), y: y.toDouble());
}

/// La pagina selezionata nella lista di Chrome DevTools (`N: Titolo (url)
/// [selected]`). Null se nessuna è selezionata o la lista è vuota.
({String title, String url})? devtoolsSelectedPage(String listing) {
  for (final line in devtoolsPagesLines(listing)) {
    final tab = devtoolsTabLine(line);
    if (tab != null && tab.selected && tab.url != null) {
      return (title: tab.title, url: tab.url!);
    }
  }
  return null;
}

/// Le righe delle schede in una risposta di `list_pages`: quelle dopo
/// l'ultima riga `## Pages`. Prima, chrome-devtools-mcp mette il messaggio di
/// un dialogo aperto, scritto dalla pagina: una sua riga `7: Finta (…)
/// [selected]` sceglieva la scheda (DEV B+ su 641da6f4, SL-4). Senza
/// intestazione, tutte.
Iterable<String> devtoolsPagesLines(String listing) {
  final lines = listing.split('\n');
  final header = lines.lastIndexWhere((l) => l.trimRight() == '## Pages');
  return header < 0 ? lines : lines.skip(header + 1);
}

/// Una riga di scheda di Chrome DevTools, `N: Titolo (url) [selected]`, letta
/// senza tagliarla e senza RegExp: un indirizzo oltre i 64 KB perdeva
/// «[selected]» (DEV B+ su 641da6f4). L'indirizzo è l'ultimo `(…)` senza
/// spazi della riga, come prima: un titolo non lo sposta; null se la riga non
/// ne ha. Un numero di più di 9 cifre non è una scheda (SL-4: int.parse
/// lanciava prima del clic). Null se la riga non è una scheda.
({int id, String title, String? url, bool selected})? devtoolsTabLine(
  String raw,
) {
  var line = lineSafe(raw).trimRight();
  final colon = line.indexOf(': ');
  if (colon <= 0 || colon > 9) return null;
  for (var k = 0; k < colon; k++) {
    final c = line.codeUnitAt(k);
    if (c < 0x30 || c > 0x39) return null;
  }
  final id = int.parse(line.substring(0, colon));
  line = line.substring(colon + 2);
  final selected = line.endsWith('[selected]');
  if (selected) {
    line = line.substring(0, line.length - '[selected]'.length).trimRight();
  }
  final open = line.endsWith(')') ? line.lastIndexOf(' (') : -1;
  final url = open < 0 ? null : line.substring(open + 2, line.length - 1);
  if (url == null || url.isEmpty || url.contains(_space)) {
    return (id: id, title: line, url: null, selected: selected);
  }
  return (id: id, title: line.substring(0, open), url: url, selected: selected);
}

final _space = RegExp(r'\s');

/// La pagina dalle righe `- Page URL:` e `- Page Title:` che Playwright mette
/// in coda a ogni azione. Null senza la riga dell'indirizzo; il titolo è null
/// senza la sua riga.
({String? title, String url})? playwrightPage(String text) {
  // Solo dalla sezione Page (un dialogo può scrivere righe simili altrove),
  // riga per riga e senza separatori Unicode (quinta revisione).
  String? url, title;
  for (final line in playwrightPageLines(text)) {
    url ??= _pwPageUrl.firstMatch(engineLine(line))?.group(1);
    title ??= _pwPageTitle.firstMatch(engineLine(line))?.group(1)?.trim();
  }
  if (url == null) return null;
  // Senza la riga del titolo l'indirizzo basta: si chiedeva la pagina con
  // uno script, che in un documento senza script aspettava 60 s (DEV B+ su
  // 2ecfa505). Il titolo però non si sa: il motore toglie la riga per un
  // titolo vuoto, ma anche quando page.title() perde la corsa con un dialogo
  // o con una navigazione, e «Titolo:» vuoto era falso per una pagina che il
  // titolo lo ha (DEV B+ su 4f772064, PW-MISSING-TITLE-READ-AS-EMPTY).
  return (title: title, url: url);
}

final _pwPageUrl = RegExp(r'^- Page URL: (\S+)\s*$');
final _pwPageTitle = RegExp(r'^- Page Title: (.+)$');

/// L'elenco delle schede per il modello (quarta revisione): una riga per
/// scheda, col titolo su una riga e l'indirizzo come nella testata (host
/// intero, nome utente tolto). Playwright: il JSON di [playwrightTabsRequest];
/// Chrome DevTools: il contenuto strutturato, o `1: Titolo (url) [selected]`
/// (l'indirizzo è l'ultimo `(…)` della riga: un titolo non lo sposta).
String compactTabs(
  String listing,
  String backend, {
  Map<String, dynamic>? data,
  String? nonce,
  int maxChars = kTabsMaxChars,
}) {
  // Prima le schede come le dà il motore (riferimenti, senza lavoro), poi
  // le righe solo finché c'è posto: ognuna si copriva anche se poi si
  // tagliava, e 2.000 schede costruite contro le chiavi tenevano ferma l'app
  // 4-8 s (DEV B+, r17, R16-DOS-TABS-MASK-RESIDUAL).
  final tabs = <(Object, bool, String, String)>[];
  final devtools = backend == kBrowserBackendChromeDevtools;
  // Chrome DevTools: il contenuto strutturato, quando c'è (quinta revisione).
  final structured = devtools ? _devtoolsPages(data) : const [];
  if (structured.isNotEmpty) {
    for (final p in structured) {
      tabs.add((p.id, p.selected, p.title, p.url));
    }
  } else if (devtools) {
    for (final raw in devtoolsPagesLines(listing)) {
      final tab = devtoolsTabLine(raw);
      if (tab == null || tab.url == null) continue;
      tabs.add((tab.id, tab.selected, tab.title, tab.url!));
    }
  } else {
    // Playwright: il JSON di [playwrightTabsRequest] col suo numero [nonce],
    // mai il testo.
    final v = nonce == null
        ? null
        : playwrightScriptValue(listing, nonce)?.value;
    if (v is List) {
      for (var i = 0; i < v.length; i++) {
        final t = v[i];
        if (t is List &&
            t.length == 3 &&
            t[0] is bool &&
            t[1] is String &&
            t[2] is String) {
          tabs.add((i, t[0] as bool, t[2] as String, t[1] as String));
        }
      }
    }
  }
  if (tabs.isEmpty) return 'Nessuna scheda letta.';
  String line((Object, bool, String, String) t) =>
      '\n- ${t.$1}${t.$2 ? ' (attuale)' : ''}: '
      '${compactTitle(t.$3)} — ${compactUrl(t.$4)}';
  // Il conto delle schede non mostrate e la scheda attuale stanno sempre
  // nel tetto: l'elenco lo superava, la risposta lo tagliava di nuovo, e
  // il conto non arrivava mai; la scheda attuale, oltre il tetto, non c'era
  // (DEV B+, r18, TABS-NOTE-CUT e TABS-CURRENT-HIDDEN).
  final current = tabs.indexWhere((t) => t.$2);
  final currentLine = current < 0 ? '' : line(tabs[current]);
  final out = StringBuffer('Schede aperte:');
  var shown = 0;
  for (var i = 0; i < tabs.length; i++) {
    if (i == current) {
      out.write(currentLine);
      shown++;
      continue;
    }
    final kept = i < current ? currentLine.length : 0;
    if (out.length + _tabLineMax + kept + _tabsNoteMax > maxChars) continue;
    out.write(line(tabs[i]));
    shown++;
  }
  final rest = tabs.length - shown;
  return '$out${rest > 0 ? '\n… e altre $rest schede, non mostrate.' : ''}';
}

/// La riga più lunga di una scheda: titolo e indirizzo hanno già un tetto
/// ([compactTitle], [compactUrl]).
const _tabLineMax = 600;

/// La riga col conto delle schede non mostrate.
const _tabsNoteMax = 48;

/// Quanto testo dell'elenco delle schede si prepara: quello che la risposta
/// dello strumento porta comunque al modello (`kBrowserMaxChars`).
const kTabsMaxChars = 12000;

/// Id del puntatore nel DOM della pagina.
const kBrowserPointerId = 'brainiac-pointer';

String _num(double v) => v.isFinite ? v.toStringAsFixed(1) : '0.0';

/// Il puntatore visibile: una freccia fissa sopra la pagina, con la punta
/// sul centro del bersaglio ([x], [y] in pixel della finestra), spostata con
/// una transizione di 350 ms. Idempotente: la prima volta lo crea, poi lo
/// sposta. Non tocca il layout né gli eventi (`pointer-events: none`).
String pointerScript(double x, double y) =>
    '''() => {
  try {
    let el = document.getElementById('$kBrowserPointerId');
    if (!el) {
      el = document.createElement('div');
      el.id = '$kBrowserPointerId';
      el.setAttribute('aria-hidden', 'true');
      el.innerHTML = '<svg width="14" height="22" viewBox="0 0 14 22"><path d="M0 0 L0 17 L4.2 13.2 L7.2 20 L9.8 18.8 L6.8 12.2 L12.6 12.2 Z" fill="#ffffff" stroke="#111111" stroke-width="1.2" stroke-linejoin="round"/></svg>';
      el.style.cssText = 'position:fixed;left:0;top:0;z-index:2147483647;pointer-events:none;transition:transform 350ms ease-out;will-change:transform;';
      (document.body || document.documentElement).appendChild(el);
    }
    el.style.transform = 'translate(${_num(x)}px, ${_num(y)}px)';
  } catch (e) {}
  return true;
}''';

/// Il cerchio che si allarga sul punto del clic, da solo (si toglie dopo
/// 600 ms). Un clic riuscito lo mostra; un fallito no.
String clickRipple(double x, double y) =>
    '''() => {
  try {
    if (!document.getElementById('$kBrowserPointerId-style')) {
      const st = document.createElement('style');
      st.id = '$kBrowserPointerId-style';
      st.textContent = '@keyframes brainiac-ripple { from { transform: translate(-50%, -50%) scale(0.2); opacity: 0.9; } to { transform: translate(-50%, -50%) scale(1.6); opacity: 0; } }';
      (document.head || document.documentElement).appendChild(st);
    }
    const r = document.createElement('div');
    r.className = 'brainiac-ripple';
    r.style.cssText = 'position:fixed;left:${_num(x)}px;top:${_num(y)}px;width:28px;height:28px;border-radius:50%;border:2px solid #4fc3f7;pointer-events:none;z-index:2147483646;transform:translate(-50%, -50%) scale(0.2);animation:brainiac-ripple 500ms ease-out forwards;';
    (document.body || document.documentElement).appendChild(r);
    setTimeout(() => r.remove(), 600);
  } catch (e) {}
  return true;
}''';

/// Toglie il puntatore e i cerchi, quando la scheda o la sessione finiscono.
String hidePointerScript() =>
    '''() => {
  try {
    const p = document.getElementById('$kBrowserPointerId');
    if (p) p.remove();
    document.querySelectorAll('.brainiac-ripple').forEach((e) => e.remove());
  } catch (e) {}
  return true;
}''';

/// Playwright dà il ruolo `form` solo a un `<form>` con un nome accessibile:
/// un link dentro un modulo senza nome (i `__doPostBack` di ASP.NET, un «Paga
/// ora» che invia) nella lettura sembra fuori. Al clic si chiede alla pagina
/// se l'elemento sta in un modulo: risale anche gli slot e gli shadow root, e conta
/// l'attributo `form` (un pulsante fuori che invia un modulo per id). Un ref
/// sparito non deve bloccare 30 s: tetto di 5 (terza revisione).
ScriptCall playwrightFormCheckRequest(String ref) => _playwrightScript(
  'async (page) => await page.locator(${jsonEncode('aria-ref=$ref')})'
  '.evaluate((e) => { for (let n = e; n; n = n.assignedSlot || '
  'n.parentElement || n.getRootNode().host) { '
  "if (n.localName === 'form' || n.form) "
  'return true; } return false; }, undefined, { timeout: 5000 })',
);

/// Vero solo se il controllo del modulo ha risposto `false` col numero
/// [nonce]: un errore, `true` o una risposta di forma ignota chiedono la
/// conferma.
bool playwrightSurelyOutsideForm(String text, String nonce) =>
    playwrightScriptValue(text, nonce)?.value == false;

/// Quali dei campi [refs] sono password (Playwright non lo scrive nella
/// lettura, e ne scrive il valore in chiaro): un controllo sul DOM di tutti
/// insieme, un secondo al massimo per campo e un tetto solo di 1,5 s (una
/// pubblicità che rifà i suoi campi non fa più scadere la lettura: quinta
/// revisione). Risponde coi verdetti avuti in tempo.
ScriptCall playwrightPasswordCheckRequest(List<String> refs) =>
    _playwrightScript(
      'async (page) => { const verdicts = {}; await Promise.race(['
      'Promise.all(${jsonEncode(refs)}.map(async (ref) => { try { '
      'verdicts[ref] = await page.locator("aria-ref=" + ref).evaluate('
      '$_secretFieldJs, undefined, { timeout: 1000 }); } catch {} })), '
      'new Promise((resolve) => setTimeout(resolve, 1500))]); '
      'return verdicts; }',
    );

/// Un campo segreto, nel DOM: un `<input type=password>`, un campo con
/// `autocomplete` da password o da codice usa e getta, o coperto da
/// `-webkit-text-security` (sesta revisione). Anche un campo che lo dice
/// solo col `name` o l'`id` (carta, CVC, OTP, PIN), e un `autocomplete` in
/// maiuscolo (ottava revisione); nono giro: altri nomi comuni, e meno falsi
/// segreti.
final _secretFieldJs =
    '(e) => { if (!(e instanceof HTMLInputElement || '
    'e instanceof HTMLTextAreaElement)) return false; '
    'if (e.type === "password") return true; '
    'if (/\\b(current-password|new-password|one-time-code|cc-number|cc-csc|'
    'cc-exp(-month|-year)?)\\b/i.test('
    '(e.getAttribute("autocomplete") || "").slice(0, 256))) return true; '
    // Le parole in camelCase si separano prima (decimo giro: codiceOtp,
    // userPin, accessToken restavano attaccate e non si riconoscevano).
    // Nome e id li sceglie la pagina: la regola ne guarda inizio e fine,
    // 256 caratteri ciascuno (DEV B+ dopo il tredicesimo giro).
    // Una parola tagliata a metà sugli orli non conta: unite, «Pakis|tan»
    // davano un «tan» (DEV B+ su 641da6f4).
    'const raw = (e.getAttribute("name") || "") + " " + (e.id || ""); '
    'const cut = raw.length > 512 ? raw.slice(0, 256).replace('
    r'/[\p{L}\p{N}]+$/u, "") + " " + raw.slice(-256).replace('
    r'/^[\p{L}\p{N}]+/u, "") : raw; '
    // Anche agli acronimi (TANCode, userPINCode), come le chiavi (MV3-1).
    r'const k = cut.replace(/([a-z0-9])([A-Z])/g, "$1 $2")'
    r'.replace(/([A-Z])([A-Z][a-z])/g, "$1 $2").toLowerCase(); '
    r'const w = k.replace(/[_\-.]+/g, " "); '
    // Nono giro: anche cardNo, x_card_code, sms_code, ccno, cid, token e i
    // nomi italiani; accNumber (un conto) e pincode (un CAP) non lo sono.
    r'if (/card[^a-z0-9]{0,3}(num|no([^a-z]|$)|code)|'
    r'(^|[^a-z])cc[^a-z0-9]?(num|no([^a-z]|$))|cvv|cvc|'
    r'security[^a-z0-9]{0,3}code|'
    r'(sms|verif[a-z]{0,12}|mfa|2fa|otp|auth)[^a-z0-9]{0,3}code|'
    r'(two|2)[^a-z0-9]{0,3}factor|'
    r'(^|[^a-z])one[^a-z0-9]{0,3}time|(^|[^a-z])t?otp|'
    // Tredicesimo giro: anche mPIN e i codici TAN (mTAN, sms_tan); ora PIN
    // e TAN sono qui sotto, con le chiavi.
    r'(^|[^a-z])(pan|csc|cvn|cid|token)([^a-z]|$)|'
    r'numero[^a-z0-9]{0,3}carta|codice[^a-z0-9]{0,3}(verifica|sicurezza)/'
    '.test(k)) return true; '
    // PIN e TAN come nelle chiavi degli indirizzi: attaccati a un prefisso
    // o a code (smstan, cardpin, tpin, TANCode), e MFA da solo (DEV B+, r16,
    // MV3-1). Un TAN con un tasso nel nome o nelle etichette è il tasso di
    // un mutuo, non un codice (MV3-3, come F6 per le etichette).
    'if (new RegExp(${jsonEncode(kDomPinPattern)}).test(k)) return true; '
    'if (new RegExp(${jsonEncode(kDomCodedTanPattern)}).test(k)) return true; '
    'if (new RegExp(${jsonEncode(kDomBareTanPattern)}).test(k)) { '
    'const parts = [e.getAttribute("aria-label") || "", '
    'e.getAttribute("placeholder") || "", e.getAttribute("title") || "", '
    '...Array.from(e.labels || [], (l) => (l.textContent || "").slice(0, '
    '256))]; const told = parts.join(" ").slice(0, 1024); '
    // Un tasso attaccato al TAN, nel nome o nelle etichette; le parole che
    // dicono solo un tasso, o un `%` che è un'unità, solo se le etichette
    // non nominano il TAN (diciassettesimo giro, importante 2); un `%` o un
    // tasso d'esempio da soli solo in un'etichetta per volta
    // (diciannovesimo giro, importante 1).
    'const rate = new RegExp(${jsonEncode(kTanRatePattern)}, "i").test(w) || '
    'new RegExp(${jsonEncode(kTanRatePattern)}, "i").test(told) || '
    r'(!/\btan\b/i.test(told) && '
    '(new RegExp(${jsonEncode(kRateWordsPattern)}, "i").test(told) || '
    'parts.some((p) => p.length <= 64 && '
    'new RegExp(${jsonEncode(kRateAlonePattern)}, "i").test(p)))); '
    'if (!rate) return true; } '
    r'if (/(^|[^a-z0-9])mfa([^a-z]|$)/.test(k)) return true; '
    // Quattordicesimo giro: le parole da password, le stesse delle etichette
    // e degli indirizzi, più le abbreviazioni dei nomi (pass, pwd, pw). Una
    // password rivelata con l'occhio è un campo di testo, e passava.
    'if (new RegExp(${jsonEncode(_domPasswordPattern)}, "u").test(w)) '
    'return true; '
    // Le abbreviazioni solo come nome intero (DEV B+ su 5f0a9218, MCU-8).
    'const abbrev = new RegExp(${jsonEncode(_domAbbrevPattern)}, "u"); '
    'if ([e.getAttribute("name") || "", e.id || ""].some((x) => '
    'abbrev.test(x.slice(0, 64).toLowerCase()))) return true; '
    'const s = getComputedStyle(e); '
    'return (s.webkitTextSecurity || s.getPropertyValue("-webkit-text-security") '
    '|| "none") !== "none"; }';

/// I verdetti dalla risposta di [playwrightPasswordCheckRequest]: l'oggetto
/// col numero [nonce] dopo `### Result`, ref → password sì o no. Null se
/// manca o non è un oggetto; un valore che non è un sì o un no si ignora.
Map<String, bool>? playwrightPasswordVerdicts(String text, String nonce) {
  final v = playwrightScriptValue(text, nonce)?.value;
  if (v is! Map) return null;
  return {
    for (final e in v.entries)
      if (e.key is String && e.value is bool) e.key as String: e.value as bool,
  };
}

/// Su Chrome DevTools con gli script accesi: il campo [uid] è una password?
/// Chrome mostra i pallini solo a campo pieno (quinta revisione).
ScriptCall devtoolsPasswordCheckRequest(String uid) =>
    devtoolsCheckedScript(_secretFieldJs, uids: [uid]);

/// Il sì o no di `evaluate_script` (Chrome DevTools), col numero [nonce].
/// Null se manca o non è un sì o un no.
bool? devtoolsScriptBool(String text, String nonce) {
  final v = devtoolsScriptValue(text, nonce)?.value;
  return v is bool ? v : null;
}

/// Una scrittura chiede alla persona quando va oltre il campo (spec
/// 2026-11-18, §4; quarta revisione): Invio invia il modulo ([submit]); in un
/// riquadro il testo lo riceve un altro sito; in un menu o un cursore si
/// cambia una scelta; un elemento dubbio può non essere quello mostrato. Un
/// campo semplice della pagina non chiede.
bool typeNeedsConfirmation(BrowserElement element, {required bool submit}) =>
    submit ||
    element.frame != null ||
    element.doubtful ||
    element.choice ||
    element.keysExposedTo != null ||
    element.engineSupervised;

/// `type` scrive solo nei campi: ogni altro ruolo (un pulsante, una scheda,
/// una casella, un interruttore, una voce di menu) si cambia con un clic, che
/// chiede. Chrome DevTools decide dal DOM, non dal ruolo: un
/// `<input type=checkbox role=button>` si sarebbe spuntato con «true», e il
/// risultato avrebbe detto «Testo scritto» (quinta revisione). `generic` è il
/// `contenteditable` delle chat.
bool typeRefusedRole(BrowserElement element) =>
    !_typeRoles.contains(element.role);

const _typeRoles = {
  'textbox',
  'searchbox',
  'spinbutton',
  'combobox',
  'listbox',
  'slider',
  'Date',
  'DateTime',
  'InputTime',
  'ColorWell',
  'generic',
};

/// Ruoli dove `type` sceglie un valore invece di scrivere testo.
const _valueChoices = {'listbox', 'slider'};

/// Vero se `type` sul nodo [i] sceglie un valore: un elenco, un cursore, o un
/// `combobox` con le sue opzioni sotto (un `<select>`; una casella di ricerca
/// con suggerimenti non ne ha).
bool _isChoice(List<SnapshotNode> nodes, int i) {
  final n = nodes[i];
  if (_valueChoices.contains(n.role)) return true;
  if (n.role != 'combobox') return false;
  for (
    var j = i + 1, seen = 0;
    j < nodes.length && nodes[j].indent > n.indent && seen < 200;
    j++, seen++
  ) {
    if (nodes[j].role == 'option') return true;
  }
  return false;
}

/// La scheda selezionata dal contenuto strutturato di `list_pages` (Chrome
/// DevTools, `pages: [{id, url, title, selected}]`): un titolo non la sposta.
/// Null se manca.
({int id, String title, String url})? devtoolsSelectedFromData(
  Map<String, dynamic>? data,
) {
  for (final p in _devtoolsPages(data)) {
    if (p.selected) return (id: p.id, title: p.title, url: p.url);
  }
  return null;
}

/// Le schede del contenuto strutturato di `list_pages`, in ordine.
List<({int id, String title, String url, bool selected})> _devtoolsPages(
  Map<String, dynamic>? data,
) {
  final pages = data?['pages'];
  if (pages is! List) return const [];
  return [
    for (final p in pages)
      if (p is Map && p['id'] is int)
        (
          id: p['id'] as int,
          title: p['title'] is String ? p['title'] as String : '',
          url: p['url'] is String ? p['url'] as String : '',
          selected: p['selected'] == true,
        ),
  ];
}

/// Titolo e indirizzo della pagina chiesti a Playwright, quando la sua
/// risposta non ha la sezione Page: l'indirizzo che il motore conosce, in
/// JSON, non righe di testo (quinta revisione).
ScriptCall playwrightPageInfoRequest() =>
    _playwrightScript('async (page) => [page.url(), await page.title()]');

/// Titolo e indirizzo dalla risposta di [playwrightPageInfoRequest], col
/// numero [nonce]; null se non è una lista di due stringhe.
({String title, String url})? playwrightPageInfo(String text, String nonce) {
  final v = playwrightScriptValue(text, nonce)?.value;
  if (v is List && v.length == 2 && v[0] is String && v[1] is String) {
    return (title: v[1] as String, url: v[0] as String);
  }
  return null;
}

/// Su Chrome DevTools con gli script: il clic di [uid] arriva a lui? Il
/// motore clicca al centro dell'elemento senza guardare cosa c'è sopra, come
/// fa invece Playwright. Qui lo si porta in vista come farà il motore (al
/// centro, se non è tutto visibile) e si guarda chi c'è nel centro del suo
/// primo riquadro, anche dentro gli shadow root (sesta revisione).
ScriptCall devtoolsHitTestRequest(String uid) => devtoolsCheckedScript(
  '(el) => { const r0 = el.getBoundingClientRect(); '
  'if (!(r0.top >= 0 && r0.left >= 0 && r0.bottom <= innerHeight && '
  'r0.right <= innerWidth)) el.scrollIntoView({ block: "center", '
  'inline: "center", behavior: "instant" }); '
  'const r = el.getClientRects()[0] || el.getBoundingClientRect(); '
  'const x = r.left + r.width / 2, y = r.top + r.height / 2; '
  'let hit = document.elementFromPoint(x, y); '
  'while (hit && hit.shadowRoot) { '
  'const inner = hit.shadowRoot.elementFromPoint(x, y); '
  'if (!inner || inner === hit) break; hit = inner; } '
  'for (let n = hit; n; n = n.parentNode || n.host) '
  'if (n === el) return true; return false; }',
  uids: [uid],
);

/// Su Chrome DevTools con gli script: il testo nel campo [uid] in un colpo
/// solo, come fa puppeteer da 100 caratteri in su. `fill` scrive un tasto
/// alla volta, e ogni tasto va a chi ha il fuoco in quel momento: una
/// pubblicità che se lo prende riceve il testo (sesta revisione). Risponde
/// `ok`, `select` (un menu: lo sceglie `fill`) o `no` (non è un campo di
/// testo: una casella con `role=textbox` si sarebbe spuntata).
ScriptCall devtoolsSetValueRequest(
  String uid,
  String text, {
  bool allowChoice = false,
  bool submit = false,
  String key = '',
}) => devtoolsCheckedScript(
  // Gli `args` di evaluate_script sono solo uid di elementi: il testo sta
  // nella funzione, come stringa JSON (scoperto dal vivo).
  '(el) => ($_setValueJs)(el, ${jsonEncode(text)}, $allowChoice, $submit, '
  'true, ${jsonEncode(key)})',
  uids: [uid],
);

/// Una chiave nuova per una scrittura rimandata di Chrome DevTools.
String newWriteKey() => _newNonce();

/// La stringa restituita da `evaluate_script` (Chrome DevTools), col numero
/// [nonce]. Null se manca o non è una stringa.
String? devtoolsScriptString(String text, String nonce) {
  final v = devtoolsScriptValue(text, nonce)?.value;
  return v is String ? v : null;
}

/// Le schede di Playwright in JSON, `[corrente, url, titolo]` per scheda: il
/// testo `[titolo](url)` di `browser_tabs` non si divide con certezza, perché
/// Chrome lascia `[ ] ( )` nel percorso di un indirizzo (sesta revisione).
ScriptCall playwrightTabsRequest() => _playwrightScript(
  'async (page) => Promise.all(page.context().pages().map(async (p) => '
  '[p === page, p.url(), await p.title()]))',
);

/// Playwright: porta davanti la scheda dell'agente e ne dice l'indirizzo (il
/// passaggio di controllo, spec 2026-12-27-browser-handoff).
ScriptCall playwrightBringForwardRequest() => _playwrightScript(
  'async (page) => { await page.bringToFront(); return page.url(); }',
);

/// Su Chrome DevTools con gli script: quali dei campi [uids] (dello stesso
/// riquadro) sono segreti, in un colpo solo. Risponde una lista di sì o no,
/// nell'ordine (settima revisione: le letture di Chrome DevTools non
/// guardavano il DOM, e codici e carte restavano in chiaro).
ScriptCall devtoolsSecretCheckRequest(List<String> uids) =>
    devtoolsCheckedScript('(...els) => els.map($_secretFieldJs)', uids: uids);

/// Le parole da password per i nomi e gli id dei campi nella pagina: quelle
/// condivise ([kPasswordWords]) più le abbreviazioni da nome di campo. «re»
/// attaccato vale solo davanti a pass (repassword): davanti a senha faceva
/// della «resenha» portoghese, una recensione, un segreto (DEV B+, r17,
/// R17-RESENHA).
final _domPasswordPattern =
    '(^|[^\\p{L}\\p{N}])(?:new|old|confirm|current|user|login|re(?=pass)|'
    'repeat|verify|my)?(?:${kPasswordWords.map(RegExp.escape).join('|')})\\d*'
    '(?=[^\\p{L}\\p{N}]|\$)|${kPasswordWordsAnywhere.join('|')}';

/// Le abbreviazioni da password nei nomi dei campi (pass, pw, pwd, psw,
/// pword, mdp): solo come nome intero, forse dopo un prefisso noto e con cifre
/// in fondo. Come parole dentro un nome erano anche boarding_pass,
/// season_pass, pass_type e pw_unit (DEV B+ su 5f0a9218, MCU-8).
const _domAbbrevPattern =
    r'^(?:(?:new|old|confirm|current|user|login|re|repeat|verify|my|db|'
    r'admin|account)[_\-. ]?)?(?:pass|passwd|pwd|pw|psw|pword|mdp)\d*$';

/// Quanti passi di microtask lo strumento lascia alla pagina dopo ogni suo
/// evento dell'Invio (keydown, keypress, clic, invio). Un Invio vero li
/// lascia finire tutti prima dell'evento dopo, senza far girare nessun task.
/// Dalla pagina la coda dei microtask non si vede, quindi il tetto è fisso
/// (DEV B+, r16, ENTER-DRAIN-CAP: con 32 passi una catena di 70 pagava due
/// volte; il sedicesimo giro li aveva portati a 4.096).
///
/// Il limite: prima dell'invio nativo gli svuotamenti sono al più quattro
/// (dopo keydown, keypress, il clic e il submit dello strumento), e gli
/// annulli dei tasti si rileggono dopo ognuno. Un annullo che arriva più di
/// circa 65.000 passi dopo il keydown, o uno «Invia» spento dopo più di
/// circa 49.000 (tre svuotamenti), non si vede in tempo. Allora il modulo
/// parte, e un sito che paga nel keydown può pagare due volte. Un gestore
/// del submit che annulla più di 16.384 passi dopo l'invio non si vede
/// prima del POST nativo, che parte; dopo il POST si svuota ancora una
/// volta, e un annullo arrivato entro altri 16.384 passi fa dire «può
/// essere partito due volte» (DEV B+, r18, ENTER-SUBMIT-CHAIN-TWICE-
/// UNREPORTED). Le catene vere (validazioni asincrone, rendering dei framework) sono di
/// decine o centinaia di passi; una di 16.384 blocca già la sua scheda per
/// tutto quel tempo.
///
/// Senza tetto non si può: lo svuotamento intero passa per un task, e con il
/// task girano quelli della pagina (provato dal vivo il 2026-11-23, catene
/// di 100 e di 200.000 passi):
/// - messaggi `MessageChannel` mandati prima dei tasti: fra i nostri passi
///   girano il timer a 0 ms della pagina, un suo `postTask` user-visible e un
///   suo messaggio;
/// - `scheduler.yield()`: timer, messaggi e `postTask` user-visible restano
///   dopo, ma passano prima il `requestAnimationFrame` quando è pronto un
///   frame, un `postTask` user-blocking e lo `scheduler.yield()` della
///   pagina.
///
/// Il costo, misurato il 2026-11-23 su 16.384 `await` di fila: su
/// Playwright da 0,5 a 1,6 ms; su Chrome DevTools, che registra le pile
/// asincrone, da 24 a 60 ms. Al più cinque volte per Invio: dopo il keydown,
/// il keypress, il clic, il submit e l'invio nativo (DEV B+, r17,
/// ENTER-DRAIN-COUNT-DOC: la nota diceva tre).
const kEnterDrainSteps = 16384;

/// Il valore [text] nel campo [el] in un colpo (sesta e settima revisione):
/// il setter nativo e poi `input` e `change` (un `contenteditable` con
/// `insertText`), come fa puppeteer da 100 caratteri in su. Un menu o un
/// cursore è una scelta: senza [allowChoice] risponde `choice` e non tocca
/// niente; con, sceglie l'opzione col nome visibile [text] (`nooption` se non
/// c'è, `ambiguous` se sono più d'una). Risponde `changed` se il campo ha
/// cambiato il testo oltre spazi e maiuscole, `no` se non è un campo di testo
/// (una casella con `role=textbox`). Con [submit]: `submitted` (invio chiesto
/// al modulo), `entered` (solo i tasti, fuori da un modulo o quando la pagina
/// li ferma), `invalid`, `blocked` (pulsante disattivato), `nobutton`, o
/// `selfsent` se il sito ha inviato il modulo da solo mentre si scriveva,
/// `keysent` se lo ha inviato dal suo gestore del tasto Invio.
/// `dialog` se mentre si scriveva il sito ha aperto un avviso o una conferma,
/// o si è fermato a lungo: allora l'Invio non parte (dodicesimo giro).
///
/// Con [later] (Chrome DevTools) qui girano solo i controlli che non fanno
/// girare codice del sito; la scrittura intera parte 600 ms dopo, fuori dalla
/// finestra in cui il motore chiude da solo i dialoghi, e la risposta è
/// `queued`. L'esito si legge dopo dal segno [kWriteMarkPrefix] nell'albero, dalla
/// casella `__brainiac_write_<key>` della finestra del campo. Dove i
/// controlli non girano (senza script) i timer non partono: niente
/// scrittura, e la risposta è `noscript`.
const _setValueJs =
    '(el, text, allowChoice, submit, later, key) => { '
    // L'invio dentro lo script, sull'elemento stesso: un tasto Invio andava a
    // chi aveva il fuoco, anche una pubblicità (ottava revisione). E come un
    // Invio vero (nono giro): i tasti sul campo, e se nessuno li ferma il
    // clic sul pulsante predefinito del modulo, coi gestori e la validazione
    // del sito; un pulsante disattivato non invia; senza pulsante invia solo
    // un modulo con un campo di testo; in un'area di testo Invio non invia.
    'const isSubmit = (e) => (e instanceof HTMLButtonElement && '
    'e.type === "submit") || (e instanceof HTMLInputElement && '
    '(e.type === "submit" || e.type === "image")); '
    // La validità letta dagli stati dei campi: checkValidity fa partire gli
    // eventi `invalid` del sito (dodicesimo giro). Da `:invalid` sul modulo,
    // che vede anche un custom element associato al modulo, con la validità
    // negli ElementInternals e non in `validity` (ventunesimo giro, minore
    // 3): Chrome rifiutava l'invio, e lo strumento diceva «invio chiesto».
    'const valid = (form) => !Element.prototype.matches.call(form, '
    '":invalid"); '
    // Il documento [doc] permette di inviare moduli? Senza allow-forms (la
    // sandbox del riquadro, anche ereditata da uno più fuori, o la CSP
    // sandbox) Chrome ferma l'Invio dopo il clic e prima del submit, e la
    // pagina non lo riceve (DEV B+ su d3ee5174, R22F-DIALOG-SANDBOX: lo
    // strumento mandava il suo submit, i gestori del sito giravano, e un
    // dialogo si chiudeva con «ok»). Dalla pagina non si legge: lo si
    // chiede a Chrome con un modulo di prova method=dialog, in un <dialog>
    // aperto con l'attributo (show() sposterebbe il fuoco), in uno shadow
    // root chiuso (submit e chiusura non escono fino alla pagina), dentro un
    // elemento che sta in fondo a <html> solo per la chiamata. Chrome chiude
    // il dialogo solo se lascia partire il modulo. Lo dice lo stato del
    // dialogo, non un listener: in un documento senza script un listener
    // non gira, e la prova diceva «no» dove i moduli partono (DEV B+ su
    // 974c731c, FX-PROBE-NOSCRIPT). Sul submit di prova lo strumento non
    // chiama niente: un involucro di preventDefault della pagina contava la
    // chiamata. Per un istante la pagina può vedere l'elemento, e senza
    // allow-forms Chrome scrive in console che ha bloccato un invio.
    // Gli elementi di prova vengono dal metodo del prototipo: un
    // createElement che la pagina mette sul suo documento dava per «dialog»
    // un elemento che si toglie da sé l'attributo open, e la prova diceva sì
    // dove i moduli non partono. Se non sono veri, i moduli non partono (DEV
    // B+ su 2ecfa505, PROBE-LIE-BY-PAGE). Una pagina che cambia i prototipi
    // stessi può ancora mentire: limite noto (§13).
    'const formsAllowed = (doc) => { '
    'const make = (t) => Document.prototype.createElement.call(doc, t); '
    'const host = make("span"), box = make("dialog"), probe = make("form"); '
    'if (!(host instanceof HTMLSpanElement) || '
    '!(box instanceof HTMLDialogElement) || '
    '!(probe instanceof HTMLFormElement)) return false; '
    'const root = Element.prototype.attachShadow.call(host, '
    '{ mode: "closed" }); '
    'Element.prototype.setAttribute.call(box, "open", ""); '
    'Element.prototype.setAttribute.call(probe, "method", "dialog"); '
    'Node.prototype.appendChild.call(box, probe); '
    'Node.prototype.appendChild.call(root, box); '
    'Node.prototype.appendChild.call(doc.documentElement, host); '
    'try { HTMLFormElement.prototype.requestSubmit.call(probe); } '
    'finally { Element.prototype.remove.call(host); } '
    'return !Element.prototype.hasAttribute.call(box, "open"); }; '
    // Il pulsante predefinito è il primo controllo d'invio del modulo
    // nell'ordine della pagina, anche un `<input type=image>`, che
    // form.elements non elenca (decimo giro); la ricerca parte dalla radice
    // del modulo, anche uno shadow root (undicesimo giro). Si guarda dopo aver
    // scritto il valore nuovo (tredicesimo giro). È quello che Chrome dice
    // `:default`, anche spento: il `<button>` di un `<select>`
    // personalizzabile ha type submit e il modulo come proprietario, ma
    // Chrome non lo usa, e lo strumento lo cliccava al posto di «Paga»
    // (ventiduesimo giro, importante 1).
    'const plan = (form) => { '
    'const button = Array.from(form.getRootNode().querySelectorAll('
    '"button, input")).find((e) => e.form === form && isSubmit(e) && '
    'Element.prototype.matches.call(e, ":default")); '
    'if (button) { if (button.matches(":disabled")) return ["blocked"]; '
    'if (!form.noValidate && !button.formNoValidate && '
    '!valid(form)) return ["invalid"]; return ["button", button]; } '
    'const fields = Array.from(form.elements).filter((e) => '
    // Come Chrome: bloccano l'invio implicito solo i campi di testo (un campo
    // data no: DEV B+ su 5f0a9218, ENTER-DATE-FIELD).
    'e instanceof HTMLInputElement && '
    r'/^(text|search|url|tel|email|password|number)$/.test(e.type)); '
    'if (fields.length > 1) return ["nobutton"]; '
    'if (!form.noValidate && !valid(form)) return ["invalid"]; '
    'return ["form"]; }; '
    // L'invio del modulo senza un secondo evento submit (ha già avuto quello
    // dello strumento), e senza un'altra validazione (`submit()` non ne fa):
    // come lo farebbe il pulsante, col suo nome e valore e i suoi
    // formaction, formmethod, formenctype e formtarget, messi sul modulo per
    // quell'invio e poi rimessi. Per un istante la pagina può vedere il
    // campo nascosto e quegli attributi sul modulo. formnovalidate conta
    // solo per la validazione, che lo strumento salta già prima (DEV B+,
    // r21). Le chiamate passano dai prototipi: un campo «submit» o
    // «appendChild» copre i metodi del modulo.
    'const nativeSubmit = (form, button) => { const added = [], saved = []; '
    'const get = (x, a) => Element.prototype.getAttribute.call(x, a); '
    'const set = (x, a, v) => Element.prototype.setAttribute.call(x, a, v); '
    // Il campo nascosto sta subito dopo il pulsante, nell'ordine della
    // pagina, dove un Invio vero mette nome e valore del pulsante: in fondo
    // al modulo un campo con lo stesso nome dopo il pulsante gli passava
    // davanti, e un server che legge un valore solo leggeva l'altro (DEV B+
    // su 4f772064, SUBMITTER-VALUE-APPENDED-LAST). Un pulsante fuori dal
    // modulo (form=f) dà il suo attributo form anche al campo. Il parser può
    // legare un pulsante a un modulo che non lo contiene (un <form> fra
    // <table> e <tr>, un modulo per riga, un </div> che chiude prima), e un
    // campo messo da uno script prende il modulo solo dai suoi antenati: il
    // campo accanto al pulsante restava senza modulo, e il valore spariva dal
    // POST (DEV B+ su a55e1350, SUBMITTER-HIDDEN-OUTSIDE-PARSER-FORM). Allora
    // il campo prende l'id del modulo; senza id, o con un id che porta a un
    // altro elemento, va dentro il modulo, come prima.
    'let at = button && button.parentNode ? button : null; '
    'const add = (n, v) => { '
    'const h = form.ownerDocument.createElement("input"); h.type = "hidden"; '
    'h.name = n; h.value = v; '
    'if (at) { if (get(button, "form") !== null) '
    'set(h, "form", get(button, "form")); '
    'Node.prototype.insertBefore.call(at.parentNode, h, at.nextSibling); '
    'if (h.form !== form && get(form, "id")) set(h, "form", get(form, "id")); '
    'if (h.form !== form) { Element.prototype.removeAttribute.call(h, "form"); '
    'Node.prototype.appendChild.call(form, h); } at = h; } '
    'else Node.prototype.appendChild.call(form, h); '
    'added.push(h); }; '
    // Un pulsante immagine manda le coordinate anche senza nome: x=0&y=0
    // (DEV B+, r18, ENTER-IMAGE-UNNAMED-XY).
    'if (button instanceof HTMLInputElement && button.type === "image") { '
    'const p = button.name ? button.name + "." : ""; '
    'add(p + "x", "0"); add(p + "y", "0"); } '
    'else if (button && button.name) add(button.name, button.value); '
    'if (button) for (const [a, b] of [["formaction", "action"], '
    '["formmethod", "method"], ["formenctype", "enctype"], '
    '["formtarget", "target"]]) { if (get(button, a) !== null) { '
    'saved.push([b, get(form, b)]); set(form, b, get(button, a)); } } '
    // Con method=dialog l'invio vero chiude il dialogo antenato del modulo
    // col valore del pulsante: «0,0» per un pulsante immagine, senza
    // attributo value nessuno (resta il returnValue di prima), "" senza
    // pulsante (DEV B+ su d3ee5174, R22F-DIALOG-NOBUTTON-RV: lo strumento
    // lasciava il valore di prima, e un dialogo riusato leggeva il suo
    // vecchio «Annulla»). `submit()`, che non ha pulsante, lo chiudeva con
    // returnValue vuoto (misurato su Chrome 158), e il sito leggeva un
    // «Annulla» (ventiduesimo giro, importante 3). Lo strumento fa il passo
    // del browser: chiude il dialogo col valore; senza dialogo, come il
    // browser, niente. Il dialogo si cerca solo nell'albero del modulo, come
    // Chrome 158: un dialogo della pagina attorno a un componente, col
    // modulo nel suo shadow root, resta aperto (DEV B+ su d3ee5174,
    // R22F-DIALOG-SHADOW: lo strumento lo chiudeva con «ok», e la pagina
    // pagava due volte).
    'const dialog = (get(form, "method") || "").toLowerCase() === "dialog"; '
    'const close = () => { let d = form.parentNode; '
    'while (d && !(d instanceof HTMLDialogElement)) d = d.parentNode; '
    'if (!d) return; const image = button instanceof HTMLInputElement && '
    'button.type === "image"; '
    'HTMLDialogElement.prototype.close.call(d, !button ? "" : image '
    '? "0,0" : get(button, "value") === null ? undefined : button.value); }; '
    'try { if (dialog) close(); '
    'else HTMLFormElement.prototype.submit.call(form); } finally { '
    'added.forEach((h) => h.remove()); for (const [b, v] of saved) { '
    'if (v === null) Element.prototype.removeAttribute.call(form, b); '
    'else set(form, b, v); } } }; '
    // L'invio implicito come in un Invio vero, con la strada (a) (DEV B+,
    // r21): lo strumento manda il suo clic al pulsante predefinito e il suo
    // submit al modulo, lascia finire i microtask della pagina e legge
    // l'annullo dal segno nativo dell'evento. Il segno vede ogni modo di
    // annullare: un return false che il motore applica da sé, un gestore
    // messo tardi su window, document o body, un preventDefault preso al
    // caricamento, reso non scrivibile o di un altro realm. Nessun metodo
    // della pagina cambia, e niente parte prima della lettura: se la pagina
    // annulla, ha preso l'invio da sé («sitesubmit»); se no, lo strumento
    // invia il modulo nativo. Prima la presa trattenuta in fondo al
    // percorso perdeva questi annulli, e il modulo partiva due volte
    // (ventesimo e ventunesimo giro).
    // Il clic non è un MouseEvent, che farebbe inviare il modulo al browser:
    // è un UIEvent coi campi del clic di un Invio vero, misurati su Chrome
    // 158 (button 0, which 1, detail 0, coordinate 0, nessun tasto,
    // pointerType vuoto). React Aria, per esempio, vuole button 0. Il submit
    // è un SubmitEvent col pulsante come submitter, non composed: quello
    // vero dice composed, ma si ferma lo stesso alla radice di uno shadow
    // root.
    'const implicit = async (form, late = () => false) => { '
    'const [what, button] = plan(form); '
    'if (what !== "button" && what !== "form") return what; '
    'const fire = (t, ev) => EventTarget.prototype.dispatchEvent.call(t, ev); '
    'let click = null; '
    'if (what === "button") { click = new UIEvent("click", { bubbles: true, '
    'cancelable: true, composed: true, view: w, detail: 0 }); '
    'const v = (value) => ({ value, enumerable: true }); '
    'Object.defineProperties(click, { button: v(0), buttons: v(0), '
    'which: v(1), clientX: v(0), clientY: v(0), screenX: v(0), '
    'screenY: v(0), pageX: v(0), pageY: v(0), offsetX: v(0), offsetY: v(0), '
    'x: v(0), y: v(0), movementX: v(0), movementY: v(0), ctrlKey: v(false), '
    'shiftKey: v(false), altKey: v(false), metaKey: v(false), '
    'relatedTarget: v(null), pointerType: v(""), pointerId: v(-1), '
    'getModifierState: { value: () => false } }); '
    'fire(button, click); await drain(); '
    'if (click.defaultPrevented) return "sitesubmit"; '
    'if (late()) return "keyhandled"; '
    // Come l'azione del pulsante nel browser, che parte dopo il clic: un
    // pulsante staccato, spento, di un altro modulo o non più d'invio (il
    // gestore del clic lo ha fatto type=button e ha pagato con un fetch)
    // non invia. Il sito ha gestito il clic da sé: esito non noto
    // (ventiduesimo giro, importante 1; prima lo diceva l'errore di
    // requestSubmit).
    'if (!button.isConnected || button.form !== form || '
    'button.matches(":disabled") || !isSubmit(button)) return "keyhandled"; } '
    // Come Chrome, dopo il clic e prima della validità: dove i moduli non si
    // possono inviare la pagina non riceve il submit. I tasti e il clic
    // sono arrivati al sito, come da un Invio vero: il modulo non parte da
    // sé, ma il sito può aver gestito il tasto lui («nopath-»).
    'if (!formsAllowed(form.ownerDocument)) return "nopath-sandbox"; '
    // Il modulo era valido prima del clic (plan): se ora non lo è, l'ha
    // cambiato il gestore del clic del sito, che può aver già inviato (un
    // fetch e poi il campo svuotato). L'esito non è noto, non «Non inviato»
    // (diciottesimo giro, minore 4). Come il browser, lo strumento mostra il
    // messaggio e fa partire gli eventi `invalid`; con novalidate sul modulo
    // o formnovalidate sul pulsante il browser non guarda la validità, e lo
    // strumento nemmeno (DEV B+, r21).
    'if (click && !form.noValidate && !button.formNoValidate && '
    '!valid(form)) { HTMLFormElement.prototype.reportValidity.call(form); '
    'return "keyhandled"; } '
    'const sub = new SubmitEvent("submit", { bubbles: true, '
    'cancelable: true, submitter: click ? button : null }); '
    'fire(form, sub); await drain(); '
    // Un annullo del clic arrivato dopo il suo svuotamento vale anche lui:
    // la pagina ha preso l'invio da sé.
    'const cancelled = () => sub.defaultPrevented || (click !== null && '
    'click.defaultPrevented); '
    'if (cancelled()) return "sitesubmit"; '
    'if (late()) return "keyhandled"; '
    // Un modulo che il gestore del submit ha tolto dalla pagina (col suo
    // dialogo o un contenitore, anche in un microtask) non parte: Chrome non
    // invia un modulo staccato, e non ne chiude il dialogo. Il sito ha
    // cambiato la pagina da sé: esito non noto (DEV B+ su d3ee5174,
    // R22F-DIALOG-DETACHED: lo strumento chiudeva il dialogo staccato con
    // «ok», e la pagina pagava due volte; un POST staccato non partiva, ma
    // lo strumento diceva «invio chiesto»).
    'if (!form.isConnected) return "keyhandled"; '
    // Senza pulsante Chrome cerca di nuovo, dopo il submit, il primo
    // pulsante d'invio acceso del modulo: se il gestore del sito ne ha
    // aggiunto uno, l'invio parte con lui, col suo nome e valore, il suo
    // formaction e il valore del dialogo. Lo strumento chiudeva il dialogo
    // con "" e mandava il POST all'action del modulo (DEV B+ su 974c731c,
    // FX-BUTTONLESS-RESEARCH). Il `<button>` di un `<select>` non conta,
    // come per il pulsante predefinito.
    'const submitter = click ? button : Array.from(form.getRootNode()'
    '.querySelectorAll("button, input")).find((e) => e.form === form && '
    'isSubmit(e) && !Element.prototype.closest.call(e, "select") && '
    '!Element.prototype.matches.call(e, ":disabled")) || null; '
    'try { nativeSubmit(form, submitter); } '
    'catch (e) { return "keyhandled"; } '
    // Un annullo del sito che arriva dopo lo svuotamento: il POST nativo è
    // già partito, e il fetch del sito parte dopo. Un altro svuotamento, e
    // lo si dice: «due volte» (DEV B+, r18, ENTER-SUBMIT-CHAIN-TWICE-
    // UNREPORTED).
    'await drain(); if (cancelled() || late()) return "twice"; '
    'return "submitted"; }; '
    // Come un Invio vero (quattordicesimo giro): fra keydown, keypress e
    // invio la pagina aggiorna se stessa (React, Vue e Angular lo fanno nei
    // microtask). Solo nei microtask, come in un tasto vero: un turno intero
    // lasciava girare il timer che riaccendeva «Invia» spento nel keydown, e
    // si pagava due volte (DEV B+ su 68d3cbd9, E1). Un turno intero, coi
    // timer, c'è solo dopo la scrittura, come quando una persona finisce di
    // scrivere e poi preme Invio. Se dopo il keydown il modulo non si può più
    // inviare (pulsante spento, campo svuotato), il sito ha gestito il tasto
    // da sé: un clic in più sarebbe un secondo invio, e l'esito non si sa.
    // Come Blink, dopo ogni tasto il campo si riguarda: staccato, spento,
    // sostituito o senza più il fuoco, un Invio vero non invia (E2). Un
    // dialogo del sito o un blocco lungo durante i tasti non lo fermano più:
    // decide il sito dopo la risposta della persona (ENTER-STALL-KEYS).
    // Dopo ogni evento, [kEnterDrainSteps] passi di microtask.
    'const drain = async () => { for (let i = 0; i < $kEnterDrainSteps; '
    'i++) await null; }; '
    'const pause = () => new Promise((r) => setTimeout(r, 0)); '
    // Gli script della pagina girano? In un documento senza script (la
    // sandbox senza allow-scripts) Chrome non chiama nessun listener e non
    // fa partire nessun timer, nemmeno dello strumento. Lo dice un evento
    // su un elemento fuori dalla pagina (DEV B+ su 974c731c,
    // FX-NOSCRIPT-HANG).
    'const scriptsRun = () => { let ran = false; '
    'const t = el.ownerDocument.createElement("span"); '
    'EventTarget.prototype.addEventListener.call(t, "brainiac-check", () => '
    '{ ran = true; }); EventTarget.prototype.dispatchEvent.call(t, '
    'new Event("brainiac-check")); return ran; }; '
    'const enter = async () => { '
    // Gli eventi si tengono: un annullo fatto dalla pagina dopo un await, a
    // tasto già consegnato, si legge dopo i microtask (sedicesimo giro).
    // Composed come i tasti veri: uno shadow root non li ferma, e un
    // componente che ascolta dall'host li sente (DEV B+, r16,
    // ENTER-NOT-COMPOSED).
    // Il keypress di un Invio vero ha charCode 13: un gestore che lo guarda
    // non vedeva quello dello strumento (DEV B+, r16, ENTER-CHARCODE).
    'const key = (t) => { const ev = new KeyboardEvent(t, { key: "Enter", '
    'code: "Enter", keyCode: 13, which: 13, '
    'charCode: t === "keypress" ? 13 : 0, bubbles: true, cancelable: true, '
    'composed: true }); el.dispatchEvent(ev); return ev; }; '
    // L'invio implicito parte solo da un campo che lo può fare: da una
    // select un Invio vero non invia il modulo (DEV B+, r16,
    // ENTER-NON-TRIGGER-FIELD). Da un cursore, una data o un'ora invia solo
    // col pulsante predefinito (DEV B+, r18, ENTER-RANGE-DEFAULT-BUTTON e
    // ENTER-DATE-TIME-NOT-TRIGGER).
    'const form = el.form && !(el instanceof HTMLTextAreaElement) && '
    '!(el instanceof HTMLSelectElement) ? el.form : null; '
    'const buttonOnly = el instanceof HTMLInputElement && '
    r'/^(range|date|time|datetime-local|month|week)$/.test(el.type); '
    'const planFor = (f) => { const p = plan(f); '
    'return buttonOnly && p[0] === "form" ? ["field"] : p; }; '
    // Un modulo senza via d'invio (più campi e nessun pulsante, pulsante
    // spento, campi non validi) riceve i tasti lo stesso, come da un Invio
    // vero: molti siti inviano dal loro gestore dei tasti (DEV B+ su
    // 5f0a9218, ENTER-KEYHANDLER-SITES). Lo strumento allora non dice né
    // «inviato» né «non inviato» («nopath-», la seconda strada di DW-3).
    'const ready = form !== null && '
    '["button", "form"].includes(planFor(form)[0]); '
    'const deep = () => { let a = el.ownerDocument.activeElement; '
    'while (a && a.shadowRoot && a.shadowRoot.activeElement) '
    'a = a.shadowRoot.activeElement; return a; }; '
    'const focused = deep() === el; '
    'const still = () => el.isConnected && !el.disabled && '
    '(!focused || deep() === el) && (form === null || el.form === form); '
    // Durante i tasti nessun dialogo si guarda più (ENTER-STALL-KEYS), e il
    // confirm che la pagina si mette da sé nel keydown resta il suo (DEV B+,
    // r17, ENTER-DEAD-WATCH).
    'let pressed = false, moved = false, kp = null; keys = true; '
    'const kd = key("keydown"); await drain(); '
    'if (!kd.defaultPrevented) { if (!still()) moved = true; '
    'else if (!selfSent) { kp = key("keypress"); '
    'await drain(); if (!kp.defaultPrevented) { '
    'if (!still()) moved = true; else { pressed = true; '
    // In un contenteditable l'Invio vero manda beforeinput (un a capo): un
    // editor che invia lì non riceveva niente, e lo strumento diceva «con
    // Invio sul campo» (DEV B+ su 68d3cbd9, E6).
    'if (el.isContentEditable && !field) { '
    'if (el.dispatchEvent(new InputEvent("beforeinput", { inputType: '
    '"insertParagraph", bubbles: true, cancelable: true, composed: true }))) '
    'document.execCommand("insertParagraph", false); await drain(); } '
    '} } } } '
    // Un dialogo del sito durante i tasti, o un gestore lento: l'Invio va
    // avanti come uno vero. Il dialogo resta alla persona (i motori non lo
    // chiudono più al suo posto, nono-tredicesimo giro), e dopo la sua
    // risposta decide il sito; prima il modulo non partiva mai, e lo
    // strumento diceva «può essere partito» (DEV B+, r16, ENTER-STALL-KEYS).
    // Un annullo del keydown o del keypress arrivato dopo il loro svuotamento
    // si rilegge prima di ogni invio: oltre il tetto di un evento ma prima
    // dell'invio, prima lo si ignorava (DEV B+, r17,
    // ENTER-LATE-KEYDOWN-CANCEL).
    'const late = () => kd.defaultPrevented || (kp !== null && '
    'kp.defaultPrevented); '
    'let status = "entered"; '
    'if (selfSent) status = atKeys ? "keysent" : "selfsent"; '
    'else if (moved && form) status = "keyhandled"; '
    'else if (pressed && form && late()) status = "keyhandled"; '
    'else if (pressed && form) { const [now] = planFor(form); '
    'status = now === "button" || now === "form" ? await implicit(form, '
    'late) : ready ? "keyhandled" : "nopath-" + now; } '
    'key("keyup"); return status; }; '
    'const w = el.ownerDocument.defaultView; '
    // Un dialogo del sito mentre si scrive: lo si lascia passare (resta alla
    // persona) ma lo si nota, e anche un blocco lungo, cioè un dialogo tenuto
    // da parte; allora l'Invio non parte (dodicesimo giro).
    'const watch = () => { const saved = [w.alert, w.confirm, w.prompt]; '
    'let asked = false, busy = 0; '
    'const wrap = (f) => function () { asked = true; '
    'return f.apply(this, arguments); }; '
    'const mine = saved.map(wrap); '
    'try { w.alert = mine[0]; w.confirm = mine[1]; w.prompt = mine[2]; } '
    'catch (e) {} '
    // Si rimette l'originale solo dove c'è ancora il nostro involucro: un
    // confirm che la pagina si è messa da sé resta il suo (ENTER-DEAD-WATCH).
    'const stop = () => { try { if (w.alert === mine[0]) w.alert = saved[0]; '
    'if (w.confirm === mine[1]) w.confirm = saved[1]; '
    'if (w.prompt === mine[2]) w.prompt = saved[2]; } catch (e) {} '
    'return asked || busy > 400; }; '
    // Il blocco lungo conta solo il tempo sincrono dei nostri eventi, che un
    // dialogo ferma; non il lavoro che la pagina fa dopo, nei microtask o nei
    // timer: 600 ms di render erano «un dialogo» e l'invio non partiva mai
    // (DEV B+ su 68d3cbd9, ENTER-SLOW-PAGE ed E4).
    'stop.timed = (f) => { const t0 = performance.now(); '
    'try { return f(); } finally { busy += performance.now() - t0; } }; '
    'return stop; }; '
    // Se il sito invia da solo il modulo mentre si scrive (un `change` che
    // chiama form.submit()) o lascia la pagina, l'Invio non parte: sarebbe un
    // secondo invio (undicesimo giro).
    // Se lo fa al tasto Invio (un requestSubmit nel suo keydown), lo si
    // dice: non è il campo (DEV B+, r18, ENTER-KEYDOWN-REQUESTSUBMIT-
    // SUBMITTER).
    'let selfSent = false, keys = false, atKeys = false; '
    'if (submit) { const mark = () => { selfSent = true; atKeys = keys; }; '
    'w.addEventListener("beforeunload", mark, { once: true }); '
    'if (w.navigation) w.navigation.addEventListener("navigate", (e) => { '
    'if (e.formData || !e.destination.sameDocument) mark(); }); '
    'if (el.form) el.form.addEventListener("submit", mark, '
    '{ capture: true, once: true }); } '
    // Prima i controlli che non fanno girare codice del sito.
    'const range = el instanceof HTMLInputElement && el.type === "range"; '
    'const select = el instanceof HTMLSelectElement; '
    'const area = el instanceof HTMLTextAreaElement; '
    'const field = area || (el instanceof HTMLInputElement && !range && '
    r'!/^(checkbox|radio|file|submit|button|reset|image|hidden)$/.test('
    'el.type)); '
    'if ((select || range) && !allowChoice) return "choice"; '
    'let option = null; '
    'if (select) { '
    // Solo dal nome visibile, e uno solo: due opzioni col valore uguale
    // facevano scegliere quella sbagliata (ottava revisione).
    'const want = text.trim().toLowerCase(); '
    'const found = Array.from(el.options).filter((o) => (o.label || o.text '
    '|| "").trim().toLowerCase() === want); '
    'if (found.length === 0) return "nooption"; '
    'if (found.length > 1) return "ambiguous"; option = found[0]; } '
    'if (!select && !range && !field && !el.isContentEditable) return "no"; '
    // Poi la scrittura, che fa girare il codice del sito.
    'const write = async () => { const stop = watch(); '
    'stop.timed(() => { '
    'if (select) { option.selected = true; } '
    'else if (range) { Object.getOwnPropertyDescriptor('
    'HTMLInputElement.prototype, "value").set.call(el, text); } '
    'else if (field) { el.focus(); '
    'Object.getOwnPropertyDescriptor(area ? HTMLTextAreaElement.prototype '
    ': HTMLInputElement.prototype, "value").set.call(el, text); } '
    'else { el.focus(); document.execCommand("selectAll", false); '
    'document.execCommand("insertText", false, text); } '
    'if (!el.isContentEditable || select || range || field) { '
    // L'input dell'utente è composed, il change no: come nel browser.
    'el.dispatchEvent(new Event("input", { bubbles: true, composed: true })); '
    'el.dispatchEvent(new Event("change", { bubbles: true })); } }); '
    // La pagina risponde al testo come dopo un tasto: un «Invia» che si
    // accende al render successivo, o in un timer, è acceso prima
    // dell'Invio, come quando una persona finisce di scrivere e poi preme.
    // Senza script nessun codice della pagina gira, e la pausa non finiva:
    // la chiamata aspettava 60 s e non mandava niente, dove un Invio vero
    // manda il POST (DEV B+ su 974c731c, FX-NOSCRIPT-HANG).
    'if (submit && scriptsRun()) await pause(); '
    'if (stop()) return "dialog"; '
    // Il sito che invia da sé nel change, anche formattando il testo: prima
    // il suo invio, poi il testo cambiato (sedicesimo giro: «Testo
    // cambiato» faceva dimenticare un invio già partito).
    'if (submit && selfSent) return "selfsent"; '
    // Senza spazi né maiuscole: un campo IBAN raggruppa e mette in
    // maiuscolo (ottava revisione).
    'if (field) { const norm = (v) => v.replace(/\\s+/g, "").toLowerCase(); '
    'if (norm(el.value) !== norm(text)) return "changed"; } '
    'if (!submit) return "ok"; if (selfSent) return "selfsent"; '
    'return enter(); }; '
    'if (!later) return write(); '
    // Senza script nessun timer parte, e la scrittura rimandata qui sotto non
    // partiva mai: la risposta diceva che il modulo poteva ancora partire
    // (DEV B+ su 2ecfa505, DT-NOSCRIPT-WRITE-NEVER-STARTS). Scritta subito,
    // dentro questo script, cadeva nella finestra in cui il motore chiude da
    // solo ogni dialogo della scheda, e anche con un'origine opaca la pagina
    // attorno la vede: il blur della finestra quando il fuoco entra nel
    // riquadro, il load del riquadro dopo il POST, il beforeunload di un
    // modulo con target=_top. La sua conferma diventava un «no», e il
    // «Lasciare la pagina?» fermava l'invio approvato, mentre la risposta
    // diceva «invio chiesto» (DEV B+ su 4f772064, DT-NOSCRIPT-IMMEDIATE-
    // DIALOG-DISMISSED). Lì lo strumento non scrive, con ogni origine
    // («noscript»), e lo stesso dove la pagina nasconde i suoi script al
    // controllo (DT-SCRIPTSRUN-LIE-STEERS-PATH).
    'if (!scriptsRun()) return "noscript"; '
    // Chrome DevTools: il motore chiude da solo ogni dialogo mentre lo script
    // gira e per un attimo dopo, e un avviso o una conferma del sito, sul
    // change, dopo un await o nell'invio, sparivano senza la persona (decimo
    // e dodicesimo giro). Fuori da quella finestra restano aperti a lei. Il
    // pulsante si guarda dopo aver scritto, come su Playwright: un «Invia»
    // disattivato finché il campo è vuoto si accende col testo (tredicesimo
    // giro).
    // Com'è finita si legge da un segno nell'albero della pagina, non da una
    // variabile: leggerla chiedeva uno script, che un dialogo del sito
    // chiudeva o teneva fermo un minuto (DEV B+ su c3533134, DW-1 e DW-2). Il
    // segno precedente si toglie; questo sparisce dopo 10 s. Lo stesso segno
    // va nella console: un invio che porta su un'altra pagina si porta via
    // l'albero, non i messaggi, che il motore conserva per le ultime pagine.
    'const doc = el.ownerDocument; '
    'try { doc.querySelectorAll("[data-brainiac-write]").forEach((n) => '
    'n.remove()); } catch (e) {} '
    'const mark = (out) => { '
    'try { console.debug("__brainiac_write_" + key + "=" + out); } '
    'catch (e) {} '
    'try { const d = doc.createElement("div"); '
    'd.setAttribute("data-brainiac-write", ""); '
    'd.setAttribute("role", "note"); '
    'd.setAttribute("aria-label", "__brainiac_write_" + key + "=" + out); '
    'd.style.cssText = "position:fixed;left:-10000px;top:0;width:1px;'
    'height:1px;overflow:hidden"; '
    '(doc.body || doc.documentElement).appendChild(d); '
    'setTimeout(() => { try { d.remove(); } catch (e) {} }, 10000); } '
    'catch (e) {} }; '
    // Se la pagina se ne va prima che la scrittura parta, lo dice il segno
    // nella console, che resta anche sulla pagina dopo: dal testo della
    // risposta non si capiva, perché un cambio di `#` diceva anche lui «Page
    // navigated to» (quindicesimo giro).
    'let started = false; '
    'w.addEventListener("pagehide", () => { if (!started) '
    'mark("notwritten"); }, { once: true }); '
    'setTimeout(() => { started = true; '
    'write().then(mark, () => mark("error")); }, 600); '
    'return "queued"; }';

/// Playwright: dopo quanti millisecondi di scrittura il motore guarda se la
/// pagina è occupata. Un gestore del sito lento ma legittimo (un XHR
/// sincrono) la tiene occupata, e la scrittura finisce quando la lascia;
/// una pagina libera con la scrittura ferma (un timer che lì non parte) dà
/// `stalled`. Il tetto resta sotto i 60 s del client MCP, che chiudono la
/// sessione.
const kPlaywrightWriteStallMs = 20000;

/// Playwright: dopo il tetto, se la pagina risponde subito a uno script
/// banale, quanti millisecondi ha ancora la scrittura per finire prima di
/// `stalled`.
const kPlaywrightStallGraceMs = 2000;

/// Playwright: il testo nel campo [ref] in un colpo, dentro la pagina. `fill`
/// metteva il fuoco e poi mandava il testo a parte, e una pubblicità che si
/// riprende il fuoco lo riceveva (settima revisione). Con [submit] lo script
/// invia anche il modulo, sull'elemento stesso (ottava revisione).
ScriptCall playwrightSetValueRequest(
  String ref,
  String text, {
  required bool allowChoice,
  required bool submit,
}) => _playwrightScript(
  // Il tetto col timer del motore, fuori dalla pagina: una pagina della
  // stessa origine che finge gli script di un riquadro senza script teneva
  // ferma la pausa dopo la scrittura (un timer del riquadro, che lì non
  // parte), e la chiamata arrivava ai 60 s del client, che chiudeva la
  // sessione (DEV B+ su a55e1350, SAME-ORIGIN-PARENT-FAKES-SCRIPTS). Dopo il
  // tetto uno script banale nello stesso riquadro dice se la pagina è solo
  // occupata da un suo gestore lento: risponde quando è libera, e intanto la
  // scrittura finisce col suo esito vero. Il tetto tagliava anche quelli, e
  // la risposta diceva «Esito non noto» con il POST già partito (DEV B+ su
  // ad0ed336, PW-STALL-CAP-CUTS-SLOW-HANDLERS).
  'async (page) => { '
  'const loc = page.locator(${jsonEncode('aria-ref=$ref')}); '
  'const work = loc.evaluate((el, a) => ($_setValueJs)(el, a[0], a[1], a[2], '
  'false, ""), ${jsonEncode([text, allowChoice, submit])}, '
  '{ timeout: 5000 }); '
  'const timers = []; '
  'const after = (ms, v) => new Promise((r) => { '
  'timers.push(setTimeout(() => r(v), ms)); }); '
  'try { const first = await Promise.race([work, '
  'after($kPlaywrightWriteStallMs, "stalled")]); '
  'if (first !== "stalled") return first; '
  'const free = loc.evaluate(() => 0, undefined, { timeout: 5000 })'
  '.then(() => after($kPlaywrightStallGraceMs, "stalled"), '
  '() => "stalled"); return await Promise.race([work, free]); } '
  'finally { timers.forEach((t) => clearTimeout(t)); } }',
);

/// La stringa restituita da `browser_run_code_unsafe` (Playwright), col
/// numero [nonce]. Null se manca o non è una stringa.
String? playwrightResultString(String text, String nonce) {
  final v = playwrightScriptValue(text, nonce)?.value;
  return v is String ? v : null;
}
