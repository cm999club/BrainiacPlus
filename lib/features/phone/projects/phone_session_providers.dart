import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/window/screen_capture.dart';
import '../../settings/settings_paths.dart';
import '../phone_channel.dart';
import '../phone_pairing_store.dart';
import '../phone_screen_watch.dart';
import '../phone_session_client.dart';
export '../phone_session_client.dart' show LinkRoute;
import '../phone_tool_host.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import '../../../core/services/device_link/relay/relay_address.dart'
    show directLinkLocalPort;
import '../../../core/services/device_link/relay/relay_protocol.dart'
    show RelayEndpoint;
import '../direct/phone_direct_link.dart';

/// Gli strumenti che l'agente del PC ha sul telefono: la cartella privata
/// dell'app e niente altro. Sostituibile nei test.
///
/// Lo schermo che il computer può vedere è quello dell'app (pixel che
/// disegna lei), e ogni fotografia accende il segno in testata.
final phoneToolHostProvider = Provider<PhoneToolHost>(
  (ref) => PhoneToolHost(
    root: () async {
      final docs = await getApplicationDocumentsDirectory();
      return Directory('${docs.path}/brainiac_phone');
    },
    deviceName: () => const PlatformPhoneChannel().deviceName(),
    details: phoneDeviceDetails,
    captureScreen: (width) => captureAppScreen(targetWidth: width),
    onScreenWatched: () => ref.read(phoneScreenWatchProvider.notifier).touch(),
  ),
);

/// L'unica sessione dati del telefono. Sostituibile nei test.
final phoneSessionClientProvider = Provider<PhoneSessionClient>((ref) {
  final client = PhoneSessionClient(l10n: () => ref.read(appL10nProvider))
    // Il desktop può chiedere al telefono (`phone.*`): risponde il gestore.
    ..requestHandler = ref.read(phoneToolHostProvider).handle;
  ref.onDispose(() => unawaited(client.close()));
  // La strada diretta porta la sua offerta dentro questa sessione.
  final direct = PhoneDirectLink(
    signal: (offer) async {
      final answer = (await client.call('p2p.offer', {'sdp': offer}))['sdp'];
      if (answer is! String) throw StateError('risposta senza sdp');
      return answer;
    },
  );
  final localPort = direct.localPort;
  directLinkLocalPort = localPort;
  ref.onDispose(() {
    if (directLinkLocalPort == localPort) directLinkLocalPort = null;
    unawaited(direct.close());
  });
  return client;
});

/// Dove il telefono ricorda il suo collegamento. Sostituibile nei test.
final phonePairingStoreProvider = Provider<PhonePairingStore>(
  (_) => PhonePairingStore(),
);

/// Lo stato del collegamento dati col computer, per la scheda Progetti.
class PhoneLinkState {
  /// Il collegamento ricordato; null finché non è letto o se non c'è.
  final SavedPairing? pairing;

  /// Il collegamento è stato letto (anche se vuoto).
  final bool loaded;
  final bool connected;
  final bool connecting;

  /// Perché non è collegato, detto per una persona.
  final String? reason;

  /// La strada che sta provando adesso (con [connecting]), o quella della
  /// sessione aperta (con [connected]).
  final LinkRoute? route;

  /// Le strade del giro di tentativi, nell'ordine.
  final List<LinkRoute> routes;

  /// Quando riprova da solo; null se non riproverà (o sta già provando).
  final DateTime? retryAt;

  /// Collegato, e il telefono sta ancora prendendo i dati del computer.
  final bool syncing;

  const PhoneLinkState({
    this.pairing,
    this.loaded = false,
    this.connected = false,
    this.connecting = false,
    this.reason,
    this.route,
    this.routes = const [],
    this.retryAt,
    this.syncing = false,
  });

  /// C'è una chiave con cui presentarsi: il telefono è collegato a un
  /// computer (non importa se adesso risponde).
  bool get paired => pairing?.hasToken ?? false;

  PhoneLinkState copyWith({
    SavedPairing? pairing,
    bool? loaded,
    bool? connected,
    bool? connecting,
    String? reason,
    bool clearReason = false,
    LinkRoute? route,
    bool clearRoute = false,
    List<LinkRoute>? routes,
    DateTime? retryAt,
    bool clearRetryAt = false,
    bool? syncing,
  }) => PhoneLinkState(
    pairing: pairing ?? this.pairing,
    loaded: loaded ?? this.loaded,
    connected: connected ?? this.connected,
    connecting: connecting ?? this.connecting,
    reason: clearReason ? null : (reason ?? this.reason),
    route: clearRoute ? null : (route ?? this.route),
    routes: routes ?? this.routes,
    retryAt: clearRetryAt ? null : (retryAt ?? this.retryAt),
    syncing: syncing ?? this.syncing,
  );
}

/// Tiene aperta la sessione dati con il computer del collegamento
/// ricordato. La chiave va solo agli indirizzi del computer che l'ha data
/// (`tokenHosts`), come per l'audio.
class PhoneLinkController extends StateNotifier<PhoneLinkState> {
  PhoneLinkController(
    this._client,
    this._store, {
    AppLocalizations Function()? l10n,
    this.syncTimeout = const Duration(seconds: 8),
  }) : _l10n = l10n,
       super(const PhoneLinkState()) {
    _reasonSubscription = _client.reasons.listen((reason) {
      if (!mounted || state.connected || reason == null) return;
      state = state.copyWith(reason: reason);
    });
    _progressSubscription = _client.progress.listen((p) {
      if (!mounted || state.connected) return;
      state = state.copyWith(
        connecting: p.trying,
        route: p.route,
        clearRoute: p.route == null,
        routes: p.routes.isEmpty ? null : p.routes,
        retryAt: p.retryAt,
        clearRetryAt: p.retryAt == null,
      );
    });
    _subscription = _client.connected.listen((up) {
      if (!mounted) return;
      state = state.copyWith(
        connected: up,
        connecting: up ? false : state.connecting,
        clearReason: up,
        reason: up ? null : (_client.refusalReason ?? state.reason),
        route: up ? _client.connectedRoute : null,
        clearRoute: !up,
        clearRetryAt: true,
        syncing: up,
      );
      if (up) {
        _startSync();
      } else {
        _syncTimer?.cancel();
      }
    });
  }

  StreamSubscription<LinkProgress>? _progressSubscription;
  Timer? _syncTimer;
  var _routesSynced = false;
  var _dataSynced = false;

  /// Collegato: il telefono chiede le strade al computer e la Home legge il
  /// suo stato. Finché non hanno finito tutte e due, «Sincronizzo…»; dopo
  /// [syncTimeout] smette comunque, anche se la Home non è aperta.
  void _startSync() {
    _routesSynced = false;
    _dataSynced = false;
    _syncTimer?.cancel();
    _syncTimer = Timer(syncTimeout, _endSync);
    unawaited(
      syncRoutes().whenComplete(() {
        _routesSynced = true;
        if (_dataSynced) _endSync();
      }),
    );
  }

  /// Quanto al massimo dura «Sincronizzo…» dopo il collegamento.
  final Duration syncTimeout;

  /// La Home ha letto lo stato del computer dopo il collegamento.
  void markSynced() {
    if (!state.syncing) return;
    _dataSynced = true;
    if (_routesSynced) _endSync();
  }

  void _endSync() {
    _syncTimer?.cancel();
    if (mounted && state.syncing) state = state.copyWith(syncing: false);
  }

  final AppLocalizations Function()? _l10n;
  AppLocalizations get _t => _l10n?.call() ?? italianL10n;

  final PhoneSessionClient _client;
  final PhonePairingStore _store;
  StreamSubscription<bool>? _subscription;
  StreamSubscription<String?>? _reasonSubscription;
  String? _signature;

  PhoneSessionClient get client => _client;

  /// Rilegge il collegamento ricordato e, se c'è una chiave, apre la
  /// sessione (o la riapre se il collegamento è cambiato).
  Future<void> refresh() async {
    final pairing = await _store.load();
    if (!mounted) return;
    if (pairing == null || !pairing.hasToken) {
      _signature = null;
      state = PhoneLinkState(
        pairing: pairing,
        loaded: true,
        reason: pairing == null ? null : _t.pspLinkFirst,
      );
      return;
    }
    final targets = _targetsOf(pairing);
    state = state.copyWith(pairing: pairing, loaded: true);
    if (targets.isEmpty) {
      state = state.copyWith(
        connecting: false,
        reason: _t.pspOtherPc(kSettingsLinkPhone),
      );
      return;
    }
    final signature = _signatureOf(pairing, targets);
    if (signature == _signature && (state.connected || state.connecting)) {
      return;
    }
    _signature = signature;
    await _open(pairing, targets);
  }

  /// Chiede al computer le sue strade (`link.info`) e, se il punto
  /// d'incontro è cambiato, lo ricorda: un telefono collegato prima del
  /// punto d'incontro, o un computer che l'ha acceso dopo, lo imparano così
  /// alla prima sessione in casa, senza un QR nuovo. La sessione aperta non
  /// si riapre: le strade nuove servono la prossima volta.
  Future<void> syncRoutes() async {
    final Map<String, Object?> info;
    try {
      info = await _client.call('link.info');
    } catch (_) {
      // Un computer di prima non conosce `link.info` (o la sessione è
      // caduta): resta tutto com'è.
      return;
    }
    final relay = switch (info['relay']) {
      final Map r => RelayEndpoint.tryParse(
        r['base']?.toString(),
        r['room']?.toString(),
      ),
      _ => null,
    };
    // Una risposta senza la chiave `relay` non dice niente: non si toglie.
    if (!info.containsKey('relay')) return;
    final pairing = await _store.load();
    if (!mounted || pairing == null || !pairing.hasToken) return;
    if (pairing.relay == relay) return;
    final next = pairing.withRelay(relay);
    if (identical(next, pairing)) return;
    // Solo se nel frattempo il collegamento è ancora lo stesso.
    final again = await _store.load();
    if (!mounted ||
        again?.token != pairing.token ||
        again?.fingerprint != pairing.fingerprint) {
      return;
    }
    await _store.save(next);
    if (!mounted) return;
    _signature = _signatureOf(next, _targetsOf(next));
    state = state.copyWith(pairing: next);
  }

  static List<({String host, int port})> _targetsOf(SavedPairing pairing) => [
    (host: pairing.host, port: pairing.port),
    for (final c in pairing.candidates) c,
  ].where((t) => pairing.tokenHosts.contains('${t.host}:${t.port}')).toList();

  static String _signatureOf(
    SavedPairing pairing,
    List<({String host, int port})> targets,
  ) =>
      '${pairing.deviceId}|${pairing.token}|${pairing.fingerprint}|'
      '${targets.map((t) => '${t.host}:${t.port}').join(',')}';

  /// Dimentica il computer: chiave e indirizzi via dal telefono, sessione
  /// chiusa. Il collegamento sul computer resta finché non lo si scollega lì.
  Future<void> forget() async {
    _signature = null;
    // G1: disconnect() fa il suo lavoro prima del primo await (cancella la
    // riprova, avanza il numero di tentativo, chiude il socket): nessun tentativo
    // parte o finisce dopo questa riga, mentre lo store scrive.
    final closing = _client.disconnect();
    await _store.clear();
    await closing;
    if (!mounted) return;
    state = const PhoneLinkState(loaded: true);
  }

  /// Riprova adesso, senza aspettare l'attesa crescente.
  Future<void> retryNow() async {
    _signature = null;
    await refresh();
  }

  Future<void> _open(
    SavedPairing pairing,
    List<({String host, int port})> targets,
  ) async {
    state = state.copyWith(
      connecting: true,
      clearReason: true,
      clearRetryAt: true,
    );
    final ok = await _client.connect(
      host: targets.first.host,
      port: targets.first.port,
      alternates: targets.skip(1).toList(),
      deviceId: pairing.deviceId!,
      token: pairing.token!,
      fingerprint: pairing.fingerprint,
    );
    if (!mounted) return;
    state = state.copyWith(
      connected: ok,
      // Un no che riprova da solo resta «sto provando» solo durante il giro:
      // fra un giro e l'altro lo dice [retryAt].
      connecting: false,
      reason: ok ? null : _client.refusalReason,
      clearReason: ok,
    );
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _reasonSubscription?.cancel();
    _progressSubscription?.cancel();
    _syncTimer?.cancel();
    super.dispose();
  }
}

final phoneLinkProvider =
    StateNotifierProvider<PhoneLinkController, PhoneLinkState>(
      (ref) => PhoneLinkController(
        ref.watch(phoneSessionClientProvider),
        ref.watch(phonePairingStoreProvider),
        l10n: () => ref.read(appL10nProvider),
      ),
    );

/// Dove lavora l'agente, visto dal telefono: `pc` o l'id di un dispositivo
/// (anche di un altro telefono); null finché il computer non l'ha detto.
/// Condiviso col PC: lo cambia chi vuole, lo vedono entrambi.
class PhoneTargetController extends StateNotifier<String?> {
  PhoneTargetController(this._client) : super(null) {
    _events = _client.events.listen((e) {
      if (e.event == 'target.changed' && mounted) {
        state = e.data['target']?.toString();
      }
    });
  }

  final PhoneSessionClient _client;
  StreamSubscription<PhoneEvent>? _events;

  Future<void> refresh() async {
    try {
      final result = await _client.call('target.get');
      if (mounted) state = result['target']?.toString();
    } on PhoneApiException {
      // Il computer non risponde: il selettore resta com'era (o nascosto).
    }
  }

  /// Chiede al computer di cambiare il bersaglio. Torna il motivo del no,
  /// o null se è andata.
  Future<String?> select(String target) async {
    try {
      final result = await _client.call('target.set', {'target': target});
      if (mounted) state = result['target']?.toString() ?? target;
      return null;
    } on PhoneApiException catch (e) {
      return e.reason;
    }
  }

  @override
  void dispose() {
    _events?.cancel();
    super.dispose();
  }
}

final phoneTargetProvider =
    StateNotifierProvider<PhoneTargetController, String?>((ref) {
      final controller = PhoneTargetController(
        ref.watch(phoneSessionClientProvider),
      );
      ref.listen(phoneLinkProvider.select((s) => s.connected), (_, up) {
        if (up) unawaited(controller.refresh());
      }, fireImmediately: true);
      return controller;
    });
