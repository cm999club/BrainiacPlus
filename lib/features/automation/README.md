# Guida: `lib/features/automation/` — Automazioni

La pagina «Automazioni»: istruzioni che BrainiacPlus esegue a mano («Esegui
ora») o a un'ora (cron), consegnandole all'agente in background. Accesa da
`kAutomationsEnabled` (`lib/core/config/feature_flags.dart`).

Le regole non deducibili (perché lo stato è detto così, cosa sente Orca,
dove stanno le guardie) sono in
`.claude/rules/automazioni.md`. Qui: come è fatto il codice.

## L'idea in cinque righe

1. **Un record, tanti stati derivati.** Il database tiene `Automation` e i
   suoi `AutomationLog`; «in pausa», «pianificata», «bloccata», «affidata
   all'agente» si **calcolano** (`services/automation_run_facts.dart`,
   `services/automation_run_state.dart`), non si salvano.
2. **Un cancello solo.** Se le pianificate possono partire lo dice
   `AutomationGate` (`services/automation_gate.dart`): area accesa ×
   autonomia × `automationEnabled`. Scheda, editor, banner e scheduler lo
   leggono uguale.
3. **Una sola parola per stato.** Parole e glifi vengono da
   `automation_run_state.dart` + `widgets/automation_ink.dart`; riga, editor
   e toast non ne tengono copie (lo controllano le guardie).
4. **«Quando» senza modello.** `services/schedule_parser.dart` legge frasi
   italiane e inglesi in cron; `services/cron_schedule.dart` calcola la
   prossima volta. Il modello serve solo se la frase non si capisce.

5. **Usa solo quello che è stato scelto.** «Strumenti e skill» è un `WorkKit`
   (`lib/features/ai_assistant/models/work_kit.dart`) nel `config`: server MCP, chat
   WhatsApp, skill. Senza, l'automazione lavora come sempre.

## Il percorso di un'automazione

```
editor (widgets/automation_editor.dart)
   └─ AutomationDraft (services/automation_draft.dart) ── build ──► Automation (DB)
                                                                   │
automation_scheduler.dart ── cron ──► core/services/task_scheduler_service.dart
                                                                   │
AutomationController.executeAutomation ──► coda in background (ai_assistant)
                                                                   │
storico (widgets/automation_runs_sheet.dart) ◄── AutomationLog + stato del compito
```

## Da dove entrare

| Vuoi… | Comincia da |
|---|---|
| Cambiare cosa si compila nell'editor | `services/automation_draft.dart`, poi `widgets/automation_editor.dart` |
| Cambiare come si legge «Quando» | `services/schedule_parser.dart` (frase intera, indulgente) e `widgets/schedule_field.dart` (campo «Altro…», severo) |
| Cambiare cosa un'automazione può usare | `widgets/automation_kit_picker.dart`, poi `lib/features/ai_assistant/controllers/kit_run.dart` (controlli prima di partire) |
| Cambiare perché una pianificata non parte | `services/automation_gate.dart`, `AutomationBlock` in `services/automation_run_state.dart` |
| Cambiare una parola o un colore di stato | `services/automation_run_state.dart`, `services/automation_labels.dart`, `widgets/automation_ink.dart` |
| Aggiungere un modello di partenza | `models/automation_templates.dart`, galleria in `widgets/automation_templates_gallery.dart` |
| Far arrivare un'automazione dalla chat o da una rotta | `services/automation_create_args.dart` |

## Mappa dei file

### `models/`
- `automation.dart` — `Automation` e `AutomationLog`, i record del database.
- `automation_enums.dart` — modalità, stato grezzo, servizio, tipo di trigger, categoria.
- `automation_templates.dart` — i modelli da cui partire.

### `services/` — la logica, senza widget
- `automation_draft.dart` — i campi che la persona compila, separati da modulo e record; `build` li porta nel record.
- `automation_create_args.dart` — quello che una rotta o un chip della chat porta all'editor; si accetta qualunque cosa e si ripulisce.
- `automation_gate.dart` — `AutomationGate`, il cancello delle pianificate.
- `automation_run_facts.dart` — lo stato di un'automazione ferma (pausa · pianificata · manuale).
- `automation_run_state.dart` — gruppi della lista, blocchi in ordine, esito dell'ultima esecuzione.
- `automation_run_summary.dart` — lo storico: quante esecuzioni, letture fallite, a cosa porta ogni riga.
- `automation_kit_words.dart` — le parole di «Strumenti e skill»: cosa fa da sola, cosa chiede, cosa manca.
- `automation_labels.dart` — le parole degli esiti e degli errori («Affidata all'agente», non «Riuscita»).
- `automation_origin.dart` — il segno delle attività create da un telefono.
- `cron_schedule.dart` — la prossima esecuzione di un cron, preset e orari.
- `schedule_parser.dart` — da frase a cron, senza modello.

### `controllers/`
- `automation_controller.dart` — `AutomationController`: carica, salva, esegue («Esegui ora» e cron), legge i log.
- `automation_kit_options.dart` — cosa si può scegliere: server MCP, chat, skill, col loro stato.
- `automation_scheduler.dart` — collega i cron a `lib/core/services/task_scheduler_service.dart`; tenuto vivo dalla dashboard.
- `automation_view_providers.dart` — orologio al minuto, riga evidenziata, fuoco della lista, ultima esecuzione.

### `providers/`
- `automation_assistant_provider.dart` — `AutomationAssistantService` sul client LLM condiviso.
- `automation_template_selection_provider.dart` — **codice morto** (vedi sotto).

### `screens/`
- `automation_main_screen.dart` — la pagina: lista, editor, storico, modelli.

### `widgets/`
- `automation_list.dart` — la lista raggruppata, coi tasti per Orca.
- `automation_row.dart` — una riga e i suoi gesti (storico, esegui, sposta).
- `automation_editor.dart` — l'editor, aperto solo da `automationEditorOpenerProvider`.
- `automation_kit_field.dart` — «Strumenti e skill» nell'editor, e cosa manca adesso.
- `automation_kit_picker.dart` — la finestra «Cosa può usare».
- `schedule_field.dart` — il campo «Quando».
- `project_field.dart` — il progetto dove gira, con la cartella che manca.
- `automation_runs_sheet.dart` — il foglio dello storico, con l'esito vero dal compito in background.
- `automation_gate_banner.dart` — cosa ferma le pianificate, sbloccabile in un gesto.
- `automation_templates_gallery.dart` — i modelli eseguibili.
- `automation_phone_confirm.dart` — conferma per i gesti su attività nate dal telefono.
- `automation_feedback.dart` — i toast e gli annunci per Orca.
- `automation_ink.dart` — toni, glifi e tessere di stato dell'area.
- `available_templates_widget.dart` — **codice morto** (vedi sotto).

### Alla radice
- `automation_screen.dart` — **codice morto** (vedi sotto).

## Codice morto noto

`automation_screen.dart`, `widgets/available_templates_widget.dart` e
`providers/automation_template_selection_provider.dart` tengono il vecchio
«Connect X» e non sono raggiungibili dalla pagina nuova. Toglierli chiede
l'ok dell'utente (`.claude/CLAUDE.md`, «Debito noto»).

## Test

- `test/features/automation/` — guardie dell'area (colori, glifi, chiavi
  `auto.`, import, nomi per Orca) in `automation_guards_test.dart`.
- PNG di revisione: `AUTOMATIONS_PNG=<cartella> flutter test test/features/automation/png/`.

## Per approfondire

- `docs/superpowers/specs/2026-11-03-automations-redesign-design.md`
- `docs/superpowers/specs/2026-12-30-automation-kit-design.md`
- `docs/superpowers/plans/2026-11-03-automations-redesign.md`
- Sul telefono: «Attività» legge le righe da `lib/features/devices/phone_api/automation_rows.dart`.
