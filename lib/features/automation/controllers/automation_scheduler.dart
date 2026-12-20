import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/automation_engine.dart' show agentPromptOf;
import '../../../core/services/task_scheduler_service.dart';
import '../../settings/models/autonomy_level.dart';
import '../models/automation.dart';
import '../services/automation_origin.dart';
import '../services/schedule_parser.dart';
import 'automation_controller.dart';

/// Se le automazioni pianificate possono partire, viste le impostazioni.
///
/// Due interruttori indipendenti, entrambi vincolanti: il livello di
/// autonomia («solo su richiesta» non pianifica niente) e l'interruttore
/// generale `automationEnabled`. Lo scheduler ora decide con
/// [automationGateProvider], che li legge entrambi insieme all'area accesa.
bool scheduledWorkAllowed({
  required AutonomyLevel level,
  required bool automationEnabled,
}) => level.allowsScheduledWork && automationEnabled;

/// Le automazioni che lo scheduler pianifica davvero, fra [all]: quelle
/// pianificabili (`schedulableAutomations`: attive, non in pausa, non
/// modelli, con un cron) che hanno anche l'istruzione e un cron che
/// [ScheduleParser.isValidCron] accetta.
///
/// Senza istruzione la riga, il riepilogo e l'interruttore dicono «non
/// partirà», e deve essere vero: prima il cron si pianificava lo stesso, e
/// ogni scatto scriveva una fallita, contava un fallimento e riempiva il
/// Registro attività. La regola è quella del motore (`agentPromptOf`), la
/// stessa del difetto «manca l'istruzione».
///
/// Il cron passa dallo stesso controllo della riga, che di uno rifiutato
/// dice «Non partirà: non capisco la pianificazione»: prima bastava che non
/// fosse vuoto, e una forma che package:cron accetta e la riga no (sei
/// campi, per esempio, da una riga di prima) partiva lo stesso.
///
/// Un'attività creata dal telefono che il PC non ha confermato
/// (`awaitsPhoneConfirmation`) non si pianifica: anche una accesa prima di
/// questa regola, che la riga dice da sistemare.
List<Automation> scheduledAutomations(List<Automation> all) => [
  for (final a in schedulableAutomations(all))
    if (agentPromptOf(a) != null &&
        ScheduleParser.isValidCron(a.cronSchedule!) &&
        !awaitsPhoneConfirmation(a))
      a,
];

/// Keeps the live cron schedules in step with the user's automations, and
/// makes a firing schedule actually execute.
///
/// This is the wire that was missing: the UI let you set a schedule, the
/// engine could run an automation, and nothing connected them. Watched (not
/// read) so creating, pausing or deleting an automation reconciles the
/// schedules immediately.
final automationSchedulerProvider = Provider<void>((ref) {
  final scheduler = ref.watch(taskSchedulerProvider);
  // Lo stesso cancello che leggono la pagina e le righe: se lì un'automazione
  // risulta ferma, qui non parte. «Solo su richiesta» deve fermare davvero le
  // automazioni, non solo dirlo: un livello di autonomia che non spegne
  // niente è un'etichetta.
  final gate = ref.watch(automationGateProvider);
  final automations = ref.watch(
    automationControllerProvider.select((s) => s.activeAutomations),
  );

  if (!gate.allowsScheduledWork) {
    scheduler.sync(const [], onFire: (_) async {});
    return;
  }

  // Il container, non ref: lo scatto arriva minuti dopo, anche nella
  // finestra fra un cambio (pausa, eliminazione, cancello chiuso) e il giro
  // dopo di questo provider, quando ref non va più usato. E non solo lì:
  // sync lavora per differenza, quindi un cron rimasto uguale tiene la
  // closure del giro che l'ha pianificato, anche molti giri dopo. Con
  // `ref.read` in debug quella finestra lancia un'asserzione (che lo
  // scheduler inghiotte, e lo scatto salta per caso), in release legge
  // senza controlli. Nessun test lo protegge: non tornare a `ref`.
  final container = ref.container;
  scheduler.sync(
    // sync lavora per differenza: svuotare o riscrivere l'istruzione, o
    // correggere il cron, toglie o rimette la pianificazione al giro dopo.
    scheduledAutomations(automations),
    onFire: (id) async {
      // Allo scatto si rilegge lo stato di adesso, non quello del giro che
      // ha pianificato il cron: pausa, eliminazione e cancello chiuso
      // arrivano allo scheduler solo al suo prossimo giro, e in quella
      // finestra un cron fermo poteva ancora partire. «Esegui ora» non passa
      // di qui e resta com'era.
      if (!container.read(automationGateProvider).allowsScheduledWork) return;
      final current = container
          .read(automationControllerProvider)
          .activeAutomations;
      if (!scheduledAutomations(current).any((a) => a.id == id)) return;
      // executeAutomation is also the guard: a fire while the previous
      // run's task is still queued or running is skipped, exactly like a
      // second «Esegui ora».
      await container
          .read(automationControllerProvider.notifier)
          .executeAutomation(id);
    },
  );
});
