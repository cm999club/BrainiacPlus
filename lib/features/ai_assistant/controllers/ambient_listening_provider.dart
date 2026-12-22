import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/ambient_listening.dart';
import '../../../core/services/audio_source.dart';
import '../../../core/services/device_pairing.dart';
import '../../../core/services/network_audio_source.dart';
import '../../../core/services/tailnet_status.dart';
import '../../../core/config/feature_flags.dart';
import '../../../core/navigation/navigation_service.dart';
import '../../dashboard/controllers/system_metrics_provider.dart';
import '../../devices/providers/relay_providers.dart'
    show relayHostSyncProvider;
import '../../devices/providers/device_link_providers.dart'
    show
        deviceLinkPortSyncProvider,
        deviceLinkServerProvider,
        phoneEventBridgeProvider;
import '../../devices/target/device_target.dart' show deviceTargetSyncProvider;
import '../../settings/providers/extended_settings_provider.dart';
import '../../settings/providers/ambient_ear_toggle.dart';
import '../../settings/providers/voice_status_provider.dart';
import '../models/ai_message.dart';
import '../widgets/chat/ai_chat_panel.dart' show voiceOutputServiceProvider;
import 'ai_chat_controller.dart';
import 'chat_scope.dart'
    show ChatScopeGate, chatTaskRunningProvider, requestChatScope;
import 'chat_sessions_controller.dart';
import 'interaction_broker_provider.dart';
import '../services/spoken_choice.dart';
import '../services/voice_commands.dart';
import 'voice_capture_controller.dart' show voiceInputServiceProvider;

/// What ambient listening is doing right now, for the Core to show.
enum AmbientState {
  /// Turned off by the user.
  off,

  /// On, but nothing to listen with — no microphone, or whisper missing.
  unavailable,

  /// Microphone open, waiting to be addressed.
  listening,

  /// Heard its name and is answering.
  answering,

  /// Just spoke with you: for a few seconds you can carry on without
  /// repeating its name.
  engaged,
}

/// Ogni strada per arrivare a questo computer, nell'ordine di
/// [reachableAddresses]: la tailnet prima della LAN. Il QR le porta tutte,
/// ma quelle di casa per prime: vedi [pairingAddressesProvider].
final reachableAddressesProvider = FutureProvider<List<ReachableAddress>>(
  (ref) => ref.watch(addressLookupProvider)(),
);

/// How the machine's addresses are read. A seam so tests never depend on
/// the interfaces of the machine running them.
final addressLookupProvider =
    Provider<Future<List<ReachableAddress>> Function()>(
      (ref) => reachableAddresses,
    );

/// How often the addresses are re-read.
final addressPollIntervalProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 30),
);

/// Re-reads the machine's addresses on a timer and refreshes
/// [reachableAddressesProvider] only when they actually changed.
///
/// They were read once at launch: a new DHCP lease or Tailscale coming up
/// later left the receiver bound to dead addresses and the QR showing a
/// stale one. «Only when changed» matters: refreshing rebinds the receiver,
/// which drops a phone mid-sentence.
final addressWatchProvider = Provider<void>((ref) {
  final lookup = ref.watch(addressLookupProvider);
  var checking = false;
  final timer = Timer.periodic(ref.watch(addressPollIntervalProvider), (
    _,
  ) async {
    if (checking) return;
    checking = true;
    try {
      final fresh = await lookup();
      final current = ref.read(reachableAddressesProvider).valueOrNull;
      if (current != null && !sameReachableAddresses(current, fresh)) {
        ref.invalidate(reachableAddressesProvider);
      }
    } catch (_) {
      // Interfaces unreadable this time: keep what we have.
    } finally {
      checking = false;
    }
  });
  ref.onDispose(timer.cancel);
});

/// Same addresses of the same kind, in the same order (order is the
/// preference: tailnet first).
bool sameReachableAddresses(
  List<ReachableAddress> a,
  List<ReachableAddress> b,
) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i].address != b[i].address || a[i].kind != b[i].kind) return false;
  }
  return true;
}

/// Come sta la tailnet adesso: attiva, con quanti dispositivi, e quanto
/// manca alla scadenza della chiave.
final tailnetHealthProvider = FutureProvider<TailnetHealth>(
  (ref) => readTailnetHealth(),
);

/// Gli indirizzi da mettere nel QR: tutti, quelli di casa per primi, poi
/// la tailnet.
///
/// In casa il telefono arriva dalla Wi-Fi anche senza Tailscale; fuori casa
/// prova la tailnet. Nessuno dei due vale meno per la sicurezza: il TLS si
/// fissa sull'impronta del certificato che viaggia nel QR, non
/// sull'indirizzo. Mai il loopback né i bridge virtuali, che
/// [reachableAddresses] lascia già fuori.
final pairingAddressesProvider = Provider<List<ReachableAddress>>((ref) {
  final all = ref.watch(reachableAddressesProvider).valueOrNull ?? const [];
  return [
    for (final entry in all)
      if (entry.kind == ReachKind.lan) entry,
    for (final entry in all)
      if (entry.kind == ReachKind.tailnet) entry,
  ];
});

/// Which interfaces the audio receiver binds to.
///
/// **Never `anyIPv4`.** Binding to 0.0.0.0 means listening on every network
/// the machine is attached to, including ones the user never thought about;
/// it is the convenient default that turns a paired-phone feature into an
/// open microphone. Qui si elencano interfacce precise: la LAN di casa, la
/// tailnet (raggiungibile solo dai TUOI dispositivi autorizzati, cifrata da
/// WireGuard) e il loopback. Nessuna di queste è «tutta Internet»: la porta
/// non è mai esposta al router, e il codice di appaiamento resta comunque
/// l'ultimo cancello.
final audioBindAddressesProvider = Provider<List<InternetAddress>>((ref) {
  final reachable =
      ref.watch(reachableAddressesProvider).valueOrNull ?? const [];
  final addresses = <InternetAddress>[];
  for (final entry in reachable) {
    try {
      addresses.add(InternetAddress(entry.address));
    } catch (_) {
      // Indirizzo non parsabile: si prova il prossimo.
    }
  }
  // Il loopback per ultimo: non allarga niente (è questa macchina) e serve
  // agli emulatori Android, che vedono l'host come 10.0.2.2 → 127.0.0.1.
  addresses.add(InternetAddress.loopbackIPv4);
  return addresses;
});

/// The listener itself, wired to the real recorder and whisper.
final ambientListenerProvider = Provider<AmbientListener>((ref) {
  final voice = ref.watch(voiceInputServiceProvider);
  final language = ref.watch(
    extendedSettingsProvider.select((s) => s.voiceInputLanguage),
  );

  final device = ref.watch(
    extendedSettingsProvider.select((s) => s.voiceInputDeviceId),
  );
  // La regola di shouldUseNetworkMic (un collegamento di prima non conta),
  // guardata come un sì o un no: la lista intera ricostruirebbe l'orecchio
  // a ogni «visto adesso» di un telefono.
  final useNetwork = ref.watch(
    extendedSettingsProvider.select(
      (s) => shouldUseNetworkMic(s.micSource, s.linkedDevices),
    ),
  );

  final listener = AmbientListener(
    source: useNetwork
        // La porta è del server dei telefoni, che vive anche a orecchio
        // spento (per appaiare e per dire «non sto ascoltando»): l'orecchio
        // vi si attacca soltanto.
        ? NetworkAudioSource(server: ref.watch(deviceLinkServerProvider))
        : ProcessAudioSource(spawn: Process.start, deviceId: device),
    transcribe: (path) => voice.transcribeFile(path, language: language),
  );
  ref.onDispose(listener.dispose);
  return listener;
});

/// Una frase sentita dal Core, pubblicata reattivamente: la plancia la
/// mostra sotto la sfera e il bottone Invia la usa come materia prima.
/// [addressed] dice se era già rivolta all'assistente (wake word o
/// finestra aperta) — in quel caso è già stata gestita da sola.
class HeardEntry {
  final String transcript;
  final bool addressed;
  final DateTime at;

  const HeardEntry({
    required this.transcript,
    required this.addressed,
    required this.at,
  });
}

/// L'ultima frase sentita, o null se l'orecchio non ha ancora sentito
/// niente. Scritto SOLO da AmbientListeningController.handleHeard.
final ambientHeardProvider = StateProvider<HeardEntry?>((ref) => null);

/// Runs ambient listening and reports its state.
///
/// Deliberately refuses to start when there is nothing real to record from:
/// an indicator saying "in ascolto" over a dead microphone is worse than no
/// indicator, because it is a promise the app cannot keep.
class AmbientListeningController extends StateNotifier<AmbientState> {
  final Ref _ref;
  AmbientListener _listener;

  /// Vero quando UNA sessione vocale è già stata creata per la
  /// conversazione in corso. Non si deduce da `window.isOpen`: la
  /// finestra si apre anche per una chiamata a nome nuda («Brainiac» →
  /// «Dimmi.») e dopo ogni comando vocale, percorsi che non creano
  /// nessuna sessione — la richiesta vera che seguiva finiva così nella
  /// chat del progetto aperto.
  bool _voiceSessionOpen = false;

  /// Il progetto attivo prima che la voce lo azzerasse, da ripristinare
  /// quando la conversazione finisce: senza, l'agente restava puntato
  /// alla sandbox mentre lo schermo mostrava ancora il progetto.
  String? _projectBeforeVoice;
  bool _projectParked = false;

  /// Vero mentre una richiesta è in volo: un secondo segmento che arriva
  /// nel frattempo viene scartato invece di sovrapporsi (due
  /// _handleRequest annidati riaprivano il microfono mentre il Core
  /// stava ancora parlando, e si rispondeva da solo).
  bool _answering = false;

  /// Open after every exchange, so the follow-up does not need the name.
  final ConversationWindow window = ConversationWindow();

  /// Flips the indicator back when the window lapses. Without it the badge
  /// would keep promising a conversation that has already expired.
  Timer? _windowTimer;
  StreamSubscription<AmbientHeard>? _sub;
  StreamSubscription<void>? _died;
  StreamSubscription<String?>? _clientSub;

  AmbientListeningController(this._ref)
    : _listener = _ref.read(ambientListenerProvider),
      super(AmbientState.off);

  /// The last thing heard, addressed to the assistant or not — shown so the
  /// user can see what the machine believes it heard.
  String? lastHeard;

  /// Which microphone is actually open. "In ascolto" without saying from
  /// where is the one thing this indicator must never be — and with a phone
  /// in the picture, "from where" stops being obvious.
  String get sourceLabel => _listener.source.label;

  /// The source the controller is actually driving — the honest answer for
  /// «la porta del telefono è aperta?» nella UI delle impostazioni.
  AudioSource get activeSource => _listener.source;

  /// True when la voce sta arrivando dal telefono: le risposte vanno lì.
  bool get _viaPhone => _listener.source is NetworkAudioSource;

  /// Manda un evento al telefono in streaming, se c'è. No-op altrimenti.
  void _tellPhone(Map<String, Object?> event) {
    final source = _listener.source;
    if (source is NetworkAudioSource) source.sendEvent(event);
  }

  /// Cambia stato E lo dice al telefono: l'indicatore sul telefono deve
  /// essere lo stesso del desktop, non una sua imitazione.
  void _announce(AmbientState next) {
    state = next;
    _tellPhone({'type': 'state', 'value': next.name});
  }

  /// Swaps in the listener the provider has rebuilt (mic source changed,
  /// phone paired or unpaired).
  ///
  /// Without this the controller kept its first listener forever: scegliere
  /// «telefono» come sorgente non apriva la porta finché non si riavviava
  /// l'app — visto dal vivo come «Non riesco a raggiungere …:9465» sul
  /// telefono appena appaiato.
  Future<void> rebind(AmbientListener next) async {
    if (identical(_listener, next)) return;
    await _stop();
    await _died?.cancel();
    _died = null;
    _listener = next;
    if (mounted && state == AmbientState.listening) {
      _announce(AmbientState.off);
    }
  }

  Future<void> sync({
    required bool enabled,
    required bool micUsable,
    String? deviceId,
  }) async {
    if (!enabled) {
      window.close();
      _windowTimer?.cancel();
      endVoiceConversation();
      await _stop();
      _announce(AmbientState.off);
      return;
    }
    if (!micUsable) {
      await _stop();
      _announce(AmbientState.unavailable);
      return;
    }
    if (_listener.isListening) return;

    final started = await _listener.start();
    if (!mounted) return;
    if (!started) {
      _announce(AmbientState.unavailable);
      return;
    }
    _sub = _listener.heard.listen(handleHeard);
    _died ??= _listener.ended.listen((_) {
      if (mounted) _announce(AmbientState.unavailable);
    });
    // Il telefono che si collega adesso non ha visto le transizioni passate:
    // lo stato corrente gli va ripetuto, o resterebbe su «collegato» muto.
    final source = _listener.source;
    if (source is NetworkAudioSource) {
      _clientSub = source.clientChanges.listen((name) {
        if (name != null && mounted) {
          _tellPhone({'type': 'state', 'value': state.name});
          // Il telefono si è appena collegato: il desktop va sul Core vivo,
          // non resta su una pagina di impostazioni. Stesso canale dei
          // comandi vocali «apri la dashboard»: una pagina con modifiche non
          // salvate chiede prima, e un «no» la tiene. Non atteso apposta:
          // il collegamento non aspetta la risposta.
          unawaited(
            NavigationService().navigateFromAnywhere(
              NavigationService.tabDashboard,
            ),
          );
        }
      });
    }
    _announce(AmbientState.listening);
  }

  Future<void> _stop() async {
    await _sub?.cancel();
    _sub = null;
    await _clientSub?.cancel();
    _clientSub = null;
    await _listener.stop();
  }

  /// Pubblico (ex _onHeard) così i test spingono frasi senza un
  /// microfono vero: è il callback della subscription su listener.heard.
  Future<void> handleHeard(AmbientHeard heard) async {
    if (!mounted) return;
    lastHeard = heard.transcript;
    // La plancia vede TUTTO ciò che il Core crede di aver sentito, anche
    // il non indirizzato: senza questo, il bottone Invia non ha materia.
    _ref.read(ambientHeardProvider.notifier).state = HeardEntry(
      transcript: heard.transcript,
      addressed: heard.addressed || window.isOpen,
      at: DateTime.now(),
    );

    // Everything is transcribed — that is how the name is recognised at all —
    // but only what is addressed to the assistant is acted on. Overheard
    // conversation stays overheard. Inside the conversation window the name
    // is not required: you already have its attention.
    final forMe = heard.addressed || window.isOpen;
    if (!forMe) return;

    // Sul telefono si vede cosa il Core ha capito: senza questo, parlare da
    // un'altra stanza è parlare a un muro che forse ha sentito.
    _tellPhone({'type': 'heard', 'text': heard.transcript});

    final request = heard.addressed
        ? stripWakeWord(heard.transcript)
        : heard.transcript.trim();

    // Called by name and nothing else: acknowledge and wait, instead of
    // asking the model to answer a name.
    if (request.isEmpty) {
      _engage();
      _listener.suspend();
      try {
        // La voce risponde da dove è stata chiamata: se parli dal telefono,
        // «Dimmi.» arriva sul telefono, non nelle casse di una stanza vuota.
        if (_viaPhone) {
          _tellPhone({'type': 'reply', 'text': 'Dimmi.'});
        } else {
          await _ref.read(voiceOutputServiceProvider).speak('Dimmi.');
        }
      } finally {
        await Future<void>.delayed(echoTail);
        _listener.resume();
      }
      return;
    }

    await _handleRequest(request);
  }

  /// Il condotto comune di wake word e bottone Invia: comandi
  /// deterministici prima (un solo esito giusto, zero secondi di LLM),
  /// poi chat + risposta parlata.
  Future<void> _handleRequest(String request) async {
    // Prima di tutto: l'agente aspetta una tua scelta e la frase è quella
    // scelta («la seconda», «blu»). Mai un'approvazione (spec D5).
    if (await _answerPendingQuestion(request)) return;
    final command = matchCommand(request);
    if (command != null) {
      await _runCommand(command);
      return;
    }

    // Una richiesta alla volta: il secondo segmento arrivato mentre il
    // Core parla è quasi sempre l'eco della propria risposta.
    if (_answering) return;

    // Un compito agente tiene la chat: la richiesta aspetta che finisca.
    if (_ref.read(chatTaskRunningProvider)) {
      await _waitForTask(request);
      return;
    }
    _answering = true;

    // Nessuna sessione vocale ancora aperta = conversazione nuova. I
    // follow-up dentro la stessa conversazione restano nella stessa chat.
    if (!_voiceSessionOpen) {
      await startVoiceConversation(request);
      _voiceSessionOpen = true;
    }

    final before = state;
    _announce(AmbientState.answering);
    // Deaf while it thinks and speaks. Reopening the ear only after the
    // last word — plus a short tail for the room's echo — is what keeps the
    // Core from answering itself.
    _listener.suspend();
    try {
      await sendAndSpeak(request);
      // Extended at the end, not at the start: the window should measure
      // silence after the answer, not thinking time before it.
      _engage();
    } finally {
      await Future<void>.delayed(echoTail);
      _answering = false;
      _listener.resume();
      if (mounted) {
        if (_listener.isListening) {
          _announce(
            window.isOpen ? AmbientState.engaged : AmbientState.listening,
          );
        } else if (state == AmbientState.answering) {
          // Invio dal bottone a orecchio chiuso: si torna dov'eravamo,
          // non si resta appesi su «answering».
          _announce(before);
        }
      }
    }
  }

  /// Detto a chi parla mentre un compito agente tiene la chat.
  static const busyWithTask =
      'Sto lavorando a un compito: ti rispondo appena ho finito.';

  /// Le richieste a voce arrivate mentre un compito agente teneva la chat,
  /// nell'ordine in cui sono state dette.
  final List<String> _waitingForTask = [];
  ProviderSubscription<bool>? _taskEnd;

  /// Mette da parte [request] finché il compito agente in corso non finisce.
  ///
  /// Prima la voce apriva comunque una sessione nuova: la chat del compito
  /// si ricostruiva, il controller veniva chiuso e il compito si fermava
  /// («⏹ la chat è stata chiusa»). In un progetto, invece, la risposta
  /// finiva nella chat occupata, intrecciata ai passi del compito. Ora la
  /// richiesta aspetta, chi ha parlato sente perché, e la risposta arriva
  /// quando il compito ha finito.
  Future<void> _waitForTask(String request) async {
    _waitingForTask.add(request);
    _taskEnd ??= _ref.listen<bool>(chatTaskRunningProvider, (_, running) {
      if (running) return;
      _taskEnd?.close();
      _taskEnd = null;
      unawaited(_answerWaiting());
    });
    _listener.suspend();
    try {
      if (_viaPhone) {
        _tellPhone({'type': 'reply', 'text': busyWithTask});
      } else {
        await _ref.read(voiceOutputServiceProvider).speak(busyWithTask);
      }
    } finally {
      await Future<void>.delayed(echoTail);
      _listener.resume();
    }
  }

  /// Il compito è finito: le richieste messe da parte partono una alla
  /// volta. Se nel frattempo ne è partito un altro, aspettano ancora.
  Future<void> _answerWaiting() async {
    while (mounted &&
        _waitingForTask.isNotEmpty &&
        !_ref.read(chatTaskRunningProvider)) {
      await _handleRequest(_waitingForTask.removeAt(0));
    }
  }

  /// Ogni conversazione avviata con la voce apre una chat VERA: sessione
  /// globale dedicata, titolata dalla prima frase, che l'overlay mostra e
  /// che si può riprendere per iscritto. Iniettabile nei test come
  /// sendAndSpeak (il default tocca sessioni e provider reali).
  late Future<void> Function(String request) startVoiceConversation =
      _defaultStartVoiceConversation;

  Future<void> _defaultStartVoiceConversation(String request) async {
    // La conversazione vocale vive nella chat globale: il progetto attivo
    // torna null, così l'overlay aperto dopo mostra QUESTA chat. Il valore
    // precedente si parcheggia e torna a fine conversazione — altrimenti
    // l'agente resta puntato alla sandbox mentre lo schermo mostra ancora
    // il progetto.
    // Attraverso la guardia dello scope: con un compito agente in corso il
    // parcheggio aspetta che finisca, invece di staccargli la chat. Il
    // progetto da ricordare è quello a cui la chat sta andando.
    if (!_projectParked) {
      _projectBeforeVoice = ChatScopeGate.read(_ref.read).effective;
      _projectParked = true;
    }
    requestChatScope(_ref.read, null);
    final sessions = _ref.read(chatSessionsProvider(null).notifier);
    await sessions.ready;
    await sessions.newSession();
    // L'auto-titolo qui, non nella UI: gli invii vocali non passano dal
    // composer, e una plancia di sessioni «Chat N» non racconta niente.
    await sessions.maybeAutoTitle(request);
    // Il controller chat si ricostruisce sulla nuova sessione al primo
    // read; _restore() su una sessione appena nata non trova storia e non
    // tocca i messaggi: inviare subito è sicuro.
  }

  /// Produzione: chat streaming + risposta parlata. Iniettabile nei test —
  /// il vero AiChatController trascina storia, orchestratore e backend.
  late Future<void> Function(String request) sendAndSpeak =
      _defaultSendAndSpeak;

  Future<void> _defaultSendAndSpeak(String request) async {
    final said = await askChat(request);
    if (said != null) await _speakReply(said);
  }

  /// Manda [request] alla chat e aspetta: ciò che chi ha parlato deve
  /// sentire, o null. Iniettabile nei test come [sendAndSpeak].
  late Future<String?> Function(String request) askChat = _defaultAskChat;

  Future<String?> _defaultAskChat(String request) async {
    // La stessa porta del campo di testo: legge la modalità, timbra la
    // sessione e, in Agent, dice che a voce si conversa soltanto.
    await _ref
        .read(aiChatControllerProvider.notifier)
        .sendComposed(request, origin: ComposeOrigin.voice);
    return spokenReply(_ref.read(aiChatControllerProvider).messages);
  }

  /// Quanto resta aperta la chat aperta da un'altra stanza dopo la
  /// risposta: il tempo di sentirla e di aggiungere una domanda.
  static const roomConversation = Duration(seconds: 45);

  Timer? _roomTimer;

  /// Una richiesta detta a un Echo collegato (`core/echo/`): la strada è
  /// quella di una frase detta qui (domanda in attesa, comandi, chat
  /// vocale), ma ciò che si deve sentire torna a chi l'ha chiesto invece
  /// che alle casse del computer. Null: niente da dire.
  ///
  /// Non apre la finestra di conversazione di questo computer: chi è
  /// davanti allo schermo non sta parlando col Core solo perché qualcuno
  /// lo fa in cucina.
  Future<String?> answerFromRoom(String heard) async {
    final request = heard.trim();
    if (!mounted || request.isEmpty) return null;
    if (_takePendingAnswer(request) case final label?) return 'Ok, $label.';
    switch (matchCommand(request)) {
      case VoiceCommand.beQuiet:
        return null;
      case VoiceCommand.stopListening:
        return "Per spegnere il mio microfono premi il tasto sull'Echo.";
      case final command?:
        return _obey(command);
      case null:
        break;
    }
    if (_ref.read(chatTaskRunningProvider)) return roomBusyWithTask;
    if (_answering || _ref.read(aiChatControllerProvider).isLoading) {
      return roomBusy;
    }
    _answering = true;
    _roomTimer?.cancel();
    final before = state;
    try {
      if (!_voiceSessionOpen) {
        await startVoiceConversation(request);
        _voiceSessionOpen = true;
      }
      _announce(AmbientState.answering);
      return await askChat(request);
    } finally {
      _answering = false;
      if (mounted) {
        if (state == AmbientState.answering) _announce(before);
        _roomTimer = Timer(roomConversation, () {
          // Se intanto si parla col computer, la chiude la sua finestra.
          if (mounted && !_answering && !window.isOpen) endVoiceConversation();
        });
      }
    }
  }

  static const roomBusy = 'Sto già rispondendo: riprova tra un momento.';
  static const roomBusyWithTask =
      'Sto lavorando a un compito: riprova quando ho finito.';

  /// Il bottone sulla plancia: invia l'ultima frase sentita nello stesso
  /// condotto della wake word (comandi compresi, risposta parlata
  /// compresa). Ritorna false, onestamente, se non c'è niente da inviare.
  Future<bool> sendHeard() async {
    final entry = _ref.read(ambientHeardProvider);
    if (entry == null) return false;
    // stripWakeWord normalizza (minuscole, via accenti e punteggiatura)
    // per RICONOSCERE il nome: passarci una frase che il nome non ce l'ha
    // spedirebbe al modello un testo mutilato. Si tocca solo quando serve.
    final request = hasWakeWord(entry.transcript)
        ? stripWakeWord(entry.transcript)
        : entry.transcript.trim();
    if (request.isEmpty) return false;
    _tellPhone({'type': 'heard', 'text': entry.transcript});
    await _handleRequest(request);
    return true;
  }

  /// Opens the follow-up window and schedules the indicator's return.
  void _engage() {
    window.open();
    _windowTimer?.cancel();
    _windowTimer = Timer(window.duration, () {
      endVoiceConversation();
      if (mounted && _listener.isListening && !window.isOpen) {
        _announce(AmbientState.listening);
      }
    });
  }

  /// La conversazione vocale è finita: la prossima frase aprirà una
  /// sessione nuova, e il progetto che la voce aveva parcheggiato torna
  /// attivo. Chiamata alla scadenza della finestra e quando l'orecchio si
  /// spegne.
  void endVoiceConversation() {
    _voiceSessionOpen = false;
    if (!_projectParked) return;
    _projectParked = false;
    final previous = _projectBeforeVoice;
    _projectBeforeVoice = null;
    if (previous != null) requestChatScope(_ref.read, previous);
  }

  /// Risponde a voce alla domanda dell'agente che la chat sullo schermo ha
  /// in attesa, e lo dice in due parole. False: la frase non era una scelta.
  Future<bool> _answerPendingQuestion(String request) async {
    final label = _takePendingAnswer(request);
    if (label == null) return false;
    final voice = _ref.read(voiceOutputServiceProvider);
    _engage();
    _listener.suspend();
    try {
      await voice.speak('Ok, $label.');
    } finally {
      await Future<void>.delayed(echoTail);
      _listener.resume();
      if (mounted && _listener.isListening) _announce(AmbientState.engaged);
    }
    return true;
  }

  /// Dà la risposta, se [request] lo è; la scelta fatta, o null.
  String? _takePendingAnswer(String request) {
    final pending = _ref.read(pendingForChatProvider);
    if (pending.isEmpty) return null;
    final hit = spokenAnswerFor(request, pending);
    if (hit == null) return null;
    _ref.read(interactionBrokerProvider).answer(hit.id, hit.answer);
    return hit.label;
  }

  /// Performs a command the app can do by itself and says so briefly.
  Future<void> _runCommand(VoiceCommand command) async {
    final voice = _ref.read(voiceOutputServiceProvider);

    // Obeyed before anything is said, so "taci" takes effect immediately
    // rather than after one more sentence.
    if (command == VoiceCommand.beQuiet) {
      await voice.stop();
      _engage();
      return;
    }

    if (command == VoiceCommand.stopListening) {
      _listener.suspend();
      await voice.speak(command.confirmation);
      setAmbientEar(_ref.read, on: false);
      return;
    }

    final spoken = await _obey(command);
    if (!mounted) return;
    _engage();
    _listener.suspend();
    try {
      if (spoken.isNotEmpty) await voice.speak(spoken);
    } finally {
      await Future<void>.delayed(echoTail);
      _listener.resume();
      if (mounted && _listener.isListening) _announce(AmbientState.engaged);
    }
  }

  /// Opens the tab [command] asks for, or reads the machine: what to say
  /// about it, empty when the person kept a page with unsaved edits.
  Future<String> _obey(VoiceCommand command) async {
    final tab = _tabFor(command);
    // Una schermata messa da parte lo DICE: prima rispondeva col nome
    // della scheda («Terminale.») e non apriva niente.
    final shelved = tab == null ? null : shelvedTabName(tab);
    var spoken = shelved != null
        ? shelvedSentence(tab!, shelved)
        : command == VoiceCommand.systemStatus
        ? _systemStatusSentence()
        : command.confirmation;

    if (tab != null && shelved == null) {
      // Like a click: pages on top close, «dashboard» also closes the chat.
      // A page with unsaved edits asks first, on its own screen, and the
      // Core waits for the answer: after a «no» the page stays and the Core
      // says nothing — no «Dashboard.» for a jump that did not happen.
      final moved = await NavigationService().navigateFromAnywhere(tab);
      if (!moved) spoken = '';
    }
    return spoken;
  }

  int? _tabFor(VoiceCommand command) => switch (command) {
    VoiceCommand.openDashboard => NavigationService.tabDashboard,
    VoiceCommand.openTerminal => NavigationService.tabTerminal,
    VoiceCommand.openAutomations => NavigationService.tabAutomation,
    VoiceCommand.openFiles => NavigationService.tabFiles,
    VoiceCommand.openSettings => NavigationService.tabSettings,
    _ => null,
  };

  /// The real numbers, read now — not a canned "sto bene".
  String _systemStatusSentence() {
    final m = _ref.read(systemMetricsProvider);
    return 'Processore al ${m.cpuUsage.round()} per cento, '
        'memoria al ${m.memoryUsage.round()}, '
        'disco al ${m.diskUsage.round()}.';
  }

  /// How long to stay deaf after the last word, for the room's reverb.
  static const echoTail = Duration(milliseconds: 400);

  /// Being called by name is a request for a spoken answer.
  ///
  /// Said out loud regardless of the global voice-replies preference: that
  /// switch governs the chat you are looking at, and someone who spoke to
  /// the room is not looking at it.
  Future<void> _speakReply(String said) async {
    // Dal telefono si risponde al telefono: il testo viaggia sul socket e
    // lo legge il TTS di Android, non piper in una stanza vuota.
    if (_viaPhone) {
      _tellPhone({'type': 'reply', 'text': said});
      return;
    }
    await _ref.read(voiceOutputServiceProvider).speak(said);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _died?.cancel();
    _windowTimer?.cancel();
    _roomTimer?.cancel();
    super.dispose();
  }
}

final ambientListeningProvider =
    StateNotifierProvider<AmbientListeningController, AmbientState>(
      AmbientListeningController.new,
    );

/// Cosa dice il Core quando gli chiedi una scheda messa da parte: «Il
/// terminale è messo da parte per ora.», «Le automazioni sono messe da
/// parte per ora.» Prima la frase era una sola, e diceva «Le automazioni è
/// messo da parte».
String shelvedSentence(int tab, String name) =>
    tab == NavigationService.tabAutomation
    ? '$name sono messe da parte per ora.'
    : '$name è messo da parte per ora.';

/// What the person who spoke hears of the turn that just ended: the
/// reply, preceded by the notes the chat posted for this request. Null
/// when there is no reply yet.
///
/// In Agent or Plan mode a spoken request runs as a conversation, without
/// tools, and the chat says so in a note just before the request. Only the
/// reply was spoken, so someone talking to the room learnt that nothing
/// ran only if the model happened to say it. A note is posted once per
/// conversation: a later request is answered with the reply alone.
String? spokenReply(List<AiMessage> messages) {
  if (messages.isEmpty || messages.last.role == 'user') return null;
  bool isNote(AiMessage m) => m.role == 'assistant' && m.intent == 'note';
  final asked = messages.lastIndexWhere((m) => m.role == 'user');
  final notes = <String>[];
  if (asked >= 0) {
    var first = asked;
    while (first > 0 && isNote(messages[first - 1])) {
      first--;
    }
    for (var i = first; i < messages.length - 1; i++) {
      if (i != asked && isNote(messages[i])) notes.add(messages[i].content);
    }
  }
  return [...notes, messages.last.content].join('\n\n');
}

/// Keeps ambient listening in step with the settings and the hardware.
///
/// Watched from the dashboard so it starts when the app opens, and reacts to
/// a headset being plugged in without a restart.
/// Cosa serve davvero perché l'orecchio possa aprirsi, data la sorgente.
///
/// Via telefono: whisper + modello (la trascrizione resta locale) — il
/// microfono di questa macchina è irrilevante, il telefono È il microfono.
/// Via microfono locale: tutto il requisito classico di [VoiceStatus].
/// Estratta pura perché è ESATTAMENTE il punto che ha tenuto la porta
/// chiusa al primo collaudo reale: cuffie scollegate → canListen false →
/// porta mai aperta, proprio nel caso per cui il telefono esiste.
bool earUsable({required bool viaPhone, required VoiceStatus? status}) {
  if (status == null) return false;
  return viaPhone ? status.canTranscribe : status.canListen;
}

final ambientListeningSyncProvider = Provider<void>((ref) {
  // Tiene vivo il controllo degli indirizzi finché l'orecchio è gestito.
  ref.watch(addressWatchProvider);
  // E la porta dei telefoni, che segue inviti e dispositivi collegati.
  ref.watch(deviceLinkPortSyncProvider);
  // E il ponte verso il punto d'incontro, che segue la porta.
  ref.watch(relayHostSyncProvider);
  // E gli eventi della chat verso i telefoni con una sessione aperta.
  ref.watch(phoneEventBridgeProvider);
  // E il bersaglio PC/telefono coerente con i dispositivi collegati.
  ref.watch(deviceTargetSyncProvider);
  final enabled = ref.watch(
    extendedSettingsProvider.select((s) => s.ambientListeningEnabled),
  );
  final status = ref.watch(voiceStatusProvider).valueOrNull;
  // La stessa regola di ambientListenerProvider: il requisito segue la
  // sorgente che l'orecchio usa davvero.
  final viaPhone = ref.watch(
    extendedSettingsProvider.select(
      (s) => shouldUseNetworkMic(s.micSource, s.linkedDevices),
    ),
  );
  // Guardato, non letto: quando sorgente o appaiamento cambiano, il listener
  // ricostruito deve arrivare al controller — è questo che apre (o chiude)
  // la porta del telefono senza riavviare l'app.
  final listener = ref.watch(ambientListenerProvider);

  final controller = ref.read(ambientListeningProvider.notifier);
  unawaited(() async {
    await controller.rebind(listener);
    await controller.sync(
      enabled: enabled,
      micUsable: earUsable(viaPhone: viaPhone, status: status),
      deviceId: status?.chosenDeviceId ?? status?.mic.preferred?.id,
    );
  }());
});

/// The phone streaming right now, by name; null when none is. The port
/// being open is not the same as a phone talking into it, and the ear must
/// not claim the second when only the first is true.
final phoneClientProvider = StreamProvider<String?>((ref) async* {
  final server = ref.watch(deviceLinkServerProvider);
  yield server.isStreaming ? server.label : null;
  yield* server.clientChanges;
});

/// Live voice loudness for the Core, 0..1.
///
/// Zero when nothing is listening — an instrument that keeps reacting to a
/// closed microphone would be animating, not answering.
final ambientLevelProvider = StreamProvider<double>((ref) {
  final enabled = ref.watch(
    extendedSettingsProvider.select((s) => s.ambientListeningEnabled),
  );
  if (!enabled) return Stream<double>.value(0);
  return ref.watch(ambientListenerProvider).level;
});
