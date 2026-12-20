# Wizard «Nuovo progetto»: Rust, toolchain installabili, UX — design

Data: 2026-10-18 · Stato: delega piena dell'utente («procedi tu, scegli i default per
wizard e Rust e migliora architettura e tool in base ai progetti»; poi «installa pure
il toolchain Rust con apt») · Branch: `feat/wizard-rust-toolchains`, tagliato da `main`
(218399a1, che include ricerca e fonti: serve `ProjectDescriptionService`).

## Intento

Il wizard (Ctrl+N) crea progetti da tipi × ricette. Tre cose non vanno:

1. **Rust non c'è.** Esiste solo `legacy.rust` (nascosto, `cargo new` vuoto), nessuna
   ricetta in galleria, nessuno stack riconosciuto per i progetti adottati, e il
   suggerimento d'installazione è `curl … | sh`.
2. **Un tool mancante è un vicolo cieco.** La riga dello stack diventa grigia con
   «Manca X» e un comando da copiare; il wizard non installa mai niente, anche se l'app
   ha già `PackageService` (pkexec apt, dialogo polkit) e l'agente un tool `package`.
3. **Piccoli attriti di UX** trovati leggendo il codice (elenco sotto): modifiche perse
   tornando indietro, «Crea progetto» spento senza dire perché, uno stack inutilizzabile
   scelto in automatico, orologio che riparte da zero, eccezioni non gestite.

«Architettura e tool in base ai progetti», come lo interpreto (mia scelta): ogni
ricetta dichiara di cosa ha bisogno e come verificarsi; il wizard e l'agente usano
quella stessa dichiarazione per controllare, installare e verificare. Niente di nuovo
oltre a questo.

## Obiettivi

- Rust di prima classe: tre ricette in galleria, stack riconosciuto, note per l'agente,
  verifica seria (fmt + clippy + test).
- Da un tool mancante si arriva a un tool installato senza lasciare il wizard, quando
  esiste un pacchetto apt noto; altrimenti resta il comando da copiare.
- Le modifiche dell'utente nel Piano non si perdono mai.
- Ogni pulsante spento dice perché.

## Non obiettivi

- Tauri, Leptos, WASM, Actix (si aggiungono dopo come ricette; Tauri richiede librerie
  di sistema webkit).
- rustup, nightly, cross-compilazione.
- Ridisegnare il wizard da zero o cambiarne i tre passi.
- Installazioni snap classic, nvm, rustup: solo apt nel primo giro.

## Anti-obiettivi

- Installare qualcosa senza un clic dell'utente e senza il dialogo polkit.
- Un `curl | sh` lanciato dall'app.
- Ricette con versioni «latest» che cambiano sotto i piedi.

## Decisioni (tutte mie, su delega)

### 1. Toolchain: dal «Manca X» al tool installato

- `ToolSpec` (`lib/core/services/toolchain_probe.dart`) guadagna `aptPackages`
  (lista, vuota = non installabile da qui). Mappa iniziale per Ubuntu: python3 →
  `python3`; cmake → `cmake ninja-build`; ninja → `ninja-build`; gcc → `build-essential`;
  git; curl; unzip; java → `openjdk-21-jdk`; nasm; **cargo → `cargo rustc rust-clippy
  rustfmt`**. Go, Flutter, Node/npm, bun, uv, docker: nessun pacchetto nel primo giro
  (la versione apt di Go può non soddisfare il `min` delle ricette; gli altri non sono
  in apt o hanno un installer loro): restano i suggerimenti attuali.
- Il suggerimento testuale di cargo diventa `sudo apt install cargo rustc rust-clippy
  rustfmt`.
- `PackageService.installPackage` accetta più nomi apt in una sola chiamata
  (`pkexec apt install -y a b c`: un solo dialogo polkit).
- Nel Piano, la riga di uno stack con tool mancanti mostra **«Installa (apt)»** quando
  tutti i tool mancanti hanno pacchetti apt: un clic → dialogo di conferma che elenca i
  pacchetti → pkexec → riprova la sonda → la riga si accende. Errori e annullo in
  italiano; durante l'installazione uno spinner e il log a righe.
- L'agente: l'output di `projects create` con tool mancanti nomina i pacchetti apt, così
  l'agente può proporre il tool `package` (che già chiede conferma).

### 2. Rust in galleria

Tre ricette, `kind: ProjectKind.rust`, `requires: [ToolReq('cargo', min: …)]` con
min 1.85 per api.axum e cli.rust, 1.80 per library.rust (gli alberi di crate risolti di
API e CLI chiedono Rust 1.85: hyper-util, clap, edizione 2024; la libreria non ha
dipendenze),
file scritti dalla ricetta (nessun download di template), dipendenze con versioni
fissate in `Cargo.toml`, `cargo fetch` come passo di rete dichiarato (i file prima
dei passi: `Recipe.filesFirst`):

| id | tipo | cosa |
|---|---|---|
| `api.axum` | api | Axum 0.8 + Tokio, `GET /health`, router in `app()` testabile con `tower::ServiceExt::oneshot`, bind su `127.0.0.1:$PORT` (porta del wizard), shape server, `openPath: '/health'` |
| `cli.rust` | cli | clap 4 (derive), un sottocomando d'esempio, logica in `lib.rs` con test unitari |
| `library.rust` | library | `cargo new --lib`, un modulo con test e doc-test |

Per tutte: `verify: cargo fmt --check && cargo clippy --all-targets --quiet -- -D warnings
&& cargo test --quiet`; `agentNotes` con le convenzioni (cargo add per le dipendenze,
niente unwrap fuori dai test, clippy pulito, server avviato dall'app); `suggestions`
in italiano. `api.fastapi` resta il consigliato del tipo api; `cli.python` resta il
consigliato del tipo cli; `library.dart` resta consigliato per library.

Verifica: `dart run tool/recipe_smoke.dart --only <id>` per ognuna, dal vivo con il
toolchain apt appena installato.

### 3. Rust nei progetti adottati

`stack_detector.dart` riconosce Rust da `Cargo.toml`: Axum, Actix o «binario/libreria»
dalle dipendenze e da `[lib]`/`src/main.rs`, con le stesse note e la stessa verify
delle ricette. La verify del kind Rust (`project_kind.dart`) diventa quella sopra
quando `cargo clippy`/`rustfmt` sono presenti, altrimenti resta `cargo test`.

### 4. UX del wizard (ognuna con il suo test)

1. **Il Piano non si perde**: «Indietro», «Cambia nome e riprova» e la ripresa di una
   creazione riaprono il Piano con nome, descrizione, funzioni, brief e opzioni come
   l'utente li aveva lasciati (stato tenuto dal controller, non ricostruito da
   `IdeaResult`).
   Con intento e tipo invariati il wizard non interroga di nuovo il modello: per una
   proposta nuova si cambia il testo.
2. **«Crea progetto» spento dice perché**: sotto il pulsante la prima condizione che
   manca («Manca cargo: installalo o scegli un altro stack», «Il nome esiste già», «La
   cartella non esiste», «Serve una porta»…).
3. **Mai uno stack inutilizzabile in automatico**: cambiando tipo si sceglie la prima
   ricetta disponibile; se nessuna lo è, si sceglie la consigliata e si mostra
   «Installa».
4. **Stato della sonda visibile**: righe dello stack con spinner finché la sonda gira;
   un errore della sonda si vede invece di sparire.
5. **Orologio della creazione** che parte dall'inizio vero (timestamp nel controller),
   anche riaprendo il wizard.
6. **«Creala»** (cartella radice mancante) gestisce l'errore con un messaggio.
7. **Kind diverso dal previsto**: fase sua, etichetta leggibile («Rust», non «RUST»).
8. **Filtro nella galleria**: il campo «Cosa costruiamo?» filtra anche le card (oltre al
   suggerimento «Sembra: X» che c'è già); le card non pertinenti si attenuano, non
   spariscono.
9. **«Altra cartella…»** fra le radici: selettore di cartella (`file_picker`, già
   dipendenza); la scelta si ricorda a parte (`new_project.lastRoot`, non è una
   «ultima creazione») e alla prossima apertura è una radice fra le altre. «Come l'ultima
   volta» lo scrive solo una creazione vera.
10. **Etichette oneste nel riepilogo**: «Telemetria spenta in creazione» solo per le
    ricette che la spengono davvero, e solo per il passo di creazione.
11. **`.brainiac/description.md`** scritto alla creazione dalla descrizione del Piano
    (seguito del branch ricerca/fonti).

## Vincoli

- Regole del progetto: `.claude/CLAUDE.md` (file locked, dipendenze, gate, commit
  semantici in inglese, nessun push senza ok).
- Nessuna nuova dipendenza.
- Le ricette usano solo binari in `stepBinaries`; `cargo` va aggiunto se manca.
- UI in italiano, stile dei pannelli esistenti.

## Lasciato a chi costruisce

- Testi esatti dei messaggi oltre a quelli citati.
- Struttura interna dei file Rust delle ricette, purché compilino, passino la verify e
  restino piccoli.
- Dove mettere lo stato del Piano nel controller.

## Verifica

- Test unitari e widget per ogni punto; `recipe_smoke` dal vivo per le tre ricette Rust.
- Gate completo: `dart format lib test && flutter analyze && flutter test`.

## Esito (2026-10-18)

Costruito in 9 task su `feat/wizard-rust-toolchains`, ognuno con la sua
revisione e, dove serviva, i suoi giri di correzione. Cosa è stato consegnato,
cosa è diverso da quanto scritto sopra, cosa è stato provato dal vivo, cosa
resta aperto.

### Consegnato

- **Toolchain installabili.** `ToolSpec.aptPackages` + `aptPackagesFor` (la
  mappa apt della sezione 1, con nomi validati) e
  `PackageService.installPackages`: una sola chiamata `pkexec apt install -y`
  per tutti i pacchetti, quindi un solo dialogo polkit. Nel Piano,
  «Installa (apt)» elenca i pacchetti nel dialogo di conferma, installa,
  riprova la sonda e dice la verità sul risultato (annullato, errore,
  installato ma ancora troppo vecchio). Il tool `projects create` dell'agente
  nomina i pacchetti apt dei tool mancanti, così può proporre il tool
  `package`. Nessun `curl | sh` nei suggerimenti dei tool.
- **Rust in galleria.** `api.axum` (axum 0.8, tokio 1, bind su `127.0.0.1` nel
  codice, run `env PORT={port} cargo run --quiet`), `cli.rust` (clap 4,
  derive) e `library.rust`, tutte con la verify fmt + clippy + test e le
  versioni fissate in `Cargo.toml`. `Recipe.filesFirst` scrive i file prima dei
  passi, perché `cargo fetch` veda il `Cargo.toml`. `rustCrateName` evita i nomi
  riservati (parole chiave, nomi riservati da cargo, e `clap`/`axum`/`tokio`/
  `tower`, che farebbero collidere il crate con la sua dipendenza).
- **Rust nei progetti adottati.** Stack `rust.axum`, `rust.actix`, `rust.lib`,
  `rust.bin` e la nota sul workspace, tutti sulla stessa risoluzione della
  verify: `rustVerify` quando `cargo clippy` e `cargo fmt` rispondono, altrimenti
  `cargo test` (la sonda è in cache per 30 s).
- **UX del wizard.** Il Piano tiene le modifiche dell'utente (`PlanDraft`,
  `CreationState.request`; con intento e tipo invariati il modello non viene
  interrogato di nuovo); `createBlockedReason` dice sotto il pulsante perché non
  si può creare; cambiando tipo non si sceglie mai uno stack che non si può
  costruire; spinner ed errore della sonda; `CreationState.startedAt`; fase
  «Tipo di progetto» con nomi leggibili; errori di «Creala»; card della galleria
  attenuate dal testo digitato (superficie 0,6, icona e sottotitolo 0,75, titolo
  pieno, con un test che misura il contrasto); «Altra cartella…» (preferenza
  `new_project.lastRoot`, «Come l'ultima volta» solo dopo una creazione vera);
  «Telemetria spenta in creazione» solo per next, astro e telegram.
- **`.brainiac/description.md` alla creazione** (ultimo task): la descrizione
  del Piano, tagliata a `ProjectDescriptionService.maxChars` (1200), si scrive
  subito dopo `rules.md` e prima del primo commit git; con la descrizione
  vuota non si scrive nulla (un file vuoto nasconderebbe anche la descrizione
  del manifest); una scrittura rifiutata è una riga nel log, non una creazione
  fallita; `rules.md` conserva il testo intero. Chiude la voce «Aperto» di
  `2026-10-13-research-sources-design.md`.

### Corretto rispetto al testo sopra

- **Versione minima di cargo: 1.85 per `api.axum` e `cli.rust`, 1.80 per
  `library.rust`.** La prima stesura diceva 1.80 per tutte; gli alberi di crate
  risolti di API e CLI (hyper-util, clap 4.6, edizione 2024) chiedono Rust 1.85.
  Il testo della sezione 2 è già stato corretto.
- **Axum non legge `HOST`**: il bind a `127.0.0.1` è nel codice, perché i server
  del wizard stanno solo sul loopback; la porta arriva da `PORT`. L'invariante
  del catalogo («i server ascoltano sul loopback») accetta una `run` con
  `127.0.0.1` oppure sorgenti con `127.0.0.1` e senza `0.0.0.0`.

### Prova dal vivo

`dart run tool/recipe_smoke.dart --only <id>` con cargo 1.93.1 (apt) e
crates.io raggiungibile: `library.rust` ok in 0 s, `cli.rust` in 5 s,
`api.axum` in 13 s (11 s dopo il bind in codice), tutte con la verify verde.
Il server Axum generato ha risposto `{"status":"ok"}` su `/health`, in ascolto
solo su `127.0.0.1`, e la porta era libera dopo l'arresto. Le tre ricette
hanno creato e verificato anche i progetti chiamati `test`, `self`, `loop`,
`a`, `p_1` e `my_app_2`.

Non provato dal vivo: «Installa (apt)» col dialogo polkit vero (i test di
widget usano un installatore e una sonda finti; il toolchain di questa macchina
è stato installato con apt prima di costruire le ricette) e il wizard
nell'app in esecuzione. Una macchina con cargo 1.80–1.84, che le ricette API e
CLI rifiutano, è coperta solo da test.

### Limiti accettati

- All'**apertura da una card di tipo** lo stack consigliato può essere
  preselezionato anche se inutilizzabile: il piè di pagina dice perché non si
  può creare, ma la preselezione non riusa ancora `_bestRecipeFor`.
- La sonda clippy/fmt gira in modo sincrono sul thread della UI (due
  `timeout 5` in sequenza, in cache per 30 s): nel caso peggiore blocca la UI
  per una decina di secondi.
- `project.json` congela la stringa di verify all'adozione: un progetto adottato
  con cargo senza clippy tiene `cargo test` anche dopo averlo installato.
- Il risultato di fallimento di `projects create` dalla chat non porta più il
  percorso della cartella parziale.
- L'installatore di Ollama (`local_ai_installer.dart`) esegue ancora
  `curl | sh` sotto pkexec: è fuori da questo branch, ma contraddice il
  vincolo del wizard e andrebbe sistemato a parte.

### Aperto

- Ricette Tauri, Leptos, WASM e Actix (Actix è solo riconosciuto negli
  adottati).
- Go, Flutter, Node, bun, uv e docker non hanno un pacchetto apt (sezione 1:
  `golang-go` può non soddisfare il `min` delle ricette): restano i
  suggerimenti col comando da copiare.
