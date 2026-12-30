---
paths:
  - "lib/features/ai_assistant/**"
  - "tool/project_agent_drive_test.dart"
---

# AI assistant

La chat, l'agente che esegue, la coda in background, i sottoagenti, i thread,
gli artefatti e le skill. Codice in `lib/features/ai_assistant/`. Hanno una
regola a parte: comandi (`run-sandbox.md`), segreti (`segreti-in-uscita.md`),
ricerca (`ricerca.md`), browser (`browser.md`), parametri
(`parametri-modello.md`).

## Da non rompere

- Una inferenza per volta: agenti e giri dei thread sono `BackgroundTask`
  della coda seriale, mai in parallelo.
- Il mandato di una run **restringe** cartelle e strumenti, mai li allarga.
- «Sempre per questo progetto» vale solo per un server MCP e sta in
  `~/.brainiac/approvals.json`, mai nel progetto: lì l'agente o un repository
  potrebbero scriverlo.
- La voce risponde alle domande, mai alle approvazioni
  (`services/spoken_choice.dart`).
- In background nessuno risponde: `ask` riceve «decidi tu». Le **conferme dei
  connettori** invece arrivano alla persona (utente, 2026-12-30): card in chat
  e sul Core (`TaskInteractions`, `background_connectors.dart`). Solo per i
  lavori dati da lei (`TaskOrigin.person`) e per le automazioni a cui ha
  scelto gli strumenti (`WorkKit`, `automazioni.md`), mai per i client MCP.
- Un lavoro in background scrive com'è finito nella chat che l'ha dato, e se
  il messaggio ordinato non è partito è **non riuscito**, qualunque cosa dica
  il modello (`whatsapp_aftermath.dart`).
- Niente push da un thread: un progetto va online solo da «Salva versione» o
  dallo strumento `github`, col sì della persona.
- Lo stato di un thread lo dice solo `threadStateOf`; i suoi file stanno in
  `project_threads/` nella cartella dati dell'app, mai in `.brainiac/`.

## Dove sta cosa

| Pezzo | File |
|---|---|
| Loop agentico | `services/agentic_runner.dart` |
| Strumenti: esecuzione, schemi | `services/agent_tool_executor.dart`, `services/agent_tool_schemas.dart` |
| Coda in background, team | `services/background_agent_queue.dart`, `services/team_orchestrator.dart` |
| Domande e conferme in chat | `models/interaction.dart`, `services/interaction_broker.dart` |
| Modello per agente | `../settings/providers/llm_client_provider.dart` |
| Client MCP, trust per server | `mcp/mcp_client.dart`, `mcp/mcp_registry.dart` |
| Libreria MCP, server remoti con OAuth | `mcp/mcp_library.dart`, `mcp/mcp_oauth.dart` |
| Vault Obsidian (proiezione della memoria) | `vault/` |
| Editor dei file, uno solo | `lib/core/widgets/code_editor/` |

- Le run finiscono nel knowledge graph e nella schermata `/agent-runs`.
- Un server MCP nuovo, anche dalla libreria, entra **non fidato**.

## Domande e conferme

- Sono **card in chat**: lo strumento `ask` (1-4 domande, 2-4 opzioni) e le
  conferme di MCP, comandi rischiosi e pacchetti passano dal broker, e l'esito
  resta nella conversazione. Senza una chat sullo schermo si apre un dialogo.
- La card «Tocca a te» passa il browser alla persona (`rules/browser.md`).

## Messaggi mentre lavora

- Un messaggio scritto durante un compito entra nel compito (`RunInbox`,
  `services/run_inbox.dart`): il modello lo legge al passo dopo, e la run non
  si chiude finché ce n'è uno non letto. Non apre un altro turno
  (`AiMessage.opensTurn`).
- Mai dalla voce ambientale né da un telefono senza `canRunAgent`. Fermato il
  compito, un messaggio non letto non riparte da solo.

## Le barre della chat

- In testata sta solo ciò che si guarda spesso: motore e modello caricato
  (`ChatEnginePill`, il resto nel suo menu), browser, voce, conversazioni.
- La modalità Chat · Piano · Agente sta nel riquadro di scrittura
  (`ChatComposerTools`), accanto a dove si scrive (scelta dell'utente,
  2026-12-26).
- «In background» si sceglie per ogni messaggio, dalla freccia accanto a
  Invia: l'interruttore in testata restava acceso senza che si capisse
  (utente, 2026-12-26). Non rimetterlo.
- PNG: `CHAT_BARS_PNG=<cartella> flutter test
  test/features/ai_assistant/chat_bars_png_test.dart`.

## La card del compito

- Dice cosa succede, a che punto è e da quanto (`runCardNow` in
  `widgets/chat/run_card_text.dart`, Dart puro). La barra si riempie solo
  quando qualcuno conta davvero: i passi di ComfyUI, il contesto letto.
- I numeri (tok/s, contesto, GPU, token, autopilota) stanno dietro
  «Dettagli», chiusi di serie; la scelta resta (`runDetailsOpenProvider`).
  A dettagli chiusi si vede comunque ciò che chiede attenzione.
- Con un compito in corso la pausa del modello di testo la dice la card, non
  l'avviso `GpuPausedNotice`.
- PNG di ogni stato: `RUN_CARD_PNG=<cartella> flutter test
  test/features/ai_assistant/run_card_png_test.dart`.

## La risposta di una run

- Una run è **una voce sola** nella chat (`groupChat` in
  `services/agent_turn.dart`, Dart puro): riga dei passaggi, risposta, box dei
  risultati. Prima ogni passo era un messaggio col testo grezzo dello
  strumento, e la risposta ci finiva in mezzo (utente, 2026-12-26).
- I messaggi salvati restano quelli di prima: `splitToolResults` rilegge ciò
  che scrive `toolResultMarkdown`. Chi cambia un formato cambia l'altro
  (`agent_turn_test.dart` li tiene insieme).
- Il grezzo si vede solo a richiesta, dentro il suo passaggio.
- Un box per uno strumento è un `ToolPresenter` in `kToolPresenters`
  (`widgets/chat/tool_presenter.dart`): niente rete mentre disegna, null se
  non sa leggere il risultato.
- I box di WhatsApp, database, ricerca web, pubblicazioni e Instagram sono in
  `tool_boxes/`: `app_results.dart` rilegge il testo che lo strumento ha
  scritto, quindi chi cambia quel testo cambia anche il suo lettore. Una
  migrazione si legge dal suo SQL (`core/supabase/sql_changes.dart`) mentre si
  salva il passaggio: il box dice cosa farebbe, applicarla resta alla persona.
- PNG: `CHAT_TURN_PNG=<cartella> flutter test
  test/features/ai_assistant/chat_turn_png_test.dart`.

## Al lavoro in un altro programma (`tool_activity/`)

- Ogni chiamata a un server MCP si vede in una card, dal vivo e poi chiusa
  nella risposta (utente, 2026-12-28). La scrive `ToolWatch` attorno alla
  chiamata, la tiene `ToolActivity` per `InferenceScope`, solo in memoria.
- La card **non inventa**: parole dalla chiamata, percentuale solo se la dice
  il server, «nella finestra aperta» solo con un collegamento visto davvero.
- `ToolWatch` guarda soltanto. Le uniche chiamate in più sono l'immagine e la
  descrizione del documento, di sola lettura e solo per ArtCraft e Blender.
- Puntatore e riquadri dicono **dove** l'agente ha cambiato qualcosa: vengono
  dal confronto fra la descrizione di prima e quella di dopo
  (`document_marks.dart`). Un'app che non dà misure certe non ne ha: mai un
  puntatore messo a caso.
- Dentro Blender disegna `blender_overlay.dart`, sopra la finestra di
  VectorCraft l'estensione GNOME (`window_pointer.dart` → `agent_marks.js`),
  sull'immagine della card `marked_picture.dart`. Etichette e nomi passano da
  `scrubSecretValues`.
- PNG: `TOOL_WORK_PNG=<cartella> flutter test
  test/features/ai_assistant/tool_work_png_test.dart`. Perché:
  `docs/superpowers/specs/2026-12-28-agents-in-other-programs-design.md`.

## Sottoagenti e squadra

- Quelli del progetto stanno in `.brainiac/agents/<id>.md` (pannello
  «Sottoagenti», `models/project_agent.dart`); il planner usa quelli.
- Pronti all'uso: dieci «Assistenti Plus», uno per linguaggio
  (`models/plus_assistants.dart`), e gli specialisti con solo gli strumenti
  del loro mestiere, di ruolo, per costruire e per i contenuti
  (`models/team_roles.dart`).
- La squadra di serie per ogni tipo di progetto sta in
  `models/project_squad.dart`, al massimo quattro: la GPU fa una inferenza per
  volta e i membri lavorano a turno. Perché:
  `docs/superpowers/specs/2026-12-26-project-squad-design.md`.
- Gli agenti interni di `AgentRegistry` valgono solo nel codice di
  BrainiacPlus: in un progetto della persona il planner offre i suoi
  sottoagenti o nessuno (`TeamPlanner.inProject`).
- Ogni passo della squadra riceve la richiesta intera e, dai passi prima, chi,
  resoconto e file toccati (`TeamSubtaskState.files`).
- La squadra che mostrano pannello e stanza 3D: `models/project_team.dart`.

## Agenti in background di un progetto

- Stanno nella colonna delle conversazioni della sua pagina, non più nella
  barra in alto (scelta dell'utente, 2026-12-26):
  `widgets/agents/project_agents_section.dart`, e a pagina stretta nel menu delle
  conversazioni.
- Un clic apre la scheda «Agente al lavoro» (`project_agent_run_panel.dart`).
  La pagina la offre con `ProjectAgentsScope`: senza, nessuno di quei widget
  si vede, e la chat fuori da un progetto resta com'era.
- I passi dal vivo stanno solo in memoria (`controllers/background_run_log.dart`,
  150 per run, 12 run): chiusa l'app resta il resoconto nella storia.
- Un compito con parti non riuscite **non è mai «Completato»**: si ferma,
  dice quali e perché, e «Riprendi le parti mancanti» (`resumeParts`) rifà
  solo quelle. Prima un motore spento a metà sembrava un lavoro finito
  (2026-12-26).
- PNG: `PROJECT_AGENTS_PNG=<cartella> flutter test
  test/features/dashboard/project_agents_page_test.dart`.

## Thread del progetto (`threads/`)

- La chat di un progetto è il coordinatore e apre thread con lo strumento
  `threads`: solo lì, mai in coda.
- Con git, un thread lavora sul ramo `thread/<titolo>-<id>` in un worktree suo,
  `~/BrainiacPlus/thread/<progetto>/<thread>` (scelta dell'utente del
  2026-12-03: fuori da `~/.brainiac`, che dentro `run` è in sola lettura). La
  cartella della persona non cambia.
- «Rivedi e unisci» (`threads/thread_branch.dart`): riepilogo, diff e, solo
  dopo «Unisci», `merge --no-ff` nel ramo di partenza. Il progetto dev'essere
  su quel ramo e senza modifiche non salvate; un conflitto si annulla. Poi
  copia e ramo si tolgono.

## Cartelle allegate

- Una conversazione allega altri progetti o cartelle
  (`ChatSessionMeta.attachedFolders`, `services/attached_roots.dart`); l'agente
  le legge con `@nome/…`.
- Scrive solo in quelle con la matita accesa dalla persona
  (`writableFolders`, con conferma), mai in `.git` né nella loro
  `.brainiac`. `run` resta nel progetto.

## Artefatti e file in chat

- Il modello scrive `<artifact title type>…</artifact>` nella risposta (regole
  in `artifacts/answer_style.dart`, una copia per chat e Agente; in Agente solo
  in una risposta senza strumenti); `splitArtifacts` lo legge. Vivono nel testo
  dei messaggi: nessun archivio a parte.
- Artefatti, allegati e file scritti da una run sono una riga
  (`artifacts/chat_file_row.dart`) che apre il pannello
  (`artifacts/doc_panel.dart`), agganciato a destra o staccato; si salva sul
  disco (`artifacts/chat_file_io.dart`), mai in `~/.brainiac`.
- In un progetto le righe aprono la colonna del codice (`ChatFileOpener`).
- Viste compatta · normale · ragionamento e disposizione:
  `widgets/chat/chat_view_prefs.dart`.

## Skill

- `.brainiac/skills/<slug>.md`, frontmatter facoltativo (`description`, `when`,
  `apps`, `user_only`: `services/skill_frontmatter.dart`).
- Un catalogo solo (`services/skill_catalog.dart`) unisce le skill del progetto
  e i prompt dei server MCP collegati (`<server>:<prompt>`; Craft solo per le
  app collegate). Indice nel contesto, strumento `skill` e menu `/` del
  composer leggono da lì: niente seconda lista.

## Sistemi

- **Linux**: tutto. Un artefatto HTML si apre anche nella finestra web
  dell'app.
- **macOS e Windows**: artefatti HTML nel browser; vault Obsidian spento
  (`vaultSupportedProvider`); `run` senza sandbox (`run-sandbox.md`). Su
  Windows i worktree dei thread non funzionano ancora (`github.md`).

## Prove

- `test/features/ai_assistant/`: è la suite più grande, lancia il file che ti
  serve mentre lavori.
- L'agente vero su un progetto, senza finestra:
  `tool/project_agent_drive_test.dart`. Dura più di 10 minuti: lancialo
  staccato, non in una Bash in primo piano.

## Perché

- In `docs/superpowers/specs/`: `2026-12-02-project-threads-design.md`,
  `2026-12-03-chat-attached-folders-design.md`,
  `2026-12-03-chat-artifacts-design.md`,
  `2026-12-05-chat-neon-glass-file-panel-design.md`,
  `2026-12-05-ide-editor-chat-views-design.md`,
  `2026-12-17-plus-assistants-design.md`,
  `2026-12-17-background-team-design.md`,
  `2026-12-26-agents-in-conversations-design.md`,
  `2026-12-14-mcp-library-design.md`, skill in
  `2026-11-05-craft-projects-chat-design.md`.
