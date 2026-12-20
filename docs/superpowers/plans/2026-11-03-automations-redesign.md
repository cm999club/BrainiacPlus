# Automazioni redesign — piano di lavoro

Spec: `docs/superpowers/specs/2026-11-03-automations-redesign-design.md`.
Branch: `feat/automations-redesign` (da `fix/automation-config-json`).
Root R = `/home/utente/BrainiacPlus/.claude/worktrees/planned-activities-feature-test-50fbc3`.

Regole per ogni unità
- Si possiede solo l'elenco di file dell'unità (più i suoi test nuovi).
  Un file non nell'elenco si legge, non si scrive; se serve cambiarlo, lo si
  dice nel resoconto.
- Nessun commit: li fa il coordinatore, uno per unità.
- `kAutomationsEnabled` è `true` nel worktree solo per le prove dal vivo e
  NON si committa. I test non devono dipendere dal suo valore.
- Gate dell'unità: `dart format` sui file toccati, `flutter analyze` pulito
  sui file toccati, `flutter test` dei test dell'unità e di
  `test/features/automation/` verdi.
- Italiano nei testi visibili, «» per le citazioni, niente emoji, niente
  `print`/`debugPrint`, `HudTheme` + `AppIcons` soltanto.

Tipi condivisi già presenti (scritti dal coordinatore prima dell'ondata A)
- `lib/features/automation/services/automation_gate.dart`: `AutomationGate`
  (vedi il file).

## Ondata A — fondamenta e comportamento (in parallelo)

### A1 · Linguaggio del tempo e stato (Dart puro)
File: `lib/features/automation/services/cron_schedule.dart` (nuovo),
`lib/core/utils/relative_future.dart` (nuovo),
`lib/features/automation/services/automation_run_state.dart` (nuovo),
`lib/features/automation/services/automation_labels.dart` (nuovo),
`lib/features/automation/services/automation_draft.dart`, i loro test.

Contratti
```dart
// cron_schedule.dart
String describeCron(String cron);                    // «ogni giorno alle 08:00»
DateTime? nextFireAfter(String cron, DateTime from); // strettamente dopo, null = mai
List<DateTime> nextFires(String cron, DateTime from, {int count = 3});
enum SchedulePreset { manual, hourly, morning, evening, monday, custom }
typedef ClockTime = ({int hour, int minute});
String? presetCron(SchedulePreset preset, {ClockTime? at}); // manual→null, custom→null
({SchedulePreset preset, ClockTime? at}) matchPreset(String? cron);
const ClockTime kMorning = (hour: 8, minute: 0), kEvening = (hour: 20, minute: 0),
    kMonday = (hour: 9, minute: 0);

// relative_future.dart
String formatWhen(DateTime when, {DateTime? now}); // «tra 5 min», «oggi alle 20:00», «domani alle 08:00», «mercoledì alle 08:00», «il 12/11 alle 08:00»
String formatClock(DateTime t);                     // «08:00»

// automation_run_state.dart
enum AutomationBlock { featureOff, autonomy, switchedOff, paused, manualOnly, invalidSchedule, noInstruction }
enum AutomationGroup { needsFix, active, manual, paused }
enum RunOutcome { handedOff, queued, running, completed, failed, needsInput, interrupted, blocked, cancelled }
class LastRun { final RunOutcome outcome; final DateTime at; final String? reason; }
class AutomationRunState {
  final AutomationBlock? block;   // il primo che la ferma, nell'ordine dell'enum
  final DateTime? nextRun;        // solo se block == null
  final AutomationGroup group;
  final LastRun? lastRun;
  String get scheduleLine;        // «Ogni giorno alle 08:00 · prossima domani alle 08:00» | «Solo a mano» | «In pausa · non parte finché non la riattivi» | …
  String get stateWord;           // «Pianificata» | «Solo a mano» | «In pausa» | «Da sistemare» | «Ferma»
  String? get blockSentence;      // frase intera per riepilogo e banner
}
AutomationRunState automationRunState(Automation a,
    {required AutomationGate gate, required DateTime now, LastRun? lastRun});
class AutomationsSummary { final int active; final DateTime? nextRun; final int needsFix; String line(DateTime now); }
AutomationsSummary summarizeAutomations(Iterable<AutomationRunState> states);

// automation_labels.dart
String outcomeWord(RunOutcome o);                 // «Affidata all'agente», «In coda», «In corso», «Completata», «Fallita», «Serve te», «Interrotta», «Bloccata», «Annullata»
class RunErrorExplanation { final String sentence; final bool fixInstruction; final String technical; }
RunErrorExplanation explainRunError(String raw);  // toglie «UnimplementedError: » & co., mappa i casi noti
String categoryLabel(AutomationCategory c);       // italiano, custom → «Altro»

// automation_draft.dart (aggiunte, il resto invariato)
factory AutomationDraft.fromTemplate(AutomationTemplate t);
String get suggestedName;                          // dalle prime parole dell'istruzione, ≤ 40 caratteri
String? blockedReason({required bool creating});   // primo motivo che impedisce di salvare, o null
```
`nextFireAfter` deve dare gli stessi istanti di `package:cron`
(`Schedule.parse(c).shouldRunAt(t)`): ora locale, risoluzione al minuto,
giorno del mese E giorno della settimana, 0 e 7 = domenica, date impossibili
= null, ricerca limitata (≤ 1 ms tipico). I test lo verificano confrontando
con `shouldRunAt` minuto per minuto su finestre campione.

### A2 · Controller, repository, scheduler
File: `lib/features/automation/controllers/automation_controller.dart`,
`lib/features/automation/controllers/automation_scheduler.dart`,
`lib/core/database/automation_repository.dart`, i loro test.

- E2 pausa: `toggleAutomation` deriva `status` come `AutomationDraft.build`
  (inattiva ⇒ paused; attiva ⇒ scheduled se c'è cron, altrimenti idle).
- E3 guardia: `executeAutomation(id)` restituisce
  `Future<RunStart>` (`enum RunStart { started, alreadyRunning, failed }`);
  non riparte se è già in avvio o se il compito della sua ultima esecuzione è
  in coda o in corso (lookup iniettato nel controller: `bool Function(String
  taskId) isTaskAlive`, dal provider della coda).
- E4: dopo l'esecuzione rilegge l'automazione attuale per id e somma
  contatori e `lastRun` lì; lo `status` salvato torna quello di riposo
  derivato (scheduled / idle / paused) — l'esito vive nei log.
- E5: al caricamento, `running` rimasto diventa lo stato di riposo
  derivato.
- E6: ogni eccezione catturata scrive un `AutomationLog` fallito col motivo e
  aggiorna `lastRun`.
- E7: `deleteAutomation` elimina anche i log (`deleteLogsFor(id)` nel
  repository).
- E10: ogni esecuzione aggiunge una voce al Registro attività
  (`ActivityType.automation`, il nome dell'automazione) attraverso il
  controller del registro esistente, se ha un'API per farlo senza toccarne il
  file; altrimenti lo si segnala.
- Provider nuovi in `automation_controller.dart`:
  `automationGateProvider` (`Provider<AutomationGate>` da
  `kAutomationsEnabled` + `extendedSettingsProvider`),
  `automationLastTaskProvider` (`Provider.family<BackgroundTask?, String>`:
  il compito in background dell'ultima esecuzione consegnata),
  `automationBusyProvider` (`Provider.family<bool, String>`).
- `AutomationState.copyWith` deve poter azzerare `error` (`clearError`).
- `automation_scheduler.dart`: usa `AutomationGate` per decidere; la guardia
  E3 vale anche per i fuochi del cron.

### A3 · Motore
File: `lib/core/services/automation_engine.dart` e i suoi test (più, solo se
E9 lo richiede, la firma del dispatcher in `automation_controller.dart` →
in quel caso si descrive la modifica nel resoconto e la applica A2).

- E1: il controllo della modalità dopo quello dell'istruzione; test: prompt
  + `AutomationMode.app` su Linux consegna e registra.
- E8: testi in italiano, niente nome della classe d'eccezione nel messaggio
  salvato, niente passo che ripete l'errore. I test che inchiodano
  `bgtask:123`, `agente non è`, `prompt` restano veri o cambiano di proposito.
- E9: se la consegna risulta bloccata subito dal controllo di sicurezza, il
  log è fallito con il motivo. Se richiede più di un piccolo cambio di firma,
  non farlo e spiegarlo.

## Ondata B — interfaccia (in parallelo, dopo A verde)

Prima dell'ondata il coordinatore crea gli stub con queste firme, così ogni
unità compila mentre le altre lavorano. Ogni unità sostituisce solo i suoi.

```dart
// widgets/automation_editor.dart (B3)
enum AutomationEditorFocus { instruction, schedule }
Future<Automation?> showAutomationEditor(BuildContext context,
    {Automation? original, AutomationDraft? prefill, bool duplicate = false,
     AutomationEditorFocus focus = AutomationEditorFocus.instruction});
// widgets/automation_list.dart (B2)
class AutomationList extends ConsumerWidget { const AutomationList({super.key}); }
// widgets/automation_templates_gallery.dart (B4)
class AutomationTemplatesGallery extends ConsumerWidget { const AutomationTemplatesGallery({super.key}); }
// widgets/automation_runs_sheet.dart (B5)
Future<void> showAutomationHistory(BuildContext context, Automation automation);
```

### B1 · Pagina, navigazione, ingressi
File: `screens/automation_main_screen.dart`,
`services/automation_navigation_service.dart`,
`services/automation_create_args.dart`,
`lib/features/dashboard/screens/dashboard_screen.dart` (solo le righe della
scheda automazioni), `lib/routes/` (solo le voci automazioni),
`lib/core/widgets/app_sidebar.dart`,
`lib/features/dashboard/widgets/hud/dashboard_shortcuts.dart`,
`lib/features/dashboard/board/tiles/quick_actions.dart`,
`lib/features/ai_assistant/services/agent_action_executor.dart`,
`lib/features/ai_assistant/services/action_agent.dart` (etichette),
`widgets/automation_gate_banner.dart` (nuovo), i loro test.

### B2 · Lista e righe
File: `widgets/automation_list.dart`, `widgets/automation_row.dart` (nuovi),
`screens/active_automations_tab.dart` (eliminato, sostituito), test.

### B3 · Editor
File: `widgets/automation_editor.dart`, `widgets/schedule_field.dart`,
`widgets/project_field.dart` (nuovi), `widgets/automation_edit_sheet.dart`
e `screens/create_automation_tab.dart` (eliminati, sostituiti), test
(riscrive `automation_edit_sheet_test`, `template_prefill_test`, il sito
automazioni di `glass_chips_test`).

### B4 · Modelli
File: `widgets/automation_templates_gallery.dart` (nuovo),
`models/automation_templates.dart` (glifo e testi dei 4 eseguibili),
`screens/templates_tab.dart`, `widgets/template_details_bottom_sheet.dart`
(eliminati, sostituiti), test.

### B5 · Storico
File: `widgets/automation_runs_sheet.dart`, `services/automation_run_summary.dart`,
test (`automation_runs_sheet_test`, `automation_run_summary_test`).

## Ondata C — integrazione e prova visiva
Un'unità: analisi completa, tutti i test della feature e dei siti toccati,
guardie (`hud_palette_guard_test`, guardia Lucide della feature), PNG a
1440×900, 1100×760, 560×900 di pagina, editor e storico; critica visiva delle
PNG e correzioni, due giri.

## Ondata D — revisione avversaria
Dimensioni: correttezza, onestà dei testi, design system, accessibilità e
tastiera, test. Ogni rilievo verificato da scettici indipendenti; i
confermati si correggono.

## Chiusura
Gate completi con il flag com'è su main (`false`), poi prova dal vivo con il
flag acceso: creare da modello, creare da zero con «Ogni sera», pausa e
ripresa, «Esegui ora», storico, eliminazione.
