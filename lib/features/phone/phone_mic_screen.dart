import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/audio_handshake.dart';
import '../../core/services/device_link/relay/relay_address.dart';
import '../../core/services/device_link/relay/relay_protocol.dart';
import '../../core/services/device_pairing.dart';
import '../../core/services/pairing_link.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/brand.dart';
import '../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../dashboard/widgets/hud/hud_contrast.dart';
import '../dashboard/widgets/hud/hud_theme.dart';
import 'android_mic_source.dart';
import 'conversation_log.dart';
import 'phone_audio_sender.dart';
import 'phone_channel.dart';
import 'phone_pairing_store.dart';
import 'phone_privacy.dart';
import 'phone_screen_watch.dart';
import 'phone_run_notice.dart';
import 'phone_share.dart';
import 'automations/phone_automations_tab.dart';
import 'update/phone_update_card.dart';
import 'projects/phone_session_providers.dart';
import 'widgets/phone_link_hero.dart';
import 'machine/phone_machine_tab.dart';
import 'home/phone_home_dashboard.dart';
import 'projects/phone_projects_tab.dart';
import '../../core/window/page_title.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import '../settings/settings_paths.dart';

/// The phone as a microphone for the desktop.
///
/// One job, one screen. Everything that could be ambiguous about an open
/// microphone is said out loud: whether it is transmitting, to whom, and why
/// it stopped when it stops. Scanning the desktop's QR with the system
/// camera opens this screen with everything already filled in.
/// Reads «host», «host:port», «[::1]:port» or a bare IPv6 address.
/// Splitting on every «:» cut an IPv6 address at its first group.
({String host, int port}) parseHostPort(String raw, {int fallback = 9465}) {
  final text = raw.trim();
  if (text.startsWith('[')) {
    final close = text.indexOf(']');
    if (close > 0) {
      final rest = text.substring(close + 1);
      return (
        host: text.substring(1, close),
        port: rest.startsWith(':')
            ? int.tryParse(rest.substring(1)) ?? fallback
            : fallback,
      );
    }
  }
  final colons = ':'.allMatches(text).length;
  if (colons == 1) {
    final at = text.indexOf(':');
    return (
      host: text.substring(0, at),
      port: int.tryParse(text.substring(at + 1)) ?? fallback,
    );
  }
  // Nessuna porta, oppure IPv6 nudo: tutto è l'host.
  return (host: text, port: fallback);
}

/// Il contrario di [parseHostPort]: un IPv6 va fra parentesi. Scritto
/// nudo, «2001:db8::10:9465» si rileggeva come l'host 2001:db8::10:9465
/// sulla porta di default, un altro indirizzo della stessa rete.
String formatHostPort(String host, int port) => isRelayMarker(host, port)
    ? 'punto d\'incontro'
    : isDirectMarker(host, port)
    ? 'collegamento diretto'
    : host.contains(':')
    ? '[$host]:$port'
    : '$host:$port';

/// Da dove passa l'audio, detto senza promettere più del vero. Cifrato in
/// entrambi i casi: il TLS è fissato sull'impronta del QR, non sulla rete.
String routeDescription(String host, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  return isTailnetAddress(host) ? t.pmRouteTailnet : t.pmRouteHome;
}

class PhoneMicScreen extends ConsumerStatefulWidget {
  /// Injectable for widget tests; real ones talk to Android.
  final PhoneAudioSender? sender;
  final PhoneChannel? channel;

  /// Apre direttamente la vista conversazione (non il cruscotto Home): per i test
  /// e per chi arriva da un link di pairing.
  final bool startInVoice;

  const PhoneMicScreen({
    super.key,
    this.sender,
    this.channel,
    this.startInVoice = false,
  });

  @override
  ConsumerState<PhoneMicScreen> createState() => _PhoneMicScreenState();
}

class _PhoneMicScreenState extends ConsumerState<PhoneMicScreen> {
  final _host = TextEditingController();
  final _code = TextEditingController();
  final _name = TextEditingController(text: 'telefono');

  late final PhoneAudioSender _sender =
      widget.sender ??
      PhoneAudioSender(
        source: AndroidMicSource(),
        l10n: () => ref.read(appL10nProvider),
      );
  late final PhoneChannel _channel =
      widget.channel ?? const PlatformPhoneChannel();
  final _store = PhonePairingStore();

  StreamSubscription<String>? _links;
  StreamSubscription<Map<String, dynamic>>? _coreEvents;

  var _state = SendingState.idle;

  /// La vista conversazione della scheda Home. Senza, la Home è il cruscotto e
  /// il microfono sta nella finestra che il pulsante in basso apre.
  late var _voiceView = widget.startInVoice;
  var _busy = false;

  /// La scheda aperta: 0 Home, 1 Progetti. La seconda si costruisce al
  /// primo tocco, e da lì resta: una sessione col computer che nessuno ha
  /// chiesto non deve nascere all'avvio.
  var _tab = 0;
  var _projectsOpened = false;
  var _machineOpened = false;
  var _automationsOpened = false;

  /// Con un telefono già collegato i campi di appaiamento stanno fuori
  /// mano; «Cambia collegamento» li riporta.
  var _fieldsOpen = false;
  // «Dimentica» in corso (FORGET-RACE): blocca ogni avvio fino alla fine.
  bool _forgetting = false;

  /// Set by «Annulla»: the address loop stops at the next step.
  var _connectCancelled = false;

  /// Riconnessione da sola dopo un collegamento perso (desktop riavviato,
  /// rete cambiata): 1, 2, 4… fino a 30 s tra un tentativo e l'altro, per
  /// al massimo [_maxRetries] tentativi. Qualunque tocco dell'utente la
  /// ferma: la sua scelta vince sempre.
  Timer? _retryTimer;
  var _retryDelay = const Duration(seconds: 1);
  var _retries = 0;
  var _autoRetry = false;
  static const _maxRetries = 20;

  /// Un link arrivato da fuori (Fotocamera, pagina web, altra app) che
  /// nessuno ha ancora confermato col tocco: chiunque può pubblicare un
  /// `brainiacplus://` che punta al proprio computer. Riscrive solo i campi
  /// in vista; impronta, altri indirizzi e codice v1 restano qui, fuori da
  /// ciò che decide dove va l'appaiamento e da ciò che si salva, finché il
  /// tocco non li conferma (vedi [_confirmFields]).
  PairingLink? _pendingLink;

  bool get _linkUnconfirmed => _pendingLink != null;

  /// Da solo si ritenta solo con la chiave di questo telefono, verso il
  /// computer che l'ha data, e mai su campi che un link ha riscritto senza
  /// un tocco: appaiarsi, spendere un invito, cambiare computer sono scelte.
  bool get _canRetryAlone => _token != null && !_linkUnconfirmed;

  /// Una volta parlato, la conversazione resta: fermarsi non deve buttare
  /// fuori dalla chat verso i campi di appaiamento.
  var _everStreamed = false;
  var _scanning = false;

  /// Perché l'ultima scansione non è andata, detto per una persona.
  String? _scanIssue;

  /// Gli altri indirizzi dello stesso computer, dal QR: si provano in
  /// ordine finché uno risponde.
  List<({String host, int port})> _candidates = const [];

  /// Il punto d'incontro del computer, dal QR: viaggia coi [_candidates]
  /// (che ne portano il segnaposto) e si salva con loro.
  RelayEndpoint? _relay;

  /// La chiave di questo telefono, data dal desktop in cambio dell'invito
  /// del QR. Con questa il campo «Codice» resta vuoto: serve solo a un
  /// invito nuovo.
  String? _deviceId;
  String? _token;

  /// Dove il token può andare: gli indirizzi del computer che l'ha dato.
  List<String> _tokenHosts = const [];

  /// L'impronta del certificato di quel computer: senza la stessa, niente
  /// collegamento (il TLS si rompe prima che il token parta).
  String? _fingerprint;

  /// Il link confermato da un tocco e non ancora speso, con ciò che i suoi
  /// campi nascosti hanno sostituito: impronta, altri indirizzi e codice v1
  /// del link valgono solo finché i campi in vista sono ancora i suoi (vedi
  /// [_confirmFields]).
  ({
    PairingLink link,
    List<({String host, int port})> candidates,
    RelayEndpoint? relay,
    String? legacyCode,
  })?
  _adopted;

  /// L'impronta arrivata col link confermato, per appaiarsi a quel computer.
  String? get _linkFingerprint => _adopted?.link.fingerprint;

  /// Il codice v1 ricordato da prima dell'aggiornamento. Non si trasmette: il
  /// desktop rifiuta ogni handshake v1 (wrongCode). Serve solo a riconoscere
  /// un vecchio appaiamento, così un codice così nel campo non è un invito.
  String? _legacyCode;

  /// La metà di ritorno: cosa fa e dice il Core, arrivato sul socket.
  String? _coreState;
  final _conversation = ConversationLog();

  /// La risposta letta ad alta voce dal telefono. Acceso di default: parlare
  /// da un'altra stanza è il motivo per cui questa schermata esiste.
  var _speakReplies = true;

  /// Which spoken reply is the current one.
  var _speechSeq = 0;

  // Tornata in primo piano l'app, un collegamento caduto riparte subito, senza
  // aspettare l'attesa che stava facendo.
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _onResume);
    _sender.states.listen((s) {
      if (mounted) {
        setState(() {
          _state = s;
          if (s == SendingState.streaming) _everStreamed = true;
        });
      }
      if (s == SendingState.streaming) {
        _cancelRetry();
      } else if (s == SendingState.refused &&
          _sender.refusalReason == _sender.lostLinkText &&
          _canRetryAlone) {
        _autoRetry = true;
        _retries = 0;
        _retryDelay = const Duration(seconds: 1);
        _scheduleRetry();
      }
      // Un microfono in servizio non lascia spegnere lo schermo; quando
      // smette, restituisce al sistema il suo risparmio.
      unawaited(
        _channel.keepScreenOn(s == SendingState.streaming).catchError((_) {}),
      );
    });
    _coreEvents = _sender.events.listen(_onCoreEvent);
    // Il suggerimento sul QR compare solo a campi vuoti, quindi il build
    // dipende dal testo: senza listener resterebbe lì anche mentre scrivi.
    _host.addListener(_onFieldsChanged);
    _code.addListener(_onFieldsChanged);
    unawaited(_bootstrap());
    // Il primo schermo legge il collegamento: un telefono abbinato apre la
    // sessione da sé, così Home mostra il cruscotto e non è vuota all'avvio.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(ref.read(phoneLinkProvider.notifier).refresh());
    });
  }

  void _onFieldsChanged() {
    if (mounted) setState(() {});
  }

  /// Fills what the shell already knows: the phone's own name, and the deep
  /// link if the app was opened from the desktop's QR.
  Future<void> _bootstrap() async {
    try {
      final model = await _channel.deviceName();
      // Solo se l'utente non ha già scritto qualcosa di suo: il default non
      // sovrascrive mai una scelta.
      if (model != null &&
          model.trim().isNotEmpty &&
          mounted &&
          _name.text == 'telefono') {
        _name.text = model.trim();
      }

      // L'ordine è una gerarchia: prima ciò che il telefono ricorda, sopra
      // ciò che arriva adesso dal QR — il deep link è sempre più fresco.
      final saved = await _store.load();
      if (saved != null && mounted && _host.text.isEmpty) {
        setState(() {
          _host.text = formatHostPort(saved.host, saved.port);
          if (saved.hasToken) {
            _deviceId = saved.deviceId;
            _token = saved.token;
            _tokenHosts = saved.tokenHosts;
            _fingerprint = saved.fingerprint;
          } else {
            _legacyCode = normalizePairingCode(saved.code);
            _code.text = formatPairingCode(saved.code);
          }
          if (saved.name.isNotEmpty) _name.text = saved.name;
          _candidates = saved.candidates;
          _relay = saved.relay;
        });
      }

      // Un link arrivato da fuori (Fotocamera, pagina web, altra app)
      // compila i campi ma non parte da solo: chiunque può pubblicare un
      // `brainiacplus://` che punta al proprio computer.
      final launch = await _channel.takeLink();
      if (launch != null) _applyLink(launch, connect: false);

      _links = _channel.links.listen((raw) => _applyLink(raw, connect: false));
    } catch (_) {
      // Niente shell Android sotto (test, desktop): i campi restano manuali.
    }
  }

  /// Scanner dentro l'app: la UI la fornisce Play Services, l'app non tocca
  /// mai la fotocamera direttamente e non chiede permessi.
  Future<void> _scanQr() async {
    setState(() {
      _scanning = true;
      _scanIssue = null;
    });
    try {
      final raw = await _channel.scanQr();
      if (raw == null) return; // l'utente è tornato indietro: nessun dramma
      if (parsePairingLink(raw) == null) {
        setState(() => _scanIssue = context.l10n.pmNotOurQr);
        return;
      }
      _applyLink(raw);
    } on PlatformException catch (e) {
      setState(
        () => _scanIssue = switch (e.code) {
          'no_camera_permission' => context.l10n.pmNoCameraPerm,
          'no_camera' => context.l10n.pmCameraBusy,
          _ => context.l10n.pmQrUnreadable,
        },
      );
    } catch (_) {
      setState(() => _scanIssue = context.l10n.pmScannerFailed);
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  void _onCoreEvent(Map<String, dynamic> event) {
    if (!mounted) return;
    switch (event['type']) {
      case 'state':
        setState(() => _coreState = event['value']?.toString());
      case 'heard':
        setState(() => _conversation.heard(event['text']?.toString() ?? ''));
      case 'reply':
        final text = event['text']?.toString() ?? '';
        setState(() => _conversation.reply(text));
        if (_speakReplies && text.isNotEmpty) {
          // Best-effort: senza motore TTS la risposta resta scritta.
          // Sordo per la durata stimata (tetto di sicurezza), poi riaperto
          // quando Android dice che la frase è finita — più la coda d'eco
          // della stanza. Solo l'ultima frase decide: quella precedente,
          // interrotta dalla nuova, non deve riaprire il microfono.
          final seq = ++_speechSeq;
          _sender.muteFor(estimatePhoneSpeech(text));
          unawaited(
            _channel.speak(text).catchError((_) {}).whenComplete(() {
              if (seq == _speechSeq) _sender.muteFor(speechEchoTail);
            }),
          );
        }
    }
  }

  void _applyLink(String raw, {bool connect = true}) {
    final link = parsePairingLink(raw);
    if (link == null || !mounted) return;
    // Mentre trasmette i campi sono disabilitati e devono restare veri:
    // un link che arriva ora non deve riscriverli sotto la trasmissione.
    if (_state == SendingState.streaming) return;
    if (!connect) {
      // Niente di automatico sopravvive a campi riscritti da fuori: il
      // prossimo tentativo da solo si appaiava a quel computer, salvava la
      // sua chiave al posto della vera e gli apriva il microfono.
      _cancelRetry();
    }
    // Un link nuovo, scansionato o arrivato ad app aperta, mentre si appaia: il
    // tentativo in corso è del link vecchio, e i suoi altri indirizzi non si
    // provano più. Vale anche per il QR letto dall'app (connect: true).
    if (_busy) unawaited(_cancelConnect());
    setState(() {
      _host.text = _linkHostText(link);
      // v2: l'invito monouso, da scambiare col token; v1: il codice di un
      // desktop di prima.
      _code.text = formatPairingCode(link.invite ?? link.code);
      if (connect) {
        _pendingLink = null;
        _adoptLink(link);
      } else {
        _pendingLink = link;
        // Il tocco che conferma deve vedere cosa conferma: i campi, non la
        // conversazione con «Riprendi» sopra campi cambiati di nascosto.
        _everStreamed = false;
      }
    });
    // Scansionare il QR dallo scanner dell'app È l'intento di collegarsi:
    // chiedere anche di premere «Trasmetti» era un tocco di troppo. Un link
    // arrivato da fuori no: lì decide il tocco, e il tocco deve vedere i campi
    // con l'avviso: si apre la vista conversazione.
    if (connect && !_busy) unawaited(_toggle());
    if (!connect && mounted) _openVoice();
  }

  String _linkHostText(PairingLink link) =>
      formatHostPort(link.host, link.port);

  /// Ciò che un link porta oltre ai campi in vista. Sopra un altro link
  /// non ancora speso, ciò che c'era prima resta quello di prima del primo.
  void _adoptLink(PairingLink link) {
    _dropAdoptedLink();
    _adopted = (
      link: link,
      candidates: _candidates,
      relay: _relay,
      legacyCode: _legacyCode,
    );
    if (!link.isV2) _legacyCode = normalizePairingCode(link.code);
    _candidates = link.candidates;
    _relay = link.relay;
    // Il ponte serve già al primo tocco, prima di salvare: punta alla
    // stanza di questo link.
    if (link.relay != null) PhoneRelay.instance.endpoint = link.relay;
  }

  /// Il link non conta più: impronta, altri indirizzi e codice v1 tornano
  /// quelli di prima di lui.
  void _dropAdoptedLink() {
    final adopted = _adopted;
    if (adopted == null) return;
    _candidates = adopted.candidates;
    _relay = adopted.relay;
    PhoneRelay.instance.endpoint = adopted.relay;
    _legacyCode = adopted.legacyCode;
    _adopted = null;
  }

  /// Le strade ricordate di questo stesso computer (stesso token e stessa
  /// impronta) prendono il posto di quelle in memoria. Un link armato in
  /// attesa del tocco resta com'è: è lui che decide quel tocco.
  void _adoptRoutes(SavedPairing saved) {
    if (!mounted || _adopted != null || _pendingLink != null) return;
    if (!saved.hasToken ||
        saved.token != _token ||
        saved.fingerprint != _fingerprint) {
      return;
    }
    if (saved.relay == _relay &&
        _sameList(saved.tokenHosts, _tokenHosts) &&
        saved.candidates.length == _candidates.length) {
      return;
    }
    setState(() {
      _candidates = saved.candidates;
      _relay = saved.relay;
      _tokenHosts = saved.tokenHosts;
    });
  }

  static bool _sameList(List<String> a, List<String> b) =>
      a.length == b.length && a.indexed.every((e) => b[e.$1] == e.$2);

  /// Il link ha fatto il suo lavoro: la chiave (o il codice v1) è di questo
  /// telefono, i suoi indirizzi sono quelli ricordati. Da qui vale ciò che
  /// si è salvato, come a un riavvio: la sua impronta non accompagna più
  /// un invito scritto a mano.
  void _spendLink() => _adopted = null;

  /// Il tocco conferma i campi così come si vedono. Ancora quelli scritti
  /// dal link: conferma il link intero. Corretti a mano: il link non conta
  /// più, e la sua impronta e i suoi altri indirizzi non portano altrove
  /// ciò che è stato scritto (l'invito vero, preso dal proprio computer,
  /// finiva al computer del link). A ogni tocco, non solo al primo: un link
  /// confermato e rifiutato, poi corretto a mano, portava ancora l'invito
  /// vero al computer del link, sotto campi che mostravano solo il proprio.
  void _confirmFields() {
    final pending = _pendingLink;
    if (pending != null) {
      if (_fieldsShow(pending)) _adoptLink(pending);
      setState(() => _pendingLink = null);
    }
    final adopted = _adopted;
    if (adopted != null && !_fieldsShow(adopted.link)) _dropAdoptedLink();
  }

  bool _fieldsShow(PairingLink link) =>
      _host.text.trim() == _linkHostText(link) &&
      normalizePairingCode(_code.text) ==
          normalizePairingCode(link.invite ?? link.code);

  /// Gli indirizzi che il tocco proverebbe oltre a quello nel campo: il
  /// link li porta senza mostrarli (`alt=`), e un tocco conferma solo ciò
  /// che vede. Nessuno se i campi sono stati corretti: il link non conta più.
  String get _pendingLinkOtherAddresses {
    final link = _pendingLink;
    if (link == null || !_fieldsShow(link)) return '';
    final others = [
      for (final c in link.candidates.skip(1)) formatHostPort(c.host, c.port),
    ];
    return others.isEmpty
        ? ''
        : context.l10n.pmOtherAddresses(others.join(', '));
  }

  void _onResume() {
    final link = ref.read(phoneLinkProvider);
    if (link.paired && !link.connected && !link.connecting) {
      unawaited(ref.read(phoneLinkProvider.notifier).retryNow());
    }
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    _retryTimer?.cancel();
    _links?.cancel();
    _coreEvents?.cancel();
    unawaited(_channel.stopSpeak().catchError((_) {}));
    _sender.dispose();
    _host.dispose();
    _code.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _cancelConnect() async {
    _connectCancelled = true;
    _cancelRetry();
    try {
      // V3: un cancel che non torna mai non tiene «Dimentica» in corso per sempre.
      await _sender.cancel().timeout(
        const Duration(seconds: 5),
        onTimeout: () {},
      );
    } catch (_) {
      // Un annullamento che fallisce non lascia «Annulla» acceso: il tentativo
      // si ferma comunque, col flag qui sopra.
    }
  }

  void _cancelRetry() {
    _autoRetry = false;
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  void _scheduleRetry() {
    _retryTimer?.cancel();
    if (!_autoRetry || _retries >= _maxRetries) {
      _autoRetry = false;
      if (mounted) setState(() {});
      return;
    }
    _retryTimer = Timer(_retryDelay, () async {
      if (!mounted || !_autoRetry || _busy) return;
      _retries++;
      final next = _retryDelay * 2;
      _retryDelay = next > const Duration(seconds: 30)
          ? const Duration(seconds: 30)
          : next;
      await _toggle(auto: true);
      if (mounted && _autoRetry && _state != SendingState.streaming) {
        _scheduleRetry();
      }
    });
    if (mounted) setState(() {});
  }

  /// Cosa dire sotto lo stato: il motivo, e se sto riprovando da solo.
  String? get _statusReason {
    final reason = _sender.refusalReason;
    if (!_autoRetry || reason == null) return reason;
    return context.l10n.pmRetrying(reason);
  }

  Future<void> _toggle({bool auto = false}) async {
    // Un «Dimentica» è in corso: nessun trasmettitore parte col token che sta per
    // sparire (FORGET-RACE).
    if (_forgetting) return;
    // Un tentativo è già in corso: il tocco (o un giro automatico) non ne apre
    // un secondo sopra. «Annulla» passa da _cancelConnect.
    if (_busy) return;
    if (!auto) {
      _cancelRetry();
      _confirmFields();
    } else if (!_canRetryAlone) {
      _cancelRetry();
      return;
    }
    if (_state == SendingState.streaming) {
      await _sender.stop();
      return;
    }
    _connectCancelled = false;
    setState(() => _busy = true);
    final (:host, :port) = parseHostPort(_host.text);
    final name = _name.text.trim().isEmpty ? 'telefono' : _name.text.trim();

    // Il computer può avere più indirizzi (tailnet e rete di casa): si
    // provano in ordine finché uno risponde, invece di lasciare a piedi chi
    // non è sulla stessa strada.
    var tries = <({String host, int port})>[
      (host: host, port: port),
      for (final c in _candidates)
        if (c.host != host || c.port != port) c,
    ];
    final typed = normalizePairingCode(_code.text);

    // Memorizzato al tentativo, non al successo: se il desktop stasera è
    // spento, domani i campi devono comunque farsi trovare pieni. L'invito
    // no: è monouso, ricordarlo non servirebbe a niente.
    // Un indirizzo di un altro computer (un QR nuovo, mentre questo telefono
    // ha il token di quello di prima) non prende il posto di quello che ha il
    // token: se il tentativo fallisce, al prossimo avvio il telefono deve
    // ritrovare il suo. Senza token non c'è ancora un computer da proteggere.
    final ownAddress = _token == null || _tokenHosts.contains('$host:$port');
    if (host.isNotEmpty && ownAddress) await _remember(host, port, name);
    if (_stopIfCancelled()) return;

    // Un codice nuovo nel campo è un invito: prima si scambia col token.
    // Solo a un tocco: da solo non si spende un invito e non si cambia la
    // chiave di questo telefono.
    if (!auto && typed.isNotEmpty && typed != _legacyCode) {
      final answered = await _pairOver(tries, typed, name);
      if (answered == null) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      if (_stopIfCancelled()) return;
      // L'indirizzo che ha appena risposto va per primo: nello stesso tocco
      // la trasmissione non riaspetta quelli che non rispondono (fino a
      // 5 s l'uno).
      tries = [
        answered,
        for (final t in tries)
          if (t != answered) t,
      ];
    } else if (!auto && _token == null && _legacyCode == null) {
      // Premuto senza niente con cui presentarsi: lo si dice qui, invece di
      // far rispondere al desktop «codice non valido».
      if (mounted) {
        setState(() {
          _busy = false;
          _scanIssue = context.l10n.pmNoCode(context.l10n.spLinkPhone);
        });
      }
      return;
    }

    var presented = false;
    var connected = false;
    final round = _AddressRound();
    for (final target in tries) {
      // Il token va solo al computer che l'ha dato. Altrove non si presenta
      // niente: senza token il telefono va ricollegato col QR.
      final trusted = _tokenHosts.contains('${target.host}:${target.port}');
      final token = trusted ? _token : null;
      // Da solo, solo la chiave verso il computer che l'ha data: mai un
      // codice o un indirizzo arrivati senza un tocco.
      if (auto && token == null) continue;
      // Con un token, gli altri indirizzi non ricevono niente: si saltano.
      if (token == null && _token != null) continue;
      presented = true;
      final ok = await _sender.start(
        host: target.host,
        port: target.port,
        deviceId: token == null ? null : _deviceId,
        token: token,
        // Col token, solo il computer dell'impronta; col codice di prima
        // non c'è impronta da fissare.
        fingerprint: token == null ? null : _fingerprint,
        deviceName: name,
      );
      if (ok) {
        connected = true;
        _spendLink();
        // L'indirizzo che ha funzionato diventa quello mostrato e ricordato.
        // Il punto d'incontro non prende il posto dell'indirizzo mostrato:
        // la sua porta locale cambia a ogni avvio, ed è l'ultima strada.
        if (mounted &&
            !isRelayMarker(target.host, target.port) &&
            !isDirectMarker(target.host, target.port) &&
            (target.host != host || target.port != port)) {
          setState(() => _host.text = formatHostPort(target.host, target.port));
          await _remember(target.host, target.port, name);
        }
        break;
      }
      round.failed(_sender, target.host, target.port);
      // Il desktop ha scollegato questo telefono: la chiave è morta, va
      // dimenticata, e il motivo dice di inquadrare un QR nuovo. Riprovare
      // da solo non manderebbe più niente: si smette, come l'iPhone, e
      // resta il motivo del desktop senza «Riprovo da solo».
      if (token != null && _sender.refusal == HandshakeRefusal.unknownDevice) {
        _cancelRetry();
        _deviceId = null;
        _token = null;
        _tokenHosts = const [];
        _fingerprint = null;
        await _remember(host, port, name);
      }
      // Il desktop ha risposto di no (codice, occupato): gli altri
      // indirizzi portano allo stesso computer e alla stessa risposta, e
      // provarli sostituirebbe il motivo vero con «non raggiungibile».
      if (_sender.desktopAnswered || _connectCancelled) break;
    }
    if (!connected) _settle(round);
    if (!presented && auto) {
      // Nessun indirizzo del computer della chiave fra i campi: da solo
      // non c'è niente da ritentare.
      _cancelRetry();
    } else if (!presented && mounted) {
      setState(
        () =>
            _scanIssue = context.l10n.pmOtherComputer(context.l10n.spLinkPhone),
      );
    }
    if (mounted) setState(() => _busy = false);
  }

  /// «Annulla» premuto durante un'attesa: niente passo dopo.
  bool _stopIfCancelled() {
    if (!_connectCancelled) return false;
    if (mounted) setState(() => _busy = false);
    return true;
  }

  /// Scambia l'invito del QR col token di questo telefono, provando gli
  /// indirizzi come la trasmissione. Riuscito: il campo si svuota (l'invito
  /// è speso), la chiave si ricorda, e torna l'indirizzo che ha risposto.
  Future<({String host, int port})?> _pairOver(
    List<({String host, int port})> tries,
    String invite,
    String name,
  ) async {
    // Senza impronta (scritto a mano) ci si fida del primo certificato:
    // allora solo dell'indirizzo scritto, mai degli indirizzi ricordati da
    // un QR vecchio, che potrebbero essere di un altro computer.
    // L'impronta si legge una volta sola, prima del ciclo: uno scarto nel
    // mezzo non deve far partire un appaiamento senza pinning.
    final fingerprint = _linkFingerprint;
    final targets = fingerprint == null ? tries.take(1) : tries;
    final round = _AddressRound();
    for (final target in targets) {
      // Senza impronta ma con un'impronta salvata: solo i computer già collegati
      // (i tokenHosts). Un altro computer non sostituisce in silenzio quella
      // salvata, né riceve l'invito.
      if (fingerprint == null &&
          _fingerprint != null &&
          !_tokenHosts.contains('${target.host}:${target.port}')) {
        if (mounted) {
          setState(() => _scanIssue = context.l10n.pmNotLinkedComputer);
        }
        continue;
      }
      // A10-INSIDE: un indirizzo già collegato (in tokenHosts) con un'impronta
      // salvata si prova con quella, anche senza fp= nel link: un certificato
      // diverso su quell'indirizzo non è il computer, e non sostituisce la chiave.
      final pinned =
          fingerprint ??
          (_fingerprint != null &&
                  _tokenHosts.contains('${target.host}:${target.port}')
              ? _fingerprint
              : null);
      final result = await _sender.pair(
        host: target.host,
        port: target.port,
        invite: invite,
        deviceName: name,
        fingerprint: pinned,
        deviceId: _deviceId,
      );
      // «Annulla» vale anche per l'appaiamento: un sì arrivato dopo non apre
      // il microfono, e la chiave di un altro computer non sostituisce
      // quella di questo telefono, che vale ancora. Lo stesso computer
      // (stessa impronta) invece l'ha già sostituita ricevendo la richiesta:
      // quella di prima non apre più niente, si tiene la nuova.
      if (_connectCancelled) {
        if (result != null &&
            _fingerprint != null &&
            result.fingerprint == _fingerprint) {
          _keepKey(result, tries);
          // L'invito è speso: lasciato nel campo, il tocco dopo direbbe
          // «invito non valido». Solo se è ancora lui: un link arrivato nel
          // frattempo ha scritto il suo.
          if (mounted && normalizePairingCode(_code.text) == invite) {
            setState(_code.clear);
          }
          // Lo stesso computer su un altro indirizzo (Scarta durante
          // l'appaiamento): la chiave ora sta lì, e il campo la segue, o
          // «Trasmetti» non fa niente. Solo se nessun link più nuovo ha scritto
          // i campi.
          if (mounted && _pendingLink == null) {
            setState(
              () => _host.text = formatHostPort(target.host, target.port),
            );
          }
          await _remember(target.host, target.port, name);
          _rereadLink();
        }
        return null;
      }
      if (result != null) {
        _keepKey(result, tries);
        if (mounted) {
          setState(() {
            _code.clear();
            _host.text = formatHostPort(target.host, target.port);
          });
        }
        await _remember(target.host, target.port, name);
        _rereadLink();
        return target;
      }
      round.failed(_sender, target.host, target.port);
      if (_sender.desktopAnswered || _connectCancelled) break;
    }
    _settle(round);
    return null;
  }

  /// Dopo un appaiamento il collegamento ricordato è cambiato: la Home e la
  /// Voce lo rileggono subito, senza aspettare un riavvio.
  void _rereadLink() {
    if (!mounted) return;
    unawaited(ref.read(phoneLinkProvider.notifier).refresh());
  }

  /// La chiave appena data dal desktop diventa quella di questo telefono.
  void _keepKey(PairResult result, List<({String host, int port})> tries) {
    _spendLink();
    _deviceId = result.deviceId;
    _token = result.token;
    _fingerprint = result.fingerprint;
    // Il computer che ha dato il token è quello del QR: tutti i suoi
    // indirizzi, e solo quelli.
    _tokenHosts = [for (final t in tries) '${t.host}:${t.port}'];
    _legacyCode = null;
  }

  /// Un giro finito senza che nessun indirizzo rispondesse: un motivo solo
  /// per tutti, come l'iPhone (vedi [PhoneAudioSender.settleUnanswered]).
  /// Se il desktop ha risposto, o l'utente ha annullato, il motivo
  /// dell'ultimo tentativo è già quello giusto.
  void _settle(_AddressRound round) {
    if (round.attempts == 0 || _sender.desktopAnswered || _connectCancelled) {
      return;
    }
    _sender.settleUnanswered(
      unansweredReason: round.reason,
      sawWrongComputer: round.sawWrongComputer,
    );
    // Un certificato diverso non guarisce riprovando: serve un QR, e
    // «Riprovo da solo» sotto «inquadra il QR» si contraddirebbe. L'iPhone
    // smette allo stesso punto.
    if (round.sawWrongComputer) _cancelRetry();
  }

  Future<void> _remember(String host, int port, String name) => _store.save(
    SavedPairing(
      host: host,
      port: port,
      code: _legacyCode ?? '',
      name: name,
      deviceId: _deviceId,
      token: _token,
      tokenHosts: _tokenHosts,
      fingerprint: _fingerprint,
      candidates: _candidates,
      relay: _relay,
    ),
  );

  /// Connesso = si parla: la conversazione prende tutto lo schermo e i
  /// campi di appaiamento spariscono — sono bagaglio dell'onboarding, non
  /// del dialogo.
  Widget _conversationBody() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // La testata ha un terzo dell'altezza al massimo: un motivo lungo a
          // testo grande scorre dentro, e non spinge giù i pulsanti né la
          // trascrizione.
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height / 3,
            ),
            child: SingleChildScrollView(child: _liveHeader()),
          ),
          const SizedBox(height: 10),
          Expanded(child: _transcript()),
          const SizedBox(height: 10),
          if (_state == SendingState.streaming) ...[
            OutlinedButton.icon(
              onPressed: _busy ? null : _toggle,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(46),
                foregroundColor: Colors.redAccent,
                side: BorderSide(
                  color: Colors.redAccent.withValues(alpha: 0.6),
                ),
              ),
              icon: const Icon(Icons.stop, size: 18),
              label: Text(context.l10n.pmStopStream),
            ),
            const SizedBox(height: 6),
            Text(
              context.l10n.pmAudioTo(
                _host.text.isEmpty ? context.l10n.pmYourComputer : _host.text,
                routeDescription(parseHostPort(_host.text).host, context.l10n),
              ),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11, color: hudMuted(context, 0.6)),
            ),
          ] else ...[
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _busy ? _cancelConnect : _toggle,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(46),
                    ),
                    icon: Icon(_busy ? Icons.close : Icons.mic, size: 18),
                    label: Text(
                      _busy ? context.l10n.commonCancel : context.l10n.pmResume,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => setState(() => _everStreamed = false),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 46),
                    ),
                    icon: const Icon(Icons.tune, size: 18),
                    label: Text(context.l10n.pmLink),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _liveHeader() {
    final live = _state == SendingState.streaming;
    final (label, color) = !live
        ? (context.l10n.pmStreamStopped, HudTheme.amber)
        : switch (_coreState) {
            'listening' => ('In ascolto', HudTheme.indigo),
            'answering' => (context.l10n.pmAnswering, HudTheme.violet),
            'engaged' => (context.l10n.pmConversationOpen, HudTheme.accentGlow),
            'unavailable' => (context.l10n.pmEarUnavailable, HudTheme.amber),
            'off' => (context.l10n.pmEarOff, HudTheme.amber),
            _ => (context.l10n.pmLinked, HudTheme.indigo),
          };
    return NeonGlass(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      radius: 16,
      glow: live ? color : null,
      border: color.withValues(alpha: 0.4),
      child: Row(
        children: [
          const BrandMark(size: 26),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
                // Il motivo di un collegamento perso va letto per intero: il
                // «Riprovo da solo…» in fondo dice che il telefono riprova. Solo
                // il dato «sto trasmettendo» resta su una riga.
                Text(
                  live
                      ? context.l10n.pmStreamingMicOpen
                      : (_statusReason ?? context.l10n.pmConversationStays),
                  maxLines: live ? 1 : null,
                  overflow: live ? TextOverflow.ellipsis : null,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: Colors.white.withValues(alpha: 0.55),
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: () {
              setState(() => _speakReplies = !_speakReplies);
              if (!_speakReplies) {
                unawaited(_channel.stopSpeak().catchError((_) {}));
                // Voce zittita: il microfono torna subito a sentire.
                _sender.muteFor(Duration.zero);
              }
            },
            icon: Icon(
              _speakReplies ? Icons.volume_up : Icons.volume_off,
              size: 22,
              color: _speakReplies ? HudTheme.accent : Colors.white38,
            ),
            tooltip: _speakReplies
                ? context.l10n.pmReadRepliesOn
                : context.l10n.pmReadRepliesOff,
          ),
        ],
      ),
    );
  }

  Widget _transcript() {
    if (_conversation.isEmpty) {
      // Centrato nello spazio della trascrizione; a testo grande, più alto
      // dello spazio, scorre invece di uscire dal bordo.
      return LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.graphic_eq,
                    size: 42,
                    color: HudTheme.accent.withValues(alpha: 0.5),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    context.l10n.pmSayBrainiac,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.5,
                      color: hudMuted(context, 0.6),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    // Rovesciata: il più recente sta in basso ed è sempre visibile, senza
    // controller da inseguire.
    return ListView(
      reverse: true,
      children: [
        for (final entry in _conversation.entries.reversed)
          _ConversationBubble(entry: entry),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final hideFace = ref.watch(phoneHideDuringCaptureProvider);
    // Il computer ha detto una strada nuova (il punto d'incontro) in una
    // sessione: anche il microfono la usa, senza aspettare un riavvio.
    ref.listen(phoneLinkProvider.select((s) => s.pairing), (_, next) {
      if (next != null) _adoptRoutes(next);
    });
    return Scaffold(
      backgroundColor: Neon.night,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        titleSpacing: 16,
        automaticallyImplyLeading: false,
        // Il tema dell'app dà alla barra un testo scuro: sul fondo notte non
        // si leggeva.
        foregroundColor: Colors.white,
        titleTextStyle: const TextStyle(
          color: Colors.white,
          fontSize: 20,
          fontWeight: FontWeight.w600,
        ),
        // Niente scorciatoie verso la plancia: sul telefono non saprebbe
        // mostrare niente di utile, e una via d'uscita che porta a una
        // pagina vuota è peggio di nessuna.
        title: Row(
          children: [
            const BrandMark(size: 28),
            const SizedBox(width: 10),
            PageTitle.inAppBar(child: Text(_tabTitle)),
          ],
        ),
        actions: [
          // Il computer collegato sta guardando questo schermo.
          const PhoneScreenWatchBadge(),
          if (_tab == 0 && _voiceView)
            IconButton(
              key: const ValueKey('phone.voice.home'),
              tooltip: context.l10n.pmBackHome,
              icon: const Icon(AppIcons.home),
              onPressed: () => setState(() => _voiceView = false),
            ),
          IconButton(
            key: const ValueKey('phone.privacy.toggle'),
            tooltip: hideFace
                ? context.l10n.pmHideShareOn
                : context.l10n.pmHideShareOff,
            isSelected: hideFace,
            icon: Icon(
              hideFace ? AppIcons.visibilityOff : AppIcons.visibilityOn,
            ),
            onPressed: () => ref
                .read(phoneHideDuringCaptureProvider.notifier)
                .set(!hideFace),
          ),
        ],
      ),
      // Lo spazio con le stelle dietro ogni scheda del telefono, come nel
      // benvenuto e nel nuovo progetto; la nebulosa segue la scheda.
      body: CosmicBackdrop(
        focus: Alignment(-0.8 + 0.5 * _tab, -0.9),
        child: PhoneShareListener(
          child: PhoneRunNotice(
            child: PhoneCaptureGuard(
              hide: hideFace,
              child: IndexedStack(
                index: _tab,
                children: [
                  _voiceView ? _voiceBody() : _homeBody(),
                  if (_projectsOpened)
                    PhoneProjectsTab(onOpenVoice: _openVoice)
                  else
                    const SizedBox.shrink(),
                  if (_machineOpened)
                    const PhoneMachineTab()
                  else
                    const SizedBox.shrink(),
                  if (_automationsOpened)
                    const PhoneAutomationsTab()
                  else
                    const SizedBox.shrink(),
                ],
              ),
            ),
          ),
        ),
      ),
      // Il pulsante dice lo stato vero del microfono: quadrato mentre ascolta,
      // come la finestra che apre.
      floatingActionButton: _tab == 0 && !_voiceView
          ? StreamBuilder<SendingState>(
              stream: _sender.states,
              initialData: _state,
              builder: (context, snap) {
                final st = snap.data ?? _state;
                final live = st == SendingState.streaming;
                return FloatingActionButton(
                  key: const ValueKey('phone.home.mic'),
                  tooltip: live
                      ? 'In ascolto'
                      : st == SendingState.connecting
                      ? context.l10n.pmConnecting
                      : context.l10n.pmMic,
                  backgroundColor: HudTheme.accent,
                  foregroundColor: Colors.white,
                  // Il tocco apre sempre la finestra: da lì si ferma, e si arriva
                  // alle risposte vocali e alla conversazione anche mentre ascolta.
                  onPressed: _openMicDialog,
                  child: Icon(live ? Icons.graphic_eq : AppIcons.mic),
                );
              },
            )
          : null,
      bottomNavigationBar: NavigationBarTheme(
        data: NavigationBarThemeData(
          // Una lastra scura sopra le stelle, con l'indicatore di neon.
          backgroundColor: Neon.deep.withValues(alpha: 0.92),
          indicatorColor: Neon.orange.withValues(alpha: 0.26),
          height: 68,
          labelTextStyle: WidgetStateProperty.resolveWith(
            (states) => TextStyle(
              fontSize: 13,
              fontWeight: states.contains(WidgetState.selected)
                  ? FontWeight.w700
                  : FontWeight.w500,
              color: states.contains(WidgetState.selected)
                  ? Colors.white
                  : Colors.white70,
            ),
          ),
          iconTheme: WidgetStateProperty.resolveWith(
            (states) => IconThemeData(
              size: 22,
              color: states.contains(WidgetState.selected)
                  ? HudTheme.accent
                  : Colors.white70,
            ),
          ),
        ),
        child: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: _selectTab,
          destinations: [
            NavigationDestination(
              icon: Icon(AppIcons.home),
              label: context.l10n.pmTabHome,
            ),
            NavigationDestination(
              icon: Icon(AppIcons.folder),
              label: context.l10n.pmTabProjects,
            ),
            NavigationDestination(
              icon: Icon(AppIcons.cpu),
              label: context.l10n.pmTabMachine,
            ),
            NavigationDestination(
              icon: Icon(AppIcons.activity),
              label: context.l10n.pmTabActivity,
            ),
          ],
        ),
      ),
    );
  }

  String get _tabTitle => switch (_tab) {
    0 => _voiceView ? context.l10n.pmTabVoice : context.l10n.pmTabHome,
    1 => context.l10n.pmTabProjects,
    2 => context.l10n.pmTabMachine,
    _ => context.l10n.pmTabActivity,
  };

  void _selectTab(int index) {
    final reopening = index == 1 && _projectsOpened;
    // Tornare su Attività rilegge l'elenco e il permesso sul PC.
    final reopeningAutomations = index == 3 && _automationsOpened;
    // Il provider dello stato si rinfresca solo con Home o Macchina a schermo.
    ref.read(phoneVisibleTabProvider.notifier).state = index;
    setState(() {
      _tab = index;
      // Tornare alla Home è tornare al cruscotto.
      if (index == 0) _voiceView = false;
      if (index == 1) _projectsOpened = true;
      if (index == 2) _machineOpened = true;
      if (index == 3) _automationsOpened = true;
    });
    // Il collegamento può essere cambiato dalla Voce mentre la scheda era
    // lontana: si rilegge a ogni ritorno, o resterebbe «collega il
    // telefono» fino al riavvio. La prima apertura la fa la scheda stessa.
    if (reopening) {
      unawaited(ref.read(phoneLinkProvider.notifier).refresh());
    }
    if (reopeningAutomations) {
      ref.read(phoneAutomationsReopenedProvider.notifier).state++;
    }
  }

  /// La scheda Voce: l'appaiamento e, una volta parlato, la conversazione.
  /// La Home: il collegamento e il cruscotto. Il microfono non sta qui.
  Widget _homeBody() {
    // Tirare giù rilegge lo stato del computer subito, senza aspettare il giro.
    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(phoneStatusProvider);
        try {
          await ref.read(phoneStatusProvider.future);
        } on Object {
          // L'errore lo mostra la Home stessa.
        }
      },
      child: SingleChildScrollView(
        key: const ValueKey('phone.home.scroll'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(20),
        child: Consumer(
          builder: (context, ref, _) {
            final link = ref.watch(phoneLinkProvider);
            // Appena aperta l'app il collegamento ricordato si sta ancora
            // leggendo: si vede già che il telefono si collega, non un vuoto.
            if (!link.loaded) {
              return const PhoneLinkHero(connected: false, connecting: true);
            }
            final status = ref.watch(phoneStatusProvider);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PhoneLinkHero(
                  connected: link.connected,
                  connecting: link.connecting,
                  route: link.route,
                  routes: link.routes,
                  retryAt: link.paired ? link.retryAt : null,
                  syncing: link.syncing,
                  refreshing: link.connected && status.isLoading,
                  computerName: link.pairing?.host,
                  reason: link.paired ? link.reason : null,
                  // Mai abbinato: il motivo è il QR, e il pulsante lo porta lì.
                  // Dalla Home la scansione si fa nella Voce: lì si vedono il
                  // suo errore e il rifiuto dell'appaiamento.
                  onScan: link.paired
                      ? null
                      : () {
                          _openVoice();
                          unawaited(_scanQr());
                        },
                  onRetry: link.paired
                      ? () => ref.read(phoneLinkProvider.notifier).retryNow()
                      : null,
                  // Abbinato ma il computer non risponde: forse ha cambiato
                  // indirizzo. Un QR nuovo sostituisce il collegamento vecchio.
                  onRescan: link.paired
                      ? () {
                          _openVoice();
                          unawaited(_scanQr());
                        }
                      : null,
                ),
                const PhoneUpdateCard(),
                if (link.connected || link.paired)
                  PhoneHomeDashboard(
                    onOpenTab: _selectTab,
                    onOpenVoice: _openVoice,
                  ),
                const PhoneUpdateFooter(),
              ],
            );
          },
        ),
      ),
    );
  }

  /// Apre la vista conversazione (dal cruscotto, o dalle schede che la chiedono).
  void _openVoice() {
    _selectTab(0);
    setState(() => _voiceView = true);
  }

  /// La finestra del microfono, vicina al pulsante in basso: stato in diretta,
  /// e le azioni sul microfono.
  Future<void> _openMicDialog() {
    return showDialog<void>(
      context: context,
      barrierColor: Colors.black26,
      builder: (dialogContext) => Align(
        alignment: Alignment.bottomRight,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 92),
          child: Material(
            type: MaterialType.transparency,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 300),
              // Vetro scuro sopra lo spazio: il testo si legge anche dove
              // sotto passa una scheda chiara.
              child: NeonGlass(
                padding: const EdgeInsets.all(16),
                radius: 22,
                tint: Neon.deep.withValues(alpha: 0.82),
                glow: Neon.violet,
                border: Neon.violet.withValues(alpha: 0.5),
                child: StreamBuilder<SendingState>(
                  stream: _sender.states,
                  initialData: _state,
                  builder: (context, snap) {
                    final st = snap.data ?? SendingState.idle;
                    final live = st == SendingState.streaming;
                    final connecting = st == SendingState.connecting;
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          switch (st) {
                            SendingState.streaming => context.l10n.pmListening,
                            SendingState.connecting =>
                              context.l10n.pmConnecting,
                            SendingState.refused => context.l10n.pmMicRefused,
                            _ => context.l10n.pmIdle,
                          },
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 12),
                        _NeonFilled(
                          gradient: live ? _stopGradient : Neon.warmGradient,
                          child: FilledButton(
                            key: const ValueKey('phone.mic.toggle'),
                            style: _neonFilledStyle(48),
                            onPressed: () {
                              // Mentre si collega (anche prima che il
                              // sender lo dica), il tocco annulla il
                              // collegamento: non ne parte un secondo.
                              if (!live && (connecting || _busy)) {
                                unawaited(_cancelConnect());
                                return;
                              }
                              // Un link arrivato da fuori non si conferma da qui,
                              // al buio: la vista conversazione mostra i campi
                              // e l'avviso, e lì decide il tocco su «Trasmetti».
                              if (_linkUnconfirmed && !live) {
                                Navigator.of(dialogContext).pop();
                                _openVoice();
                                return;
                              }
                              unawaited(_toggle());
                            },
                            child: Text(
                              live
                                  ? context.l10n.pmStopListening
                                  // Stessa condizione dell'azione: mentre il
                                  // tocco annulla, il testo dice annulla.
                                  : connecting || _busy
                                  ? context.l10n.pmCancelLink
                                  : context.l10n.pmListen,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextButton(
                          key: const ValueKey('phone.mic.stopSpeak'),
                          onPressed: () {
                            unawaited(_channel.stopSpeak().catchError((_) {}));
                          },
                          child: Text(context.l10n.pmInterruptVoice),
                        ),
                        // Le risposte si leggono ad alta voce: stesso interruttore
                        // della vista conversazione: qui si cambia da fuori.
                        StatefulBuilder(
                          builder: (context, setDialog) => TextButton(
                            key: const ValueKey('phone.mic.speakToggle'),
                            onPressed: () {
                              setState(() => _speakReplies = !_speakReplies);
                              if (!_speakReplies) {
                                unawaited(
                                  _channel.stopSpeak().catchError((_) {}),
                                );
                              }
                              setDialog(() {});
                            },
                            child: Text(
                              _speakReplies
                                  ? context.l10n.pmVoiceRepliesOn
                                  : context.l10n.pmVoiceRepliesOff,
                            ),
                          ),
                        ),
                        TextButton(
                          key: const ValueKey('phone.mic.openVoice'),
                          onPressed: () {
                            Navigator.of(dialogContext).pop();
                            _openVoice();
                          },
                          child: Text(context.l10n.pmOpenConversation),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _voiceBody() {
    final streaming = _state == SendingState.streaming;
    // Una chiave ricordata e nessun link da confermare: il telefono è già
    // collegato, e la schermata non deve riproporre un modulo.
    final compact = _token != null && !_linkUnconfirmed && !_fieldsOpen;

    // Su un tablet una colonna larga tutto lo schermo è una riga di testo
    // che attraversa la stanza: il contenuto resta di larghezza umana e
    // centrato, sotto i 560px riempie come sempre.
    return _centered(
      // La conversazione vuole tutta l'altezza; l'appaiamento no: su uno
      // schermo alto sta al centro invece di penzolare dall'alto.
      fill: streaming || _everStreamed,
      streaming || _everStreamed
          ? _conversationBody()
          : SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Consumer(
                    builder: (context, ref, _) {
                      final link = ref.watch(phoneLinkProvider);
                      if (!link.loaded) return const SizedBox.shrink();
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          PhoneLinkHero(
                            connected: link.connected,
                            connecting: link.connecting,
                            route: link.route,
                            routes: link.routes,
                            retryAt: link.paired ? link.retryAt : null,
                            syncing: link.syncing,
                            // L'indirizzo del computer, non il nome di questo telefono.
                            computerName: link.pairing?.host,
                            reason: link.paired ? link.reason : null,
                            // Mai abbinato: il motivo è il QR, e il pulsante lo porta lì.
                            onScan: link.paired
                                ? null
                                : () => unawaited(_scanQr()),
                            // Mai abbinato: Riprova non porta a niente. Si abbina col QR.
                            onRetry: link.paired
                                ? () => ref
                                      .read(phoneLinkProvider.notifier)
                                      .retryNow()
                                : null,
                            onRescan: link.paired
                                ? () => unawaited(_scanQr())
                                : null,
                          ),
                        ],
                      );
                    },
                  ),
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 18),
                      child: BrandLockup(width: compact ? 150 : 190),
                    ),
                  ),
                  _StatusCard(
                    state: _state,
                    reason: _statusReason,
                    // Un certificato diverso è una risposta: qualcuno
                    // c'è, e il motivo lo dice.
                    answered: _sender.desktopAnswered || _sender.pinMismatch,
                  ),
                  const SizedBox(height: 16),
                  if (compact)
                    (_armedForOther ? _armedCard() : _pairedCard())
                  else
                    ..._pairingSection(),
                  const SizedBox(height: 24),
                  _NeonFilled(
                    gradient: streaming || _busy
                        ? _stopGradient
                        : Neon.buttonGradient,
                    child: FilledButton.icon(
                      // Mentre prova gli indirizzi (fino a 10 s l'uno) il
                      // pulsante diventa l'uscita, invece di spegnersi.
                      onPressed: _busy ? _cancelConnect : _toggle,
                      style: _neonFilledStyle(56),
                      icon: Icon(
                        _busy
                            ? Icons.close
                            : streaming
                            ? Icons.stop
                            : Icons.mic,
                      ),
                      label: Text(
                        _busy
                            ? context.l10n.commonCancel
                            : streaming
                            ? context.l10n.pmStop
                            : context.l10n.ldvTalkButtonAndroid,
                      ),
                    ),
                  ),
                  if (compact)
                    TextButton(
                      key: const ValueKey('phone.voice.edit'),
                      onPressed: _busy
                          ? null
                          : () => setState(() => _fieldsOpen = true),
                      style: TextButton.styleFrom(
                        minimumSize: const Size.fromHeight(52),
                      ),
                      child: Text(context.l10n.pmChangeLink),
                    ),
                  const SizedBox(height: 12),
                  Text(
                    context.l10n.pmAudioOnly(
                      routeDescription(
                        parseHostPort(_host.text).host,
                        context.l10n,
                      ),
                    ),
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.4,
                      color: hudMuted(context, 0.65),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  /// Il telefono è già collegato: dice a quale computer, senza campi.
  /// Un link armato (confermato o in attesa del tocco) di un computer che
  /// non è quello salvato: il telefono è ancora collegato a quello di prima.
  bool get _armedForOther {
    final armed = _adopted;
    if (armed == null) return false;
    final link = armed.link;
    // Un indirizzo fuori dai computer del token, o un'altra impronta: è un
    // computer diverso, anche se il suo host è quello collegato. Gli indirizzi
    // sono quelli che la card elenca e il tocco prova (B3).
    final outside = _armedKeys(link).any((k) => !_tokenHosts.contains(k));
    if (outside) return true;
    final fp = link.fingerprint;
    return fp != null && fp != _fingerprint;
  }

  /// Gli indirizzi che il tocco proverà con questo link, come si leggono.
  // I candidati del link contengono già l'indirizzo principale, primo. Senza
  // impronta, il pair ne prova uno solo (vedi _pairOver): la card dice lo
  // stesso.
  /// Gli indirizzi del link nella forma del token (host:porta, senza
  /// parentesi): quelli che la card elenca e che il tocco prova.
  List<String> _armedKeys(PairingLink link) => [
    for (final c
        in link.fingerprint == null ? link.candidates.take(1) : link.candidates)
      '${c.host}:${c.port}',
  ];

  List<String> _armedAddresses(PairingLink link) => [
    for (final c
        in link.fingerprint == null ? link.candidates.take(1) : link.candidates)
      formatHostPort(c.host, c.port),
  ];

  /// La scheda quando c'è un link pronto per un altro computer. Toccando
  /// «Trasmetti al desktop» si prova lui; «Scarta» torna al computer di prima.
  Widget _armedCard() {
    final armed = _adopted!.link;
    return NeonGlass(
      key: const ValueKey('phone.link.armed'),
      padding: const EdgeInsets.all(16),
      glow: HudTheme.amber,
      border: HudTheme.amber.withValues(alpha: 0.5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const NeonIconBadge(
            icon: AppIcons.smartphone,
            color: Neon.orange,
            size: 34,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.l10n.pmArmedLink(_armedAddresses(armed).join(', ')),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  context.l10n.pmArmedNote,
                  style: TextStyle(
                    fontSize: 13,
                    color: hudMuted(context, 0.75),
                  ),
                ),
                // A10-SILENT: un rifiuto del tentativo (un link senza impronta verso
                // un computer che non è quello collegato) si dice qui, sotto la
                // card che altrimenti prometterebbe di provarlo.
                if (_scanIssue != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      _scanIssue!,
                      style: const TextStyle(
                        color: HudTheme.amber,
                        fontSize: 13,
                        height: 1.4,
                      ),
                    ),
                  ),
                TextButton(
                  key: const ValueKey('phone.link.armed.discard'),
                  onPressed: () => unawaited(_discardArmed()),
                  child: Text(context.l10n.pmDiscardLink),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Scarta il link armato: campi e impronta tornano al computer collegato.
  /// Il computer del token come si scrive nel campo: l'ultima porta separa
  /// l'host, così un IPv6 torna con le sue parentesi.
  String? _tokenHostText() {
    if (_tokenHosts.isEmpty) return null;
    final entry = _tokenHosts.first;
    final i = entry.lastIndexOf(':');
    final port = i <= 0 ? null : int.tryParse(entry.substring(i + 1));
    if (port == null) return entry;
    return formatHostPort(entry.substring(0, i), port);
  }

  Future<void> _discardArmed() async {
    // Un appaiamento in corso va annullato prima: il link non si toglie sotto
    // una richiesta ancora aperta, che userebbe la sua impronta.
    if (_busy) await _cancelConnect();
    if (!mounted) return;
    setState(() {
      _dropAdoptedLink();
      final saved = _tokenHostText();
      if (saved != null) _host.text = saved;
      _code.clear();
    });
  }

  Widget _pairedCard() {
    return NeonGlass(
      padding: const EdgeInsets.all(16),
      glow: HudTheme.ok,
      border: HudTheme.ok.withValues(alpha: 0.5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              NeonIconBadge(
                icon: AppIcons.smartphone,
                color: HudTheme.ok.withValues(alpha: 0.9),
                size: 34,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.l10n.pmLinkedToComputer,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${_host.text} · ${_name.text.trim().isEmpty ? 'telefono' : _name.text.trim()}',
                      style: TextStyle(
                        fontSize: 13.5,
                        color: hudMuted(context, 0.7),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          // Il computer ha cambiato indirizzo o l'abbinamento è da rifare:
          // il QR nuovo si inquadra da qui, senza cercare «Cambia collegamento».
          const SizedBox(height: 12),
          OutlinedButton.icon(
            key: const ValueKey('phone.voice.rescan'),
            onPressed: _busy || _scanning ? null : _scanQr,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              foregroundColor: Neon.peach,
              side: BorderSide(color: Neon.orange.withValues(alpha: 0.6)),
            ),
            icon: const Icon(Icons.qr_code_scanner, size: 18),
            label: Text(
              _scanning ? context.l10n.pmScannerOpen : context.l10n.plhRescanQr,
            ),
          ),
          if (_scanIssue != null) ...[
            const SizedBox(height: 8),
            Text(
              _scanIssue!,
              style: const TextStyle(color: Color(0xFFF87171), fontSize: 13),
            ),
          ],
          // Sotto la scheda, e a parte: dimenticarlo è una scelta, non un
          // tocco di passaggio. Non mentre si trasmette.
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const ValueKey('phone.link.forget'),
              onPressed: _busy ? null : _forgetComputer,
              style: TextButton.styleFrom(
                minimumSize: const Size(64, 48),
                // Un rosso più chiaro: il HudTheme.danger sul fondo scuro sta
                // sotto il 4,5:1 di WCAG AA.
                foregroundColor: const Color(0xFFF87171),
              ),
              child: Text(context.l10n.pmForgetComputer),
            ),
          ),
        ],
      ),
    );
  }

  /// Dimentica il computer dopo un sì. Via chiave, indirizzi e impronta:
  /// il telefono torna «mai collegato». Sul computer il collegamento resta
  /// finché non lo si scollega lì, e il dialogo lo dice.
  Future<void> _forgetComputer() async {
    final host = _host.text.trim();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        // Col testo grande e 360 dp la frase sul computer non deve restare
        // tagliata: il dialogo scorre.
        scrollable: true,
        title: Text(context.l10n.pmForgetQ),
        content: Text(
          dialogContext.l10n.pmForgetBody(host.isEmpty ? 'none' : host),
        ),
        actions: [
          TextButton(
            key: const ValueKey('phone.link.forget.cancel'),
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(context.l10n.commonCancel),
          ),
          FilledButton(
            key: const ValueKey('phone.link.forget.confirm'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(context.l10n.pmForget),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    // FORGET-RACE: la chiave diventa inservibile subito, e nessun tocco (né
    // Trasmetti né Riprendi) né giro di riprova può avviare il trasmettitore finché
    // il cancel non è finito. Solo dopo si svuota il resto.
    setState(() {
      _forgetting = true;
      _deviceId = null;
      _token = null;
      _tokenHosts = const [];
      _fingerprint = null;
    });
    // V1: la chiave salvata si toglie subito, senza aspettare il cancel: se la
    // schermata se ne va durante il cancel, al riavvio il telefono non è abbinato.
    final linkForgotten = ref.read(phoneLinkProvider.notifier).forget();
    await _cancelConnect();
    if (!mounted) {
      await linkForgotten;
      return;
    }
    _cancelRetry();
    setState(() {
      _forgetting = false;
      _candidates = const [];
      _relay = null;
      _adopted = null;
      _pendingLink = null;
      _legacyCode = null;
      _host.clear();
      _code.clear();
    });
    await linkForgotten;
  }

  /// Il collegamento da fare (o da cambiare), in due vie che si vedono
  /// insieme: il QR, che basta da solo, oppure indirizzo e codice scritti
  /// a mano (quelli che il computer mostra sotto il QR, «A mano: …»).
  List<Widget> _pairingSection() {
    final streaming = _state == SendingState.streaming;
    final typedHost = _host.text.trim();
    final canTypePair =
        !streaming &&
        !_busy &&
        typedHost.isNotEmpty &&
        (_token != null || normalizePairingCode(_code.text).isNotEmpty);
    return [
      NeonEyebrow(context.l10n.pmLinkComputer),
      if (_host.text.isEmpty && _code.text.isEmpty) ...[
        const SizedBox(height: 6),
        Text(
          context.l10n.pmQrOnComputer(kSettingsLinkPhone),
          style: TextStyle(
            fontSize: 13,
            height: 1.4,
            color: hudMuted(context, 0.75),
          ),
        ),
      ],
      const SizedBox(height: 14),
      _PairWay(
        key: const ValueKey('phone.pair.qr'),
        step: '1',
        icon: Icons.qr_code_scanner,
        color: Neon.orange,
        title: context.l10n.pmWayQrTitle,
        blurb: context.l10n.pmWayQrBlurb,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // La via veloce è un'azione, non un consiglio: lo scanner si
            // apre da qui, senza passare dalla fotocamera di sistema.
            FilledButton.tonalIcon(
              onPressed: _scanning ? null : _scanQr,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(56),
                foregroundColor: Neon.peach,
                backgroundColor: Neon.orange.withValues(alpha: 0.18),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(color: Neon.orange.withValues(alpha: 0.55)),
                ),
              ),
              icon: _scanning
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.qr_code_scanner),
              label: Text(
                _scanning
                    ? context.l10n.pmScannerOpen
                    : context.l10n.pmScanDesktopQr,
              ),
            ),
            if (_scanIssue != null) ...[
              const SizedBox(height: 8),
              Text(
                _scanIssue!,
                style: const TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  color: Colors.amberAccent,
                ),
              ),
            ],
          ],
        ),
      ),
      if (_linkUnconfirmed) ...[
        const SizedBox(height: 8),
        Text(
          context.l10n.pmLinkFromOutside(_pendingLinkOtherAddresses),
          style: const TextStyle(
            fontSize: 13,
            height: 1.4,
            color: Colors.amberAccent,
          ),
        ),
      ],
      const SizedBox(height: 12),
      _PairWay(
        key: const ValueKey('phone.pair.manual'),
        step: '2',
        icon: Icons.dialpad,
        color: Neon.blue,
        title: context.l10n.pmWayManualTitle,
        blurb: context.l10n.pmWayManualBlurb,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _host,
              enabled: !streaming,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: neonFieldDecoration(
                label: context.l10n.pmDesktopAddress,
                hint: context.l10n.pmDesktopAddressHint,
                helper: context.l10n.pmDesktopAddressHelp,
                accent: Neon.blue,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _code,
              enabled: !streaming,
              autocorrect: false,
              keyboardType: TextInputType.visiblePassword,
              textCapitalization: TextCapitalization.characters,
              decoration: neonFieldDecoration(
                label: context.l10n.pmPairingCode,
                hint: 'ABCD-2345',
                // Con la chiave salvata il campo serve solo a un
                // invito nuovo: vuoto non è un errore.
                helper: _token != null
                    ? context.l10n.pmAlreadyLinked
                    : context.l10n.pmPairingCodeHelp,
                accent: Neon.blue,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _name,
              enabled: !streaming,
              decoration: neonFieldDecoration(
                label: context.l10n.pmPhoneName,
                helper: context.l10n.pmPhoneNameHelp,
                accent: Neon.blue,
              ),
            ),
            const SizedBox(height: 12),
            _NeonFilled(
              gradient: const LinearGradient(colors: [Neon.blue, Neon.violet]),
              lit: canTypePair,
              child: FilledButton.icon(
                key: const ValueKey('phone.pair.manual.connect'),
                onPressed: canTypePair ? () => unawaited(_toggle()) : null,
                style: _neonFilledStyle(52),
                icon: const Icon(Icons.link),
                label: Text(context.l10n.pmLinkWithNumbers),
              ),
            ),
          ],
        ),
      ),
      if (_token != null && !_linkUnconfirmed)
        TextButton(
          onPressed: () => setState(() => _fieldsOpen = false),
          style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          child: Text(context.l10n.commonClose),
        ),
    ];
  }

  /// Contenuto di larghezza umana, centrato: su tablet e finestre grandi
  /// smette di stirarsi, su telefono non cambia niente.
  Widget _centered(Widget child, {bool fill = false}) => Align(
    alignment: fill ? Alignment.topCenter : Alignment.center,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: child,
    ),
  );
}

/// Il rosso del «Ferma» e dell'«Annulla»: sempre lo stesso, ovunque.
const _stopGradient = LinearGradient(
  colors: [Color(0xFFE53950), Color(0xFFFF5C7A)],
);

/// Lo stile di un FilledButton che siede su [_NeonFilled]: trasparente,
/// angoli tondi, testo bianco. Il tipo resta FilledButton, quello che i
/// test e TalkBack conoscono.
ButtonStyle _neonFilledStyle(double height) => FilledButton.styleFrom(
  minimumSize: Size.fromHeight(height),
  backgroundColor: Colors.transparent,
  disabledBackgroundColor: Colors.transparent,
  foregroundColor: Colors.white,
  disabledForegroundColor: Colors.white.withValues(alpha: 0.7),
  shadowColor: Colors.transparent,
  textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
);

/// La barra di neon sotto un pulsante: il gradiente e, se acceso, l'alone
/// del suo primo colore. Spento si vela.
class _NeonFilled extends StatelessWidget {
  final Gradient gradient;
  final Widget child;
  final bool lit;

  const _NeonFilled({
    required this.gradient,
    required this.child,
    this.lit = true,
  });

  @override
  Widget build(BuildContext context) => Opacity(
    opacity: lit ? 1 : 0.45,
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: gradient,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          if (lit)
            BoxShadow(
              color: gradient.colors.first.withValues(alpha: 0.45),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
        ],
      ),
      child: child,
    ),
  );
}

/// Cosa resta di un giro di indirizzi dello stesso computer, che ogni
/// tentativo dopo cancellerebbe: il motivo da dire se nessuno risponde, e
/// se uno ha mostrato un certificato diverso da quello del QR.
class _AddressRound {
  String? _reachedReason;
  String? _relayReason;
  String? _firstReason;
  String? _firstHomeReason;
  var attempts = 0;
  var sawWrongComputer = false;

  /// Il motivo di un indirizzo raggiunto (l'impronta torna) ma muto, in
  /// qualunque ordine: il desktop c'è, e «non riesco a raggiungere» di un
  /// altro indirizzo manderebbe a controllare la rete chi l'ha già
  /// raggiunto. Poi il motivo del punto d'incontro, se provato: vale in
  /// casa e fuori, mentre «stessa Wi-Fi» detto a chi è fuori coi dati
  /// sbaglia strada. Poi il primo indirizzo di casa provato, altrimenti il
  /// primo: non la tailnet, che dopo un collegamento da lì sarebbe nel
  /// campo e a casa col computer spento manderebbe a cercare lei.
  String? get reason =>
      _reachedReason ?? _relayReason ?? _firstHomeReason ?? _firstReason;

  void failed(PhoneAudioSender sender, String host, int port) {
    attempts++;
    final reason = sender.refusalReason;
    if (sender.pinMismatch) sawWrongComputer = true;
    if (!sender.pinMismatch &&
        reason != null &&
        reason != unreachableReason(host, port, sender.words)) {
      _reachedReason ??= reason;
    }
    if (isRelayMarker(host, port)) _relayReason ??= reason;
    _firstReason ??= reason;
    if (!isTailnetAddress(host) &&
        !isRelayMarker(host, port) &&
        !isDirectMarker(host, port)) {
      _firstHomeReason ??= reason;
    }
  }
}

class _ConversationBubble extends StatelessWidget {
  final ConversationEntry entry;

  const _ConversationBubble({required this.entry});

  @override
  Widget build(BuildContext context) {
    final core = entry.fromCore;
    return Align(
      alignment: core ? Alignment.centerLeft : Alignment.centerRight,
      child: Semantics(
        container: true,
        label: '${core ? 'Core' : context.l10n.pmYouSaid}: ${entry.text}',
        child: ExcludeSemantics(
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 3),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            constraints: const BoxConstraints(maxWidth: 300),
            decoration: BoxDecoration(
              color: core
                  ? HudTheme.violet.withValues(alpha: 0.18)
                  : Colors.white.withValues(alpha: 0.08),
              borderRadius: BorderRadius.only(
                topLeft: const Radius.circular(12),
                topRight: const Radius.circular(12),
                bottomLeft: Radius.circular(core ? 3 : 12),
                bottomRight: Radius.circular(core ? 12 : 3),
              ),
            ),
            child: Text(
              entry.text,
              style: TextStyle(
                fontSize: 13,
                height: 1.4,
                color: core ? HudTheme.accentGlow : Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  final SendingState state;
  final String? reason;

  /// Falso quando nessun indirizzo ha risposto: allora il desktop non ha
  /// rifiutato niente, e «Rifiutato» farebbe cercare un codice sbagliato
  /// invece della rete. Vero anche per un certificato diverso da quello del
  /// QR: un computer ha risposto, e «Non raggiungibile» sopra «il computer
  /// risponde con un certificato diverso» si contraddirebbe.
  final bool answered;

  const _StatusCard({required this.state, this.reason, this.answered = true});

  @override
  Widget build(BuildContext context) {
    final (icon, color, title) = switch (state) {
      SendingState.idle => (
        Icons.mic_off,
        Colors.white38,
        context.l10n.pmStateIdle,
      ),
      SendingState.connecting => (
        Icons.wifi_tethering,
        HudTheme.amber,
        context.l10n.pmStateConnecting,
      ),
      // Detto in grande e senza ambiguità: il microfono è aperto.
      SendingState.streaming => (
        Icons.graphic_eq,
        HudTheme.accent,
        context.l10n.pmStateStreaming,
      ),
      SendingState.refused => (
        Icons.error_outline,
        Colors.redAccent,
        answered
            ? context.l10n.pmStateRefused
            : context.l10n.pmStateUnreachable,
      ),
    };

    return NeonGlass(
      padding: const EdgeInsets.all(16),
      // Fermo non brilla: l'alone è per quando succede qualcosa.
      glow: state == SendingState.idle ? null : color,
      border: color.withValues(alpha: 0.45),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color.withValues(alpha: 0.16),
              border: Border.all(color: color.withValues(alpha: 0.5)),
            ),
            child: Icon(icon, color: color, size: 20),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Il titolo dello stato è una regione viva: quando cambia
                // (Mi collego… → Sto trasmettendo) TalkBack lo annuncia.
                Semantics(
                  liveRegion: true,
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: color,
                    ),
                  ),
                ),
                if (state == SendingState.streaming) ...[
                  const SizedBox(height: 4),
                  Text(
                    context.l10n.pmMicOpen('$requiredSampleRate'),
                    style: const TextStyle(fontSize: 12.5, height: 1.35),
                  ),
                ],
                // Il motivo arriva dal desktop così com'è: sa cosa non va e
                // l'ha già scritto per una persona.
                if (reason != null && state == SendingState.refused) ...[
                  const SizedBox(height: 6),
                  Text(
                    reason!,
                    style: const TextStyle(fontSize: 12.5, height: 1.35),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Una via per collegare il computer: numero, titolo, due parole e il suo
/// contenuto, in una lastra di vetro col colore della via.
class _PairWay extends StatelessWidget {
  final String step;
  final IconData icon;
  final Color color;
  final String title;
  final String blurb;
  final Widget child;

  const _PairWay({
    super.key,
    required this.step,
    required this.icon,
    required this.color,
    required this.title,
    required this.blurb,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => NeonGlass(
    glow: color,
    border: color.withValues(alpha: 0.45),
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            NeonIconBadge(icon: icon, color: color, size: 34),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$step · $title',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    blurb,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.72),
                      fontSize: 13,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        child,
      ],
    ),
  );
}
