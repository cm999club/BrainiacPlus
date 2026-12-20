# Variabili del `.env` su GitHub, e una copia cifrata nel repo — design

Data: 2026-11-23. Due domande dell'utente, nella sessione «Chiave API Claude
per progetto»:

1. «potremmo configurare le variabili di ambiente su github, e mandare il
   nostro .env a github?»
2. «c'è un modo per salvare le chiavi come il file .env in modo sicuro dentro
   github? con una password?»

Alla domanda «cosa vuoi poter fare, una volta che le chiavi sono su GitHub?»
l'utente ha risposto «automode»: le scelte di questo documento sono
dell'assistente (elencate in §8), da rivedere. Il `.env` in chiaro nel repo
non è un'opzione: all'utente è già stato spiegato perché.

Stato: revisione di un costruttore indipendente fatta; le sue cinque domande
sono decise in §8 (11–14) e nel testo.

## 1. Perché

Le due domande chiedono due cose diverse, e GitHub ne fa una sola per volta.

- **GitHub usa i valori.** I workflow di un progetto (build, rilascio,
  deploy) hanno bisogno delle sue variabili. È il caso vero di
  `verdeurbano`: il workflow di rilascio ricrea il `.env` dal segreto
  `ENV_FILE_B64` (tutto il file in base64, messo a mano il 18 luglio). Quel
  segreto è anche nell'elenco delle cose da ripulire (chiavi S3, password
  `DEBUG_*`, `PASSPORT_SECRET`: memoria «Verdeurbano config in
  Supabase»).
- **La persona riprende i valori.** Un PC nuovo, il porting su Mac, un disco
  rotto: il `.env` è solo su questa macchina, perché è ignorato da git. I
  segreti di GitHub non aiutano: si scrivono e **non si rileggono**.

Quindi due parti: (A) mandare le variabili scelte ai segreti e alle variabili
delle Actions; (B) una copia cifrata del `.env` nel repo, che solo la persona
apre.

## 2. Fatti (letti il 2026-11-23)

- **`gh` 2.46.0** sulla macchina, account attivo `cm999club`, scope `gist`,
  `read:org`, `repo`, `workflow` (niente `codespace`).
  - `gh secret set NOME` legge il valore da stdin quando stdin non è un
    terminale, e toglie i `\r`/`\n` finali. Il valore si cifra sul PC (chiave
    pubblica del repo) prima di partire.
  - `gh secret set -f FILE` legge un file dotenv col parser di `gh`, che non è
    quello di BrainiacPlus.
  - `--env NOME` per un ambiente di deploy; `-u`/`--org`/`--app` per utente,
    organizzazione, Codespaces, Dependabot.
  - `gh secret list --json name,updatedAt` dà nomi e date, mai i valori.
    `gh variable list --json name,value,updatedAt` dà anche i valori: le
    variabili sono testo in chiaro.
  - `gh secret set`, `gh variable set` e `gh secret delete` sono già
    pubblicazioni per `publishesOutward` (`command_guard.dart`: un gruppo di
    `gh` che non legge, con un'azione che non è di lettura); `gh secret list`
    no.
- **Limiti di GitHub**
  ([Secrets reference](https://docs.github.com/en/actions/reference/security/secrets),
  [Variables reference](https://docs.github.com/en/actions/reference/workflows-and-actions/variables)):
  48 KB per segreto e per variabile; 100 segreti per repository e 100 per
  ambiente. Nomi: lettere, cifre e `_`, non iniziano con una cifra né con
  `GITHUB_`, maiuscole e minuscole uguali (GitHub li tiene in maiuscolo). I
  segreti li leggono solo i workflow; le pull request da un fork non li
  ricevono. Le variabili le legge in chiaro chiunque abbia accesso al repo.
- **I progetti con un `.env`** (solo nomi, mai valori):

  | Progetto | Su GitHub | Workflow | Cosa usano |
  |---|---|---|---|
  | `verdeurbano` | `cm999club/verdeurbano` | 3 | `ENV_FILE_B64` (il `.env` intero), keystore, `google-services.json`, `SUPABASE_ACCESS_TOKEN`, `RELEASES_REPO_TOKEN` |
  | `bp` | `cm999club/bp` | 1 | `SUPABASE_ACCESS_TOKEN` (non è nel `.env`) |
  | `lumenbistro` | `cm999club/lumenbistro` | 0 | — |
  | `arrusa_studio` | nessun remote | 0 | — |

  In tutti e quattro il `.env` è ignorato e non tracciato.
- **Programmi per cifrare**: c'è solo `gpg` 2.4.8. In apt (Ubuntu 26.04):
  `age` 1.2.1 e `git-crypt` 0.8.0. SOPS e dotenvx non sono in apt.
- **age 1.2.1**
  ([age(1)](https://manpages.debian.org/unstable/age/age.1.en.html)): con
  una password (`-p`) la chiede **solo al terminale**; il modo senza
  terminale (`age-plugin-batchpass`) arriva con la 1.3 e i suoi autori lo
  sconsigliano per l'automazione
  ([age-plugin-batchpass(1)](https://man.archlinux.org/man/age-plugin-batchpass.1.en.txt)).
  Con le chiavi (X25519) è tutto senza terminale: `age-keygen` crea una
  chiave, `age-keygen -y` ne dice la parte pubblica, `age -a -r <pubblica>`
  cifra, `age -d -i <file>` decifra; per cifrare basta la parte pubblica.

## 3. Obiettivi, non obiettivi, anti-obiettivi

Obiettivi:

- Dal pannello «Variabili d'ambiente» la persona vede quali variabili del
  `.env` sono su GitHub, come (segreto o variabile), e quali sono **da
  aggiornare** perché il `.env` è cambiato dopo l'invio.
- Manda le variabili scelte come segreti (il default) o come variabili, al
  repository o a un ambiente di deploy che esiste già; oppure il file intero
  in un segreto solo, come `ENV_FILE_B64`.
- Il progetto ha una copia cifrata del `.env` (`.env.age`) che va nel repo
  con i commit di sempre, e che si apre solo con la chiave della persona.
- Su un PC nuovo la persona incolla la sua chiave e riprende il `.env`.

Non obiettivi:

- Segreti di organizzazione, utente, Codespaces e Dependabot. L'utente
  sviluppa in locale, e i Codespaces chiedono uno scope (`codespace`) che il
  token di `gh` non ha.
- Creare ambienti di deploy su GitHub; togliere segreti da GitHub (la
  sezione apre la pagina dei segreti del repo: lì si tolgono con un clic).
- Un nuovo strumento per l'agente: dalla chat passa da `run`, che è già
  presidiato (§6.8).
- Condividere la copia cifrata con altre persone; cambiare la chiave
  (rotazione); il telefono.
- Il commit e il push della copia: li fa la persona con la card GIT (o
  l'agente, col push confermato di sempre).

Anti-obiettivi (il lavoro fallisce anche se «funziona»):

- Un valore compare negli argomenti di un processo, in un log, in
  un'eccezione, nel prompt o nella trascrizione di una run.
- Qualcosa parte verso GitHub senza un clic della persona su un riepilogo che
  dice account, repo, livello e nomi.
- La copia cifrata si apre con una password che si può indovinare.
- La chiave della copia finisce nel progetto, nel modello o in un commit.
- Un `.env` in chiaro diventa tracciato da git per colpa di questo lavoro.

## 4. Vincoli

- Si delega a `gh` come per il collegamento GitHub (spec 2026-11-05): niente
  token nell'app, niente API di GitHub chiamate da Dart.
- Nessuna dipendenza nuova nel `pubspec`: `crypto` c'è già. `age` è un
  programma di sistema, installato da apt col pulsante «Installa (apt)» di
  `PackageService` (pkexec), come `gh`.
- Sotto `flutter test` nessun `gh`, `age` o `git` vero parte dai provider
  dell'app (come `_appGh` in `gh_client.dart`): i test passano dei finti.
- La GPU non c'entra. Niente file locked.
- Build sopra `main` locale `46aa400d` (ha F1–F10 della revisione delle
  chiavi e il gateway Go, non ancora pubblicati). Nessun push e nessun merge
  senza l'ok della persona. Nessuna prova dal vivo che scrive su GitHub
  senza il suo ok, e mai con valori veri.
- I segreti dell'app in `~/.brainiac` seguono il modello del gateway:
  cartella vietata agli strumenti di file dell'agente in lettura e in
  scrittura (`isGatewaySecretPath`), valore nascosto in ogni risultato
  dell'esecutore, rifiuti e crash compresi (`_hideGatewaySecrets`).

## 5. Approcci

### 5.1 Mandare a GitHub (parte A)

| Strada | Come | Perché sì / perché no |
|---|---|---|
| A1. Il file com'è | `gh secret set -f .env` | Manda tutto, anche quello che il workflow non deve vedere (le password `DEBUG_*` di oggi). Il parser dotenv di `gh` non è quello dell'app: virgolette, `export`, commenti possono dare valori diversi. Niente scelta per nome. |
| **A2. Per nome, valore su stdin** | `gh secret set NOME -R o/r [--env E]` per ogni nome scelto, il valore su stdin; `gh variable set` per le variabili; il file intero come un segreto solo | **Scelta.** Controllo per nome, il valore è quello che legge l'app, mai negli argomenti. Il file intero serve ai progetti Flutter come `verdeurbano`. |
| A3. API REST da Dart | Cifratura sealed box di libsodium nell'app, `PUT /repos/.../secrets/NOME` | Vuole un token nell'app e una libreria crittografica nuova: contro la scelta «gh delegato». |

### 5.2 La copia cifrata (parte B)

| Strada | Perché sì / perché no |
|---|---|
| **B1. age con una chiave generata dall'app** | **Scelta.** Chiave X25519 da 256 bit: non si indovina. Per cifrare basta la parte pubblica, quindi l'app aggiorna la copia a ogni salvataggio senza chiedere niente. La chiave è una riga di testo (`AGE-SECRET-KEY-1…`): si conserva come una password, nel gestore di password o su carta. In apt. Formato semplice, apribile ovunque con `age -d`. |
| B2. age con una password | La 1.2.1 la chiede solo al terminale (un'app grafica non ce l'ha); e una password scelta da una persona, su un file che resta per sempre nella storia di git, si prova fuori linea finché non si trova. |
| B3. gpg simmetrico | C'è già, e accetta la password su un descrittore. Ma la password, se la sceglie la persona, ha il problema di B2; se la genera l'app è una chiave come B1, con in più la cache di `gpg-agent` da spegnere, una derivazione più debole di scrypt, e una sola password per tutti invece di una chiave per persona. |
| B4. SOPS con age | Cifra valore per valore e lascia leggibili i nomi; ma non è in apt (scaricarlo da GitHub va chiesto) ed è un pezzo grosso per un file solo. |
| B5. git-crypt | Cifra al commit, trasparente. Ma il `.env` diventerebbe tracciato (contro il pannello, che lo vieta, e contro il controllo dei segreti del push); se `.gitattributes` sbaglia, il file va in chiaro in silenzio; i file già committati restano in chiaro nella storia. |
| B6. dotenvx | Cifra i valori dentro il `.env` stesso: l'app (che legge le chiavi dal `.env` a ogni chiamata) e ogni strumento del progetto non leggerebbero più il file. È un pacchetto npm. |

La «password» che l'utente chiedeva c'è: è la chiave, che però la genera
l'app e non la sceglie la persona. È questo che la rende sicura su un file
che resta per sempre nel repo.

## 6. Il design

### 6.1 GitHub: cosa si legge

Il pannello «Variabili d'ambiente» chiede, per il progetto:

1. l'account di `gh` (`ghAuthProvider`);
2. il repo (`readProjectRepo`: `owner/name` solo se il progetto è la radice
   del suo git e `origin` è su GitHub);
3. i segreti e le variabili del livello scelto (repository, o un ambiente):
   `gh secret list -R o/r [--env E] --json name,updatedAt`,
   `gh variable list -R o/r [--env E] --json name,value,updatedAt`;
4. gli ambienti del repo, solo quando si apre «Manda a GitHub…»:
   `gh api repos/o/r/environments?per_page=100` (una GET: lettura);
5. se il repo è pubblico: `gh repo view o/r --json visibility`. Serve alla
   copia cifrata (§6.6): in un repo pubblico chiunque la scarica, per
   sempre.

Sempre `-R owner/name`, mai la cartella corrente. Il livello mostrato è
l'ultimo usato per quel repo (registro, §6.4), all'inizio il repository.

Lo stato di ogni nome del `.env`, per il livello mostrato:

| Stato | Quando |
|---|---|
| non su GitHub | né segreto né variabile con quel nome (in maiuscolo) |
| variabile, uguale / diversa | il valore che dà `gh variable list` è / non è quello del `.env` |
| segreto, aggiornato | il registro ha l'impronta del valore di oggi, e GitHub non l'ha cambiato dopo |
| segreto, da aggiornare | il registro ha l'impronta di un altro valore |
| segreto, cambiato su GitHub | `updatedAt` di GitHub è più di 2 minuti dopo l'invio registrato |
| segreto, valore sconosciuto | su GitHub, ma mai mandato da questo PC |

Più due righe di riepilogo: i nomi **solo su GitHub** (per esempio
`SUPABASE_ACCESS_TOKEN`, che il workflow di `bp` usa e il `.env` non ha), e
i segreti «file intero» mandati da qui, con il loro stato (§6.2).

Stati della sezione senza dati: `gh` non installato («Installa (apt)», come
la card di Connessioni), non collegato (il comando `gh auth login` da
copiare), progetto senza repo GitHub (rimanda alla card GIT per
pubblicarlo), errore (la prima riga di stderr di `gh`, come `GhCallFailed`).

### 6.2 GitHub: mandare

«Manda a GitHub…» apre un dialogo:

- **Dove**: Repository, oppure uno degli ambienti che esistono.
- **Come**: «Una variabile per volta» (default) oppure «Il file intero in un
  segreto», con il nome del segreto (default `ENV_FILE_B64`, o l'ultimo usato
  per quel repo).
- **Quali**: le variabili del `.env` con una spunta. Preselezionate solo
  quelle da aggiornare (già mandate, cambiate dopo). Nel modo «una per
  volta», per ognuna un menu «segreto» / «variabile»: segreto per default,
  variabile se su GitHub è già una variabile.
- Una riga che non si può mandare resta senza spunta, col motivo:
  - nome non valido per GitHub (non `^[A-Za-z_][A-Za-z0-9_]*$`, oppure
    inizia con `GITHUB_`);
  - due nomi del `.env` che in maiuscolo sono uguali (il secondo);
  - valore vuoto;
  - valore che finisce con `\r` o `\n` (`gh` li toglierebbe);
  - più di 48 KB (anche il file intero, contato dopo il base64).
- In fondo, sempre visibili: «I segreti non si rileggono: li usano solo i
  workflow.» e, se c'è una variabile scelta, «Le variabili si leggono in
  chiaro da chi vede il repo.».
- **Il riepilogo è la conferma** (è una pubblicazione, come il push): una
  frase con account, repo, livello, quanti segreti e variabili, i nomi; nel
  modo file intero «Sostituisce il segreto ENV_FILE_B64 (aggiornato il
  18 luglio) con un file di 9 variabili.». Il pulsante dice cosa fa: «Manda
  3».

**Il file intero.** Il contenuto sono le righe del `.env` com'erano scritte,
solo dei nomi scelti, l'ultima riga di ogni nome, in ordine, ognuna seguita
da `\n` (`ProjectEnvFile.only`): niente commenti, niente BOM, e nessun valore
riscritto, perché un loader come `flutter_dotenv` interpreta `$` diversamente
fra valori con e senza apici. Poi base64 standard su una riga, come lo legge
il workflow (`echo "$ENV_FILE_B64" | base64 -d > .env`).

**L'invio.** Un nome per volta, in ordine, mostrando l'avanzamento; uno che
fallisce non ferma gli altri. Alla fine, per ogni nome ✓ o ✗ con la prima
riga dell'errore. Un invio riuscito aggiorna il registro (§6.4); poi la
sezione rilegge le liste.

### 6.3 GitHub: come si chiama `gh`

- `runGhProcess` prende un `stdinText` facoltativo: se c'è, lo scrive e
  chiude stdin; se no chiude subito, come oggi. Stesso ambiente
  (`kGhEnvironment`: `GH_PROMPT_DISABLED=1` fa sì che `gh` legga stdin invece
  di chiedere), stesso timeout, stessa uccisione.
- Il valore va **solo** su stdin. Mai `--body`, mai `-f`, mai in un file
  temporaneo. Un test lo controlla con un runner che registra gli argomenti.
- Ogni testo d'errore mostrato o restituito passa da una funzione che toglie
  il valore mandato (non dovrebbe mai esserci, ma non costa niente).
- Nuovo `GhSecrets` in `lib/core/services/github/gh_secrets.dart`, separato
  da `GhClient` (che resta in sola lettura) e da `GhPublisher` (repo e push):
  `listSecrets`, `listVariables`, `listEnvironments`, `setSecret`,
  `setVariable`. Tipi delle righe e `isGithubSecretName` nello stesso file.

### 6.4 Il registro di quello che è partito

`~/.brainiac/github_env_sync.json`, 0600, scritto solo dall'interfaccia, con
lo schema degli altri file di `~/.brainiac` (`schema: 1`, file temporaneo +
rename, illeggibile vuol dire vuoto):

```json
{"schema": 1, "repos": {"cm999club/verdeurbano": {
  "lastLevel": "repo", "lastFileSecret": "ENV_FILE_B64",
  "sent": {"repo|ANTHROPIC_API_KEY": {"kind": "secret",
     "salt": "<16 byte hex>", "sha256": "<hex di sha256(salt‖valore)>",
     "sentAt": "2026-11-23T21:40:00Z"},
   "repo|ENV_FILE_B64": {"kind": "file", "names": ["SUPABASE_URL", "..."],
     "salt": "...", "sha256": "...", "sentAt": "..."}}}}}
```

- La chiave è il repo, non la cartella: due copie dello stesso repo vedono lo
  stesso GitHub.
- Un'impronta salata di un valore che è già in chiaro nel `.env` di questa
  macchina non espone niente di più; serve solo a dire «da aggiornare». Non
  vale per un valore corto che poi esce dal `.env`: è un limite noto (§9).
- Per il file intero l'impronta è del contenuto (prima del base64), e
  `names` dice quali righe ricomporre per confrontare.
- Il nome del file entra in `kAppStateFileNames` (§6.8).

### 6.5 La copia cifrata: la chiave

Una chiave per persona, la stessa su ogni suo PC, in
`~/.brainiac/env_vault/brainiac-env-key.txt` (file 0600, cartella 0700,
scritti con file temporaneo + rename). Il contenuto è un file di identità di
age (`# created: …`, `# public key: age1…`, `AGE-SECRET-KEY-1…`).

- **Crea la tua chiave**: `age-keygen` (stdout catturato in memoria, mai su
  disco altrove). Poi il dialogo la mostra una volta, in monospazio, con
  «Copia», e dice: «È la password della copia cifrata. Senza, la copia non si
  apre più: conservala fuori da questo PC (gestore di password, o su carta).
  Chi la ha, e vede il repo, legge il .env.». «Fatto» si attiva solo con la
  spunta «L'ho conservata».
- **Ho già una chiave** (un PC nuovo): un campo oscurato dove si incolla.
  Valida la forma `AGE-SECRET-KEY-1` + 58 caratteri bech32, poi
  `age-keygen -y` con la chiave su stdin (se age la rifiuta, non si salva).
- **Una copia c'è già e questo PC non ha la chiave** (il caso del PC nuovo):
  la sezione dice «C'è già una copia cifrata: incolla la chiave con cui l'hai
  creata.», «Ho già una chiave» è il pulsante principale, e «Crea una chiave
  nuova» avvisa che la copia che c'è non si aprirà con lei. Una chiave su
  questo PC non si sostituisce mai dall'app: crearne una per sbaglio vuol
  dire toglierla a mano (`~/.brainiac/env_vault/`).
- **Mostra la chiave**, dietro un clic, per salvarla di nuovo.
- La parte pubblica non si salva da nessuna parte: si ricava a ogni uso con
  `age-keygen -y`. Non va nel progetto: chi non la conosce non può fabbricare
  una copia che la chiave della persona apre.

### 6.6 La copia cifrata: aggiornarla e riprenderla

Il file è `.env.age` nella radice del progetto, in formato armored (testo:
`-----BEGIN AGE ENCRYPTED FILE-----`), cifrato per la sola chiave della
persona.

**Stato** (letto all'apertura del pannello e dopo ogni azione):

| Stato | Cosa si vede |
|---|---|
| `age` non installato | «Installa age (apt)» |
| nessuna chiave su questo PC | «Crea la tua chiave» · «Ho già una chiave» |
| nessuna copia | «Crea la copia cifrata» |
| copia uguale al `.env` | «Uguale al .env» (+ «da fare il commit» se git la vede cambiata o nuova) |
| copia diversa | «Diversa dal .env: 2 nomi» · «Aggiorna» · «Ripristina il .env…» |
| nessun `.env`, copia presente | «Il .env non c'è» · «Ripristina il .env…» |
| la chiave non la apre | «Cifrata con un'altra chiave»: niente aggiornamento automatico; con un `.env`, «Sostituisci con la tua chiave…» |
| non è un file age / è un link | «.env.age non è una copia valida»: non si tocca |

**«Sostituisci con la tua chiave…»** (copia di un'altra chiave, `.env`
presente) chiede conferma: «La copia che c'è si apre con un'altra chiave. La
sostituisco con il .env di adesso, cifrato con la tua: chi ha l'altra chiave
non legge le versioni nuove; le vecchie restano nella storia di git.». È
l'unico caso in cui l'app riscrive una copia che la chiave non apre (chiave
persa, o copia di un altro PC).

**Repo pubblico** (dalla lettura di §6.1): la sezione lo dice sempre («Il
repo è pubblico: chiunque scarica la copia cifrata, per sempre.»), e «Crea
la copia cifrata» chiede conferma. Con una chiave da 256 bit oggi non si
apre; ma la copia resta lì per anni, e X25519 non resiste a un futuro
computer quantistico.

**Aggiornare** («Crea» / «Aggiorna», e da sola dopo ogni salvataggio del
`.env` fatto dalla persona nei pannelli «Variabili d'ambiente» e «Motore
AI»):

1. legge `.env` (byte, rifiuta un link, come F5);
2. se `.env.age` c'è, lo decifra: se la chiave non lo apre, si ferma (non
   riscrive mai la copia di qualcun altro); se il contenuto è uguale, non
   scrive niente (age è casuale: riscrivere darebbe un diff a ogni
   salvataggio);
3. cifra: `age -a -r <pubblica>`, il `.env` su stdin, il testo cifrato su
   stdout, in memoria;
4. scrive `.env.age` come `writeProjectEnv` scrive il `.env` (temporaneo
   creato in esclusiva, link tolto, rename), modo 0644: è testo cifrato;
5. se git ignora `.env.age` (`git check-ignore -q .env.age`, per esempio per
   una regola `.env*`), aggiunge al `.gitignore` una riga
   `!.env.age` col commento `# copia cifrata del .env (BrainiacPlus)`, e
   ricontrolla.

Un aggiornamento automatico che fallisce non blocca il salvataggio del
`.env`: la sezione lo dice.

**Riprendere** («Ripristina il .env…»): decifra in memoria, confronta per
nome con il `.env` di adesso e chiede conferma con l'elenco: «Tornano: …»
(nella copia, non nel `.env`), «Cambiano: …», «Spariscono: …» (nel `.env`,
non nella copia: i loro valori si perdono). Solo nomi; i valori si vedono
col pulsante «Mostra» della riga, come nel pannello. Poi:

- se git traccia il `.env`, si rifiuta (la regola di F9);
- prima si mette `.env` nel `.gitignore`, se serve (come al salvataggio);
- scrive con `writeProjectEnv` (0600 se il file è nuovo, modo tenuto se c'è,
  link rifiutato);
- il pannello ricarica.

### 6.7 git e il controllo dei segreti

- `trackedSecrets` (`gh_publisher.dart`) oggi blocca `.env.*` salvo
  `.env.example`: `.env.age` passa **se** il file nella cartella comincia
  con l'intestazione di age (armored o binaria). Un `.env` rinominato
  `.env.age` resta un segreto.
- I commit e i push della copia sono quelli di sempre: la sezione dice «da
  fare il commit» e la card GIT fa il resto.

### 6.8 Gli agenti

- Nessuno strumento nuovo. Un `gh secret set`/`gh variable set`/
  `gh secret delete` scritto in una `run` è già una pubblicazione: chiede
  conferma in chat, è rifiutato in background. Un test lo fissa.
- `kAppStateFileNames` (`credential_file_guard.dart`) prende
  `brainiac-env-key.txt` e `github_env_sync.json`: una `run` che nomina la
  chiave o il registro è rifiutata.
- La cartella `.brainiac/env_vault` è vietata agli strumenti di file
  dell'agente, in lettura e in scrittura, come `.brainiac/gateway`: il
  controllo dei percorsi del gateway diventa uno solo per i segreti
  dell'app (`appSecretRefusal`), con un rifiuto per ciascuno.
- `AGE-SECRET-KEY-1…` diventa `[valore nascosto: chiave age]`:
  - in ogni risultato dell'esecutore, rifiuti e crash compresi (accanto ai
    token del gateway in `_hideGatewaySecrets`). Una `run` che nomina
    `env_vault` o `brainiac-env-key` in qualunque forma (anche con un glob)
    è rifiutata; un comando che ci arriva senza nominarli e trasforma
    l'uscita (`base64`) resta possibile: vedi §9;
  - negli allegati della chat (`hideCloudKeys`);
  - nel prompt costruito dal messaggio della persona: chi incolla la sua
    chiave in chat (o la detta) non la manda al modello, né a un motore
    cloud. Il messaggio mostrato in chat resta com'è stato scritto.
- `.env.age` è testo cifrato: l'agente può leggerlo, non serve a niente.

### 6.9 Interfaccia

Tutto nel pannello «Variabili d'ambiente», in fondo alla lista (scorre con
lei), con widget in file propri; il pannello li collega e basta.

```
Variabili d'ambiente
Il file .env del progetto: anche gli agenti lo leggono e lo modificano
─────────────────────────────────────────────────────────────────────
SUPABASE_URL        ••••••••   GitHub: variabile, uguale        👁 ✎ 🗑
ANTHROPIC_API_KEY   ••••••••   GitHub: segreto, da aggiornare  Verifica 👁 ✎ 🗑
DEBUG_PASSWORD      ••••••••                                    👁 ✎ 🗑
+ Aggiungi variabile

GITHUB · cm999club/verdeurbano · repository · come cm999club
  2 segreti e 1 variabile dal .env · 1 da aggiornare
  Solo su GitHub: SUPABASE_ACCESS_TOKEN, ANDROID_KEYSTORE_B64 e altri 3
  ENV_FILE_B64 · file intero, 12 variabili · da aggiornare
  [Manda a GitHub…]  [Ricontrolla]  [Apri su GitHub]

COPIA CIFRATA NEL REPO · .env.age
  Uguale al .env · si apre con la tua chiave · da fare il commit
  [Aggiorna]  [Ripristina il .env…]  [La tua chiave…]
─────────────────────────────────────────────────────────────────────
                                                            [Salva]
```

«Apri su GitHub» apre `https://github.com/<owner>/<name>/settings/secrets/actions`.
I dialoghi sono `RoomDialog`. Le operazioni passano da due interfacce
iniettabili (`EnvGithubOps`, `EnvVaultOps`), come `EnvGitOps`, così i test
del pannello non lanciano niente.

### 6.10 `.claude/CLAUDE.md`

Una voce nuova nella Mappa, «Variabili su GitHub», di poche righe: dove sta
il codice, la regola «valore solo su stdin», il registro, la chiave in
`~/.brainiac/env_vault/`, il rimando a questo documento.

### 6.11 Le prove

- `gh_secrets_test.dart`: argomenti esatti di ogni comando (con e senza
  `--env`, sempre `-R`); il valore solo nello stdin registrato, mai negli
  argomenti; lettura dei JSON (righe malformate saltate); `isGithubSecretName`.
- `gh_process_test.dart`: con `stdinText` il processo lo riceve tutto (un
  programma vero, `cat`), senza lo chiude subito come prima.
- Il piano dell'invio (Dart puro): ogni motivo di rifiuto di §6.2; il
  contenuto del file intero (righe originali, ultima riga di un nome, niente
  commenti né BOM, `\n` finali, base64); la frase del riepilogo; gli stati di
  §6.1 dal registro e dalle liste, compresi i 2 minuti.
- Il registro: schema, 0600, illeggibile vuol dire vuoto, sale diverso a ogni
  invio, nessun valore in chiaro nel file.
- age (runner finto): argomenti di `age-keygen`, `age-keygen -y`, `age -a -r`,
  `age -d -i`; la chiave mai negli argomenti; gli errori («no identity
  matched», programma mancante) diventano gli stati di §6.6.
- La copia: non riscrive se uguale; non tocca una copia che la chiave non
  apre; link rifiutati; `!.env.age` aggiunto solo quando git la ignora;
  ripristino rifiutato con `.env` tracciato; elenco dei nomi tornano/cambiano/
  spariscono.
- La chiave: 0600, cartella 0700, forma validata, niente salvataggio se
  `age-keygen -y` la rifiuta.
- Guardie: `gh secret set|delete` e `gh variable set` sono pubblicazioni,
  `gh secret list` no; una `run` che nomina `brainiac-env-key.txt` o
  `github_env_sync.json` è rifiutata; `read_file`, `list_files`, `search` e
  le scritture dentro `.brainiac/env_vault` sono rifiutati;
  `AGE-SECRET-KEY-1…` sparisce da un risultato, da un rifiuto, da un crash,
  da un allegato e dal prompt di un messaggio; `trackedSecrets` lascia
  passare `.env.age` di age e ferma un `.env.age` in chiaro.
- La copia di un'altra chiave: niente aggiornamento automatico,
  «Sostituisci con la tua chiave…» solo con conferma e con un `.env`;
  in un repo pubblico l'avviso c'è e la creazione chiede conferma.
- Widget: le due sezioni in ogni stato; il dialogo «Manda a GitHub…» con
  preselezione, motivi, riepilogo, risultati; il dialogo della chiave (Fatto
  disattivo senza spunta); il ripristino con l'elenco.
- **Dal vivo, solo a mano:**
  - `ENV_VAULT_LIVE=1 flutter test test/live/env_vault_live_check_test.dart`:
    age vero in una cartella temporanea, chiave e `.env` finti, una
    `HOME` finta. Serve `age` installato.
  - `ENV_GITHUB_LIVE=1 ENV_GITHUB_LIVE_REPO=<owner/name> flutter test
    test/live/env_github_live_check_test.dart`: scrive un segreto e una
    variabile **finti** (`BRAINIAC_LIVE_CHECK_*`) su un repo di prova, li
    rilegge, li toglie. Solo con l'ok della persona.

### 6.12 Fasi e branch

1. **Parte A** su `feat/env-github-secrets` (da `main` `46aa400d`): `gh`
   con stdin, `GhSecrets`, registro, piano dell'invio, sezione e dialogo,
   guardie, CLAUDE.md.
2. **Parte B** su `feat/env-encrypted-copy`, staccato dalla fine di A (le due
   parti toccano lo stesso pannello): age, chiave, copia, ripristino, guardie,
   `trackedSecrets`, aggiornamento dopo il salvataggio.

Gate verdi a ogni branch. Il merge e il push li decide la persona.

## 7. Cosa resta al costruttore

- I nomi dei widget, la disposizione esatta delle due sezioni e i testi che
  qui non ci sono, con le parole del pannello di oggi.
- Come mostrare l'avanzamento dell'invio (una riga per nome va bene).
- La forma interna degli stati (enum, classe sigillata).
- Il timeout di `age` (i file sono piccoli: secondi) e il tetto di grandezza
  di `.env.age` letto (1 MB va bene).

## 8. Scelte dell'assistente (automode, da rivedere)

1. Due parti, due branch, B dopo A.
2. Un valore per volta su stdin, non `gh secret set -f .env`.
3. Anche «il file intero in un segreto», perché è quello che usa davvero il
   workflow di `verdeurbano`; il nome di default è `ENV_FILE_B64`.
4. Segreto per default; variabile solo se la persona la sceglie o se su
   GitHub è già una variabile.
5. Repository e ambienti esistenti; niente organizzazione, utente,
   Codespaces, Dependabot; niente creazione di ambienti né cancellazioni
   dall'app.
6. Un registro con impronte salate per dire «da aggiornare».
7. age con una chiave generata dall'app, non una password scelta: la
   password che l'utente chiedeva è la chiave, che si conserva fuori dal PC.
8. Una chiave per persona, la stessa su tutti i suoi PC; la parte pubblica
   mai salvata né pubblicata.
9. La copia si aggiorna da sola quando la persona salva il `.env` dai
   pannelli, solo se è sua; commit e push restano alla persona.
10. Nessuno strumento nuovo per l'agente.
11. (Dopo la revisione del costruttore.) Base su `main` locale `46aa400d`,
    col gateway: la chiave segue il suo modello (cartella vietata, valore
    nascosto in ogni risultato).
12. La chiave age si nasconde anche nel prompt costruito dal messaggio della
    persona, non solo negli strumenti e negli allegati.
13. Una copia cifrata con un'altra chiave si sostituisce solo con
    «Sostituisci con la tua chiave…» e una conferma; sul PC nuovo con una
    copia presente, «Ho già una chiave» viene prima di «Crea».
14. Repo pubblico: avviso sempre visibile e conferma alla creazione della
    copia, non un divieto.

Da rivedere con l'utente per prima: la 7. L'utente aveva chiesto «una
password»; qui la password è la chiave generata, perché una scelta da una
persona su un file che resta per sempre nel repo si indovina. Se l'utente
vuole scriverne una sua, la strada è B3 (gpg simmetrico) con un minimo di
lunghezza imposto, accettando quel rischio.

## 9. Rischi e limiti noti

- **Se la chiave esce**, chi vede il repo legge ogni versione della copia,
  anche le vecchie nella storia: vanno cambiate le chiavi dei servizi, non
  basta cambiare quella della copia.
- **Se la chiave si perde** (PC rotto e nessuna copia della chiave), la copia
  non si apre più. Per questo il dialogo non si chiude senza «L'ho
  conservata».
- Un agente che modifica il `.env` con i suoi strumenti non aggiorna la copia:
  la sezione la mostra «diversa» finché la persona non salva o preme
  «Aggiorna».
- Il push confermato non guarda dentro i commit: un agente potrebbe cifrare
  il `.env` per qualcun altro e chiedere di pusharlo. La conferma del push
  oggi conta i commit e non elenca i file; è un limite del collegamento
  GitHub, non di questo lavoro.
- Lo stato «aggiornato» di un segreto vale per i valori mandati da questo
  PC: un invio da un altro PC o dal sito diventa «cambiato su GitHub».
- Nei workflow un segreto è mascherato nei log solo se compare intero; un
  valore strutturato (JSON) può uscire a pezzi. Vale per ogni segreto di
  GitHub.
- Una chiave incollata in chat è nascosta al modello, ma il messaggio resta
  nella cronologia della chat sul PC come la persona l'ha scritto.
- Una chiave creata per sbaglio su un PC (invece di incollare quella che
  c'era) si toglie a mano da `~/.brainiac/env_vault/`: l'app non sostituisce
  mai una chiave, per non perdere quella di altre copie.
- Un agente con la shell può arrivare alla chiave senza nominarla (un glob
  scritto in un altro modo, un `cd` e un percorso relativo) e trasformarla
  (`base64`) prima che il filtro la veda. Le guardie sui nomi alzano la
  soglia, non la chiudono; lo stesso agente legge comunque il `.env` in
  chiaro, per scelta dell'utente del 2026-11-21.
- Una copia cifrata fuori dall'app per più chiavi (`age -r A -r B`), aggiornata
  con «Aggiorna» o dopo un salvataggio, torna cifrata per la sola chiave di
  questo PC: condividere la copia con altre persone non è un obiettivo.
- **L'impronta di un valore corto si ritrova** (revisione del 2026-11-24,
  GH-8). Il registro `~/.brainiac/github_env_sync.json` (§6.4) tiene
  `sha256(sale‖valore)` col sale accanto: è un hash veloce, quindi un valore
  corto si ritrova dal solo file (provato: un PIN di 6 cifre in meno di un
  secondo). Il record resta anche dopo che il valore esce dal `.env`
  (cambiato, tolto, progetto cancellato) e dice cosa c'è oggi su GitHub. Chi
  legge il file sulla macchina ha lo stesso uid della persona e legge già il
  `.env` in chiaro: il file in più dà solo i valori corti già tolti o
  cambiati, che su GitHub possono essere ancora vivi, anche da una copia di
  `~/.brainiac` fuori dalla macchina (un backup, una sincronizzazione dei
  dotfile). Le chiavi dei servizi cloud, lunghe e casuali, non si ritrovano
  così. Resta com'è finché l'utente non dice altro. Se servisse, la strada è
  un'impronta con una chiave tenuta fuori da `~/.brainiac` (il portachiavi di
  sistema): un hash più lento alza il costo, ma un PIN resta un milione di
  prove.

## 10. Esito

### Parte A — 2026-11-23, branch `feat/env-github-secrets`

Fatto, sopra `main` locale `46aa400d`:

- `runGhProcess(stdinText:)`: il valore arriva a `gh` su stdin e mai negli
  argomenti (provato con un programma vero).
- `GhSecrets` (`gh_secrets.dart`): liste di segreti e variabili per
  livello, ambienti, visibilità del repo, scritture con il valore su stdin;
  repo, nome e ambiente controllati prima di lanciare qualunque cosa.
- `GithubEnvSyncStore`: impronte salate in `~/.brainiac/github_env_sync.json`
  (0600, mai il valore, schema più nuovo mai sovrascritto).
- `github_env_plan.dart` (Dart puro): stati delle righe, nomi solo su
  GitHub, segreti «file intero», motivi di rifiuto, frase della conferma.
- `EnvGithubOps` + `EnvGithubController`, la sezione GITHUB, il dialogo
  «Manda a GitHub…», il collegamento nel pannello con i badge per riga.
- Guardie: `gh secret|variable set` e `gh secret delete` restano
  pubblicazioni (fissato), `github_env_sync.json` rifiutato in `run`, i
  file nuovi nella guardia «niente log»; la sua regola su stdout/stderr ora
  intende i flussi del processo, non i campi di un risultato.
- Mappa di `.claude/CLAUDE.md`: voce «Variabili su GitHub».

Diverso dal piano:

- `send()` per il file intero riceve il testo e lo codifica da sé:
  l'impronta è del testo, come la ricompone `fileSecretsOf` (prima era del
  base64 e il segreto non sarebbe mai risultato aggiornato).
- In modalità «file intero» ogni nome del `.env` può entrare (GitHub non
  legge i nomi dentro il file): si controllano solo il nome del segreto e i
  48 KB.
- La frase della conferma, «Dove» e «Come» stanno nella parte fissa del
  dialogo, sempre in vista; la lista scorre sotto (altezza 760).
- Il pannello legge GitHub all'apertura e dopo un invio, non dopo un
  salvataggio: gli stati si ricalcolano dal file salvato, in locale.
- Le scritture del registro rispondono vero/falso invece di niente.

Non provato dal vivo: `test/live/env_github_live_check_test.dart` scrive
su GitHub (valori finti) e aspetta l'ok della persona.

Revisione indipendente della parte A (sicurezza), 8 punti, tutti corretti
con un test che prima falliva:

1. **Già esistente, fuori da questo lavoro**: la guardia `publishesOutward`
   si aggirava in `gh`. Un'opzione fra gruppo e azione si prende la parola
   dopo come valore (`gh variable -b list set X` esegue «set»), e un `-h`
   qualunque esentava il comando anche quando era il valore di un'opzione
   (`gh gist create --public -d -h .env` pubblica). Ora un'opzione prima
   dell'azione è una pubblicazione, e la guida esenta solo se ogni opzione
   è la guida. Commit a parte (`fix(guard)`), da tenere o separare.
2. «Manda a GitHub…» mandava la copia in memoria del `.env`: una chiave che
   un agente aveva cambiato nel frattempo partiva vecchia e risultava
   «aggiornata». Ora il pannello rilegge il file prima di aprire il dialogo,
   e il dialogo prima di mandare.
3. Un ambiente ricordato e poi cancellato bloccava la sezione: ora si torna
   al repository e lo si dimentica.
4. Cambiando livello in fretta, una lettura arrivata tardi metteva gli stati
   di un livello sotto un altro: il menu è spento mentre legge, e una
   lettura vecchia si scarta.
5. Segreto e variabile con lo stesso nome: la riga dice «anche variabile», e
   le variabili non lasciano impronte (non serve: il valore si rilegge), così
   non sostituiscono quella di un segreto.
6. `-R owner/name` seguiva un `GH_HOST` della sessione: ora ogni chiamata
   dice `github.com`.
7. Chiudere il dialogo con ✕ dopo un invio non rileggeva GitHub: ora sì.
8. La guardia «niente log» non vedeva più `io.stdout.write`: ripresa, con un
   test della regola stessa.

Gate dopo le correzioni: `dart format` pulito; `flutter test` 18 935 passati,
318 saltati, uscita 0; `flutter analyze` «No issues found!», uscita 0 (al
primo giro il server di analisi aveva dato «Too many open files»: limite
inotify della macchina, 128 istanze, saturo per le altre sessioni).

### Parte B — 2026-11-23, branch `feat/env-encrypted-copy`

Fatto, sopra la parte A:

- `AgeCli` (`age_cli.dart`): `age-keygen`, `age-keygen -y`, `age -e -a -r`,
  `age -d -i` con i byte su stdin e stdout; la chiave mai negli argomenti,
  una riga d'errore mai con la chiave (`hideAgeSecretKeys`).
- `EnvVaultKeyStore`: la chiave in `~/.brainiac/env_vault/` (cartella 0700,
  file 0600), mai sostituita; una chiave incollata si accetta con spazi, a
  capo o l'intero file di `age-keygen`.
- `EnvVault`: stato, aggiornamento e apertura di `.env.age`, con le regole di
  §6.6; negazione `!.env.age` nel `.gitignore` provata su un repo vero.
- `EnvVaultOps` + `EnvVaultController`, la sezione, il dialogo della chiave,
  il ripristino; il collegamento in «Variabili d'ambiente» e in «Motore
  AI».
- Guardie: `.brainiac/env_vault` vietata agli strumenti di file (un solo
  controllo per i segreti dell'app, `appSecretRefusal`), il nome del file
  della chiave rifiutato in `run`, ogni `AGE-SECRET-KEY-1…` nascosto in ogni
  risultato (rifiuti e crash compresi), negli allegati e nel prompt della
  chat e dell'agente; `.env.age` passa il controllo della prima
  pubblicazione solo se nel commit è un file age; la guardia «niente log»
  copre i file nuovi.

Diverso dal piano:

- `refresh` ha anche `onlyExisting`: l'aggiornamento dopo un salvataggio non
  crea mai una copia che la persona non ha fatto (stato `noCopy`).
- `trackedSecrets` resta com'era: l'eccezione per `.env.age` sta in
  `publishRefusal`, che legge il file nel commit (`git show HEAD:…`), non
  nella cartella di lavoro.
- `refresh` risponde con `VaultRefreshResult` (tipo e riga d'errore).
- Il ripristino aspetta che una bozza del pannello sia salvata.

Non provato dal vivo: `age` non è installato su questa macchina.
`ENV_VAULT_LIVE=1 flutter test test/live/env_vault_live_check_test.dart`
lo prova in cartelle temporanee, con chiavi e valori finti, quando `age` c'è.

Revisione indipendente della parte B (sicurezza), 7 punti, tutti corretti
con un test che prima falliva:

1. L'aggiornamento dopo un salvataggio cifrava il `.env` sopra qualunque
   copia la chiave aprisse: su un PC nuovo, un `.env` ricominciato con una
   riga sostituiva una copia di venti. Ora, dopo un salvataggio, una copia
   con nomi che il `.env` non ha resta com'è (`wouldDrop`, detto sotto la
   sezione); «Aggiorna» a mano può ancora toglierli.
2. Con «Sfondo» acceso la richiesta andava in coda (e al modello) con la
   chiave in chiaro: ora nascosta anche lì.
3. Il dialogo della nuova chiave si chiudeva con ✕ prima di «L'ho
   conservata», e il pannello restava su «Crea la tua chiave»: ora il
   dialogo resta, e il pannello rilegge lo stato dopo ogni dialogo della
   chiave.
4. Una `run` arrivava alla chiave con un glob (`env_vault/*`) o un nome
   vicino (`brainiac-env-key.tx?`): rifiutate. Una cartella della chiave che
   è un link non si scrive né si legge.
5. Il ripristino scriveva sopra un `.env` cambiato mentre il dialogo era
   aperto: ora si ferma («Il .env è cambiato mentre decidevi»).
6. Sotto `flutter test` i default guardavano la chiave vera e lanciavano
   git per un ripristino: ora una casa che nessuna macchina ha e un git che
   risponde «nessun repository».
7. «Crea la copia cifrata» premuto prima che GitHub fosse letto saltava la
   domanda sul repo pubblico: ora aspetta la lettura.

