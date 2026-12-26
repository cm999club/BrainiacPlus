# Nuovo progetto: scegli cosa creare, due domande, parti

Data: 2026-12-25 · Richiesta dell'utente: creazione e gestione di un progetto
più intuitive, da computer (Linux, macOS, Windows) e da telefono; deve sempre
restare possibile creare progetti di ogni tipo. Sostituisce le schermate di
`2026-10-09-new-project-v2-design.md`; la creazione vera (cartella, file, git,
verifica, agente) resta quella.

## Il problema

| Prima | Perché confondeva |
|---|---|
| Si partiva da un tipo e da uno stack | chi vuole un logo o un'app non parla di «ricette» |
| Il piano mostrava quindici impostazioni insieme | quasi tutte avevano già la risposta giusta |
| Il telefono aveva tre modelli suoi | un elenco diverso da quello del computer |
| La pagina di un progetto di soli file si apriva su mappa del codice e git | due pannelli senza niente da dire |

## Il percorso

1. **Cosa vuoi creare?** Una riga dove scriverlo e una galleria di 35 cose
   (`ProjectOutcome`): un reel, un logo, un preventivo, un sito, un bot
   Telegram, un progetto vuoto. Le parole portano in cima le schede giuste;
   l'assistente sceglie solo quando nessuna scheda corrisponde.
2. **Di cosa parla?** (o «Cosa deve fare?»). La frase, qualche scelta con un
   tocco (formato, durata, tono), i file che ci sono già. Il nome si scrive da
   solo ed è sempre libero. Tutto ha una risposta di partenza: «Crea» è
   premibile subito.
3. **Si crea**, col passo in corso, e si finisce sulla prima cosa da chiedere
   all'assistente.

## Scelte

- **La cosa da creare viene prima dello stack.** La ricetta, la cartella e i
  comandi seguono dalla scelta. Cartella, tipo, stack, database, app e
  istruzioni per l'agente stanno in «Altre opzioni»: ogni tipo di progetto si
  imposta ancora a mano.
- **Un elenco solo**, in Dart puro (`project_outcome.dart`): galleria del
  computer, telefono Android, iPhone, elenco dei progetti e punti di partenza
  leggono da lì. Gli id dei modelli di prima (`reel`, `logo`, `deck`…) restano
  gli stessi, così un telefono non aggiornato crea ancora.
- **Quello che si è scelto resta scritto**: in `brief.md` per chi lavora e in
  `.brainiac/project.json` (`outcome`) per l'app.
- **Il materiale va in `inbox/`**, copiato: gli originali non si toccano.
- **Il progetto si riconosce da cosa fa**: copertina con l'ultima immagine
  finita, o il disegno di cosa si crea; «Reel o storia», non «generic», e
  «Bot Telegram · Node», non «Node».
- **La pagina di un progetto di file si apre su «I tuoi file»** (finiti, in
  lavorazione, dati da te), senza Avvia, stack, grafo e modifiche di git: per
  un video resta «Genera il video 3D». Un fotogramma di prova non è un lavoro
  finito e non fa da copertina. I progetti di codice tengono mappa e git al
  loro posto.
- **Il nome resta quello scritto.** La cartella ne ha uno suo
  (`caffe_del_mattino`), l'app mostra «Caffè del mattino» ovunque, e «Cambia
  nome» nel menu ⋯ cambia il nome senza spostare la cartella.
- **Dal telefono si crea tutto.** I progetti di file da ogni telefono
  collegato; quelli che eseguono comandi (app, bot, codice) solo con «Può far
  lavorare l'agente». Senza, la scheda si vede col lucchetto e dice quale
  interruttore accendere: nasconderla faceva credere che non si potesse.

## Il protocollo col telefono

| Metodo | Cosa porta |
|---|---|
| `project.recipes` | `groups`, `outcomes` (scelte, parole per la ricerca, prime richieste, `runs`), `canRunAgent`; più `recipes` per i telefoni di prima |
| `project.create` | `outcome`, `description`, `choices`, `name` facoltativo, `autoName`, `start` → risponde subito `{creation}` |
| `project.creation` | `{creation}` → `running` coi passi, `done` col percorso, `failed` col motivo, `unknown` se l'app è ripartita |

Un progetto Flutter ci mette minuti e una richiesta del telefono scade prima:
per questo la creazione si segue invece di aspettarla. Se il telefono si
scollega, il computer va avanti. Le fixture `session_project_recipes.json` e
`session_project_creation.json` tengono d'accordo Dart e Swift.

## Sistemi

| | Provato | Non provato |
|---|---|---|
| Linux | logica, schermate (test e PNG), app aperta e usata davvero: galleria, ricerca, creazione, pagina, elenco | il render 3D, che chiede Blender |
| macOS, Windows | nessuna prova in locale; `test/macos/new_project_on_mac_test.dart` e `test/windows/new_project_on_windows_test.dart` creano un progetto vero e buttano nel cestino una cartella a metà, nei workflow | l'app aperta a mano |
| Android | schermate e protocollo (test e PNG) | un telefono vero |
| iPhone, iPad | protocollo (`swift test` su Linux); le schermate le compila e le fotografa `ios-build` | un iPhone vero |

## Fuori da qui

- Dall'iPhone non partono ancora foto e video: si mettono in `inbox/` dal
  computer, e la schermata lo dice.
