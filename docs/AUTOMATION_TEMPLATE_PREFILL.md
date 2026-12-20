# Partire da un modello

Un modello («Controllo mattutino dei progetti», «Guardia dello spazio su
disco», …) non crea niente da solo: apre l'editor dell'automazione già
compilato, e l'automazione nasce lì, con «Crea automazione», dopo che hai
visto esattamente cosa farà. Il disegno è nella spec
[`superpowers/specs/2026-11-03-automations-redesign-design.md`](superpowers/specs/2026-11-03-automations-redesign-design.md)
(§4 e §5).

## Da dove si parte

- **La galleria «Parti da un modello»** della pagina Automazioni: ogni
  scheda ha «Usa questo modello». La scheda intera è il pulsante: clic,
  Invio o Spazio.
- **I pulsanti «Parti da un modello» dell'editor**, in cima al modulo,
  solo quando l'editor si apre vuoto per crearne una: non modificando, non
  duplicando, non quando arriva già precompilato.

Si offrono solo i modelli che partono davvero,
`AutomationTemplates.runnable` (oggi quattro). Quelli che descrivono
integrazioni restano nel codice (`AutomationTemplates.all`) e non si
mostrano.

Dalla chat («Nuova automazione») o dalla rotta `/automation/create` non si
parte da un modello, ma l'editor si precompila allo stesso modo con quello
che arriva (`AutomationCreateArgs`: istruzione, nome, cron). Se un editor è
già aperto, la richiesta non ne apre un secondo e non si perde: un toast
lo dice, e il suo «Apri», chiuso l'editor, apre quella richiesta
precompilata.

## Cosa si compila

`AutomationDraft.fromTemplate` riempie:

- **Cosa deve fare**: l'istruzione del modello (`prompt`);
- **Quando**: il suo cron (`cronSchedule`), che l'editor mostra col chip
  che gli corrisponde, o con «Altro…» e la sua frase;
- **Nome**: il nome del modello;
- la categoria del modello, che l'interfaccia non mostra, e il servizio
  `custom`.

**Note (facoltative)** non si toccano: un modello non ha note, e la
descrizione della scheda (che dice anche l'ora) non ci finisce. **Su quale
progetto** resta com'è: senza progetto l'agente lavora nella sandbox
`~/BrainiacPlus/agent_workspace`.

Nell'editor, se hai già scritto cosa deve fare, il nome, o scelto un
«Quando» diverso da «Solo a mano», il modello prima chiede «Sostituire
quello che hai scritto?» («Tieni il mio» / «Sostituisci»). Le note da sole
non contano: il modello non le riscrive.

## Dove vive

- I modelli: `lib/features/automation/models/automation_templates.dart`
  (`AutomationTemplates.runnable`).
- Dal modello alla bozza: `lib/features/automation/services/automation_draft.dart`
  (`AutomationDraft.fromTemplate`).
- La galleria: `lib/features/automation/widgets/automation_templates_gallery.dart`
  (`onUse`); la pagina, `lib/features/automation/screens/automation_main_screen.dart`,
  la collega all'editor.
- L'editor: `lib/features/automation/widgets/automation_editor.dart`. Ci si
  arriva da una strada sola, `automationEditorOpenerProvider`
  (`AutomationEditorOpener.open(context, prefill: …)`), che tiene aperto un
  editor alla volta per ogni ingresso; lì ci sono anche i pulsanti «Parti da
  un modello» e la domanda «Sostituire quello che hai scritto?».
- I test: `test/template_prefill_test.dart` (ogni modello, dalla pagina
  vera), e in `test/features/automation/` `automation_templates_gallery_test.dart`,
  `automation_editor_test.dart` e `automation_draft_test.dart`.

Il flusso di prima — la scheda «Create Automation» in inglese, il foglio dei
dettagli (`template_details_bottom_sheet.dart`) e `create_automation_tab.dart`
— non c'è più. `lib/features/automation/providers/automation_template_selection_provider.dart`
è rimasto, ma non lo importa più nessuno.
