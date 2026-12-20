<!-- Data: 2026-10-12 · Revisione 2 (dopo le 32 obiezioni della revisione dello stesso giorno, §14). Estende 2026-10-10-graph-observability-design.md (§5 F4, §7.3-C, §7.4) e 2026-10-11-graph-f3-obsidian-design.md (§11 e le righe UX-14, F3-07, F3-08 della §14, più le §16–§19 che ne hanno cambiato il codice). È il design di dettaglio della F4, non sostituisce il piano. Stato verificato su HEAD 52ce083 (worktree claude/development-status-99cbce). Dati veri letti in sola lettura: ~/.brainiac/knowledge_graph.json, ~/BrainiacPlus/.brainiac/knowledge_graph.json, le chat in ~/.local/share/com.cm999club.brainiac_plus/, usage_ledger.jsonl, shared_preferences.json, i progetti di ~/sviluppo e ~/BrainiacPlus/agent_workspace, Prometheus su 127.0.0.1:9090 (solo query). Script di misura in /tmp/claude-1000/f4/. -->

# F4 — Le esecuzioni incontrano il codice

## 0. In dieci righe

1. La domanda della F4 è «quale esecuzione ha toccato quale file, cosa
   dipende da lì, e come va quel pezzo di sistema». **La risposta c'è già
   nei dati**: sulle esecuzioni registrate con un progetto il join
   esecuzione↔file del `SourceGraph` riesce **12 volte su 12** (§1.3).
   Mancano le superfici, e prima vanno sistemati sei difetti del registro.
2. I difetti, tutti misurati (§1.8): la cartella di lavoro non è registrata
   (`root`), gli id dei file sono relativi e collidono, le scritture della
   modalità Piano sono registrate come scritture, una run che fallisce
   **perde** le sue scritture, il padre di una run di team le conta **due
   volte** (anche i token), e i contatori Prometheus **perdono il primo
   evento** di ogni serie.
3. Chiave di join: con un id assoluto **l'id è il path**; solo per gli id
   relativi di prima si ricostruisce con la cartella della run. Gli id
   relativi di prima si **migrano una volta** al caricamento, con un backup
   (§3.2).
4. **Una parola per esecuzione** (`runToneOf`, §3.4): il verdetto
   (`passata`, `passata con riserva`, `bloccata`, `fallita`) con accanto il
   motivo («fallita · errore di comunicazione»), uguale su mappa, barra
   d'info, chip, foglio, Agent Runs e semantica. Le cause esterne (motore AI
   giù, app chiusa) hanno un **glifo proprio** (⏻), mai il rosso.
5. Sulla mappa **un solo anello bianco** dice «scritto da un agente», sempre
   staccato dal nodo da un intervallo scuro; il tono va in un **badge col
   glifo** (✓ ! ✕ ⏻) quando il nodo è grande abbastanza da avere il suo
   glifo. Mai i colori dei riempimenti, mai la taglia, nessun canale che la
   legenda non spieghi (§3.7).
6. Il **raggio d'impatto** è «quanti file ne dipendono, direttamente o
   tramite un altro» (§3.6). Si dice «almeno N»; «impatto alto» solo da 30
   in su, che è affermabile; mai «basso». Solo cautela, solo interfaccia:
   mai nel testo dei messaggi né nei prompt; CommandGuard resta l'unico
   blocco, Rizzo Flow non viene interpellato.
7. Il raggio si vede **dove si può agire**: sotto il risultato di
   un'esecuzione in Agent mode (accanto ad «Annulla le modifiche») e di un
   Piano, nell'editor, nella barra d'info del grafo del codice, nel
   dettaglio dell'esecuzione (§5).
8. **Metriche a insieme chiuso** (PR 4.1): il registro dichiara i valori di
   ogni label e fa partire ogni serie da 0, così `increase()` conta anche il
   primo evento. Strumenti, stop code × verdetto, persona, energia,
   crescita della memoria; i nomi dei progetti solo con un opt-in spento,
   al più 20. Mai prompt, path, comandi o nomi liberi.
9. Il **time-lapse** (dalla F3 §11) si divide: prima la **memoria**, che
   sulla memoria vera dell'utente parte (7 momenti, 18 nodi datati); poi il
   **codice**, dopo i segni sulla mappa, che fa accendere i file di rete7
   alle sue tre esecuzioni e, dove c'è git, cresce dalla storia git
   dicendolo («Crescita da git»).
10. **35 commit** in sei PR (la 4.6 opzionale), ognuno con i test da
    scrivere prima: ~11,5 giorni-persona (+1 la 4.6). Nessuna dipendenza
    nuova, nessun file locked. Un solo file dell'altra sessione toccato,
    con una riga (`observability_section.dart`, commit 8).

### 0.1 Cosa vedrai il primo giorno

Sui dati che l'app installata legge davvero (§1.1), non su quelli di
sviluppo:

- **Solo rete7 ha esecuzioni.** L'app installata parte con la cwd
  `$HOME` e legge `~/.brainiac`: 7 esecuzioni, tutte su rete7, di cui 3
  hanno scritto 6 file. lumenbistro, bp, verdeurbano non hanno
  esecuzioni né `.brainiac/`: lì niente anelli, e l'interruttore
  «Esecuzioni sui file» è spento con il motivo (§5.9). BrainiacPlus stesso
  non è un progetto della dashboard (domanda 5, §11).
- **rete7 al primo sguardo** («Per area», test nascosti, i default): 5 dei
  6 file scritti sono sulla mappa con l'anello bianco (il sesto è
  `test/widget_test.dart`, nascosto; l'intestazione lo dice). Badge ✓ su
  `game_screen.dart`; badge ⏻ grigio su `water_grid.dart`, `levels.dart`,
  `progress.dart`, `home_screen.dart`, perché le ultime esecuzioni che li
  hanno scritti si sono fermate per il motore AI («fallita · errore di
  comunicazione», «fallita · modello non raggiungibile»): **nessun file
  dipinto come rotto**. I badge compaiono dove il nodo mostra il suo glifo
  (raggio a schermo ≥ 7 px); con 6 file dovrebbe accadere già al primo fit,
  e il PNG del commit 24 lo verifica invece di supporlo.
- **Impatto**: il massimo di rete7 è 4 dipendenti, quindi nessun «impatto
  alto»; dove i dipendenti sono più degli importatori diretti la barra
  d'info lo dice («ne dipendono almeno 3»), altrove niente di nuovo.
- **Time-lapse della memoria**: parte (7 momenti, 18 nodi datati, §6.1).
  **Del codice**: su rete7 parte e accende i file alle 3 esecuzioni (rete7
  non ha commit); su lumenbistro è «Crescita da git · nessuna esecuzione ha
  scritto qui».
- **Prometheus**: le serie nuove compaiono a 0 subito dopo l'avvio; le
  esecuzioni di un'istanza di sviluppo aperta insieme all'app installata
  non ci arrivano (non ha la porta :9464, §7.1).

---

## 1. Fatti misurati (2026-10-12)

Script in `/tmp/claude-1000/f4/` (`kg_stats.py`, `chat_tasks.py`,
`join_measure.dart`, `blast2.dart`), eseguiti con
`dart --packages=<worktree>/.dart_tool/package_config.json` (JIT, Ryzen 9
9950X3D). Il commit 17 porta il calcolo del raggio in
`tool/graph_lod_stats.dart --blast`, così i numeri di §1.4 si rifanno.

### 1.1 Le esecuzioni registrate

Due file, perché il percorso è relativo alla cwd del processo
(`knowledge_graph_controller.dart:163`, `Directory.current`):

| | `~/.brainiac/` (app installata) | `~/BrainiacPlus/.brainiac/` (`flutter run`) |
|---|---|---|
| Chi lo legge | il bundle release, partito con cwd `/home/utente` (verificato su `/proc/<pid>/cwd`) | l'app di sviluppo |
| Ultima scrittura | 2026-10-12 09:04 | 2026-10-10 14:52 |
| Nodi / archi | 18 / 15 | 53 / 30 |
| Esecuzioni | 7 | 31 |
| … con `startedAt` | 7 | 13 (18 legacy senza props) |
| … con `project` | **7** (tutte rete7) | 6 (3 rete7, 3 meteolab_app) |
| … con `verdict` | 7 (5 `failed`, 1 `blocked`, 1 `passed`) | 0 |
| `stopCode` | 3 `transportError`, 2 `backendUnavailable`, 1 `cancelled`, 1 `done` | — |
| `outcome` | 6 `stopped`, 1 `completed` | 8 `completed`, 3 `failed`, 2 `stopped`, 18 assente |
| `source` | 7 `inline` | 12 `inline`, 1 `background`, 18 assente |
| `planMode` | 7 `false` (tutte in Agent mode) | 12 `false`, 1 `true`, 18 assente |
| Archi `wrote` / `ran` | 10 / 5 | 10 / 20 |

- L'app vede **solo il file della sua cwd**. Le 31 dell'altro file restano
  fuori finché la F8.8 (dove sta il grafo) non è decisa dall'utente (§11).
- Chat salvate: solo rete7 e meteolab_app (più la chat globale).
  lumenbistro e bp non hanno `.brainiac/`.
- `AgentTaskRecord` (nei messaggi, campo `task`) **non è una fonte di join**:
  nessun id di esecuzione, `changed` relativo e senza cartella. Gli archi
  `wrote` restano la fonte; il record serve ad «Annulla», alla ripresa e,
  dal commit 22, alla striscia d'impatto sotto il messaggio.
- `extended_app_settings.projectRoots` = `[]`: le radici della dashboard
  sono `agent_workspace` e `sviluppo`, e lo scanner elenca solo i figli di
  una radice. BrainiacPlus non è un progetto della dashboard.

### 1.2 Come sono scritti i path

- **Dentro un progetto**: relativi alla radice, POSIX
  (`lib/game/water_grid.dart`). È la C7 della Fase 1: tutti i 10 archi di
  `~/.brainiac` sono così, e tutti vengono da esecuzioni con `project`.
- **Senza progetto** (8 archi su 20, tutti legacy di luglio): relativi a
  una cartella che il registro non ha scritto. Il sandbox oggi è
  `~/BrainiacPlus/agent_workspace` (`buildAgenticRunner`), prima era
  relativo alla cwd: **non si può ricostruire senza indovinare**.
- **Id senza progetto nel nome**: `file:lib/main.dart`,
  `file:test/widget_test.dart`, `file:pubspec.yaml` esistono in ogni
  progetto Flutter. Nel secondo file `file:lib/arcobaleno_animation.dart` ha
  scrittori con e senza progetto.
- **`props.path` vince l'ultimo**: `upsertNode` fonde i props
  (`{...props, ...extra}`), quindi un nodo scritto da due cartelle diverse
  tiene il path relativo dell'ultimo scrittore.
- **Modalità Piano**: `AgentToolExecutor._writeFile` in `readOnly`
  restituisce `ok: true, «PLAN: would write …»`, e `GraphRecorder` registra
  ogni `writeFile`/`editFile` riuscito come `wrote`. Sui dati veri l'unica
  esecuzione di Piano non ha archi, ma il percorso del codice è quello.
- **Il sandbox ricade sul progetto**: se `projectPath` non esiste,
  `buildAgenticRunner` lavora nel sandbox ma l'esecuzione registra comunque
  `project: <path>`.

### 1.3 Il join oggi

Per ogni arco `wrote`: radice = `project` dell'esecuzione → path assoluto →
progetto della dashboard che lo contiene (il più lungo) → path relativo →
`SourceGraph.indexOf` (`join_measure.dart`).

| File del grafo | Archi `wrote` | Con una radice | File su disco | In un progetto della dashboard | **Nel `SourceGraph`** |
|---|---|---|---|---|---|
| `~/.brainiac` | 10 | 10 | 10 | 10 | **10** |
| `~/BrainiacPlus/.brainiac` | 10 | 2 | 2 | 2 | **2** |
| Totale | 20 | 12 | 12 | 12 | **12 (60%; 100% di quelli con radice)** |

**Ultimo scrittore di ogni file di rete7** (`~/.brainiac`):

| File | Ultima esecuzione che l'ha scritto | Verdetto · stop code |
|---|---|---|
| `lib/game/game_screen.dart` | 1791786244346 (12/10 08:24) | passed · done |
| `test/widget_test.dart` | 1791786244346 | passed · done |
| `lib/game/water_grid.dart`, `levels.dart`, `home_screen.dart` | 1791735173214 (11/10 18:12, 25 passi, 5 file) | failed · **transportError** |
| `lib/game/progress.dart` | 1791732382024 (11/10 17:26, 9 passi, 3 file) | failed · **backendUnavailable** |

- Le 4 «fallite» lo sono **tutte per il motore AI**, non per il codice.
  L'esecuzione `backendUnavailable` ha fatto 9 passi e scritto 3 file,
  anche se il commento di `StopCode.backendUnavailable` dice «Nothing was
  attempted»: il motore è sparito a metà.
- La stessa 1791735173214 ha scritto anche `test/water_grid_test.dart` con
  un `cat > … <<'EOF'`: un comando, invisibile ai segni (§8).
- Scansione in isolate: rete7 41 file in 9 ms, meteolab_app 36 in 1 ms,
  questo worktree 951 file / 3.410 archi in 49 ms.

### 1.4 Il raggio d'impatto: cosa dicono i numeri

BFS all'indietro sugli archi d'import del `SourceGraph`, sui file di codice
Dart (`blast2.dart`). «Entro 2» conta gli importatori che non sono test,
diretti o tramite un altro.

| Progetto | File di codice Dart | Ciclo d'import più grande | Importatori transitivi (non test) p50 · p90 | **Entro 2** p50 · p90 · max | < 5 · 5–29 · ≥ 30 | BFS su tutti i file |
|---|---|---|---|---|---|---|
| BrainiacPlus (worktree) | 436 | **50 file** | 58 · 106 | 7 · 28 · 115 | 165 · 232 · **39 (9%)** | 12 ms |
| lumenbistro | 244 | 16 | 20 · 32 | 3 · 13 · 91 | 151 · 85 · **8 (3%)** | 0,5 ms |
| bp | 212 | 1 | 5 · 15 | 2 · 10 · 64 | 145 · 62 · **5 (2%)** | 0,1 ms |
| verdeurbano | 554 | **108 file** | 120 · 127 | 5 · 21 · 241 | 259 · 265 · **30 (5%)** | 3,7 ms |
| rete7 | 6 | 1 | 3 · 4 | 2 · 4 · **4** | 6 · 0 · 0 | < 0,1 ms |

- Il **transitivo non distingue**: dove c'è un ciclo grande quasi ogni file
  lo raggiunge (BrainiacPlus 58, verdeurbano 120).
- **Entro 2 distingue**: 30 mette «alto» sopra il p90 di ogni progetto
  (2–9% dei file). Sotto 30 non si può dire «basso»: è un minimo, non un
  massimo (§3.6).
- I test che raggiungono un file transitivamente sono troppi (BrainiacPlus
  p50 71): si contano solo quelli entro 2.
- Sul progetto con esecuzioni (rete7) il massimo è 4: oggi «esecuzioni ×
  impatto significativo» è vuoto. lumenbistro (impatto senza esecuzioni) è
  il caso da verificare a mano (§13); BrainiacPlus resta per il bench.

### 1.5 Prometheus e le label

- `127.0.0.1:9090` **risponde** (3.13.1, ritenzione `15d`, `admin-api` e
  ricevitore OTLP spenti). Target `brainiacplus` su `127.0.0.1:9464`, `up`.
  Dal 2026-10-11 l'exporter ascolta **solo su loopback** (`cdf6069`).
- Storia della serie: dal 2026-10-11 18:00 circa; prima con
  `instance="host.docker.internal:9464"`, ora `127.0.0.1:9464`. Ogni query
  aggrega (`sum by (…)`), mai filtra per `instance`.
- **`increase()` sottostima.** Il registro crea una serie al primo `inc()`
  (`Counter.inc`: `_series[key] = (_series[key] ?? 0) + by`); solo
  `build_info` parte nel costruttore. Il primo campione di una serie è già
  1 (o N), e `increase()`/`rate()` non contano mai quel primo evento.
  Misurato in sola lettura: `runs_total{instance="127.0.0.1:9464",
  outcome="completed"}` nasce a 1 il 12/10 08:37:17 (l'esecuzione delle
  08:24, chiusa alle 08:37:12, mai contata); la serie `stopped` di
  `host.docker.internal` nasce a 3. `sum(increase(brainiacplus_runs_total
  [15d]))` = 3,0036, ma nella finestra sono finite 4 esecuzioni (≈19:12,
  19:13, 08:37, 09:04); quella delle 09:04 è contata solo perché un 5→1
  sembrava un reset. In un'app desktop le sessioni sono brevi e quasi ogni
  combinazione di label scatta una volta per sessione: senza le serie a 0
  le metriche nuove leggerebbero quasi sempre 0.
- Adesso l'app esporta 6 serie (nessuna esecuzione dall'ultimo avvio); il
  job `brainiacplus` ne ha 11 in Prometheus; la testa del TSDB 5.254.
  Query istantanea: 0,4 ms.
- Insiemi chiusi nel codice: `ToolType` 17, `StopCode` 14, `RunVerdict` 4,
  persone del registro 12 (`dashboard`, `terminal`, `packages`,
  `automation`, `file_manager`, `ai_assistant`, `core`, `code_review`,
  `test`, `safety`, `action`, `coordinator`), `outcome` 5, `source` 3
  (`inline`, `background`, `team`), `NodeType` 8, `EdgeRelation` 7.
- Il registro **non controlla le chiavi** delle label contro `labelNames`, e
  `outcome`/`source` entrano grezzi in `runs_total`.
- **Conseguenza di design**: nessuna metrica porta un path, quindi
  **Prometheus non può dare uno stile ai file** (D7).
- Memoria al tetto? `maxTaskNodes` = 200; oggi 7 e 31 esecuzioni.

### 1.6 Energia

`usage_ledger.jsonl`: 9 righe dal 2026-10-09 al 2026-10-12, tutte con
`energyWh` (da 1,8 a 166,8 Wh per esecuzione). Il valore lo calcola
`recordRunUsage` integrando **la potenza dell'intera GPU** sulla finestra
`[fine − durata, fine]` (`usage_providers.dart`, `_energyFor`): è l'energia
della finestra, non quella causata dall'esecuzione. La riga delle 09:04
(1791787558956, `backendUnavailable`, 401 token generati) vale **88,9 Wh in
18,3 minuti** (≈ 291 W medi): l'esecuzione ha aspettato un motore che non
rispondeva, mentre la GPU lavorava per altro. Le finestre si sovrappongono:
il padre di un team contiene quelle dei sottocompiti, e un'esecuzione in
background resta aperta mentre aspetta la chat. Non arriva né al grafo né a
Prometheus.

### 1.7 La storia git dei file (per il time-lapse del codice)

`git -c core.quotepath=off -C <progetto> log --no-renames --diff-filter=A
--name-only --format=@%ct --relative`:

| Progetto | Git | Tempo | File tracciati con una nascita: senza `--no-renames` → con |
|---|---|---|---|
| BrainiacPlus (checkout principale) | proprio, 1.251 commit | 0,04–0,06 s | 1.027 → **1.047 su 1.047** |
| verdeurbano | proprio, 1.262 commit | 0,03–0,36 s | 1.859 → **1.896 su 1.897** |
| lumenbistro | proprio, 52 commit | 0,08 s | 853 → **854 su 854** |
| bp | proprio, 72 commit | 0,10 s | — |
| rete7 | proprio, **nessun commit** («does not have any commits yet») | exit 128 | — |
| meteolab_app, hello_word, rainbow_arc | **dentro il repo di BrainiacPlus**, ignorati | 0 s, uscita 0, **0 righe** | — |
| verdeurbano-gtm, brainiac-keynote, _purge_backup | nessun git | — | — |

- Senza `--no-renames` un file spostato non ha una `A` al suo nome nuovo.
- Tre casi da distinguere: storia vera, **uscita 0 senza righe** (cartella
  ignorata dentro un repo più grande), uscita ≠ 0.
- `ProjectGitService` usa un `CommandRunner` che restituisce solo l'output:
  da qui la sentinella della F3-07.
- **L'unico progetto con esecuzioni (rete7) non ha storia git**; quelli con
  storia (lumenbistro, bp, verdeurbano) non hanno esecuzioni (§6.1).

### 1.8 Cosa c'è già, e i difetti (letti, non supposti)

- **Codice**: `SourceGraph` (file relativi ordinati, archi, `indexOf`
  binario, `fingerprint`, `truncated`), `projectSourceGraphProvider` con la
  rilettura 500 ms dopo una scrittura **solo mentre qualcuno guarda** (una
  scrittura senza spettatori si rilegge al ritorno), `sourceScanReads(rel)`
  (che risponde **vero per `pubspec.yaml`**, letto per il nome del
  pacchetto, ma `.yaml` non è fra le estensioni della scansione: non è mai
  fra i file), `CodeGraphView` (taglio delle cartelle **adattivo sui file
  visibili**, `countsExcludedFiles` per i conteggi), `CodeGraphModel`,
  `codeLocalGraph`, `CodeMapBuilder` (senza file aperto, i 40 file con più
  archi d'import).
- **Tela**: `GraphViewModel` (`sameGraph` vs `sameContent`), `GraphCanvas.
  hidden`, `KeyedGraphCanvas` (carry per chiave, tenuta di 60 tick, avvio
  tiepido solo se almeno metà delle chiavi ha un posto), `GraphScene`
  (aloni a `0,18`, raggio 2,2·r, per **ogni** nodo ≥ 2,5 px; da
  `iconMinRadius` = 7 px il nodo è un anello di 1,5 px nel suo colore che
  ospita il glifo; **selezione** = anello nel colore del nodo a r+4, 2 px;
  **hover** = anello bianco α 0,75 a r+3, 1,2 px; glifi al più 200).
  `GraphInfoBar`: 48 px, **una riga** (glifo, testo su due righe, pulsanti,
  ✕), ogni azione applicabile è un pulsante, compatta sotto 560 px, i
  dettagli in una riga in ellissi.
- **Colori**: `codePalette` file = `ok` (verde), test = `indigo`, cartella =
  `accentGlow`, documento e libreria = `neutral`; `groupColors` = `danger`,
  `accentGlow`, `amber`, `ok`, `indigo`, `violetSoft`, nell'ordine in cui
  «Per area» li assegna (**il default** del grafo del codice). Su rete7
  `graph_lod_stats` dà le aree `['lib/game','lib']`: `lib/game` è **rossa**.
- **Impostazioni**: `GraphFilters.tests` = `false` di default; rete7 non ha
  `graph.json`. Il Vicinato (`GraphLocalSettings`: profondità 1, Entranti e
  Uscenti accesi) si salva in `<progetto>/.brainiac/graph.json`; F3 ha già
  un override transitorio (`_localDepth`, «finché l'utente non ne sceglie
  una»). lumenbistro e bp non hanno `.brainiac/`.
- **Esecuzioni**: `GraphRecorder.recordRun` → `KnowledgeGraphController.
  recordRun` → `onRunObserved` → `observeRun` (Prometheus, ledger, OTLP);
  cinque punti costruiscono `RunMeta` (chat ×2, background ×2, team ×1); due
  chiamate a `buildAgenticRunner` (`agentRunnerProvider` e la coda).
  `AgentToolExecutor.execute` è l'imbuto degli strumenti, ma i rifiuti del
  gate QA e i «Not run again» del runner non ci passano.
- **Difetti del registro**:
  - una run che lancia in chat è registrata con `const []` passi (il
    `catch` di `_runAgent`), e così ogni compito in background non
    completato (`onFinished`): le scritture fatte prima si perdono. Sui dati
    veri le 3 `failed` di `~/BrainiacPlus/.brainiac` hanno 0 archi;
  - il padre di un team è registrato con `allSteps`, l'unione dei passi dei
    sottocompiti, che sono registrati anche loro: ogni file scritto da un
    team ha **due** scrittori, e i token del padre (somma dei figli) contano
    due volte in `run_tokens_total` e nel ledger;
  - `startedAt` è un ISO locale senza fuso (`2026-10-11T17:24:33.748452`);
    l'ora legale finisce il 2026-10-25, e l'utente lavora anche alle 2.
- **Chat**: il ramo «📋 Piano pronto» e il ramo «✅ Fatto: modificato …» del
  resoconto (`ai_chat_controller.dart` ~2079–2095); «Annulla le modifiche»
  sotto il messaggio (`message_bubble.dart`). `_buildChatHistory` manda al
  modello gli **ultimi 10 messaggi verbatim**: tutto ciò che è nel testo del
  resoconto arriva nel prompt.
- **Editor**: «Modifica con l'AI» **chiude l'editor**
  (`onEditWithAi: () => setState(() => _selectedFile = null)`), non
  precompila niente.
- **Parole oggi**: `RunVerdict.label` = passata / passata con riserva /
  bloccata / fallita; `StopCode.label` (es. «errore di comunicazione»);
  Agent Runs colora per esito (`_OutcomeMeta`: `stopped` → «Fermata»,
  arancio); la memoria ha i preset «Per esito» (primo) e «Per verdetto»
  («non superate», «superate»); l'alias di `verdict:passed` è `superata`.
  La UI dice «esecuzioni» («Storico esecuzioni», Agent Runs), «passi» sono
  quelli dell'agente («Fermo al limite di 12 passi»), e ▶ è «Avvia» nella
  pagina del progetto.
- **Rizzo Flow** giudica solo i comandi (`decisionEngineRiskCheck`). La F4
  non gli chiede niente.

---

## 2. Decisioni (e perché)

| # | Decisione | Perché |
|---|---|---|
| D1 | Il join è **per arco**. Con un id assoluto `file:/…` il path è l'id, punto. Solo per un id relativo di prima: base = `root ?? project` dell'esecuzione + `path` | Un nodo scritto da due cartelle tiene il `path` dell'ultimo scrittore (§1.2): la base dell'altro darebbe un path sbagliato |
| D2 | Mai indovinare la radice di un'esecuzione senza `root` né `project` | La regola del resolver d'import; 8 archi restano «senza progetto», ed è la verità. Con il solo `project` (le esecuzioni di prima del commit 10) la base è il progetto, marcata «≈» nel dettaglio |
| D3 | Le esecuzioni di Piano non contano mai come scritture, nemmeno quelle legacy (`planMode=true`) | Il registro le chiamava `wrote`; da qui si chiamano `proposed` |
| D4 | Raggio = **dipendenti non test, diretti o tramite un altro** (entro 2 import); «impatto alto» da 30; mai un livello «basso» o «medio» | §1.4: il transitivo è dominato dai cicli; un minimo afferma «alto», non «basso» |
| D5 | Raggio = **cautela, solo interfaccia**: chip e righe disegnate dai metadati, mai nel testo dei messaggi (che va nel prompt), mai un gate, mai una domanda a Rizzo Flow | CommandGuard resta l'unico blocco; il prompt è F7 |
| D6 | Sulla mappa: **un anello bianco di presenza** staccato da un intervallo scuro, e il tono in un **badge col glifo** dove c'è il glifo. Mai i colori dei riempimenti, mai la taglia, mai un canale senza voce in legenda | Un anello nel colore del nodo si mimetizza o sembra una selezione (UX-01); larghezze e aloni non si decodificano (UX-07) |
| D7 | Prometheus non tocca i nodi; dà solo uno storico per app e progetto, opzionale, con la memoria al tetto | Senza path nelle label non sa dei file (§7.3-C del piano) |
| D8 | Le label sono **insiemi dichiarati nel registro**, con ogni serie a 0 dall'avvio; i nomi dei progetti dietro un opt-in **spento**, al più 20, salvato fuori da `ExtendedSettings` | `increase()` perde il primo evento (§1.5); privacy; l'altra sessione lavora su `ExtendedSettings` |
| D9 | Un'energia per esecuzione, letta una volta, chiamata **«energia GPU nella finestra»**; le somme sono un massimo; mai il padre di un team | §1.6: la finestra conta anche il lavoro degli altri e si sovrappone |
| D10 | Il time-lapse avanza per **momenti** (al più 200); la memoria parte con ≥ 10 nodi datati e ≥ 3 momenti, il codice con ≥ 3 momenti di esecuzione o ≥ 10 momenti di git | §0.1: le soglie partono dai dati veri dell'utente |
| D11 | Maschere del time-lapse: una nuova per fotogramma, mai mutata, con una revisione esplicita | F3-08 |
| D12 | Nessun alias fra checkout dello stesso repo | Contenuti diversi |
| D13 | **Una parola per esecuzione**: `runToneOf`, verdetto + motivo, l'esito solo per le esecuzioni senza verdetto | UX-02: oggi la stessa esecuzione ha tre nomi e due colori |
| D14 | **Un gesto d'ispezione non riscrive le impostazioni salvate**: «Impatto» è un Vicinato transitorio, i tap su legenda e intestazione usano «Evidenzia» | UX-09: un tap creava `.brainiac/graph.json` nei repo dell'utente |
| D15 | Il **padre di un team è un contenitore**: niente archi verso file e comandi, niente token né energia; li hanno i sottocompiti | §1.8: oggi conta tutto due volte |
| D16 | Tempi nuovi in **UTC**; «l'ultima» esecuzione è quella **finita** per ultima | Ora legale; un'esecuzione in background finisce dopo una della chat partita dopo |

---

## 3. Modello dati e API

### 3.1 `RunMeta` e il registro

`lib/features/ai_assistant/knowledge/graph_recorder.dart`:

```dart
class RunMeta {
  // … campi di oggi …
  /// Persona del registro per un sottocompito di team; null per una run sola.
  final String? agent;

  /// La cartella in cui l'esecutore ha lavorato davvero (il progetto se
  /// esisteva, altrimenti il sandbox). Scritta su **ogni** esecuzione nuova,
  /// anche quando è uguale a [project]: la sua assenza dice «di prima».
  final String? root;

  /// Sottocompiti di un team; > 0 = contenitore (D15).
  final int subtasks;

  /// Wh della GPU sulla finestra dell'esecuzione; null = non misurabile.
  final double? energyWh;

  RunMeta withEnergy(double? energyWh);
}

/// Cosa ha aggiunto una registrazione: per le metriche di crescita.
class RecordedRun { final List<(NodeType, NodeType, EdgeRelation)> newEdges; }

static RecordedRun recordRun(KnowledgeGraph graph, {…}); // prima void
```

- **Dove nasce `root`**: `AgentRunResult.workspaceRoot` (nuovo), che
  `AgenticRunner` riempie con `executor.workspaceRoot`; il team prende
  quello del suo primo sottocompito. I cinque punti che costruiscono
  `RunMeta` leggono **lo stesso campo**, mai il `projectPath` del compito
  al momento della registrazione. `resolveAgentWorkspace(String?
  projectPath, {String? home, bool Function(String)? dirExists}) →
  ({String root, bool sandbox})` esce da `buildAgenticRunner` in
  `lib/features/ai_assistant/services/agent_workspace.dart`.
- **Props nuovi del nodo task** (stringhe): `agent`, `root` (sempre),
  `subtasks` (solo > 0), `energyWh` (due decimali); `startedAt` in UTC
  (`toUtc().toIso8601String()`, con la `Z`; `DateTime.tryParse` legge anche
  i vecchi, locali).
- **Id del file**: `file:<assoluto POSIX normalizzato>` quando c'è una base
  (`root`); `file:<path>` come oggi solo senza base. `label` = basename.
  `props.path` = relativo alla base **del primo scrittore**: il registro
  non lo riscrive su un nodo che esiste già (è solo per la vista: `path:lib/`
  nella query della memoria resta com'è).
- **Modalità Piano**: con `meta.planMode` le scritture riuscite diventano
  archi `EdgeRelation.proposed` (valore nuovo; `fromJson` legge l'ignoto come
  `unknown`).
- **Contenitore** (D15): con `meta.subtasks > 0` il registro scrive il nodo
  e i props, **nessun** arco `wrote`/`ran`/`proposed`. `TeamOrchestrator`
  restituisce `AgentRunResult.subtasks`; la coda lo passa a `RunMeta`.
- **Esecuzioni che falliscono**: la chat accumula gli `AgentStep` che arrivano
  da `onStep` e nel `catch` li passa a `_recordRun`; la coda in background
  tiene i passi di ogni compito e li passa a `onFinished` (oggi `const []`).
- **Energia**: `KnowledgeGraphController({double? Function(RunMeta)?
  energyOf})`; `meta = meta.withEnergy(energyOf?.call(meta))` prima del
  registro (mai per un contenitore), poi `onRunObserved` con la stessa
  `meta`; `recordRunUsage` usa `meta.energyWh`.
- **Crescita**: `onGraphChanged(RecordedRun, int prunedRuns, KnowledgeGraph)`,
  callback opzionale dopo il salvataggio.
- `AgentRunInfo` guadagna `agent`, `root`, `subtasks`, `energyWh` e
  `endedAt` (= `startedAt + durationMs`, o `startedAt`). Chi mostra le date
  le converte con `toLocal()`.

### 3.2 La migrazione degli id relativi (una volta, al caricamento)

`migrateFileIds(KnowledgeGraph) → KnowledgeGraph?` (pura, in
`lib/features/ai_assistant/knowledge/file_id_migration.dart`), applicata in
`KnowledgeGraphController._load` prima di qualunque salvataggio:

- per ogni nodo file con id relativo: si raggruppano gli archi entranti
  (`wrote`, `proposed`) per base dello scrittore (`root ?? project`); ogni
  gruppo va su `file:<base/path>` (creato o fuso), gli archi si spostano; il
  nodo relativo resta solo per gli scrittori **senza base** (D2);
- `props.path` del nodo nuovo = il path relativo di prima;
- **idempotente** (un grafo migrato restituisce `null`: niente da fare) e
  deterministica: ordini stabili, nessuna data;
- se cambia qualcosa, prima di salvare si scrive una volta
  `knowledge_graph.json.pre-f4` accanto al file (mai sovrascritto se c'è già).

Su `~/.brainiac`: 6 nodi relativi, tutti con scrittori su rete7 → 6 nodi
assoluti, nessun relativo resta. Su `~/BrainiacPlus/.brainiac`: i 2 archi con
progetto migrano, gli 8 senza restano relativi.

### 3.3 `RunTouches`: ogni file che un'esecuzione ha scritto

`lib/features/ai_assistant/knowledge/run_touches.dart`, Dart puro (lo legge
anche `tool/`):

```dart
@immutable
class RunTouch {
  final String runId;          // id del nodo task
  final DateTime? endedAt;     // AgentRunInfo.endedAt; null = senza data
  final String? verdict;       // RunVerdict.name
  final String? stopCode;      // StopCode.name
  final String? outcome;       // per le esecuzioni senza verdetto
  final String recordedPath;   // l'id senza «file:» (assoluto) o props.path
  final String? absolutePath;  // POSIX normalizzato; null = senza progetto
  final bool legacyBase;       // base = project perché root non c'era (≈)
}

class RunTouches {
  /// Un passaggio sugli archi `wrote`: mai `proposed`, mai da esecuzioni con
  /// planMode=true, mai da contenitori (subtasks > 0 o archi partOf
  /// entranti, per i dati di prima). Ordinati per (endedAt, runId,
  /// absolutePath); le non datate prima.
  static RunTouches of(KnowledgeGraph graph);
  final List<RunTouch> all;
  List<RunTouch> within(String projectRoot);
  List<RunTouch> ofRun(String runId);   // per un contenitore: i figli
  List<RunTouch> proposedOf(String runId);
}
```

`absolutePath`: id assoluto → l'id senza `file:` (D1); id relativo con una
base (`root ?? project` dello scrittore) → base + il path dell'id; senza base
→ null. Dopo la migrazione (§3.2) gli id relativi restano solo per gli
scrittori senza base, quindi il secondo ramo serve ai grafi non ancora
migrati (test, `tool/`).

### 3.4 `runToneOf`: una parola per esecuzione (D13)

`lib/features/ai_assistant/models/run_tone.dart`, puro:

```dart
enum RunTone { passed, attention, failed, external, unknown }

@immutable
class RunToneInfo {
  final RunTone tone;
  final String word;      // «passata», «bloccata», «fallita», …
  final String? reason;   // StopCode.label, null se «completata» o uguale a word
  final String? hint;     // solo external: «il motore AI non ha risposto: il file può essere a metà»
  String get text;        // «fallita · errore di comunicazione»
}

RunToneInfo runToneOf({String? verdict, String? stopCode, String? outcome});
RunToneInfo runToneOfInfo(AgentRunInfo run);
```

| Verdetto | Stop code | Tono | Parola |
|---|---|---|---|
| `passed` | qualsiasi | passed | «passata» |
| `passedWithConditions` | qualsiasi | attention | «passata con riserva» |
| `blocked` | qualsiasi | attention | «bloccata» |
| `failed` | `transportError`, `backendUnavailable`, `interrupted` | **external** | «fallita» |
| `failed` | altro | failed | «fallita» |
| assente | — (esito `completed` · `stopped` · `cancelled` · `failed` · `interrupted` · assente) | **unknown** | «completata» · «fermata» · «annullata» · «fallita» · «interrotta» · «senza esito», più «(prima dei verdetti)» |

- La parola è sempre `RunVerdict.label`; il motivo è sempre `StopCode.label`
  accanto. Le cause esterne restano «fallita» (lo dice anche il dettaglio,
  «Verdetto: fallita»): le distingue il glifo ⏻, il colore neutro e il
  suggerimento, non una parola nuova.
- Le esecuzioni senza verdetto (solo la memoria di sviluppo) hanno tono
  `unknown`: anello senza badge, la parola del loro esito.
- **Superfici**: badge e legenda (§3.7, §5.1), pillola della barra d'info,
  semantica dei nodi, chip dell'editor, foglio delle esecuzioni, riga e
  intestazione di Agent Runs (sostituisce `_OutcomeMeta` per chi ha un
  verdetto), dettaglio. Un test le confronta tutte su una fixture.
- La memoria: «Per verdetto» diventa il **primo** preset (il motivo per cui
  era secondo, «nessuna run ha ancora un verdetto», non vale più: le 7 di
  `~/.brainiac` ce l'hanno), i suoi gruppi si chiamano con le stesse parole
  al plurale («fallite», «bloccate», «passate con riserva», «passate»,
  «senza verdetto»), e `verdict:` impara gli alias `passata` e
  `passataconriserva` (aggiunti, `superata` resta).

### 3.5 `ProjectRunOverlay`: le esecuzioni sui file di un progetto

`lib/features/dashboard/services/project_run_overlay.dart`, Dart puro:

```dart
enum TouchStatus { joined, pending, gone, unscanned, outside, noRoot }

@immutable
class FileRunStats {
  final int runs;              // esecuzioni distinte che l'hanno scritto
  final DateTime? lastEndedAt;
  final RunToneInfo last;      // dell'ultima finita
  final List<String> runIds;   // la più recente prima, ≤ 50
  final bool legacyBase;
}

class ProjectRunOverlay {
  static ProjectRunOverlay build(
    SourceGraph source,
    Iterable<RunTouch> touches, {       // RunTouches.within(source.root)
    int runsInProject = 0,              // esecuzioni con root/project qui, anche senza scritture
    DateTime? until,                    // time-lapse: solo endedAt ≤ until
  });
  FileRunStats? ofFile(int file);
  FileRunStats? ofFiles(Iterable<int> files);   // cartelle, la mappa
  int get touchedFiles;
  int get writingRuns;
  int get runsInProject;
  double? get energyWhAtMost;         // somma delle finestre: un massimo (D9)
  List<String> get goneFiles;
  int get unscanned;
  static TouchStatus classify(SourceGraph source, String relative,
      {DateTime? runEndedAt});
}
```

- `classify`: `indexOf(rel) != null` → `joined`; altrimenti se
  `sourceScanLists(rel)` (nuovo, in `source_graph_scanner.dart`: estensione
  della scansione e nessuna cartella saltata o col punto; **non**
  `sourceScanReads`, che parla di cosa fa rileggere) e il grafo non è
  `truncated`: `gone` solo se `source.scannedAt` è dopo `runEndedAt`,
  altrimenti `pending` («…»); altrimenti `unscanned` (`pubspec.yaml`,
  `.claude/`, `build/`, un'immagine, oltre i 5.000).
- `SourceGraph.scannedAt` (nuovo, fuori da `fingerprint` e dall'uguaglianza)
  lo scrive lo scanner alla fine della lettura.
- `outside` e `noRoot` li assegna il dettaglio (§5.4).
- «L'ultima» = la più alta `endedAt`, a parità l'id più grande (D16).

### 3.6 `BlastIndex`: chi dipende da un file

`lib/core/graph/blast_radius.dart`, Dart puro:

```dart
@immutable
class BlastRadius {
  final int direct;          // file che lo importano (test compresi)
  final int withinTwo;       // non test, diretti o tramite un altro
  final int testsWithinTwo;
  final int transitive;
  final int cycleSize;       // 1 = nessun ciclo
  bool get high => withinTwo >= BlastIndex.highFrom;   // 30
  /// Quanti dirne in una vista che mostra o no i test.
  int dependents({required bool withTests});
}

class BlastIndex {
  /// CSR degli importatori + SCC (Tarjan iterativo): O(file + archi).
  /// Memo per istanza di SourceGraph (`Expando<BlastIndex>`): una rilettura
  /// con lo stesso fingerprint riusa l'indice tramite il provider.
  static BlastIndex of(SourceGraph source);
  BlastRadius of(int file);            // BFS all'indietro, memo per file
  static const highFrom = 30;
}
```

- Solo dove `source.readsImports` e ci sono archi; altrove nessun raggio e
  nessuna azione «Impatto»: i dettagli dicono «dipendenze: solo nel Dart».
- **Testo**: «ne dipendono almeno N» con N = `dependents(withTests:
  filtri.tests)`, così N non è mai minore di «importato da» nella stessa
  vista (test). Si mostra solo quando N > «importato da» (il secondo import
  aggiunge qualcosa). Con `high`: «(impatto alto)». Mai «passi», mai
  «basso».
- Sempre «almeno»: la scansione vede gli import Dart, non il codice
  generato, la riflessione, i `part` di altri linguaggi, le scritture dei
  comandi.

### 3.7 I segni sulla mappa (D6)

**Colonna**: `GraphViewModel.marks` e `GraphCanvasData.marks`
(`Uint8List?`, 0 = nessun segno, altrimenti `RunTone.index + 1`). Entrano in
`sameContent`, non in `sameGraph`: cambiare i segni ridipinge e non
riavvia il layout. Colonna di lunghezza sbagliata → `ArgumentError`.

**Anello di presenza** (ogni nodo con un segno): bianco opaco
(`GraphNodeStyle.runRing` = `#FFFFFF`), larghezza `w` = 1,5 px, separato dal
nucleo da un intervallo in `HudTheme.background` di `gap` = 1,5 px se il
raggio a schermo è ≥ 3 px, **1 px sotto** (mai 0: sotto i 3 px un anello
attaccato sembrava un nodo più grande). Misure: bianco su `#1E1B4B` 16:1;
distanza ΔE76 dai riempimenti ≥ 29 (il più vicino è `neutral`, 29; `ok` 72,
`rest` 54, `danger` 88, `indigo` 95). L'anello non è mai del colore di un
riempimento né della selezione.

**Badge del tono** (solo dove il nodo ha il glifo: raggio ≥ `iconMinRadius`
e fra i ≤ 200 glifi del fotogramma): un disco di raggio
`clamp(0,5·r, 4, 7)` sull'anello a 45° in alto a destra, bordo di 1 px in
`HudTheme.background`, riempito col colore del tono, con il glifo in
`HudTheme.background`:

| Tono | Glifo (Lucide) | Colore | Contrasto disco/sfondo | Glifo/disco |
|---|---|---|---|---|
| passed | ✓ `check` | `ok` | 9,17 | 9,17 |
| attention | ! `triangleAlert` | `amber` | 7,44 | 7,44 |
| failed | ✕ `x` | `danger` | 4,25 | 4,25 |
| external | ⏻ `unplug` | `neutral` | 9,23 | 9,23 |
| unknown | — (solo l'anello) | — | — | — |

Il significato è nella **forma** del glifo (leggibile anche con una
deuteranopia, dove ok↔amber si avvicinano di 4×); il colore è ridondante.
Niente larghezze per il numero di esecuzioni, niente alone per la
recenza: numero e data stanno nel testo e nella semantica (UX-07).

**Pittura** (`GraphScene._paintNodes`): aloni di tutti → **anelli** (un
`drawRawPoints` per classe di taglia con nodi segnati, `strokeWidth` =
2·(r+gap+w), bianco) → **intervalli** (stesso, 2·(r+gap),
`HudTheme.background`) → nuclei → dischi interni. Al più 2·5 = 10 chiamate
in più, buffer riusati, nessuna allocazione per fotogramma. I badge in
`_paintIcons`, con i glifi in cache per tono × taglia. Un nodo attenuato
(ricerca, hover) non ha né anello né badge, come non ha il glifo.

**Selezione e hover** si spostano fuori dall'anello: `ext` = gap + w per un
nodo segnato, 0 altrimenti; selezione a r+ext+4, hover a r+ext+3; le
etichette sotto il nodo scendono di `ext`.

**Cartelle**: una bolla è segnata se lo è almeno un file visibile che
contiene; tono = quello dell'ultima esecuzione fra i suoi file.

### 3.8 Query: `run:*` e `verdict:` nel codice

- `QueryFields.code` guadagna **per sempre** `run` (esatto: solo `*`) e
  `verdict` (esatto, con gli stessi valori e alias della memoria). Senza
  overlay nessun file li soddisfa; lo stato vuoto lo spiega («Nessuna
  esecuzione ha scritto in questo progetto»). Un filtro salvato con `run:*`
  fa il giro di `GraphFilters.fromJson` intatto (test).
- `run:*` = scritto da almeno un'esecuzione; `verdict:<v>` = il verdetto
  dell'ultima che l'ha scritto. Una cartella corrisponde per i suoi file.
  Le parole sono quelle della memoria: `verdict:fallita` vuol dire la stessa
  cosa nei due grafi (comprende le cause esterne: il glifo ⏻ le distingue
  sulla mappa).
- Preset di gruppi «Per esecuzione» (codice): `verdict:fallita` danger
  «ultima fallita» · `verdict:bloccata OR verdict:conriserva` amber «da
  controllare» · `verdict:passata` ok «passata» · `run:* -verdict:*` indigo
  «senza verdetto»; il resto neutro. Con questo preset i riempimenti hanno i
  colori dei toni; l'anello resta bianco e i badge restano glifi.
- Suggerimenti del campo (F3 §6.1): `run:*`, `verdict:fallita`.

### 3.9 Provider

`lib/features/dashboard/controllers/run_overlay_providers.dart`:

| Provider | Tipo | Dipende da | Note |
|---|---|---|---|
| `runTouchesProvider` | `Provider<RunTouches>` | `knowledgeGraphProvider` | a ogni esecuzione registrata |
| `projectRunOverlayProvider(path)` | `Provider.autoDispose.family<ProjectRunOverlay?, String>` | `projectSourceGraphProvider(path).valueOrNull`, `runTouchesProvider`, `knowledgeGraphProvider` (runsInProject) | null finché la scansione non c'è |
| `blastIndexProvider(path)` | `Provider.autoDispose.family<BlastIndex?, String>` | `projectSourceGraphProvider(path).valueOrNull` | `Expando` per istanza |
| `fileBirthsProvider(path)` | `FutureProvider.autoDispose.family<FileBirths?, String>` | `ProjectGitService` | letto **solo** al primo ▶ (§6.1) |
| `runClockProvider` | `StreamProvider<DateTime>` | — | un battito ogni 10 minuti (i «8 h fa» invecchiano a schermata aperta); sostituibile nei test |
| `projectLocatorProvider` | `Provider<ProjectLocator>` | `workspaceProjectsProvider` | assoluto → progetto della dashboard più lungo + relativo |

---

## 4. Metriche a insieme chiuso (PR 4.1)

### 4.1 Il registro dichiara i valori

`MetricsRegistry.counter/gauge/histogram(name, help, labels: {nome:
valori})` (prodotto cartesiano) o `series: [{…}, …]` (tuple esplicite).
Alla dichiarazione **ogni serie parte a 0**: lo scrape dopo l'avvio ha già
le serie, e il primo evento è un incremento che `increase()` vede.

- Un valore fuori dall'insieme → `other` (in debug un `assert`); `other` non
  è inizializzato quando è un'anomalia (persona sconosciuta), lo è quando è
  un valore atteso (progetto oltre il tetto).
- Chiavi diverse da `labelNames` → `assert` in debug; in release le chiavi
  in più si scartano e quelle mancanti valgono `other`.
- Le serie esistenti passano al meccanismo: `runs_total` (esito 5 × source 3
  × plan_mode 2 = 30), i due istogrammi per `source` (3), `run_tokens_total`
  (2). Nessun nome cambia.

### 4.2 Serie nuove

| Metrica | Tipo | Label (valori) | Serie a 0 dall'avvio | Da dove |
|---|---|---|---|---|
| `brainiacplus_tool_executions_total` | counter | `tool` (17), `result` (`ok`, `error`, `refused`) | 51 | `AgentToolExecutor.execute` |
| `brainiacplus_tool_duration_seconds` | histogram, bucket `0,05 · 0,25 · 1 · 5 · 30 · 120 · 300` | `tool` | 17 serie, 170 righe | idem |
| `brainiacplus_run_stop_total` | counter | `stop_code` (14 + `none`), `verdict` (4 + `none`) | 75 | `observeRun` |
| `brainiacplus_agent_runs_total` | counter | `agent` (12 + `none`; `other` all'occorrenza), `outcome` (5) | 65 | `observeRun` |
| `brainiacplus_run_energy_joules_total` | counter | `source` (3) | 3 | `observeRun`, solo foglie con energia |
| `brainiacplus_knowledge_edges_total` | counter | `source_type`, `target_type` (`NodeType`), `relation` (`EdgeRelation`) | tuple dichiarate: task→file `wrote`, task→command `ran`, task→task `partOf` (commit 7); task→file `proposed` (commit 13, che crea la relazione) | `onGraphChanged` |
| `brainiacplus_knowledge_nodes` | gauge | `type` (8) | 8, impostato **dal grafo caricato** all'avvio | `onGraphChanged` e avvio |
| `brainiacplus_knowledge_runs_pruned_total` | counter | — | 1 | `onGraphChanged` |
| `brainiacplus_project_runs_total` | counter, **opt-in** | `project` (≤ 20 + `other` + `none`), `outcome` (5) | ≤ 110 | `observeRun` |
| `brainiacplus_project_tokens_total` | counter, **opt-in** | `project`, `direction` | ≤ 44 | `observeRun`, solo foglie |
| `brainiacplus_project_energy_joules_total` | counter, **opt-in** | `project` | ≤ 22 | `observeRun`, solo foglie |

Totale: ~380 righe nuove senza opt-in, ~560 con; corpo dello scrape ≤ 96
KB. Unità di base Prometheus (joule; i pannelli in Wh dividono per 3600).
Help delle metriche:

- `tool_executions_total`: «chiamate arrivate all'esecutore; i rifiuti del
  gate QA e i "Not run again" del runner non ci passano; un comando rifiutato
  da CommandGuard dentro `run` conta `error`»;
- `run_energy_joules_total`: «energia dell'intera GPU nella finestra
  dell'esecuzione; finestre concorrenti si sovrappongono: la somma è un
  massimo»;
- `ToolType.mcp` resta `mcp`: mai il nome del server o dello strumento.

### 4.3 Regole di privacy delle label

`lib/features/ai_assistant/observability/metrics_labels.dart`, funzioni pure
e i loro insiemi (che il registro dichiara):

| Funzione | Restituisce | Fuori dall'insieme |
|---|---|---|
| `outcomeLabel(String)` | i 5 esiti | `other` |
| `sourceLabel(String)` | `inline` · `background` · `team` | `other` |
| `toolLabel(ToolType)` | `ToolType.name` | — |
| `toolResultLabel({ok, refused})` | `ok` · `error` · `refused` | — |
| `stopLabels(RunOutcome?)` | `(stopCode.name, verdict.name)` | null → `none`/`none` |
| `agentLabel(String?)` | id di `knownAgentIds` | null → `none`, altro → `other` |
| `projectLabels(Iterable<String> dashboardProjects)` | mappa path → basename sanitizzato, al più **20** (i primi per nome sanitizzato) | gli altri → `other`; due con lo stesso nome → `other` tutti e due |
| `projectLabelOf(String? path, Map labels)` | il nome | null → `none`; fuori → `other` |

- **Sanitizzazione**: minuscole, `[^a-z0-9_-]` → `_`, `_` ripetuti fusi, al
  più 40 caratteri.
- `knownAgentIds` è una `const`; un test la confronta con il registro.
- **Mai** in una label: prompt, summary, rationale, path, comandi, URL, nome
  del modello, nome del server MCP, nome utente, path del progetto. Un test
  registra esecuzioni e strumenti con stringhe avvelenate e le cerca in
  `render()`: zero.

### 4.4 Dove si osserva

- **Strumenti**: `AgentToolExecutor({ToolObserver? toolObserver})`;
  `execute` misura perimetro + `_dispatch` con uno `Stopwatch` e chiama
  l'osservatore **una volta**, in una `try`. `buildAgenticRunner({ToolObserver?
  toolObserver})` lo inoltra; lo passano i **due** chiamanti
  (`agentRunnerProvider`, la coda). La modalità Piano conta.
- **Esecuzioni**: `BrainiacMetrics.onRun(meta, {String? projectLabel})`.
  Per un contenitore conta `runs_total`, `run_stop_total`,
  `agent_runs_total`; **non** token, energia, serie di progetto (D15). Lo
  stesso fa `recordRunUsage`: niente riga di ledger per un contenitore.
- **Crescita**: `BrainiacMetrics.onGraphChanged(recorded, pruned, graph)`;
  `metricsWiringProvider` imposta `knowledge_nodes` dal grafo caricato
  (`fireImmediately`).
- **Progetti**: con l'opt-in acceso, `syncProjectSeries(labels)` dichiara le
  serie dei progetti all'accensione e a ogni cambio della lista della
  dashboard.

### 4.5 OTLP

`OtlpRunExporter.buildPayload` aggiunge `brainiac.verdict`,
`brainiac.stop_code`, `brainiac.agent` (i valori delle label),
`brainiac.gpu_window_energy_wh` (`doubleValue`) e `brainiac.project` **solo
con l'opt-in**, con il valore della label. `gen_ai.prompt` resta com'è (è una
traccia, non una metrica).

### 4.6 L'opt-in dei progetti

- Store: `metricsProjectLabelsProvider` (SharedPreferences
  `metrics_labels_v1` = `{"projects": false}`), in
  `observability/metrics_label_settings.dart`. **Non** in `ExtendedSettings`.
- Spegnerlo chiama `BrainiacMetrics.clearProjectSeries()`. Prometheus tiene
  quello già letto fino alla ritenzione (l'admin API è spenta): la UI lo dice.
- UI: `ProjectLabelsSwitch`, reso da `ObservabilitySection` sotto «Metriche
  Prometheus» e disabilitato a metriche spente: **l'unica modifica** a
  `lib/features/settings/widgets/ai/observability_section.dart`, una riga e
  un import.

```
Metriche Prometheus                                                   [◉]
    Nomi dei progetti nelle metriche                                  [○]
    Aggiunge il nome della cartella (al più 20 progetti della dashboard)
    a esecuzioni, token ed energia. Resta su questo computer; spegnendolo
    l'app smette subito di esportarlo, ma Prometheus tiene quello già letto
    per 15 giorni.
```

### 4.7 Grafana e documentazione

- `docs/observability/grafana-brainiacplus-agents.json`: riga «Dettaglio»
  con «Strumenti eseguiti (per ora, per esito)», «Durata strumenti p95»,
  «Perché si fermano (stop code × verdetto, 24 h)», «Energia GPU nelle
  finestre (Wh/h, un massimo)». Ogni espressione aggrega con `sum by (…)`.
- La copia in `~/ai/monitoring/grafana/dashboards/` è fuori dal repo: la fa
  l'utente (§11).
- `2026-08-24-prometheus-export-design.md`: sezione «Regola del set chiuso
  (2026-10-12)» con §4.1 e §4.3, e perché le serie partono a 0;
  `docs/observability/README.md`: le serie nuove e l'opt-in.

---

## 5. Dove si vede

### 5.1 Grafo del codice a tutto schermo

```
┌────────────────────────────────────────────────────────────────────────────────────┐
│ ‹  GRAFO DEL CODICE · rete7  [🌱 Crescita]  ◯ 6 FILE SCRITTI DA AGENTI  2 CARTELLE · 6 FILE [⚙] │
│ ● FILE 6 ● TEST 2 │ ◯ scritto da un agente 5 · ✓ passata 1 · ✕/⏻ fallita 4                     │
│ [⌕ Evidenzia nel grafo…                ][⏷]                 [Cartelle | File | Vicinato]      │
├────────────────────────────────────────────────────────────────────────────────────┤
│                        ◎⏻ water_grid.dart     ← anello bianco, badge ⏻ grigio            │
│          ◎⏻ levels.dart                                                               │
│                                 ● main.dart   ← nessun segno                          │
│ ┌ ▣ FILE [⏻ fallita · ieri] levels.dart · lib/game · importa 1, importato da 4  [Apri nell'editor] [In una finestra] [Vicinato] [Impatto] ✕ ┐ │
│ └──────────────────────────────────────────────────────────────────────────────────────┘ │
└────────────────────────────────────────────────────────────────────────────────────┘
```

- **Intestazione**: «◯ N FILE SCRITTI DA AGENTI» quando l'overlay ha almeno
  un tocco (sparisce sotto i 700 px, come i conteggi della F3). Tooltip:
  «3 delle 7 esecuzioni su rete7 hanno scritto 6 file; l'ultima 8 h fa ·
  1 è un test, nascosto dai filtri · le scritture fatte con comandi (`cat >`,
  `sed -i`…) non si vedono · Energia GPU nelle loro finestre: al più 152 Wh ·
  Memoria: ~/.brainiac/knowledge_graph.json» e, se ci sono, «K scritture su
  file che non ci sono più: a.dart, b.dart…» (al più 5). **Tap**: «Evidenzia»
  = `run:*` (transitorio, D14) e, se un file scritto è un test nascosto,
  accende «Test» (una modifica ai filtri, visibile e reversibile nel chip
  dei filtri).
- **Legenda**: la riga «◯ scritto da un agente» con il conteggio dei file
  segnati visibili, poi i badge presenti, ognuno col suo glifo («✓ passata»,
  «! con riserva o bloccata», «✕/⏻ fallita (⏻: motore AI o app chiusa, il
  file può essere a metà)», «◯ senza verdetto»). Sono glifi a contorno, non
  pallini pieni: non si confondono con i gruppi. **Tap**: «Evidenzia» con la
  query del tono (`run:*`, `verdict:passata`, `verdict:conriserva OR
  verdict:bloccata`, `verdict:fallita`, `run:* -verdict:*`).
- **Display**: interruttore «Esecuzioni sui file» (`GraphDisplay.runs`,
  default acceso, JSON `display.runs`; la `v` resta 1). Senza tocchi nel
  progetto è **spento e disabilitato** con il sottotitolo «Nessuna esecuzione
  ha ancora scritto in questo progetto».
- **Barra d'info** (file e cartella): una **pillola** subito dopo il tipo,
  prima del nome: glifo del tono + «‹parola› · ‹quando›» («⏻ fallita ·
  ieri», «✓ passata · 8 h fa»), testo bianco 11 px, bordo nel colore del
  tono. Non va mai in ellissi a 800 px: cede il nome. Tooltip: «2 esecuzioni
  hanno scritto questo file; l'ultima: fallita · errore di comunicazione,
  11/10/2026 18:50 · il motore AI non ha risposto: il file può essere a
  metà». **Tap** sulla pillola: `RunsSheet` (sostituisce l'azione «Run»
  della prima versione). Per una cartella: «◯ 8 file · ultima ✕ 2 h fa».
- **Dettagli** (Dart): l'impatto si fonde con «importato da» in **un**
  elemento: «importa 1, importato da 4» → «importa 1, importato da 1, ne
  dipendono almeno 6» solo quando 6 > 1; con `high`, «… almeno 45 (impatto
  alto)». Non Dart: «dipendenze: solo nel Dart».
- **Azione nuova «Impatto»** (`id: 'impact'`, file Dart con archi e
  cartelle; nascosta altrove, come «importa»): un **Vicinato transitorio**
  (profondità 2, Entranti acceso, Uscenti spento) che **non si salva**. La
  striscia del Vicinato dice «Impatto: chi dipende da qui»; ✕ o Esc tornano
  al Vicinato salvato dell'utente; si salva solo se l'utente cambia la
  striscia (come `_localDepth`, F3). Nessuna scrittura di `graph.json`.

```
┌ ESECUZIONI CHE HANNO SCRITTO levels.dart ────────────────────────────────── ✕ ┐
│ ⏻ fallita · errore di comunicazione  «sistema la griglia dell'acq…»  11/10 18:50 · 5 file │
│ ⏻ fallita · modello non raggiungibile «aggiungi i livelli…»          11/10 17:45 · 3 file │
└──────────────────────────────────────────────────────────────────────────────┘
```

- **`RunsSheet`** (`lib/features/dashboard/widgets/runs_sheet.dart`): le
  esecuzioni di un file, di una cartella o di tutto il progetto, l'ultima
  finita prima. Un tap apre `showRunDetailSheet(…, onFocusFile:)`: aperto da
  questo `CodeGraphScreen`, «Grafo» seleziona e centra il file **qui**;
  spinge un'altra schermata solo per un file di un altro progetto (UX-15).
- **Semantica** del nodo: «, scritto da 2 esecuzioni, l'ultima fallita,
  errore di comunicazione, l'11/10/2026» e, se c'è, «, ne dipendono almeno
  6 file».

### 5.2 Mappa del codice (card e pannello flottante)

- Gli stessi segni sui file della mappa: `GraphConstellation({Map<String,
  int>? marks})` (chiave = id del nodo della mappa) → `MemoryGraphModel.of(…,
  marks:)` → `GraphViewModel.marks`. Il ripiego `ProjectGraphBuilder` li
  prende allo stesso modo.
- **Senza file aperto**, se l'overlay ha tocchi nelle ultime 24 h,
  `CodeMapBuilder.build(…, prefer: {…})` mette i file dell'ultima esecuzione
  **prima** nel rango della panoramica; quelli che non entrano contano nel
  «+N».
- `CodeMapOverlay` guadagna una riga quando ci sono segni: «◯ scritto da un
  agente», con il tooltip dei glifi e un tap che apre `RunsSheet` del
  progetto.

### 5.3 Editor del codice (pannello «CODICE»)

```
lib/game/levels.dart   [⏻ fallita · ieri] [usato da 4]   212 righe · 6.120 car ●
lib/core/api.dart      [✓ passata · 8 h fa] [usato da 12 · impatto alto]   ●
```

- `RunHistoryChip` (`widgets/run_history_chip.dart`): glifo e bordo del tono,
  testo bianco ≥ 11 px «‹parola› · ‹quando›»; tap → `RunsSheet`. Assente
  senza esecuzioni.
- `ImpactChip` (`widgets/impact_chip.dart`): **neutro**, «usato da N» (N =
  importatori diretti). «· impatto alto» (in ambra, mai in rosso) **solo** se
  `high` e il file è sporco o è fra i file scritti o proposti dall'ultima
  esecuzione su questo progetto. Tooltip: «12 file lo importano · almeno 45
  ne dipendono (diretti o tramite un altro) · 6 test · in un ciclo d'import di
  50 file». Tap → `CodeGraphScreen` sul file con «Impatto». Assente per file
  fuori dal `SourceGraph` o non Dart.
- Si aggiornano da soli: `SourceChanges` fa rileggere il grafo dopo 500 ms.

### 5.4 Dettaglio dell'esecuzione

```
⏻ FALLITA · ERRORE DI COMUNICAZIONE                      ← runToneOf, non più l'esito
FILE SCRITTI
 game_screen.dart   lib/game · rete7   ne dipendono almeno 3   [Grafo]
 widget_test.dart   test · rete7       test                    [Grafo]
 pubspec.yaml       rete7 · non è nel grafo del codice
 levels_old.dart    rete7 · non c'è più
 lib/a.dart ≈       rete7 · cartella dedotta dal progetto (registrata prima)
 main.dart          registrata senza progetto: posizione sconosciuta
FILE PROPOSTI (PIANO)
 api_client.dart    lib/core · bp       ne dipendono almeno 45 (impatto alto)
ENERGIA GPU NELLA FINESTRA   88,9 Wh (comprende altro lavoro della GPU)
AGENTE              Code Review
SOTTOCOMPITI        2 (i file sono loro)        ← solo un contenitore
```

- `_artifactSection('FILE SCRITTI')` diventa `RunFilesSection`
  (`widgets/run_files_section.dart`): per ogni tocco il progetto della
  dashboard che lo contiene (il più lungo), lo `TouchStatus` («…» per
  `pending`), la cartella, i dipendenti se `joined`. Per un contenitore,
  i file dei figli.
- «Grafo»: con `onFocusFile` (dal grafo del codice) seleziona il file sul
  posto; altrimenti spinge `CodeGraphScreen(projectPath, projectName,
  focusPath)`, e un path di ritorno («Apri nell'editor») si apre in una
  finestra documento.
- Le scansioni servono solo per i file dell'esecuzione: si leggono i
  `projectSourceGraphProvider` dei progetti coinvolti (≤ 50 ms l'uno).

### 5.5 Sotto il risultato di un'esecuzione (chat)

```
✅ Fatto: modificato lib/game/levels.dart, lib/game/water_grid.dart
  ⌖ levels.dart · ne dipendono almeno 4   ⌖ water_grid.dart · ne dipendono almeno 3
  [Annulla le modifiche]
```

- `RunImpactStrip` (`ai_assistant/widgets/chat/run_impact_strip.dart`,
  `ConsumerWidget`) sotto il testo, sopra «Continua»/«Annulla le
  modifiche», in **Agent mode** (file scritti) e nel **Piano pronto** (file
  proposti). Disegnata dai **metadati** del messaggio, **mai** nel testo:
  `AgentTaskRecord` guadagna `proposed` e `root` (JSON facoltativo: i record
  di prima non hanno la striscia). D5, UX-18.
- Ogni chip: il file e «ne dipendono almeno N» (o «impatto alto: almeno
  N»); solo i file con N ≥ 1, i più dipendenti prima, al più 5 e «+N»; tap →
  `CodeGraphScreen` sul file con «Impatto». Nessun file con dipendenti o
  scansione non ancora pronta → nessuna striscia (la guarda, quindi arriva
  appena la scansione c'è; nessun `await`, nessun timeout nel resoconto).
- Il testo del resoconto non cambia di un carattere; un test vincola che
  `_buildChatHistory` non contenga mai «dipendono».

### 5.6 Grafo della conoscenza

- Nodo file con id assoluto (dopo la migrazione, quasi tutti): azione
  **«Apri nel grafo del codice»** (`id: 'code'`) quando un progetto della
  dashboard lo contiene.
- «Per verdetto» primo, con le parole di §3.4.
- La relazione `proposed` nella query: `relation:proposed`, alias
  `proposto` (in `lib/core/graph/graph_query.dart`, dove vivono gli alias).
- Il time-lapse (§6).

### 5.7 Storico esecuzioni (solo PR 4.6, opzionale)

```
│ STORICO ESECUZIONI   200 ESECUZIONI IN MEMORIA            [Apri dashboard agenti] │
│ Storico (Prometheus ●, 15 giorni): almeno 214 esecuzioni · 12 fallite   [↻]     │
```

Solo con la memoria al tetto (§7). «Almeno»: Prometheus non ha le
esecuzioni di un'istanza senza la porta né quelle non lette prima della
chiusura.

### 5.8 Copy

| Dove | Testo |
|---|---|
| Azioni | «Impatto», «Apri nel grafo del codice», «Grafo» |
| Intestazione | «◯ N FILE SCRITTI DA AGENTI» |
| Legenda | «scritto da un agente», «passata», «con riserva o bloccata», «fallita (⏻: motore AI o app chiusa, il file può essere a metà)», «senza verdetto» |
| Display | «Esecuzioni sui file» · «Nessuna esecuzione ha ancora scritto in questo progetto» |
| Pillola | «‹parola› · ‹quando›» («fallita · ieri») |
| Impatto | «importa 1, importato da 1, ne dipendono almeno 6» · «… almeno 45 (impatto alto)» · «usato da 12» · «dipendenze: solo nel Dart» · striscia Vicinato «Impatto: chi dipende da qui» |
| Stati di un tocco | «non c'è più» · «…» · «non è nel grafo del codice» · «fuori dai progetti della dashboard» · «registrata senza progetto: posizione sconosciuta» · «cartella dedotta dal progetto (registrata prima)» |
| Energia | «Energia GPU nella finestra» · «al più X Wh» |
| Preset | «Per esecuzione» |
| Time-lapse | «Crescita» (🌱 `sprout`, mai ▶ nell'intestazione) · «CRESCITA · git + 3 esecuzioni» · «Crescita da git · nessuna esecuzione ha scritto qui» · «Crescita delle esecuzioni · niente storia git» · «Leggo la storia di git…» · «Servono almeno 3 esecuzioni con una data o 10 momenti di git (ce ne sono N)» |

- Mai «run», «RUN», «passi» (sono dell'agente) nelle superfici nuove: un test
  di copy li cerca nei testi della barra d'info, dell'intestazione, della
  legenda e dei chip.
- Date «12/10/2026 08:45» in ora locale; relativi con `formatRelativeTime`
  dal `runClockProvider`.

### 5.9 Stati

| Stato | Cosa si vede | Commit |
|---|---|---|
| Nessun tocco nel progetto | Nessuna intestazione né riga in legenda; «Esecuzioni sui file» disabilitato con il motivo; nessuna pillola né chip | 24, 20 |
| File scritti che non ci sono più | Tooltip dell'intestazione; nel dettaglio «non c'è più» | 24, 21 |
| Scansione più vecchia dell'esecuzione | «…» nel dettaglio, mai «non c'è più» | 18, 21 |
| Scansione in corso | Segni e dipendenti assenti finché il `SourceGraph` non c'è (nessuno «0») | 19, 24 |
| Progetto non Dart | Segni sì, «Impatto» nascosto, «dipendenze: solo nel Dart» | 19 |
| Memoria di un'altra cwd | Il file in uso è nominato (tooltip dell'intestazione, Agent Runs vuoto: «Memoria: ~/.brainiac») | 24, 16 |
| Memoria del time-lapse sotto soglia | 🌱 disabilitato con il motivo nel tooltip | 29 |
| Codice senza esecuzioni né git | 🌱 disabilitato con il motivo | 31 |
| Prometheus giù (4.6) | «Storico (Prometheus ○ non risponde): mostro le ultime 200 esecuzioni della memoria» | 33 |

---

## 6. Time-lapse

### 6.1 Dati

```
memoria:  KnowledgeGraph ──► memoryTimeline ──┐
                                              ├─► GraphTimeline (≤ 200 passi) ──► GraphTimelinePlayback ──► fotogramma
codice:   git log ──► FileBirths ─┐           │
          SourceGraph ────────────┼─► codeTimeline
          RunTouches ─────────────┘
                         crescita (≤ 500 unità): CodeGraphView.build(excludedFiles: filtri ∪ non nati,
                                                 folderDepth e conteggi della vista finale) + overlay(until: t)
                         rivelazione (> 500 o movimento ridotto): vista intera + hidden (nuova maschera) + overlay(until: t)
```

**Modello** (`lib/core/graph/graph_timeline.dart`, Dart puro):

```dart
enum TimelineEventKind { born, touched }

@immutable
class TimelineEvent {
  final DateTime at;             // UTC
  final String key;              // chiave del nodo nella vista
  final TimelineEventKind kind;
}

@immutable
class GraphTimeline {
  factory GraphTimeline(List<TimelineEvent> events, {int maxSteps = 200});
  final List<DateTime> stepTimes;
  int get datedNodes;            // chiavi con almeno un evento datato
  int get moments;               // tempi distinti
  int get bornMoments;
  int get touchMoments;
  DateTime? bornAt(String key);
  Uint8List unbornMask(List<String> keys, int step);   // sempre una lista nuova
}

bool memoryPlayable(GraphTimeline t) => t.datedNodes >= 10 && t.moments >= 3;
bool codePlayable(GraphTimeline t) => t.touchMoments >= 3 || t.bornMoments >= 10;
```

- Sui dati veri: memoria `~/.brainiac` → 18 nodi datati (7 compiti, 6 file,
  5 comandi), 7 momenti: **parte**. Codice: rete7 → 0 nascite (nessun
  commit), 3 momenti di esecuzione: **parte**, i file ci sono dall'inizio e
  si accendono; lumenbistro → 854 nascite, 0 tocchi: parte come «Crescita da
  git»; meteolab_app → nessuna storia, 0 tocchi in `~/.brainiac`:
  disabilitato.
- I **passi** sono i tempi distinti; oltre 200, 200 quantili per numero di
  eventi (D10).
- **Memoria** (`memoryTimeline`): un compito nasce al suo `startedAt`; un
  file, un comando con la prima esecuzione datata che li tocca; senza data →
  dall'inizio.
- **Codice** (`codeTimeline(SourceGraph, FileBirths?, Iterable<RunTouch>)`):
  `born` per ogni file con una nascita git; `touched` per ogni tocco datato
  (accende il segno). Una cartella nasce col primo dei suoi file visibili;
  una libreria col primo importatore. Senza storia git i file ci sono
  dall'inizio; con una storia, i file non ancora in git nascono all'ultimo
  passo.

**Nascite git** (`lib/features/dashboard/services/file_births.dart`):

```dart
class FileBirths {
  final String headSha;
  final Map<String, DateTime> bornAt;   // relativo → nascita dell'incarnazione attuale
  final int skippedQuoted;
}

String fileBirthsCommand(String quotedPath) =>
    'timeout 10 git -c core.quotepath=off -C $quotedPath log --no-renames '
    '--diff-filter=A --name-only --format=@%ct --relative -- . 2>/dev/null; '
    'echo "@@EXIT \$?"';

FileBirths? parseFileBirths(String output, {required String headSha});
```

- `@<epoch>` imposta il tempo; ogni altra riga è un path; vince la prima
  occorrenza (l'incarnazione attuale); una riga che comincia con `"` si salta
  e si conta. Sentinella mancante, codice ≠ 0 (128, 124, 127) o oltre 20.000
  path → `null`; uscita 0 senza righe → mappa vuota.
- **Cache**: `fileBirthsProvider` chiede prima `headSha()`; stesso sha →
  riuso. Il comando gira **solo** al primo 🌱 della sessione.

### 6.2 Riproduzione

`GraphTimelinePlayback` (`lib/core/widgets/graph/graph_timeline_strip.dart`,
`ChangeNotifier` della schermata):

- `step`, `playing`, `revision` (cresce a ogni fotogramma nuovo).
- Durata = `clamp(passi × 100 ms, 4 s, 20 s)`; un tick ogni `max(100 ms,
  durata / passi)`: **≤ 10 Hz**.
- **Crescita** (≤ 500 unità e movimento non ridotto): la vista si
  ricostruisce al passo con `excludedFiles` = filtri ∪ non nati, ma con il
  **livello e la profondità del taglio delle cartelle della vista finale**
  (`CodeGraphView.build(folderDepth:)`, nuovo) e `countsExcludedFiles` = i
  soli filtri: le chiavi **compaiono soltanto**, non cambiano, e taglie e
  ranghi non saltano. `KeyedGraphCanvas(forceWarm: true)` riparte sempre
  tiepido (`initialAlpha` 0,3, tenuta di 60 tick) anche quando un primo
  commit grosso porta più della metà delle chiavi.
- **Rivelazione statica** (oltre 500, o movimento ridotto): vista intera,
  layout fermo, `hidden` = `unbornMask`.
- I segni al passo `s`: `ProjectRunOverlay.build(…, until: stepTimes[s])`;
  stessa topologia → si ridipinge e basta.
- All'ultimo passo la vista torna la normale (stesse chiavi).
- **Movimento ridotto**: 🌱 apre la striscia in pausa al passo 0; ▶ nella
  striscia avanza un passo al secondo, in rivelazione.
- Un cambio di topologia dell'utente ferma il time-lapse e torna alla vista
  intera.

### 6.3 Interfaccia

```
│ ┌ CRESCITA · git + 3 esecuzioni · [⏸] ━━━━━━━●━━━━━━━━━━━  11/10/2026 17:24 · 2 di 3   ✕ ┐ │
```

- **🌱 «Crescita»** nell'intestazione di `CodeGraphScreen` e
  `KnowledgeGraphScreen` (`AppIcons.sprout`, nuovo, con l'etichetta visibile
  «Crescita»; tooltip «Riproduci la crescita»): mai ▶, che nella pagina del
  progetto è «Avvia». Disabilitato sotto le soglie di §6.1, con il conteggio
  nel tooltip. Mai nel pannello.
- **Striscia** in basso, sopra la barra d'info, `viewInset` come la
  striscia del Vicinato: ⏸/▶ (`AppIcons.pause` nuova), uno `Slider` sui
  passi, la data e «N di M», ✕; il titolo dice la fonte («git + 3
  esecuzioni», «solo git: nessuna esecuzione ha scritto qui», «3 esecuzioni:
  niente storia git»).
- «Leggo la storia di git…» prima della prima nascita, poi l'eventuale
  avviso.
- **Tastiera**: Spazio = ⏸/▶ con la striscia a fuoco; frecce = un passo;
  **Esc** ferma il time-lapse per primo.
- **Screen reader**: lo slider si chiama «Momento»; la data è una
  `liveRegion` solo in pausa o dopo uno spostamento a mano.

### 6.4 Maschere (F3-08)

- `unbornMask` alloca **sempre** una lista nuova (≤ 2.000 byte, ≤ 10 al
  secondo); `GraphCanvas.didUpdateWidget` confronta `hidden` con
  `listEquals`.
- `GraphTimelinePlayback.revision`: ogni fotogramma con un contenuto diverso
  ha una revisione nuova, una lista nuova e un ridisegno; uno uguale non
  alloca (test).

---

## 7. Prometheus come storico (PR 4.6, opzionale)

### 7.1 Cosa può e cosa non può

- **Può**: contare le esecuzioni degli ultimi 15 giorni per esito, verdetto,
  persona e, con l'opt-in, progetto — anche quelle potate dalla memoria.
- **Non può**: dire niente di un file (nessun path nelle label); contare le
  esecuzioni di un'**istanza che non ha la porta** :9464 (un `flutter run`
  aperto insieme all'app installata non riesce a fare il bind: il log dice
  solo «metrics exporter disabled»), né quelle finite fra l'ultimo scrape e la
  chiusura. Ogni numero è un **minimo** («almeno»).
- **Prerequisito**: le serie a 0 dall'avvio (commit 2). Senza, `increase()`
  perde il primo evento di ogni serie (§1.5) e lo storico leggerebbe quasi
  sempre 0.
- **Quando si costruisce**: dopo la PR 4.1 e quando una memoria arriva al
  tetto. Oggi 7 e 31 su 200.

### 7.2 Client

`lib/features/ai_assistant/observability/prometheus_client.dart`:

```dart
enum PromFailure { unreachable, timeout, httpStatus, notJson, tooLarge, badShape, promError }
sealed class PromResult<T> {}
final class PromOk<T> extends PromResult<T> { final T value; final DateTime at; }
final class PromDown<T> extends PromResult<T> { final PromFailure failure; final String? detail; }
@immutable class PromSample { final Map<String, String> labels; final double value; }

class PrometheusClient {
  /// [base] deve essere loopback (127.0.0.1, ::1, localhost): altrimenti
  /// ArgumentError nel costruttore.
  PrometheusClient({Uri? base, Duration timeout = const Duration(seconds: 2),
      int maxBytes = 256 * 1024, HttpClient Function()? httpClient});
  Future<PromResult<List<PromSample>>> instant(String promql);   // mai un throw
}
List<PromSample> parseInstantQuery(Object? json);
double? parsePromValue(Object? raw);
```

**Parsing difensivo**: HTTP ≠ 200 → `httpStatus`; non JSON → `notJson`; oltre
256 KB → `tooLarge`; `status` ≠ `success` → `promError`; `matrix`/`string` →
`badShape`; un campione con label non stringa si scarta; `NaN`/`±Inf` scartati;
negativi → 0; label ripetute sommate; `findProxy = DIRECT`, nessun redirect,
connessione 1 s, totale 2 s.

**Query** (costanti): `sum by (outcome) (increase(brainiacplus_runs_total[15d]))`,
`sum by (verdict) (increase(brainiacplus_run_stop_total[15d]))`, con l'opt-in
la stessa per `project="<label>"` (insieme chiuso, escapato comunque).
**Mapper** puro `runHistoryFrom(…)`, valori arrotondati all'intero.

### 7.3 Cadenza e ciclo di vita

`promHistoryProvider` (autoDispose): una lettura al montaggio, poi ogni 60 s
finché qualcuno guarda, «↻» a mano; dopo 3 errori ogni 5 minuti; mai due
richieste insieme; in pausa in background (`AppLifecycleListener`);
`dispose` cancella il timer e ignora la risposta in volo.

### 7.4 Stato in UI

| Stato | Riga |
|---|---|
| `loading` | «Storico (Prometheus…)» |
| `live` | «Storico (Prometheus ●, 15 giorni): almeno 214 esecuzioni · 12 fallite · 3 bloccate» |
| `down` senza `lastGood` | «Storico (Prometheus ○ non risponde): mostro le ultime 200 esecuzioni della memoria» + «Riprova» |
| `down` con `lastGood` | «Storico di 5 min fa (Prometheus ○): almeno 214 esecuzioni · …» |

Pallino grigio, mai rosso (lo stack è facoltativo). Dove: intestazione di
Storico esecuzioni con la memoria al tetto; con l'opt-in, tooltip
dell'intestazione del grafo del codice.

---

## 8. Casi limite

| Caso | Oggi nei dati | Cosa fa la F4 |
|---|---|---|
| Esecuzione legacy senza progetto né `root` | 8 archi su 20 | `noRoot`: «registrata senza progetto: posizione sconosciuta»; su nessuna mappa (D2) |
| Esecuzione con `project` ma senza `root` (tutte quelle di prima del commit 10) | 7 + 6 | Base = progetto, `legacyBase`: conta nei segni (altrimenti rete7 non avrebbe niente), «≈» e «cartella dedotta dal progetto» nel dettaglio |
| Esecuzione legacy senza `startedAt` | 18 | Nei segni senza data; nel time-lapse dall'inizio |
| Esecuzione nel sandbox | — dal commit 10 | `root` = sandbox: `rete7/lib/a.dart` si unisce a rete7 |
| Sandbox e rete7 scrivono lo stesso file | possibile (rete7 è sotto il sandbox) | Stesso id assoluto, un nodo; il join usa l'id (D1); test nella fixture |
| Progetto che non esiste al momento dell'esecuzione | possibile | `root` = sandbox dall'`AgentRunResult`, `project` resta |
| Due memorie (cwd diverse) | 7 + 31 | L'app vede la sua e la nomina; F8.8 decide (§11) |
| Stesso path relativo in due progetti | rischio | Id assoluti dal commit 14, migrazione dei vecchi |
| Esecuzione che fallisce dopo aver scritto | le 3 `failed` di sviluppo hanno 0 archi | Dal commit 12 tiene le scritture; il segno dice «fallita» |
| Team | nessuno nei dati | Il padre è un contenitore (D15); `runs` conta i sottocompiti |
| File cancellato o rinominato | — | `gone` solo contro una scansione più recente dell'esecuzione; altrimenti «…» |
| `pubspec.yaml` e altri file non scansionati | 1 | `unscanned`: «non è nel grafo del codice» |
| Progetto oltre 5.000 file | nessuno | Oltre il tetto è `unscanned` |
| Fuori da ogni progetto della dashboard | 0 | `outside`, path assoluto attenuato, niente «Grafo» |
| Worktree e checkout principale | il repo stesso | Nessun alias (D12) |
| Esecuzione di Piano | 1 legacy, 0 archi | Mai nei segni; «FILE PROPOSTI» e la striscia d'impatto |
| Comandi che scrivono file (`cat >`, `sed -i`) | 5 + 20 archi `ran`; `test/water_grid_test.dart` | Invisibili ai segni, e l'intestazione lo dice. Aperto (§10): ricavarli dal checkpoint, senza indovinare |
| Test scritti con i test nascosti | `widget_test.dart` | L'intestazione li conta e lo dice; il tap accende i test |
| Ora legale (25/10) | — | Tempi nuovi in UTC; «l'ultima» per fine |
| Esecuzione in background più lunga di una in chat partita dopo | possibile | Vince chi è finita dopo (D16) |
| Molte esecuzioni sullo stesso file | — | Conteggio esatto; `runIds` ≤ 50 |
| Prometheus con `instance` cambiata | 2 istanze | `sum by` ovunque |
| Seconda istanza dell'app | `flutter run` + release | Le sue esecuzioni non arrivano a Prometheus (§7.1) |
| Opt-in spento dopo essere stato acceso | — | Serie svuotate subito; Prometheus le tiene fino a 15 giorni, e la UI lo dice |
| Più di 20 progetti | 10 oggi | I primi 20 per nome, gli altri `other` |

---

## 9. Budget di prestazioni

| Passo | Budget | Riferimento |
|---|---|---|
| `migrateFileIds` | ≤ 5 ms su 200 esecuzioni × 20 file | una volta per avvio, poi `null` |
| `RunTouches.of` | ≤ 3 ms per 200 esecuzioni × 20 file | O(archi) |
| `ProjectRunOverlay.build` | ≤ 2 ms per 1.000 file e 4.000 tocchi | `indexOf` binario |
| `BlastIndex.of` | ≤ 5 ms per 1.000 file | 12 ms su 436 per **tutti** i BFS (§1.4) |
| `BlastIndex.of(file)` | ≤ 0,5 ms | ≤ 28 µs medi misurati |
| Segni in pittura | ≤ 0,3 ms per fotogramma con 455 unità tutte segnate; ≤ 10 chiamate in più + ≤ 200 badge | bench `RINGS=all` |
| Sweep del livello File con segni | ≥ 55 fps, `over_16ms` ≤ 3 (mediana di 3) | F3 §19: 59,5 fps, 0 |
| Passo del time-lapse, crescita | ≤ 5 ms di build; nessun fotogramma > 33 ms | `CodeGraphView.build` |
| Passo del time-lapse, rivelazione | ≤ 0,5 ms per la maschera | — |
| Nascite git | timeout 10 s; atteso ≤ 0,4 s | §1.7 |
| `render()` delle metriche con tutte le serie | ≤ 2 ms, corpo ≤ 96 KB | ~560 righe con l'opt-in |
| `onTool` per chiamata | ≤ 20 µs | due mappe |
| Query Prometheus | timeout 2 s | 0,4 ms misurati |

---

## 10. Fuori scope, di proposito

- **Join a livello di simbolo**: servono il range di righe di un
  `edit_file` (non registrato) e `source_location` di graphify (F8.1).
- **Seguire i rename** (`git log --follow`).
- **Le scritture dei comandi** (`cat >`, `sed -i`, generatori): aperto. La
  strada senza indovinare è il checkpoint dell'esecuzione (i file che
  `FileCheckpoint` ha visto cambiare), che oggi cattura solo
  `write_file`/`edit_file`. Una fase futura, non la F4.
- **Storia per file oltre le 200 esecuzioni** (Prometheus non può, §7.1).
- **Unire le due memorie** o spostarle (F8.8).
- **Il raggio come gate**, come domanda a Rizzo Flow, nel prompt o nei
  risultati degli strumenti (F7).
- Raggio per linguaggi diversi dal Dart.
- Grafana Node graph (F5), vault (F6), strumenti MCP sul grafo (F7), il
  pannello Piano del progetto.
- Time-lapse: velocità variabile, ciclo, video, eventi di modifica.
- Alias fra checkout (D12). Nuove dipendenze: nessuna.
- Il numero e la recenza delle esecuzioni **come forma sulla mappa** (il
  piano diceva «i file brillano per numero/recenza»): stanno nel testo,
  perché larghezze e aloni non si leggevano (UX-07).

---

## 11. Domande per l'utente (nessuna blocca l'inizio)

Ogni domanda ha un default sicuro con cui il piano funziona.

1. **Dove vive la memoria** (F8.8): oggi due file, `~/.brainiac` (7
   esecuzioni, l'app installata) e `~/BrainiacPlus/.brainiac` (31, da
   `flutter run`). *Default*: la F4 legge quello della cwd e lo **nomina**
   nell'interfaccia.
2. **Nomi dei progetti nelle metriche**: l'opt-in parte spento. *Default*:
   spento.
3. **Copiare il dashboard** aggiornato in `~/ai/monitoring/grafana/dashboards/`
   (fuori dal repo) dopo il commit 9. *Default*: non copiato; il JSON è nel
   repo.
4. **PR 4.6** (storico da Prometheus): costruirla ora, dormiente, o aspettare
   una memoria a 200 esecuzioni? *Default*: aspettare.
5. **BrainiacPlus come progetto della dashboard**: oggi non lo è (le radici
   sono `agent_workspace` e `sviluppo`, lo scanner elenca solo i figli), quindi
   le esecuzioni su questo repo sarebbero «fuori dai progetti». Servirebbe una
   regola dello scanner («una radice che è essa stessa un progetto conta»), in
   una micro-PR separata: `projectRoots` è della sessione Impostazioni.
   *Default*: nessun cambio; BrainiacPlus resta il progetto del bench.

---

## 12. Commit, in ordine

Ogni commit è una PR micro-change. I test si scrivono **prima** (rossi), poi
il codice. Gate prima di ogni commit: `dart format lib test tool && flutter
analyze && flutter test` (la suite intera in un file sotto
`/tmp/claude-1000/`, codice d'uscita e riassunto controllati, mai in una
pipe). Coverage ≥ 80% sui file nuovi. Messaggio in inglese, cosa e perché,
con `Co-Authored-By`. Niente push. I test di schermata girano a **800×600 e
1366×768**, con chiavi stabili (`codeGraph.runs`, `codeGraph.runPill`,
`runsSheet`, `editor.runs`, `editor.impact`, `runSheet.file.<i>`,
`chat.impact.<i>`, `timeline.play`, `timeline.strip`, `timeline.scrubber`).
Ogni commit visibile si verifica in PNG con il widget vero e i font veri
(DejaVu Sans Mono, Roboto, Lucide: lo schema di `/tmp/claude-1000/hold/png`),
su **una copia** di `~/.brainiac/knowledge_graph.json` (quella che l'app
installata legge), su rete7 **ai suoi default** («Per area», test nascosti)
e su lumenbistro.

**Dipendenze.**
- PR 4.1: 1 → 2; 3, 4, 5, 7 dopo 2; 6 dopo 3; 8 dopo 3 e 6; 9 dopo 4–8.
- PR 4.2: 10, 11, 12 dopo 3 (stessi file del registro); 13 dopo 3 e 7; 14 dopo 10; 15
  dopo 11–14; 16 indipendente; 17 indipendente; 18 dopo 15, 16, 17; 19 dopo
  18; 20 dopo 18; 21 dopo 15, 16, 17; 22 dopo 10, 17.
- PR 4.3: 23 indipendente; 24 dopo 18, 19, 23; 25 dopo 24; 26 dopo 24.
- PR 4.4 (memoria): 27 → 28 → 29, indipendente dalle altre: può partire per
  prima.
- PR 4.5 (codice): 30 indipendente; 31 dopo 24, 28, 30.
- PR 4.6: 32 indipendente; 33 dopo 2 e 32; 34 dopo 8 e 33.
- 35 per ultimo.

**Stima.** ~11,5 giorni-persona: PR 4.1 ~2,5 · 4.2 ~4 · 4.3 ~2 · 4.4 ~1,5 ·
4.5 ~1,5; PR 4.6 (opzionale) ~1.

### PR 4.1 — Metriche a insieme chiuso

**1 · `feat(observability): closed label sets as pure functions`**
- **File**: nuovo `lib/features/ai_assistant/observability/metrics_labels.dart`;
  nuovo `test/features/ai_assistant/observability/metrics_labels_test.dart`.
- **Test prima**: ogni funzione di §4.3 su 10.000 stringhe casuali (vuote,
  unicode, `"`, `\n`, path, URL) resta nel suo insieme; `projectLabels`: 21
  progetti → 20 nomi e un `other`, due con lo stesso nome sanitizzato →
  `other` tutti e due, `Meno Tredici!` → `meno_tredici_`, 41 caratteri → 40;
  `knownAgentIds` = gli id di `AgentRegistry`; `outcomeLabel('x')` → `other`.
- **Accettazione**: nessun valore fuori dagli insiemi dichiarati.

**2 · `feat(observability): the registry declares each label's values and starts every series at zero`**
- **File**: `metrics_registry.dart` (dichiarazione, serie a 0, `other`,
  controllo delle chiavi), `metrics_providers.dart`, test del registro.
- **Test prima**: `render()` **prima** di qualunque `onRun` ha già le 30 serie
  di `runs_total` a 0, dopo un `onRun` una sola è a 1; un valore fuori
  insieme va in `other` (e l'`assert` scatta in debug); una chiave sbagliata
  fa scattare l'`assert`; tuple esplicite → solo quelle; i test esistenti del
  registro verdi senza cambiare le attese sui valori.
- **Accettazione**: `curl -s 127.0.0.1:9464/metrics` subito dopo l'avvio
  mostra le serie a 0.

**3 · `fix(observability): a team run's parent is a container — its subtasks own the files, the tokens and the energy`**
- **File**: `agentic_runner.dart` (`AgentRunResult.subtasks`),
  `team_orchestrator.dart`, `background_agents_provider.dart`,
  `graph_recorder.dart` (`RunMeta.subtasks`, nessun arco per un contenitore,
  prop), `agent_run_info.dart`, `metrics_registry.dart` (`onRun`),
  `usage_providers.dart` (`recordRunUsage`), test.
- **Test prima**: un team con 2 sottocompiti che scrivono lo stesso file → il
  file ha 2 scrittori (i figli), il padre nessun arco `wrote`/`ran`;
  `run_tokens_total` cresce della somma dei figli **una volta**; nessuna riga
  di ledger per il padre; `runs_total` conta 3 come oggi.
- **Accettazione**: i test di team e di `observeRun` esistenti verdi; le
  attese cambiate (token) dichiarate nel messaggio.

**4 · `feat(observability): count every tool execution and its duration at the executor`**
- **File**: `agent_tool_executor.dart` (`ToolObserver`), `ai_chat_controller.dart`
  (`buildAgenticRunner`, `agentRunnerProvider`), `background_agents_provider.dart`,
  `metrics_registry.dart`, test.
- **Test prima**: un `execute` riuscito, fallito, rifiutato dal perimetro, che
  lancia → una chiamata ciascuno con `ok`, `refused`, `elapsed ≥ 0`; un
  osservatore che lancia non cambia il `ToolResult`; `render()` ha i bucket
  cumulativi e `tool="mcp"`; la modalità Piano conta.
- **Accettazione**: dopo un compito in chat lo scrape mostra solo nomi di
  `ToolType`.

**5 · `feat(observability): runs by stop code, verdict and agent persona; the same on the OTLP span`**
- **File**: `graph_recorder.dart` (`RunMeta.agent`), `team_orchestrator.dart`
  (`agent: sub.agentId`), `agent_run_info.dart`, `metrics_registry.dart`,
  `otlp_exporter.dart` (attributi, `doubleValue`), test.
- **Test prima**: un sottocompito registra `agent`, una run sola no;
  `transportError`/`failed` → la serie giusta; senza verdetto →
  `none`/`none`; persona sconosciuta → `other`; il payload OTLP ha
  `brainiac.verdict`, `brainiac.stop_code`, `brainiac.agent`, e nessun
  `brainiac.project` a opt-in spento.
- **Accettazione**: i test di `observeRun` esistenti verdi.

**6 · `feat(observability): one GPU-window energy reading per run, kept in the graph, the ledger and Prometheus`**
- **File**: `graph_recorder.dart` (`energyWh`, `withEnergy`),
  `knowledge_graph_controller.dart` (`energyOf`), `usage_providers.dart`
  (`runEnergyWh`; `recordRunUsage` da `meta.energyWh`), `metrics_providers.dart`,
  `metrics_registry.dart` (`run_energy_joules_total`), `agent_run_info.dart`,
  test.
- **Test prima**: con un `energyOf` che conta: una esecuzione → **una**
  lettura; prop = ledger = incremento / 3600; null → niente prop né
  incremento; `energyOf` che lancia → registrata, energia null; un contenitore
  → nessuna lettura; l'help della metrica parla della sovrapposizione.
- **Accettazione**: dopo un'esecuzione vera il nodo ha `energyWh` uguale alla
  riga del ledger.

**7 · `feat(observability): the knowledge graph's growth — edges by type, nodes from the start, runs pruned`**
- **File**: `graph_recorder.dart` (`RecordedRun`), `knowledge_graph_controller.dart`
  (`onGraphChanged`), `metrics_providers.dart` (gauge dal grafo caricato),
  `metrics_registry.dart`, test.
- **Test prima**: 2 file e 1 comando → 2 `wrote` + 1 `ran`, un file già
  collegato non conta due volte; `maxTaskNodes: 3` e 5 esecuzioni → 2 potate;
  il gauge c'è **prima** della prima esecuzione e corrisponde a
  `graph.nodesOfType`; le tuple emesse ⊆ le 3 dichiarate (`wrote`, `ran`,
  `partOf`), tutte a 0 dall'avvio.
- **Accettazione**: `brainiacplus_knowledge_nodes{type="task"}` = esecuzioni in
  memoria subito dopo l'avvio.

**8 · `feat(observability): opt-in project labels for runs, tokens and energy, at most twenty`**
- **File**: nuovo `observability/metrics_label_settings.dart`,
  `metrics_registry.dart` (`syncProjectSeries`, `clearProjectSeries`),
  `metrics_providers.dart`, `otlp_exporter.dart`,
  `lib/features/settings/widgets/ai/observability_section.dart` (**una riga**
  e un import, file della sessione Impostazioni → AI: dichiarato nel
  messaggio), test.
- **Test prima**: spento → nessuna serie `project_*`; acceso → le serie dei
  progetti a 0 subito, valori ∈ nomi ∪ {`other`, `none`}; un progetto nuovo
  nella dashboard → le sue serie a 0; spento di nuovo → spariscono; la
  preferenza si rilegge; interruttore disabilitato a metriche spente; il test
  delle stringhe avvelenate, opt-in acceso e spento.
- **Accettazione**: con l'opt-in acceso Prometheus ha
  `brainiacplus_project_runs_total{project="rete7"}` a 0 e poi a 1 dopo
  un'esecuzione.

**9 · `docs(observability): the closed-set rule, why series start at zero, the new series and four dashboard panels`**
- **File**: `docs/superpowers/specs/2026-08-24-prometheus-export-design.md`,
  `docs/observability/README.md`, `docs/observability/grafana-brainiacplus-agents.json`,
  nuovo `test/docs/grafana_dashboard_test.dart`.
- **Test prima**: il JSON si legge; ogni metrica delle espressioni esiste in
  `render()` di un `BrainiacMetrics()` appena creato; nessuna espressione
  filtra per `instance`.
- **Accettazione**: dopo la copia dell'utente, i quattro pannelli hanno dati.

### PR 4.2 — Esecuzioni ↔ codice e raggio d'impatto

**10 · `fix(knowledge): record where every run worked, from the executor that ran it`**
- **File**: nuovo `services/agent_workspace.dart` (`resolveAgentWorkspace`),
  `agentic_runner.dart` (`AgentRunResult.workspaceRoot`),
  `ai_chat_controller.dart` (`buildAgenticRunner`, due `RunMeta`),
  `background_agents_provider.dart` (due), `team_orchestrator.dart`,
  `graph_recorder.dart` (`RunMeta.root`, prop sempre, base), `agent_run_info.dart`,
  test.
- **Test prima**: progetto esistente → sé stesso; null o inesistente →
  `<home>/BrainiacPlus/agent_workspace`; un'esecuzione con progetto ha `root`
  = progetto; senza progetto che scrive `rete7/lib/a.dart` → `root` = sandbox;
  progetto sparito fra la costruzione del runner e la registrazione → `root`
  dal risultato, non ricalcolato.
- **Accettazione**: i test di `graph_recorder_test.dart` esistenti verdi.

**11 · `fix(knowledge): record run times in UTC and order runs by when they ended`**
- **File**: `graph_recorder.dart`, `agent_run_info.dart` (`endedAt`),
  `knowledge_graph_controller.dart` (potatura), `memory_graph_model.dart`,
  `agent_runs_screen.dart` (`toLocal`), test.
- **Test prima**: `startedAt` nuovo con la `Z`; uno vecchio senza fuso si legge
  ancora; due esecuzioni nell'ora ripetuta del 25/10 si ordinano per istante;
  una in background partita prima e finita dopo vince «l'ultima»; le date in
  UI sono locali.
- **Accettazione**: la memoria vera si legge e si mostra identica.

**12 · `fix(knowledge): a run that fails after writing keeps its writes`**
- **File**: `ai_chat_controller.dart` (passi accumulati da `onStep`, passati nel
  `catch`), `background_agent_queue.dart` (passi per compito, a `onFinished`),
  `background_agents_provider.dart`, test.
- **Test prima**: un'esecuzione in chat che scrive `a.dart` e poi lancia →
  registrata `failed` con l'arco `wrote`; un compito in background che scrive e
  poi fallisce o viene annullato → idem; nessun passo duplicato con la ripresa
  dell'autopilota.
- **Accettazione**: i test della coda e della chat esistenti verdi.

**13 · `fix(knowledge): a plan run's simulated writes are proposals, not writes`**
- **File**: `knowledge_graph.dart` (`EdgeRelation.proposed`), `graph_recorder.dart`,
  `lib/core/graph/graph_query.dart` (alias `proposto`), `agent_runs_screen.dart`
  («FILE PROPOSTI»), `metrics_registry.dart` (la tupla task→file `proposed` di
  `knowledge_edges_total`), test.
- **Test prima**: `planMode: true` e «PLAN: would write» → arco `proposed`,
  nessun `wrote`; `relation:proposto` corrisponde; un JSON con `proposed`
  letto da un `fromJson` di prima → `unknown`; il dettaglio mostra «FILE
  PROPOSTI»; la serie `proposed` è a 0 dall'avvio e cresce di uno.
- **Accettazione**: un'esecuzione di Piano non compare mai fra gli scrittori.

**14 · `fix(knowledge): key written files by absolute path, and move the old relative ones once, with a backup`**
- **File**: `graph_recorder.dart` (id assoluto, `props.path` del primo
  scrittore), nuovo `knowledge/file_id_migration.dart`,
  `knowledge_graph_controller.dart` (`_load`), `graph_recorder_test.dart`
  (l'attesa della C7 sull'id cambia: dichiarato), test.
- **Test prima**: `lib/main.dart` da `/p` e da `/q` → due nodi; `lib/x.dart` e
  `/p/lib/x.dart` dalla stessa radice → uno; un secondo scrittore con un'altra
  base non cambia `props.path`; **migrazione**: la fixture vecchia (forma di
  `~/.brainiac`) + un'esecuzione nuova → un nodo per file; scrittori con basi
  diverse → un nodo per base; scrittori senza base → il nodo relativo resta;
  migrare due volte → `null`; il backup si scrive una volta e mai sopra uno
  esistente.
- **Accettazione**: su una copia di `~/.brainiac` 6 nodi assoluti sotto rete7,
  nessun relativo; consumatori di `file:` cercati e verdi (dettaglio, memoria,
  query, `day_recap.dart`, server MCP).

**15 · `feat(knowledge): RunTouches lists every file a run wrote as an absolute path`**
- **File**: nuovo `knowledge/run_touches.dart`; nuova fixture
  `test/fixtures/knowledge/f4_runs.json` (forme dei dati veri, **prompt
  inventati**: con `root`, con solo `project`, legacy senza radice, di Piano
  con `wrote` legacy, un team con contenitore, sandbox e rete7 sullo stesso
  file, `pubspec.yaml`, un file sparito, un'esecuzione fallita con scritture);
  test.
- **Test prima**: `absolutePath` per ogni caso; sandbox + progetto sullo stesso
  file → stesso path; Piano e `proposed` assenti; contenitori assenti (prop o
  `partOf` entrante); `legacyBase` solo dove manca `root`; `within('/p')` non
  prende `/p2/x.dart`; ordine per `endedAt`.
- **Accettazione**: sulla copia di `~/.brainiac` 10 tocchi su 10 sotto rete7.

**16 · `feat(ai): one word per run — runToneOf in Agent Runs, the run detail and the memory's verdict preset`**
- **File**: nuovo `ai_assistant/models/run_tone.dart`, `agent_runs_screen.dart`
  (riga e intestazione; stato vuoto con «Memoria: …»), `knowledge_graph_screen.dart`
  («Per verdetto» primo, nomi), `lib/core/graph/graph_query.dart` (alias
  `passata`, `passataconriserva`), `app_icons.dart` (`unplug`,
  `triangleAlert`), test.
- **Test prima**: la tabella di §3.4 riga per riga; `done` non aggiunge un
  motivo; una fixture di esecuzione `failed`/`transportError` → la stessa
  parola e lo stesso motivo nella riga e nell'intestazione di Agent Runs e nel
  dettaglio (le altre superfici lo aggiungono ai loro commit); legacy →
  parola dell'esito; Agent Runs vuoto nomina il file della memoria.
- **Accettazione**: PNG di Agent Runs sulla copia di `~/.brainiac`: nessuna
  «Fermata» arancione per le esecuzioni con verdetto.

**17 · `feat(graph): BlastIndex counts who depends on a file directly or through one other, and its import cycle`**
- **File**: nuovo `lib/core/graph/blast_radius.dart`, test,
  `tool/graph_lod_stats.dart` (`--blast`).
- **Test prima**: catena a→b→c→d: d ha 1 diretto, 2 entro 2, 3 in tutto; ciclo
  a↔b con c → `cycleSize` 2/2/1; i test solo in `testsWithinTwo`;
  `dependents(withTests:)` ≥ importatori diretti nella stessa vista; 29/30 ai
  confini di `high`; Tarjan su una catena di 10.000 senza stack overflow; la
  stessa istanza → lo stesso indice (`Expando`).
- **Accettazione**: `--blast` su BrainiacPlus, lumenbistro, bp,
  verdeurbano, rete7 riproduce §1.4 entro i budget di §9.

**18 · `feat(dashboard): ProjectRunOverlay gathers each file's runs, and calls a file gone only against a newer scan`**
- **File**: nuovo `dashboard/services/project_run_overlay.dart`, nuovo
  `dashboard/controllers/run_overlay_providers.dart` (con `runClockProvider` e
  `projectLocatorProvider`), `source_graph.dart` (`scannedAt`),
  `source_graph_scanner.dart` (`sourceScanLists`), nuova fixture
  `test/fixtures/source_graph/rete7.json`, test.
- **Test prima**: `joined`, `unscanned` (`pubspec.yaml`, oltre i 5.000), `gone`
  con una scansione più recente, `pending` con una più vecchia; ultima per
  fine; `until` esclude i tocchi dopo; `energyWhAtMost` somma una volta per
  esecuzione; `runsInProject` conta anche chi non ha scritto; il provider è
  null finché la scansione non c'è e si ricalcola dopo un `recordRun`; il
  battito del clock fa invecchiare «8 h fa».
- **Accettazione**: sulla copia di `~/.brainiac` e rete7: 6 file da 3
  esecuzioni su 7, nessun `gone`; ✓ su `game_screen.dart` e `widget_test.dart`,
  ⏻ sugli altri quattro.

**19 · `feat(dashboard): a selected file in the code graph says who wrote it and who depends on it`**
- **File**: `code_graph_model.dart` (dettagli, semantica), `code_graph_screen.dart`
  (pillola, «Impatto» transitorio, `onFocusFile`), `graph_info_bar.dart`
  (pillola facoltativa dopo il tipo), nuovo `dashboard/widgets/runs_sheet.dart`,
  `agent_runs_screen.dart` (`showRunDetailSheet(onFocusFile:)`), `app_icons.dart`
  (`radar`), test.
- **Test prima**: pillola «⏻ fallita · ieri» non in ellissi a 800 px (il nome
  cede); tap → `RunsSheet` in ordine; un tap apre il dettaglio e «Grafo»
  centra il file **sul posto**; dettagli con «ne dipendono almeno N» solo
  quando N > «importato da», mai «passi»; «Impatto» → Vicinato 2 / Entranti /
  senza Uscenti, striscia «Impatto: chi dipende da qui», Esc → il Vicinato
  salvato, impostazioni **byte per byte uguali** e nessun `graph.json` creato;
  «Impatto» assente su un file Python, con «dipendenze: solo nel Dart».
- **Accettazione**: PNG a 800×600 e 1366×768 su rete7 ai default.

**20 · `feat(dashboard): the editor says who uses the file, and when its impact is high`**
- **File**: `project_detail_screen.dart` (**solo** la riga d'intestazione di
  `_CodeEditor`, che riceve i chip già costruiti), nuovi
  `widgets/run_history_chip.dart`, `widgets/impact_chip.dart`, test.
- **Test prima**: «usato da N» neutro; «impatto alto» solo con `high` **e**
  (sporco o scritto/proposto dall'ultima esecuzione); ambra, mai rosso; testo
  bianco ≥ 11 px (contrasto ≥ 4,5:1); senza esecuzioni nessun chip delle
  esecuzioni; fuori dal `SourceGraph` nessun chip; dopo un salvataggio (fake
  `SourceChanges`) i numeri cambiano.
- **Accettazione**: a 1366×768 la riga non va a capo con un path di 60
  caratteri.

**21 · `feat(ai): the run detail places each written file in its project; the memory opens a file in the code graph`**
- **File**: `agent_runs_screen.dart`, nuovo `ai_assistant/widgets/run_files_section.dart`,
  `knowledge_graph_screen.dart` («Apri nel grafo del codice»), test.
- **Test prima**: ogni `TouchStatus` con la sua riga («…» per `pending`, «≈» per
  `legacyBase`); «Grafo» solo per `joined`; «Energia GPU nella finestra» e
  «Agente» dai props; un contenitore mostra i file dei figli e «Sottocompiti»;
  nella memoria l'azione c'è per un nodo assoluto dentro un progetto della
  dashboard, non per uno relativo senza base.
- **Accettazione**: PNG del dettaglio di 1791735173214 sulla copia del grafo.

**22 · `feat(ai): an agent's result shows what depends on the files it wrote or proposed`**
- **File**: `models/agent_task_record.dart` (`proposed`, `root`),
  `ai_chat_controller.dart` (li riempie; il testo non cambia), nuovo
  `widgets/chat/run_impact_strip.dart`, `widgets/chat/message_bubble.dart`,
  test.
- **Test prima**: Agent mode con due file scritti → due chip nell'ordine dei
  dipendenti; Piano con file proposti → idem; 7 file → 5 e «+2»; nessun file
  con dipendenti → nessuna striscia; un record vecchio senza `root` → nessuna
  striscia; tap → `CodeGraphScreen` con «Impatto»; **il testo del resoconto
  identico** a prima; `_buildChatHistory` non contiene mai «dipendono».
- **Accettazione**: PNG di un resoconto «✅ Fatto» di rete7 con la striscia e
  «Annulla le modifiche».

### PR 4.3 — I segni delle esecuzioni sulla mappa

**23 · `feat(graph): a presence ring and a tone badge on the nodes agents wrote, apart from every fill`**
- **File**: `graph_node_style.dart` (`runRing`, `runBadges`), `graph_view_model.dart`
  e `graph_canvas_data.dart` (`marks`), `graph_scene.dart` (anelli, intervalli,
  badge, focus spostato, etichette), `tool/graph_canvas_bench.dart`
  (`--dart-define=RINGS=all`), test.
- **Test prima**: `TestRecordingCanvas`: segni su 3 toni in 2 taglie → 4
  `drawRawPoints` in più, nell'ordine aloni → anelli → intervalli → nuclei;
  nessuna chiamata senza segni; un nodo attenuato senza anello né badge;
  intervallo ≥ 1 px a ogni raggio; selezione e hover fuori dall'anello;
  `sameGraph` vero e `sameContent` falso quando cambiano solo i segni;
  palette: anello ≥ 3:1 sullo sfondo e ΔE ≥ 25 da ogni colore di
  `codePalette` ∪ `groupColors` ∪ {`rest`, `neutral`, `accent`}; ogni badge
  ≥ 3:1 sullo sfondo e glifo ≥ 3:1 sul disco; colonna lunga sbagliata →
  `ArgumentError`.
- **Accettazione**: bench `MODE=lod RINGS=all`, `--profile`, 2088×1625 a 59,96
  Hz, seconda istanza: sweep File ≥ 55 fps, `over_16ms` ≤ 3 (mediana di 3);
  righe JSON nel messaggio.

**24 · `feat(dashboard): the code graph marks the files agents wrote, with a legend, a Display switch and a header`**
- **File**: `code_graph_model.dart` (segni per file e cartelle), `code_graph_screen.dart`
  (intestazione, legenda, tap → «Evidenzia»), `graph_view_settings.dart`
  (`GraphDisplay.runs`), `graph_display_section.dart`, `graph_legend.dart`
  (voci a glifo), `app_icons.dart`, test.
- **Test prima**: fixture rete7 + tocchi → segni attesi; una cartella
  aggrega; «Esecuzioni sui file» spento → nessun segno, nessuna riga in
  legenda, layout fermo; senza tocchi → disabilitato col motivo;
  `display.runs` assente → acceso, `v` 1; intestazione «◯ 6 FILE SCRITTI DA
  AGENTI» col tooltip (test nascosto, comandi, file della memoria, al più),
  assente senza tocchi e sotto 700 px; tap sull'intestazione → «Evidenzia»
  `run:*` + test accesi, **nessun** filtro salvato oltre a «Test»; tap su una
  voce di legenda → «Evidenzia» con la sua query.
- **Accettazione**: PNG a 460×380, 800×600, 1280×720 su rete7 **ai default**
  («Per area», test nascosti) e su lumenbistro, più una copia simulata per
  deuteranopia: anelli e glifi leggibili sul rosso di `lib/game` e sul
  verde dei file; nessun nome coperto in più rispetto a prima.

**25 · `feat(dashboard): the code map marks them too and keeps the last run's files in view`**
- **File**: `knowledge_graph_view.dart` (`GraphConstellation.marks`),
  `memory_graph_model.dart` (pass-through), `code_map_builder.dart` (`prefer`),
  `code_map_overlay.dart` (riga «scritto da un agente»), `project_detail_screen.dart`
  (**solo** `_constellation()`), test.
- **Test prima**: senza file aperto e con tocchi nelle 24 h i file dell'ultima
  esecuzione entrano per primi, gli esclusi contano nel «+N»; `marks` null →
  identica a prima (`graph_constellation_test.dart` verde); la riga c'è solo
  con segni e il tap apre `RunsSheet`.
- **Accettazione**: PNG della card a 460×380 su rete7.

**26 · `feat(graph): run:* and verdict: in the code graph's query, and the «Per esecuzione» preset`**
- **File**: `lib/core/graph/graph_query.dart` (`QueryFields.code` += `run`,
  `verdict`), `code_graph_query.dart`, `code_graph_model.dart` (preset),
  `graph_query_field.dart` (suggerimenti), test.
- **Test prima**: `run:*`, `-run:*`, `verdict:fallita` sulla fixture; un file
  con l'ultima esecuzione `failed`/`transportError` è `verdict:fallita` come
  nella memoria; senza overlay nessun file corrisponde e lo stato vuoto lo
  dice; un filtro salvato `run:*` fa il giro di `GraphFilters.fromJson`;
  «Per esecuzione» colora come i toni e lascia l'anello bianco.
- **Accettazione**: «Evidenzia» `run:*` su rete7 con i test accesi tiene i 6
  file.

### PR 4.4 — Time-lapse della memoria (può partire per prima)

**27 · `feat(graph): GraphTimeline orders a view's births into at most 200 steps`**
- **File**: nuovo `lib/core/graph/graph_timeline.dart` (modello,
  `memoryTimeline`, `memoryPlayable`), test.
- **Test prima**: 1.000 momenti → 200 passi di peso uguale; 30 → 30;
  `memoryPlayable` con 18 nodi datati e 7 momenti vero, con 9 nodi falso, con
  2 momenti falso; `unbornMask` sempre una lista nuova; file e comandi nascono
  con la prima esecuzione datata; legacy dall'inizio; tempi UTC e locali
  insieme si ordinano.
- **Accettazione**: budget di §9 su 2.000 chiavi.

**28 · `feat(graph): the timeline strip plays, pauses and scrubs; growth below 500 units, a reveal above`**
- **File**: nuovo `lib/core/widgets/graph/graph_timeline_strip.dart`,
  `app_icons.dart` (`pause`, `sprout`), test (`fakeAsync`).
- **Test prima**: ≤ 10 tick al secondo; durata fra 4 e 20 s; ⏸, scrubber, ✕;
  fotogramma diverso → revisione e lista nuove, uguale → nessuna allocazione;
  movimento ridotto → in pausa, un passo al secondo; data `liveRegion` solo in
  pausa; Spazio, frecce, Esc.
- **Accettazione**: test a 800×600 e 1366×768.

**29 · `feat(ai): the knowledge graph grows run by run`**
- **File**: `knowledge_graph_screen.dart` (🌱 «Crescita», striscia), test.
- **Test prima**: con la forma di `~/.brainiac` (7 momenti, 18 nodi datati) 🌱
  attivo; sotto soglia disabilitato con il conteggio; il modello al passo `s`
  ha solo i nodi nati; all'ultimo passo uguale al normale; Esc ferma prima di
  deselezionare.
- **Accettazione**: PNG di tre passi sulla copia di `~/.brainiac`.

### PR 4.5 — Time-lapse del codice (dopo la 4.3)

**30 · `feat(dashboard): file births from git, under a timeout with an exit sentinel`**
- **File**: nuovo `dashboard/services/file_births.dart`, `project_git_service.dart`
  (`fileBirths()`), `run_overlay_providers.dart` (`fileBirthsProvider`), test.
- **Test prima**: `@@EXIT 0` → mappa, vince la prima occorrenza; `@@EXIT 128`,
  `124`, sentinella mancante → null; uscita 0 senza righe → vuota; riga citata
  saltata e contata; oltre 20.000 → null; stesso `headSha` → nessun secondo
  comando; il comando contiene `--no-renames`, `--relative`,
  `core.quotepath=off`, `timeout 10` e il path quotato.
- **Accettazione**: lumenbistro 854 nascite su 854; rete7 null;
  meteolab_app mappa vuota.

**31 · `feat(dashboard): the code graph grows from git and lights the files up as runs wrote them`**
- **File**: `graph_timeline.dart` (`codeTimeline`, `codePlayable`),
  `code_graph_view.dart` (`folderDepth`), `keyed_graph_canvas.dart`
  (`forceWarm`), `code_graph_screen.dart`, `tool/graph_canvas_bench.dart` (fase
  `timelapse`), test.
- **Test prima**: le chiavi al passo `s` ⊆ quelle a `s+1`; con un runner
  finto un'unità portata parte dal suo posto di prima; taglio e conteggi
  fermi durante la crescita; i segni al passo `s` solo con `endedAt ≤ t`;
  rete7 (nessuna nascita, 3 tocchi) → 🌱 attivo, titolo «3 esecuzioni:
  niente storia git»; lumenbistro → «solo git»; meteolab_app → disabilitato
  col motivo; oltre 500 unità → rivelazione senza riavvio; un filtro
  cambiato ferma e torna alla vista intera.
- **Accettazione**: bench `MODE=lod` fase `timelapse` (crescita e rivelazione
  forzata): nessun fotogramma > 33 ms, sweep ≥ 55 fps (mediana di 3); PNG di
  tre passi su rete7 (i file si accendono) e su lumenbistro.

### PR 4.6 — Storico da Prometheus (opzionale, §7.1)

**32 · `feat(observability): a loopback-only Prometheus client that never throws`**
- **File**: nuovo `observability/prometheus_client.dart`, test con un
  `HttpServer` locale su porta 0.
- **Test prima**: ogni riga di §7.2; costruttore con `10.0.0.1` →
  `ArgumentError`; mai un throw.
- **Accettazione**: contro il Prometheus vero, la query restituisce `PromOk`.

**33 · `feat(observability): history beyond the memory's 200 runs in Agent Runs, while Prometheus answers`**
- **File**: nuovi `observability/prom_history.dart`, `observability/prom_history_line.dart`,
  `agent_runs_screen.dart`, test (`fakeAsync`).
- **Test prima**: montaggio → una lettura; 60 s → un'altra; 3 errori → 5 min;
  mai due in volo; `dispose` cancella; in background nessuna lettura; righe di
  §7.4 con «almeno»; 3,0036 → «3»; con 199 in memoria nessuna riga, con 200 sì.
- **Accettazione**: con un grafo di prova da 200 esecuzioni la riga c'è e «↻»
  rilegge.

**34 · `feat(dashboard): a project's 15-day history in the code graph header, with project labels on`**
- **File**: `prom_history.dart` (query per progetto), `code_graph_screen.dart`
  (tooltip dell'intestazione), test.
- **Test prima**: opt-in spento → nessuna query per progetto; acceso e memoria
  al tetto → tooltip con lo storico; fuori dalla dashboard → nessuna query;
  label escapata.
- **Accettazione**: come il 33, per rete7.

### Chiusura

**35 · `docs(graph): F4 outcome in the specs`** (dopo il 31 se la PR 4.6
aspetta)
- **File**: questo documento («Esito»: commit, misure, scostamenti, aperto),
  `2026-10-10-graph-observability-design.md` (una riga «Esito» in §5 F4, con i
  nomi delle metriche cambiati: `tool_executions_total`,
  `knowledge_edges_total`, `run_energy_joules_total`).
- **Accettazione**: i numeri dell'esito sono quelli dei bench e di
  `graph_lod_stats --blast` del giorno.

---

## 13. Verifica di fine fase (in un passaggio)

1. **Gate.** Tre gate verdi, compresi `text_contrast_guard_test.dart`,
   `hud_palette_guard_test.dart` e `graph_group_palette_test.dart`.
2. **Bench**, `--profile`, Skia, 2088×1625 a 59,96 Hz, seconda istanza
   (`DBUS_SESSION_BUS_ADDRESS=unix:path=/tmp/claude-1000/no-session-bus
   GDK_BACKEND=x11 flutter run --profile -d linux -t tool/graph_canvas_bench.dart`),
   mediane di 3, su **BrainiacPlus** (il solo caso con 455 unità): `MODE=lod
   RINGS=all` sweep File ≥ 55 fps e `over_16ms` ≤ 3; fase `timelapse` senza
   fotogrammi > 33 ms.
3. **`dart run tool/graph_lod_stats.dart --blast`** su BrainiacPlus,
   lumenbistro, bp, verdeurbano, rete7.
4. **Metriche**: subito dopo l'avvio, `curl -s 127.0.0.1:9464/metrics` ha le
   serie a 0; dopo un'esecuzione vera ogni valore è nel suo insieme, nessun
   `project=` a opt-in spento; le query di §4.7 rispondono.
5. **PNG con i font veri** a 460×380, 800×600, 1280×720, sulla copia di
   `~/.brainiac/knowledge_graph.json` (quella dell'app installata), su
   **rete7 ai suoi default** e su **lumenbistro** (impatto senza esecuzioni):
   grafo del codice con segni e legenda, barra d'info con la pillola, foglio
   delle esecuzioni, chip dell'editor, dettaglio dell'esecuzione, striscia
   d'impatto sotto un resoconto, striscia del time-lapse a tre passi (memoria
   e rete7), mappa del codice; una copia per deuteranopia del grafo.
6. **A mano**, `flutter run -d linux` (seconda istanza, mai chiudere quella
   dell'utente; legge `~/BrainiacPlus/.brainiac`, e l'intestazione lo deve
   dire): un'esecuzione in chat su rete7 che scrive un file → il segno
   compare sulla mappa e nel grafo entro ~1 s, la striscia d'impatto sotto il
   resoconto; «Impatto» sul file e Esc → il Vicinato di prima, nessun
   `graph.json` nuovo; su lumenbistro l'editor dice «usato da N» e la barra
   d'info «ne dipendono almeno N»; 🌱 sulla memoria e su rete7.

---

## 14. Revisione (2026-10-12)

Ogni obiezione verificata nel codice (HEAD 52ce083) e sui dati veri, in sola
lettura. Le righe dei file citate dalle obiezioni a volte non coincidono con
questo HEAD (es. `metrics_registry.dart` ha 258 righe); il contenuto sì.

| Id | Esito | Perché |
|---|---|---|
| F4-UX-01 | accolta in parte | Verificato: «Per area» è il default, `lib/game` di rete7 è rossa, file verdi, selezione nel colore del nodo a r+4. Scelta l'**opzione B**: un anello bianco solo, staccato da un intervallo scuro mai sotto 1 px, e il tono in un badge col glifo; selezione e hover spostati fuori dall'anello; PNG di rete7 ai default e della card nell'accettazione (commit 23–25). L'opzione A resta come preset facoltativo «Per esecuzione» (§3.8), non come colorazione imposta: avrebbe sostituito i gruppi dell'utente. **Respinto** il test letterale «≥ 3:1 contro ogni riempimento»: nessun colore lo passa contro riempimenti chiari e scuri insieme (il bianco fa 1,74 sul verde `ok`); al suo posto anello ≥ 3:1 sullo sfondo (16:1), ΔE ≥ 25 da ogni riempimento (minimo misurato 29) e l'intervallo scuro sempre presente, che è ciò che separa davvero anello e nucleo |
| F4-UX-02 | accolta in parte | Verificato (classifyRun, `_OutcomeMeta`, preset della memoria). `runToneOf` unica con le parole di `RunVerdict.label` e `StopCode.label` sempre accanto, l'esito solo senza verdetto; Agent Runs (riga e intestazione) la usa; il campo della query si chiama `verdict:` con le parole della memoria; un test sulle superfici (§3.4, commit 16). Le cause esterne hanno **un glifo (⏻) e un colore neutro**, non una parola nuova: «interrotta» avrebbe contraddetto «Verdetto: fallita» nel dettaglio e `verdict:fallita` nella query, rifacendo il problema dei tre nomi. «passedWithConditions» non si chiama più «fermata»: è «passata con riserva» |
| F4-UX-03 | accolta | Verificato (cwd `$HOME` del bundle, `projectRoots: []`, scanner sui figli, chat solo rete7 e meteolab_app, max entro 2 su rete7 = 4). §0.1 «Cosa vedrai il primo giorno»; domanda 5 su BrainiacPlus come progetto; §13 su rete7 ai default e lumenbistro, BrainiacPlus solo per il bench |
| F4-UX-04 | accolta in parte | Verificato (7/7 in Agent mode). Striscia d'impatto sotto i risultati in Agent mode e Piano, cliccabile verso «Impatto» (§5.5, commit 22); editor con «usato da N» neutro e «impatto alto» solo se sporco o scritto/proposto dall'ultima esecuzione (§5.3). **Respinto** il chip nel compositore: «Modifica con l'AI» non precompila niente, chiude l'editor (`onEditWithAi: () => setState(() => _selectedFile = null)`); il momento prima della modifica è l'editor, che ha già il chip |
| F4-UX-05 | accolta | «esecuzioni» ovunque, mai «run»/«passi»; intestazione «◯ N FILE SCRITTI DA AGENTI» con il tooltip che spiega 3 su 7; «Esecuzioni sui file», «Per esecuzione»; «ne dipendono almeno N (diretti o tramite un altro)» fuso con «importato da», «impatto alto» solo da 30; time-lapse con 🌱 «Crescita» visibile, mai ▶; «registrata senza progetto: posizione sconosciuta»; azione «Run» sostituita dalla pillola (UX-11); test di copy senza «passi» |
| F4-UX-06 | accolta | Verificato (7 momenti, 18 nodi datati; rete7 senza commit; lumenbistro/bp senza esecuzioni). PR divisa: memoria prima (4.4, soglia ≥ 10 nodi datati e ≥ 3 momenti: parte sui dati veri), codice dopo i segni (4.5, ≥ 3 momenti di esecuzione o ≥ 10 di git, titolo onesto sulla fonte); su rete7 il codice accende i file alle 3 esecuzioni senza git. Accettazioni riscritte sui dati che l'app installata legge |
| F4-UX-07 | accolta | Un canale (presenza) più una forma (glifo del tono); tolte larghezza per numero e alone per recenza (l'alone si confondeva con il glow di ogni nodo); numero e recenza nel testo; ogni segno ha la sua voce in legenda; PNG simulato per deuteranopia nell'accettazione del 24 |
| F4-UX-08 | accolta | Verificato (`maxFiles` 40 per archi, nessun tooltip in `GraphConstellation`). `CodeMapBuilder(prefer:)` per i file dell'ultima esecuzione nelle 24 h, con il «+N»; riga «◯ scritto da un agente» in `CodeMapOverlay` con tooltip e tap su `RunsSheet` (commit 25) |
| F4-UX-09 | accolta | «Impatto» è un Vicinato transitorio come `_localDepth`; si salva solo cambiando la striscia; test che le impostazioni restano byte per byte e nessun `graph.json` nasce (D14) |
| F4-UX-10 | accolta | Con F4-ENG-07: migrazione al caricamento, deterministica e idempotente, con backup (§3.2, commit 14); test «fixture vecchia + un'esecuzione nuova = un nodo per file» |
| F4-UX-11 | accolta | Verificato (`GraphInfoBar` una riga, azioni in linea). Stato dell'esecuzione come pillola dopo il tipo, tap → foglio (sostituisce «Run»); impatto fuso con «importato da»; mock corretto; test a 800 px che la pillola non va in ellissi |
| F4-UX-12 | accolta | Verificato (`tests = false`, rete7 senza `graph.json`, `cat > test/water_grid_test.dart`). Il tooltip dell'intestazione dice i test nascosti e i comandi; il tap accende i test; le scritture dei comandi sono un punto aperto in §10, da ricavare dal checkpoint senza indovinare |
| F4-UX-13 | accolta | Interruttore disabilitato con il motivo; il file della memoria in uso nominato nel tooltip dell'intestazione e nello stato vuoto di Agent Runs |
| F4-UX-14 | accolta | Le voci dei toni sono glifi a contorno, non pallini; il tap fa qualcosa di visibile: «Evidenzia» con la query del tono (transitorio, D14), non «Filtra», che si salverebbe |
| F4-UX-15 | accolta | `showRunDetailSheet(onFocusFile:)` sul modello di `onLocal`: dentro lo stesso grafo «Grafo» centra il file sul posto, spinge solo per un altro progetto |
| F4-UX-16 | accolta | Verificato (`GraphNodeAction` senza `enabled`). «Impatto» nascosto per i file non Dart, come «importa»; il motivo nei dettagli («dipendenze: solo nel Dart») |
| F4-UX-17 | accolta | Testo dei chip bianco ≥ 11 px, il tono solo su glifo e bordo; l'impatto neutro o al più ambra, mai rosso |
| F4-UX-18 | accolta | Verificato (`_buildChatHistory` manda gli ultimi 10 messaggi verbatim). La striscia si disegna dai metadati di `AgentTaskRecord`, mai nel testo; test su `_buildChatHistory` |
| F4-ENG-01 | accolta | Verificato nel codice e in Prometheus (serie `completed` nata a 1 alle 08:37:17, `stopped` di `host.docker.internal` nata a 3; 4 esecuzioni nella finestra contro 3,0036). Insiemi dichiarati nel registro, serie a 0 dall'avvio, `other` fuori insieme (commit 2, prima di ogni metrica nuova); serie di progetto a 0 all'accensione dell'opt-in; test prima/dopo un `onRun`; §1.5 corretta; §7.1 dice dell'istanza senza porta e delle esecuzioni non lette; lo storico della 4.6 dipende dal commit 2 |
| F4-ENG-02 | accolta | Verificato (`mergeProps` vince l'ultimo). Con un id assoluto il path è l'id (D1); `props.path` è del primo scrittore e solo per la vista; caso sandbox + rete7 nella fixture |
| F4-ENG-03 | accolta | Verificato (`allSteps`, token sommati, padre e figli registrati). Il padre è un contenitore: nessun arco, nessun token né energia, niente ledger; `RunTouches` lo salta anche nei dati vecchi (`partOf` entrante); fixture con un team (commit 3, 15) |
| F4-ENG-04 | accolta | Verificato (`const []` nel `catch` e in `onFinished`; le 3 `failed` di sviluppo con 0 archi). Commit 12 prima dei segni: la chat accumula i passi, la coda li tiene per compito |
| F4-ENG-05 | accolta | Verificato (`sourceScanReads('pubspec.yaml')` vero, `.yaml` non scansionato; nessuna rilettura senza spettatori). `sourceScanLists` per la classificazione, `SourceGraph.scannedAt`, `gone` solo contro una scansione più recente dell'esecuzione, altrimenti `pending` («…»); test nel 18 |
| F4-ENG-06 | accolta | Verificato (riga delle 09:04: 88,9 Wh, 401 token). «Energia GPU nella finestra», somme come massimo («al più»), mai il padre di un team, in Prometheus solo le foglie con l'help sulla sovrapposizione |
| F4-ENG-07 | accolta | Migrazione al caricamento, pura e testata, prima del primo salvataggio, per base dello scrittore, il relativo resta solo senza base; backup una volta (§3.2) |
| F4-ENG-08 | accolta in parte | `root` scritto su ogni esecuzione nuova; `AgentRunResult.workspaceRoot` come unica fonte per i cinque `RunMeta`; i tocchi senza `root` marcati `legacyBase` e «≈» nel dettaglio, con test. **Respinto** escluderli dagli anelli: tutte le 7 esecuzioni della memoria vera sono senza `root`, e rete7 resterebbe senza segni il primo giorno; il caso pericoloso (progetto inesistente prima del commit 10) non si distingue a posteriori, e il dettaglio lo dice |
| F4-ENG-09 | accolta | «L'ultima» per `endedAt`; tempi nuovi in UTC (la lettura dei vecchi resta); `runClockProvider` batte ogni 10 minuti; test nell'ora ripetuta del 25/10 (commit 11) |
| F4-ENG-10 | accolta in parte | Verificato (validazione con i campi statici). `run` e `verdict` fissi in `QueryFields.code`; `run:*` senza overlay non trova niente e lo stato vuoto lo spiega; test del giro in `fromJson`. Al posto dei toni come valori (`run:ok|attenzione|…`) i valori sono quelli di `verdict:` della memoria: una parola, un significato, nei due grafi |
| F4-ENG-11 | accolta | Superata dal ridisegno di §5.5: nessun lookup nel controller, nessun `await` né timeout nel resoconto; la striscia è un `ConsumerWidget` che guarda il provider (un ascoltatore vero, che si chiude) |
| F4-ENG-12 | accolta | (a) `run_energy_joules_total`; (b) `knowledge_edges_total{source_type,target_type,relation}`; (c) `outcomeLabel`; (d) chiavi controllate dal registro; (e) al più 20 progetti, i primi per nome; (f) `tool_executions_total` con l'help su cosa non conta; (g) il gauge dei nodi dal grafo caricato. Il commit 35 aggiorna i nomi nel piano |
| F4-ENG-13 | accolta | Dipendenze rifatte (la classificazione è nel 18, prima del 21); il commit 7 dichiara e testa solo `wrote`, `ran`, `partOf`, e la tupla `proposed` arriva col 13, che crea la relazione; due chiamanti di `buildAgenticRunner`, non tre; gli alias in `graph_query.dart`; `Expando` per istanza di `SourceGraph`; «Impatto» transitorio; ordine aloni → anelli → intervalli → nuclei con un test sull'ordine delle chiamate |
| F4-ENG-14 | accolta | Verificato (taglio adattivo sui file visibili, avvio tiepido solo con metà delle chiavi). Durante la crescita livello, profondità del taglio e conteggi della vista finale; `KeyedGraphCanvas(forceWarm:)`; test «chiavi al passo s ⊆ s+1» e «un'unità portata parte dal suo posto» (commit 31) |

---

## 15. Esito (2026-10-12)

La F4 è fatta: 35 commit, compresa la PR 4.6 (§11, domanda 4: il default
era aspettare; è stata costruita e resta **dormiente** finché una memoria
non arriva a 200 esecuzioni, oggi 7 e 31). Tre gate verdi a ogni commit;
all'ultimo 4.868 test (1 saltato). Nessuna dipendenza nuova, nessun file
locked toccato; dell'altra sessione solo la riga di
`observability_section.dart` prevista dal commit 8.

| # | Commit | # | Commit | # | Commit | # | Commit |
|---|---|---|---|---|---|---|---|
| 1 | `6243519` | 10 | `aa76240` | 19 | `514535a` | 28 | `7316f9f` |
| 2 | `bd52af5` | 11 | `9a996df` | 20 | `edbe46d` | 29 | `d943754` |
| 3 | `5f98a61` | 12 | `1cffe47` | 21 | `92730be` | 30 | `d15ff7c` |
| 4 | `f1d1615` | 13 | `979578c` | 22 | `920f426` | 31 | `9708633` |
| 5 | `66569d9` | 14 | `1181994` | 23 | `b8e4f9b` | 32 | `06e3561` |
| 6 | `a49586f` | 15 | `2d2d756` | 24 | `cc03df7` | 33 | `899e204` |
| 7 | `b4b1049` | 16 | `5813a79` | 25 | `54c8ea9` | 34 | `39a39ff` |
| 8 | `3d913c2` | 17 | `cee0917` | 26 | `ea1e7ea` | 35 | questo documento |
| 9 | `ba3ce91` | 18 | `596845c` | 27 | `56019a8` | | |

Ogni commit dice nel suo messaggio cosa ha misurato, cosa ha cambiato
rispetto a questo documento e le attese dei test esistenti che ha toccato.

### 15.1 Misure

**Bench** di fine fase (§13, punto 2), su `39a39ff`: `--profile`, Skia,
finestra 2088×1625 sullo schermo a 59,96 Hz, seconda istanza accanto
all'app installata, `MODE=lod RINGS=all` (ogni unità segnata, i cinque
toni a turno), il grafo del codice di questo worktree: 82 cartelle, 473
file. Questo worktree non ha una memoria, quindi la fase `timelapse`
cresce dalla sola storia git (1.648 nascite lette in 76–78 ms, 157
passi). Tre run:

| Fase | Run 1 · 2 · 3 | Gate |
|---|---|---|
| Assestamento Cartelle | 21 · 21 · 22 ms | ≤ 300 ms: sì |
| Sweep Cartelle | 59,5 fps tutti e tre, `over_16ms` 0 | |
| Assestamento File | 268 · 267 · 266 ms | |
| Sweep File, tutto segnato | 59,5 · 59,5 · 59,4 fps; `over_16ms` 0 · 0 · 0; raster p99 9,3 · 9,0 · 9,2 ms | ≥ 55 fps e `over_16ms` ≤ 3 (mediana): sì |
| `expand` (6 cartelle, 244 unità) | nessun frame > 33 ms; sweep 59,4 · 59,5 · 59,5 fps | sì |
| Time-lapse, crescita | frame > 33 ms: 0 · **5** · 0 (peggiore 29,6 · 39,6 · 27,8 ms); un passo (vista + modello) 1,0 ms mediano, 2,7 ms il massimo | nessun frame > 33 ms: sì in mediana, **no nel run 2** |
| Time-lapse, rivelazione forzata | nessun frame > 33 ms; maschera 39–41 µs mediana, 102 µs al massimo | sì |

Nel run 2 la crescita è stata limitata dal raster (p99 24,2 ms contro
21,4–22,4 negli altri due; build al massimo 7,9 ms): il frame peggiore
somma il raster e 21,6 ms di coda. Al commit 31, con una finestra di
1828×941 e senza segni, i massimi erano 26,3 · 25,5 · 30,8 ms (§15.4). Le
righe ridotte dei tre run:

```json
{"bench":"code_graph_lod","rings":"all","viewport":{"w":2088,"h":1625,"dpr":1.0},"refresh_hz":59.962,"folders":{"units":82,"settle_ms":21,"sweep_fps":59.5},"files":{"units":473,"settle_ms":268,"sweep":{"fps":59.5,"over_16ms":0,"raster_ms_p99":9.33,"total_ms_p99":10.09}},"expand":{"units":244,"over_33ms":0,"sweep_fps":59.4},"timelapse":{"births":1648,"git_ms":78,"steps":157,"growth":{"over_33ms":0,"total_ms_max":29.64,"raster_ms_p99":22.36,"step_build_us":{"p50":965,"p90":1704,"max":2272},"fps":59.94},"reveal":{"over_33ms":0,"mask_us":{"p50":39,"p90":62,"max":102},"fps":59.75}},"ok":true}
{"bench":"code_graph_lod","rings":"all","viewport":{"w":2088,"h":1625,"dpr":1.0},"refresh_hz":59.962,"folders":{"units":82,"settle_ms":21,"sweep_fps":59.5},"files":{"units":473,"settle_ms":267,"sweep":{"fps":59.5,"over_16ms":0,"raster_ms_p99":8.96,"total_ms_p99":9.71}},"expand":{"units":244,"over_33ms":0,"sweep_fps":59.5},"timelapse":{"births":1648,"git_ms":78,"steps":157,"growth":{"over_33ms":5,"total_ms_max":39.62,"raster_ms_p99":24.18,"step_build_us":{"p50":977,"p90":1759,"max":2675},"fps":59.43},"reveal":{"over_33ms":0,"mask_us":{"p50":41,"p90":64,"max":83},"fps":59.75}},"ok":false}
{"bench":"code_graph_lod","rings":"all","viewport":{"w":2088,"h":1625,"dpr":1.0},"refresh_hz":59.962,"folders":{"units":82,"settle_ms":22,"sweep_fps":59.5},"files":{"units":473,"settle_ms":266,"sweep":{"fps":59.4,"over_16ms":0,"raster_ms_p99":9.2,"total_ms_p99":9.91}},"expand":{"units":244,"over_33ms":0,"sweep_fps":59.5},"timelapse":{"births":1648,"git_ms":76,"steps":157,"growth":{"over_33ms":0,"total_ms_max":27.81,"raster_ms_p99":21.4,"step_build_us":{"p50":1002,"p90":1811,"max":2087},"fps":59.81},"reveal":{"over_33ms":0,"mask_us":{"p50":40,"p90":67,"max":99},"fps":59.81}},"ok":true}
```

**`dart run tool/graph_lod_stats.dart --blast`** (§13, punto 3), lo
stesso giorno, in JIT:

| Progetto | File di codice Dart | Ciclo più grande | Transitivi p50 · p90 | Entro 2 p50 · p90 · max | < 5 · 5–29 · ≥ 30 | Indice | Tutti i raggi | Raggio più lento |
|---|---|---|---|---|---|---|---|---|
| BrainiacPlus (worktree, `39a39ff`) | 457 | 55 | 63 · 121 | 8 · 29 · 124 | 161 · 254 · 42 | 0,42 ms | 0,6 ms | 5 µs |
| lumenbistro | 244 | 16 | 20 · 32 | 3 · 13 · 91 | 151 · 85 · 8 | 0,15 ms | 0,54 ms | 2 µs |
| bp | 212 | 1 | 5 · 15 | 2 · 10 · 64 | 145 · 62 · 5 | 0,12 ms | 0,19 ms | 8 µs |
| verdeurbano | 554 | 108 | 120 · 127 | 5 · 21 · 241 | 259 · 265 · 30 | 0,40 ms | 0,48 ms | 4 µs |
| rete7 | 6 | 1 | 3 · 4 | 2 · 4 · 4 | 6 · 0 · 0 | 0,01 ms | < 0,1 ms | < 1 µs |

I quattro progetti dell'utente danno gli stessi numeri di §1.4.
BrainiacPlus è cresciuto di 21 file di codice durante la F4 (436 → 457):
ciclo 50 → 55, file con «impatto alto» 39 → 42 (9%). La soglia di 30
resta sopra il p90 di ogni progetto.

**Budget di §9**:

| Passo | Budget | Misurato | Dove |
|---|---|---|---|
| `migrateFileIds`, 200 esecuzioni × 20 file | ≤ 5 ms | 6,3 ms mediana a caldo, 28,9 ms la prima chiamata (debug JIT); AOT non misurato | scratch del commit 35; **sopra il budget**, §15.4 |
| `RunTouches.of`, 200 × 20 | ≤ 3 ms | 1,2 ms mediana | commit 15 |
| `ProjectRunOverlay.build`, 1.000 file e 4.000 tocchi | ≤ 2 ms | 0,9 ms mediana | commit 18 |
| `BlastIndex.of` | ≤ 5 ms per 1.000 file | ≤ 0,42 ms (457 file) | sopra |
| Un raggio | ≤ 0,5 ms | ≤ 8 µs | sopra |
| Segni in pittura | ≤ 0,3 ms per frame, ≤ 10 chiamate in più | ≤ 10 `drawRawPoints` in più (test del commit 23); il tempo per frame non è isolato, lo sweep tutto segnato resta a 59,4–59,5 fps con raster p99 ≤ 9,3 ms | bench |
| Sweep File con segni | ≥ 55 fps, `over_16ms` ≤ 3 | 59,5 fps, 0 | bench |
| Passo di crescita | ≤ 5 ms di build, nessun frame > 33 ms | 1,0 ms mediano, 2,7 ms max; frame > 33 ms 0 · 5 · 0 | bench |
| Passo di rivelazione | ≤ 0,5 ms per la maschera | 39–41 µs mediana, 102 µs max | bench |
| `GraphTimeline` su 2.000 chiavi | budget di §9 | 1,25 ms per costruirla, `unbornMask` 0,018 ms (AOT) | commit 27 |
| Nascite git | timeout 10 s, atteso ≤ 0,4 s | 23 ms (lumenbistro, 854 file) – 60 ms (verdeurbano, 1.896); 76–78 ms su questo repo | commit 30, bench |
| `render()` con tutte le serie | ≤ 2 ms, ≤ 96 KB | con l'opt-in e 25 progetti (20 nomi + `other` + `none`): 0,38 ms, 46,4 KB, 640 campioni; senza: 33,6 KB, 464 campioni (debug JIT) | scratch del commit 35 |
| `onTool` per chiamata | ≤ 20 µs | ~1 µs (debug JIT) | commit 4 |
| Query Prometheus | timeout 2 s | 35 ms (commit 32), 7,6 ms la query per progetto (commit 34) | Prometheus vero, solo GET |

### 15.2 Sui dati veri (sola lettura)

- **`~/.brainiac`** (l'app installata, 7 esecuzioni), su una copia:
  migrazione → 6 nodi assoluti sotto rete7, nessun relativo, backup
  identico all'originale, una seconda lettura non riscrive (14); 10 tocchi
  su 10 sotto rete7 da 3 esecuzioni (15); 6 file, nessuno `gone`, ✓ su
  `game_screen.dart` e `widget_test.dart`, ⏻ sugli altri quattro (18);
  18 nodi datati in 7 momenti, 🌱 attivo (27, 29).
- **rete7 ai suoi default** («Per area», test nascosti): 5 file con
  l'anello sulla mappa e nessun file dipinto come rotto, anelli e glifi
  leggibili anche nelle copie per deuteranopia (24); la crescita accende i
  file alle 3 esecuzioni senza git (31); a 800×600, con i font veri,
  l'intestazione «◯ 6 FILE SCRITTI DA AGENTI» sta intera (34).
- **lumenbistro**: nessun segno e «Esecuzioni sui file» spento col motivo
  (24); 854 nascite su 854 file tracciati (30); crescita «solo git:
  nessuna esecuzione ha scritto qui» (31).
- **verdeurbano**: «impatto alto» nell'editor, in ambra (20).
- **Prometheus** (`127.0.0.1:9090`): le espressioni dei pannelli (9) e le
  query dello storico (32–34) rispondono `success`. L'app che gira è una
  build di prima della F4: espone solo `build_info`, `queue_depth`,
  `failover_active`, `backend_up`, nessuna serie di progetto. Per questo
  la query per rete7 risponde un vettore vuoto e il tooltip dice
  «nessuna esecuzione contata su rete7».
- Le PNG con i font veri (DejaVu Sans Mono, Roboto, Lucide) di ogni commit
  visibile sono state controllate a 460×380, 800×600, 1280×720 e
  1366×768. Restano solo in locale: mostrano i prompt veri dell'utente.

### 15.3 Scostamenti dal piano

Ogni commit li elenca nel suo messaggio. Quelli che cambiano il disegno:

- **Registro** (2, 7, 8): `labels:` e `series:` si combinano; i gauge con
  valori aperti (`queue_depth`, `backend_up`, `failover_active`,
  `build_info`) non partono a 0, perché `backend_up` a 0 vorrebbe dire
  «giù». Con l'opt-in spento le serie `project_*` non compaiono affatto
  nello scrape, nemmeno HELP e TYPE. Un nome di progetto che diventa
  `other`, `none` o vuoto vale `other`.
- **Contenitore** (3): il nodo del padre di un team tiene i token del team
  nei suoi props per la vista; contatori e ledger lo saltano.
- **Energia** (6): letta e arrotondata a 0,01 Wh dove si legge, così nodo,
  ledger e Prometheus coincidono; NaN, infinito o negativo = nessuna
  lettura.
- **Tempi** (11, 18): «l'ultima» è per fine, ma la lista di Agent Runs
  resta ordinata per inizio, perché ogni riga dice quando è partita.
  `SourceGraph.scannedAt` si timbra all'inizio della lettura, non alla
  fine: così un file creato durante la scansione non risulta mai «non c'è
  più».
- **Raggio** (17): il metodo d'istanza è `radiusOf`, perché `of` è già il
  costruttore memoizzato statico.
- **Query** (24, 26): `run:*` e `verdict:` sono arrivati al commit 24,
  perché i test dell'intestazione e della legenda ne avevano bisogno;
  «Filtra» e i gruppi li leggono dal 26.
- **Intestazione del grafo del codice** (24, 31): 🌱 sta prima di ⚙ come
  nella memoria, non fra il titolo e «◯ N FILE SCRITTI DA AGENTI». I
  conteggi e il badge di graphify si spostano accanto al titolo e cedono
  per primi.
- **Time-lapse del codice** (31): i passi seguono la mappa com'è mostrata
  (`excludedFiles`), ma se 🌱 può partire si giudica su tutto il progetto:
  su lumenbistro il codice visibile arriva in soli 8 momenti di git.
  `forceWarm` riparte a freddo solo quando nessuna chiave ha una
  posizione.
- **PR 4.6** costruita subito (vedi sopra). La riga sta sotto
  l'intestazione di Agent Runs, che non è stata rinominata. Lo storico di
  un progetto (34) dice solo le esecuzioni: le serie di progetto non
  hanno il verdetto, quindi niente «fallite» né «bloccate». Nel tooltip
  il pallino è detto a parole («Prometheus risponde»), perché un tooltip
  è solo testo.
- **Nomi delle metriche** rispetto al piano (§5 F4 di
  `2026-10-10-graph-observability-design.md`, aggiornato con questo
  commit): `tool_executions_total{tool,result}` (era `tool_calls_total{tool,ok}`),
  `knowledge_edges_total{source_type,target_type,relation}` (era
  `graph_edges_total{source_kind,target_kind,relation}`),
  `run_energy_joules_total{source}` (era `run_energy_wh_total`; unità di
  base, i pannelli dividono per 3600), più `knowledge_nodes`,
  `knowledge_runs_pruned_total` e `project_energy_joules_total`.

### 15.4 Aperto

- **Niente è stato provato su una build in esecuzione.** L'app
  installata non è stata riavviata, e §13 punti 4 e 6 (lo scrape subito
  dopo l'avvio, un'esecuzione vera su rete7 con una seconda istanza)
  restano da fare. Al primo avvio di una build con la F4, `~/.brainiac` si
  migra e lascia `knowledge_graph.json.pre-f4`.
- **Grafana**: il JSON aggiornato è nel repo. La copia in
  `~/ai/monitoring/grafana/dashboards/` la fa l'utente (§11, domanda 3);
  fino ad allora, e fino a una build nuova, i quattro pannelli sono vuoti.
- **Crescita del time-lapse a 2088×1625**: 5 frame oltre i 33 ms in uno
  dei tre run, limitati dal raster. Da rimisurare a macchina ferma prima
  di cercare una causa nel codice.
- **`migrateFileIds`** supera i 5 ms in debug JIT sul caso sintetico
  (200 × 20, 10 basi); la memoria vera ha 18 nodi. Va misurata in AOT.
- **Rosso per cause esterne**: «Per verdetto» (memoria) e «Per esecuzione»
  (codice) dipingono di rosso anche le esecuzioni ⏻ (motore AI, app
  chiusa), contro §0. Serve un gruppo neutro.
- **Comandi di un Piano**: sono ancora registrati come `ran` e il
  dettaglio li mostra fra i «COMANDI ESEGUITI».
- `observeRun` cattura con `catch (_)` anche l'`AssertionError` del
  registro: in un'app debug un'anomalia salta in silenzio gli incrementi
  restanti di quell'esecuzione.
- `runNeedsAttention` («Da guardare») segnala anche le esecuzioni
  bloccate o annullate, perché guarda l'esito `stopped`.
- Un'esecuzione in chat fallita resta con `iterations: 0` accanto a
  `steps`. I compiti in background annullati o interrotti dal motore
  perdono i token.
- L'elenco del server MCP ordina ancora per inizio; il campo `at` del
  ledger è un'ora locale senza fuso.
- Due nodi file con lo stesso `path` relativo in cartelle diverse hanno la
  stessa etichetta nella memoria.
- Il time-lapse della memoria riparte ancora a freddo quando un passo
  porta più di metà delle chiavi: `forceWarm` non arriva a
  `KnowledgeGraphView`. Il pulsante 🌱 è duplicato (~60 righe) fra le due
  schermate.
- Lo storico di un progetto sta nel tooltip dell'intestazione, quindi
  manca dove l'intestazione non c'è: sotto i 700 px, o per un progetto le
  cui esecuzioni la memoria ha già potato tutte.
- Già prima della F4: l'intestazione di `HudPanel` va in overflow di 32 px
  a 95 px di larghezza. A 1366×768 il pannello del codice taglia il path
  dell'editor. Il test `background_agents_recording_test` è instabile
  sotto carico.
- Le domande di §11 restano dell'utente, con i loro default; la 4 è stata
  decisa diversamente (PR 4.6 costruita, dormiente).
