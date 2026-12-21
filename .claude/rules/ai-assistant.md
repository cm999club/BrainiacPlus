---
paths:
  - "lib/features/ai_assistant/**"
  - "tool/project_agent_drive_test.dart"
---

# AI assistant

- `lib/features/ai_assistant/`.
- Loop agentico (`services/agentic_runner.dart`), coda background + team
  orchestration (`background_agent_queue.dart`, `team_orchestrator.dart`),
  client MCP (`mcp/`, trust gate per-server), modelli per-agente
  (`../settings/providers/llm_client_provider.dart`), run registrate nel
  knowledge graph + schermata `/agent-runs`, vault Obsidian (`vault/`,
  proiezione della memoria, manifest con impronte e journal).
- Sottoagenti del progetto in `.brainiac/agents/<id>.md` (pannello
  «Sottoagenti», `models/project_agent.dart`; «Assistenti Plus», dieci pronti,
  uno per linguaggio, in `models/plus_assistants.dart`, spec
  `2026-12-17-plus-assistants-design`; sei specialisti di ruolo con solo gli
  strumenti del loro mestiere in `models/team_roles.dart`; la squadra come la
  vedono pannello degli agenti in background e, poi, la stanza 3D:
  `models/project_team.dart`, spec `2026-12-17-background-team-design`): il
  planner usa il team del progetto e il mandato di una run restringe cartelle
  e strumenti, mai li allarga.
- Driver headless dell'agente vero su un progetto:
  `tool/project_agent_drive_test.dart` (in una Bash in primo piano muore al
  tetto dei 10 minuti: catene staccate).
- Domande e conferme sono **card in chat** (`models/interaction.dart`,
  `services/interaction_broker.dart`): lo strumento `ask` (1-4 domande, 2-4
  opzioni) e le conferme MCP/comando rischioso/pacchetto passano dal broker,
  com'è finita resta nella conversazione; senza chat sullo schermo il dialogo
  di prima; in background `ask` risponde «decidi tu».
- «Sempre per questo progetto» solo per un server MCP, in
  `~/.brainiac/approvals.json` (mai nel progetto: lì l'agente o un repo
  potrebbero scriverlo).

## Thread del progetto (dal 2026-12-02, `threads/`)

- La chat di un progetto è il suo coordinatore e apre thread con lo strumento
  `threads` (solo lì, mai in coda); ogni giro di un thread è un
  `BackgroundTask` della coda seriale, lo stato lo dice solo `threadStateOf`,
  i file stanno in `project_threads/` della cartella dati dell'app, mai in
  `.brainiac/`.
- Un thread di un progetto con git lavora sul ramo `thread/<titolo>-<id>`
  nella sua copia, un worktree in `~/BrainiacPlus/thread/<progetto>/<thread>`
  (fuori da `~/.brainiac`, che dentro `run` è in sola lettura; scelta
  dell'utente del 2026-12-03): i giri hanno quella cartella come progetto, la
  cartella della persona non cambia.
- «Rivedi e unisci» nel pannello (`threads/thread_branch.dart`): riepilogo,
  diff della cronologia, e solo dopo «Unisci» `merge --no-ff` nel ramo di
  partenza (progetto su quel ramo e senza modifiche non salvate; un conflitto
  si annulla), poi copia e ramo si tolgono.
- Niente push: una PR solo dallo strumento `github`.
- Design: `docs/superpowers/specs/2026-12-02-project-threads-design.md`.

## Cartelle allegate

- Dal 2026-12-03, `services/attached_roots.dart`,
  `widgets/chat/attached_folders_bar.dart`.
- Una conversazione allega altri progetti e cartelle del PC
  (`ChatSessionMeta.attachedFolders`), che l'agente legge con `@nome/…`;
  scrive solo in quelle con la matita accesa dalla persona (`writableFolders`,
  con conferma), solo con `@nome/…`, mai in `.git` né nella loro `.brainiac`;
  `run` resta nel progetto.
- Design: `docs/superpowers/specs/2026-12-03-chat-attached-folders-design.md`.

## Artefatti

- Dal 2026-12-03, `artifacts/`, nome scelto dall'utente.
- Il modello scrive `<artifact title type>…</artifact>` nella risposta (regole
  in `answer_style.dart`, una copia per chat e Agente; in Agente in una
  risposta senza strumenti), `splitArtifacts` lo legge, la chat mostra una
  card e il pannello a destra (`ChatWorkspace`, a pagina intera se stretta).
- Vivono nel testo dei messaggi: nessun archivio a parte.
- HTML con un clic nella finestra web di BrainiacPlus (Linux) o nel browser.

## File in chat (dal 2026-12-05)

- Artefatti, allegati e file scritti da una run sono una riga
  (`artifacts/chat_file_row.dart`) che apre il pannello (`doc_panel.dart`):
  agganciato a destra o staccato e trascinabile, si modifica e si salva sul
  disco (`chat_file_io.dart`, mai in `~/.brainiac`); la chat sta su
  `CosmicBackdrop`.
- Design:
  `docs/superpowers/specs/2026-12-05-chat-neon-glass-file-panel-design.md`.

## Editor dei file

- Dal 2026-12-05, `lib/core/widgets/code_editor/`.
- Uno solo, da IDE (numeri di riga, colori, Ctrl+F/H/G, rientri, stato), per
  la colonna del codice del progetto, la finestra staccata e il pannello della
  chat; nel progetto le righe dei file della chat aprono la colonna
  (`ChatFileOpener`).
- Viste compatta · normale · ragionamento, ricerca (Ctrl+F) e disposizione
  salvata in `widgets/chat/chat_view_prefs.dart`.
- Design: `docs/superpowers/specs/2026-12-05-ide-editor-chat-views-design.md`.
- La voce risponde alle domande, mai alle approvazioni
  (`services/spoken_choice.dart`).

## Skill

- `.brainiac/skills/<slug>.md` con frontmatter facoltativo (`description`,
  `when`, `apps`, `user_only`, `services/skill_frontmatter.dart`); un catalogo
  solo (`services/skill_catalog.dart`) unisce le skill del progetto e i prompt
  MCP dei server collegati (`<server>:<prompt>`, Craft solo per le app
  collegate): l'indice nel contesto, lo strumento `skill` (lettura, carica il
  corpo o `prompts/get`) e il menu `/` del composer (chip `/nome`, anche da
  «Usa») leggono da lì.
- Design: `docs/superpowers/specs/2026-11-05-craft-projects-chat-design.md`.
