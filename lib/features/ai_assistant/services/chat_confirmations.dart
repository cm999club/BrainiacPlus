import '../../../core/browser/compact_page.dart';
import '../../../core/instagram/instagram_post.dart';
import '../../../core/instagram/instagram_store.dart' show InstagramRecord;
import '../../../core/l10n/l10n.dart';
import '../../../core/whatsapp/openwa_client.dart';
import '../../connections/instagram/instagram_words.dart'
    show instagramPostText;
import '../models/interaction.dart';
import '../models/package_intent.dart';
import '../models/publish_ask.dart';
import 'browser_interaction.dart';
import 'agent_tool_executor.dart'
    show ConfirmPackageAction, ConfirmRiskyCommand, McpConfirmation;
import 'instagram_tool.dart' show ConfirmInstagramPost;
import 'interaction_broker.dart';
import 'whatsapp_tool.dart' show ConfirmWhatsappSend;
import 'project_approvals.dart';

/// Le conferme della chat come card (spec 2026-11-05, D2): stessa firma dei
/// dialoghi di prima, così l'executor non cambia. Nessuna chat sullo
/// schermo ([InteractionBroker.viewers] zero) → il dialogo di prima, perché
/// una run partita da una pagina senza chat non resti ad aspettare.

var _approvalCount = 0;

String _approvalId() =>
    'ap-${++_approvalCount}-${DateTime.now().millisecondsSinceEpoch}';

/// Chiede l'approvazione e la registra; null (run fermata) vale «no».
Future<ApprovalScope?> _ask(
  InteractionBroker broker,
  InteractionRequest request,
  void Function(InteractionRecord record)? onRecord,
) async {
  final answer = await broker.request(request);
  onRecord?.call(InteractionRecord(request: request, answer: answer));
  return answer?.approval;
}

bool _allowed(ApprovalScope? scope) =>
    scope == ApprovalScope.once || scope == ApprovalScope.project;

/// Una chiamata a un server MCP non fidato. «Sempre per questo progetto»
/// vale per quel server in quel progetto, ed è l'unica conferma che lo
/// offre: le guardie dei comandi restano a «una volta» (spec D3).
McpConfirmation mcpConfirmationVia(
  InteractionBroker broker, {
  required String? Function() projectPath,
  required String Function() sessionKey,
  required McpConfirmation fallbackDialog,
  ProjectApprovals approvals = const ProjectApprovals(),
  void Function(InteractionRecord record)? onRecord,
  // An automation set to ask: every call has its card, whatever was said
  // before for the project.
  bool everyTime = false,
}) => (server, tool, arguments) async {
  if (broker.viewers == 0) return fallbackDialog(server, tool, arguments);
  final project = projectPath();
  final kind = 'mcp:$server';
  if (!everyTime && project != null && approvals.read(project).contains(kind)) {
    return true;
  }
  final short = tool.contains('__') ? tool.split('__').last : tool;
  final scope = await _ask(
    broker,
    InteractionRequest(
      id: _approvalId(),
      kind: InteractionKind.approval,
      title: everyTime
          ? 'usare «$short» di $server'
          : 'usare «$short» di $server (server non fidato)',
      // Gli argomenti come sono: chi approva vede cosa esce (spec MCP).
      detail: arguments,
      offerAlways: project != null && !everyTime,
      actionKind: kind,
      sessionId: sessionKey(),
      look: InteractionLook(
        subject: InteractionSubject.mcp,
        label: 'Server MCP · $server',
        note: everyTime
            ? 'Hai scelto di approvare tu quello che fa questo server: questi '
                  'sono i dati che gli arrivano.'
            : 'Il server non è fra quelli fidati: questi sono i dati che gli '
                  'arrivano.',
        code: arguments,
      ),
    ),
    onRecord,
  );
  if (!everyTime && scope == ApprovalScope.project && project != null) {
    approvals.allow(project, kind);
  }
  return _allowed(scope);
};

/// Un comando che il motore decisioni ha giudicato distruttivo: solo «una
/// volta» o «no» — la seconda opinione può aggiungere cautela, mai toglierla.
ConfirmRiskyCommand riskyConfirmationVia(
  InteractionBroker broker, {
  required String Function() sessionKey,
  required ConfirmRiskyCommand fallbackDialog,
  void Function(InteractionRecord record)? onRecord,
}) => (command, reason) async {
  if (broker.viewers == 0) return fallbackDialog(command, reason);
  final scope = await _ask(
    broker,
    InteractionRequest(
      id: _approvalId(),
      kind: InteractionKind.approval,
      title: 'eseguire «$command»',
      detail: reason,
      sessionId: sessionKey(),
      look: InteractionLook(
        subject: InteractionSubject.command,
        risk: InteractionRisk.danger,
        label: 'Comando nel terminale',
        note: reason,
        code: command,
      ),
    ),
    onRecord,
  );
  return _allowed(scope);
};

/// Un progetto che va online, o nuove versioni che partono: la card mostra
/// servizio, repository, chi lo vede e quante versioni, e solo «una volta» o
/// «no». Rosso quando il repository nuovo lo leggono tutti: da lì non si
/// torna indietro. Senza chat sullo schermo, il dialogo dei comandi.
ConfirmPublish publishConfirmationVia(
  InteractionBroker broker, {
  required String Function() sessionKey,
  required ConfirmRiskyCommand fallbackDialog,
  void Function(InteractionRecord record)? onRecord,
}) => (ask) async {
  if (broker.viewers == 0) return fallbackDialog(ask.command, ask.reason);
  final where = placeLabel(ask.place);
  final what = switch (ask.commits) {
    _ when ask.first => 'pubblicare',
    1 => 'mandare 1 commit a',
    final n => 'mandare $n commit a',
  };
  final scope = await _ask(
    broker,
    InteractionRequest(
      id: _approvalId(),
      kind: InteractionKind.approval,
      title: '$what «${ask.repo}» su $where',
      detail: ask.reason,
      sessionId: sessionKey(),
      look: InteractionLook(
        subject: InteractionSubject.publish,
        risk: ask.opensToAll ? InteractionRisk.danger : InteractionRisk.caution,
        label: ask.login == null ? where : '$where · ${ask.login}',
        note: ask.reason,
        code: ask.command,
        publish: ask,
      ),
    ),
    onRecord,
  );
  return _allowed(scope);
};

/// Un clic su un controllo della pagina (non su un link): solo «una volta» o
/// «no». Nessuna chat sullo schermo: niente clic, perché nessuno può dire sì.
ConfirmBrowserClick browserClickConfirmationVia(
  InteractionBroker broker, {
  required String Function() sessionKey,
  void Function(InteractionRecord record)? onRecord,
}) => (element) async {
  if (broker.viewers == 0) return false;
  final scope = await _ask(
    broker,
    InteractionRequest(
      id: _approvalId(),
      kind: InteractionKind.approval,
      // Un controllo di un riquadro (una pubblicità, un widget) può essere
      // uguale a uno del sito: la card lo dice (quarta revisione). Il sito
      // viene prima dell'etichetta, che sceglie la pagina: «Accedi» su
      // banca.example» lo fingeva (quindicesimo giro).
      title:
          '${_onSite(element)}: cliccare ${describeElement(element)}'
          '${_framePlace(element)}'
          // Decimo giro: un clic può rinviare lo stesso modulo.
          '${element.submitAskedAgo == null ? '' : ', dopo un invio chiesto poco fa'}',
      detail:
          '${element.engineSupervised ? _supervisedNote : ''}'
          '${switch (element.submitAskedAgo) {
            null => '',
            final ago => 'Un invio da questo sito è già stato chiesto ${_ago(ago)} fa: controlla sul sito che non sia già partito prima di confermare. ',
          }}'
          '${element.frame == null || sameSiteFrame(element) ? 'Un clic su un controllo può inviare un modulo o cambiare dati. Lo decidi tu, non l\'agente.' : 'Il riquadro è un contenuto di un altro indirizzo dentro la pagina, come una pubblicità o un widget: il clic lo riceve lui, non il sito. Lo decidi tu, non l\'agente.'}'
          '${element.pointUnverified ? ' Su Chrome DevTools il clic va al centro dell\'elemento senza controllare cosa c\'è sopra: se lo copre un banner o una pubblicità, il clic va a loro.' : ''}',
      sessionId: sessionKey(),
      look: InteractionLook(
        subject: InteractionSubject.browserClick,
        label: 'Browser · ${_siteLabel(element)}',
      ),
    ),
    onRecord,
  );
  return _allowed(scope);
};

/// Le schede col titolo enorme che bloccano le risposte di Playwright
/// (spec 2026-11-23, PW-BG-TAB, DEV B+): solo «una volta» o «no». La card
/// dice solo gli host, mai il titolo o il percorso, che sceglie la pagina.
/// Nessuna chat sullo schermo, o run fermata: null, e la scheda resta.
ConfirmCloseTabs browserCloseTabsConfirmationVia(
  InteractionBroker broker, {
  required String Function() sessionKey,
  void Function(InteractionRecord record)? onRecord,
}) => (hosts) async {
  if (broker.viewers == 0) return null;
  final one = hosts.length == 1;
  final request = InteractionRequest(
    id: _approvalId(),
    kind: InteractionKind.approval,
    title: one
        ? 'chiudere ${hosts.single.isEmpty ? 'una scheda senza indirizzo' : 'la scheda di ${hosts.single}'} nel browser'
        : 'chiudere ${hosts.length} schede nel browser: ${tabHostsLabel(hosts)}',
    detail:
        '${one ? 'La scheda ha' : 'Le schede hanno'} un titolo enorme '
        '(almeno 4096 caratteri). Playwright, il motore del browser, scrive '
        'il titolo intero di ogni scheda aperta in ogni risposta: con '
        '${one ? 'questo titolo' : 'questi titoli'} le risposte superano il '
        'limite che lo strumento legge e si scartano, e finché '
        '${one ? 'è aperta' : 'sono aperte'} l\'agente non legge il browser. '
        'Chiudere ${one ? 'la scheda' : 'le schede'} perde quello che c\'è '
        'dentro. Lo decidi tu, non l\'agente.',
    sessionId: sessionKey(),
    look: InteractionLook(
      subject: InteractionSubject.browserTabs,
      label: 'Browser · ${one ? 'una scheda' : '${hosts.length} schede'}',
    ),
  );
  final answer = await broker.request(request);
  onRecord?.call(InteractionRecord(request: request, answer: answer));
  if (answer == null || answer.unseen) return null;
  return _allowed(answer.approval);
};

/// Un pacchetto da installare: la frase della card nasce dall'intent, mai
/// dal riassunto del modello.
ConfirmPackageAction packageConfirmationVia(
  InteractionBroker broker, {
  required String Function() sessionKey,
  required ConfirmPackageAction fallbackDialog,
  void Function(InteractionRecord record)? onRecord,
}) => (intent) async {
  if (broker.viewers == 0) return fallbackDialog(intent);
  final scope = await _ask(
    broker,
    InteractionRequest(
      id: _approvalId(),
      kind: InteractionKind.approval,
      title: switch (intent.action) {
        PackageToolAction.install =>
          'installare «${intent.package}» da ${intent.source}',
        PackageToolAction.updateLists => 'aggiornare gli elenchi dei pacchetti',
      },
      detail: intent.describe,
      sessionId: sessionKey(),
      look: InteractionLook(
        subject: InteractionSubject.package,
        label: switch (intent.action) {
          PackageToolAction.install => 'Pacchetto · ${intent.source}',
          PackageToolAction.updateLists => 'Pacchetti',
        },
        note: intent.describe,
        code: switch (intent.action) {
          PackageToolAction.install => intent.package,
          PackageToolAction.updateLists => null,
        },
      ),
    ),
    onRecord,
  );
  return _allowed(scope);
};

/// Una scrittura che va oltre il campo ([typeNeedsConfirmation]): solo «una
/// volta» o «no». La card dice il testo (su una riga, tagliato) e cosa
/// succede. Nessuna chat sullo schermo: non parte, perché nessuno può dire sì.
ConfirmBrowserType browserTypeConfirmationVia(
  InteractionBroker broker, {
  required String Function() sessionKey,
  void Function(InteractionRecord record)? onRecord,
}) => (element, text, {required submit}) async {
  if (broker.viewers == 0) return false;
  // Il testo intero (fino a 1000, con gli a capo) nel dettaglio, mai nel
  // titolo (quinta revisione e verifica di DEV B+).
  final clean = stripBidi(text);
  final full = clean.length > 1000 ? '${_upTo(clean, 999)}…' : clean;
  final desc = describeElement(element);
  // Il sito prima dell'etichetta, che sceglie la pagina (quindicesimo giro).
  final lead = '${_onSite(element)}: ';
  final where = _framePlace(element);
  final again = submit ? element.submitAskedAgo : null;
  final typeNote = _typeNote(element, submit: submit);
  final scope = await _ask(
    broker,
    InteractionRequest(
      id: _approvalId(),
      kind: InteractionKind.approval,
      // Il testo scritto non sta nel titolo: il titolo di un'approvazione
      // arriva anche al telefono (verifica di DEV B+, MERGE-2). Sta nel
      // dettaglio, che resta sul PC.
      title: element.choice && !submit
          ? '${lead}scegliere un valore in $desc$where'
          : '${lead}scrivere in $desc'
                '${submit ? ' e inviare${again != null ? ' di nuovo' : ''} il modulo' : ''}'
                '$where',
      detail: '$typeNote\n\nTesto:\n$full',
      sessionId: sessionKey(),
      look: InteractionLook(
        subject: InteractionSubject.browserType,
        risk: submit ? InteractionRisk.danger : InteractionRisk.caution,
        label: 'Browser · ${_siteLabel(element)}',
        note: typeNote,
        code: full,
      ),
    ),
    onRecord,
  );
  return _allowed(scope);
};

/// La spiegazione della card di una scrittura, senza il testo.
String _typeNote(BrowserElement element, {required bool submit}) {
  final again = submit ? element.submitAskedAgo : null;
  // Un invio chiesto poco fa dalla stessa pagina (DEV B+, nono giro): il
  // primo può essere già partito.
  return '${element.engineSupervised ? _supervisedNote : ''}'
      // Solo una lettura dubbia è insicura: con Chrome DevTools o coi
      // tasti esposti la card dice il motivo vero (tredicesimo giro). E
      // lo dice anche con invio, riquadro o scelta (DEV B+, DW-5).
      '${element.doubtful ? _doubtfulNote : ''}'
      '${again == null ? '' : 'Un invio da questo sito è già stato '
                'chiesto ${_ago(again)} fa: controlla sul sito che non sia '
                'già partito prima di confermare. '}'
      '${submit
          ? 'Invio in un campo invia il modulo: dati, ordini o pagamenti '
                'possono partire. Lo decidi tu, non l\'agente.'
          : element.frame != null && !sameSiteFrame(element)
          ? 'Il riquadro è un contenuto di un altro indirizzo dentro la '
                'pagina, come una pubblicità: il testo lo riceve lui, non '
                'il sito. Lo decidi tu, non l\'agente.'
          : element.choice
          ? 'Cambia una scelta della pagina (un menu, un cursore). Lo '
                'decidi tu, non l\'agente.'
          : 'Lo decidi tu, non l\'agente.'}'
      '${switch (element.keysExposedTo) {
        null => '',
        '' => ' Chrome DevTools senza script scrive un tasto alla volta, e non vede i riquadri nascosti o arrivati dopo la lettura: uno di loro può prendersi il testo.',
        final hosts => ' Chrome DevTools senza script scrive un tasto alla volta, e in questa pagina ci sono riquadri di altri indirizzi ($hosts), più quelli nascosti o arrivati dopo la lettura: uno di loro può prendersi il testo.',
      }}';
}

const _whatsappNote =
    'Parte questo testo, uguale, dal tuo numero. Lo decidi tu, non l\'agente.';

/// Il sito per la riga sopra il titolo: l'host, o «pagina senza indirizzo».
String _siteLabel(BrowserElement e) => switch (e.site) {
  '' => 'sito',
  kSiteWithoutAddress => 'pagina senza indirizzo',
  final host => host,
};

/// Dove sta un controllo di un riquadro, per il titolo della card: «dentro un
/// riquadro di ad.test, non del sito», o solo «dentro un riquadro dello
/// stesso sito» (quindicesimo giro, MCU-9). Vuoto fuori dai riquadri.
String _framePlace(BrowserElement e) => e.frame == null
    ? ''
    : sameSiteFrame(e)
    ? elementPlace(e)
    : '${elementPlace(e)}, non del sito';

/// «su banca.example», «sul sito» se l'host non si sa, «su una pagina senza
/// indirizzo» per `about:`, `data:` e `file:` (quattordicesimo e
/// quindicesimo giro: dopo un redirect la persona deve sapere dove approva).
String _onSite(BrowserElement e) => switch (e.site) {
  '' => 'sul sito',
  kSiteWithoutAddress => 'su una pagina senza indirizzo',
  final host => 'su $host',
};

/// Una lettura dubbia (un ref visto due volte, uid fuori ordine, un nome
/// interrotto da una riga `uid=`): il campo mostrato può non essere quello.
const _doubtfulNote =
    'La lettura di questa pagina non è sicura: il campo potrebbe non essere '
    'quello mostrato. ';

/// Perché con Chrome DevTools ogni clic e ogni scrittura chiedono.
const _supervisedNote =
    'Con Chrome DevTools ogni clic e ogni scrittura chiedono: il motore può '
    'chiudere da solo le finestre del sito (avvisi e conferme) mentre lavora. '
    'Dopo, guarda la pagina in Chrome. ';

/// Quanto fa, in parole: «meno di un minuto», «1 minuto», «3 minuti».
String _ago(Duration d) => switch (d.inMinutes) {
  0 => 'meno di un minuto',
  1 => '1 minuto',
  final m => '$m minuti',
};

/// I primi [n] caratteri di [s], senza spezzare un'emoji (una coppia
/// surrogata).
String _upTo(String s, int n) {
  var end = n;
  final last = s.codeUnitAt(end - 1);
  if (last >= 0xD800 && last <= 0xDBFF) end--;
  return s.substring(0, end);
}

/// A WhatsApp message the person asked to send: the card shows who gets it
/// and the exact text, and only «una volta» or «no». Nobody in front of a
/// chat: null, and it does not go out, because nobody can say yes.
ConfirmWhatsappSend whatsappSendConfirmationVia(
  InteractionBroker broker, {
  required String Function() sessionKey,
  void Function(InteractionRecord record)? onRecord,
}) => (WaChat chat, String text, DateTime? at, {String? note}) async {
  if (broker.viewers == 0) return null;
  String two(int n) => n.toString().padLeft(2, '0');
  final who = chat.name.isEmpty ? (chat.phone ?? chat.id) : chat.name;
  final number = chat.phone == null ? '' : ' (+${chat.phone})';
  final when = at == null
      ? ''
      : ' il ${two(at.day)}/${two(at.month)}/${at.year} alle '
            '${two(at.hour)}:${two(at.minute)}';
  final said = note == null ? _whatsappNote : '$note $_whatsappNote';
  final scope = await _ask(
    broker,
    InteractionRequest(
      id: _approvalId(),
      kind: InteractionKind.approval,
      title:
          'WhatsApp: inviare ${chat.isGroup ? 'al gruppo' : 'a'} $who$number$when',
      detail: '$text\n\n$said',
      actionKind: kWhatsappSendAction,
      sessionId: sessionKey(),
      look: InteractionLook(
        subject: InteractionSubject.whatsapp,
        label: 'WhatsApp · $who',
        note: said,
        code: text,
      ),
    ),
    onRecord,
  );
  return scope == null ? null : _allowed(scope);
};

/// A reel or a story the person asked to publish: the card shows the very
/// post, with its video, and only «una volta» or «no». Decided here on the
/// computer, never from a phone, because only here the video can be seen.
/// Nobody in front of a chat: it does not go out.
ConfirmInstagramPost instagramPostConfirmationVia(
  InteractionBroker broker, {
  required String Function() sessionKey,
  void Function(InteractionRecord record)? onRecord,
}) => (InstagramPost post, {InstagramRecord? before}) async {
  if (broker.viewers == 0) return false;
  final what = switch (post.kind) {
    InstagramPostKind.reel => 'questo reel',
    InstagramPostKind.story => 'questa storia',
  };
  final who = '@${post.account.username}';
  final scope = await _ask(
    broker,
    InteractionRequest(
      id: _approvalId(),
      kind: InteractionKind.approval,
      title: 'pubblicare $what su $who',
      detail:
          '${instagramPostText(italianL10n, post)}\n\n'
          '${italianL10n.igConfirmBody}',
      sessionId: sessionKey(),
      look: InteractionLook(
        subject: InteractionSubject.instagram,
        label: 'Instagram · $who',
        note: italianL10n.igConfirmBody,
        code: post.caption.isEmpty ? null : post.caption,
        instagram: (post: post, before: before),
      ),
    ),
    onRecord,
  );
  return _allowed(scope);
};
