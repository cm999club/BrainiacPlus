/// La pagina del Chrome di BrainiacPlus vista e toccata da un telefono,
/// mentre l'agente ha passato il controllo alla persona (spec
/// 2026-12-27-browser-handoff).
///
/// Parla col protocollo di Chrome sulla porta di debug che ha aperto
/// BrainiacPlus, mai con altre: non passa dal motore dell'agente
/// (Playwright o Chrome DevTools), così è uguale con tutti e due e su ogni
/// sistema. Quello che la persona scrive va dritto alla pagina: non si
/// registra, non arriva alla chat né al modello.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'chrome_targets.dart';
import 'compact_page.dart' show stripBidi;
import 'snapshot_nodes.dart' show urlHost;

/// Il lato più lungo dell'immagine mandata al telefono, in pixel.
const kRemoteViewMaxSide = 1400;

/// Il massimo di un'immagine: più grande non si manda (il canale del
/// telefono ha un tetto suo).
const kRemoteViewMaxBytes = 700 * 1024;

/// Il massimo di ogni chiamata alla pagina.
const kRemoteCallTimeout = Duration(seconds: 10);

/// I tasti che il telefono può premere, col codice che Chrome vuole.
const kRemoteKeys = <String, int>{
  'Enter': 13,
  'Tab': 9,
  'Backspace': 8,
  'Escape': 27,
  'ArrowUp': 38,
  'ArrowDown': 40,
};

/// Una foto della pagina. [width] e [height] sono i pixel CSS della finestra:
/// i tocchi si mandano in quelle misure.
class RemoteView {
  final List<int> jpeg;
  final double width;
  final double height;

  /// L'host della pagina, ripulito; vuoto per una pagina senza indirizzo.
  final String site;

  /// Se la pagina è in https.
  final bool secure;

  /// Cosa c'è sotto il cursore: `password`, `text`, o null se niente (o un
  /// riquadro di un altro sito, che non si guarda dentro).
  final String? field;

  const RemoteView({
    required this.jpeg,
    required this.width,
    required this.height,
    required this.site,
    required this.secure,
    this.field,
  });
}

/// Perché la pagina non si è potuta vedere o toccare, in parole per la
/// persona. Mai il testo della pagina.
class RemoteBrowserException implements Exception {
  final String message;
  const RemoteBrowserException(this.message);

  @override
  String toString() => message;
}

class RemoteBrowser {
  /// La porta di debug del Chrome di BrainiacPlus.
  final Uri endpoint;

  /// L'indirizzo della scheda dell'agente, per trovarla; null = la prima.
  final String? pageUrl;

  final Duration timeout;

  RemoteBrowser(
    this.endpoint, {
    this.pageUrl,
    this.timeout = kRemoteCallTimeout,
  });

  /// Le schede che c'erano all'inizio: una nuova è una finestra aperta
  /// dall'accesso («Accedi con…»), e si segue quella.
  Set<String>? _known;
  String? _home;
  _CdpPage? _page;
  var _closed = false;

  /// Un'operazione per volta: una foto a metà di un tocco non serve.
  Future<void> _turn = Future.value();

  Future<T> _alone<T>(Future<T> Function() body) {
    final run = _turn.then((_) => body());
    _turn = run.then((_) {}, onError: (_) {});
    return run;
  }

  Future<RemoteView> view() => _alone(() async => _shot(await _current()));

  /// Tocca un punto, in pixel CSS della finestra.
  Future<void> tap(double x, double y) => _alone(() async {
    final page = await _current();
    for (final type in const ['mouseMoved', 'mousePressed', 'mouseReleased']) {
      await page.call('Input.dispatchMouseEvent', {
        'type': type,
        'x': x,
        'y': y,
        if (type != 'mouseMoved') ...{'button': 'left', 'clickCount': 1},
      });
    }
  });

  /// Scrive nel campo col cursore, come una tastiera.
  Future<void> type(String text) => _alone(
    () async => (await _current()).call('Input.insertText', {'text': text}),
  );

  /// Preme un tasto di [kRemoteKeys].
  Future<void> press(String key) => _alone(() async {
    final code = kRemoteKeys[key];
    if (code == null) throw const RemoteBrowserException('Tasto sconosciuto.');
    final page = await _current();
    final common = {
      'key': key,
      'code': key,
      'windowsVirtualKeyCode': code,
      'nativeVirtualKeyCode': code,
    };
    await page.call('Input.dispatchKeyEvent', {
      ...common,
      // Senza il testo, Invio non manda il modulo.
      'type': key == 'Enter' ? 'keyDown' : 'rawKeyDown',
      if (key == 'Enter') 'text': '\r',
    });
    await page.call('Input.dispatchKeyEvent', {...common, 'type': 'keyUp'});
  });

  /// Scorre la pagina di [dy] pixel CSS, col puntatore in mezzo.
  Future<void> scroll(double dy) => _alone(() async {
    final page = await _current();
    final size = await page.viewport();
    await page.call('Input.dispatchMouseEvent', {
      'type': 'mouseWheel',
      'x': size.width / 2,
      'y': size.height / 2,
      'deltaX': 0,
      'deltaY': dy,
    });
  });

  /// La pagina precedente, se c'è.
  Future<void> back() => _alone(() async {
    final page = await _current();
    final history = await page.call('Page.getNavigationHistory');
    final at = history['currentIndex'];
    final entries = history['entries'];
    if (at is! int || at < 1 || entries is! List || at > entries.length) return;
    final entry = entries[at - 1];
    if (entry is Map) {
      await page.call('Page.navigateToHistoryEntry', {'entryId': entry['id']});
    }
  });

  Future<void> close() async {
    _closed = true;
    final page = _page;
    _page = null;
    await page?.close();
  }

  Future<RemoteView> _shot(_CdpPage page) async {
    final size = await page.viewport();
    final longest = size.width > size.height ? size.width : size.height;
    if (longest <= 0) {
      throw const RemoteBrowserException(
        'La finestra del browser è chiusa o ridotta a icona sul computer.',
      );
    }
    List<int>? jpeg;
    // Una pagina piena di foto pesa: la seconda volta più leggera.
    for (final (side, quality) in const [
      (kRemoteViewMaxSide, 62),
      (1000, 40),
    ]) {
      final scale = side / (longest * size.ratio);
      final shot = await page.call('Page.captureScreenshot', {
        'format': 'jpeg',
        'quality': quality,
        if (scale < 1)
          'clip': {
            'x': size.x,
            'y': size.y,
            'width': size.width,
            'height': size.height,
            'scale': scale,
          },
      });
      final data = shot['data'];
      if (data is! String) break;
      final bytes = base64Decode(data);
      if (bytes.length <= kRemoteViewMaxBytes) {
        jpeg = bytes;
        break;
      }
    }
    if (jpeg == null) {
      throw const RemoteBrowserException(
        'Questa pagina non si lascia fotografare: guardala sul computer.',
      );
    }
    // Il tipo del campo e l'indirizzo, letti in un mondo a parte: gli script
    // della pagina non li cambiano.
    final state = await page.isolated(
      '(() => { let e = document.activeElement;'
      ' while (e && e.shadowRoot && e.shadowRoot.activeElement)'
      ' e = e.shadowRoot.activeElement;'
      " const t = e && e.tagName === 'INPUT' ? e.type : null;"
      " const f = t === 'password' ? 'password'"
      " : e && (e.tagName === 'TEXTAREA' || e.isContentEditable ||"
      " (t && !['button','submit','checkbox','radio','file','image','reset',"
      "'range','color','hidden'].includes(t))) ? 'text' : null;"
      ' return JSON.stringify({f, u: location.href}); })()',
    );
    final url = state['u'] is String ? state['u'] as String : '';
    final field = state['f'];
    return RemoteView(
      jpeg: jpeg,
      width: size.width,
      height: size.height,
      site: stripBidi(urlHost(url)),
      secure: url.startsWith('https://'),
      field: field == 'password' || field == 'text' ? field as String : null,
    );
  }

  /// La scheda da mostrare: la finestra aperta dopo l'inizio se ce n'è una,
  /// altrimenti quella dell'agente.
  Future<_CdpPage> _current() async {
    if (_closed) throw const RemoteBrowserException('Il controllo è finito.');
    final list = await fetchChromeTargetList(endpoint);
    final targets = list == null ? const <_Target>[] : _targets(list);
    if (targets.isEmpty) {
      throw const RemoteBrowserException(
        'Il Chrome di BrainiacPlus non risponde: guarda sul computer.',
      );
    }
    final known = _known ??= {for (final t in targets) t.id};
    final home = _home ??=
        (targets.where((t) => t.url == pageUrl).firstOrNull ?? targets.first)
            .id;
    final wanted =
        targets.where((t) => !known.contains(t.id)).firstOrNull ??
        targets.where((t) => t.id == home).firstOrNull ??
        targets.first;
    final open = _page;
    if (open != null && open.id == wanted.id && !open.closed) return open;
    _page = null;
    await open?.close();
    final next = await _CdpPage.connect(endpoint, wanted.id, timeout);
    // Chiuso mentre ci si collegava: niente resta attaccato alla pagina.
    if (_closed) {
      await next.close();
      throw const RemoteBrowserException('Il controllo è finito.');
    }
    return _page = next;
  }
}

typedef _Target = ({String id, String url});

final _targetId = RegExp(r'^[A-Za-z0-9-]{1,64}$');

/// Le schede vere: niente pagine interne di Chrome né delle estensioni.
List<_Target> _targets(String list) {
  final Object? decoded;
  try {
    decoded = jsonDecode(list);
  } on FormatException {
    return const [];
  }
  return [
    if (decoded is List)
      for (final t in decoded)
        if (t is Map && t['type'] == 'page')
          if ((t['id'], t['url']) case (final String id, final String url)
              when _targetId.hasMatch(id) &&
                  !url.startsWith('devtools:') &&
                  !url.startsWith('chrome'))
            (id: id, url: url),
  ];
}

typedef _Viewport = ({
  double x,
  double y,
  double width,
  double height,
  double ratio,
});

/// Un collegamento a una scheda.
class _CdpPage {
  final String id;
  final WebSocket _socket;
  final Duration _timeout;
  final _waiting = <int, Completer<Map<String, dynamic>>>{};
  var _next = 0;
  var closed = false;

  /// Un avviso o una conferma del sito ferma la pagina finché non si chiude.
  var _dialog = false;

  _CdpPage._(this.id, this._socket, this._timeout) {
    _socket.listen(
      _onData,
      onDone: _onDone,
      onError: (_) => _onDone(),
      cancelOnError: true,
    );
  }

  static Future<_CdpPage> connect(
    Uri endpoint,
    String id,
    Duration timeout,
  ) async {
    try {
      final socket = await WebSocket.connect(
        'ws://${endpoint.host}:${endpoint.port}/devtools/page/$id',
      ).timeout(timeout);
      final page = _CdpPage._(id, socket, timeout);
      await page.call('Page.enable');
      // La finestra può stare dietro: il cursore nei campi deve restare vivo.
      await page.call('Emulation.setFocusEmulationEnabled', {'enabled': true});
      return page;
    } on RemoteBrowserException {
      rethrow;
    } on Object {
      throw const RemoteBrowserException(
        'La pagina del computer non si è lasciata aprire: riprova.',
      );
    }
  }

  Future<Map<String, dynamic>> call(
    String method, [
    Map<String, Object?> params = const {},
  ]) async {
    if (_dialog) throw _dialogOpen;
    if (closed) throw _gone;
    final n = ++_next;
    final done = _waiting[n] = Completer<Map<String, dynamic>>();
    _socket.add(jsonEncode({'id': n, 'method': method, 'params': params}));
    try {
      return await done.future.timeout(_timeout);
    } on TimeoutException {
      _waiting.remove(n);
      throw const RemoteBrowserException(
        'La pagina non ha risposto in tempo: forse ha un avviso aperto. '
        'Guarda sul computer.',
      );
    }
  }

  Future<_Viewport> viewport() async {
    final m = await call('Page.getLayoutMetrics');
    double of(Object? map, String key) {
      final v = map is Map ? map[key] : null;
      return v is num && v.isFinite ? v.toDouble() : 0;
    }

    final css = m['cssVisualViewport'];
    final raw = m['visualViewport'];
    final width = of(css, 'clientWidth');
    final device = of(raw, 'clientWidth');
    return (
      x: of(css, 'pageX'),
      y: of(css, 'pageY'),
      width: width,
      height: of(css, 'clientHeight'),
      ratio: width > 0 && device > width ? device / width : 1.0,
    );
  }

  /// Esegue [expression] in un mondo a parte e ne legge il JSON; vuoto se la
  /// pagina non lo permette.
  Future<Map<String, dynamic>> isolated(String expression) async {
    try {
      final tree = await call('Page.getFrameTree');
      final frame = ((tree['frameTree'] as Map?)?['frame'] as Map?)?['id'];
      final world = await call('Page.createIsolatedWorld', {'frameId': frame});
      final r = await call('Runtime.evaluate', {
        'expression': expression,
        'contextId': world['executionContextId'],
        'returnByValue': true,
      });
      final value = (r['result'] as Map?)?['value'];
      final decoded = value is String ? jsonDecode(value) : null;
      return decoded is Map<String, dynamic> ? decoded : const {};
    } on Object {
      return const {};
    }
  }

  Future<void> close() async {
    _onDone();
    try {
      await _socket.close().timeout(const Duration(seconds: 1));
    } on Object {
      // Chrome chiuso: non c'è più niente da lasciare.
    }
  }

  void _onData(Object? data) {
    if (data is! String) return;
    final Object? m;
    try {
      m = jsonDecode(data);
    } on FormatException {
      return;
    }
    if (m is! Map) return;
    switch (m['method']) {
      case 'Page.javascriptDialogOpening':
        _dialog = true;
        for (final c in _takeAll()) {
          c.completeError(_dialogOpen);
        }
      case 'Page.javascriptDialogClosed':
        _dialog = false;
    }
    final done = _waiting.remove(m['id']);
    if (done == null) return;
    final result = m['result'];
    if (m['error'] != null) {
      // Il messaggio di Chrome non serve alla persona.
      done.completeError(
        const RemoteBrowserException('La pagina ha rifiutato l\'azione.'),
      );
    } else {
      done.complete(result is Map<String, dynamic> ? result : const {});
    }
  }

  void _onDone() {
    closed = true;
    for (final c in _takeAll()) {
      c.completeError(_gone);
    }
  }

  List<Completer<Map<String, dynamic>>> _takeAll() {
    final all = [..._waiting.values];
    _waiting.clear();
    return all;
  }

  static const _dialogOpen = RemoteBrowserException(
    'Il sito ha aperto un avviso: chiudilo sul computer, poi riprova.',
  );
  static const _gone = RemoteBrowserException(
    'La pagina si è chiusa: riprova.',
  );
}
