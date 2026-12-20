# Chat: barre, menu ⋯ del progetto, Ctrl+Z (2026-12-08)

Richiesta dell'utente: rivedere e mappare tutti gli elementi della barra della
chat (composer) e della testata, migliorarne la gestione, riordinare le
sezioni del menu ⋯ di un progetto, e capire se Ctrl+Z «fa tornare indietro».

## Mappa

### Testata della chat (`ai_chat_panel.dart`, `_buildHeader`)

| Elemento | Cosa fa | Note |
|---|---|---|
| Avatar del Core | identità | — |
| «Assistente · logo · modello» | modello in uso; tooltip = indirizzo del server | — |
| Riga di presenza + `InferenceChip` | stato e velocità dal vivo | — |
| `CloudEngineChip`, `ActiveBackendChip`, `BackendStatusDots` | motore che ha risposto, raggiungibilità | — |
| Selettore Chat · Piano · Agente | modalità vera (strumenti sì/no) | — |
| `DeviceTargetSelector` | PC o telefono | — |
| Sfondo (nuvola) | manda i compiti alla coda | **dopo**: nella capsula |
| Globo (`ChatBrowserButton`) | finestra web | **dopo**: nella capsula |
| Voce (altoparlante) | risposte lette | era Material, **dopo** Lucide, nella capsula |
| `ChatSessionsMenu` | conversazioni | **dopo**: nella capsula |
| Regolazioni | pagina Motore | era `Icons.tune`, **dopo** Lucide, nella capsula |

Prima: cinque pulsanti sciolti, tre stili di icona, attaccati ai chip del
motore. Dopo: una capsula di vetro con un filo fra un pulsante e l'altro
(`_toolCluster`), in riga larga e in quella stretta.

Sotto la testata: `ChatScopeSelector`, avviso di scope in attesa, avviso di
connessione; in basso `SuggestedActionsBar` e `CloudCapCard`.

### Barra degli strumenti della vista (`chat_view_toolbar.dart`)

Compatta · Normale · Ragionamento, cerca (Ctrl+F), disposizione (dove c'è
`ChatLayoutHost`). Invariata.

### Composer (`chat_input_bar.dart`)

| Elemento | Cosa fa |
|---|---|
| `AttachedFoldersBar` | cartelle allegate alla conversazione, matita per scriverci |
| Chip degli allegati | file, agenti, skill (`@`, `/`, trascinamento, «+») |
| Barra della registrazione | tempo, annulla la dettatura |
| Microfono | detta (pressione lunga: quale microfono) |
| «+» | allega file, immagini, link |
| Campo | Invio manda, Maiusc+Invio a capo, `@` e `/` aprono i menu |
| Manda / Ferma | ferma la risposta in volo |

Prima microfono e «+» erano dischi grigi pieni fuori dal vetro; ora cerchi di
vetro col bordo lilla (il microfono si accende del suo colore mentre ascolta).

### Menu ⋯ del progetto (`project_detail_screen.dart`)

Prima: azioni, poi «KIT DEL PROGETTO» con dieci righe (anche impostazioni,
motore, sandbox e `.env`), poi «ALTRO». Icone ripetute: Identità e App
creative la stessa tavolozza, Motore e Memoria lo stesso cervello, Regole e
Thread la stessa lista. Nessun segno dei pannelli già aperti.

Dopo:

1. Azioni (verde): Apri la cartella, Pulisci, Compila, Test, Emulatore.
2. KIT DEL PROGETTO: Identità, Descrizione, Regole, Piano, App creative, Hub
   del brand.
3. ASSISTENTE: Motore AI, Memoria, Skill, Sottoagenti, Thread, Fonti.
4. SICUREZZA E AMBIENTE: Impostazioni, Sandbox dei comandi, Variabili
   d'ambiente.
5. Schede aperte / chiuse (come prima; le chiuse ora indaco).

Ogni riga ha un'icona sua (nuove in `AppIcons`: `identity`, `craftApps`,
`brand`, `rules`, `plan`, `engine`, `threads`, `sources`), la stessa della
testata del suo pannello. Un pannello già aperto in una sua finestra ha un
pallino verde sulla sua riga.

## Ctrl+Z

Com'era (provato con test):

- **Editor dei file** (pannello della chat, colonna del codice, finestra
  staccata): la cronologia era quella del campo di Flutter e sopravviveva al
  cambio di file. Aperto B dopo A, Ctrl+Z riportava il testo di A dentro B, e
  Ctrl+S lo salvava sopra B. Bug con perdita di dati.
- **Composer**: annullava solo il testo. Dopo una `@menzione` Ctrl+Z rimetteva
  «@que» lasciando la chip; una chip tolta non tornava; il campo vuoto
  iniziale non entrava nella cronologia (non si tornava a vuoto); dopo un
  invio Ctrl+Z rimetteva nel campo il messaggio già partito, come se si
  potesse annullarlo.
- **Chat**: Ctrl+Z fuori dal campo non faceva niente. L'«Annulla» di un
  compito esisteva solo come pulsante.

Com'è:

- `EditHistory<T>` (`lib/core/utils/edit_history.dart`, Dart puro): passi,
  battute unite per parola (pausa 0,9 s, spazio o a capo chiudono il passo),
  rifai, `reset`, tetto di 200.
- Editor: la cronologia sta nel `CodeEditorController`; `load()` mette un
  testo di partenza e azzera Ctrl+Z (lo usano tutti i punti che aprono o
  ricaricano un file); Tab, Invio col rientro e Sostituisci sono passi loro.
  Ctrl+Z, Ctrl+Maiusc+Z e Ctrl+Y li gestisce l'editor.
- Composer: testo e chip insieme; dopo un invio si riparte vuoti, e ↑ col campo
  vuoto rimette in bozza l'ultimo messaggio mandato (testo e chip).
- Ctrl+Z col composer vuoto (o col fuoco nella chat fuori da un campo):
  «Annulla» sull'ultimo compito che si può ancora annullare, con la conferma
  di sempre. Senza compiti da annullare, o con uno che lavora, lo dice in un
  avviso.
- Il foglio delle scorciatoie (Ctrl+/) ha una sezione «NELLA CHAT».

## Non fatto

- Rifai dell'«Annulla» di un compito (i file ripristinati non tornano).
- Ctrl+Z nei campi delle card di domanda e nella ricerca: restano quelli di
  Flutter.
