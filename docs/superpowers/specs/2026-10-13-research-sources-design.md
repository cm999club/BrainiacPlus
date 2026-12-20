# Ricerca e fonti per il contesto di progetto — design

Data: 2026-10-13 · Stato: approvato (scelte dell'utente in chat, poi
«procedi» = delega autonoma) · Branch: `claude/agent-search-sources-improvement-e23a5c`

## Obiettivo

Far sì che l'assistente **approfondisca** regole, descrizione, skill e piano
di un progetto con fonti vere dal web (e, se l'utente lo attiva, da
NotebookLM), e che ogni modifica arrivi come **proposta con diff e fonti
citate** che l'utente accetta, modifica o scarta.

## Stato di partenza (verificato nel codice)

- `search` = DuckDuckGo Instant Answer + Wikipedia opensearch
  (`web_search_service.dart`): su domande tecniche torna quasi sempre vuoto.
- `fetch` = corpo HTTP grezzo, tagliato a 8000 caratteri
  (`ai_chat_controller.dart` `_fetchUrl`): di solito solo `<head>`, script e
  CSS. Nessun controllo dello status.
- Nessuna fonte registrata: `graph_recorder` e la coda saltano search/fetch.
- Nessun flusso «migliora con AI» nei pannelli Regole, Memoria, Skill, Piano.
  L'agente può scrivere `rules.md`, `plan.md`, `skills/*.md` solo col
  `write_file` generico, senza revisione.
- La descrizione non esiste dopo la creazione: sta in `pubspec.yaml` o
  `package.json`, non ha editor e non entra nel prompt.
- `nlm` 0.8.4 (`~/.local/bin`) è installato e autenticato;
  `nlm notebook query <id> <domanda> --json` restituisce `answer` e
  `references[{source_id, citation_number, cited_text}]`.

## Decisioni (scelte dell'utente)

1. **Ibrido**: motore locale di default; NotebookLM opzionale, attivato per
   singolo progetto.
2. **Search locale = SearXNG su loopback + ripiego** DuckDuckGo HTML e
   Wikipedia.
3. **Proposte da approvare**: pulsante «Approfondisci» in ogni pannello; in
   più l'agente può proporre di sua iniziativa durante una run, ma solo come
   proposta. Mai scrittura diretta su regole, descrizione, skill e piano.
4. **NotebookLM**: un notebook per progetto + notebook «biblioteca» condivisi
   (sola lettura, interrogati da tutti i progetti).
5. **Approccio B**: pipeline guidata dall'app a passi fissi; il modello
   locale fa solo compiti brevi. NotebookLM è una fonte in più, non il
   motore.

## 1. Fondamenta della ricerca

### Search

`WebSearchService` diventa una catena di provider, provati in ordine:

1. **SearXNG** — `GET {endpoint}/search?q=…&format=json`, default
   `http://127.0.0.1:8888`. Container in `~/ai/compose/search.yml`: immagine
   `searxng/searxng` a tag fisso, porta `127.0.0.1:8888:8080` (mai
   `0.0.0.0`), `settings.yml` con `formats: [html, json]`, limiter spento.
   Motori: google, bing, duckduckgo, brave, github, stackoverflow, mdn.
2. **DuckDuckGo HTML** — `https://html.duckduckgo.com/html/?q=…`, parser dei
   link `result__a` (l'URL vero sta nel parametro `uddg`).
3. **Wikipedia** opensearch, come oggi.

Un provider che fallisce porta zero risultati, mai un errore. La catena si
ferma al primo provider che dà almeno 3 risultati. `SearchResult` guadagna
`provider`; l'output del tool dice quale provider ha risposto. L'endpoint
SearXNG si imposta in Impostazioni → AI → «Ricerca» (validato come
loopback, come gli altri endpoint dell'app).

### Fetch leggibile

Nuovo `readable_page.dart` (puro, `package:html`, publisher verificato
`tools.dart.dev`, licenza MIT — ammesso dalla regola delle dipendenze):

- `text/html`: rimuove `script, style, noscript, svg, nav, header, footer,
  aside, form, iframe`; usa `<main>`, poi `<article>`, poi `<body>`; rende
  titoli come `#`, liste come `-`, `<pre>` come blocchi di codice, link come
  `[testo](url)` assoluti; spazi compressi; `<title>` in testa.
- JSON, `text/plain`, Markdown: passano invariati.
- Status non 2xx: `ok: false` con `HTTP <codice>`.
- Decodifica: charset dell'header, poi UTF-8 con `allowMalformed`.

Il tetto del tool resta 8000 caratteri, ma di testo utile. Lo stesso fetch
serve la pipeline (tetto suo, 6000 caratteri per fonte).

### Registro fonti

`.brainiac/sources.json` (lista JSON, `ProjectSourcesService`). Voce:
`id` (`src-` + FNV-1a a 32 bit dell'URL, 8 cifre esadecimali), `url`,
`title`, `provider`
(`searxng | ddg | ddg-instant | wikipedia | notebooklm | agent | manual`),
`addedAt`,
`excerpt` (≤ 600 caratteri: la nota del passo 3 o il testo citato da
NotebookLM), `usedBy` (id delle proposte). Lo stesso URL non entra due
volte: si aggiorna `usedBy`.

Entrano solo le fonti citate da una proposta, più quelle aggiunte a mano.
Una fonte non manuale senza più proposte che la usano si toglie quando la
proposta viene scartata. Accettare una proposta tiene le sue fonti.

Pannello **«Fonti»** (voce del menu ⋯ del progetto): elenco con titolo,
dominio, provider, data, estratto; apri nel browser, rimuovi,
«Aggiungi URL» (fa un fetch e prende il `<title>`). Lì vive anche il
collegamento a NotebookLM (sezione 5).

## 2. Descrizione come campo vero

`.brainiac/description.md` (`ProjectDescriptionService`). Se manca, si legge
quella di `pubspec.yaml` / `package.json` come oggi (sola lettura). Salvare
dal pannello scrive sempre `description.md`; i manifest del linguaggio non si
toccano.

Entra nel prompt come primo blocco di `projectAssistantContext`:
`PROJECT DESCRIPTION: …` (cap 1200 caratteri). Pannello «Descrizione» nel
menu ⋯ (editor + Salva + «Approfondisci»); il sottotitolo della schermata
progetto usa la stessa fonte.

## 3. Pipeline «Approfondisci»

`ResearchPipeline` (servizio puro nelle dipendenze: LLM, search, fetch,
NotebookLM iniettati) + `researchControllerProvider` (uno per l'app: una
ricerca alla volta; una seconda richiesta viene rifiutata con «c'è già una
ricerca in corso su <progetto>»).

Input: progetto, campo (`rules | description | plan | skill`), per le skill
il nome (esistente o nuovo), un **focus** facoltativo scritto dall'utente,
`useNotebook` e `deep` (solo con NotebookLM collegato).

Passi:

1. **Domande** (1 chiamata LLM, temperatura 0.2). Il prompt contiene: campo
   e contenuto attuale, descrizione, blocco stack, focus, e la data di
   oggi (`OGGI: AAAA-MM-GG`, dall'orologio della pipeline: il modello conosce
   la data del suo addestramento, non il giorno). Chiede query che puntino
   alla documentazione ufficiale e portino l'anno corrente. Risposta JSON
   `{"questions": [≤3], "queries": [≤4]}`. Illeggibile → una sola query dal
   focus, o dal nome del progetto + stack.
2. **Raccolta** (nessuna chiamata LLM). Per ogni query: search, URL
   deduplicati, scelti a turno tra le query fino a 6. Fetch leggibile
   (rete in parallelo, max 3 insieme). Con NotebookLM: prima, se `deep`,
   `nlm research start --mode deep --notebook-id <id> --auto-import`
   (altrimenti `--mode fast`) sulla prima query; poi `nlm notebook query`
   per ogni domanda sul notebook del progetto e su ogni KB condivisa. Ogni
   risposta diventa una fonte `notebooklm` (estratto = risposta + testi
   citati; URL = quello della fonte NotebookLM quando noto, altrimenti il
   link del notebook).
3. **Note** (1 chiamata LLM per fonte web; le risposte di NotebookLM sono
   già note). «Da questa pagina estrai solo ciò che risponde alle domande,
   massimo 5 punti, oppure scrivi IRRILEVANTE». Registra versione e data di
   pubblicazione o aggiornamento che la pagina dichiara (senza inventarle);
   anche questo prompt porta `OGGI:`. Le irrilevanti cadono.
   Nessuna nota rimasta → la ricerca finisce con «nessuna fonte utile»,
   senza proposta.
4. **Proposta** (1 chiamata LLM). Riceve contenuto attuale + note numerate
   `[1]…[n]`. Restituisce il **contenuto completo nuovo** in un blocco
   ```` ```content ```` e una `MOTIVAZIONE:` a punti con i rimandi `[n]`. Il
   file resta pulito: le citazioni stanno nella motivazione e nel registro
   fonti, non nel testo che entra in ogni prompt. Anche questo prompt porta
   `OGGI:`; se le note discordano su una versione vince la più recente e
   quella della fonte ufficiale, e una versione già nel contenuto attuale non
   viene mai sostituita da una più vecchia (prova dal vivo: una ricerca su
   «state management» scriveva «Riverpod 2.0» da un tutorial del 2022 con le
   pagine riverpod.dev 3.0 fra i risultati).
   Regole per campo:
   - `plan`: righe `- [ ]` / `- [x]`; ogni passo già fatto dell'originale
     deve sopravvivere identico — se manca, l'app lo rimette in testa.
   - `skill`: prima riga = sommario di una riga (è ciò che entra
     nell'indice).
   - `description`: ≤ 1200 caratteri.
   - Contenuto identico all'attuale → nessuna proposta («niente da cambiare»).
5. **Salvataggio**: la proposta va in `.brainiac/proposals/`, le fonti usate
   nel registro con `usedBy`. Notifica in-app al termine.

Ogni chiamata LLM passa da `InferenceGate`: prima aspetta che finisca la
chiamata della chat o dell'agente in primo piano che sta girando
(`whenIdle`, interrotto da «Ferma»), poi fa `enter/leave` attorno alla
propria — la GPU regge un'inferenza per volta, e la ricerca non deve
rubarla a una conversazione in corso. Il tetto di silenzio parte dopo
`enter`, non durante l'attesa. Per il resto è lavoro in primo piano avviato
dall'utente: gli agenti in background aspettano. Tetti: 120 s di silenzio
fra un pezzo di risposta e l'altro (la chiamata è letta in streaming: un
modello lento che continua a scrivere non scade, uno fermo sì; il
ragionamento `<think>` viene tolto prima che la risposta arrivi ai parser),
30 s per leggere una pagina (dalla connessione all'ultimo byte; una pagina
che scade si salta), 15 minuti per l'intera ricerca (deep di NotebookLM
escluso dal conteggio mentre attende Google, con tetto suo di 8 minuti).
Annullabile a ogni passo, anche nel mezzo della lettura di una pagina.

Avanzamento visibile nel pannello: `Domande · Cerco 2/4 · Leggo 3/6 ·
NotebookLM 1/2 · Scrivo la proposta`.

## 4. Proposte

`ContextProposal` in `.brainiac/proposals/<id>.json`: `id`, `field`,
`skill` (slug, solo per le skill), `origin` (`research | agent`), `focus`,
`createdAt`, `baseContent` (il contenuto da cui è partita), `content`,
`rationale`, `sourceIds`. `ProjectProposalsService`: `list`, `forField`,
`save`, `accept`, `discard`.

- Più proposte per lo stesso campo possono convivere; il pannello mostra la
  più recente e il numero delle altre.
- **Accetta**: scrive tramite il servizio del campo (`ProjectRulesService`,
  `ProjectDescriptionService`, `ProjectPlanService`, `ProjectSkillsService`)
  e cancella la proposta. Se il campo è cambiato rispetto a `baseContent`,
  prima di scrivere mostra l'avviso «il campo è cambiato dopo la proposta»
  e il diff contro il contenuto **attuale**.
  Le regole si scrivono sempre in `.brainiac/rules.md`, come fa oggi il
  pannello Regole: un `CLAUDE.md`/`AGENTS.md` adottato fa da contenuto di
  partenza, ma non viene mai sovrascritto.
- **Modifica**: apre il contenuto proposto nell'editor del pannello;
  salvare = accettare.
- **Scarta**: cancella la proposta e pulisce le fonti orfane.

UI (in ogni pannello: Regole, Descrizione, Skill, Piano): banner
«Proposta · 5 fonti · da ricerca|dall'agente · 13/10» → **Rivedi**: diff a
righe (`line_diff.dart`, LCS puro, rosso/verde, righe invariate compresse),
motivazione con `[n]` (testo semplice, non cliccabili: il numero è la
posizione nell'elenco fonti, che si apre), elenco fonti; pulsanti Accetta / Modifica
/ Scarta. Una riga d'avviso compare se il campo è cambiato dopo la proposta e
se la proposta toglie più di metà delle righe di testo attuali («La proposta
toglie più di metà del testo attuale»). Sopra l'editor, «Approfondisci» apre un dialogo con focus
facoltativo e, se il progetto ha NotebookLM, le spunte «Usa NotebookLM» e
«Ricerca profonda (~5 min)». Entrambe partono spente: la ricerca di
NotebookLM aggiunge al notebook del progetto le fonti che trova, una modifica
dell'account Google, e il sottotitolo della spunta lo dice.

### Proposte dell'agente

Nuovo tool `propose_update` (Agent, Piano, background, team):
`field`, `skill` (opzionale), `content` (contenuto completo nuovo),
`reason`, `sources` (URL). Crea una proposta `origin: agent`; le fonti
entrano nel registro come `agent` (titolo = dominio); l'elenco `sources` si
divide sugli spazi, non sulle virgole (valide in un URL). Risposta del tool:
«Proposta salvata: la vede l'utente nel pannello <campo>». Con già 5
proposte `origin: agent` in attesa per lo stesso campo (per nome, per le
skill) il tool rifiuta: «Ci sono già 5 proposte dell'agente in attesa per
<campo>: aspetta che l'utente le riveda».

`ExecutionPolicy` vieta all'agente di scrivere `.brainiac/rules.md`,
`.brainiac/description.md`, `.brainiac/plan.md`, `.brainiac/skills/`,
`.brainiac/proposals/`, `.brainiac/sources.json`, `.brainiac/research.json`;
il rifiuto indica `propose_update`. `memory.md` resta scrivibile (`remember`).
Il prompt del runner aggiunge una riga: se nel lavoro emerge qualcosa che
appartiene a regole, descrizione, skill o piano, proporlo con
`propose_update` citando le fonti.

## 5. NotebookLM

`NotebookLmClient` guida la CLI `nlm` con `Process.run` e `--json`
(binario cercato come fanno i server MCP: `~/.local/bin` & co.). Non passa
dal client MCP dell'app: timeout di 30 s e ricerche da minuti non vanno
d'accordo, e il 27B guida male tool asincroni lunghi.

Operazioni: `available()` (binario presente + `nlm notebook list` riuscito),
`listNotebooks`, `createNotebook(title)`, `query(id, domanda)`,
`research(id, query, deep)`, `addUrls(id, urls)`, `sources(id)` (per
risalire a titolo e URL delle fonti citate). Errori tipati: `missing`,
`authExpired` (messaggio: esegui `nlm login` nel terminale), `failed`. Un
errore di NotebookLM non ferma mai la ricerca: si prosegue con le fonti
locali e l'avanzamento lo dice.

- **Per progetto**: `.brainiac/research.json` `{"notebookId": …,
  "notebookTitle": …}`. Nel pannello Fonti: «Collega NotebookLM» → scegli
  un notebook esistente o creane uno («BrainiacPlus · <progetto>»).
  Al collegamento un dialogo dice cosa esce dalla macchina: le domande di
  ricerca (generate dal modello locale da descrizione e campo) e gli URL
  delle fonti vanno a Google; il codice del progetto no.
  «Invia fonti al notebook» manda gli URL del registro (`addUrls`).
- **KB condivise**: Impostazioni → AI → «Ricerca» → elenco dei notebook
  (da `listNotebooks`) con spunta «biblioteca». Salvate nelle impostazioni
  estese (`researchSharedNotebooks`). Interrogate solo quando la ricerca usa
  NotebookLM, cioè solo nei progetti collegati.
- Stessa sezione impostazioni: endpoint SearXNG con stato (raggiungibile /
  spento) e stato di NotebookLM (assente / accesso scaduto / pronto), che
  chiede solo il pulsante «Controlla NotebookLM» e tiene per la sessione.

## Error handling

- Letture difensive come i servizi fratelli: file assenti → vuoto; JSON
  corrotto → lista vuota, file non sovrascritto finché l'utente non salva.
- Ogni passo della pipeline ha un esito tipato (`ok`, `noSources`,
  `nothingToChange`, `cancelled`, `modelUnavailable`, `timedOut`) mostrato
  in italiano nel pannello; mai una proposta inventata.
- Search e fetch non lanciano: un provider giù contribuisce zero.

## Testing

- Puri: `readable_page` su pagine catturate (pub.dev, MDN, README GitHub,
  pagina con solo script), parser SearXNG e DDG HTML, parser delle domande e
  della proposta, `line_diff`, regola «passi fatti sopravvivono» del piano.
- Servizi su cartelle temporanee: sorgenti, proposte (accept con base
  cambiata, discard con fonti orfane), descrizione con ripiego sui manifest.
- Pipeline con LLM, search, fetch e NotebookLM finti: percorso felice,
  nessuna fonte utile, niente da cambiare, NotebookLM in errore, annullo.
- Executor: `propose_update`, divieto di scrittura con messaggio.
- Widget: banner proposta, revisione (diff + Accetta/Scarta), dialogo
  Approfondisci.
- Dal vivo: container SearXNG su, una ricerca vera sulle regole di un
  progetto sandbox con llamacpp; una query vera su un notebook.

## Ordine dei commit (una responsabilità ciascuno)

1. `fetch` leggibile (+ `package:html`).
2. Catena di search con SearXNG e DDG HTML; `~/ai/compose/search.yml` nel
   repo `~/ai`.
3. Registro fonti + pannello Fonti.
4. Descrizione come campo (servizio, prompt, pannello).
5. Proposte: modello, store, `line_diff`, revisione nei pannelli.
6. Pipeline «Approfondisci» + controller + dialogo.
7. `propose_update` + divieti di scrittura.
8. NotebookLM: client, impostazioni, collegamento, integrazione nel passo 2.

## Fuori scope

Modalità Chat senza tool (resta com'è); embeddings/RAG sul registro fonti;
sincronizzazione automatica del registro verso NotebookLM; Android
(`nlm` e SearXNG sono della workstation; su Android la catena parte da DDG
HTML).

## Esito (2026-10-18)

Costruito in 10 task più una revisione finale. Cosa è diverso da quanto
scritto sopra, cosa è stato misurato, cosa resta aperto.

### Corretto rispetto al testo sopra

- **Licenza di `package:html`: MIT**, non BSD-3 (lo dice il LICENSE del
  pacchetto). Resta ammessa dalla regola delle dipendenze (publisher
  verificato, licenza permissiva).
- **Id delle fonti**: `src-` + FNV-1a a 32 bit dell'URL in 8 cifre
  esadecimali (`-2`, `-3` solo se due URL diversi danno lo stesso hash), non
  `src-<n>`. Lo stesso URL ha sempre lo stesso id, un id non passa mai a un'altra
  pagina, e le proposte citano le fonti per id.
- **Provider reali**: `searxng`, `ddg`, `ddg-instant`, `wikipedia` (la catena
  di ricerca), `notebooklm`, `agent`, `manual`; `web` solo se un risultato
  non porta il suo.
- **Eccezione del piano**: i file di contesto non si scrivono, ma l'agente può
  spuntare un passo di `.brainiac/plan.md` con `edit_file` se cambia soltanto
  `[ ]` in `[x]` (stesso numero di righe, nient'altro): l'agente di «Nuovo
  progetto» deve poter segnare le funzioni finite. Ogni altra modifica del
  piano (`write_file`, riscrittura, de-spunta) è rifiutata col rimando a
  `propose_update`.
- **`propose_update` non esiste nella sandbox**: non c'è un progetto con un
  pannello che riveda la proposta. Non è nello schema, non è nel prompt e
  l'executor lo rifiuta. In Plan mode funziona come `remember` (non cambia
  nessun file del progetto): scelta accettata.
- **NotebookLM**: lo stato lo controlla soltanto il pulsante «Controlla
  NotebookLM» (il risultato resta per la sessione); né la schermata né la
  ricerca chiamano `nlm` per conto loro. Annullando una ricerca il processo
  `nlm` in corso viene ucciso, e `gather` controlla il segnale prima di ogni
  chiamata; ha un tetto suo (quello della ricerca NotebookLM, 3 o 8 minuti,
  più 4 per le domande). Gli id dei notebook sono validati prima di arrivare
  agli argomenti della CLI, e a Google non vanno URL della macchina o della
  rete locale.
- **Il banner delle proposte non ha la chiave legata alla generazione della
  ricerca.** Cambiare chiave a ogni fine ricerca farebbe perdere il banner a
  una revisione aperta dietro, e con lui l'avviso «il campo è cambiato dopo la
  proposta». Si aggiorna invece con un `reloadToken` (`proposalReloadTokenProvider`:
  si muove quando finisce una ricerca, una run dell'Agent in chat o un
  compito in background di quel progetto, più le proposte che il pannello
  ha chiuso da sé) e non a ogni rebuild del pannello, che con l'editor
  accanto è a ogni tasto.
- **I `[n]` nella motivazione non sono cliccabili** (testo semplice).
- **Percorsi**: un percorso con caratteri di controllo (U+0000–U+001F,
  U+007F) è rifiutato, perché il sistema tronca al NUL e un controllo sul
  testo non vedrebbe mai il file vero; il divieto e la scrittura risolvono lo
  stesso percorso (spazi intorno compresi), e i file bloccati si confrontano
  sul percorso risolto relativo alla radice (`lib/../lib/main.dart`,
  `lib//main.dart` e i percorsi assoluti non li aggirano più).

### Limiti accettati

- Il divieto di scrivere i file di contesto vale per `write_file` e
  `edit_file`: il `run` della shell e i server MCP possono ancora scriverli,
  come oggi `.env` e `.git`.
- Un `CLAUDE.md`/`AGENTS.md` adottato come regole sta alla radice del
  progetto, non in `.brainiac/`: l'agente può ancora scriverlo.
- I symlink e i filesystem senza distinzione fra maiuscole e minuscole
  (l'archivio condiviso di Android) non sono coperti.
- `httpTextGet` segue i redirect da sé: una pagina pubblica che rimanda a un
  indirizzo locale è scartata dopo la lettura, ma la richiesta è già partita.
- Un cambio di versione nelle fonti non è verificato dall'app: si affida al
  prompt (preferire la fonte più recente e ufficiale, mai tornare a una
  versione più vecchia di quella già nel contenuto).

### Dopo la revisione finale

Una pagina che si ferma non blocca più la ricerca (30 s per pagina, «Ferma»
la interrompe subito); la chiamata al modello ha 120 s di silenzio fra un
pezzo e l'altro invece di 120 s in tutto, e il ragionamento `<think>` non
arriva ai parser; la ricerca cede la GPU a una chat in corso prima di
chiamare il modello; accettare una proposta di piano non riapre i passi
spuntati nel frattempo; il contesto del progetto si rilegge a ogni nuova
esecuzione dell'Agent; si leggono solo URL pubblici; «Usa NotebookLM» parte
spenta; `propose_update` divide le fonti sugli spazi e si ferma a 5 proposte
dell'agente in attesa per campo; la revisione avvisa quando la proposta toglie
più di metà del testo; i prompt portano la data di oggi.

### Prova dal vivo

llamacpp (`qwen3.8-27b` su `127.0.0.1:8081`) con SearXNG: proposta pronta in
203 s in tutto — domande 22 s, ricerca 7 s, lettura 2 s, note 88 s per 5
pagine, proposta 84 s — con 2 fonti (una pagina di Medium e una di resocoder
del 2022). Il contenuto diceva «Riverpod 2.0» mentre la versione corrente è la
3.x e fra i risultati c'erano pagine riverpod.dev 3.0: una fonte vecchia
aveva vinto. Da qui la correzione dei prompt (data di oggi, documentazione
ufficiale, fonte più recente, mai una versione più vecchia di quella già nel
contenuto). `rules.md` è rimasto intatto (solo una proposta). SearXNG ha
dato 20 risultati; la ricerca ne ha scelti 6 con SearXNG e 6 con il ripiego
DDG; `pub.dev` si legge e non porta `<script>`. **ds4 non è stato misurato.**

### Prova dal vivo di NotebookLM (2026-10-18, con l'ok dell'utente)

Notebook di prova «BrainiacPlus · prova» creato sull'account dell'utente
(id `47c2b392-…`, resta finché non lo cancella). Forme reali della CLI
`nlm` 0.8.4, tutte lette dal client com'è:

- `nlm notebook create <titolo> --json` → `{"notebook_id", "title", "url",
  "message"}`: il client legge `notebook_id` (il ripiego sul primo UUID non
  serve).
- `nlm research start <query> --notebook-id <id> --mode fast --auto-import`
  **non accetta `--json`** (il client non lo passa) ed è **sincrono**: con
  `--auto-import` aspetta la ricerca di Google e importa da sé (44,7 s, 10
  fonti trovate, 9 importate, uscita 0). Il tetto di 3 minuti del client
  basta per `fast`; `deep` (≈5 minuti) ha 8 minuti.
- `nlm source list <id> --json` → lista di `{"id", "title", "type", "url"}`.
- `nlm notebook query <id> <domanda> --json` → `{"answer",
  "conversation_id", "sources_used", "citations", "references": [{"source_id",
  "citation_number", "cited_text"}]}` (già visto sul notebook esistente).

### Aperto

- Il wizard «Nuovo progetto» non scrive `.brainiac/description.md` dal testo
  dell'utente.
- Le forme di scrittura di `nlm` vanno verificate dal vivo, con l'OK
  dell'utente (scrivono sul suo account Google): il JSON di `notebook create`
  (e il ripiego sull'UUID), il codice d'uscita e la sincronia di
  `research start --auto-import`, la forma vera di `notebook query --json`.
- La lista dei file che l'Agent legge nel contesto (`briefFallback`) è ancora
  quella di quando il runner è stato costruito; il contesto scritto
  dall'utente si rilegge a ogni esecuzione.

## Esito (2026-10-20): il modello che pensa

**Causa** (riprodotta dal vivo). Qwen3.8-27B su llama-server (preset
`llamacpp`) è un modello che ragiona: con i budget brevi della pipeline
(domande 600 token, nota 400) il ragionamento li consumava tutti, la
risposta arrivava vuota con `finish_reason` «length», le domande ricadevano
sulla query «<cartella> <campo>» («rete7 Descrizione»), SearXNG rispondeva
spazzatura e ogni nota tornava vuota: «Nessuna fonte utile trovata», senza
traccia di cosa fosse successo. SearXNG e NotebookLM non c'entravano.

**Correzione** (branch `fix/research-thinking-budget`):

- `OllamaService.chat`/`chatStream`/`chatCollected` hanno `thinking`
  (null = default del backend). Con `false` il corpo porta
  `chat_template_kwargs: {enable_thinking: false}` e
  `reasoning_effort: "none"`. **Diverso dal brief**: niente `think: false`.
  Misurato con curl: llama-server legge solo `chat_template_kwargs`; Ollama
  0.40.3 sulla rotta OpenAI (`/v1`, qwen3:32b) accetta `think` ma lo ignora
  e legge `reasoning_effort`; nessuno dei due rifiuta la chiave dell'altro,
  quindi lo stesso corpo va a tutti. Un backend che risponde 400/422 alle
  chiavi viene richiesto senza, e ricordato (come i `tools`). ds4 non è stato
  provato (spento).
- Ogni chiamata della ricerca chiede `thinking: false`; la chat no.
- Risposta vuota con «length» (un backend che non spegne il ragionamento):
  la stessa chiamata si ripete una volta col budget doppio, con un avviso;
  una seconda risposta vuota è un altro avviso, mai un null muto.
- Senza domande dal modello la query è il focus, o la prima frase della
  descrizione, o la prima riga del contenuto (al massimo 12 parole), mai
  cartella + campo; senza nessuno dei tre non si cerca e l'avviso chiede un
  focus.
- `ResearchOutcome.stats` (ricerche, risultati, pagine lette, note,
  chiamate al modello, risposte vuote): «Nessuna fonte utile: 3 ricerche,
  12 risultati, 8 pagine lette, 0 note». Gli avvisi stanno anche nello
  snackbar di fine ricerca.
- `.brainiac/research.json` tiene `lastRun` (tipo, messaggio, campo,
  statistiche, avvisi, inizio e fine) per ogni fine; il collegamento a
  NotebookLM resta com'è e un file con il solo `lastRun` non è un progetto
  collegato.

**Prova dal vivo** (`RESEARCH_LIVE=1 flutter test
test/live/research_live_check_test.dart`, copia di rete7, campo
descrizione): **proposta pronta in 41 s, 3 fonti** — domande 4 s, ricerca
3 s, lettura 4 s, note 19 s per 6 pagine, proposta 9 s; 4 ricerche, 24
risultati, 6 pagine lette, 3 note, 8 chiamate al modello, 0 risposte vuote,
nessun avviso. Prima della correzione la stessa ricerca finiva senza fonti;
la prova del 18 ottobre, sulle regole, aveva richiesto 203 s.

**La proposta inventava il progetto: quattro giri** (ognuno rifatto dal vivo
su rete7, campo descrizione):

1. Senza blocco stack nella proposta: «Sviluppato con Unity e Photon
   Quantum» (il consiglio di una pagina) e le meccaniche di FC 26 come
   fossero del gioco.
2. Blocco stack + «le fonti informano, non ridefiniscono il progetto», e la
   nota sa per quale progetto è presa: Unity sparisce, i preset di FC 26
   restano (40 s, 3 fonti).
3. Domande sul dominio, gli utenti e lo stack del progetto, lo stile di
   riferimento in una sola query; nella proposta una sola clausola «in
   stile FC 26» e niente affermazioni che solo una nota sostiene: FC 26
   sparisce, ma rete7 diventa «un gioco per il browser su WebGPU con
   WebSocket» (71 s, 4 fonti).
4. Le istruzioni non bastano al 27B: per la descrizione la pipeline
   **controlla** la proposta con una chiamata in più («Controllo le
   affermazioni») contro i soli fatti del progetto (descrizione, blocco
   stack, contenuto attuale), che toglie o riscrive ogni frase sul progetto
   che i fatti non dicono; sotto i 40 caratteri resta la descrizione com'è
   con le note come «Contesto»; un avviso conta le frasi tolte. Dal vivo il
   controllo ha tolto 2 frasi e la proposta è tornata identica alla
   descrizione: «niente da cambiare» (59 s, 3 note, 7 chiamate).

**Limite che resta**: con descrizioni di una riga la ricerca porta solo
contesto, che il controllo toglie, e la proposta torna la descrizione
attuale; il controllo è a sua volta il 27B, non una verifica certa.

**Round 5 (2026-10-21, `fix/research-audit-context`)**: quel limite si
chiude a metà. Quando il controllo lascia meno di 40 caratteri **o solo il
testo attuale** (confronto su testo a spazi normalizzati, sensibile alle
maiuscole), la descrizione resta com'è e una chiamata in più («Chiedo il
contesto alle fonti», `contextPrompt`) chiede alle fonti al massimo tre punti
di contesto generale — il dominio, il riferimento di stile — ognuno chiuso
dal numero della nota che lo sostiene; un punto senza fonte, o con una fonte
che non esiste, cade (`parseContextBullets`); se non ne resta nessuno
valgono le prime righe delle note, numerate. La proposta diventa
«<descrizione>\n\nContesto (dalle fonti):\n- … [n]», quindi è una proposta e
non più «niente da cambiare»; l'avviso è uno solo («Il controllo ha tolto N
frasi non sostenute dai fatti del progetto; il contesto delle fonti è
sotto») e il conteggio delle frasi tolte è anch'esso a spazi normalizzati.
L'esito porta `audit` (`ResearchAudit`: la proposta com'era e le frasi
tolte, in ordine) per chi lo riporta. Dalla revisione avversariale (10
rilievi confermati, 4 difetti): il blocco entra solo con i punti interi che
stanno sotto il tetto dei 1200 caratteri della descrizione (mai un punto
tagliato; senza spazio nemmeno per uno la chiamata non si fa e l'avviso dice
«per il contesto delle fonti non c'era spazio»); un blocco «Contesto (dalle
fonti):» o «Contesto:» lasciato da un giro precedente viene **sostituito**,
non impilato (`withoutContextBlock`), e il confronto del controllo vale anche
contro la descrizione senza quel blocco; l'avviso sul contesto si dice solo
dopo che il contesto c'è; il parser scarta un punto vuoto o ripetuto e il
ripiego non mangia l'asterisco di un **grassetto**. Le note nel contesto
sono ancora il 27B che riassume pagine: il controllo di cosa è «generale»
resta suo.

*Prova dal vivo del round 5* (2026-10-22, `RESEARCH_LIVE=1`, copia di
rete7, campo descrizione, GPU libera): **proposta pronta in 38 s, 3
fonti** — domande 3 s, ricerca 3 s, lettura 2 s, note 13 s, proposta 9 s,
controllo + contesto 5 s; 4 ricerche, 24 risultati, 6 pagine lette, 3 note,
10 chiamate al modello, 0 risposte vuote. Il controllo ha tolto 4 frasi e
tenuto la descrizione; sotto, tre punti con la loro fonte, tutti passati dal
parser. Due dei tre erano però il 27B che parla della pagina («The page
does not state…», «Flutter 3.47 is the current version mentioned on the
page») e in inglese: il prompt del contesto ora vieta le osservazioni sulla
pagina, le versioni e le date citate; la lingua resta una regola che il 27B
non sempre segue.
