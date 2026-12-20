# Ufficio V.3D: design

Data: 2026-11-12 · Branch: `feat/workspace-office`, da `feat/workspace-v3d` (tip `da03ba6b`) · Stato: O1 costruito e rivisto (2026-11-12); O4 · O6 (senza prefab) · O7 pianificati in `docs/superpowers/plans/2026-11-12-workspace-office-o4-o6-o7.md`; O2 + linea del tempo + viste della stanza pianificati il 2026-11-13 in `docs/superpowers/plans/2026-11-13-workspace-office-o2-follow.md`

## Intento

La stanza di Workspace V.3D diventa **l'ufficio di Brainiac**. Il Core resta al centro: è il coordinatore e l'unica GPU, e toccarlo apre la chat come oggi. Intorno al Core la persona sistema delle **postazioni**, una per ogni agente che BrainiacPlus conosce già. Per ora sono i sottoagenti dei progetti (`.brainiac/agents/<id>.md`) e il generalista di ciascun progetto. Ogni postazione è composta da una scrivania, una sedia e un **corpo che la persona disegna**. Il corpo mostra solo quello che l'agente sta facendo davvero, letto dalla coda: libero, in coda col numero, al lavoro, in attesa della chat, «Serve te», finito, fermo.

Cliccare un corpo, oppure sceglierlo dall'«Elenco», apre la **Scheda** dell'agente. Dalla Scheda gli si **affida un compito**, che entra nella stessa coda seriale di sempre col mandato dell'agente: può solo restringere, mai allargare. Lì si segue anche l'avanzamento e si **risponde** quando l'agente si ferma a chiedere.

### Obiettivi
- Vedere gli agenti disponibili come figure sedute alla loro postazione, ognuna con un corpo personalizzabile.
- Uno stato vivo e **onesto**: al massimo un agente «al lavoro» per volta, perché la GPU è una sola. «In coda» mostra la posizione nella fila.
- Affidare un compito a un agente preciso. Il compito parte con i suoi limiti (cartelle, strumenti, modello) e, se l'agente non c'è o non si legge, non parte.
- Seguire il compito (passi, fase del modello, riga dell'autopilota), annullarlo, riprovarlo, disfarne le modifiche, e rispondere a «Serve te».
- Tutto raggiungibile senza il canvas: «Elenco», striscia «Ufficio» e Scheda hanno etichette per Orca.

### Non obiettivi (per ora)
- Le 12 personas del registro (dashboard, terminal, safety…) come colleghi: i loro percorsi puntano a `lib/features/*` di BrainiacPlus.
- Corpi che camminano o si muovono nel mondo 3D. Con R1 il movimento resta nello strato sopra la scena.
- «Parla con lui», cioè una run della chat con domande in tempo reale. Arriva dopo, perché tiene occupate chat e GPU.
- Affidare compiti a voce, oppure dall'MCP `enqueue_agent`.
- R2 (`flutter_scene`), skinning, clip animate.

### Anti-obiettivi
- Agenti che lavorano in parallelo, o un ufficio che sembra più occupato della macchina.
- Un agente che scrive postazioni, corpi o file dei sottoagenti. L'agente non decide il proprio aspetto né i propri limiti.
- Approvazioni o «Riprendi» dati a voce.
- Un compito di un sottoagente che finisce, per qualunque via (ripresa, riprova, autopilota), a girare col perimetro intero del progetto.
- Dipendenze nuove, o un upgrade dell'SDK, senza l'ok dell'utente.

## Fatti che vincolano la scelta (verificati il 2026-11-12)

**Agenti**
- Due tipi di agente. Il primo sono le 12 personas cablate nel codice (`lib/features/ai_assistant/services/agent_registry.dart`). Il secondo sono i sottoagenti di progetto, letti da `ProjectAgentsService` (`services/project_agents_service.dart`), che offre `read` a :101, `teamFor` a :96-99 con tetto `maxTeam = 8` a :28, e `save` a :116.
- L'intestazione di un sottoagente accetta solo le chiavi `{name, role, folders, tools, model}` (`models/project_agent.dart:66`). Un campo `avatar` lì verrebbe segnalato come problema e perso al primo salvataggio dal pannello. **Il corpo non può vivere nel file dell'agente.**
- Nei registri delle run un sottoagente compare come `project:<id>` e il generalista come `project` (`project_agent.dart:98-105`). L'id è lo slug del nome, e rinominare dal pannello scrive un file nuovo e cancella il vecchio: i riferimenti per id restano orfani.
- Nessun agente può scrivere in `.brainiac/agents` (`execution_policy.dart:288, 296`) né in `.brainiac/workspace3d` (`execution_policy.dart:460`, `isWorkspace3dPath` :532).

**Coda ed esecuzione**
- `BackgroundAgentQueue.enqueue(prompt, {projectPath, planMode, requiredQa})` (`services/background_agent_queue.dart:188`) **non ha un parametro agente**, e `retry` (:270) ricopia solo quei campi. Il lavoratore è uno solo e seriale.
- `TeamOrchestrator.execute` (`services/team_orchestrator.dart:430`) chiama il pianificatore solo se `resume == null && worthPlanning(prompt)`. In tutti gli altri casi usa `buildRunner(null, null)` (~:454). **Oggi una ripresa gira sempre col perimetro intero.** Se si aggiunge un agente al compito senza toccare questo ramo, «Riprendi» allarga il mandato.
- `_runnerFor` si chiude in sicurezza: senza `buildProjectRunner` il sottoagente non parte (`team_orchestrator.dart:675-690`). `buildProjectRunner` passa per `worker(..., projectAgentClientProvider(agent.model), subagent: agent)` (`controllers/background_agents_provider.dart:73, 348-352`), e quindi per `buildAgenticRunner(subagent:)`, che restringe con `narrowedTo` (`ai_chat_controller.dart:486, 536, 628-631`; `execution_policy.dart:235`).
- Le run in background hanno `attended: false` (`background_agents_provider.dart:294`). Senza una persona, `ask` risponde «decidi tu» (`agent_tool_executor.dart:1138-1141`, `ask_tool.dart:16`).
- «Serve te» nasce dall'autopilota: `askText` è la riga «⏸ Mi fermo. … Mi serve: …» (`agentic_runner.dart:422-425`), e la coda la trasforma in `TaskStatus.needsInput` (`background_agent_queue.dart`, mappatura del risultato in `_runOne`). Oggi `resume(id)` (:241) rimette in coda **senza la risposta**.
- Il canale per una risposta però esiste già. `AgenticRunner.run(..., resume:, note:)` (`agentic_runner.dart:889-896`) mette `note` in coda alla trascrizione ripresa, e la nota vince su quella di default (~:918-925). `AutopilotDriver.drive` (`autopilot_driver.dart:118`) parte con una `note` locale a null (~:163).
- L'ambito del misuratore in background si crea senza owner: `InferenceScope(ScopeKind.background)` (`background_agents_provider.dart:376`). L'owner si confronta per identità (`inference_activity.dart:114`, `inference_chip.dart:69`), quindi un token per compito non collide con la chat.
- `RunMeta.agent` si scrive solo per le sottoattività di squadra (`team_orchestrator.dart:623`). Le run singole non hanno l'agente nel registro.

**Stanza**
- `SceneComponent` è sealed. Un tipo nuovo richiede:
  - un caso in `fromJson` (`scene/components.dart:58-73`);
  - un caso nello switch di `validateScene` (`scene/validator.dart:151`) e in `r1Support` (`render/shape_mesh.dart:57-61`);
  - una misura in `aabbOf` (`validator.dart:118`), senza la quale vale il cubo segnaposto da 0,5 m.

  Le build vecchie lo conservano come `UnknownComponent`, quindi non serve cambiare schema.
- Non c'è un buffer di profondità, quindi gli AABB non possono compenetrarsi. Ci sono i limiti della stanza, la distanza minima di 1,2 m dal Core e i budget di `SceneBudgets` (`validator.dart:43`): 64 entità, 40k triangoli di modelli. `_publish` (`providers/workspace_scene_provider.dart:172`) scarta in ordine di id quello che non sta.
- `SceneEntity` ha un solo componente per tipo e nessuna gerarchia. Un corpo fatto di più parti va quindi tenuto **in un componente composito con un solo AABB**.
- `ScenePainter` mette in cache i triangoli per istanza con `Expando` (`render/scene_painter.dart:46, 53`) e ridisegna solo quando `shouldRepaint` (:177) vede un cambiamento. In workspace3d non c'è nessun Ticker.
- Nello schermo: `_onTapUp` seleziona e basta (`screens/workspace3d_screen.dart:301-304`). Ci sono già «Catalogo» (:231) ed «Elenco» (:274). `_say` usa `SemanticsService.sendAnnouncement` (:131-136), perché su Linux Orca non riceve le regioni vive. Il risparmio energetico si legge a :417. Toccare il Core apre la chat (:406).
- `BindingSource.agentsRunning` esiste (`components.dart:39`), ma nessuno lo valuta: R1 lo ignora.

## Architettura scelta

**Ciò che è salvato lo scrive solo la persona. Ciò che si vede vivo è derivato e non si salva mai. Il compito passa dall'unica coda, e l'ufficio produce un riferimento all'agente, mai un esecutore.**

```
 persona ─Catalogo/Scheda─► applyUser(SetComponent Workstation) ─► WorkspaceStore (~/.brainiac/workspace3d)
                                                                         │
 ProjectAgentsService.read/list ──► projectAgentsProvider.family ──┐     ▼
 backgroundAgentQueueProvider ─────────────────────────────────────┼─► officePresence (puro, derivato)
 InferenceActivity (owner = token del compito) ────────────────────┘     │
                                                                         ▼
                                     ScenePainter (tinta per stato) + OfficeOverlay (targhette, anello, filo)
 Scheda «Affida» ─► queue.enqueue(..., agent: AgentRef) ─► execute: ramo agente (anche in ripresa) ─► buildProjectRunner ─► narrowedTo
 Scheda «Rispondi e riprendi» (clic) ─► queue.resume(id, answer:) ─► note sul primo segmento ripreso
```

### 1. Dati salvati
- **`Workstation`**, un nuovo caso sealed (kind `workstation`) su una normale entità dello strato utente che ha anche `Placement`. L'id resta `freshId('postazione', …)`: il legame con l'agente sta nei dati del componente, non nell'id. I campi:
  - `agent: AgentRef{kind: project|generalist, projectPath, agentId?}`. `projectPath` è assoluto, senza `..` e lungo al massimo 512 caratteri; `agentId` è uno slug `[a-z0-9._-]`. Il valore `registry` è riservato per dopo, e oggi il validatore lo rifiuta.
  - `body: BodySpec`, fatto solo di enum chiusi:
    - archetipo: umanoide | robot | drone | astratto;
    - testa: sfera | cubo | visiera;
    - palette `{primario, secondario, accento}` di soli `HudToken`, senza esadecimali, come `Finish`;
    - al massimo 2 accessori fra cuffie | antenna | occhiali | sciarpa;
    - statura nell'intervallo 0,8–1,0 dell'ingombro.
  - `deskStyle`: classica | console | sospesa.
- **Un ingombro fisso** per postazione, di circa 1,4 × 1,8 × 1,2 m per `Placement.scale`, gonfiato dalla rotazione come le altre forme. Il validatore vede un solo box, quindi corpo, accessori e animazioni non lo toccano mai.
- **Regole nuove nel validatore:**
  - forma di `AgentRef`;
  - enum validi;
  - accessori ≤ 2;
  - una sola postazione per agente;
  - `SceneBudgets.workstations = 12`;
  - `validateOps(fromAgent: true)` rifiuta ogni op che aggiunge, cambia o toglie una `Workstation`. Questo vale già per M3: l'agente potrà proporre mobili, mai corpi o legami.
- **`BackgroundTask.agent: AgentRef?`**, salvato in JSON. Un compito vecchio senza il campo vale null e si comporta come prima. `enqueue(..., agent:)`, `retry` e `resume` lo conservano.
- Nel file dell'agente non cambia niente: l'ufficio apre il pannello «Sottoagenti», che resta l'unico a scriverlo.

### 2. Dati derivati (Dart puro in `lib/features/workspace3d/office/`)
- **`projectAgentsProvider.family(path)`**, che avvolge `list` e `ignoredFiles` di `ProjectAgentsService`. La lettura è pigra: avviene solo per i progetti che hanno postazioni o quando si aprono Catalogo ed Elenco. Il pannello «Sottoagenti» lo invalida dopo un salvataggio o una cancellazione, e c'è un «Rileggi» esplicito.
- **`officeRoster`**: le postazioni della scena unite al roster. Ogni postazione risulta `seduta`, `illeggibile` (con i problemi) o `orfana` (file rinominato o cancellato).
- **`derivePresence(queueState, inference, roster)`**, una funzione pura che produce `Map<AgentRef, AgentPresence>`. Sorgenti:
  - `task.agent`;
  - `teamSubtasks[].agentId`, tradotto da `project:<id>` o `project`, così anche il lavoro scelto dal pianificatore accende la postazione giusta;
  - `activeId`, `waitingForChat`, `stepCount`, `autopilotLine`;
  - la fase e gli strumenti della chiamata aperta con `scope.owner` uguale al token del compito.

  Una sola modifica a monte: passare un owner (token per compito) a `InferenceScope` in `background_agents_provider.dart:376`. **Invariante testata: al massimo una presenza «al lavoro».**

| Stato | Parole (una tabella sola, come `automation_run_state.dart`) | Segno |
|---|---|---|
| libera | «Libera» | lampada spenta |
| in coda | «In coda · n° k» | biglietto |
| al lavoro | «Al lavoro · passo N · legge / pensa / scrive / usa run» | anello + filo di luce dal Core |
| aspetta la chat | «Aspetta: la chat ha la GPU» | clessidra |
| serve te | «Serve te» + la riga «Mi serve: …» | mano alzata, ambra |
| finito / fermo | «Finito» / «Fermo: <errore>» (per qualche minuto) | lampada verde / rossa |
| illeggibile / orfana | «Il file non si legge» / «Non trovato» | sedia vuota |

### 3. Disegno (R1, Canvas)
- `workstationParts(Workstation)` è un costruttore puro che restituisce le parti (`ShapeKind`, misura, offset locale, `HudToken`, ruolo), tutte nell'ingombro. Un test di proprietà copre **ogni combinazione** di archetipo, testa, accessori, statura e scrivania, e verifica tre cose: le parti non si compenetrano (si toccano soltanto), stanno nell'ingombro e lasciano il margine riservato. È questo che sostituisce la gerarchia che manca.
- `ScenePainter` trasforma le parti con `shapeTris` e le mette in cache per istanza con lo stesso `Expando`. Il corpo fermo non costa nulla per fotogramma.
- Lo stato arriva come mappa immutabile `entityId → StatusTint`. `shouldRepaint` aggiunge `mapEquals`, quindi si ridisegna quando cambia uno stato, mai a ogni fotogramma.
- **`OfficeOverlay`**, sopra il pittore vicino, è fatto di due livelli:
  - **Targhette come widget Flutter**, posizionate proiettando il punto di ancoraggio con la `OrbitCamera` della stanza. Contengono nome, stato e un pulsante con `Semantics(label: '<nome>, <stato>', button: true)`.
  - **Un `CustomPainter`** per anello, filo dal Core e puntini, con `repaint:` su un Ticker dello schermo. Il Ticker gira **solo** mentre una presenza è «al lavoro» o «serve te» e la rotta è visibile (`TickerMode`), a circa 30 fps. Si ferma del tutto con il risparmio energetico o con `MediaQuery.disableAnimationsOf`, e allora i segni restano fermi.

  I corpi non si muovono, quindi niente compenetrazioni e niente problemi col taglio lontano/vicino attorno al Core.
- La striscia «Ufficio» in basso è il gemello accessibile della stanza: un chip per agente, con le stesse parole e lo stesso segno, navigabile con Tab e aperto con Invio.
- Gli annunci si fanno solo sui passaggi che contano: è partito, serve te, finito, fermo. Passano da `_say`, raccolti e limitati in frequenza.
- Il corpo predefinito si deriva in modo deterministico dall'hash di `AgentRef` al momento della posa: ogni agente nasce già diverso. La posa lo scrive nel componente, perché è un'op della persona.

### 4. Affidare, seguire, rispondere
1. **Aprire la Scheda.** Fuori dalla modalità di modifica, `_onTapUp` riconosce una `Workstation` colpita e apre la Scheda invece della barra di modifica. «Sposta» nella Scheda entra nella modifica che esiste già. L'«Elenco» ha «Apri scheda». Escape chiude la Scheda e deseleziona (`PageEscapeScope(onEscape:)`).
2. **Contenuto della Scheda.** Nome, ruolo, cartelle, strumenti e modello, in sola lettura, letti freschi con `read`. C'è «Modifica nei Sottoagenti», che apre il pannello vero, e la presenza. Poi «Cosa deve fare?» con due scelte esplicite, **«Indaga e proponi»** (Piano, preselezionata) ed **«Esegui»**. Una riga dice il vero: «Lavora da solo in coda: decide da sé o si ferma con "Serve te"».
3. **«Affida».** Chiama `enqueue(text, projectPath, planMode, agent: ref)`. Il guardiano `runPipeline` resta com'è. Cinque postazioni significano cinque compiti in fila.
4. **Esecuzione.** In `execute`, se `task.agent != null` si salta il pianificatore e si rilegge l'agente **al momento della run**. Se l'agente manca, è illeggibile, è un symlink, o `buildProjectRunner` è null, il compito **fallisce chiuso** con «Il sottoagente "<id>" non c'è o non si legge: nessun lavoro fatto». Altrimenti si usa `buildProjectRunner(agent.persona, agent)`, e per il generalista `buildRunner(null, null)`.
5. **Lo stesso ramo vale con `resume != null` e per ogni segmento dell'autopilota.** `backgroundRunMeta` scrive `agent` anche per le run singole.
6. **Seguire.** Nella Scheda: passi, fase e strumento dal vivo, riga dell'autopilota, «Annulla» (coda), «Riprova» (conserva l'agente), «Annulla le modifiche» (`backgroundUndoProvider`), e le ultime 5 run dell'agente con un collegamento a `/agent-runs`.
7. **Rispondere.** Con `needsInput` la Scheda mostra la domanda («Mi serve: …») e un campo **«Rispondi e riprendi»**. `queue.resume(id, answer: testo)` è possibile solo se `canResume(id)`. Il testo arriva come `note` del primo segmento ripreso, nella forma «Risposta della persona: …», attraverso `execute(resumeNote:)` → `AutopilotDriver.drive(initialNote:)` / `runner.run(note:)`. Mandare la risposta richiede **sempre un clic**, perché riprendere significa acconsentire a un altro giro dell'autopilota. Il campo si può riempire scrivendo; la voce arriverà dopo.

### 5. Guardie
- **Test di import**, sul modello di `automation_guards_test.dart`: niente sotto `lib/features/workspace3d/` importa `agentic_runner.dart`, `buildAgenticRunner`, `ExecutionPolicy`, né chiama `ProjectAgentsService.save` o `delete`.
- **Test di non-allargamento.** Agente illeggibile, mancante, symlink o rinominato: il compito non parte. Ripresa e riprova tengono l'agente e il suo mandato. Una scrittura fuori dalle cartelle del sottoagente viene rifiutata.
- **Test di presenza.** Mai due «al lavoro». `waitingForChat`, squadre e orfani risultano corretti.

## Tappe

O1 è un traguardo unico, consegnato in pezzi piccoli (un PR per responsabilità). È costruibile oggi, **senza dipendenze nuove**.

| Tappa | Contenuto | Dipende da | Dipendenze nuove |
|---|---|---|---|
| **O1.1** | Spec (questo file). Nucleo puro `office/`: `AgentRef`, `BodySpec`, `workstationParts` con i test di proprietà, `derivePresence` con fixture e invariante. | — | nessuna |
| **O1.2** | Componente `Workstation`: codec, validatore (regole, `workstations = 12`, rifiuto `fromAgent`), `aabbOf`, `r1Support`, disegno via `shapeTris` + `Expando`, round-trip `UnknownComponent`, PNG con `WORKSPACE3D_PNG`. | O1.1 | nessuna |
| **O1.3** | Coda: `BackgroundTask.agent` (JSON, null = come prima); `enqueue`, `retry` e `resume(answer:)`; ramo agente in `execute` **anche in ripresa e nell'autopilota**, con chiusura in sicurezza; `initialNote` nel driver; `RunMeta.agent` per le run singole; owner per compito in `InferenceScope`. Test headless (anche `tool/project_agent_drive_test.dart`). | — (in parallelo a O1.2) | nessuna |
| **O1.4** | Roster: `projectAgentsProvider.family`, invalidato dal pannello «Sottoagenti»; `officeRoster` (seduta, illeggibile, orfana). | O1.1 | nessuna |
| **O1.5** | Arredare l'ufficio: «Postazione» nel Catalogo (scelta dell'agente per progetto, illeggibili in grigio, `freeSpot`), editor «Corpo…» a scelte chiuse con anteprima e «Casuale», «Ricollega a…» / «Togli» per le orfane, «Elenco» con gli agenti. | O1.2, O1.4 | nessuna |
| **O1.6** | Scheda + Affida + Rispondi: ramo in `_onTapUp`, Scheda, `officePresenceProvider`, targhette e striscia «Ufficio» con Semantics, annunci, storico per agente (family filtrata di `agentRunsProvider`), guardia degli import. | O1.3, O1.5 | nessuna |
| **O1.7** | Stanza viva: tinte per stato in `shouldRepaint`, overlay animato (anello, filo dal Core, puntini) col Ticker condizionato; misura del costo su Canvas prima di attivarlo di default. | O1.6 | nessuna |
| O2 | Domande strutturate dal background: per i compiti dell'ufficio `ask` **sospende** il segmento invece di rispondere «decidi tu», e la Scheda mostra le domande come `InteractionCard` (1-4 domande, 2-4 opzioni) e riprende con `answer.toModelText`. | O1 | nessuna · **pianificata** (2026-11-13, scelta su delega: vedi «Il giro O2») |
| O3 | «Parla con lui» (attended): `activeSubagentProvider` cambiato solo da `ChatScopeGate`; `agentRunnerProvider` passa subagent, persona e modello e si chiude in sicurezza; l'ufficio chiama `addViewer`/`removeViewer` e mostra le card come fumetti sul corpo. | O1 | nessuna · **scelta dell'utente** (tiene chat e GPU) |
| O4 | Voce nell'ufficio: comandi «chi sta lavorando», «apri l'elenco»; dettatura nel campo della Scheda; l'invio resta un clic. | O1 | nessuna |
| O5 | Ala «Reparti dell'app»: le personas del registro (`AgentRef.registry`, etichette `agentLabelIt`) solo per il progetto BrainiacPlus, eventualmente affidabili con `llmClientForAgentProvider`. | O1 | nessuna · **scelta dell'utente** |
| O6 | Oltre gli asset: valutare davvero i `DataBinding` (`agentsRunning`, `agentsQueued`, cpu, gpu) su mobili e pannelli; prefab di postazioni; scheda «curriculum» con esiti e tempi per agente. | O1, M2 binding | nessuna |
| O7 | Rinomina che porta con sé la postazione: dopo un rinomina il pannello offre «Sposta anche la postazione», applicata come op della persona. | O1.5 | nessuna |
| O8 | R2: `BodySpec` → `.glb` armati per archetipo, presenza → clip; corpi che possono uscire dall'ingombro. | M5 | Flutter ≥ 3.47.1 + `flutter_scene`: **ok utente** |

### Esito O1
O1 (O1.1–O1.7) è costruito su `feat/workspace-office`, rivisto, e le
osservazioni della revisione sono chiuse (mandato dell'agente, gesti della
Scheda, Orca, orologio dal vivo): 14128 test verdi. Resta un limite **che
c'era già prima**: `ExecutionPolicy` non confronta i comandi `run` con i
percorsi vietati, quindi un comando di shell può toccare un file che lo
strumento di scrittura rifiuterebbe.

### Il giro dopo O1 (l'utente ha detto «Continua»)
Le domande qui sotto restano aperte e valgono le proposte. Questo giro
copre:
- **O4 per intero**: i comandi «chi sta lavorando», «apri l'elenco», «apri
  il catalogo», «apri la scheda di …», «chiudi la scheda», più la dettatura
  nei campi della Scheda. Mandare resta un clic, e la voce non affida, non
  riprende e non approva.
- **O6, tre parti su quattro**: i `DataBinding` valutati davvero su R1
  (derivati, mai salvati, ridisegnati solo al cambio di secchio,
  leggibili da Orca), un piccolo editor «Valore vivo…» e il «curriculum»
  per agente con conteggi onesti. Il **prefab** di postazioni è **saltato**,
  perché il lotto annullabile in una volta non entra pulito (vedi il piano).
- **O7 per intero**: la postazione segue il rinomina come op della persona,
  attraverso un provider neutro dell'area AI.

Restano fuori O2, O3, O5 e O8, che aspettano una scelta dell'utente.

### Il giro O2 (2026-11-13)
L'utente ha detto «Procedi continua in automode». Il piano è
`docs/superpowers/plans/2026-11-13-workspace-office-o2-follow.md`: O2, la
linea del tempo di un compito con le azioni della persona e i tetti
dell'autopilota, e le viste salvate della stanza. O3, O5 e O8 restano fuori.
Scelte di Claude su delega (2026-11-13), col motivo nel piano:
- `ask` sospende **solo** i compiti con `agent`: tutti gli altri rispondono
  ancora «decidi tu». La domanda si salva nel compito e la run sospesa in un
  file a parte (`background_runs/<id>.json`, `0600`, al massimo 8 MB,
  cancellato appena consumato), così una risposta data dopo un riavvio
  riprende dal punto della domanda. Senza il file la Scheda lo dice e offre
  solo «Ricomincia».
- Le domande dell'ufficio non passano mai dall'`InteractionBroker`. La bozza
  è una per domanda (`request.id`): risponde la Scheda, mentre pannello e
  striscia riflettono. Si riprende con un clic o con Ctrl+Invio, mai con Esc o
  Invio da soli. Con Ctrl+M la voce sceglie un'opzione di una domanda singola
  ma non invia.
- Una risposta a una domanda vecchia non parte (`askId`). Se in ripresa il
  mandato è cambiato, il compito fallisce chiuso e la domanda e la risposta
  restano visibili.
- Le chiamate dopo `ask` nella stessa risposta non si eseguono, e il modello
  lo legge.
- Eventi solo dalla coda, al massimo 48 per compito. Ogni durata viene da
  orari veri: un compito di prima risulta «non registrato». Il misuratore
  dell'autopilota vale per il giro, perché il libro mastro riparte a ogni
  ripresa. Quando un compito ha già 48 eventi, il tratto subito dopo il
  primo non si conta, perché la sua fine potrebbe essere tra quelli tolti, e
  la Scheda lo dice (deciso durante il task 7).
- Viste: Ingresso = Home. «Dall'alto» è una vista quasi ortografica fuori dai
  limiti dell'orbita: il primo gesto riparte allo stesso yaw. Tasti 1-4 (il 4
  passa alla postazione successiva), menu «Vista» e voce per ogni postazione.
  Il volo dura 360 ms e diventa un salto con «riduci movimento», con il
  risparmio energetico o in «Essenziale».
- Decise durante il task 8: «Dall'alto» guarda da 22 m un punto 0,9 m
  verso chi guarda (il piano diceva 20 m e il centro), perché a 1000×700
  la fila davanti finiva sotto la striscia «Ufficio». Il 4 e il menu
  «Vista» elencano le postazioni in ordine di lettura dall'Ingresso, dal
  fondo in avanti e da sinistra a destra: un ordine stabile, che non segue
  lo stato come la striscia. Un obiettivo diverso da quello di Home conta
  come «fuori dall'orbita», così un volo fermato a metà torna all'obiettivo
  di Home al primo gesto. Lo strato della stanza ora è ritagliato: da
  «Dall'alto» le cime delle pareti salivano sopra l'intestazione.

## Scelte fatte da me (da controllare)
- **Vince il disegno «architettura»**: un componente composito `Workstation` con un solo AABB, presenza derivata, movimento solo nello strato sopra la scena, guardie sugli import. Gli innesti:
  - dall'MVP: la chiusura in sicurezza anche in ripresa e nell'autopilota, `Riprova` che conserva l'agente, la riga onesta nella Scheda;
  - dall'«esperienza»: l'invariante «uno solo al lavoro», la striscia «Ufficio», il filo di luce dal Core, i corpi predefiniti da hash, una sola tabella stati → parole/segni, gli annunci solo sui passaggi.
- Il corpo sta **nella scena** (componente salvato con `applyUser`) e non in un `bodies.json` separato: undo, registro, validazione e store unico vengono gratis. Il prezzo è che due postazioni dello stesso agente non possono esistere (vietato), e chi ricollega una postazione orfana tiene il corpo.
- In O1 si «risponde» con **«Rispondi e riprendi»** sullo stop dell'autopilota, attraverso la `note` già esistente nella ripresa. Lo strumento `ask` in background continua a rispondere «decidi tu» fino a O2, e la Scheda lo dice.
- Modalità predefinita per un compito affidato: **«Indaga e proponi»** (Piano).
- Ufficio unico per tutti i progetti (la stanza è per utente), con le postazioni che portano `projectPath`. Le personas del registro restano fuori da O1.
- Tetto di 12 postazioni dentro le 64 entità. Una postazione oltre il tetto viene rifiutata alla posa con un messaggio, non scartata in silenzio.
- Posa solo manuale: niente posti assegnati in automatico ai nuovi agenti.
- Un nono sottoagente si può affidare direttamente, ma il pianificatore non lo sceglie mai (`teamFor` ≤ 8). La Scheda lo dice.
- Il lavoro va fatto dopo che le modifiche ancora aperte su `feat/workspace-v3d` sono state committate (tip attuale `da03ba6b`).

## Come è nata
Progettata da un workflow (2026-11-12): quattro letture indipendenti del
codice (sottoagenti, coda ed esecuzione, stanza, superfici di
interazione), tre disegni da angoli diversi (MVP, esperienza,
architettura/sicurezza), un giudice che ha scelto «architettura» (42/45) e
innestato le parti migliori degli altri due. L'utente ha detto «procediamo»:
O1 si costruisce con le proposte qui sotto come predefinite, le domande
restano aperte e una risposta diversa cambia solo dati e testi.

## Domande per l'utente
> **Decise il 2026-11-12 su delega dell'utente** («procedi in automode»):
> ognuna è una «Scelta di Claude su delega (2026-11-12)» col suo motivo in
> `docs/superpowers/specs/2026-11-12-workspace-v3d-competitors.md`,
> sezione «3. Scelte su delega». In breve: 1 sottoagenti + generalista,
> 2 un ufficio solo (oltre 12 una seconda stanza, dopo), 3 «Indaga e
> proponi», 4 O2 sì nel giro dopo e O3 no per ora, 5 scelte chiuse
> (niente colori liberi né corpi `.glb` in R1), 6 sì, 7 sì (animato solo
> mentre qualcuno lavora o serve te), 8 apre soltanto il pannello, 9
> annunci per Orca attivi di default e frasi parlate a richiesta; O5 no
> per ora. Restano all'utente la 10 (R2, Flutter ≥ 3.47.1) e O8. Le
> domande qui sotto sono com'erano.

1. Chi abita l'ufficio in O1: solo i sottoagenti, sottoagenti + generalista di ogni progetto (proposta), o anche le 12 personas dell'app?
2. Un ufficio per tutti i progetti (proposta) o un piano per progetto?
3. Predefinito di «Affida»: «Indaga e proponi» (proposta) o «Esegui»?
4. Va bene che in O1 l'agente lavori da solo in coda e si possa rispondergli solo quando si ferma con «Serve te»? Oppure vuoi subito O2 (le sue domande come card) o O3 («Parla con lui» in chat, che occupa la GPU mentre aspetta)?
5. Stile dei corpi: bastano umanoide, robot, drone e astratto, con testa, tre colori HUD, fino a due accessori e la scrivania? Vuoi anche colori liberi fuori dalla palette, o un `.glb` della libreria come corpo (una sola tinta, conta nei 40k triangoli)?
6. Tetto di 12 postazioni: va bene?
7. Movimento: l'anello e il filo di luce animati solo mentre qualcuno lavora (spenti col risparmio energetico) ti vanno bene, o preferisci solo colori e parole?
8. L'ufficio può creare o modificare sottoagenti (con te che salvi), o deve solo aprire il pannello «Sottoagenti» (proposta)?
9. Annunci per Orca e frasi parlate sui passaggi (partito, serve te, finito): attivi di default o a richiesta?
10. R2 (Flutter ≥ 3.47.1 + `flutter_scene`) per corpi animati veri: se ne parla dopo lo spike M5?
