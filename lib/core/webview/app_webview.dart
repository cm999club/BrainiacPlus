import 'dart:async';
import 'dart:io';

import 'package:desktop_webview_window/desktop_webview_window.dart';
import 'package:flutter/foundation.dart';

import '../window/window_chrome.dart';

import 'agent_page_runtime.dart';

/// La finestra web di BrainiacPlus (spec 2026-12-04 webview dell'agente):
/// una finestra WebKitGTK a parte, accanto all'app, aperta dal plugin
/// `desktop_webview_window`. Due usi, una finestra ciascuno:
/// [AppWebviewPurpose.agent] la guida lo strumento `browser` quando la
/// persona sceglie «La finestra di BrainiacPlus», [AppWebviewPurpose.artifact]
/// mostra la pagina HTML di un Artefatto.
///
/// Solo Linux (il resto dell'app desktop gira lì). I dati dei siti stanno
/// dove WebKitGTK li mette per l'app (localStorage, IndexedDB nella cartella
/// dei dati, la cache in `~/.cache/<id dell'app>`), i cookie in
/// `cookies.sqlite` della stessa cartella (il runner, `browser_logins.cc`):
/// i login restano dopo un riavvio. Dentro `run` quelle cartelle sono
/// coperte (`RunSandbox`).
enum AppWebviewPurpose {
  agent('BrainiacPlus · browser dell\'agente'),
  artifact('BrainiacPlus · Artefatto');

  final String title;
  const AppWebviewPurpose(this.title);
}

/// Se questa piattaforma ha la finestra web.
bool get appWebviewSupported => Platform.isLinux;

/// Lo stato della pagina di una finestra.
class WebviewPageState {
  final String url;
  final String title;
  final bool loading;
  final bool canGoBack;

  const WebviewPageState({
    this.url = '',
    this.title = '',
    this.loading = false,
    this.canGoBack = false,
  });
}

/// Una finestra web aperta: quello che serve allo strumento e agli
/// Artefatti, così i test usano una finta.
abstract class WebviewPage {
  /// La finestra è stata chiusa (dalla persona o da [close]).
  bool get closed;

  WebviewPageState get state;

  /// Ogni cambio di [state].
  Stream<WebviewPageState> get changes;

  /// Le navigazioni fallite (host sconosciuto, connessione rifiutata…), con
  /// l'indirizzo e una descrizione breve.
  Stream<({String url, String reason})> get loadErrors;

  /// Naviga a [url]. Con [bypassDecision] la navigazione non passa dalla
  /// regola degli indirizzi della finestra (solo per un file che apre l'app).
  Future<void> launch(String url, {bool bypassDecision = false});

  Future<void> back();

  /// Il `GtkWindow*` della finestra, per affiancarla all'app (0 se chiusa).
  int get nativeHandle;

  /// Valuta [script] nella pagina e risponde il risultato.
  Future<Object?> evaluate(String script);

  Future<void> close();
}

/// La pagina che il pulsante del browser apre in una finestra vuota.
const kWebviewStartPage = 'https://duckduckgo.com/';

/// Le finestre aperte, una per uso. Si riusa quella aperta; se la persona
/// l'ha chiusa, alla prossima se ne apre una nuova. Una finestra nuova si
/// apre accanto all'app, metà schermo ciascuna ([arrange]), così la chat
/// resta a sinistra e la pagina a destra. Avvisa chi ascolta quando una
/// finestra si apre, cambia pagina o si chiude (il pulsante della chat).
class AppWebviewWindows extends ChangeNotifier {
  /// Crea una finestra; per default quella del plugin. I test ne passano una
  /// finta.
  final Future<WebviewPage> Function(AppWebviewPurpose purpose) create;

  /// Mette la finestra accanto all'app; per default il runner
  /// ([WindowChrome.tileWithBrowser]). Risponde se c'è riuscito.
  final Future<bool> Function(WebviewPage page) arrange;

  AppWebviewWindows({
    Future<WebviewPage> Function(AppWebviewPurpose)? create,
    Future<bool> Function(WebviewPage)? arrange,
  }) : create = create ?? PluginWebviewPage.open,
       arrange = arrange ?? _tileBesideApp;

  static Future<bool> _tileBesideApp(WebviewPage page) =>
      WindowChrome.instance.tileWithBrowser(page.nativeHandle);

  static final shared = AppWebviewWindows();

  final _open = <AppWebviewPurpose, WebviewPage>{};
  final _opening = <AppWebviewPurpose, Future<WebviewPage>>{};
  final _subs = <AppWebviewPurpose, StreamSubscription<WebviewPageState>>{};

  /// La finestra di [purpose], aperta se serve.
  Future<WebviewPage> page(AppWebviewPurpose purpose) {
    final ready = _open[purpose];
    if (ready != null && !ready.closed) return Future.value(ready);
    final pending = _opening[purpose];
    if (pending != null) return pending;
    final opening = _create(purpose);
    _opening[purpose] = opening;
    return opening;
  }

  Future<WebviewPage> _create(AppWebviewPurpose purpose) async {
    try {
      final p = await create(purpose);
      _open[purpose] = p;
      unawaited(_subs.remove(purpose)?.cancel());
      _subs[purpose] = p.changes.listen(
        (_) => notifyListeners(),
        onDone: () {
          _subs.remove(purpose);
          notifyListeners();
        },
      );
      notifyListeners();
      // Accanto alla chat: se il runner non può, la finestra resta dove il
      // sistema l'ha messa.
      await _arrangeQuietly(p);
      return p;
    } finally {
      unawaited(_opening.remove(purpose));
    }
  }

  Future<bool> _arrangeQuietly(WebviewPage p) async {
    try {
      return await arrange(p);
    } on Object {
      return false;
    }
  }

  /// La finestra di [purpose] se è aperta adesso, senza aprirla.
  WebviewPage? current(AppWebviewPurpose purpose) {
    final p = _open[purpose];
    return p == null || p.closed ? null : p;
  }

  /// Il pulsante del browser della chat: apre la finestra dell'agente
  /// accanto all'app (con [kWebviewStartPage] se è vuota) o, se è già
  /// aperta, la rimette accanto e davanti.
  Future<WebviewPage> openBeside() async {
    final existing = current(AppWebviewPurpose.agent);
    final p = existing ?? await page(AppWebviewPurpose.agent);
    if (existing != null) await _arrangeQuietly(p);
    final url = p.state.url;
    if (url.isEmpty || url == 'about:blank') {
      await p.launch(kWebviewStartPage);
    }
    return p;
  }

  /// Apre [file] (una pagina HTML scritta dall'app) nella finestra degli
  /// Artefatti.
  Future<void> showFile(File file) async {
    final p = await page(AppWebviewPurpose.artifact);
    await p.launch(Uri.file(file.path).toString(), bypassDecision: true);
  }

  @override
  void dispose() {
    for (final s in _subs.values) {
      unawaited(s.cancel());
    }
    _subs.clear();
    super.dispose();
  }
}

/// Le navigazioni che una finestra lascia partire da sola (un link, un
/// redirect, uno script): solo pagine web. `file:`, `data:`, `javascript:`
/// e gli schemi delle app (`mailto:`, `steam:`…) no: leggerebbero la
/// macchina o aprirebbero altri programmi. Il file di un Artefatto lo apre
/// l'app saltando questa regola ([WebviewPage.launch] con `bypassDecision`).
bool webviewAllowsNavigation(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null) return false;
  if (uri.scheme == 'about') return uri.path == 'blank';
  return (uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isNotEmpty;
}

/// La finestra del plugin.
class PluginWebviewPage implements WebviewPage {
  final Webview _view;
  final _changes = StreamController<WebviewPageState>.broadcast();
  final _errors = StreamController<({String url, String reason})>.broadcast();
  StreamSubscription<WebviewLoadError>? _errorSub;
  var _closed = false;

  PluginWebviewPage._(this._view) {
    _view.navigationState.addListener(_onState);
    _errorSub = _view.onLoadError.listen(
      (e) => _errors.add((url: e.url, reason: _reason(e.kind))),
    );
    unawaited(
      _view.onClose.then((_) {
        _closed = true;
        _view.navigationState.removeListener(_onState);
        unawaited(_errorSub?.cancel());
        unawaited(_changes.close());
        unawaited(_errors.close());
      }),
    );
  }

  static Future<WebviewPage> open(AppWebviewPurpose purpose) async {
    if (!appWebviewSupported) {
      throw UnsupportedError('La finestra web c\'è solo su Linux.');
    }
    final view = await WebviewWindow.create(
      configuration: CreateConfiguration(
        title: purpose.title,
        windowWidth: 1200,
        windowHeight: 820,
        titleBar: const TitleBarOptions(showHost: true),
      ),
    );
    // Lo script dell'agente prima di quelli della pagina, in ogni documento.
    if (purpose == AppWebviewPurpose.agent) {
      await view.addScriptToExecuteOnDocumentCreated(kAgentPageRuntime);
    }
    await view.setOnUrlRequestCallback(webviewAllowsNavigation);
    return PluginWebviewPage._(view);
  }

  static String _reason(WebviewLoadErrorKind kind) => switch (kind) {
    WebviewLoadErrorKind.hostLookup => 'indirizzo sconosciuto',
    WebviewLoadErrorKind.connection => 'connessione non riuscita',
    WebviewLoadErrorKind.timeout => 'tempo scaduto',
    WebviewLoadErrorKind.certificate => 'certificato non valido',
    WebviewLoadErrorKind.other => 'pagina non caricata',
  };

  void _onState() {
    if (!_changes.isClosed) _changes.add(state);
  }

  @override
  bool get closed => _closed;

  @override
  WebviewPageState get state {
    final s = _view.navigationState.value;
    return WebviewPageState(
      url: s.url ?? '',
      title: s.title ?? '',
      loading: s.isLoading,
      canGoBack: s.canGoBack,
    );
  }

  @override
  Stream<WebviewPageState> get changes => _changes.stream;

  @override
  Stream<({String url, String reason})> get loadErrors => _errors.stream;

  @override
  Future<void> launch(String url, {bool bypassDecision = false}) =>
      _view.launch(url, triggerOnUrlRequestEvent: !bypassDecision);

  @override
  Future<void> back() => _view.back();

  @override
  int get nativeHandle => _closed ? 0 : _view.nativeWindowHandle;

  @override
  Future<Object?> evaluate(String script) => _view.evaluateJavaScript(script);

  @override
  Future<void> close() async {
    if (_closed) return;
    await _view.close();
  }
}
