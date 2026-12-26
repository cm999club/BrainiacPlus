import 'dart:math';

import '../../../core/services/device_link/linked_device.dart';
import '../../automation/models/automation.dart';
import '../../automation/models/automation_enums.dart';
import '../../automation/services/automation_draft.dart';
import '../../automation/services/automation_gate.dart';
import '../../automation/services/automation_origin.dart';
import '../../automation/services/automation_run_state.dart';
import '../../automation/services/cron_schedule.dart';

/// Una riga di «Attività» come la mostra il PC: lo stato derivato, non il
/// record grezzo. La prossima esecuzione è quella che il cron dà adesso; in
/// pausa vale quello che il PC applica (`isActive` o stato `paused`); un
/// blocco del PC (area spenta, nessuna istruzione, cron che non scatta) si
/// dice per nome. Pura: niente da leggere, niente da scrivere.
Map<String, Object?> phoneAutomationRow(
  Automation a, {
  required AutomationGate gate,
  required DateTime now,
}) {
  final state = automationRunState(a, gate: gate, now: now);
  final paused = !a.isActive || a.status == AutomationStatus.paused;
  return {
    'id': a.id,
    'name': a.name,
    'description': a.description,
    'active': !paused,
    'status': paused ? 'paused' : (state.block?.name ?? a.status.name),
    'blocked': state.block?.name,
    'cron': a.cronSchedule ?? '',
    // La pianificazione in parole: l'app per iPhone e iPad non sa leggere un
    // cron, e la frase giusta la sa già dire il computer.
    'when': describeCron(a.cronSchedule ?? ''),
    'nextRun': state.nextRun?.toUtc().toIso8601String(),
    'lastRun': a.lastRun?.toUtc().toIso8601String(),
    'executionCount': a.executionCount,
    'successCount': a.successCount,
    'failureCount': a.failureCount,
  };
}

/// Quante attività il telefono può avere al PC in tutto: oltre, si rifiuta.
const maxPhoneAutomations = 50;

/// L'attività da salvare per una bozza arrivata dal telefono [by]: la bozza
/// com'è, più da dove viene, in parole (la descrizione, che il PC mostra
/// nelle note e i telefoni sotto il nome) e nei tag (`phoneOriginTag`, la
/// regola dell'area delle automazioni, che la riga del PC legge).
///
/// Qualunque cosa dica la bozza, nasce in pausa, col solo tag di [by] e
/// senza la conferma del PC: quella la scrive solo chi è davanti al PC,
/// prima della sua prima partenza (`AutomationController.confirmPhoneTask`).
Automation phoneCreatedAutomation(
  AutomationDraft draft, {
  required LinkedDevice by,
  required DateTime now,
  required String id,
}) {
  final built = withoutPhoneConfirmation(
    draft.copyWith(isActive: false).build(now: now, id: id),
  );
  // Il nome arriva dal telefono quando si collega: su una riga, tagliato,
  // senza i caratteri che non si vedono, come lo mostra la riga.
  return withPhoneOrigin(
    built.copyWith(
      description: 'Creata dal telefono «${phoneNameShown(by.name)}».',
    ),
    by.id,
  );
}

/// Un id nuovo per un'attività creata dal telefono. Il millisecondo da solo
/// collide se due richieste arrivano nello stesso istante: si aggiunge un
/// numero casuale.
String newPhoneAutomationId(DateTime now, Random random) {
  final salt = random.nextInt(0xFFFFFF).toRadixString(16).padLeft(6, '0');
  return '${now.microsecondsSinceEpoch}-$salt';
}

/// Perché non si crea la bozza, o null se si può creare. Un'attività con lo
/// stesso nome e la stessa pianificazione c'è già; oltre [maxPhoneAutomations]
/// il PC non accetta altro dal telefono.
String? phoneCreateRefusal(List<Automation> existing, AutomationDraft draft) {
  if (existing.length >= maxPhoneAutomations) {
    return 'Ci sono già $maxPhoneAutomations attività: eliminane una sul computer.';
  }
  final name = draft.name.trim().toLowerCase();
  final cron = (draft.resolvedCron ?? '').trim();
  final twin = existing.any(
    (a) =>
        a.name.trim().toLowerCase() == name &&
        (a.cronSchedule?.trim() ?? '') == cron,
  );
  if (twin) {
    return 'C\'è già un\'attività con lo stesso nome e orario.';
  }
  return null;
}
