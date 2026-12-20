# Plancia a widget — design

Data: 2026-10-26. Richiesta dell'utente (via /frontend-design, poi «procedi in
automode a configurare tutto»): migliorare UX e UI della plancia; la sezione
di tutti i progetti «a griglie, a lista, info, dimensione, regolazione»; «un
container con dentro l'ultimo progetto a cui stavo lavorando, fast button»;
«notizie fetchate dal modello su dei topic che mi interessano»; «gestione
GitHub developer, gestione progetti»; personalizzare la plancia con widget,
o «creare widget da zero in base alle proprie necessità».

L'utente ha saltato le domande: le scelte marcate **[scelta mia]** sono del
progettista, non sue. Mappa del codice di partenza (main a55c37f7):
`scratchpad/recon/map.md` del 2026-10-26, riassunta qui dove serve.

## 1. Perché

Oggi la plancia (1440×900) è un Core enorme in un pannello quasi vuoto, la
scelta dell'autonomia a destra e «Progetti 2» chiuso in una riga. Per tornare
al lavoro bisogna aprire la lista, cercare il progetto, entrare nella pagina e
solo lì trovare Avvia, Chat, Agente. Niente dice dove si era rimasti, niente
porta fuori dall'app quello che succede su GitHub o nel mondo.

Il lavoro della plancia è uno: **rimetterti al lavoro in un gesto, e dirti
cosa è cambiato mentre non c'eri** — la «finestra accesa» del brand: luce
solo dove il lavoro è reale.

## 2. Obiettivi, non obiettivi, anti-obiettivi

Obiettivi
- La plancia è una griglia di widget che l'utente aggiunge, toglie, sposta e
  ridimensiona; la disposizione sopravvive al riavvio.
- Widget «Ultimo progetto»: il progetto su cui stavi lavorando, dove eri
  rimasto, e i pulsanti rapidi (Apri, Avvia, Chat, Agente, Cartella, Grafo),
  più gli altri recenti a un tocco.
- Widget «Progetti»: griglia o lista, ordinamento (recenti, nome, tipo,
  dimensione, modifiche), densità, ricerca; per ogni progetto logo, tipo,
  descrizione, ultima attività, stato git, dimensione su disco.
- Widget «Azioni rapide»: le azioni frequenti con le loro scorciatoie, scelte
  dall'utente.
- Widget «Notizie»: titoli recenti sui temi scelti dall'utente, cercati con
  SearXNG locale; il modello locale ne fa una sintesi quando la GPU è libera.
- Widget «GitHub»: PR da rivedere, le tue PR aperte con lo stato della CI,
  la CI dell'ultimo progetto, le issue assegnate — via `gh`, in sola lettura.
- «Crea widget»: widget fatti dall'utente da zero (fonte di dati + vista),
  a mano con un editor o descritti a parole all'assistente, che li propone.
- I pannelli di oggi (Core, Stato, Autonomia, Riepilogo, Progetti) diventano
  widget senza perdere niente.

Non obiettivi (in questo giro)
- Scritture su GitHub (merge, re-run, commenti, clone): solo lettura.
- Widget custom con comandi di shell o HTTP fuori dal loopback.
- Widget staccabili in finestre separate (resta solo «Progetti», come oggi).
- Rifare la chat, la pagina del progetto o la barra in alto.
- Tema chiaro della plancia.

Anti-obiettivi (sarebbe un fallimento anche se funziona)
- Una plancia piena di riquadri uguali che si accendono tutti: la luce deve
  significare lavoro reale.
- Un widget che blocca l'interfaccia (I/O sincrono in `build`, `du` sul thread
  dell'interfaccia) o che fa ridisegnare tutta la plancia a ogni tick del
  microfono.
- Notizie che occupano la GPU mentre un agente lavora, o link inventati dal
  modello.
- Un token GitHub salvato nell'app.
- Perdere la disposizione attuale dell'utente al primo avvio della nuova
  versione.

## 3. Vincoli

- Brand: palette crepuscolo di `HudTheme` (night #1E1B4B, dusk glass
  #2A2550, coral #F4634E, ember #FB923C, indigo #6366F1, violet #7C3AED,
  violetSoft #A78BFA, amber #F59E0B, ok #4ADE80, danger #EF4444), logo «Il
  sognatore». Nessun font nuovo: `pubspec.yaml` è chiuso agli asset e
  `google_fonts` scaricherebbe dalla rete; restano il sans di sistema e
  `monospace` con cifre tabulari per i numeri.
- Leggibilità: guardia `text_contrast_guard_test.dart` (bianco ≥ 55 %, niente
  accent con alpha nei testi). Danger, indigo e violet **non** si usano come
  colore di testo su vetro (3,77 / 3,18 / 2,49 : 1): per gli stati si usano
  violetSoft, ember, amber, ok, o il colore su un chip pieno con `onColor`.
- Icone: `AppIcons` (Lucide) in tutti i file nuovi.
- Movimento: rispettare `MediaQuery.disableAnimationsOf` e il risparmio
  energetico (`powerSaveEnabled`).
- File locked intoccati (`lib/main.dart`, `pubspec.yaml`, `android/app/`).
  Nessuna dipendenza nuova: `cron`, `url_launcher`, `dart_mcp`,
  `shared_preferences`, `path_provider` ci sono già.
- GPU: una inferenza per volta. Le notizie entrano nell'`InferenceGate` solo
  se il motore è su, il gate è libero e la coda di sfondo è vuota.
- Autonomia: a «Solo su richiesta» niente aggiornamenti automatici di
  notizie e GitHub (solo il pulsante).
- `WorkspaceScanner.scan` non cambia (è sincrono e lo importa anche il server
  MCP): i dati nuovi dei progetti arrivano da provider pigri accanto.

## 4. Direzione visiva

### 4.1 L'idea

**La finestra accesa.** La plancia è una stanza al crepuscolo vista da
fuori: vetro quieto ovunque, e luce solo dove c'è lavoro vero. Una sola cosa
è memorabile: il widget «Ultimo progetto», che porta l'identità del progetto
(il suo logo e il suo colore dal Kit) dentro la plancia, come una finestra
illuminata. Tutto il resto è disciplinato e silenzioso.

### 4.2 Token

Colori (ruoli, non decorazione)
| Ruolo | Valore | Uso |
|---|---|---|
| Notte | #1E1B4B | sfondo (con la griglia e la vignetta di oggi) |
| Vetro | #2A2550 a 0,55 | corpo dei widget |
| Bordo quieto | bianco 0,07 | contorno dei widget a riposo |
| Luce | coral #F4634E → ember #FB923C | unico colore d'azione e la «luce» di un widget con lavoro vero |
| Pensiero | violetSoft #A78BFA | testo di stato «al lavoro» (mai violet come testo) |
| Attenzione | amber #F59E0B | avvisi, cose da fare |
| Fatto | ok #4ADE80 | test verdi, CI passata |
| Testo | bianco 0,92 / 0,75 / 0,60 | titoli / corpo / secondario |

La «luce» di un widget: un filo di bordo coral 1 px + un alone ember molto
basso (blur 24, alpha 0,10) **solo** quando il widget ha qualcosa di nuovo e
reale (un agente al lavoro nel progetto, una PR da rivedere, notizie arrivate
dopo l'ultima occhiata). Si spegne quando la guardi (apertura o tocco).

Tipografia (sans di sistema; Ubuntu su questa macchina)
| Ruolo | Taglia / peso | Note |
|---|---|---|
| Nome del progetto nella finestra accesa | 28 / w600, interlinea 1,15 | l'unico titolo grande |
| Titolo di widget | 14 / w600, bianco 0,92 | frase normale, **niente maiuscolo spaziato** |
| Corpo | 13 / w400, 1,45 | |
| Secondario | 12 / w400, bianco 0,60 | |
| Numeri (dimensioni, contatori, orari) | monospace 12, cifre tabulari | |

Spazio e forma
- Griglia: corsie da almeno 260 px, riga unitaria 64 px, spazio 16 px.
- Raggi per gerarchia, non uno per tutto: widget 16; schede di progetto 12;
  pulsanti e chip 10; badge 6.
- Ombre: nessuna ombra grigia generica; profondità dal vetro e dalla luce.

### 4.3 Disposizione predefinita

1440×900 (4 corsie da ~334 px):
```
+------------------------------------------------------------------------------+
| barra in alto (invariata)                                                    |
+--------------------------------------------+-----------------+---------------+
| ULTIMO PROGETTO  (2×4)  ← finestra accesa  | CORE (1×4)      | AZIONI (1×4)  |
| [logo]  rete7                              |   (sfera)       | Nuovo progetto|
| Gioco Flame · ieri alle 23:40              | In ascolto ·    | Chiedi        |
| L'agente ha finito «M9 gamepad», test verdi| Qwen online     | Agenti (2)    |
| [Avvia] [Chat] [Agente] [Cartella] [Grafo] | Orecchio spento | Personalizza  |
| Recenti: meteolab_app · bp · lumenbistro |                 | Scorciatoie   |
+--------------------------------------------+-----------------+---------------+
| PROGETTI (4×5)   Griglia | Lista   Ordina: Recenti ▾   Densità   Cerca   + |
| [card][card][card][card]                                                     |
| [card][card][card][card]                                                     |
+--------------------------------------+---------------------------------------+
| NOTIZIE (2×4)                        | GITHUB (2×4)                          |
| Temi: Flutter · AI locale · Linux    | Da rivedere 1 · Le tue PR 2 · CI ✓    |
| Sintesi del modello (3 righe)        | brainiac_plus #12 Fix… CI in corso    |
| • titolo — fonte, 2 h fa             | rete7 · ultima CI passata 3 h fa     |
+--------------------------------------+---------------------------------------+
| AUTONOMIA (1×4) | RIEPILOGO DEL GIORNO (2×2) | (spazio libero: + Aggiungi)     |
+------------------------------------------------------------------------------+
| compositore agganciato (invariato)                                           |
```
L'ordine è anche l'ordine della tastiera (Tab). La riga «Stato del Core»
non è più un widget separato: il suo contenuto (umore, orecchio) entra nel
widget Core **[scelta mia]**; l'id `ribbon` resta riconosciuto e migra nel
Core. La prima riga è alta 4 righe e non 3 (deciso in corso d'opera: a 3
righe, con l'orecchio aperto, la sfera del Core scendeva a ~32 px);
Autonomia è 1×4 perché a 1×3 «Proattivo» finiva sotto il bordo.

1100×760 (3 corsie, per le regole del §5): Ultimo progetto 2×4 + Core 1×4;
Azioni da sola in una riga, allargata a 3 corsie (le azioni in fila);
Progetti 3×5; Notizie (2×4) allargata a 3 perché GitHub non entra accanto;
GitHub (2×4) e Autonomia (1×4) insieme in una riga;
Riepilogo (2×2) da solo nell'ultima riga, allargato a 3.

Sotto 560 px (1 corsia): pila nell'ordine dell'utente, ogni widget largo una
corsia e alto quanto la sua dimensione salvata; i Progetti in griglia hanno
una colonna sola.

### 4.4 Principi

1. **Luce = lavoro reale.** Nessun widget si illumina per decorazione.
2. **Un gesto per tornare al lavoro.** La finestra accesa ha un solo
   pulsante principale, «Apri»: riapre la pagina del progetto (sul compito
   dell'agente, se ce n'è uno in corso lì); gli altri pulsanti sono secondari.
3. **Dire, non decorare.** Ogni etichetta è un'informazione («ieri alle 23:40
   · test verdi»), niente sopratitoli maiuscoli, niente numerazioni finte.
4. **Calma sotto le dita.** Il movimento risponde ai gesti (spostare,
   ridimensionare, aprire); non c'è animazione d'ingresso dei widget.
5. **Mai una stanza vuota senza porta.** Ogni stato vuoto o d'errore dice
   cosa fare (avvia SearXNG, `gh auth login`, crea il primo progetto).

### 4.5 Revisione contro il «generico»

- Avevo pensato a un numero grande con etichetta piccola per i contatori:
  è il trattamento di default; i contatori restano piccoli dentro le frasi.
- Le schede tutte uguali con lo stesso raggio e la stessa ombra sono il kit
  SaaS: qui raggi per gerarchia, niente ombre grigie, e una sola finestra
  diversa dalle altre.
- Etichette maiuscole spaziate sopra ogni pannello: tolte dai widget nuovi
  (il titolo è in frase normale); i pannelli vecchi le perdono quando
  diventano widget.
- Stringhe meta con i puntini: usate solo dove separano fatti davvero
  paralleli (fonte · ora), non come ornamento.

### 4.6 Testi

Italiano, frase normale, verbi semplici, il nome dell'azione uguale ovunque
(«Avvia» sul pulsante, «Avviato» nel riscontro). Vuoti ed errori dicono cosa
fare: «SearXNG è spento: avvialo con `docker compose -f
~/ai/compose/search.yml up -d`» (pulsante «Copia comando»); «`gh` non è
collegato: esegui `gh auth login` nel terminale»; «Nessun progetto ancora:
creane uno (Ctrl+N)».

## 5. La plancia a widget

Cartella nuova `lib/features/dashboard/board/`.

- **Modello** (`board_layout.dart`, Dart puro): `TileSpan{w,h}` (corsie ×
  righe), `BoardTile{id, type, span, config}`, `BoardLayout{version: 2,
  tiles}`. `fromJson` tollerante campo per campo; un tipo sconosciuto si
  **conserva** e si mostra «Widget non disponibile» (un ritorno a una
  versione vecchia non perde i widget).
- **Migrazione** da `dashboard_sections_v1`: layout v1 di default (il caso
  dell'utente) → disposizione predefinita v2; v1 personalizzato → stessi
  tipi nello stesso ordine con le dimensioni predefinite; le sezioni nascoste
  restano fuori dalla plancia ma nel catalogo; `ribbon` confluisce nel Core.
  La chiave v1 si legge e non si cancella (ritorno indietro sicuro).
- **Una sola disposizione, pensata per 4 corsie** **[scelta mia]**. Nel
  JSON ogni widget ha un solo `span` (corsie × righe), riferito a 4 corsie.
- **Impaccamento** (`board_packing.dart`, puro): `lanesFor(width) =
  clamp(floor((W+16)/(260+16)), 1, 4)`: oltre le 4 corsie le corsie si
  allargano invece di moltiplicarsi (a 1920 restano 4, larghe ~460 px)
  **[scelta mia]**; flusso per righe che non torna mai indietro (ordine a
  schermo = ordine della lista = ordine di Tab).
  - Con meno di 4 corsie: `w` ridotto alle corsie disponibili e, quando il
    widget seguente non entra nella riga, **l'ultimo widget della riga si
    allarga a riempire il buco** (niente buchi creati dalla larghezza).
  - A 4 corsie nessun allargamento: la disposizione è quella che l'utente ha
    scelto, buchi compresi (in modifica i buchi mostrano «+ Aggiungi»).
  - Ogni widget adatta il contenuto alla larghezza che riceve (per esempio
    «Azioni rapide» in colonna quando è stretta, in fila quando è larga):
    nessuna sostituzione di dimensioni o di impostazioni per larghezza.
  - In modifica, una dimensione scelta con meno di 4 corsie si salva così
    com'è (ridotta alle corsie del momento).
- **Controller** (`board_controller.dart`): StateNotifier, chiave
  `dashboard_board_v2`, ripiego sui dati corrotti come il controller di
  oggi, scrittura con debounce 400 ms. Deviazione dal controller di oggi:
  invece della guardia di `_touched`, le modifiche fatte prima della lettura
  restano in coda e si riapplicano sulla disposizione letta, e prima della
  lettura non si scrive nulla (la guardia salverebbe «predefinita meno la
  modifica» sopra la v2 salvata).
- **Tipi nuovi su una v2 già salvata** (revisione finale della fase 1): la
  v2 porta `known`, i tipi che la build che l'ha scritta conosceva (senza
  `known`: le prime quattro tile). Alla lettura, ogni tipo di §4.3 che
  questa build disegna, non in `known` e non sulla plancia, entra al suo
  posto di progetto (prima del primo widget della plancia che lo segue in
  §4.3, altrimenti in fondo); i widget dell'utente restano com'erano. Una
  plancia uguale alla predefinita della build che l'ha scritta (mai
  personalizzata) diventa intera la predefinita di oggi, Core 1×4 compreso.
  Leggere continua a non scrivere; la scrittura dopo salva `known` = i tipi
  di oggi, così un tipo tolto dall'utente non torna.
- **Registro** (`tile_registry.dart`): `TileType{id, label, icon,
  defaultSpan, minSpan, maxSpan, removable, multiInstance, builder,
  settingsBuilder?}`, esposto come provider (i test lo sostituiscono).
- **Griglia** (`board_grid.dart`): scroll verticale → Stack di tile
  posizionati; `AnimatedPositioned` con durata zero a movimento ridotto; ogni
  widget riceve vincoli limitati dentro la cornice comune `TileFrame`
  (titolo, menu ⋯, luce).
- **Prestazioni**: il watch del livello del microfono e della presenza vive
  **solo** nel widget Core; `systemHealthWatchProvider` resta alla radice
  della plancia (togliere un widget non deve spegnere le notifiche).
- **Modifica** (stato non salvato `boardEditModeProvider`): Ctrl+Shift+P e la
  voce «Personalizza plancia» la aprono. Barra: «Aggiungi widget · Elenco ·
  Ripristina · Fine». Si trascina l'intestazione per spostare, l'angolo per
  ridimensionare (a scatti di cella); ogni widget ha il menu ⋯ (Sposta prima,
  Sposta dopo, Dimensione, Impostazioni, Rimuovi) per la tastiera. Esc esce
  dalla modifica prima di ogni altra cosa; aprire la chat la chiude. Il
  foglio «Personalizza plancia» di oggi diventa l'«Elenco» accessibile.
- **Core rimovibile** **[scelta mia]**: il compositore agganciato porta già
  alla chat; il Core si può togliere e rimettere dal catalogo.

## 6. I widget

Ogni widget: titolo, contenuto, stati (caricamento, vuoto, errore), azioni,
dati, regole.

### 6.1 Ultimo progetto (`lastProject`, 2×4, min 2×3, max 4×4)
- Contenuto: logo del progetto (`ProjectLogo`, identità del Kit) e nome in
  grande; tipo e descrizione; **dove eri rimasto** in una frase costruita
  dall'evento più recente fra quelli che l'app registra già: pagina del
  progetto aperta, ultimo messaggio di chat nel progetto, ultimo compito
  dell'agente (titolo + esito), ultima esecuzione dell'agente (verdetto).
  L'esito degli avvii manuali **non** c'è (oggi non si salva da nessuna
  parte) e non si riapre il file o la sessione di chat di prima **[scelta
  mia: fuori da questo giro]**. Pulsante principale **Apri**; secondari
  **Avvia** (solo se il progetto si avvia; apre la pagina con avvio
  automatico, il widget non possiede mai un processo), **Chat** (chat nel
  progetto), **Agente** (campo breve → coda di sfondo con `projectPath`),
  **Cartella**, **Grafo**; sotto, fino a 4 recenti come chip che lo
  sostituiscono.
- Dati: nuovo `recentProjectsProvider` (prefs `recent_projects_v1`,
  `[{path, at, why}]`, max 20, timbrato nel post-frame di
  `ProjectDetailScreen.initState`), fuso con `usageRecordsProvider`, i
  `BackgroundTask` del progetto e gli `agentRuns`. Valgono solo i percorsi
  ancora in `workspaceProjectsProvider`.
- Vuoto: «Apri un progetto e lo ritrovi qui» + i 3 progetti più recenti per
  data di modifica, se ci sono.
- Luce: un agente sta lavorando nel progetto o aspetta una tua risposta, o
  ha finito dopo l'ultima occhiata. Un compito annullato non la accende
  (l'hai fermato tu); senza un'occhiata registrata vale solo una fine
  nelle ultime 24 ore.

### 6.2 Progetti (`projects`, 4×5, min 2×4, max 4×10 per il tetto di 4 corsie; resta staccabile)
- Barra: Griglia | Lista; Ordina (Recenti, Nome, Tipo, Dimensione,
  Modifiche); Densità (Compatta, Comoda); Cerca; + Nuovo; Cartelle; Rileggi.
  Le scelte sono nella `config` del widget (la finestra staccata usa i
  default).
- Scheda (griglia): logo, nome, tipo, descrizione su 2 righe, ultima attività
  («aperto ieri»), stato git (N modifiche, ↑ commit da pushare), dimensione
  (monospace), verdetto dell'ultima esecuzione dell'agente se c'è; Avvia
  (solo se si avvia) e menu ⋯. Lo stato git vale solo se la cartella è la
  radice del suo repository, come per GitHub in §6.7 (revisione finale
  della fase 1): dentro un altro repository git risponderebbe per quello,
  ramo e modifiche di tutto l'albero, e la scheda non ne dice nulla.
- Riga (lista): stesse informazioni in colonne allineate, ordinabili.
- Dati: base `workspaceProjectsProvider`; pigri e solo per le schede visibili:
  identità e `projectGitFactsProvider` (un solo `git status --porcelain
  --branch` in coda, con timeout: modifiche e ↑ insieme; lo stato del Kit
  non si legge, nessun campo della scheda lo mostra); nuovo
  `projectSizeProvider.family` (`timeout -k 2 20 nice -n 19 ionice -c3 du
  -sb -- <path quotato>` via il runner dei comandi del progetto, uno per
  volta, tenuto in cache, ripulito al «Rileggi»); `canRun` calcolato fuori da
  `build` e tenuto in cache.
- «Avvia» sulla scheda oggi non controlla se il progetto si avvia: si corregge
  qui.

### 6.3 Azioni rapide (`quickActions`, 1×4, min 1×2, max 2×4)
- Voci tra cui scegliere (impostazioni del widget): Nuovo progetto (Ctrl+N),
  Scrivi al Core (Ctrl+K), Agenti in background (conteggio), Cartelle dei
  progetti, Personalizza plancia (Ctrl+Shift+P), Scorciatoie, Monitor di
  sistema, Esecuzioni degli agenti; Terminale, File e Automazioni solo se le
  loro funzioni sono accese.
- Ogni voce chiama il punto d'ingresso che esiste già e mostra la scorciatoia
  presa da `dashboardShortcutList` (widget e foglio d'aiuto non possono
  dire cose diverse).

### 6.4 Core (`core`, 1×4, min 1×3, max 3×5)
- La sfera e la riga di presenza di oggi più l'umore e l'orecchio della
  vecchia riga di stato; la sfera si dimensiona dai vincoli del widget.
- Tocco: apre la chat, come oggi.

### 6.5 Autonomia (`autonomy`, 1×4) e Riepilogo del giorno (`recap`, 2×2)
- Gli stessi contenuti di oggi; il Riepilogo ha uno stato vuoto («Nessun
  lavoro degli agenti oggi») invece di sparire.

### 6.6 Notizie (`news`, 2×4, min 2×3, max 4×8, più istanze)
- Impostazioni del widget: temi (chip modificabili, max 6), lingua (it/en),
  frequenza (ogni 1, 3 o 6 ore; predefinito 3 **[scelta mia]**), sintesi del
  modello sì/no.
- Prima i titoli, poi la sintesi: la ricerca SearXNG (`categories=news`,
  data di pubblicazione, solo web pubblico, doppioni tolti, ordinati per
  data) non usa la GPU e riempie subito il widget; la sintesi (3 righe +
  i titoli scelti e riscritti **per indice**) arriva quando il motore è su,
  il gate è libero e la coda di sfondo è vuota. URL e date vengono sempre
  da SearXNG, mai dal modello. Profilo `quick`, nuova `ModelUse.newsDigest`,
  `InferenceScope(ScopeKind.news)`.
- Cadenza: un gruppo di lavori `news` nel `TaskSchedulerService` (con i
  gruppi, la sincronizzazione delle automazioni non cancella più le notizie);
  aggiornamento automatico solo ad «Assistito» o «Proattivo».
- Cache: `news_cache.json` nella cartella dati dell'app (scrittura atomica).
- SearXNG spento **[scelta mia: niente ripiego su DuckDuckGo]**: senza date
  le notizie non si ordinano né si capisce quali sono nuove (la privacy non
  è il motivo: anche SearXNG interroga Bing e DuckDuckGo); «SearXNG è
  spento» + il comando da copiare.
- Link: solo http(s), nel browser esterno.
- Luce: notizie nuove dopo l'ultima occhiata.

### 6.7 GitHub (`github`, 2×4, min 2×3, max 4×8)
- Sezioni: «Da rivedere» (PR con la tua revisione chiesta), «Le tue PR»
  (aperte, con lo stato della CI), «CI dell'ultimo progetto» (repo dedotto
  dal remote `origin` del progetto), «Issue assegnate».
- Account: solo quello **attivo** di `gh` (`@me`), mostrato nell'intestazione
  del widget («come cm999club»), con l'indicazione «per l'altro account:
  `gh auth switch` nel terminale» quando `gh auth status` ne elenca più di
  uno **[scelta mia: niente `gh auth token`, nessun token passa dall'app]**.
- Dati: `GhClient` su `ProcessRunner` con kill al timeout, stdin chiuso,
  `GH_PROMPT_DISABLED=1`, solo liste di argomenti; `gh auth status`, `gh
  search prs --author=@me --state=open --json …`, `gh search prs
  --review-requested=@me --json …`, `gh run list -R owner/repo --json …`,
  `gh search issues --assignee=@me --state=open --json …`; lo stato della CI
  delle PR non è in `gh search prs`: una chiamata `gh pr view --json
  statusCheckRollup` per PR, al massimo 5. Il repo di un progetto vale solo
  se la radice git (`git rev-parse --show-toplevel`) è la cartella del
  progetto stesso (tre progetti di `agent_workspace` stanno dentro il repo di
  BrainiacPlus e non hanno un repo loro). Cache
  `github_cache.json`. Aggiornamento ogni 10 minuti mentre la plancia è
  visibile e l'autonomia non è «Solo su richiesta»; sempre il pulsante.
- Sola lettura **[scelta mia per questo giro]**; i link aprono solo
  `https://github.com/...`. Nessun token nell'app: `githubAccessToken` e
  `githubUsername` restano ritirati.
- Errori: `gh` assente → come installarlo; non collegato → «esegui `gh auth
  login` nel terminale» (l'app non fa mai il login da sola).
- Luce: una PR aspetta la tua revisione, o una CI è fallita.

### 6.8 Widget da zero (`custom`, più istanze)
- **Specifica** (JSON, validata con `Schema.validate` di `dart_mcp` prima di
  salvarla): `{title, source, view, refreshSeconds}`.
  - Fonti (solo livello A **[scelta mia]**): `metrics` (una serie delle
    metriche dell'app: CPU, RAM, GPU, disco, rete…), `http` (JSON da un
    indirizzo **loopback**, con un percorso tipo `a.b[0].c`), `file` (un
    estratto di un file di testo **dentro la cartella di un progetto noto, o
    scelto a mano col selettore di file**, poi vagliato da `appFileRefusal`
    e da un filtro dei nomi segreti: `*secret*`, `*token*`, `*credential*`,
    `.netrc`, `.docker/config.json`, `*.env`) **[scelta mia]**,
    `project` (un campo di un progetto: modifiche git, dimensione, ultimo
    esito), `text` (markdown statico), `links` (una lista di collegamenti).
  - Viste: `number` (con unità e soglie), `gauge`, `sparkline`, `list`,
    `text`, `status` (spia con soglie).
  - I colori scelti dall'utente si controllano col contrasto (`contrastRatio`,
    `onColor`).
- **Due modi di crearlo**
  1. Editor: «Aggiungi widget → Crea widget»: fonte, vista, titolo, frequenza,
     con anteprima dal vivo.
  2. A parole: nella chat chiedi «fammi un widget che…»; l'assistente usa il
     nuovo strumento `propose_widget` (solo in conversazione, classe
     `appStateMutation`, proposte in sospeso con un tetto), e la proposta
     compare in modifica come widget «da accettare». L'assistente **non**
     può proporre fonti `file` (il modello legge anche titoli e pagine web
     non fidati) **[scelta mia]**.
- Più avanti, con una decisione dell'utente: fonti `command` (comandi di sola
  lettura, conferma per widget) e HTTP fuori dal loopback.

## 7. Verifica

- Test puri: impaccamento e corsie, tolleranza del JSON v2, migrazione v1→v2
  (default, personalizzato, nascosti, id sconosciuti), corsa e debounce del
  controller.
- Matrice widget × dimensioni: ogni tipo a ogni dimensione ammessa, da 1 a 6
  corsie, senza eccezioni né titoli tagliati.
- Plancia a 320, 560, 768, 1079, 1100, 1280×720, 1440×900 senza eccezioni.
- Isolamento dei ridisegni: i tick del livello ridisegnano solo il Core.
- Modifica: trascinare per spostare e ridimensionare; menu da tastiera; Esc.
- Guardie: palette (`hud_palette_guard_test`) e icone Lucide estese a
  `board/`; contrasto dei titoli dei widget.
- PNG su richiesta (`DASHBOARD_PNG=<cartella>`, fuori dal gate): 1440×900,
  1280×720, 1100×760, 560×900, 375×812; stati: predefinito, modifica,
  progetti griglia/lista/tanti/nessuno, notizie in caricamento/errore/SearXNG
  spento, GitHub senza gh/non collegato/collegato, un widget custom. Il
  prototipo verificato è `scratchpad/dashboard_png_test.dart`.
- Alla fine: prova dal vivo con `flutter run -d linux` e screenshot.

## 8. Ordine dei lavori

Un branch per passo, tre gate verdi prima di ogni `merge --no-ff` su main,
push a gate verdi (automode).

Fase 1 — la plancia e i primi widget
1. Harness PNG e PNG di partenza (solo test).
2. Il Core diventa un widget che possiede il livello del microfono (nessun
   cambio visivo).
3. Modello e impaccamento (puro, non collegato).
4. Controller con la migrazione v1 (non collegato).
5. Registro e griglia al posto delle due colonne; il foglio «Personalizza»
   lavora sulla v2; test della plancia riscritti; guardie estese.
6. Modalità modifica: aggiungi, togli, ridimensiona, catalogo, menu da
   tastiera, Esc.
7. «Avvia» sulla scheda solo se il progetto si avvia (provider in cache).
8. Le schede mostrano il logo del progetto.
9. Progetti recenti e `lastProjectProvider`.
10. Widget «Ultimo progetto».
11. Widget «Azioni rapide».
12. Sonda della dimensione dei progetti.
13. Widget «Progetti»: griglia/lista, ordinamento, densità, ricerca.

Fase 2 — fuori dall'app
14. Gruppi di lavori nel `TaskSchedulerService`.
15. Ricerca notizie SearXNG con le date.
16. `ModelUse.newsDigest` e `ScopeKind.news` (da soli: toccano enum condivisi
    e i test di parità).
17. Servizio di sintesi e cache delle notizie.
18. Widget «Notizie».
19. `GhClient`.
20. Dal progetto al repo (remote `origin`).
21. Widget «GitHub».

Fase 3 — widget da zero
22. Specifica e validazione.
23. Widget custom ed editor.
24. Strumento `propose_widget`.
25. Documenti: righe della «Mappa» in `.claude/CLAUDE.md` per `board/`,
    `news/`, `github/`; la deriva `GlassmorphismDecoration` (PR a parte).

## 9. Scelte del progettista (da rivedere se l'utente vuole)

1. Il Core si può togliere (il compositore agganciato porta già alla chat).
2. Notizie: niente ripiego su DuckDuckGo quando SearXNG è spento.
3. Notizie: ogni 3 ore, solo ad «Assistito»/«Proattivo», sintesi solo a GPU
   libera; i titoli arrivano subito.
4. GitHub: sola lettura in questo giro.
5. Widget da zero: solo fonti di livello A (niente shell, solo loopback).
6. Icone Lucide nei widget nuovi; i pannelli vecchi passano a Lucide quando
   diventano widget.
7. Massimo 4 corsie: su schermi larghi le corsie si allargano; sotto le 4
   corsie l'ultimo widget di una riga riempie il buco.
8. La riga «Stato del Core» confluisce nel widget Core.
9. «Dove eri rimasto» usa solo eventi già registrati; niente esito degli
   avvii manuali né ripristino del file o della chat aperti.
10. GitHub: solo l'account attivo di `gh`.
11. Fonte `file` solo dentro i progetti o scelta a mano; l'assistente non può
    proporla.

## 10. Esito della fase 1 (2026-10-27)

Passi 1-13 su main (piano `docs/superpowers/plans/2026-10-26-dashboard-board.md`,
revisione finale per aree con scettici). Dove il lavoro si è scostato da
questo documento, il testo sopra è già corretto; qui le scelte in più:

- Schede dei progetti comode: i fatti stanno su due righe (attività ·
  modifiche · ↑N; dimensione a sinistra, verdetto a destra); compatte: una
  riga, con priorità verdetto > dimensione > modifiche > ↑N > attività, e
  quello che non entra non si costruisce.
- Sotto i 400 px la barra dei Progetti tiene ricerca e conteggio e piega il
  resto in ⋯; sotto i 600 px i pulsanti secondari di «Ultimo progetto»
  diventano icone.
- «Azioni rapide» larga (da 2 corsie) mostra le azioni come schede in una
  griglia di 2-3 colonne che riempie il widget.
- «Avvia» su «Ultimo progetto» tiene il posto mentre si controlla se il
  progetto si avvia, così i pulsanti non scivolano sotto il cursore.
- La finestra staccata dei Progetti non mostra attività né verdetto (non
  apre una seconda coda né un secondo grafo) e il suo menu ha solo «Apri» e
  «Apri la cartella».
- Debito rimasto (chiedere prima di sistemarlo): elenco nella sezione «Debt
  left by phase 1» del piano.
