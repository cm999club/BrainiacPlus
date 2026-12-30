import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/feature_flags.dart';
import '../../../core/database/automation_repository.dart';
import '../../../core/services/automation_engine.dart';
import '../../activity/controllers/activity_log_controller.dart';
import '../../activity/models/activity_entry.dart';
import '../../ai_assistant/controllers/background_agents_provider.dart';
import '../../ai_assistant/models/background_task.dart';
import '../../ai_assistant/models/task_origin.dart';
import '../../ai_assistant/models/work_kit.dart';
import '../../ai_assistant/services/background_agent_queue.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../models/automation.dart';
import '../models/automation_enums.dart';
import '../models/automation_templates.dart';
import '../services/automation_gate.dart';
import '../services/automation_labels.dart';
import '../services/automation_origin.dart';
import '../services/automation_run_facts.dart';
import '../services/automation_run_summary.dart';

/// Com'è andato il tentativo di far partire un'automazione, a mano («Esegui
/// ora») o dal cron.
enum RunStart {
  /// Consegnata: il motore ha restituito un'esecuzione non fallita.
  started,

  /// Non ripartita: sta già partendo, o il compito della sua ultima
  /// esecuzione è ancora in coda o in corso.
  alreadyRunning,

  /// Non è partita: il motore ha fallito (il motivo è nel log), oppure
  /// l'automazione non c'è più.
  failed,

  /// Non è partita, e non ha lasciato niente nello storico: l'ha creata un
  /// telefono e il PC non l'ha ancora confermata (`awaitsPhoneConfirmation`).
  /// Chi la fa partire chiede prima a chi è davanti al PC; una strada che
  /// non chiede si ferma qui.
  unconfirmed,
}

/// State for automation management
class AutomationState {
  final List<Automation> activeAutomations;
  final List<Automation> templates;

  /// Le esecuzioni in memoria: le più recenti di tutte, l'ultima di ogni
  /// automazione anche quando è più vecchia di quelle (così `latestLogOf`
  /// trova sempre quella vera), e quelle registrate dopo il caricamento.
  /// Senza un ordine garantito, una volta sola per id, e al più
  /// [kLogsKeptInMemory] per automazione (`capLogsPerAutomation`): quante ne
  /// chiede lo storico, le 20 che mostra più una per sapere se ce ne sono
  /// altre. Il disco le tiene tutte.
  final List<AutomationLog> logs;
  final bool isLoading;

  /// Perché l'ultima scrittura (creare, modificare, mettere in pausa,
  /// eliminare) non è riuscita, detto per chi la legge.
  ///
  /// Lo scrivono solo le scritture: un caricamento, riuscito o no, non lo
  /// tocca (il suo errore va in [loadError]). Prima un caricamento che
  /// falliva lo sovrascriveva col suo motivo, e uno che riusciva lo
  /// azzerava: finito fra il rifiuto di una modifica e il momento in cui
  /// l'editor ne leggeva il motivo, gliel'aveva già cancellato, e l'editor
  /// diceva «l'automazione non c'è più».
  ///
  /// Se è il motivo della scrittura appena fatta lo dice [refusedWrites], non
  /// il testo: lo stesso guasto due volte di fila lascia le stesse parole.
  final String? error;

  /// Quante scritture il database ha rifiutato da quando il controller c'è:
  /// una in più a ogni rifiuto, anche quando il motivo è lo stesso di prima.
  /// Chi scrive lo legge prima e dopo: se è cresciuto, [error] è del suo
  /// tentativo; se no, la scrittura non ha trovato la riga.
  ///
  /// Prima si confrontava [error] con quello di prima: per identità nella
  /// riga, e lo stesso `StateError` due volte dava la stessa stringa, che
  /// sembrava vecchia («non la trovo più»); per valore nell'editor, e dopo
  /// un interruttore rifiutato dal database una modifica rifiutata per lo
  /// stesso motivo diceva «l'automazione non c'è più».
  final int refusedWrites;

  /// Perché l'ultimo caricamento delle automazioni non è riuscito, o null
  /// se è riuscito. Lo scrivono solo i caricamenti, e solo un caricamento
  /// riuscito lo azzera: nessuna scrittura lo tocca.
  ///
  /// Prima c'era solo [error], e con la lista vuota una creazione rifiutata
  /// faceva dire alla pagina «Non riesco a leggere le automazioni». Il
  /// motivo è già in italiano ([DatabaseErrorExplanation.reason]), con il
  /// testo dell'errore com'è arrivato per «Dettagli tecnici».
  final DatabaseErrorExplanation? loadError;

  /// Le automazioni che stanno partendo adesso: dal clic su «Esegui ora» (o
  /// dallo scatto del cron) alla consegna all'agente. È lo specchio della
  /// guardia del controller, per chi deve disegnarla.
  final Set<String> startingIds;

  const AutomationState({
    this.activeAutomations = const [],
    this.templates = const [],
    this.logs = const [],
    this.isLoading = false,
    this.error,
    this.refusedWrites = 0,
    this.loadError,
    this.startingIds = const {},
  });

  AutomationState copyWith({
    List<Automation>? activeAutomations,
    List<Automation>? templates,
    List<AutomationLog>? logs,
    bool? isLoading,
    String? error,
    // Con il solo `error: null` restava quello di prima: un errore, una
    // volta scritto, non se ne andava più.
    bool clearError = false,
    int? refusedWrites,
    DatabaseErrorExplanation? loadError,
    bool clearLoadError = false,
    Set<String>? startingIds,
  }) {
    return AutomationState(
      activeAutomations: activeAutomations ?? this.activeAutomations,
      templates: templates ?? this.templates,
      logs: logs ?? this.logs,
      isLoading: isLoading ?? this.isLoading,
      error: clearError ? null : (error ?? this.error),
      refusedWrites: refusedWrites ?? this.refusedWrites,
      loadError: clearLoadError ? null : (loadError ?? this.loadError),
      startingIds: startingIds ?? this.startingIds,
    );
  }

  List<Automation> get runningAutomations =>
      activeAutomations.where((a) => a.isRunning).toList();

  List<Automation> get scheduledAutomations =>
      activeAutomations.where((a) => a.isScheduled).toList();

  int get todayExecutions {
    final today = DateTime.now();
    return logs.where((log) {
      return log.startTime.year == today.year &&
          log.startTime.month == today.month &&
          log.startTime.day == today.day;
    }).length;
  }
}

/// Controller for automation management
///
/// Ogni scrittura cambia prima lo stato e subito dopo il disco, partendo
/// dall'automazione com'è nello stato in quel momento: chi scrive dopo —
/// l'interruttore, il modulo, un'esecuzione appena finita — parte da lì, e
/// su disco le scritture arrivano nello stesso ordine. Così nessuna riscrive
/// la parte di un'altra con una copia vecchia.
class AutomationController extends StateNotifier<AutomationState> {
  final AutomationEngine _engine;

  /// Se il compito in background `taskId` è ancora vivo: in coda o in
  /// corso. Iniettato, così il controller non conosce la coda.
  final bool Function(String taskId) _isTaskAlive;

  /// Il Registro attività, dove finisce ogni esecuzione.
  final void Function(ActivityEntry entry)? _onActivity;

  final DateTime Function() _now;

  /// La guardia di «Esegui ora» e del cron: le automazioni che stanno
  /// partendo adesso. Fra il clic e la consegna passano millisecondi, ma due
  /// clic ravvicinati ci stanno tutti e due, e ogni compito in più aspetta
  /// la stessa GPU.
  final Set<String> _starting = {};

  /// I caricamenti in volo, ognuno con quello che è cambiato in memoria
  /// mentre leggeva il disco.
  final List<_LoadWindow> _loads = [];

  late final Future<void> _initialLoad;

  AutomationController(
    this._engine, {
    bool Function(String taskId)? isTaskAlive,
    void Function(ActivityEntry entry)? onActivity,
    DateTime Function()? now,
  }) : _isTaskAlive = isTaskAlive ?? _neverAlive,
       _onActivity = onActivity,
       _now = now ?? DateTime.now,
       super(const AutomationState()) {
    state = state.copyWith(templates: AutomationTemplates.templates);
    _initialLoad = _loadAutomations();
  }

  static bool _neverAlive(String taskId) => false;

  /// Il primo caricamento dal database, per chi deve aspettarlo.
  @visibleForTesting
  Future<void> get initialLoad => _initialLoad;

  /// Scrive lo stato solo se il controller è ancora vivo: un'esecuzione o
  /// una lettura dal database possono finire dopo che l'app l'ha chiuso, e
  /// uno StateNotifier dismesso lancia anche solo a leggerlo.
  void _update(AutomationState Function(AutomationState s) change) {
    if (!mounted) return;
    state = change(state);
  }

  /// Una scrittura che il database ha rifiutato per [e]: il motivo in
  /// [AutomationState.error], e un rifiuto in più in
  /// [AutomationState.refusedWrites].
  void _refused(Object e) => _update(
    (s) =>
        s.copyWith(error: failureReason(e), refusedWrites: s.refusedWrites + 1),
  );

  Automation? _byId(String id) {
    if (!mounted) return null;
    for (final a in state.activeAutomations) {
      if (a.id == id) return a;
    }
    return null;
  }

  /// [automation] al posto di quella con lo stesso id.
  void _put(Automation automation) {
    _noteChanged(automation.id);
    _update(
      (s) => s.copyWith(
        activeAutomations: [
          for (final a in s.activeAutomations)
            a.id == automation.id ? automation : a,
        ],
      ),
    );
  }

  /// Ogni caricamento in volo annota che [id] è cambiata in memoria, o è
  /// nata. L'ultima cosa successa vince: eliminata e poi ricreata è viva.
  void _noteChanged(String id) {
    for (final w in _loads) {
      w.deleted.remove(id);
      w.changed.add(id);
    }
  }

  void _noteDeleted(String id) {
    for (final w in _loads) {
      w.changed.remove(id);
      w.deleted.add(id);
    }
  }

  void _noteLogged(AutomationLog log) {
    for (final w in _loads) {
      w.logged.add(log);
    }
  }

  /// Load automations from database
  ///
  /// La lettura può partire prima delle scritture di un'esecuzione, di un
  /// interruttore o di una creazione ancora in volo: sostituire lo stato con
  /// quella fotografia riportava indietro i contatori e faceva sparire il log
  /// appena registrato, e con lui il compito che la guardia di «Esegui ora»
  /// stava guardando. Quello che è cambiato in memoria mentre si leggeva
  /// resta com'è in memoria: il controller è l'unico che scrive le
  /// automazioni, e scrive prima lì.
  ///
  /// Le esecuzioni lette sono le [_recentLogs] più recenti di tutte, per lo
  /// storico, più l'ultima di ogni automazione: prima c'erano solo le prime,
  /// e un'automazione oraria spingeva fuori dalla finestra l'unico
  /// fallimento di un'altra, che smetteva di essere «da sistemare» e
  /// perdeva la sua «Ultima: …».
  ///
  /// Un errore va in [AutomationState.loadError], e un caricamento riuscito
  /// lo azzera. [AutomationState.error] è delle scritture: il caricamento
  /// non lo scrive e non lo azzera.
  Future<void> _loadAutomations() async {
    _update((s) => s.copyWith(isLoading: true));
    final window = _LoadWindow();
    _loads.add(window);

    try {
      final loaded = await AutomationRepository.getAllAutomations();
      final recent = await AutomationRepository.getAllLogs(limit: _recentLogs);
      final latest = await AutomationRepository.getLatestLogs();
      final automations = [for (final a in loaded) await _settled(a)];

      _update(
        (s) => window
            .over(s, automations, _withLatest(recent, latest))
            .copyWith(isLoading: false, clearLoadError: true),
      );
    } catch (e) {
      _update(
        (s) => s.copyWith(loadError: explainDatabaseError(e), isLoading: false),
      );
    } finally {
      _loads.remove(window);
    }
  }

  /// Quante esecuzioni recenti (di tutte le automazioni) legge un
  /// caricamento, oltre all'ultima di ognuna.
  static const _recentLogs = 100;

  /// [recent] e [latest] insieme, una volta sola per id. L'ultima di ogni
  /// automazione va dopo le altre: `latestLogOf`, a pari ora di partenza,
  /// sceglie l'ultima della lista, e quella è la più recente secondo il
  /// database.
  static List<AutomationLog> _withLatest(
    List<AutomationLog> recent,
    List<AutomationLog> latest,
  ) {
    final latestIds = {for (final l in latest) l.id};
    return [
      for (final l in recent)
        if (!latestIds.contains(l.id)) l,
      ...latest,
    ];
  }

  /// Un'automazione rimasta a metà torna a una sola verità, anche su disco.
  ///
  /// Rimasta «running» — l'app si è chiusa, o è caduta, mentre partiva —
  /// torna allo stato di riposo: prima restava «in corso» per sempre.
  ///
  /// Attiva e «paused» insieme — messa in pausa dal vecchio modulo e
  /// riaccesa dalla vecchia scheda — è in pausa davvero: lo scheduler non la
  /// faceva partire, e la pagina la mostra «In pausa». Lasciata così, il
  /// primo clic su «Riattiva» la metteva in pausa, e un «Esegui ora» la
  /// riaccendeva senza dirlo.
  ///
  /// Creata da un telefono prima che il PC ne scrivesse il tag
  /// (`withLegacyPhoneOrigin`, riconosciuta dall'id) prende il segno del
  /// telefono: da lì aspetta la conferma del PC come le altre, e il cron non
  /// la pianifica. Prima restava senza segno, e una accesa partiva da sola.
  Future<Automation> _settled(Automation automation) async {
    var settled = automation;
    if (settled.status == AutomationStatus.running) {
      settled = _rested(settled);
    } else if (settled.isActive && settled.status == AutomationStatus.paused) {
      settled = _rested(settled.copyWith(isActive: false));
    }
    settled = withLegacyPhoneOrigin(settled);
    if (identical(settled, automation)) return automation;
    try {
      await AutomationRepository.updateAutomation(settled);
    } catch (_) {
      // In memoria è giusta comunque; su disco ci riprova il prossimo
      // caricamento.
    }
    return settled;
  }

  /// Refresh automations from database
  Future<void> refreshAutomations() async {
    await _loadAutomations();
  }

  /// Create a new automation and save to database
  ///
  /// Si aggiunge in testa la riga appena scritta, dove il database mette la
  /// più nuova, invece di rileggere tutto: la rilettura poteva arrivare
  /// prima delle scritture di un'esecuzione in volo, e riportava indietro i
  /// suoi contatori e il suo log.
  ///
  /// Nessuna attività nasce confermata: la conferma del PC la scrive solo
  /// [confirmPhoneTask], e chi crea non la porta con sé (la bozza del
  /// telefono, il modulo, la chat). Una creata da un telefono nasce in pausa,
  /// qualunque cosa dica chi la crea.
  Future<bool> createAutomation(Automation automation) async {
    _update((s) => s.copyWith(clearError: true));
    var created = withoutPhoneConfirmation(automation);
    if (phoneOriginOf(created) != null) {
      created = _rested(created.copyWith(isActive: false));
    }

    try {
      await AutomationRepository.insertAutomation(created);

      _noteChanged(created.id);
      _update(
        (s) => s.copyWith(
          activeAutomations: [
            created,
            for (final a in s.activeAutomations)
              if (a.id != created.id) a,
          ],
        ),
      );

      return true;
    } catch (e) {
      _refused(e);
      return false;
    }
  }

  Future<bool> createFromTemplate(
    String templateId,
    Map<String, dynamic>? config,
  ) async {
    final template = AutomationTemplates.getTemplateById(templateId);
    if (template == null) return false;

    final newAutomation = template.copyWith(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      isTemplate: false,
      config: config ?? template.config,
      status: template.hasSchedule
          ? AutomationStatus.scheduled
          : AutomationStatus.idle,
    );

    return await createAutomation(newAutomation);
  }

  /// Fa partire un'automazione, a mano o dal cron, e dice com'è andata.
  ///
  /// Non riparte se sta già partendo, o se il compito della sua ultima
  /// esecuzione è ancora in coda o in corso: la GPU è una, e un doppio clic
  /// — o un cron più fitto di quanto duri il lavoro — metteva in coda due
  /// compiti uguali.
  ///
  /// Chiesta mentre il primo caricamento legge ancora il disco, lo aspetta:
  /// senza, l'automazione non risultava ancora in memoria e la risposta era
  /// «non c'è più».
  ///
  /// Un'attività creata dal telefono che il PC non ha confermato non parte
  /// ([RunStart.unconfirmed]): la conferma la chiede chi la fa partire a
  /// mano, e il cron non la pianifica nemmeno.
  Future<RunStart> executeAutomation(String id) async {
    await _initialLoad;
    if (_isBusy(id)) return RunStart.alreadyRunning;
    final automation = _byId(id);
    if (automation == null) return RunStart.failed;
    if (awaitsPhoneConfirmation(automation)) return RunStart.unconfirmed;

    _starting.add(id);
    _publishStarting();
    final startedAt = _now();
    try {
      AutomationLog log;
      try {
        log = await _engine.execute(automation);
      } catch (e) {
        // Prima un errore qui contava un fallimento e non lasciava traccia:
        // la scheda diceva «Failed 0/1» e lo storico «Non è mai stata
        // eseguita».
        log = AutomationLog(
          id: '',
          automationId: id,
          executionMode: automation.preferredMode,
          status: AutomationStatus.failed,
          startTime: startedAt,
          endTime: _now(),
          errorMessage: failureReason(e),
        );
      }
      // L'id lo dà il controller, unico per automazione e microsecondo: con
      // i millisecondi del motore due automazioni partite allo stesso scatto
      // del cron collidevano sulla chiave, e la seconda esecuzione spariva
      // dallo storico.
      log = log.copyWith(id: '$id-${startedAt.microsecondsSinceEpoch}');
      await _record(automation, log);
      return log.isFailed ? RunStart.failed : RunStart.started;
    } finally {
      _starting.remove(id);
      _publishStarting();
    }
  }

  bool _isBusy(String id) {
    if (_starting.contains(id)) return true;
    if (!mounted) return false;
    final last = latestLogOf(id, state.logs);
    final taskId = last == null ? null : agentTaskIdOf(last);
    return taskId != null && _isTaskAlive(taskId);
  }

  void _publishStarting() =>
      _update((s) => s.copyWith(startingIds: Set.unmodifiable(_starting)));

  /// Registra un'esecuzione finita: contatori, ultima esecuzione e log.
  ///
  /// I contatori si sommano sull'automazione com'è ADESSO, riletta per id:
  /// durante l'esecuzione può essere stata modificata, messa in pausa o
  /// eliminata, e riscrivere l'istantanea presa alla partenza annullava
  /// quelle modifiche. Lo stato torna quello di riposo: l'esito vive nel
  /// log.
  Future<void> _record(Automation snapshot, AutomationLog log) async {
    final id = snapshot.id;
    // Un controller già chiuso non ha più uno stato da rileggere: resta
    // l'istantanea, che è quello che si scriveva prima.
    final current = mounted ? _byId(id) : snapshot;
    _logActivity(current ?? snapshot, log);
    // Eliminata nel frattempo: niente contatori e niente log. Sarebbe lo
    // storico di un'automazione che non c'è più, e che eliminarla ha appena
    // cancellato.
    if (current == null) return;

    final updated = _rested(current).copyWith(
      executionCount: current.executionCount + 1,
      successCount: current.successCount + (log.isSuccess ? 1 : 0),
      failureCount: current.failureCount + (log.isFailed ? 1 : 0),
      lastRun: log.startTime,
    );
    _noteChanged(id);
    _noteLogged(log);
    _update(
      (s) => s.copyWith(
        activeAutomations: [
          for (final a in s.activeAutomations) a.id == id ? updated : a,
        ],
        logs: capLogsPerAutomation([...s.logs, log]),
      ),
    );

    try {
      final rows = await AutomationRepository.updateAutomation(updated);
      // La riga non c'è più: eliminata mentre si scriveva.
      if (rows == 0) return;
    } catch (_) {
      // Il database ha rifiutato: l'esecuzione c'è stata lo stesso, lo
      // storico in memoria la mostra, e il log si prova a scrivere comunque.
    }
    try {
      await AutomationRepository.insertLog(log);
      // Eliminata mentre il log si scriveva: sarebbe orfano.
      if (mounted && _byId(id) == null) {
        await AutomationRepository.deleteLogsFor(id);
      }
    } catch (_) {
      // Come sopra: resta in memoria fino al prossimo avvio.
    }
  }

  /// Ogni esecuzione entra nel Registro attività, col nome dell'automazione
  /// e com'è andata: prima nessuna lasciava traccia fuori da questa pagina.
  void _logActivity(Automation automation, AutomationLog log) {
    final outcome = log.isFailed
        ? 'fallita'
        : agentTaskIdOf(log) != null
        ? 'affidata all\'agente'
        : 'completata';
    final detail = log.isFailed
        ? (log.errorMessage?.trim().isNotEmpty ?? false)
              // Come lo dice lo storico: il resoconto del controllo di
              // sicurezza arriva in inglese, con emoji e markdown.
              ? explainRunError(log.errorMessage!).sentence
              : 'Non è partita.'
        // L'istruzione consegnata, dal log: quella dell'automazione può
        // essere stata modificata mentre partiva, e il registro direbbe una
        // cosa che l'agente non ha mai ricevuto.
        : _sentPromptOf(log) ??
              agentPromptOf(automation) ??
              automation.description;
    try {
      _onActivity?.call(
        ActivityEntry(
          type: ActivityType.automation,
          title: 'Automazione «${automation.name}»: $outcome',
          description: _clipped(detail),
          timestamp: log.endTime ?? log.startTime,
        ),
      );
    } catch (_) {
      // Il registro è un di più: non deve mai far fallire un'esecuzione.
    }
  }

  /// Mette in pausa o riattiva. Lo stato segue l'interruttore come quando la
  /// si salva dal modulo: in pausa se spenta, pianificata se ha un cron,
  /// manuale se no.
  ///
  /// Prima cambiava solo `isActive`: messa in pausa dal modulo e riattivata
  /// dalla scheda, restava «paused» con l'interruttore acceso, e non partiva
  /// più.
  ///
  /// Falso se non c'è più, come [updateAutomation]: anche se la riga è
  /// sparita dal disco mentre lo stato la credeva viva.
  ///
  /// Falso, senza scrivere niente, anche per riaccendere un'attività creata
  /// dal telefono che il PC non ha confermato: la conferma la chiede chi la
  /// riaccende. Metterla in pausa si può sempre.
  Future<bool> toggleAutomation(String id) async {
    final current = _byId(id);
    if (current == null) return false;
    if (!current.isActive && awaitsPhoneConfirmation(current)) return false;
    final toggled = _rested(current.copyWith(isActive: !current.isActive));
    _put(toggled);

    try {
      final rows = await AutomationRepository.updateAutomation(toggled);
      return rows > 0;
    } catch (e) {
      // Su disco è rimasta com'era: lo stato torna a dirlo.
      final now = _byId(id);
      if (now != null) _put(_rested(now.copyWith(isActive: current.isActive)));
      _refused(e);
      return false;
    }
  }

  /// Lo storico di un'automazione, letto dal database.
  ///
  /// getLogsForAutomation esisteva già — query completa, indice sulla
  /// colonna — e aveva zero chiamanti: gli esiti si scrivevano e non li
  /// leggeva nessuno.
  Future<List<AutomationLog>> logsFor(String automationId, {int limit = 20}) =>
      AutomationRepository.getLogsForAutomation(automationId, limit: limit);

  /// Salva le modifiche a un'automazione esistente. Falso se non c'è più.
  ///
  /// Esisteva già in repository e non la chiamava nessuno: il pulsante
  /// «Edit» era un TODO vuoto, quindi un cron sbagliato si poteva solo
  /// silenziare, mai correggere.
  ///
  /// Un'attività creata dal telefono che il PC non ha confermato non si
  /// accende da qui: il resto del modulo si salva, lei resta in pausa, e la
  /// riga dice che va confermata. Una già accesa resta com'è.
  ///
  /// La conferma del PC e il telefono da cui viene non sono del modulo: si
  /// prendono dall'attività com'è adesso (`withPhoneFieldsOf`). Un modulo non
  /// conferma niente, e uno aperto prima della conferma non la toglie.
  Future<bool> updateAutomation(Automation automation) async {
    final previous = _byId(automation.id);
    // Contatori e ultima esecuzione sono delle esecuzioni, non del modulo:
    // un modulo aperto prima che il cron scattasse li riporterebbe indietro.
    // Senza l'attività in memoria non c'è una conferma da tenere: nessuna.
    var saved = previous == null
        ? withoutPhoneConfirmation(automation)
        : withPhoneFieldsOf(_withRunFields(automation, previous), previous);
    if (saved.isActive &&
        !(previous?.isActive ?? false) &&
        awaitsPhoneConfirmation(saved)) {
      saved = _rested(saved.copyWith(isActive: false));
    }
    _put(saved);

    try {
      final rows = await AutomationRepository.updateAutomation(saved);
      return rows > 0;
    } catch (e) {
      // Su disco è rimasta com'era: lo stato torna a dirlo, tenendo quello
      // che un'esecuzione ha registrato nel frattempo.
      final now = _byId(automation.id);
      if (previous != null && now != null) _put(_withRunFields(previous, now));
      _refused(e);
      return false;
    }
  }

  /// Elimina un'automazione e il suo storico, come il dialogo promette: su
  /// disco nella stessa transazione, e dallo stato insieme ai suoi log.
  Future<bool> deleteAutomation(String id) async {
    try {
      await AutomationRepository.deleteAutomation(id);

      _noteDeleted(id);
      _update(
        (s) => s.copyWith(
          activeAutomations: [
            for (final a in s.activeAutomations)
              if (a.id != id) a,
          ],
          logs: [
            for (final log in s.logs)
              if (log.automationId != id) log,
          ],
        ),
      );

      return true;
    } catch (e) {
      _refused(e);
      return false;
    }
  }

  Future<RunStart> runAutomation(String id) => executeAutomation(id);

  /// La conferma di chi è davanti al PC per un'attività creata dal telefono
  /// [id], data vedendo l'istruzione intera: l'unica strada che la scrive
  /// (`phoneConfirmedKey`, con l'ora). Resta col record, anche dopo un
  /// riavvio, e da lì in poi non si chiede più. Non la accende: chi ha
  /// chiesto la conferma per accenderla o farla partire lo fa dopo.
  ///
  /// Vero se adesso è confermata (anche da prima). Falso se non c'è, se non
  /// viene da un telefono, o se il disco rifiuta: allora in memoria resta da
  /// confermare, come su disco.
  Future<bool> confirmPhoneTask(String id) async {
    await _initialLoad;
    final current = _byId(id);
    if (current == null || phoneOriginOf(current) == null) return false;
    if (phoneConfirmed(current)) return true;
    final confirmed = current.copyWith(
      config: {
        ...current.config,
        phoneConfirmedKey: _now().toUtc().toIso8601String(),
      },
    );
    _put(confirmed);

    void undo() {
      final now = _byId(id);
      if (now != null) _put(withoutPhoneConfirmation(now));
    }

    try {
      final rows = await AutomationRepository.updateAutomation(confirmed);
      if (rows > 0) return true;
      // Sparita dal disco mentre lo stato la credeva viva.
      undo();
      return false;
    } catch (e) {
      undo();
      _refused(e);
      return false;
    }
  }
}

/// Quello che cambia in memoria mentre un caricamento legge il disco, e che
/// la sua lettura, partita prima, non può sapere.
class _LoadWindow {
  /// Create o modificate mentre si leggeva.
  final Set<String> changed = {};

  /// Eliminate mentre si leggeva.
  final Set<String> deleted = {};

  /// Le esecuzioni registrate mentre si leggeva.
  final List<AutomationLog> logged = [];

  /// [loaded] e [logs], letti dal disco, al posto di [s]: per quello che è
  /// cambiato nel frattempo vince la memoria, che lo sa già.
  AutomationState over(
    AutomationState s,
    List<Automation> loaded,
    List<AutomationLog> logs,
  ) {
    final inMemory = {for (final a in s.activeAutomations) a.id: a};
    final loadedIds = {for (final a in loaded) a.id};
    final logIds = {for (final l in logs) l.id};
    return s.copyWith(
      activeAutomations: [
        // Nate mentre si leggeva: in testa, dove il database mette la più
        // nuova.
        for (final a in s.activeAutomations)
          if (changed.contains(a.id) && !loadedIds.contains(a.id)) a,
        for (final a in loaded)
          if (!deleted.contains(a.id))
            changed.contains(a.id) ? (inMemory[a.id] ?? a) : a,
      ],
      logs: capLogsPerAutomation([
        for (final l in logs)
          if (!deleted.contains(l.automationId)) l,
        for (final l in logged)
          if (!logIds.contains(l.id) && !deleted.contains(l.automationId)) l,
      ]),
    );
  }
}

/// [automation] con lo stato di riposo che le spetta.
Automation _rested(Automation automation) =>
    automation.copyWith(status: restingStatus(automation));

/// [target] con i campi che appartengono alle esecuzioni presi da [source].
Automation _withRunFields(Automation target, Automation source) =>
    target.copyWith(
      executionCount: source.executionCount,
      successCount: source.successCount,
      failureCount: source.failureCount,
      lastRun: source.lastRun,
    );

/// L'istruzione che [log] ha consegnato all'agente, come il motore l'ha
/// scritta nel risultato; null se non ne ha.
String? _sentPromptOf(AutomationLog log) {
  final prompt = log.result?['prompt'];
  if (prompt is! String) return null;
  final sent = prompt.trim();
  return sent.isEmpty ? null : sent;
}

/// Quanto può essere lunga la descrizione di una voce del Registro attività,
/// «…» compreso.
const _activityDetailMax = 140;

/// [text] accorciato a [_activityDetailMax] con «…», mai a metà di una
/// coppia surrogata: mezza emoji si disegna come un glifo rotto.
String _clipped(String text) {
  if (text.length <= _activityDetailMax) return text;
  var end = _activityDetailMax - 1;
  final last = text.codeUnitAt(end - 1);
  if (last >= 0xD800 && last <= 0xDBFF) end--;
  return '${text.substring(0, end)}…';
}

/// An automation's prompt handed to the background agent: a program's
/// work, which stays on the local engine even in a cloud project (spec
/// 2026-11-20-cloud-engine-keys, §6.5).
Future<String> dispatchAutomationToAgent(
  BackgroundAgentQueue queue,
  String prompt, {
  String? projectPath,
  WorkKit? kit,
}) async => queue.enqueue(
  prompt,
  projectPath: projectPath,
  kit: kit,
  origin: TaskOrigin.automation,
);

/// Provider for automation controller.
///
/// The engine is handed the background agent queue: an automation carrying a
/// `prompt` is executed by the agent, which is what makes a schedule useful
/// today — everything the assistant can do by hand, it can do on a cron.
final automationControllerProvider =
    StateNotifierProvider<AutomationController, AutomationState>((ref) {
      return AutomationController(
        AutomationEngine(
          dispatchToAgent: (prompt, {projectPath, kit}) =>
              dispatchAutomationToAgent(
                ref.read(backgroundAgentQueueProvider.notifier),
                prompt,
                projectPath: projectPath,
                kit: kit,
              ),
          // La coda dà un id anche al compito che il controllo di sicurezza
          // rifiuta: lo registra già fallito, col motivo, e non lo fa mai
          // partire (`startedAt` resta null). Senza questa lettura il motore
          // contava il rifiuto come una consegna riuscita. Un compito partito
          // e poi fallito non è un rifiuto: il suo esito lo dice il compito.
          blockedReasonOf: (taskId) => ref
              .read(backgroundAgentQueueProvider)
              .tasks
              .where(
                (t) =>
                    t.id == taskId &&
                    t.status == TaskStatus.failed &&
                    t.startedAt == null,
              )
              .firstOrNull
              ?.error,
        ),
        // Letta a ogni partenza, non osservata: osservare la coda
        // ricostruirebbe il controller a ogni passo di ogni compito.
        isTaskAlive: (taskId) => ref
            .read(backgroundAgentQueueProvider)
            .tasks
            .any((t) => t.id == taskId && t.isActive),
        onActivity: (entry) =>
            ref.read(activityLogProvider.notifier).log(entry),
      );
    });

/// Cosa lascia partire le automazioni pianificate, adesso: l'area accesa,
/// un'autonomia che ammetta il lavoro pianificato e l'interruttore generale.
/// Lo leggono lo scheduler, il banner della pagina, le righe e il riepilogo
/// dell'editor, così nessuno dice «pianificata» a un cron che è fermo.
final automationGateProvider = Provider<AutomationGate>(
  (ref) => AutomationGate(
    featureEnabled: kAutomationsEnabled,
    autonomyAllows: ref.watch(
      extendedSettingsProvider.select(
        (s) => s.autonomyLevel.allowsScheduledWork,
      ),
    ),
    switchOn: ref.watch(
      extendedSettingsProvider.select((s) => s.automationEnabled),
    ),
  ),
);

/// Il compito in background dell'ultima esecuzione di un'automazione: quello
/// a cui l'ha consegnata, letto dalla coda per id. Null se l'ultima
/// esecuzione non ha consegnato niente (è fallita prima), o se la coda non
/// lo tiene più (conserva gli ultimi 50 finiti).
///
/// È da qui che si legge l'esito vero: il log dice solo che è stata
/// consegnata.
final automationLastTaskProvider = Provider.family<BackgroundTask?, String>((
  ref,
  automationId,
) {
  final taskId = ref.watch(
    automationControllerProvider.select((s) {
      final last = latestLogOf(automationId, s.logs);
      return last == null ? null : agentTaskIdOf(last);
    }),
  );
  if (taskId == null) return null;
  return ref.watch(
    backgroundAgentQueueProvider.select(
      (q) => q.tasks.where((t) => t.id == taskId).firstOrNull,
    ),
  );
});

/// Se un'automazione è al lavoro: sta partendo, o il compito della sua
/// ultima esecuzione è in coda o in corso. È la stessa guardia che ferma un
/// secondo «Esegui ora» e lo scatto del cron.
final automationBusyProvider = Provider.family<bool, String>((
  ref,
  automationId,
) {
  final starting = ref.watch(
    automationControllerProvider.select(
      (s) => s.startingIds.contains(automationId),
    ),
  );
  if (starting) return true;
  return ref.watch(automationLastTaskProvider(automationId))?.isActive ?? false;
});
