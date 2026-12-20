import 'dart:math' as math;

import '../../../core/browser/browser_backend.dart';
import '../../../core/browser/browser_job.dart';
import '../../../core/browser/chrome_targets.dart';
import '../../../core/browser/compact_page.dart';
import '../../../core/browser/snapshot_nodes.dart';
import '../mcp/mcp_client.dart';
import 'browser_interaction.dart';

/// I lavori dello strumento `browser` che scorrono testi grandi quanto la
/// pagina: la lettura, l'elenco delle schede e, su Chrome DevTools, la
/// lettura dell'esito di una scrittura (spec 2026-11-23 lettura in isolate).
/// Girano fuori dall'isolate dell'interfaccia ([BrowserJobs]) e fanno gli
/// stessi passi di prima, nello stesso ordine; danno fatti, non testi con la
/// cornice, che restano a `browser_tool.dart`. Dart puro.

/// I nodi più di cui una lettura non si fa: una pagina di 32 MB fa da
/// 500.000 a 550.000 nodi e, misurato il 2026-11-23, porta il processo da
/// 400 a 500 MB oltre l'inizio, nello stesso heap dell'app (spec §11.2). La
/// lista di 60.000 voci con link, la pagina vera più grande che si legge, fa
/// da 150.000 (Playwright) a 180.000 nodi (Chrome DevTools, tre per voce).
const kBrowserJobMaxNodes = 250000;

/// Una risposta del motore come arriva a un lavoro: la riga JSON-RPC
/// intera, da decodificare nel lavoro, o già letta (i motori finti dei test).
sealed class BrowserReply {
  const BrowserReply();
}

final class RawBrowserReply extends BrowserReply {
  const RawBrowserReply(this.line);
  final String line;
}

final class DecodedBrowserReply extends BrowserReply {
  const DecodedBrowserReply({
    required this.text,
    required this.isError,
    this.data,
  });

  final String text;
  final bool isError;
  final Map<String, dynamic>? data;
}

/// Un albero di Chrome DevTools nella riga [line] con più nodi del tetto,
/// contati dalle chiavi `"id":` prima di decodificare: la decodifica di un
/// albero di nodi minuscoli costava più di 400 MB prima che il tetto potesse
/// scattare (DEV B+, 2026-11-23). Il testo della pagina sta dentro stringhe
/// JSON con le virgolette protette, e non può scrivere quella chiave. C'è un
/// po' di margine per le chiavi `"id"` che non sono nodi (la risposta
/// JSON-RPC, le schede): il tetto esatto lo tiene poi [devtoolsTreeNodes].
bool _treeOverCap(String line) {
  var count = 0;
  var at = line.indexOf('"id":');
  while (at >= 0) {
    if (++count > kBrowserJobMaxNodes + 64) return true;
    at = line.indexOf('"id":', at + 5);
  }
  return false;
}

/// Lancia [BrowserPageTooBig] se [reply] è una riga grezza di Chrome
/// DevTools con un albero oltre il tetto ([_treeOverCap]).
void _checkTree(BrowserReply reply) {
  if (reply is RawBrowserReply && _treeOverCap(reply.line)) {
    throw const BrowserPageTooBig();
  }
}

/// Testo, errore e contenuto strutturato di [reply]. Lancia se la riga non
/// è una risposta: nel lavoro vale come troppo pesante.
({String text, bool isError, Map<String, dynamic>? data}) openBrowserReply(
  BrowserReply reply,
) {
  switch (reply) {
    case RawBrowserReply(:final line):
      final r = mcpToolResultFromLine(line);
      return (text: r.text, isError: r.isError, data: r.structured);
    case DecodedBrowserReply(:final text, :final isError, :final data):
      return (text: text, isError: isError, data: data);
  }
}

// ── la lettura ──────────────────────────────────────────────────────────────

/// Che cosa legge [readJob]: la risposta di `browser_snapshot` o
/// `take_snapshot`, il motore, lo spazio delle righe ([room], la cornice
/// già tolta) e, su Chrome DevTools, se gli script possono controllare i
/// campi segreti.
final class ReadJobInput {
  const ReadJobInput({
    required this.reply,
    required this.backend,
    required this.room,
    required this.secretCheck,
    this.framesTimedOut = false,
  });

  final BrowserReply reply;
  final String backend;
  final int room;
  final bool secretCheck;

  /// Lo snapshot di Playwright è arrivato al suo tetto: un iframe senza
  /// figli è uno che non si è caricato in tempo.
  final bool framesTimedOut;
}

/// La riga in fondo alla lettura quando lo snapshot di Playwright è
/// arrivato al tetto e ha lasciato vuoto un iframe (DEV B+, 2026-11-23). Lo
/// strumento non scorre la pagina: la riga dice cosa manca e perché.
const kBrowserFramesNotLoaded =
    'Alcuni riquadri (iframe) non si sono caricati in '
    '$kPlaywrightSnapshotSeconds s e mancano dalla lettura: spesso sono '
    'fuori dalla vista, e il sito li carica solo quando la pagina scorre '
    'fino a loro.';

/// Le domande della lettura: i verdetti dei campi segreti, che chiedono il
/// motore. La risposta è un `({Map<String, bool>? verdicts, bool dialog})`.
sealed class ReadJobAsk {
  const ReadJobAsk();
}

/// Playwright: quali di [refs] sono password, per la pagina.
final class PlaywrightVerdictsAsk extends ReadJobAsk {
  const PlaywrightVerdictsAsk(this.refs);
  final List<String> refs;
}

/// Chrome DevTools con gli script: i campi segreti, un gruppo per riquadro
/// dello stesso sito (una chiamata non attraversa i documenti).
final class DevtoolsVerdictsAsk extends ReadJobAsk {
  const DevtoolsVerdictsAsk(this.groups);
  final List<List<String>> groups;
}

typedef ReadVerdicts = ({Map<String, bool>? verdicts, bool dialog});

sealed class ReadJobResult {
  const ReadJobResult();
}

/// Il motore ha risposto con un errore: [masked] è il suo testo coperto, o
/// vuoto se c'è un dialogo aperto (il cui testo non passa).
final class ReadEngineError extends ReadJobResult {
  const ReadEngineError({required this.dialog, required this.masked});
  final bool dialog;
  final String masked;
}

/// Un dialogo della pagina aperto: la lettura non si usa.
final class ReadDialogOpen extends ReadJobResult {
  const ReadDialogOpen();
}

/// La pagina letta: le righe per il modello, la mappa degli elementi e
/// l'indirizzo.
final class ReadPage extends ReadJobResult {
  const ReadPage({
    required this.body,
    required this.elements,
    required this.url,
  });

  final String body;
  final Map<String, BrowserElement> elements;
  final String url;
}

/// Una `read`: la pagina letta una volta sola, dall'albero JSON quando il
/// motore lo dà (Chrome DevTools), altrimenti dal testo. Gli stessi nodi danno
/// la mappa degli elementi e le righe per il modello.
Future<ReadJobResult> readJob(ReadJobInput input, BrowserJobAsk ask) async {
  final backend = input.backend;
  if (backend == kBrowserBackendChromeDevtools) _checkTree(input.reply);
  final r = openBrowserReply(input.reply);
  if (r.isError) {
    // L'errore può portare testo della pagina (un alert): è un dato.
    final dialog = pageDialogOpen(r.text, backend);
    return ReadEngineError(
      dialog: dialog,
      masked: dialog ? '' : maskSecretParams(r.text),
    );
  }
  final devtools = backend == kBrowserBackendChromeDevtools;
  // Un dialogo della pagina aperto durante la lettura: Playwright scrive il
  // suo messaggio così com'è e l'albero vuoto (terza revisione); Chrome
  // DevTools lo dice nel contenuto strutturato (quarta). Non si legge niente.
  final dialog = devtools
      ? (r.data ?? const {})['dialog'] != null
      : playwrightModalState(r.text);
  if (dialog) return const ReadDialogOpen();
  final Object? rawTree = devtools ? (r.data ?? const {})['snapshot'] : null;
  final tree = rawTree is Map ? rawTree.cast<String, dynamic>() : null;
  final parsed = tree != null
      ? devtoolsTreeNodes(tree, maxNodes: kBrowserJobMaxNodes)
      : parseSnapshotNodes(r.text, backend, maxNodes: kBrowserJobMaxNodes);
  final header = tree != null
      ? devtoolsTreeHeader(tree)
      : snapshotHeader(r.text, backend);
  // Le password non arrivano al modello (quarta revisione): Playwright le
  // scrive in chiaro, e quali campi lo siano lo sa solo la pagina. Senza
  // verdetto un campo si copre lo stesso (quinta revisione): un controllo
  // fallito dà verdetti vuoti, non nessun controllo. Chrome DevTools senza
  // script non può guardare il DOM: restano il nome e i pallini di Chrome
  // (settima revisione).
  final Map<String, bool>? verdicts;
  if (!devtools) {
    final refs = [
      for (final n in parsed)
        if (n.ref != null && kSecretFieldRoles.contains(n.role)) n.ref!,
    ];
    if (refs.isEmpty) {
      verdicts = const {};
    } else {
      final answer = await ask(PlaywrightVerdictsAsk(refs));
      final checked = answer is ReadVerdicts
          ? answer
          : (verdicts: null, dialog: false);
      // Un dialogo aperto durante il controllo: la sua risposta non vale, e
      // la lettura non si usa (ottava revisione).
      if (checked.dialog) return const ReadDialogOpen();
      verdicts = checked.verdicts ?? const {};
    }
  } else if (input.secretCheck) {
    // Solo la pagina e i suoi riquadri dello stesso host: uno script dentro
    // il riquadro di un altro sito poteva bloccare per un minuto la coda del
    // motore (dodicesimo giro).
    final pageHost = urlHost(header.url);
    final groups = <String?, List<String>>{};
    for (final n in parsed) {
      final frame = n.frame;
      final sameSite = frame == null || (frame.isNotEmpty && frame == pageHost);
      if (n.ref != null && sameSite && kSecretFieldRoles.contains(n.role)) {
        (groups[frame] ??= []).add(n.ref!);
      }
    }
    if (groups.isEmpty) {
      verdicts = const {};
    } else {
      final answer = await ask(DevtoolsVerdictsAsk([...groups.values]));
      verdicts = answer is ReadVerdicts ? answer.verdicts ?? const {} : {};
    }
  } else {
    verdicts = null;
  }
  final nodes = markPasswords(
    parsed,
    refs: {
      for (final e in (verdicts ?? const <String, bool>{}).entries)
        if (e.value) e.key,
    },
    cleared: verdicts == null
        ? null
        : {
            for (final e in verdicts.entries)
              if (!e.value) e.key,
          },
  );
  // Il tetto dello snapshot lascia vuoto un iframe che non risponde: la
  // riga lo dice, nello spazio della lettura.
  final framesLine = input.framesTimedOut && emptyFrameCount(parsed) > 0;
  final room = framesLine
      ? math.max(0, input.room - kBrowserFramesNotLoaded.length - 1)
      : input.room;
  final body = compactNodes(nodes, header, maxChars: room);
  return ReadPage(
    body: framesLine ? '$body\n$kBrowserFramesNotLoaded' : body,
    elements: elementsFromNodes(nodes, doubtful: devtools && tree == null),
    url: header.url,
  );
}

// ── le schede ───────────────────────────────────────────────────────────────

final class TabsJobInput {
  const TabsJobInput({
    required this.reply,
    required this.backend,
    required this.nonce,
    required this.maxChars,
  });

  final BrowserReply reply;
  final String backend;
  final String? nonce;
  final int maxChars;
}

sealed class TabsJobResult {
  const TabsJobResult();
}

final class TabsEngineError extends TabsJobResult {
  const TabsEngineError({required this.dialog, required this.masked});
  final bool dialog;
  final String masked;
}

final class TabsList extends TabsJobResult {
  const TabsList(this.text);
  final String text;
}

/// L'elenco delle schede per il modello ([compactTabs]).
Future<TabsJobResult> tabsJob(TabsJobInput input, BrowserJobAsk ask) async {
  final r = openBrowserReply(input.reply);
  if (r.isError) {
    final dialog = pageDialogOpen(r.text, input.backend);
    return TabsEngineError(
      dialog: dialog,
      masked: dialog ? '' : maskSecretParams(r.text),
    );
  }
  return TabsList(
    compactTabs(
      r.text,
      input.backend,
      data: r.data,
      nonce: input.nonce,
      maxChars: input.maxChars,
    ),
  );
}

/// Le schede del testo di `/json/list` ([chromeTabs]), nell'isolate del
/// lavoro: lo scrivono anche le pagine, con titoli fino a 4.096 caratteri e
/// indirizzi fino a 2 MB (spec 2026-11-23 scheda col titolo enorme).
Future<List<ChromeTab>> chromeTabsJob(String list, BrowserJobAsk ask) async =>
    chromeTabs(list);

// ── l'esito di una scrittura su Chrome DevTools ─────────────────────────────

/// Che cosa cercare in una risposta di `take_snapshot` o
/// `list_console_messages`: i segni della scrittura [markKey] e il valore
/// del campo [fieldRef].
final class FactsJobInput {
  const FactsJobInput(this.reply, {this.markKey, this.fieldRef});

  final BrowserReply reply;
  final String? markKey;
  final String? fieldRef;
}

/// I fatti di una risposta di Chrome DevTools: se è un errore, se c'è un
/// dialogo aperto secondo il motore, gli stati dei segni trovati, l'indirizzo
/// della pagina e il valore del campo cercato ([fieldFound] se il campo c'è).
final class BrowserFacts {
  const BrowserFacts({
    required this.isError,
    required this.dialog,
    required this.marks,
    required this.url,
    required this.fieldFound,
    required this.fieldValue,
  });

  final bool isError;
  final bool dialog;
  final Set<String> marks;
  final String? url;
  final bool fieldFound;
  final String fieldValue;
}

Future<BrowserFacts> devtoolsFactsJob(
  FactsJobInput input,
  BrowserJobAsk ask,
) async {
  _checkTree(input.reply);
  final r = openBrowserReply(input.reply);
  final rawTree = r.data?['snapshot'];
  final tree = rawTree is Map ? rawTree.cast<String, dynamic>() : null;
  final marks = <String>{};
  if (input.markKey case final key?) {
    // Anche gli stati col trattino (`nopath-blocked`).
    final pattern = RegExp('$kWriteMarkPrefix$key=([a-z]+(?:-[a-z]+)?)');
    for (final m in pattern.allMatches(r.text)) {
      marks.add(m.group(1)!);
    }
    if (tree != null) {
      for (final n in devtoolsTreeMarks(tree)) {
        if (pattern.firstMatch(n) case final m?) marks.add(m.group(1)!);
      }
    }
  }
  var fieldFound = false;
  var fieldValue = '';
  if (input.fieldRef case final ref? when !r.isError && tree != null) {
    final node = devtoolsTreeNodes(
      tree,
      maxNodes: kBrowserJobMaxNodes,
    ).where((n) => n.ref == ref).firstOrNull;
    if (node != null) {
      fieldFound = true;
      fieldValue = node.attrs['value'] ?? '';
    }
  }
  return BrowserFacts(
    isError: r.isError,
    dialog: devtoolsDialogOpen(r.text, isError: r.isError, data: r.data),
    marks: marks,
    url: tree?['url'] is String ? tree!['url'] as String : null,
    fieldFound: fieldFound,
    fieldValue: fieldValue,
  );
}
