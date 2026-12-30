---
paths:
  - "lib/features/automation/**"
  - "lib/core/services/{automation,task_scheduler}*.dart"
---

# Automazioni

Istruzioni che BrainiacPlus esegue a mano o a un'ora, affidandole all'agente
in background. Com'è fatto il codice, file per file:
`lib/features/automation/README.md`. Accese da `kAutomationsEnabled`
(`lib/core/config/feature_flags.dart`).

Pagina: `screens/automation_main_screen.dart` (lista, editor, storico,
modelli).

## Da non rompere

- Una sola parola e un solo glifo per stato:
  `services/automation_run_state.dart` + `widgets/automation_ink.dart`. Riga,
  editor e toast non ne tengono copie.
- Un solo cancello per le pianificate: `AutomationGate`
  (`services/automation_gate.dart`), area accesa × autonomia ×
  `automationEnabled`. Il banner `widgets/automation_gate_banner.dart` lo
  spiega.
- «Quando» lo legge `services/schedule_parser.dart`: severo nel campo
  «Altro…», indulgente sulla frase intera della chat (ActionAgent). Non
  uniformarli.
- Lo scheduler vive con la dashboard: `controllers/automation_scheduler.dart`
  collega i cron a `core/services/task_scheduler_service.dart`, tenuto vivo da
  `dashboard_screen.dart`. La prossima volta la calcola
  `services/cron_schedule.dart`.
- Il lavoro di un'automazione resta sul motore locale (`motori-cloud.md`).
- **Strumenti e skill** (utente, 2026-12-30): quello che un'automazione può
  usare è il suo `WorkKit` (`lib/features/ai_assistant/models/work_kit.dart`, chiave `kit`
  del `config`). Nullo = come prima; scelto = solo quello, controllato a ogni
  chiamata. Uno che non si legge o a cui manca un pezzo ferma il compito, mai
  un ripiego.
- La scelta la scrive solo l'editor del computer: mai un modello di partenza,
  lo strumento `schedule` o il telefono.
- Con WhatsApp nella scelta il compito perde gli strumenti che porterebbero
  fuori i messaggi (`WorkKit.besideMessages`), e ogni messaggio che scrive
  chiede: il testo di un'automazione non è un ordine d'invio.
- Le parole di cosa fa da sola e cosa chiede stanno in
  `services/automation_kit_words.dart`, una copia per editor e lista.

## Sistemi

- Lo scheduler gira dentro l'app: un'app chiusa non esegue niente, su nessun
  sistema.
- **Linux**: a Orca non arrivano regioni vive né nomi dei dialoghi. Servono
  etichette e annunci espliciti (`automationLiveRegionsSpoken`,
  `widgets/automation_feedback.dart`).
- **Telefono**: dalla scheda Attività di Android si creano e si lanciano ora
  (`rules/telefoni.md`).

## Prove

- `test/features/automation/automation_guards_test.dart`: colori, glifi,
  chiavi `auto.`, import, nomi per Orca.
- PNG: `AUTOMATIONS_PNG=<cartella> flutter test
  test/features/automation/png/`.

## Codice morto

- Riaccese il 2026-11-03 dopo il redesign: la pagina nuova non offre più
  «Connect X» (`isServiceConfigured` vero solo per `custom`). Restano senza
  uso `available_templates_widget.dart`,
  `features/automation/automation_screen.dart` e
  `automation_template_selection_provider.dart`: toglierli chiede l'ok
  dell'utente.

## Perché

- `docs/superpowers/specs/2026-11-03-automations-redesign-design.md`,
  `2026-12-30-automation-kit-design.md` (strumenti e skill).
