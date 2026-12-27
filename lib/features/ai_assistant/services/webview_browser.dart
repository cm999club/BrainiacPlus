import 'dart:async';
import 'dart:convert';

import '../../../core/webview/agent_page_runtime.dart';
import '../../../core/webview/app_webview.dart';
import '../models/agent_tool_call.dart';
import 'browser_interaction.dart';
import 'browser_tool.dart';

/// Il motore dello strumento `browser` quando la persona sceglie «La finestra
/// di BrainiacPlus» (spec 2026-12-04 webview dell'agente): niente server MCP
/// né Chrome, la finestra web dell'app ([AppWebviewWindows]) guidata con lo
/// script [kAgentPageRuntime] che sta in ogni sua pagina.
const kBrowserBackendWebview = 'webview';

/// Il massimo di una chiamata allo script della pagina. Un `alert()` del sito
/// ferma la pagina finché la persona non lo chiude.
const kWebviewScriptTimeout = Duration(seconds: 10);

/// Il massimo dell'attesa di una navigazione (open, back, un clic o un invio
/// che cambiano pagina).
const kWebviewLoadCap = Duration(seconds: 30);

/// Quanto si aspetta che un clic o un invio facciano partire una navigazione.
const kWebviewNavigationGrace = Duration(milliseconds: 1200);

class WebviewBrowserBackend implements BrowserBackend {
  final AppWebviewWindows windows;

  /// I tetti, più corti nei test.
  final Duration scriptTimeout;
  final Duration loadCap;
  final Duration navigationGrace;

  WebviewBrowserBackend({
    AppWebviewWindows? windows,
    this.scriptTimeout = kWebviewScriptTimeout,
    this.loadCap = kWebviewLoadCap,
    this.navigationGrace = kWebviewNavigationGrace,
  }) : windows = windows ?? AppWebviewWindows.shared;

  @override
  String get backend => kBrowserBackendWebview;

  /// Niente puntatore disegnato: la persona vede la finestra stessa.
  @override
  bool get canShowPointer => false;

  /// La finestra dell'agente, aperta se serve (anche se la persona l'ha
  /// chiusa: se ne apre una nuova, vuota).
  Future<WebviewPage> page() => windows.page(AppWebviewPurpose.agent);

  @override
  Future<({String text, bool isError})> call(
    String tool,
    Map<String, dynamic> arguments,
  ) async => (text: 'Strumento del motore non disponibile.', isError: true);

  @override
  Future<({String text, bool isError, Map<String, dynamic>? data})>
  callWithData(String tool, Map<String, dynamic> arguments) async => (
    text: 'Strumento del motore non disponibile.',
    isError: true,
    data: null,
  );

  /// La finestra resta aperta: la persona può guardarla o chiuderla lei.
  @override
  Future<void> dispose() async {}
}

/// Una pagina della finestra che non risponde allo script.
class _PageSilent implements Exception {
  const _PageSilent();
}

const _silent =
    'la pagina non risponde: forse ha aperto una finestra di dialogo. Chiedi '
    'alla persona di chiuderla nella finestra di BrainiacPlus, poi rileggi con '
    'read.';

/// Esegue [call] sulla finestra web di [backend].
Future<ToolResult> runWebviewAction(
  AgentToolCall call,
  BrowserSession session,
  WebviewBrowserBackend backend, {
  int maxChars = kBrowserMaxChars,
}) async {
  ToolResult fail(String why) => ToolResult(call: call, ok: false, output: why);
  final action = call.action?.trim().toLowerCase() ?? '';
  final page = await backend.page();
  try {
    switch (action) {
      case 'open':
        session.forgetElements();
        final error = await _navigate(
          page,
          backend,
          () => page.launch(call.url!.trim()),
        );
        if (error != null) {
          return fail(framedError('Apertura non riuscita', error));
        }
        return _pageResult(call, 'Pagina aperta', page);
      case 'back':
        if (!page.state.canGoBack) {
          return fail('Non c\'è una pagina precedente in questa finestra.');
        }
        session.forgetElements();
        final error = await _navigate(page, backend, page.back);
        if (error != null) {
          return fail(framedError('Indietro non riuscito', error));
        }
        return _pageResult(call, 'Pagina precedente', page);
      case 'tabs':
        final s = page.state;
        return ToolResult(
          call: call,
          ok: true,
          output: browserOutput(
            'La finestra di BrainiacPlus ha una sola scheda:\n'
            '- ${_oneLine(s.title)} — ${_oneLine(s.url)}',
          ),
        );
      case 'read':
        return await _read(call, session, backend, page, maxChars);
      case 'click':
      case 'type':
        return await _interact(call, session, backend, page, action);
    }
    return fail(
      'Azione sconosciuta: usa open, read, click, type, back, tabs, '
      'handoff o switch.',
    );
  } on _PageSilent {
    return fail(framedError('Nessuna risposta', _silent));
  }
}

String _oneLine(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

ToolResult _pageResult(AgentToolCall call, String what, WebviewPage page) {
  final s = page.state;
  return ToolResult(
    call: call,
    ok: true,
    output: browserOutput(
      '$what.\n'
      'Titolo: ${_oneLine(s.title)}\n'
      'Indirizzo: ${_oneLine(s.url)}\n'
      'Per il contenuto e i ref: read.',
    ),
  );
}

/// Fa partire [start] e aspetta la fine del caricamento. Risponde il motivo
/// se la pagina non si è caricata, null se è andata.
Future<String?> _navigate(
  WebviewPage page,
  WebviewBrowserBackend backend,
  Future<void> Function() start,
) async {
  String? failed;
  final sub = page.loadErrors.listen((e) => failed ??= e.reason);
  try {
    final before = page.state.url;
    await start();
    await _settle(page, backend, before: before, grace: backend.loadCap);
    return failed;
  } finally {
    await sub.cancel();
  }
}

/// Aspetta che una navigazione parta (al più [grace]) e che finisca di
/// caricare (al più [WebviewBrowserBackend.loadCap] in tutto).
Future<void> _settle(
  WebviewPage page,
  WebviewBrowserBackend backend, {
  required String before,
  required Duration grace,
}) async {
  final clock = Stopwatch()..start();
  const tick = Duration(milliseconds: 50);
  while (!page.closed &&
      clock.elapsed < grace &&
      !page.state.loading &&
      page.state.url == before) {
    await Future<void>.delayed(tick);
  }
  while (!page.closed &&
      clock.elapsed < backend.loadCap &&
      page.state.loading) {
    await Future<void>.delayed(tick);
  }
}

/// Chiama una funzione dello script della pagina; null se lo script non c'è
/// (una pagina vuota, una pagina d'errore del motore).
Future<Map<String, dynamic>?> _runtime(
  WebviewPage page,
  WebviewBrowserBackend backend,
  String expression,
) async {
  final Object? raw;
  try {
    raw = await page
        .evaluate(
          'window.$kAgentRuntimeName ? window.$kAgentRuntimeName.$expression '
          ': null',
        )
        .timeout(backend.scriptTimeout);
  } on TimeoutException {
    throw const _PageSilent();
  }
  if (raw is! String) return null;
  try {
    final decoded = jsonDecode(raw);
    return decoded is Map<String, dynamic> ? decoded : null;
  } on FormatException {
    return null;
  }
}

Future<ToolResult> _read(
  AgentToolCall call,
  BrowserSession session,
  WebviewBrowserBackend backend,
  WebviewPage page,
  int maxChars,
) async {
  final read = session.beginRead();
  final s = page.state;
  final r = await _runtime(page, backend, 'read(${maxChars - 400})');
  if (r == null) {
    final empty = s.url.isEmpty || s.url == 'about:blank';
    return ToolResult(
      call: call,
      ok: false,
      output: empty
          ? 'La finestra è vuota: apri una pagina con open.'
          : framedError(
              'Lettura non riuscita',
              'la pagina non si lascia leggere (forse è una pagina '
                  'd\'errore). Riapri l\'indirizzo con open.',
            ),
    );
  }
  final url = r['url'] is String ? r['url'] as String : s.url;
  final elements = <String, BrowserElement>{};
  final list = r['elements'];
  if (list is List) {
    for (final e in list) {
      if (e is! Map) continue;
      final ref = e['ref'];
      final role = e['role'];
      if (ref is! String || role is! String) continue;
      if (!kWebviewRoles.contains(role)) continue;
      // Un ref che torna due volte: una delle due è finta.
      final twice = elements.containsKey(ref);
      elements[ref] = BrowserElement(
        ref: ref,
        role: role,
        label: e['label'] is String ? e['label'] as String : '',
        inForm: e['inForm'] == true,
        password: role == 'password',
        choice: role == 'combobox' || role == 'checkbox' || role == 'radio',
        url: e['url'] is String ? e['url'] as String : null,
        ambiguous: twice,
      );
    }
  }
  session.rememberRead(read, elements, page: url);
  final text = r['text'] is String ? r['text'] as String : '';
  final head =
      'Titolo: ${_oneLine(r['title'] is String ? r['title'] as String : s.title)}\n'
      'Indirizzo: ${_oneLine(url)}\n\n';
  final login = loginNote(elements);
  final room =
      maxChars - kBrowserFrame.length - head.length - login.length - 40;
  final body = text.length > room ? text.substring(0, room) : text;
  final cut = body.length < text.length || r['truncated'] == true;
  return ToolResult(
    call: call,
    ok: true,
    output:
        '$kBrowserFrame$head$body'
        '${cut ? '\n[pagina troncata]' : ''}$login',
  );
}

Future<ToolResult> _interact(
  AgentToolCall call,
  BrowserSession session,
  WebviewBrowserBackend backend,
  WebviewPage page,
  String action,
) async {
  ToolResult fail(String why) => ToolResult(call: call, ok: false, output: why);
  final ref = normalizeBrowserRef(call.ref ?? '');
  if (ref.isEmpty) {
    return fail(
      'Serve il riferimento (ref) dell\'elemento, come è scritto nell\'ultima '
      'lettura della pagina.',
    );
  }
  final elements = session.elements;
  if (elements == null) {
    return fail(
      'Prima leggi la pagina con read: si clicca o si scrive solo su elementi '
      'dell\'ultima lettura.',
    );
  }
  final found = elements[ref];
  if (found == null) {
    return fail(
      'Il riferimento «$ref» non c\'è nell\'ultima lettura della pagina: '
      'rileggi la pagina con read e riprova.',
    );
  }
  if (found.ambiguous) {
    return fail(
      'Riferimento ambiguo: «$ref» compare più volte in questa lettura. Non '
      'lo uso: rileggi la pagina con read.',
    );
  }
  final text = call.text;
  if (action == 'type' && text == null) {
    return fail('Serve il testo da scrivere (text).');
  }
  final submit = action == 'type' && call.submit == true;
  // Un invio da un modulo: la card dice se se n'è già chiesto uno dal sito.
  final sends =
      submit || (action == 'click' && found.inForm && found.role == 'button');
  final ago = sends ? session.recentSubmitAgo() : null;
  var el = found.atSite(session.site);
  if (ago != null) el = el.withSubmitAsked(ago);
  final desc = describeElement(el);

  if (action == 'type' && el.password) {
    return fail(
      framedError(
        'Non scritto',
        '$desc è un campo password: password e accessi li scrive la persona '
            'nella finestra di BrainiacPlus. Passale il browser con handoff; '
            'non chiederle dati segreti in chat.',
      ),
    );
  }
  final ask = action == 'click'
      ? clickNeedsConfirmation(el)
      : (submit || el.choice);
  if (ask) {
    final bool ok;
    if (action == 'click') {
      final confirm = session.confirmClick;
      if (confirm == null) {
        return fail(
          framedError(
            'Non cliccato',
            '$desc chiede la conferma della persona, e qui nessuno può '
                'darla.',
          ),
        );
      }
      ok = await confirm(el);
    } else {
      final confirm = session.confirmType;
      if (confirm == null) {
        return fail(
          framedError(
            'Non scritto',
            '$desc chiede la conferma della persona, e qui nessuno può '
                'darla.',
          ),
        );
      }
      ok = await confirm(el, text!, submit: submit);
    }
    if (!ok) {
      return fail(
        framedError(
          action == 'click' ? 'Non cliccato' : 'Non scritto',
          'la persona non ha confermato. Non riprovare la stessa azione: '
          'chiedile come preferisce procedere.',
        ),
      );
    }
  }

  final before = page.state.url;
  final prior = sends ? session.noteSubmit() : null;
  final Map<String, dynamic>? r;
  try {
    r = await _runtime(
      page,
      backend,
      action == 'click'
          ? 'click(${jsonEncode(ref)})'
          : 'type(${jsonEncode(ref)}, ${jsonEncode(text)}, $submit)',
    );
  } on _PageSilent {
    // Il clic può essere partito lo stesso: la pagina è un'altra.
    session.forgetElements();
    rethrow;
  }
  final status = r?['status'];
  if (status != 'ok' && status != 'submitted' && status != 'entered') {
    if (sends) session.unnoteSubmit(prior);
  }
  switch (status) {
    case null:
      session.forgetElements();
      return fail(
        framedError(
          action == 'click' ? 'Non cliccato' : 'Non scritto',
          'la pagina è cambiata. Rileggi con read.',
        ),
      );
    case 'gone':
      session.forgetElements();
      return fail(
        framedError(
          action == 'click' ? 'Non cliccato' : 'Non scritto',
          '$desc non c\'è più nella pagina. Rileggi con read.',
        ),
      );
    case 'password':
      return fail(
        framedError(
          'Non scritto',
          '$desc è un campo password: lo scrive la persona.',
        ),
      );
    case 'nottext':
      return fail(
        framedError(
          'Non scritto',
          '$desc non è un campo di testo: per spuntarlo o premerlo usa click.',
        ),
      );
    case 'nooption':
      return fail(
        framedError(
          'Non scelto',
          '$desc non ha un\'opzione «${_oneLine(text ?? '')}»: usa una delle '
              'opzioni scritte nella lettura.',
        ),
      );
    case 'error':
      return fail(framedError('Non inviato', 'il modulo non è partito.'));
  }
  // Un clic o un invio possono cambiare pagina: i ref di prima non valgono.
  if (action == 'click' || submit) {
    session.forgetElements();
    await _settle(
      page,
      backend,
      before: before,
      grace: backend.navigationGrace,
    );
  }
  final s = page.state;
  final moved = s.url != before;
  final what = switch ((action, status)) {
    ('click', _) => 'Clic su $desc fatto',
    (_, 'submitted') => 'Scritto in $desc e modulo inviato',
    (_, 'entered') => 'Scritto in $desc e premuto Invio',
    _ => el.choice ? 'Scelto in $desc' : 'Scritto in $desc',
  };
  return ToolResult(
    call: call,
    ok: true,
    output: browserOutput(
      '$what.\n'
      '${moved ? 'Ora la pagina è: ${_oneLine(s.title)} — ${_oneLine(s.url)}\n' : ''}'
      '${action == 'click' || submit ? 'Per vedere com\'è adesso: read.' : ''}',
    ),
  );
}
