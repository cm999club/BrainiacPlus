import 'dart:async';

import '../../ai_assistant/models/ai_message.dart';
import 'phone_session_api.dart';

/// La chat che il PC ha detto a ogni telefono all'apertura della sua
/// sessione, finché il PC non cambia chat. Un telefono che torna lì non la
/// riceve di nuovo: la vista che segue il PC, a ogni `focus.changed`, anche
/// uguale, si svuotava e rileggeva tutto, cioè a ogni ritorno dopo Doze o un
/// cambio di Wi-Fi, e su un collegamento che va e viene finiva sullo
/// schermo «Riprova» al posto dei messaggi.
///
/// Si scorda tutto a ogni cambio di chat, anche con i telefoni collegati: un
/// `focus.changed` trasmesso può perdersi su una sessione mezza aperta, il
/// caso solito dopo un salto di rete, mentre quello detto all'apertura parte
/// subito dopo l'«ok» che il telefono ha appena letto. Vive più del ponte:
/// un server ricostruito (indirizzi cambiati) non fa rileggere niente, e un
/// PC riacceso, senza ricordi, la dice a tutti.
class PhoneFocusMemory {
  final Map<String, String> _told = {};

  bool _knows(String deviceId, String focus) => _told[deviceId] == focus;

  void _remember(String deviceId, String focus) => _told[deviceId] = focus;

  void _forget() => _told.clear();
}

/// Traduce quello che succede nella chat del PC negli eventi che il
/// telefono riceve: `chats.changed`, `chat.message`, `chat.delta`,
/// `chat.done`, `focus.changed`, `busy`.
///
/// Pura (niente Riverpod, niente socket): chi la usa le dice cosa è
/// cambiato e le dà dove spingere gli eventi. Così il throttle e le
/// differenze fra uno stato e il successivo si provano con un orologio e
/// dei timer finti.
///
/// Senza sessioni aperte ([hasSessions] falso) non fa niente oltre a
/// ricordare l'ultimo stato: nessun evento si costruisce per un telefono
/// che non c'è, e quando uno arriva la base è l'ultimo stato visto, non la
/// storia intera. Il telefono che arriva quella base la riceve
/// ([onSessionOpened]): quale chat mostra il PC e se il Core lavora.
class PhoneEventBridge {
  PhoneEventBridge({
    required void Function(String event, Map<String, Object?> data) broadcast,
    required bool Function() hasSessions,
    DateTime Function() clock = DateTime.now,
    Timer Function(Duration delay, void Function() callback) createTimer =
        Timer.new,
    this.deltaEvery = const Duration(milliseconds: 150),
    PhoneFocusMemory? focusMemory,
  }) : _broadcast = broadcast,
       _hasSessions = hasSessions,
       _clock = clock,
       _createTimer = createTimer,
       _told = focusMemory ?? PhoneFocusMemory();

  /// Al massimo un `chat.delta` ogni tanto: la risposta cresce di un token
  /// ogni 15 ms, e il telefono non ha bisogno di più di sei aggiornamenti
  /// al secondo per sembrare in diretta.
  final Duration deltaEvery;

  final void Function(String event, Map<String, Object?> data) _broadcast;
  final bool Function() _hasSessions;
  final DateTime Function() _clock;
  final Timer Function(Duration, void Function()) _createTimer;
  final PhoneFocusMemory _told;

  String? _focusKey;
  String? _project;
  String _sessionId = '';

  /// Da quando la chat mostrata è questa: un messaggio più vecchio non è
  /// una novità ma la storia che si sta leggendo dal disco.
  DateTime _since = DateTime.fromMillisecondsSinceEpoch(0);

  /// Id → testo, di ciò che il telefono già conosce di questa chat.
  final Map<String, String> _known = {};

  /// L'ultimo stato visto mentre nessuno ascoltava: la base quando
  /// qualcuno comincia.
  List<AiMessage>? _skipped;

  bool _loading = false;
  bool _task = false;

  /// Il `busy` che i telefoni collegati conoscono. Null = non si sa: nessuna
  /// sessione ascoltava quando è cambiato, e il primo stato con una sessione
  /// parte comunque. Prima restava l'ultimo detto: un compito finito col
  /// telefono via lasciava «occupato», e la prima risposta dopo il ritorno
  /// non si annunciava mai.
  bool? _busySent = false;

  final Map<String, String> _pendingDelta = {};
  DateTime? _lastDeltaAt;
  Timer? _deltaTimer;
  var _disposed = false;

  bool get _busy => _task || _loading;

  /// Lo stato della chat del PC è cambiato. La chat a cui appartiene la
  /// dice [onFocus], mai questo: progetto e sessione cambiano in due
  /// notifiche, e leggerli qui a metà mostrerebbe una chat che non esiste.
  /// Quello che arriva dal disco appena cambiata la chat ha date più
  /// vecchie di [onFocus] e non è una novità.
  void onChatState({required List<AiMessage> messages, required bool loading}) {
    if (_disposed) return;
    if (!_hasSessions()) {
      _skipped = messages;
      _loading = loading;
      _busySent = null;
      return;
    }
    final skipped = _skipped;
    if (skipped != null) {
      _skipped = null;
      _known
        ..clear()
        ..addEntries(skipped.map((m) => MapEntry(m.id, m.content)));
    }

    for (final m in messages) {
      final before = _known[m.id];
      if (before == null) {
        _known[m.id] = m.content;
        if (!m.timestamp.isBefore(_since)) {
          _broadcast('chat.message', {
            'project': _project,
            'sessionId': _sessionId,
            'message': messageJson(m),
          });
        }
      } else if (before != m.content) {
        _known[m.id] = m.content;
        _queueDelta(m.id, m.content);
      }
    }

    final wasLoading = _loading;
    _loading = loading;
    if (wasLoading && !loading) {
      _flushDeltas();
      _broadcast('chat.done', {'project': _project, 'sessionId': _sessionId});
    }
    _sendBusyIfChanged();
  }

  /// Il PC ha cambiato progetto o chat.
  void onFocus({required String? project, required String sessionId}) {
    if (_disposed) return;
    if (!_hasSessions()) {
      _noteFocusSilently(project, sessionId);
      _busySent = null;
      return;
    }
    _syncFocus(project, sessionId);
  }

  /// L'elenco delle chat di [project] è cambiato (nuova, titolo, ultimo uso).
  void onSessionsChanged(String? project) {
    if (_disposed || !_hasSessions()) return;
    _broadcast('chats.changed', {'project': project});
  }

  /// Un compito agente comincia o finisce.
  void onTaskRunning(bool running) {
    if (_disposed) return;
    _task = running;
    if (!_hasSessions()) {
      _busySent = null;
      return;
    }
    _sendBusyIfChanged();
  }

  /// Il bersaglio dell'agente (PC o un telefono) è cambiato: [target] è
  /// `pc` o l'id del dispositivo.
  void onTargetChanged(String target) {
    if (_disposed || !_hasSessions()) return;
    _broadcast('target.changed', {'target': target});
  }

  /// Una sessione di [deviceId] si è appena aperta: un telefono che torna (o
  /// un PC appena acceso, che prende la sua prima chat come base e non la
  /// annuncia). Gli eventi persi mentre era via non si recuperano, quindi le
  /// si dice com'è adesso: se il Core lavora, e quale chat mostra il PC,
  /// salvo che gliel'abbia già detta e da allora non l'abbia cambiata
  /// ([PhoneFocusMemory]). Con [send], a lei sola: gli altri telefoni lo
  /// sanno già. Da lì valgono i cambi.
  void onSessionOpened(
    String deviceId,
    void Function(String event, Map<String, Object?> data) send,
  ) {
    if (_disposed) return;
    final focus = _focusKey;
    if (focus != null) {
      if (!_told._knows(deviceId, focus)) {
        send('focus.changed', {'project': _project, 'sessionId': _sessionId});
      }
      _told._remember(deviceId, focus);
    }
    final busy = _busy;
    send('busy', {'running': busy});
    // Chiusa prima di sentirlo, nessuno lo sa: resta da dire.
    _busySent = _hasSessions() ? busy : null;
  }

  void dispose() {
    _disposed = true;
    _deltaTimer?.cancel();
    _deltaTimer = null;
    _pendingDelta.clear();
  }

  // ---------------------------------------------------------------------

  void _noteFocusSilently(String? project, String sessionId) {
    final key = '$project|$sessionId';
    if (key == _focusKey) return;
    // Un cambio, non la base: nessun telefono sa più dov'è il PC.
    if (_focusKey != null) _told._forget();
    _focusKey = key;
    _project = project;
    _sessionId = sessionId;
    _since = _clock();
    _known.clear();
    _pendingDelta.clear();
  }

  /// Se la chat mostrata è cambiata l'evento parte adesso. La prima volta
  /// non è un cambio: è la base.
  void _syncFocus(String? project, String sessionId) {
    final key = '$project|$sessionId';
    if (key == _focusKey) return;
    final first = _focusKey == null;
    _focusKey = key;
    _project = project;
    _sessionId = sessionId;
    _since = _clock();
    _pendingDelta.clear();
    _deltaTimer?.cancel();
    _deltaTimer = null;
    _known.clear();
    _skipped = null;
    _loading = false;
    if (!first) {
      _told._forget();
      _broadcast('focus.changed', {'project': project, 'sessionId': sessionId});
      _sendBusyIfChanged();
    }
  }

  void _sendBusyIfChanged() {
    final busy = _busy;
    if (busy == _busySent) return;
    _busySent = busy;
    _broadcast('busy', {'running': busy});
  }

  void _queueDelta(String messageId, String text) {
    _pendingDelta[messageId] = text;
    final last = _lastDeltaAt;
    final now = _clock();
    if (last == null || now.difference(last) >= deltaEvery) {
      _flushDeltas();
      return;
    }
    if (_deltaTimer?.isActive ?? false) return;
    _deltaTimer = _createTimer(deltaEvery - now.difference(last), _flushDeltas);
  }

  void _flushDeltas() {
    _deltaTimer?.cancel();
    _deltaTimer = null;
    if (_disposed || _pendingDelta.isEmpty) return;
    final pending = Map.of(_pendingDelta);
    _pendingDelta.clear();
    _lastDeltaAt = _clock();
    if (!_hasSessions()) return;
    pending.forEach((id, text) {
      _broadcast('chat.delta', {
        'project': _project,
        'sessionId': _sessionId,
        'messageId': id,
        'text': text,
      });
    });
  }
}
