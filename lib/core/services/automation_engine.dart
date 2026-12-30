import '../utils/platform_helper.dart';
import '../../features/ai_assistant/models/work_kit.dart';
import '../../features/automation/models/automation.dart';
import '../../features/automation/models/automation_enums.dart';
import '../../features/automation/services/automation_draft.dart';
import '../../features/automation/services/automation_labels.dart'
    show isDatabaseError, withoutExceptionNames;
import 'browser_actions_service.dart';

/// Hands a prompt to the background agent and returns its task id. Injected
/// so the engine stays independent of the AI feature.
typedef AgentTaskDispatcher =
    Future<String> Function(String prompt, {String? projectPath});

/// The same for an automation, with what the person lets it use.
typedef AutomationDispatcher =
    Future<String> Function(String prompt, {String? projectPath, WorkKit? kit});

/// Perché il controllo di sicurezza ha rifiutato il compito `taskId`, o null
/// se non l'ha rifiutato. Iniettato come il dispatcher.
typedef AgentTaskBlockLookup = String? Function(String taskId);

/// The instruction an automation gives the agent, or null when it isn't a
/// prompt-driven one. Pure: `config['prompt']`, trimmed, non-empty.
String? agentPromptOf(Automation automation) {
  final raw = automation.config['prompt'];
  if (raw is! String) return null;
  final prompt = raw.trim();
  return prompt.isEmpty ? null : prompt;
}

/// Il motivo di un fallimento come lo legge una persona: il messaggio
/// dell'errore, senza il nome della classe che `toString()` gli mette
/// davanti («Bad state: », «UnimplementedError: », «Exception: »…) né
/// l'involucro di chi si stampa tra parentesi («PlatformException(…)»):
/// `withoutExceptionNames`, la stessa pulizia dello storico.
///
/// Un guasto del database resta intero, con la classe, il codice e la
/// query («SqfliteFfiException(sqlite_error: 1, …», «DatabaseException(error
/// database_closed)»): lo traduce in italiano chi lo mostra
/// (`explainRunError` per lo storico, il toast e il registro;
/// `explainDatabaseError` per la riga e l'editor quando il database rifiuta
/// una scrittura), e il testo vero resta per «Dettagli tecnici». Tradotto
/// qui, il testo vero si perdeva. Un errore senza messaggio lo dice, senza
/// il nome della sua classe.
///
/// È il motivo che resta nello storico, l'unico che dice perché: prima ci
/// finiva `e.toString()`, e la prima cosa che si leggeva era il nome di una
/// classe Dart.
String failureReason(Object error) {
  final raw = switch (error) {
    StateError(:final message) => message,
    // Anche UnimplementedError, che implementa UnsupportedError.
    UnsupportedError(:final message?) => message,
    _ => error.toString(),
  };
  if (isDatabaseError(raw)) return raw.trim();
  final message = withoutExceptionNames(raw);
  return message.isEmpty ? 'Errore senza descrizione.' : message;
}

/// Il motivo di chi arriva a una via dei servizi senza istruzione: nessuna
/// di quelle vie esegue qualcosa, e il servizio non lo mostra più nessuno.
/// Quello che si può correggere è l'istruzione che manca.
const _missingInstruction =
    'Manca l\'istruzione: scrivi cosa deve fare e la eseguirà l\'agente.';

/// Core automation engine with platform-aware execution.
///
/// Two families of automation: service integrations (browser/API/app — only
/// a few browser actions exist today) and **prompt automations**, which hand
/// their instruction to the agent. The second is what makes a schedule
/// useful right now: everything the assistant can do by hand, it can do on a
/// cron.
class AutomationEngine {
  final AutomationDispatcher? _dispatchToAgent;

  /// Perché il controllo di sicurezza ha rifiutato il compito appena
  /// consegnato, o null se non l'ha rifiutato (o non si sa).
  ///
  /// La coda restituisce un id anche a un compito bloccato: lo registra già
  /// fallito, col motivo, e non lo esegue mai. Il motore, che vede solo
  /// l'id, lo segnava «Riuscita». Facoltativo come il dispatcher: senza, si
  /// resta al comportamento di prima.
  final AgentTaskBlockLookup? _blockedReasonOf;

  AutomationEngine({
    AutomationDispatcher? dispatchToAgent,
    AgentTaskBlockLookup? blockedReasonOf,
  }) : _dispatchToAgent = dispatchToAgent,
       _blockedReasonOf = blockedReasonOf;

  /// Esegue un'automazione e dice com'è andata, senza mai lanciare: ogni
  /// fallimento diventa un log `failed` con il suo motivo, così lo storico e
  /// i contatori raccontano la stessa esecuzione.
  Future<AutomationLog> execute(Automation automation) async {
    // La modalità del log parte da quella del record: decidere quella vera
    // può fallire, e quel controllo serve solo a chi non ha un'istruzione.
    // Prima stava qui, fuori dal try: «App» su Linux faceva saltare
    // un'istruzione valida prima ancora di leggerla, senza lasciare un log.
    var log = AutomationLog(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      automationId: automation.id,
      executionMode: automation.preferredMode,
      status: AutomationStatus.running,
      startTime: DateTime.now(),
      steps: [],
    );

    try {
      // A prompt automation is executed by the agent, whatever platform mode
      // the record carries: the instruction IS the automation.
      final prompt = agentPromptOf(automation);
      if (prompt != null) {
        final dispatch = _dispatchToAgent;
        if (dispatch == null) {
          throw StateError(
            'L\'agente non è disponibile: l\'istruzione non è partita.',
          );
        }
        final taskId = await dispatch(
          prompt,
          projectPath: automation.config['projectPath'] as String?,
          kit: WorkKit.fromJson(
            automation.config[AutomationDraft.kitKey],
          )?.copyWith(owner: automation.name),
        );
        log = log.copyWith(result: {'agentTaskId': taskId, 'prompt': prompt});

        // Rifiutato appena consegnato: l'esecuzione è fallita, e il motivo è
        // quello del controllo. L'id resta nel risultato, così lo storico
        // ritrova il compito e il suo stato.
        final blocked = _blockReasonOf(taskId);
        if (blocked != null) {
          final why = blocked.trim();
          return log.copyWith(
            status: AutomationStatus.failed,
            endTime: DateTime.now(),
            errorMessage: why.isEmpty
                ? 'Bloccata dal controllo di sicurezza.'
                : 'Bloccata dal controllo di sicurezza: $why',
          );
        }

        return log.copyWith(
          status: AutomationStatus.completed,
          endTime: DateTime.now(),
          steps: [
            ...log.steps,
            'Affidata all\'agente in background (compito $taskId).',
          ],
        );
      }

      // Determine best execution mode based on platform and preferences
      final mode = _determineExecutionMode(automation);
      log = log.copyWith(executionMode: mode);

      // Execute based on mode
      final result = await _executeWithMode(automation, mode);

      return log.copyWith(
        status: AutomationStatus.completed,
        endTime: DateTime.now(),
        result: result,
        steps: [...log.steps, 'Completata.'],
      );
    } catch (e) {
      // Il motivo e basta: niente nome della classe davanti, e nessun passo
      // che lo ripeta. Lo storico lo mostrava due volte, la seconda in
      // inglese.
      return log.copyWith(
        status: AutomationStatus.failed,
        endTime: DateTime.now(),
        errorMessage: failureReason(e),
      );
    }
  }

  /// Il motivo del rifiuto di `taskId`, se c'è. Una lettura che lancia vale
  /// «non si sa», come una lettura assente: il compito è già consegnato, e
  /// chiamarlo fallito lascerebbe nello storico un'esecuzione fallita con il
  /// compito ancora in corso.
  String? _blockReasonOf(String taskId) {
    try {
      return _blockedReasonOf?.call(taskId);
    } catch (_) {
      return null;
    }
  }

  /// Determine best execution mode based on platform and service
  AutomationMode _determineExecutionMode(Automation automation) {
    // If hybrid mode, choose best option
    if (automation.preferredMode == AutomationMode.hybrid) {
      // Check if service supports API
      if (automation.service.supportsAPI) {
        return AutomationMode.api;
      }

      // Fallback to browser on desktop
      if (PlatformHelper.supportsBrowserAutomation) {
        return AutomationMode.browser;
      }

      // Fallback to app on Android
      if (PlatformHelper.supportsADB) {
        return AutomationMode.app;
      }
    }

    // Validate platform supports requested mode
    final mode = automation.preferredMode;

    if (mode == AutomationMode.browser &&
        !PlatformHelper.supportsBrowserAutomation) {
      throw UnsupportedError(
        'Su ${PlatformHelper.platformName} non so automatizzare il browser.',
      );
    }

    if (mode == AutomationMode.app && !PlatformHelper.supportsADB) {
      throw UnsupportedError(
        'Su ${PlatformHelper.platformName} non so automatizzare le app.',
      );
    }

    return mode;
  }

  /// Execute automation with specified mode
  Future<Map<String, dynamic>> _executeWithMode(
    Automation automation,
    AutomationMode mode,
  ) async {
    switch (mode) {
      case AutomationMode.api:
        return await _executeViaAPI(automation);
      case AutomationMode.browser:
        return await _executeViaBrowser(automation);
      case AutomationMode.app:
        return await _executeViaApp(automation);
      case AutomationMode.hybrid:
        // Try API first
        try {
          return await _executeViaAPI(automation);
        } catch (e) {
          // Fallback to browser/app
          if (PlatformHelper.supportsBrowserAutomation) {
            return await _executeViaBrowser(automation);
          } else if (PlatformHelper.supportsADB) {
            return await _executeViaApp(automation);
          }
          rethrow;
        }
    }
  }

  /// Execute via API (cross-platform)
  Future<Map<String, dynamic>> _executeViaAPI(Automation automation) async {
    // This will be implemented by service-specific handlers
    throw UnimplementedError(_missingInstruction);
  }

  /// Execute via browser automation (Linux/Windows/macOS only)
  Future<Map<String, dynamic>> _executeViaBrowser(Automation automation) async {
    if (!PlatformHelper.supportsBrowserAutomation) {
      throw UnsupportedError(
        'Su ${PlatformHelper.platformName} non so automatizzare il browser.',
      );
    }

    // Use BrowserActionsService for browser-based actions
    final actionType = automation.config['actionType'] as String?;

    if (actionType != null &&
        ['searchFlights', 'openUrl', 'googleSearch'].contains(actionType)) {
      final browserService = BrowserActionsService();
      return await browserService.executeAction(automation);
    }

    // For other services, fall back to platform-specific browser automation
    throw UnimplementedError(_missingInstruction);
  }

  /// Execute via app automation (Android only)
  Future<Map<String, dynamic>> _executeViaApp(Automation automation) async {
    if (!PlatformHelper.supportsADB) {
      throw UnsupportedError(
        'Su ${PlatformHelper.platformName} non so automatizzare le app.',
      );
    }

    // This will be implemented using ADB commands and intents
    throw UnimplementedError(_missingInstruction);
  }

  /// Validate automation can run on current platform
  bool canExecuteOnCurrentPlatform(Automation automation) {
    // Un'istruzione la esegue l'agente su ogni piattaforma: la modalità
    // conta solo senza. Prima questa risposta era «no» per un'istruzione
    // con «App» su Linux, che `execute` ora consegna.
    if (agentPromptOf(automation) != null) return _dispatchToAgent != null;
    try {
      _determineExecutionMode(automation);
      return true;
    } catch (e) {
      return false;
    }
  }

  /// Get recommended execution mode for automation
  AutomationMode getRecommendedMode(Automation automation) {
    return _determineExecutionMode(automation);
  }
}

// Extension to add copyWith to AutomationLog
extension AutomationLogCopyWith on AutomationLog {
  AutomationLog copyWith({
    String? id,
    String? automationId,
    AutomationMode? executionMode,
    AutomationStatus? status,
    DateTime? startTime,
    DateTime? endTime,
    String? errorMessage,
    Map<String, dynamic>? result,
    List<String>? steps,
  }) {
    return AutomationLog(
      id: id ?? this.id,
      automationId: automationId ?? this.automationId,
      executionMode: executionMode ?? this.executionMode,
      status: status ?? this.status,
      startTime: startTime ?? this.startTime,
      endTime: endTime ?? this.endTime,
      errorMessage: errorMessage ?? this.errorMessage,
      result: result ?? this.result,
      steps: steps ?? this.steps,
    );
  }
}
