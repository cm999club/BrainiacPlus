# Collegamento GitHub — design

Data: 2026-11-05. Domanda dell'utente, davanti allo screenshot della chat
`ferrostudio_roma`: «dovremmo creare un'app su GitHub per automatizzare e
gestire tutto questo? esiste una GitHub API key? o ognuno con il suo GitHub
si deve connettere tramite BrainiacPlus? come facciamo?». Poi: «è una
domanda a livello architetturale», e «Sì, scrivi la spec».

Il bug del Coordinatore visto nello stesso screenshot («Finito senza
cambiare nessun file» sotto un commit vero) è già corretto e pushato
(`fix/agent-status-shell-runs`, main `d50c9fbf`): qui non se ne parla più.

## 1. Perché

Nella chat `ferrostudio_roma` (4 novembre, 20:05) l'utente chiede «fai il
commit su github». L'agente Azioni:

1. legge `git remote -v`: vuoto;
2. fa un commit locale (`a0a8cb0`, 18 file, +3103 righe) con l'identità
   inventata `BrainiacPlus <brainiacplus@local>`, mentre la macchina ha
   `user.name = cm999club` nella configurazione globale;
3. si ferma e chiede all'utente l'URL di un repo, oppure «se hai il CLI `gh`
   autenticato sulla macchina».

Sulla macchina `gh` c'è già, è autenticato (`cm999club`, token nel
keyring), e `git` lo usa già come credential helper per `https://github.com`
(`!/usr/bin/gh auth git-credential` nella configurazione globale). L'agente
aveva tutto per finire il lavoro e non lo sapeva. Non manca un'integrazione:
manca **sapere** che c'è, e un modo sicuro e confermato per usarla.

## 2. La decisione: niente GitHub App

| Strada | Cosa è | Perché no (o non ora) |
|---|---|---|
| GitHub App | Un'app registrata su GitHub, installata su account e repo, con chiave privata e webhook | Pensata per un servizio multi-utente con un server pubblico che riceve webhook. BrainiacPlus è locale, per una persona, e solo loopback per scelta: un endpoint pubblico va contro quella scelta. La chiave privata sarebbe un segreto in più da custodire. |
| Personal Access Token | La «API key» di GitHub: l'utente la crea su github.com e la incolla | Funziona, ma il rinnovo e la scadenza restano a mano, e il token finirebbe nel file delle impostazioni: `flutter_secure_storage` è in uscita (Debito noto), e `githubAccessToken` è già stato ritirato. |
| OAuth device flow | Come `gh auth login`: un codice sullo schermo, l'utente lo approva nel browser | La strada giusta **dove `gh` non c'è** (Android, un'altra macchina). Richiede di registrare una OAuth App (il `client_id` è pubblico, il device flow non usa il secret) e di decidere dove tenere il token. Non in programma: il telefono chiede al desktop (§4.9). |
| **`gh` delegato** | BrainiacPlus chiama `gh` e lascia a lui token, keyring, rinnovo | **Scelta per la fase 1.** Nessun segreto passa dall'app; è lo stesso schema di NotebookLM con `nlm` (l'accesso si rinnova nel terminale, l'app lo legge). È anche ciò che il piano della plancia, fase 2, ha già deciso per il widget GitHub. |

**Ognuno usa il proprio GitHub.** Mai un token condiviso dentro l'app o nel
repo: chiunque lo avesse agirebbe come l'utente, e una fuga varrebbe per
tutti. Su ogni macchina l'account è quello di `gh auth login` di chi la usa.

## 3. Obiettivi, non obiettivi

Obiettivi
- L'agente sa, prima di cominciare, se GitHub è collegato, con quale
  account, e se il progetto ha già un repo.
- «Pubblica su GitHub» e «push» si fanno dalla chat con **una conferma**, che
  dice account, nome del repo, visibilità, branch e quanti commit escono.
- Nessuna pubblicazione parte da una run non presidiata (coda in background,
  automazioni): lì viene rifiutata, con il motivo.
- I commit dell'agente dicono chi li ha scritti: autore BrainiacPlus con
  motore e modello, committer l'utente (§4.6).
- Prima del primo push, un controllo sui segreti tracciati.
- Fase 1b: l'agente apre PR, sempre con conferma.

Non obiettivi
- Webhook, eventi in tempo reale: lo stato si legge a richiesta o a
  intervalli, come fa già il piano del widget.
- Gestire più account GitHub dall'app: vale l'account attivo di `gh`.
- Repo sotto un'organizzazione: `publish` crea sempre sotto l'account
  personale attivo (decisione dell'utente, §8).
- Un token GitHub sul telefono: il telefono chiede al desktop (§4.9).
- Issue e release dall'agente.

## 4. Architettura

### 4.1 Un client `gh` solo, letture e scritture separate

Il piano della plancia, fase 2 (`docs/superpowers/plans/2026-10-27-dashboard-board-phase2.md`,
Task 22 e 23), definisce `GhClient`, `runGhProcess`, `parseGhAuthStatus`,
`isGithubRepoName`, `parseGithubRepo` e `projectRepoProvider`. Non sono
ancora nel codice. Questa spec li **riusa senza cambiarne le firme** e ne
sposta solo la casa, perché li usano due aree (plancia e agente):

- `lib/core/services/github/gh_process.dart` — `runGhProcess`,
  `kGhEnvironment`, `GhRunner` (argomenti in lista, mai shell, stdin chiuso,
  `GH_PROMPT_DISABLED=1`, kill al timeout);
- `lib/core/services/github/gh_client.dart` — `GhClient` in **sola
  lettura**, come nel piano;
- `lib/core/services/github/project_repo.dart` — dal progetto al suo repo,
  solo quando il progetto è la radice del proprio git;
- `lib/core/services/github/gh_publisher.dart` — **nuovo**, le sole
  scritture (§4.3).

Chi costruisce per primo (questa spec o il Task 22) crea i file in
`lib/core/services/github/`; il piano della plancia va aggiornato di
conseguenza (cambia solo il percorso).

Le regole del piano valgono anche qui: mai `gh auth token`, mai `-t` o
`--show-token`; mai tenere, mostrare o scrivere nei log l'output grezzo di
`gh auth status` o un URL di remote (può contenere un token).

### 4.2 Cosa sa l'agente: il blocco GITHUB

All'avvio di una run su un progetto, il runner riceve un blocco breve,
costruito da `GhAuth` e `projectRepoProvider` (entrambi in cache: niente
`gh` dentro la composizione del prompt):

```
GITHUB
- Account: cm999club (gh, attivo). / GitHub non collegato: `gh auth login` nel terminale.
- Questo progetto: nessun remote origin. / Repo: cm999club/ferrostudio-roma.
- Per pubblicare o fare push usa il tool github (chiede conferma all'utente).
```

Non va in `projectAssistantContext`: quella funzione compone ciò che
l'utente ha scritto (descrizione, regole, memoria…) e la usa anche il server
MCP per assistenti esterni. Il blocco GITHUB è uno stato della macchina, e si
aggiunge accanto, nel runner, come la mappa del codice.

### 4.3 Il tool `github` dell'agente

Un tool tipizzato invece di lasciare al modello la riga di `gh`: il 27B
locale compone male comandi lunghi con flag, e un tool permette una
conferma strutturata e argomenti in lista (niente shell, niente injection).

```json
{"tool":"github","action":"status"}
{"tool":"github","action":"publish","name":"ferrostudio-roma","visibility":"private"}
{"tool":"github","action":"push"}
```

- `status` — lettura: account, repo del progetto, branch, commit non
  pushati. Classe `retrieval`.
- `publish` — crea il repo sotto l'account attivo e fa il primo push:
  `gh repo create <name> --private|--public --source <root> --remote origin --push`.
  Solo se il progetto non ha già `origin`. Nome validato con
  `isGithubRepoName` (senza owner: lo mette `gh`). Visibilità di default
  **privata**: pubblica solo se l'utente l'ha detto nella richiesta.
- `push` — `git -C <root> push -u origin <branch corrente>`. Mai `--force`
  (CommandGuard lo blocca comunque).
- `pr` (fase 1b) — `gh pr create --title <t> --body <b> --base <default>`
  dal branch corrente, già pushato. Stessa capacità e stessa conferma, che
  mostra titolo, branch e base.

`publish` crea sempre sotto l'account personale attivo: nessun owner nel
nome, nessuna scelta di organizzazione.

`GhPublisher` esegue le due scritture; il tool vive in
`agent_tool_executor.dart` come gli altri. `ToolType.github` entra in
`capabilityOf` (la classificazione è totale per costruzione).

### 4.4 Nuova capacità: `publication`

`CapabilityClass.publication` — «esce dalla macchina verso un terzo, a nome
dell'utente». È diversa da `network` (che legge) e da `shellExecution`: il
suo effetto è pubblico, resta, e non si annulla con «Annulla».

- `github publish` e `github push` sono `publication`; `github status` è
  `retrieval`.
- `capabilityOfCall` riconosce anche i comandi `run` che pubblicano, come fa
  già con `sudo`/`pkexec`: una funzione pura
  `publishesOutward(String command)` per `git push`, `gh repo create`,
  `gh pr create|merge`, `gh release create`, `gh api` con metodo diverso da
  GET. Così un modello che scrive la riga a mano passa dalla stessa porta.

### 4.5 La conferma

Riusa il seam che esiste: `ConfirmRiskyCommand` in `AgentToolExecutor`.

- **Run presidiata** (chat): il dialogo chiede conferma con un motivo che
  dice i fatti, per esempio «Pubblica su GitHub come **cm999club**: nuovo
  repo **privato** `ferrostudio-roma`, branch `master`, 2 commit». «No» torna
  all'agente come «L'utente ha rifiutato», e l'agente non riprova.
- **Run non presidiata** (coda in background, automazioni, team): rifiutata
  prima di partire, come `privilegedAction`. Il mandato di una run può
  restringere, mai allargare: una pubblicazione non presidiata non si
  sblocca da un'automazione.
- Rizzo Flow può solo aggiungere cautela: non può togliere questa conferma.

### 4.6 Firma dei commit

L'agente ha scritto `git -c user.name="BrainiacPlus" -c user.email="brainiacplus@local" commit`:
un'identità inventata, uguale per ogni motore, e scelta dal modello.
Decisione dell'utente (2026-11-05): l'autore dei commit dell'agente è
**BrainiacPlus, con il motore e il modello che li hanno scritti**; il
committer resta l'utente.

```
Author: BrainiacPlus (llamacpp · qwen3.8-27b) <brainiacplus@local>
Commit: cm999club <205992887+cm999club@users.noreply.github.com>
```

- **Lo mette l'app, non il modello.** Ogni comando `run` dell'agente parte
  con `GIT_AUTHOR_NAME="BrainiacPlus (<motore> · <modello>)"` e
  `GIT_AUTHOR_EMAIL=brainiacplus@local` nell'ambiente. Qualunque `git
  commit` (scritto a mano, dentro uno script, con `&&`) prende quell'autore;
  il committer viene dalla configurazione git dell'utente. Il motore è l'id
  del preset (`ollama`, `ds4`, `llamacpp`, `custom`), il modello quello
  della chiamata che ha chiesto il comando, come lo registra
  `InferenceActivity`: dopo un failover cambia anche la firma.
- Il prompt dell'agente dice: non passare `-c user.name` / `-c user.email`
  né `--author`. Se lo fa lo stesso, l'autore dall'ambiente vince comunque
  su `-c user.*` (provato il 2026-11-05 con git: autore dall'ambiente,
  committer da `-c`); ma `-c user.*` cambierebbe il committer e `--author`
  l'autore. La conferma di `push` segnala i commit in uscita il cui autore
  o committer non è quello atteso.
- Conseguenza su GitHub, accettata dall'utente: `brainiacplus@local` non è
  un account, quindi l'autore appare non collegato e quei commit non
  entrano nel grafico dei contributi; il committer `cm999club` è collegato.
- Se `user.email` non è configurato, `publish` si ferma e lo dice, invece
  di inventare un committer.
- **Commit fatti prima di questa regola** (come `a0a8cb0` in
  `ferrostudio_roma`, autore `BrainiacPlus <brainiacplus@local>` senza
  motore né modello): la conferma di `publish`/`push` li elenca e offre di
  riscriverne l'autore nella forma completa, **solo per commit non ancora
  pushati**. Motore e modello vengono dalla run della chat che li ha fatti
  (le statistiche del messaggio tengono il modello); dove non si sa,
  «motore non registrato». La riscrittura parte solo con il sì
  dell'utente in quella conferma.

### 4.7 Segreti prima del primo push

`publish` legge `git ls-files` e rifiuta se è tracciato un file che
corrisponde a `.env`, `.env.*` (tranne `.env.example`), `*.key`, `*.pem`,
`key.properties`, `id_rsa*`. Il messaggio dice quali file e come toglierli
dal tracciamento. Esempio vero: il `.gitignore` di `ferrostudio_roma`
(template Vite) ignora `*.local` ma non `.env`.

### 4.8 Lo stato in Impostazioni

Una sezione «GitHub» nella pagina Collegamenti (`features/connections/`),
sullo stesso modello dello stato di `nlm` in Impostazioni → Ricerca:

- `gh` non installato → «Installa (apt)» come fa il wizard (`gh`);
- non autenticato → il comando `gh auth login` da copiare o da aprire nel
  terminale integrato; l'app non fa il login da sé;
- autenticato → l'account attivo, e quanti account conosce `gh`.

Mai il token, mai l'output grezzo.

### 4.9 Fase 2: il telefono chiede al desktop

Decisione dell'utente (2026-11-05): il telefono **non** si collega a GitHub
e non tiene token. Una richiesta di pubblicazione dal telefono viaggia sul
device link (`:9465`, solo TLS, token per dispositivo) fino al desktop, che
pubblica con il suo `gh`. La conferma della §4.5 appare **sul telefono** che
ha chiesto: la persona che conferma è quella che ha fatto la richiesta.
Desktop spento o `gh` non collegato: il telefono lo dice, non ripiega su
altro.

L'OAuth device flow resta un'opzione per una macchina desktop senza `gh`;
non è in programma.

## 5. Sicurezza, in breve

- Nessun token passa dall'app (fase 1); nessun segreto nuovo.
- Argomenti in lista, nome repo validato, `--force` mai.
- Ogni pubblicazione: confermata da una persona, oppure rifiutata.
- Repo privato di default; segreti tracciati bloccano il primo push.
- Tutto resta loopback: niente server, niente webhook.

## 6. Test

- `gh_publisher_test.dart`, con un `GhRunner` che registra: argomenti esatti
  di `publish` (privato, pubblico) e di `push`; nessun `--force`; nessun
  flag di token; un nome non valido non arriva mai a `gh`; `publish` con
  `origin` già presente rifiuta.
- `publishes_outward_test.dart`: `git push`, `git push origin main`,
  `cd x && git push`, `gh repo create`, `gh pr create`, `gh api -X POST`
  sono pubblicazioni; `git status`, `git log`, `gh pr list`, `gh api repos/o/r`
  no.
- `execution_policy_test.dart`: `ToolType.github` classificato per azione;
  una run non presidiata con `publication` è rifiutata prima di partire.
- `agent_tool_executor_test.dart`: conferma chiesta con account, repo,
  visibilità e numero di commit; «No» → risultato rifiutato; commit con
  autore `brainiacplus@local` citati nel motivo.
- Firma: ogni `run` dell'agente porta `GIT_AUTHOR_NAME` con motore e
  modello e `GIT_AUTHOR_EMAIL=brainiacplus@local`; il committer non viene
  toccato; dopo un failover la firma cambia modello. In un repo temporaneo,
  un `git commit` vero ha l'autore atteso e il committer della
  configurazione del test.
- Commit vecchi: la conferma elenca solo quelli non pushati con autore
  `brainiacplus@local` senza motore; senza il sì nessuna riscrittura.
- `pr`: argomenti esatti, conferma con titolo, branch e base.
- Controllo segreti: `.env` tracciato blocca, `.env.example` no.
- Blocco GITHUB: tre stati (non installato, non autenticato, autenticato con
  e senza repo); nessun URL di remote nel testo.
- Nessun test raggiunge `gh`, `git` remoto o GitHub (regola del piano).

Prova dal vivo, solo su richiesta e su un repo di prova privato:
`GITHUB_LIVE=1 flutter test test/live/github_live_check_test.dart`
(crea, pusha, poi l'utente cancella il repo dal sito: la cancellazione non
la fa l'app).

## 7. Ordine

1. `lib/core/services/github/`: `gh_process`, `GhClient` (lettura),
   `project_repo` — i Task 22 e 23 del piano della plancia, nel percorso
   nuovo.
2. Blocco GITHUB nel runner + firma dei commit (ambiente di `run`, regola
   nel prompt).
3. `CapabilityClass.publication` + `publishesOutward` + rifiuto non
   presidiato.
4. `GhPublisher` + tool `github` (`status`, `publish`, `push`) + conferma +
   controllo segreti + riscrittura dei commit vecchi.
5. Sezione GitHub in Collegamenti.
6. Mappa in `.claude/CLAUDE.md` (una riga «GitHub»), prova dal vivo.
7. Fase 1b: `github pr`.
8. Fase 2: richiesta dal telefono via device link (con la roadmap mobile).

Un branch per passo, gate verdi a ogni passo.

## 8. Decisioni dell'utente (2026-11-05)

1. **PR**: sì, in fase 1b, sempre con conferma.
2. **Firma dei commit**: autore `BrainiacPlus (<motore> · <modello>)
   <brainiacplus@local>`, committer l'utente; i commit vecchi non pushati
   si riscrivono in quella forma solo con il sì nella conferma (§4.6).
3. **Telefono**: chiede al desktop collegato, nessun token sul telefono
   (§4.9).
4. **Owner**: sempre l'account personale attivo di `gh`.

## 9. Esito

### 2026-11-06 — passi 1–4 (su main con `c9f468c0`, 2026-11-09)

Fatto:
- **Passo 1.** `lib/core/services/github/`: `gh_process.dart`,
  `gh_client.dart` (le firme del Task 22 della plancia, più
  `ghAuthProvider`), `project_repo.dart`. Due differenze dal Task 23:
  git gira con liste di argomenti (`readProjectRepo`,
  `projectRepoGitProvider`), non con la riga di shell della coda delle
  card; e `projectRepoProvider` dà un `ProjectRepo` (`isGitRoot`,
  `hasOrigin`, `repo`), perché l'agente deve sapere se c'è un `origin`
  anche fuori da GitHub. Il piano della plancia lo dice ai Task 22 e 23.
- **Passo 2.** Il blocco GITHUB (`services/github_context.dart`) chiude il
  prompt di una run della **chat** in un progetto; l'account viene da
  `ghAuthProvider` (in cache, riletto se nessuno è collegato), il repo da
  due git locali a ogni run. Ogni `run` dell'agente parte con
  `GIT_AUTHOR_NAME="BrainiacPlus (<motore> · <modello>)"` e
  `GIT_AUTHOR_EMAIL=brainiacplus@local` (`agent_git_identity.dart`): il
  motore è il preset dell'URL che ha servito l'ultima chiamata, il modello
  quello servito (`OllamaService.lastBackendUrl`/`lastModel`), così un
  failover cambia la firma. La regola nel prompt sta col protocollo.
  Provato con commit veri in un repo temporaneo: autore dall'app anche con
  `-c user.*`, committer dalla configurazione.
- **Passo 3.** `CapabilityClass.publication` e `publishesOutward` (in
  `command_guard.dart`, accanto a `escalatesPrivilege`). Un `run` che
  pubblica chiede conferma in chat; non presidiato, il mandato lo rifiuta.
- **Passo 4.** `GhPublisher` (`gh_publisher.dart`) e lo strumento
  `github` (`status`, `publish`, `push`), offerto solo dalla chat in un
  progetto (`forRun(github: true)`). La conferma dice account, repo,
  visibilità, branch, numero di commit, i commit con l'autore vecchio e gli
  autori o committer inattesi. Controllo dei segreti tracciati e di
  `user.email` prima del primo push.

Diverso dalla spec:
- **Niente blocco GITHUB in background**: i test della coda girano col
  clock finto e un processo vero non finirebbe mai; e una run in coda non
  può pubblicare comunque. Sotto `flutter test` i provider dell'app non
  lanciano né `gh` né `git` (`ghClientProvider`, `projectRepoGitProvider`).
- **La riscrittura dei commit vecchi non c'è.** La conferma è un sì/no
  (`ConfirmRiskyCommand`): li elenca e dice che escono così. Offrire la
  riscrittura chiede una conferma con due scelte.
- `publishesOutward` non vede gli alias salvati nella configurazione git e
  i comandi costruiti dalla shell (`eval "$X"`), come la guardia del push.
  Nemmeno le altre vie di git trovate nella revisione di 7a8aa9c6 (P5):
  alias in catena, da `--config-env`, da `GIT_CONFIG_*` o salvati con `git
  config`, `git-push` chiamato da solo, `find -exec`. Restano fuori di
  proposito: nel sandbox del `run` (B1c) l'agente non ha le credenziali di
  gh e git, quindi `git push` non parte, e si pubblica solo dalla card
  (scelta dell'utente, 2026-11-24). La guardia resta una difesa in più per
  quando il sandbox è spento, con regole precise solo per gh.

Provato dal vivo il 2026-11-10: vedi sotto.

### 2026-11-07 — passo 5 (su main con `c9f468c0`, 2026-11-09)

La pagina «Connessioni» ha una sezione GITHUB
(`features/connections/github_connection_card.dart`), letta da
`ghAuthProvider`: `gh` mancante → «Installa (apt)» (conferma, poi
`PackageService.installPackages(['gh'])` via polkit, e si richiede a `gh`
com'è andata) e il comando da copiare; non collegato → `gh auth login` da
copiare; collegato → l'account attivo e, con più account, come cambiarlo
(`gh auth switch`). «Ricontrolla» rilegge (lo stesso provider del blocco
GITHUB, che quindi si aggiorna). Mai il token né l'output grezzo.

Diverso dalla spec: il comando non si apre nel terminale integrato, si
copia; l'app non ha ancora un modo per aprire il terminale con un comando.

### 2026-11-10 — passo 6, prova dal vivo

`GITHUB_LIVE=1 flutter test test/live/github_live_check_test.dart`,
verde in 9 s, col `gh` e il `git` veri della workstation (account
`cm999club`). Lo strumento `github` dell'agente, con la conferma che
risponde sì, su un progetto temporaneo:
- `.env` tracciato: `publish` rifiutato prima di chiamare `gh`, e la
  ragione non nomina `.env.example`;
- `publish`: la conferma dice account, «privato», nome, `branch main`,
  `2 commit`, e niente autore vecchio né inattesi; `gh repo create …
  --private --source … --push` crea il repo, GitHub lo dà `isPrivate`, e
  l'app rilegge `origin` come `cm999club/<nome>` (nell'esito nessun URL);
- su GitHub i tre commit hanno autore
  `BrainiacPlus (llamacpp · qwen3.8-27b) <brainiacplus@local>`, messo
  dall'ambiente di `run` come fa la chat, e committer l'utente;
- `push` di un commit nuovo: conferma con repo, branch e `1 commit`;
- un secondo `push` («Niente da pushare») e un secondo `publish` («già un
  remote origin») sono rifiutati senza chiedere né chiamare `gh`.

Il repo di prova (`cm999club/brainiacplus-live-check-20261110074706`,
privato) resta su GitHub: lo cancella l'utente, l'app non ha lo scope
`delete_repo` e non lo chiede.

Non provato dal vivo: la conferma come card nella chat dell'app (qui la dà
il test) e la riga dell'agente vero che sceglie lo strumento.

Restano i passi 7 (`pr`) e 8 (telefono).
