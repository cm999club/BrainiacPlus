import 'dart:async';

import '../../../core/services/device_link/linked_device.dart';
import '../../ai_assistant/controllers/ai_chat_controller.dart';
import '../../ai_assistant/controllers/chat_scope.dart';
import '../../ai_assistant/controllers/chat_sessions_controller.dart';
import '../../ai_assistant/services/run_inbox.dart' show kMidRunMessageMax;
import 'phone_session_api.dart';

/// Quello che il telefono può **fare** sulla chat del PC: aprirne una nuova
/// e scriverci. Sopra gli stessi controller della chat sul computer — la
/// guardia dello scope, le sessioni, `sendComposed` — così PC e telefono
/// guardano la stessa conversazione e valgono le stesse regole.
///
/// Mai due invii sovrapposti e mai cambiare chat sotto un compito: ogni
/// cambio passa da [ChatScopeGate] e, finché il Core lavora, è `busy`.
/// Cosa fermerebbe un «Ferma» dal telefono, dato lo stato della chat del PC. Una
/// risposta di testo in corso si ferma per prima; altrimenti un compito
/// dell'agente in corso; altrimenti niente. Pura: il PC la prova senza chat.
enum PhoneStopPlan { reply, task, nothing }

PhoneStopPlan phoneStopPlan({
  required bool canStopReply,
  required bool loading,
}) {
  if (canStopReply) return PhoneStopPlan.reply;
  if (loading) return PhoneStopPlan.task;
  return PhoneStopPlan.nothing;
}

class PhoneChatActions {
  PhoneChatActions({
    required ChatScopeReader read,
    required PhoneSessionApi api,
    required LinkedDevice? Function(String deviceId) deviceOf,
  }) : _read = read,
       _api = api,
       _deviceOf = deviceOf;

  final ChatScopeReader _read;
  final PhoneSessionApi _api;
  final LinkedDevice? Function(String deviceId) _deviceOf;

  /// Un invio sta attraversando i suoi await (selezione della sessione):
  /// un secondo, di un altro telefono o dello stesso, aspetterebbe sullo
  /// stato sbagliato.
  var _sending = false;

  /// Una chat nuova in [rawProject] (null = chat libera). Non sposta il PC
  /// su un altro progetto; se il progetto è quello che il PC mostra, il PC
  /// mostra la chat nuova — ed è per questo che con il Core al lavoro è
  /// `busy`: la sua chat non si cambia sotto un compito.
  Future<Map<String, Object?>> newChat(Object? rawProject) async {
    final project = await _api.knownProject(rawProject);
    if (project == _read(activeProjectProvider)) _requireIdle();
    final sessions = _read(chatSessionsProvider(project).notifier);
    await sessions.newSession();
    final created = sessions.current;
    return {
      'sessionId': created.activeId,
      'title': created.sessions
          .firstWhere((s) => s.id == created.activeId)
          .title,
    };
  }

  /// Rinomina una chat: solo il titolo. Non sposta il PC su quella chat e non
  /// si aspetta che il Core sia fermo, perché il titolo non cambia nulla
  /// della conversazione.
  Future<Map<String, Object?>> rename(
    Object? rawProject,
    Object? rawSession,
    String title,
  ) async {
    final project = await _api.knownProject(rawProject);
    final sessionId = _api.checkSessionId(rawSession);
    // Un titolo è una riga: gli a capo e i caratteri di controllo (NUL,
    // override bidi…) diventano spazi o si rifiutano. La lunghezza si conta
    // in caratteri (code point), come sul telefono.
    final trimmed = title.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (trimmed.isEmpty) {
      throw const PhoneApiError('badText', 'Il titolo è vuoto.');
    }
    if (_hasControl(trimmed)) {
      throw const PhoneApiError(
        'badText',
        'Il titolo contiene caratteri che non si vedono.',
      );
    }
    if (trimmed.runes.length > maxPhoneChatTitle) {
      throw PhoneApiError(
        'badText',
        'Il titolo è troppo lungo (massimo $maxPhoneChatTitle caratteri).',
      );
    }
    final sessions = _read(chatSessionsProvider(project).notifier);
    await sessions.ready;
    if (!sessions.current.sessions.any((s) => s.id == sessionId)) {
      throw const PhoneApiError('badSession', 'Questa chat non esiste più.');
    }
    await sessions.rename(sessionId, trimmed);
    return {'sessionId': sessionId, 'title': trimmed};
  }

  static final _control = RegExp(
    r'[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]',
  );
  static bool _hasControl(String s) => _control.hasMatch(s);

  /// Scrive [text] nella chat [rawSession] di [rawProject]: porta il PC su
  /// quella chat e invia come lo farebbe il composer, con origine telefono.
  /// La risposta non si aspetta: arriva per eventi.
  ///
  /// [follow] (`"follow": true` nei parametri di `chat.send`): il telefono
  /// scrive da «Segui il PC», cioè nella chat che crede il PC stia mostrando.
  /// Allora il PC non si sposta mai: se mostra un'altra chat (è cambiata
  /// mentre il telefono era via, o mentre l'invio viaggiava) il messaggio non
  /// parte (`notActive`), e tocca al telefono rileggere `focus.get`. Senza, il
  /// PC va sulla chat nominata, come quando la si apre dall'elenco; se mentre
  /// ci va chi è davanti al PC ne sceglie un'altra, il messaggio non parte
  /// (`notActive`) e il PC resta dove l'ha portato lui.
  Future<Map<String, Object?>> send(
    String deviceId,
    Object? rawProject,
    Object? rawSession,
    String text, {
    bool follow = false,
  }) async {
    final project = await _api.knownProject(rawProject);
    final sessionId = _api.checkSessionId(rawSession);
    if (text.trim().isEmpty) {
      throw const PhoneApiError('badText', 'Il messaggio è vuoto.');
    }
    // Un compito dell'agente legge i messaggi mentre lavora: solo nella chat
    // che il PC mostra, e solo da un telefono che può farlo lavorare.
    if (_read(aiChatControllerProvider.notifier).readsWhileWorking &&
        (_deviceOf(deviceId)?.canRunAgent ?? false) &&
        project == _read(activeProjectProvider) &&
        sessionId == _read(activeChatSessionIdProvider)) {
      if (text.length > kMidRunMessageMax) {
        throw const PhoneApiError(
          'badText',
          'Mentre l\'agente lavora un messaggio può avere al massimo '
              '$kMidRunMessageMax caratteri.',
        );
      }
      await _read(aiChatControllerProvider.notifier).sendComposed(
        text,
        origin: ComposeOrigin.phone,
        allowAgent: true,
        phoneDeviceId: deviceId,
      );
      return {'accepted': true};
    }
    _requireIdle();
    if (_sending) throw _busy;
    _sending = true;
    var keep = false;
    try {
      final sessions = _read(chatSessionsProvider(project).notifier);
      await sessions.ready;
      if (!sessions.current.sessions.any((s) => s.id == sessionId)) {
        throw const PhoneApiError('badSession', 'Questa chat non esiste più.');
      }
      // Dopo gli await: il Core può aver cominciato a lavorare nel mentre.
      _requireIdle();
      if (!follow) {
        // Lo scope cambia subito e la selezione scrive la sessione prima di
        // salvare l'indice: quando torna, il PC mostra questa chat, salvo che
        // qualcuno l'abbia spostato nel frattempo.
        if (!ChatScopeGate.read(_read).request(project)) throw _busy;
        await sessions.select(sessionId);
        // E dopo la selezione: un compito può essere partito nel frattempo.
        _requireIdle();
      }
      // Controllato qui, dopo l'ultimo await e subito prima dell'invio: il PC
      // può aver cambiato chat mentre l'invio aspettava. Da «Segui il PC»
      // perché il telefono non lo sposta mai; senza, perché chi è davanti al
      // PC può averne scelta un'altra mentre la selezione salvava, e il
      // messaggio finirebbe in quella.
      if (project != _read(activeProjectProvider) ||
          sessionId != _read(activeChatSessionIdProvider)) {
        throw _focusMoved;
      }

      final chat = _read(aiChatControllerProvider.notifier);
      // Il guardiano resta alzato finché l'invio non è finito: la chat
      // diventa «occupata» solo dopo la sonda del modello (anche secondi a
      // freddo), e in quella finestra un secondo invio passerebbe.
      keep = true;
      unawaited(
        chat
            .sendComposed(
              text,
              origin: ComposeOrigin.phone,
              // Riletto a ogni invio: spegnere il permesso vale subito, e
              // un dispositivo scollegato nel frattempo non ne ha.
              allowAgent: _deviceOf(deviceId)?.canRunAgent ?? false,
              // Quello che l'agente pianifica per questo invio viene da
              // questo telefono: nasce in pausa, e aspetta il sì del PC.
              phoneDeviceId: deviceId,
            )
            .catchError((Object _) {})
            .whenComplete(() => _sending = false),
      );
      return {'accepted': true};
    } finally {
      if (!keep) _sending = false;
    }
  }

  /// Ferma la risposta che la chat [rawSession] di [rawProject] sta scrivendo.
  /// Solo se è quella che il PC mostra: un'altra chat non si ferma da qui. Una
  /// risposta di testo si ferma e resta quella che è arrivata; un compito
  /// dell'agente si ferma dopo il passo in corso, e il PC scrive che una parte
  /// del lavoro potrebbe essere già applicata. Nessuno dei due si annulla da
  /// solo: il lavoro fatto resta come il PC lo mostra.
  Future<Map<String, Object?>> stop(
    Object? rawProject,
    Object? rawSession,
  ) async {
    final project = await _api.knownProject(rawProject);
    final sessionId = _api.checkSessionId(rawSession);
    if (project != _read(activeProjectProvider) ||
        sessionId != _read(activeChatSessionIdProvider)) {
      throw const PhoneApiError(
        'notActive',
        'Questa chat non è quella che il computer mostra: si ferma dal computer.',
      );
    }
    final chat = _read(aiChatControllerProvider.notifier);
    switch (phoneStopPlan(
      canStopReply: chat.canStopReply,
      loading: _read(aiChatControllerProvider).isLoading,
    )) {
      case PhoneStopPlan.reply:
        chat.stopReply();
        return {'stopped': 'reply'};
      case PhoneStopPlan.task:
        chat.stopAgentTask();
        return {'stopped': 'task'};
      case PhoneStopPlan.nothing:
        return {'stopped': null};
    }
  }

  /// Cosa mostra il PC adesso.
  Map<String, Object?> focus() => {
    'project': _read(activeProjectProvider),
    'sessionId': _read(activeChatSessionIdProvider),
    'busy': _isBusy,
    // Un compito in corso legge i messaggi che arrivano.
    'readsWhileWorking': _read(
      aiChatControllerProvider.notifier,
    ).readsWhileWorking,
  };

  bool get _isBusy =>
      _read(chatTaskRunningProvider) ||
      _read(aiChatControllerProvider).isLoading;

  static const _busy = PhoneApiError(
    'busy',
    'Il Core sta lavorando: aspetta che finisca.',
  );

  static const _focusMoved = PhoneApiError(
    'notActive',
    'Il computer ha cambiato chat: il messaggio non è partito.',
  );

  void _requireIdle() {
    if (_isBusy) throw _busy;
  }
}
