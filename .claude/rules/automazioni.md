---
paths:
  - "lib/features/automation/**"
  - "lib/core/services/{automation,task_scheduler}*.dart"
---

# Automazioni

- `features/automation/`, accese da `kAutomationsEnabled` in
  `lib/core/config/feature_flags.dart`.
- Pagina `screens/automation_main_screen.dart` (lista, editor, storico,
  modelli).
- Le parole e il glifo di ogni stato vengono da una regola sola,
  `services/automation_run_state.dart` + `widgets/automation_ink.dart`: riga,
  editor e toast non ne tengono copie.
- Cosa lascia partire le pianificate lo dice `services/automation_gate.dart`
  (`AutomationGate`: area accesa × autonomia × `automationEnabled`; lo spiega
  il banner `widgets/automation_gate_banner.dart`);
  `controllers/automation_scheduler.dart` collega i cron a
  `core/services/task_scheduler_service.dart` (tenuto vivo da
  `dashboard_screen.dart`); la «prossima volta» la calcola
  `services/cron_schedule.dart`.
- «Quando» lo legge `services/schedule_parser.dart`, severo nel campo «Altro…»
  e indulgente sulla frase intera della chat (ActionAgent).
- Su Linux a Orca non arrivano regioni vive né nomi dei dialoghi: solo
  etichette e annunci espliciti (`automationLiveRegionsSpoken` in
  `widgets/automation_feedback.dart`).
- Le guardie dell'area (colori, glifi, chiavi `auto.`, import, nomi per Orca)
  stanno in `test/features/automation/automation_guards_test.dart`; PNG su
  richiesta: `AUTOMATIONS_PNG=<cartella> flutter test
  test/features/automation/png/`.
- Design: `docs/superpowers/specs/2026-11-03-automations-redesign-design.md`.

## Codice morto

- Automazioni: riaccese il 2026-11-03, dopo il redesign. La pagina nuova
  non offre più «Connect X» (`isServiceConfigured` vero solo per `custom`):
  resta solo nel codice morto dell'area (`available_templates_widget.dart`,
  `features/automation/automation_screen.dart`,
  `automation_template_selection_provider.dart`). Toglierlo chiede l'ok
  dell'utente.
