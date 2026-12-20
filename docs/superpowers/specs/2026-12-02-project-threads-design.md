# Progetti con coordinatore e thread — design

Data: 2026-12-02 · Stato: fase 1 fatta (PR #31), fase 2 in revisione

## Perché

Oggi la persona lavora su BrainiacPlus con i progetti di Claude: sceglie un
progetto, parla con un **coordinatore** e il coordinatore apre un **thread**
per ogni lavoro. Ogni thread ha il suo agente, il suo stato (lavora · serve
te · da rivedere · fatto · fallito), i suoi risultati (file, link) e, per il
codice, il suo ramo e la sua PR. La persona vuole la stessa struttura dentro
l'app: si sceglie il progetto, e il progetto crea e governa i thread.

## Come funziona il modello (quello che usiamo adesso)

1. **Un progetto** = una cartella (e i suoi repository) più la memoria del
   progetto.
2. **Il coordinatore** è la conversazione principale del progetto. Non fa lui
   il lavoro lungo: capisce la richiesta, la divide e apre un thread per ogni
   pezzo. Risponde in breve e riassume cosa è successo nei thread.
3. **Un thread** è un lavoro con un obiettivo solo. Ha un agente suo, una
   checklist, uno stato, i risultati allegati e, se tocca codice, un ramo e
   una PR. Il coordinatore gli manda messaggi; la persona può scrivere dentro
   il thread.
4. **Le regole di sicurezza** valgono come oggi: ciò che non si può
   disfare (push, merge, invio fuori) chiede l'ok scritto della persona.

## Cosa c'è già nell'app e come si mappa

| Concetto        | Oggi nell'app                                            | Nei thread                                  |
|-----------------|----------------------------------------------------------|---------------------------------------------|
| Progetto        | cartella del workspace, `.brainiac/`, memoria            | invariato                                   |
| Coordinatore    | chat del progetto (`chat_sessions_store.dart`)           | la chat «Coordinatore» del progetto, con lo strumento `threads` |
| Lavoro          | `BackgroundTask` nella coda seriale (`background_agent_queue.dart`), sottoagenti, team | ogni thread guida una o più `BackgroundTask` (una per giro) |
| Stato           | `TaskStatus` (queued, running, needsInput, completed…)   | `ThreadState` **derivato**, mai salvato due volte |
| Risultati       | `AgentTaskRecord.changed`, `inbox/`, `exports/`          | `ThreadOutput` (file, link, ramo)            |
| Merge/PR        | SafeGit, `GhPublisher`, cronologia (`riserva/*`, `prova/*`) | ramo `thread/<slug>` + «Rivedi e unisci» (fase 5) |
| Telefono        | Hub del progetto, chat, «Affida un compito»              | sezione «Thread» nell'hub, Neon cosmico + Vetro morbido |

La GPU regge una inferenza per volta: i thread **non** girano in parallelo.
Più thread aperti = più lavori in coda seriale, ognuno col suo stato.

## Modello dati (fase 1)

`lib/features/ai_assistant/threads/` (Dart puro salvo lo store):

- `ProjectThread`: `id` (`th_<base36>`), `projectPath`, `title`, `goal`,
  `createdAt`, `updatedAt`, `taskIds` (le `BackgroundTask` del thread, la più
  recente in fondo), `lastTaskStatus` (l'ultimo stato visto, per quando la
  coda ha già sfoltito il compito), `resolution` (`open` · `accepted` ·
  `stopped`), `outputs`, `branch` (facoltativo), `merge` (`none` · `open` ·
  `merged` · `conflict`), `extra` (chiavi sconosciute riscritte com'erano).
- `ThreadState`: `working`, `blocked`, `reviewReady`, `done`, `failed`,
  `stopped`. Lo dice **una funzione sola**, `threadStateOf(thread, task)`:
  - `resolution.accepted` → `done`; `resolution.stopped` → `stopped`;
  - compito `queued`/`running` → `working`; `needsInput` → `blocked`;
  - `completed` → `reviewReady`, ma `failed` se il verdetto è `failed` e
    `blocked` se è `blocked`;
  - `failed`/`interrupted` → `failed`; `cancelled` → `stopped`;
  - nessun compito ancora → `working` (sta per partire).
- `ThreadOutput`: `kind` (`file` · `link` · `branch`), `ref`, `title`.

Lo store sta nella cartella dati dell'app (`project_threads/`, 0700), un file
per progetto, scritto con temporaneo + rinomina; mai in `.brainiac/` del
progetto, dove scrivono gli agenti (lo stato dei thread non si falsifica da
un `run`). Un file che non si legge si mette da parte (`.bad-<ms>`) e non si
scrive sopra.

## Fasi (una PR per fase)

1. **Modello e store dei thread** + regola dello stato + test. *(fatta, PR #31)*
2. **Coordinatore sul PC** *(fatta: `ProjectThreadsController`,
   `projectThreadsProvider` che ascolta la coda, strumento `threads` con
   `list` · `open` · `message` · `accept` · `stop`, offerto solo alla chat
   di un progetto; gli output arrivano nella fase 3)*: la chat del progetto diventa il coordinatore;
   strumento `threads` (`create`, `list`, `message`, `resolve`) che apre un
   thread e accoda il suo compito nella coda seriale; il controller tiene in
   pari `taskIds`/`lastTaskStatus` dagli eventi della coda; gli output
   arrivano da `AgentTaskRecord.changed` e dalle cartelle `exports/`.
3. **Pannello «Thread» sul PC**: lista per stato, dettaglio con checklist
   (i `teamSubtasks`), output, «Accetta», «Ferma», «Riprova», scrivi al thread.
4. **Telefono**: `threads.list`, `threads.get`, `threads.message`,
   `threads.resolve` nella phone API, evento `thread.changed`; nell'Hub del
   progetto la sezione «Thread» con le card in Vetro morbido sul cielo Neon
   cosmico, il pallino di stato (`PhoneStatusDot`) e il foglio del thread.
   Le fixture JSON per Dart e Swift come per il resto del protocollo.
5. **Ramo e merge**: un thread di codice lavora su `thread/<slug>`; «Rivedi e
   unisci» mostra il diff (cronologia del progetto) e fa `merge --no-ff` su
   `main` dopo il clic; una PR su GitHub solo dallo strumento `github`, con
   conferma.

## Domande aperte per la persona

- **Fase 5, isolamento dei rami.** Decisa il 2026-12-03: worktree, ma in
  `~/BrainiacPlus/thread/<progetto>/<thread>` e non in `~/.brainiac/worktrees/`
  (proposta (a) di prima): dentro `run` tutto `~/.brainiac` è in sola lettura,
  e l'agente del thread non potrebbe scrivere nella sua copia. SafeGit lascia
  passare `git worktree` solo per quella cartella (`add -b thread/…`,
  `remove`, `prune`, `list --porcelain`), crea `worktrees/` nella cartella
  git vera prima della copia della configurazione e, dopo `add`, ripunta il
  file `.git` della copia (git ci scrive la cartella comune privata). La
  sandbox di `run` protegge già il file `.git` di un worktree e
  `commondir`/`gitdir` della sua cartella. Un progetto senza git, senza
  commit, senza ramo o in «Prova questa versione» lavora come prima, senza
  copia.
- **Thread senza agente di codice** (progetti creativi): stesso modello, gli
  output sono i file in `exports/` e `inbox/`, niente ramo.
