# Impostazioni: nuova architettura (macro-categorie, sottocategorie, pagine dedicate)

Data: 2026-11-19. Richiesta dell'utente: «riorganizzare le macrocategorie, poi
le sottocategorie, poi le pagine dedicate per alcune impostazioni o dei dialog;
procedi in automode con il massimo effort». Base: analisi in sola lettura delle
impostazioni (tre aree, 72 sezioni e chiavi censite) fatta lo stesso giorno.

## Perché

- Tre schede (AI, Voce, Generali) non seguono quello che una persona cerca. La
  scheda AI ha 22 sezioni in 5 gruppi, scritte due volte (layout largo e
  stretto) e scelte a mano; Generali è un contenitore misto (notifiche, avvio,
  tour, vault, identità); Voce mescola voce, orecchio, telefoni e scorciatoie.
- Chi cerca «browser», «MCP», «telefono», «progetti», «aspetto», «autonomia»
  oggi non sa in quale scheda guardare, o la cosa non c'è (autonomia e
  risparmio energetico si cambiano solo dalla plancia).
- Le sezioni pesanti e usate di rado (editor dei parametri, registro del
  server, gestione dei server MCP) allungano la scheda per tutti.

## Decisioni prese in automode (da rivedere con l'utente)

1. **Sei schede**: Motore, Agente, Strumenti, Voce, Telefoni, Sistema.
2. **Autonomia** entra nelle impostazioni (scheda Agente). La manopola della
   plancia resta come scorciatoia: scrivono la stessa chiave `autonomyLevel`
   con la stessa regola (`copyWith(autonomyLevel: …)`).
3. **Browser** (lo strumento `browser`) e **ricerca web** (SearXNG, NotebookLM)
   restano due sezioni distinte, vicine, nella scheda Strumenti.
4. **Aspetto**: niente selettore di tema (la chiave `theme` non è letta da
   nessuno e un tema chiaro completo è un lavoro a sé). La sezione Aspetto ha
   il controllo vero che esiste: risparmio energia (`powerSaveEnabled`), oggi
   solo in plancia.
5. **Telefoni**: scheda propria (collegamento, sessioni, telefono come
   microfono): non è solo voce.
6. **Chiavi morte** (`theme`, `refreshInterval`, `autoRefreshMetrics`,
   `retryFailedTasks`, `maxRetries`): non si toccano qui. Fuori ambito,
   segnalate.
7. **Servizi cloud**: la sezione sparisce su Linux; la sua unica informazione
   vera (un indirizzo Personalizzato fuori da questa macchina) diventa una
   nota ambra sotto la testata del motore. Fuori da Linux la scheda Motore
   mostra la stessa frase di oggi, col titolo «Dove gira l'AI».
8. **Nomi di classe**: `AIServicesTab` resta (è la scheda Motore) per non
   rompere 2800 righe di test senza motivo; `PreferencesTab` diventa
   `SystemTab` (file `system_tab.dart`); nuove `AgentTab`, `ToolsTab`,
   `DevicesTab`.

## Macro-categorie (schede)

Indici in `lib/features/settings/settings_tabs.dart` (`SettingsTab`), in
quest'ordine. Gli alias vecchi restano per i chiamanti: `ai = engine`,
`general = system`.

| Indice | Costante | Etichetta | Pallino di stato | Cosa risponde |
|---|---|---|---|---|
| 0 | `engine` | Motore | `aiHealthProvider` (come oggi «AI») | Con cosa ragiona |
| 1 | `agent` | Agente | nessuno | Quanto fa da solo e cosa chiede |
| 2 | `tools` | Strumenti | nessuno | Cosa può usare: web, MCP, progetti, memoria |
| 3 | `voice` | Voce | `voiceStatusProvider` (come oggi) | Come ascolta e come parla |
| 4 | `devices` | Telefoni | nessuno | Quali telefoni sono collegati e cosa fanno |
| 5 | `system` | Sistema | autostart fallito (come oggi «Generali») | Aspetto, avvio, diagnostica, informazioni |

`SettingsTab.count = 6`; `sanitize` riporta nell'intervallo 0…5.

La striscia delle schede: sei etichette con il loro pallino. Sotto 880 px di
larghezza la `TabBar` diventa scorrevole (`isScrollable: true`,
`tabAlignment: TabAlignment.start`) invece di stringere le etichette.

## Sottocategorie (gruppi e sezioni, in ordine)

Ogni gruppo ha un'intestazione con una riga di descrizione
(`SettingsGroupHeader`, nuovo). Le sezioni esistenti si riusano così come sono
(stessi widget, stesse chiavi, stesso comportamento). Le schede nuove usano la
colonna leggibile delle schede Voce e Generali di oggi
(`Breakpoints.readableForm`, `SettingsSpacing.page`), in alto a sinistra.

### Motore (`AIServicesTab`, Linux)

1. **MOTORE** — «Quale programma risponde, e dove.»
   - `EnginePicker` (tutta larghezza).
   - `RuntimeHeroCard`, con sotto la nota ambra dell'indirizzo remoto (ex
     «Servizi cloud»), solo quando il Personalizzato non è in loopback.
   - «Instradamento» (`RoutingSection`).
   - Riga di collegamento «Registro del motore» → pagina dedicata, solo con
     DS4 o Qwen e il loro script raggiungibile; a destra il riassunto
     («DS4 acceso», «DS4 acceso · 2 errori nel log»), e sotto, in ambra, il
     binario di DS4 sostituito col server acceso (era la card «Binario ds4»,
     sempre aperta). Lo stato si ri-sonda da sé ogni 3 s
     (`backendLiveStatusProvider`), anche dove non c'è la testata.
2. **MODELLI** — «Con quale modello risponde, e cosa c'è sul disco.»
   - «Modelli» (picker o nota del modello fisso).
   - «Modelli di Ollama» (`OllamaModelsSection`).
   - «Installazione di Ollama» (installa/aggiorna/scarica ed esito).
3. **IMMAGINI** — «Capire le immagini allegate e crearne di nuove.»
   - «Modello per le immagini» (`VisionModelField`).
   - «Immagini» (`ImageModelsSection`, ComfyUI).
4. **COME RISPONDE** — «Ragionamento, lunghezza e tempo di ogni uso.»
   - «Come risponde, uso per uso» (`ProfileSummary`).
   - Riga di collegamento «Parametri del modello» → pagina dedicata. Un tocco
     su una riga del riepilogo sceglie il profilo E apre la pagina su quel
     profilo.

Layout largo (Linux, `isWideDesktop`): `EnginePicker` a tutta larghezza; sotto
due colonne, ognuna un `SettingsTraversalGroup` — sinistra MOTORE (testata,
instradamento, registro), destra MODELLI (senza «Modelli di Ollama») e
IMMAGINI; poi «Modelli di Ollama» a tutta larghezza (è il blocco che cresce
coi modelli installati: nella colonna destra la allungava di uno o due
schermi) e COME RISPONDE a tutta larghezza in fondo. Layout stretto: una
colonna, sezioni richiudibili come oggi (Modelli e Modelli di Ollama aperte;
Installazione aperta con un esito da leggere o Ollama spento, come oggi).

Sulla pagina «Parametri del modello» le righe del riepilogo sono il
selettore del profilo (senza freccia, scelta esclusiva): l'editor non ha più
il suo selettore a segmenti. Il tocco su una riga nella scheda apre la
pagina già scorsa all'editor del profilo scelto.

Fuori da Linux: un gruppo MOTORE con la card «Dove gira l'AI» (la frase di
oggi) e la nota Android di oggi.

### Agente (`AgentTab`, nuova)

1. **AUTONOMIA** — «Quanto fa da solo, e quando si ferma a chiedere.»
   - «Autonomia» (nuova `AutonomySection`): i livelli di `AutonomyLevel` con
     etichetta e descrizione; scrive `autonomyLevel` come la manopola. Se le
     automazioni sono accese (`kAutomationsEnabled`) dice che da «Assistito»
     in su le pianificate partono da sole. Se l'orecchio è acceso dice che
     spegnerlo torna al livello scelto qui.
   - «Autopilota» (`AutopilotCard`).
2. **SICUREZZA** — «Cosa deve chiederti prima di agire.»
   - «Motore decisioni» (`DecisionEngineCard`).
3. **SQUADRA** — «Chi lavora ai compiti e con quale modello.»
   - «Modelli per agente» (`AgentModelsSection`).

### Strumenti (`ToolsTab`, nuova)

1. **WEB** — «Come l'assistente legge le pagine e cerca le fonti.»
   - «Browser» (`BrowserSection`).
   - «Ricerca» (`ResearchSection`).
2. **INTEGRAZIONI** — «Strumenti in più per l'agente.»
   - Riga di collegamento «Server MCP» → pagina dedicata; a destra
     «N server · M attivi», con «, K non disponibili» per i server attivi
     che non rispondono (le parole della pagina).
3. **PROGETTI E MEMORIA** — «Dove stanno i progetti e dove finisce la memoria.»
   - «Cartelle dei progetti» (nuova `ProjectRootsSection`): le cartelle
     effettive (`effectiveProjectRoots`) e «Gestisci» che apre
     `ProjectRootsSheet.show` (lo stesso foglio della plancia).
   - «Vault Obsidian» (`VaultSettingsSection`, spostato da Generali; il suo
     occhiello «VAULT OBSIDIAN» lascia il posto all'intestazione del gruppo).

### Voce (`VoiceTab`, ridotta)

- Testata di stato (come oggi).
- **QUELLO CHE ENTRA** — «Da dove ascolta e come trascrive.» Microfono,
  Trascrizione.
- **QUELLO CHE ESCE** — «Come ti risponde a voce.» Voce del Core.
- **ASCOLTO CONTINUO** — «Chiamarlo per nome senza toccare niente.» Orecchio
  sempre aperto. Se la sorgente dell'orecchio è un telefono collegato, una
  riga dice «L'orecchio ascolta dal telefono: vedi Telefoni» (a orecchio
  spento «Quando è acceso, l'orecchio ascolta dal telefono: vedi Telefoni»)
  con il passaggio alla scheda; il fuoco della tastiera va sulla scheda
  Telefoni della striscia.
- **COMANDI** — una riga di collegamento «Come si parla al Core» che apre un
  dialog (`showRoomDialog`) con le scorciatoie. Le emoji diventano icone;
  sul Mac il tasto si chiama come lo chiama `voice_key.dart`.
- Il blocco telefoni lascia la scheda (va in Telefoni).

### Telefoni (`DevicesTab`, nuova)

1. **TELEFONI COLLEGATI** — «Android e iPhone che parlano con questa
   macchina.» `LinkedDevicesPanel` (collegamento, inviti, permessi per
   telefono).
2. **IL TELEFONO COME MICROFONO** — «Da dove ascolta l'orecchio sempre
   aperto.» La scelta `micSource` e lo stato della porta audio (oggi
   `_phoneAsMicrophone` e `_earStatus` di `voice_tab.dart`), con lo stesso
   comportamento e le stesse frasi.

### Sistema (`SystemTab`, ex `PreferencesTab`)

1. **ASPETTO** — «Come appare e quanto si muove.» Interruttore «Risparmio
   energia» (`powerSaveEnabled`, stessa scrittura della riga in plancia).
2. **NOTIFICHE** — «Gli avvisi del desktop.» Notifiche di sistema.
3. **AVVIO** (solo Linux) — «Cosa succede quando accendi il computer.» Avvia
   con il computer e il suo stato.
4. **DIAGNOSTICA** — «Cosa c'è sotto, per capire un problema.» «Il tuo
   sistema» (`HardwareDiagnosticsSection`), «Osservabilità»
   (`ObservabilitySection`), riga «Registro del motore» (stessa pagina della
   scheda Motore, stessa condizione, con il binario sostituito e gli errori
   del log come in Motore).
5. **GUIDA E INFORMAZIONI** — «Rivedere il tour e sapere che versione hai.»
   Rivedi la configurazione iniziale; in fondo il marchio e la versione.

### Tastiera, lettori di schermo, tema chiaro (dalla review del 2026-11-19)

- Ogni scheda e ogni pagina si costruisce intera (`settingsWholeTabCache`):
  il Tab trova solo i controlli costruiti, e una lista pigra buttava via
  quelli scorsi in alto. `SettingsTraversalGroup` (`settings_focus.dart`):
  il Tab va nell'ordine del codice, il contenuto dopo la testata, e il
  controllo che prende il fuoco si porta in vista.
- L'intestazione di gruppo è un titolo di livello 2 col solo occhiello; la
  frase sotto è un nodo suo. Una pagina dedicata annuncia «titolo.
  sottotitolo» quando si apre; il dialog «Come si parla al Core» legge le
  scorciatoie.
- Nel tema chiaro la card è più piena (80 %), le etichette delle schede non
  scelte sono al 70 %, le scelte a segmenti e a pallino hanno colori loro:
  ogni testo sta sopra 4,5:1, ogni freccia sopra 3:1. Le sezioni che si
  aprono sul posto mostrano ⌄, le righe che aprono una pagina ›.

## Pagine dedicate e dialog

Componente comune `SettingsSubpage` (nuovo, `screens/pages/`): `Scaffold` con
lo sfondo delle impostazioni, `AppTitleBar` con `PageNavCluster` e il titolo
(`PageTitle`), una riga di sottotitolo, contenuto in colonna leggibile; Esc
torna indietro. Si apre con `Navigator.of(context).push(MaterialPageRoute)`.

| Pagina | Classe | Contenuto | Da dove si apre |
|---|---|---|---|
| Parametri del modello | `ModelParamsPage` | selettore del profilo (le righe del riepilogo), `ProfileEditor`, «Avanzato per motore», «Anteprima della richiesta», «Prova sul motore» (le ultime tre richiudibili e chiuse) | Motore → COME RISPONDE (riga e righe del riepilogo); Strumenti → Ricerca («Lunghezze e tempi della ricerca», sul profilo «Ricerca») |
| Registro del motore | `EngineLogPage` | DS4: `Ds4BinaryCard` + `Ds4LogPanel`; Qwen: il pannello del log di Qwen | Motore → MOTORE; Sistema → DIAGNOSTICA |
| Server MCP | `McpServersPage` | `McpServersSection` intera | Strumenti → INTEGRAZIONI |

Dialog: «Come si parla al Core» (Voce → COMANDI).

## Rotte, rimandi e testi

- `app_routes.dart`: `/settings/ai` e `/settings/api-keys` → Motore;
  `/settings/appearance` → Sistema; `/settings/automation` → Agente. Nuove:
  `/settings/agent`, `/settings/tools`, `/settings/voice`, `/settings/devices`,
  `/settings/system`. `route_generator.dart` smette di mandare
  `/settings/appearance`, `/settings/automation` e `/settings/api-keys` alla
  pagina «in arrivo».
- Barra laterale della chat (`sidebar_destinations.dart`): righe per Motore
  (col pallino), Agente, Strumenti, Voce, Telefoni, Sistema.
- `agent_runs_screen.dart`: il vault ora è in Strumenti.
- Un solo posto per i percorsi che l'app scrive alle persone:
  `lib/features/settings/settings_paths.dart` (`kSettingsEngine =
  'Impostazioni → Motore'`, …, e i percorsi profondi come
  `'Impostazioni → Agente → Autopilota'`). Ogni frase di oggi con
  «Impostazioni → AI / Voce / Generali» usa queste costanti (chat, autopilota,
  onboarding, plancia, vault, telefono).

## Regole per chi implementa

- Niente cambia nel comportamento delle sezioni: stessi widget, stesse chiavi
  di settings, stesse `ValueKey` usate dai test.
- I test che cercano una sezione in un'altra scheda si spostano sulla scheda
  nuova; le asserzioni restano.
- Nessuna dipendenza nuova. Nessun file locked. Stringhe in italiano.
- Gate: `dart format`, `flutter analyze` senza problemi, test della cartella
  settings e di ogni file toccato; alla fine la suite intera.

## Fuori ambito (segnalato, non fatto)

- Rimuovere le chiavi morte; selettore di tema; esportazione/backup delle
  impostazioni; motori locali su macOS/Windows; ricerca dentro le
  impostazioni.

## Verifica

- Render PNG di ogni scheda (1280 e 800 di larghezza) e di ogni pagina, con
  font Ubuntu come gli altri test PNG.
- Test di navigazione: ogni rotta porta alla scheda giusta; ogni riga di
  collegamento apre la sua pagina; il tocco sul riepilogo apre i parametri del
  profilo scelto.
