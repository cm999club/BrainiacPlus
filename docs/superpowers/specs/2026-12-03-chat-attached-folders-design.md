# Cartelle allegate alla chat (2026-12-03)

Richiesta della persona: in una chat poter allegare più di un progetto e
più di una cartella del PC. Scelta della persona (2026-12-03): **prima la
lettura, poi la scrittura**.

## Fase 1 (questa): sola lettura

- Dal `＋` del composer: «Un altro progetto» (i progetti della plancia) e
  «Una cartella del PC» (selettore di sistema). Al più 8 per conversazione.
- Le cartelle stanno nella conversazione (`ChatSessionMeta.attachedFolders`,
  indice nella cartella dati dell'app, mai nel progetto: un agente non se
  ne allega da sé). Sopra il composer, «In lettura:» con i chip `@nome`.
- Il modello le nomina `@nome/percorso` (`attachedRootsOf`: nome della
  cartella, reso sicuro e unico). Il prompt della run ha il blocco
  `ATTACHED FOLDERS`; gli strumenti le rileggono a ogni chiamata.
- `read_file`, `list_dir`, `grep` leggono lì (`AgentToolExecutor`,
  `attached_roots.dart`); ogni scrittura che nomina `@…` o un percorso
  dentro una cartella allegata è rifiutata. `run` non le vede di più di
  prima: lavora nel progetto della chat.
- Non si allegano: `/`, la home o sopra, le cartelle di sistema, `~/.brainiac`
  o una che lo contiene, le cartelle di credenziali (`.ssh`, `.gnupg`,
  `.config/gh`, portachiavi, profili dei browser…), anche attraverso un link.
- Dentro: percorso vero (un link non porta fuori), niente cartelle di
  credenziali né file che lo sembrano (`.netrc`, `*secret*`, chiavi ssh…),
  e le regole di `appSecretRefusal`/`isAppStatePath`. I risultati passano
  dal filtro dei segreti come quelli del progetto.
- Solo la chat del PC: coda, thread e telefono non le hanno.

## Fase 2 (2026-12-03, sera): scrittura per cartella

Chiesta dalla persona dopo il merge della fase 1 («procedi, continua e
migliora ancora»).

- Ogni chip ha una **matita**: accesa, l'agente scrive in quella cartella.
  Accenderla chiede conferma (`roomConfirm`: dove, cosa resta fuori,
  «Annulla le modifiche»); spegnerla no. Le cartelle scrivibili stanno in
  `ChatSessionMeta.writableFolders`, sempre un sottoinsieme di
  `attachedFolders` (togliere una cartella spegne anche la scrittura).
  La chip scrivibile è arancio con un alone; la riga si chiama «Allegate:».
- `write_file` ed `edit_file` scrivono **solo con `@nome/…`**
  (`AgentToolExecutor._resolveAttachedWritable`): un percorso assoluto
  dentro una cartella allegata è rifiutato e il rifiuto indica la strada
  `@nome/`, perché la policy della run giudica i percorsi assoluti col
  perimetro del progetto. Restano fuori: la cartella stessa, `.git` a ogni
  livello, la `.brainiac` della cartella (regole, sottoagenti e memoria di
  un altro progetto si cambiano da quel progetto), le regole di lettura
  (credenziali, link che portano fuori, `~/.brainiac`), una cartella in
  prova di una versione vecchia (`readTimeTravelSync`). Il file scritto è
  il percorso vero, e il checkpoint della run lo cattura come ogni altro:
  «Annulla le modifiche» riporta anche questi file.
- `run` resta nel progetto della chat: nessun bind scrivibile nuovo nella
  sandbox. Plan mode non scrive. Il blocco `ATTACHED FOLDERS` dice per ogni
  cartella «read and write» o «read-only».
- Una cartella trascinata sul composer si allega (in lettura), invece di
  diventare un allegato-file illeggibile.

Restano fuori: mappa del codice delle cartelle allegate, `run` dentro di
loro, coda, thread e telefono.
