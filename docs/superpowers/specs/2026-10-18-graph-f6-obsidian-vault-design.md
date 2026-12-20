<!-- Data: 2026-10-18, rivisto il 2026-10-19 dopo la revisione di §18 (30 obiezioni, tutte verificate). Estende 2026-10-10-graph-observability-design.md §5 F6 e §7.3-B (la F6 era sospesa finché Obsidian non fosse installato: ora c'è, Flatpak md.obsidian.Obsidian 1.14.4, installazione utente). Riusa la F3 (SourceGraph, 2026-10-11-graph-f3-obsidian-design.md §4.1) e la F4 (RunTouches, runToneOf, BlastIndex, registro consumi, 2026-10-12-graph-f4-runs-meet-code-design.md). È il design di dettaglio della F6, non sostituisce il piano. Codice letto su HEAD d7b89c59 (branch claude/development-status-99cbce, origin/main fuso) e confrontato con origin/main f351cc08 (26 commit in più; un altro merge su main è in corso il 2026-10-19, per questo il commit 0 rifà il merge). Dati veri letti in sola lettura, solo conteggi: ~/.brainiac/knowledge_graph.json, ~/BrainiacPlus/.brainiac/knowledge_graph.json, usage_ledger.jsonl, le cartelle .brainiac/ dei progetti, i progetti di ~/sviluppo e ~/BrainiacPlus/agent_workspace. Obsidian verificato su vault di prova con dati inventati (/tmp/claude-1000/f6-vault/, /tmp/claude-1000/f6-vault/critic-ux/, /tmp/claude-1000/f6-vault/arch/), sempre con una configurazione a parte (--user-data-dir), e leggendo il bundle installato (resources/obsidian.asar: app.js, main.js). Script in /tmp/claude-1000/f6/ e /tmp/claude-1000/f6-arch/. Nessun download. -->

# F6 — La memoria diventa un vault Obsidian

## 0. In dieci righe

1. **Obsidian non è un database** e non sostituisce Supabase (§0.1). La
   memoria resta dov'è (`knowledge_graph.json`, il registro consumi, le
   `.brainiac/` dei progetti); il vault è una **proiezione** in Markdown,
   rigenerabile, che l'app scrive e non rilegge mai (legge solo il proprio
   manifest). Non serve installare nessun database.
2. Sui dati veri (§1.1) il vault di partenza è **piccolo**: 57 note e file
   per la memoria dell'app installata (15 esecuzioni, 21 file scritti, 11
   progetti, 5 giorni, 3 viste Bases, 1 board, l'indice), più 3 file di
   pre-semina e il manifest. Le note del codice sono **per progetto e a
   scelta**: tutti e 10 i progetti insieme farebbero 1.305 note (§1.2).
3. Il codice viene dalla **scansione dell'app** (`SourceGraph`), non da
   `graphify export obsidian`: funziona su ogni progetto (graphify c'è solo
   in questo repo), ha chiavi stabili (i path), nessuna CLI di terzi da
   lanciare, un solo proprietario delle note (D2).
4. **Proprietà** (D4): un manifest in `<vault>/.brainiac-vault/` con tre
   impronte per file (byte, contenuto, proprietà) e un journal. L'app
   scrive solo file che ha scritto lei e che nessuno ha cambiato. Quello che
   Obsidian fa da solo (riserializzare una `.base`, aggiornare i link dopo
   una rinomina) **non** rende una nota tua; una nota rinominata o spostata
   viene **seguita**; una nota che **cambi** diventa tua e non si tocca più.
   Un'esportazione interrotta si riprende dal journal.
5. Le note della memoria sono un **archivio**: un'esecuzione che la memoria
   dimentica (tetto 200) resta nel vault. Si cancellano solo le note del
   livello codice, e solo se intatte e se la scansione è affidabile (D5).
6. **Nomi leggibili e stabili**: `esecuzioni/2026-10/2026-10-11 18.12
   rete7.md`, ` (2)` solo su una collisione vera; decisi alla prima
   scrittura e **congelati nel manifest**. I link portano sempre il
   percorso intero **e** `.md` (D6).
7. **Privacy** (D7): struttura e riassunti delle esecuzioni riuscite sì; di
   quelle fallite solo il motivo. Quattro opt-in spenti (testo delle
   richieste ≤ 80, prima riga dei comandi ≤ 120, testo degli errori ≤ 200,
   memoria dei progetti ≤ 4.000). Mai output degli strumenti, contenuti dei
   file, chat, segreti. Ogni testo libero è **neutralizzato**: niente HTML,
   niente `<%`, niente URI che non siano http(s).
8. **Bases e Canvas nel formato di Obsidian** (D17), altrimenti Obsidian li
   riscrive alla prima apertura: `Esecuzioni.base` (tabella, kanban «Per
   stato» con 5 colonne fisse, «Da guardare», «Fermate da fuori», «Ultimi 7
   giorni», «Per progetto»), `Codice toccato.base`, `Riepiloghi.base`; una
   board per progetto; un riepilogo per **giorno locale**.
9. **«Apri in Obsidian»** = `obsidian://open?path=<path con %20>`
   (verificato, nessuna conferma; `#<vista>` apre una vista Bases). Obsidian
   apre solo vault che conosce: la prima volta l'app spiega come aprire la
   cartella e non tocca mai il registro di Obsidian (D10). Il vault si apre
   sull'indice, in lettura (D9).
10. **Solo vault dedicato** in F6 (D18). **26 commit** (+1 facoltativo) in
    tre PR, dopo un merge di main (commit 0), con una fetta verticale per
    prima: ~8 giorni-persona. Nessuna dipendenza nuova (`crypto` arriva da
    main), nessun file locked; sei file d'altri con una o due righe
    ciascuno e una riga di `.claude/CLAUDE.md`, dichiarati (§16).

### 0.1 La domanda: «funzionerà come db al posto di Supabase?»

No, e non serve un database.

- **Obsidian è un editor di Markdown sopra una cartella.** Bases fa
  tabelle, schede e kanban leggendo le proprietà (il frontmatter YAML)
  delle note, con filtri e formule: interroga, non conserva. Non ha un
  server, transazioni, scritture concorrenti, né un'API per l'app: la CLI
  (`obsidian-cli`, nel Flatpak) e la Local REST API (plugin community)
  vogliono Obsidian aperto, e la CLI va accesa a mano nelle impostazioni
  dell'app.
- **La memoria dell'assistente non ha bisogno di un database**: oggi sono
  15 esecuzioni in 34 KB (`~/.brainiac/knowledge_graph.json`), con un
  tetto di 200, scritte in modo atomico (F4). Un database servirebbe se la
  memoria crescesse di ordini di grandezza o dovesse essere condivisa fra
  macchine: non è il caso misurato.
- **Supabase resta quello che è**: un servizio dello stack Docker della
  workstation, e per i progetti c'è l'add-on PostgreSQL del nuovo progetto
  (`postgres_addon.dart`). Non è la memoria dell'app: in `lib/` non c'è un
  solo riferimento a Supabase, e la F6 non ne aggiunge.
- Quello che Obsidian aggiunge è **leggere e navigare**: grafo, backlink,
  ricerca, viste Bases, board. La fonte di verità resta l'app; il vault si
  rigenera da lì.

### 0.2 Cosa vedrai il primo giorno

Sulla memoria che l'app installata legge davvero (`~/.brainiac`, §1.1):

- In Impostazioni → **Generali** una card «Vault Obsidian», spenta. La
  accendi, confermi la cartella (`~/Documents/BrainiacPlus Vault`), premi
  «Crea il vault»: 61 file (le 57 note e viste, 3 di pre-semina, il
  manifest) in meno di mezzo secondo.
- La prima volta «Apri in Obsidian» non può aprire la nota: Obsidian non
  ha mai visto la cartella. L'app mostra i due passi, una volta sola
  (§9.2).
- Obsidian si apre su `BrainiacPlus` (l'indice), **in lettura**, con
  «Da guardare» incorporata: **8 esecuzioni** (le 4 da guardare e le 4
  fermate da fuori che hanno scritto file, che possono essere a metà).
- In `Esecuzioni.base`, il kanban «Per stato»: passata 2 · da guardare 4 ·
  fallita 0 · fermata da fuori 9 · prima dei verdetti 0. «Fermate da
  fuori», per giorno: 9 (6 «modello non raggiungibile», 3 «errore di
  comunicazione»), il tono ⏻ dell'app, mai rosso.
- Il grafo colora le esecuzioni per tono come l'app (lavanda le esterne e
  quelle senza verdetto), i file in indaco, i progetti in arancio; la board
  non c'è, per non diventare il centro di tutto (§7).
- `canvas/rete7.canvas`: le 6 esecuzioni di rete7 che hanno scritto file
  (2 passate, 4 fermate da fuori) a sinistra, i file raggruppati per
  cartella a destra, e in testa «14 esecuzioni · +8 senza file».
- Nessuna nota del codice oltre ai 21 file scritti dalle esecuzioni:
  quelle si accendono progetto per progetto (§12).

---

## 1. Fatti misurati (2026-10-18 e 2026-10-19)

Script in `/tmp/claude-1000/f6/` (prima stesura: `kg_measure.py`,
`projects_measure.dart`, `ci_measure.dart`, `make_vault.py`,
`asar_list.py`) e in `/tmp/claude-1000/f6-arch/` (revisione:
`measure.py`, `make_vault.py`, `snap.sh`, `cli.sh`, `cap.sh`). Solo
conteggi, mai il testo. Python con `-I`, Dart con
`--packages=<worktree>/.dart_tool/package_config.json`.

### 1.1 La memoria vera → quante note

| | `~/.brainiac/` (app installata) | `~/BrainiacPlus/.brainiac/` (`flutter run`) |
|---|---|---|
| Dimensione | 33.591 B | ~16 KB |
| Esecuzioni | **15** (14 rete7, 1 sandbox) | 32 (la maggior parte legacy, senza verdetto) |
| Toni (`runToneOf`) | 9 esterno, 4 attenzione (2 bloccate, 2 con riserva), 2 passata | 31 senza verdetto, 1 esterno |
| `stopCode` | 6 `backendUnavailable`, 3 `transportError`, 2 `cancelled`, 2 `done`, 2 `noOp` | 1 `transportError` |
| Giorni con esecuzioni, ora locale | **5** (11, 12, 13, 14, 17 ottobre) | 6 |
| File (`wrote`) | 21 nodi, tutti assoluti; al più 17 per esecuzione | 6 (4 relativi senza base, legacy) |
| Esecuzioni con file scritti o proposti | rete7: 6 su 14 (2 passate, 4 esterne); sandbox 0 su 1 | 8 su 32 |
| Comandi | 6 (2 heredoc, il più lungo 3.246 caratteri) | 17 (2 primi token sono path, 1 è `sudo`/`env`/`bash`) |
| Etichetta (la richiesta, troncata) | ≤ 80 caratteri, mediana 66 | ≤ 80 |
| `summary` | 4 su 15, **tutti di esecuzioni passate o con riserva**; nessuna delle 11 fallite o bloccate ne ha uno | 6 su 32, 3 con parole da eccezione, 1 con un URL |
| `rationale` | ≤ 81 caratteri; per le fallite è il testo grezzo dell'errore (`run_verdict.dart:237`) | ≤ 23 |
| Token e energia nei props | `completionTokens` 12 su 15, `energyWh` 8 su 15 | 10, 0 |
| Nome «data ora.minuti progetto» | **0 collisioni** | 1 collisione |
| Forme da segreto | 0 | 0 |

- **Registro consumi** (`~/.local/share/com.cm999club.brainiac_plus/usage_ledger.jsonl`):
  17 righe, 15 `inline` e 2 `chat` (12 e 17 ottobre). Delle 15 `inline`,
  **12** sono esecuzioni di questa memoria (stessa fine: `startedAt +
  durationMs`); le altre, del 9 e 10 ottobre, sono dell'istanza di
  sviluppo: il registro è **uno per macchina** (`getApplicationSupportDirectory`),
  non per memoria. Per questo i riepiloghi prendono token ed energia dalla
  memoria e dal registro solo le righe `chat` (§4.4).
- **Memoria dei progetti**: nessun `.brainiac/memory.md` e nessun
  `.brainiac/description.md` esistono oggi; `rules.md` c'è in
  meteolab_app e rete7, `plan.md` in rete7.
- **Chat**: 10 file `chat_history*.json`. Fuori dal vault (§11, §14).
- **Note dalla memoria installata**: 15 esecuzioni + 21 file + 11 progetti
  (10 della dashboard + la sandbox) + 5 riepiloghi + 3 Bases + 1 board
  (rete7) + 1 indice = **57**, più `.obsidian/app.json`, `graph.json`,
  `types.json` e il manifest.

### 1.2 I progetti → note del codice

Con lo scanner dell'app, le stesse esclusioni della F3 (cartelle nascoste,
`build/`, `node_modules/`, `graphify-out/`, …). I progetti sono gli stessi
10 al 2026-10-19.

| Progetto | File | codice · test · doc · piattaforma | Import Dart | Scansione | Nomi di file ripetuti |
|---|---|---|---|---|---|
| verdeurbano | 889 | 566 · 161 · 131 · 31 | 2.309 | 191 ms | 38 file |
| lumenbistro | 396 | 254 · 46 · 66 · 30 | 777 | 72 ms | 27 |
| bp | 324 | 214 · 39 · 41 · 30 | 511 | 54 ms | 19 |
| rete7 | 47 | 12 · 2 · 2 · 31 | 31 | 1 ms | 12 |
| meteolab_app | 36 | 2 · 1 · 2 · 31 | 2 | 1 ms | 12 |
| rainbow_arc | 35 | 1 · 1 · 2 · 31 | 1 | 0 ms | 12 |
| hello_word | 34 | 1 · 1 · 2 · 30 | 1 | 0 ms | 12 |
| brainiac-keynote | 4 | 3 · 0 · 1 · 0 | 0 | 0 ms | 0 |
| verdeurbano-gtm | 3 | 0 · 0 · 3 · 0 | 0 | 0 ms | 0 |
| _purge_backup_verdeurbano | 1 | 1 · 0 · 0 · 0 | 0 | 17 ms | 0 |
| *(questo repo, non è un progetto della dashboard)* | 1.048 | 488 · 465 · 82 · 13 | 4.323 | 32 ms | 14 |

- **Codice e test** (il livello codice, §12): **1.305 note** per tutti i
  progetti; il più grande è verdeurbano con **727**.
- **Nomi ripetuti in ogni progetto** (`README.md`, i file dei runner): il
  nome del file non basta mai come link (§3.4).
- Nessun path con caratteri vietati da Obsidian e nessuna collisione per
  maiuscole: la sanitizzazione è una difesa, non un caso frequente. Una
  route dinamica di Next.js (`app/[slug]/page.tsx`) però le parentesi le
  porta, e il wizard ha una ricetta Next.js con App Router (§3.4).
- **graphify** c'è solo in `~/BrainiacPlus/graphify-out/` (16.367 nodi):
  `graphify export obsidian` farebbe ~16k note per un solo progetto, con
  le community rinumerate a ogni ricostruzione.

### 1.3 Nomi, collisioni, lunghezze

- **Data + richiesta** come nome: 6 collisioni sulle 15 vere, e metterebbe
  la richiesta nel nome (D7). Scartato.
- **Data, ora.minuti, progetto** (`2026-10-11 18.12 rete7`): 0 collisioni
  nella memoria installata, 1 in quella di sviluppo → ` (2)` (§3.2). Il
  punto al posto dei due punti (vietati nei nomi) è la notazione italiana
  dell'ora.
- **Squadre**: i sottocompiti hanno id `bgtask:<µs>/sub-<i>`
  (`team_orchestrator.dart:501`), quindi «le cifre dell'id» darebbero lo
  stesso valore al contenitore e ai figli: l'id va scritto intero,
  sanitizzato (`bgtask-1791735173214123-sub-0`).
- **Lunghezze**: la nota d'esecuzione più lunga resta sotto i 60
  caratteri, la nota di codice più lunga 113 (`codice/verdeurbano/…`).
  Con `~/Documents/BrainiacPlus Vault/` davanti si resta sotto i 160.

### 1.4 Obsidian 1.14.4 installato: cosa accetta e cosa riscrive

**Installazione**: Flatpak `md.obsidian.Obsidian` 1.14.4, utente, base
Electron; permessi `filesystems=home;/media;/mnt;/run/media;…`, socket
wayland con `fallback-x11`. Il `.desktop` esportato registra
`x-scheme-handler/obsidian` e i tipi `application/x-obsidian-base` e
`…-canvas`. **`obsidian` non è sul PATH.** Nel Flatpak ci sono anche
`/app/obsidian-cli` e il lanciatore `/app/bin/obsidian.sh`.

**Come**: «letto» = nel bundle (`app.js` 3,9 MB, `main.js` 204 KB);
«visto» = screenshot di un'istanza con una configurazione a parte
(`--user-data-dir`, §17.2) su un vault di prova con dati inventati. Le
righe marcate **R** sono della revisione (2026-10-19), su
`/tmp/claude-1000/f6-vault/arch/`.

| Cosa | Risultato | Come |
|---|---|---|
| Primo avvio | la finestra dei vault, in inglese | visto |
| Plugin core di un vault nuovo | `bases`, `canvas`, `graph`, `properties`, `backlink`, `outgoing-link`, `tag-pane`, `page-preview`, `file-recovery` accesi; `publish`, `sync` spenti. Non serve scrivere `core-plugins.json` | visto |
| **Note `.md` aperte, viste, incorporate** | mai riscritte (stessa data di modifica) | visto (`find -newer`, due volte) |
| **R · `.base` e `.canvas` alla chiusura della vista** | **riscritte** se i byte non sono quelli che Obsidian scriverebbe: `.base` con `yaml.stringify(…, {lineWidth: 0, nullStr: ""})` della libreria `yaml` (liste a blocchi, espressioni **senza** apici); `.canvas` come JSON con tabulazioni, un nodo per riga, chiavi nell'ordine in cui le abbiamo scritte, `·` non escapato, **nessun a capo finale**. Il JSON resta uguale. Dopo la prima riscrittura, aprire e chiudere di nuovo lascia sha256 e mtime identici | visto due volte (revisore 00:28:41; revisione 00:52:17 e 00:53:01, stessa differenza) + letto |
| **R · Rinomina con aggiornamento dei link** | di default Obsidian chiede («Always update», «Update links», «Don't update», `alwaysUpdateLinks: false`). Aggiornando, i link diventano nella forma più corta (`newLinkFormat: "shortest"`): `[[progetti/rete7.md\|rete7]]` → `[[Water Seven\|Water Seven]]` (il **testo** cambia quando era il vecchio nome), `[[…18.12 rete7.md\|11 ott 18:12]]` → `[[Prima prova\|11 ott 18:12]]` (testo tenuto). Una nota con un link **nel frontmatter** aggiornato viene **riserializzata tutta**: `esito: "fallita"` → `esito: fallita`, `percorso: "lib/main.dart"` → `percorso: lib/main.dart`. Un link aggiornato solo nel corpo lascia il frontmatter com'è. La nota rinominata ha gli stessi byte | visto (rinomina con `obsidian-cli` nell'istanza di prova, `alwaysUpdateLinks: true` nel vault di prova) + letto (`fileToLinktext`) |
| Cartelle che iniziano con `.` | non indicizzate, non nel file explorer | letto + visto |
| `obsidian://open?path=<nota>` con il vault registrato | apre la nota, avviso «Opened file …», **nessuna conferma** | visto + letto |
| … vault non registrato | finestra d'errore «Unable to find a vault for the URL …» | letto |
| **R** … su un file scritto un secondo prima | si apre | visto |
| **R** … su un file che Obsidian non ha indicizzato | avviso «file not found», **nessun file creato** (`open` non crea; `new` sì) | letto |
| **R** … `path=…Esecuzioni.base%23Fermate%20da%20fuori` | apre la vista «Fermate da fuori»; la vista scelta non finisce nel file | visto |
| `path=` con spazi | `%20` funziona, `+` no (`decodeURIComponent`) | visto + letto |
| … se una nota alla radice ha lo stesso nome di una `.base` | apre la nota: alla radice Obsidian cerca per nome | visto |
| Secondo avvio con un URI o un comando CLI | passa dal socket `$XDG_RUNTIME_DIR/.obsidian-cli.sock` all'istanza aperta | visto + letto |
| Registro dei vault | `<config>/obsidian/obsidian.json`; Flatpak: `~/.var/app/md.obsidian.Obsidian/config`; dimentica i vault la cui cartella non esiste | visto + letto |
| Confronto del path | `r === path \|\| r.startsWith(path + "/")`, **niente realpath** | letto |
| Risoluzione dei link | un nome con un punto si cerca prima fra i file con quel nome; poi `+ ".md"`; poi il path intero. `[[codice/rete7/README.md]]` con un `README.md` alla radice non si risolve; `[[codice/rete7/README.md.md\|README]]` sì | letto + visto |
| Proprietà `datetime` (`2026-10-11T18:12:53`, ora locale) con `types.json` | widget data e ora, ordinabile; mostrata nella lingua dell'interfaccia (qui inglese: «10/11/2026, 06:12:53 PM») | visto |
| Testo che sembra un URI in una proprietà (`task:1791735173214`) | reso come link esterno | visto |
| Escape nel corpo | `\#`, `\[\[`, `\=\=`, `\%\%`, `\*` letterali; `<b>` è HTML vero; `#include` grezzo diventa un tag; `[[x]]` grezzo crea un nodo | visto |
| **R · `.obsidian/app.json`** `{"openBehavior": "file:BrainiacPlus.md", "defaultViewMode": "preview"}` | il vault si apre sull'indice, in lettura; i commenti `%% … %%` nascosti | visto (revisore e revisione) + letto (default `openBehavior: ""`, `defaultViewMode: "source"`) |
| **R · Titolo in linea e proprietà** | `showInlineTitle: true`, `propertiesInDocument: "visible"` di default: il nome del file è già il titolo | letto + visto |
| `.obsidian/types.json` | `{"types": {"<proprietà>": "<widget>"}}`; widget `text`, `number`, `checkbox`, `date`, `datetime`, `tags`, `aliases`, `multitext` | letto + visto |
| **R · `.obsidian/graph.json`** | `colorGroups` per tag (`tag:#brainiac/tono/esterno` …) applicati; `"search": "-path:canvas"` toglie la board dal grafo; un `graph.json` parziale viene completato con i default, le nostre chiavi restano | visto |
| Bases, chiavi | file: `filters`, `formulas`, `properties` (`displayName`), `summaries`, `views`; vista: `type`, `name`, `filters`, `groupBy`, `groupOrder`, `summaries`, `order`, `sort`, `limit` | letto |
| **R · `groupOrder`** | decide **quali colonne esistono**: un valore elencato e vuoto ha la sua colonna; un valore non elencato **sparisce** dal kanban | letto (`getAllGroups`: `groups` e `unlisted`) + visto (revisore) |
| **R · Proprietà chiamata `file`** | è `file.file`, l'oggetto file, non la proprietà della nota | letto (`v$`) + visto (revisore) |
| **R · `displayName`** | vale anche per `file.name` («Esecuzione» invece di «file name») | visto |
| Filtri e formule provati | `file.inFolder(…)`, `tipo == "esecuzione"`, `or:` con due espressioni, `inizio >= today() - "7d"`; `if(…)` annidati con stringhe; `(durata_s / 60).round(1)`; `inizio.format("YYYY-MM-DD")` come `groupBy`; `summaries: Sum` | visto |
| Kanban | `groupBy` su una formula è **di sola lettura**: niente trascinamenti che riscrivono le note | visto + letto |
| JSON Canvas 1.0 | nodi `text`, `file`, `group`; colori esadecimali; **R**: un arco verso un nodo `group` si disegna; un nodo `file` mostra il pannello delle proprietà, non il titolo | visto |
| **R · CLI** | `/app/obsidian-cli` parla all'istanza aperta; si accende con `"cli": true` nell'`obsidian.json` della configurazione; ha `eval`, `rename`, `move`, `base:query`, … Usata **solo nei test** sull'istanza di prova (§17.2), mai dall'app | visto |
| Rete | all'avvio Obsidian controlla gli aggiornamenti su GitHub | visto (log) |

### 1.5 Flatpak: dove può stare il vault

- Il Flatpak vede `$HOME`, `/media`, `/mnt`, `/run/media` e **non** il
  `/tmp` del sistema (visto: `ENOENT`). Per i test serve
  `--filesystem=/tmp/claude-1000`.
- `--env=XDG_CONFIG_HOME=…` non cambia la configurazione di Obsidian;
  `--user-data-dir=…` sì. Serve solo ai test (§17.2).
- `obsidian.sh` cancella ad ogni avvio `GPUCache` della configurazione
  vera: è una cache, innocuo.
- La cartella documenti XDG è `~/Documents`; `~/Documents/BrainiacPlus Vault`
  non esiste.

### 1.6 Cosa c'è già nel codice (letto su d7b89c59, confrontato con origin/main f351cc08)

- **Stato verificato su** origin/main f351cc08 (fermo dalle 00:17 del
  2026-10-19, nessun merge aperto), fuso nel branch al commit 0: nessuno
  dei file di questa sezione è cambiato (main tocca wizard, toolchain,
  Crafting Apps, `projects_tool.dart`, `agent_tool_executor.dart` e una
  riga di `ai_chat_controller.dart`); i moduli puri restano senza import
  Flutter; `crypto ^3.0.7`, `craft_release.dart` e
  `craft_updates_provider.dart` ci sono; gate verdi (format 0 cambi,
  analyze 0 problemi, test +6575 ~7).
- **Memoria**: `KnowledgeGraphController` (salvataggio atomico, tetto 200,
  `onRunObserved` → `observeRun` in `metrics_providers.dart`, chiamato solo
  con `meta != null`), `persistPath` da `Directory.current` (r. 260: il
  file dipende dalla cartella di lancio, F8.8). `AgentRunInfo.fromNode`,
  `RunTouches.of`, `runToneOf`/`runToneOfInfo` (`RunTone.external` vale
  anche per `interrupted`, l'app chiusa), `recordBase`/`fileNodeId`. I props
  di un'esecuzione hanno `promptTokens`, `completionTokens`, `energyWh`, ma
  **non il modello**.
- **Dart puro** (compilano con `dart compile kernel`, sonde del revisore in
  `/tmp/claude-1000/f6-critic/pure/`): `knowledge_graph`, `agent_run_info`,
  `run_touches`, `recorded_paths`, `run_tone`, `run_verdict`,
  `source_graph(_scanner)`, `blast_radius`, `agent_registry`,
  `project_memory_service`, `project_description_service`.
  **Non puri**: `day_recap.dart` (riga 1: `flutter_riverpod`),
  `grafana_links.dart` (righe 3–4: `flutter_riverpod`, `url_launcher`),
  `usage_ledger.dart` (riga 4: `graph_recorder.dart` → `agentic_runner.dart`),
  `graph_recorder.dart`. La F6 non li importa nel livello puro (D20).
- **Codice**: `scanSourceGraphSync` (tetto 5.000 file), `SourceGraph`,
  `BlastIndex`. Dart puro.
- **Progetti**: `effectiveProjectRoots`, `WorkspaceProject {name, path,
  description, hasLib, kind}` (la descrizione arriva dallo scanner, nuova),
  `ProjectDescriptionService` (`.brainiac/description.md`, ripiego su
  `pubspec.yaml`/`package.json`, testi da template contati come assenti,
  ≤ 1.200 caratteri), `ProjectMemoryService` (`.brainiac/memory.md`,
  scritto anche dal server MCP per client esterni:
  `brainiac_mcp_server.dart:668-779`), `ProjectSkillsService`,
  `.brainiac/sources.json` (registro delle fonti della sessione di
  ricerca), `.brainiac/proposals/` (`propose_update`, che il recorder non
  collega alle esecuzioni).
- **Consumi**: `UsageRecord` (`at` = **fine** della generazione,
  `usage_ledger.dart:68`), un registro per macchina.
- **Grafana**: `grafanaBaseUrl` = `http://localhost:3001`,
  `grafanaAgentsDashboard`, `launchGrafana`.
- **url_launcher_linux 3.2.2**: `canLaunchUrl` vero con il `.desktop` del
  Flatpak; `launchUrl` = `gtk_show_uri_on_window`.
- **Impostazioni**: `SettingsTab.general = 2`; la rotta `AppRoutes.settings`
  accetta l'indice della scheda come argomento (nessuna rotta nuova serve).
  Generali (`preferences_tab.dart`, 301 righe, nessun commit dal 092b5e8e).
- **Superfici**: `showRunDetailSheet` (pulsante «Vicinato»), l'intestazione
  di Agent Runs con l'icona di Grafana (`agent_runs_screen.dart` 174–182),
  `GraphInfoBar` con `GraphNodeAction<N>`.
- **Sessioni parallele**: la sessione di ricerca ha cambiato tre volte il
  menu ⋯ di `project_detail_screen.dart` (8811ec66, 4b19db25, b13d9ad0) e il
  branch `feat/project-kit` lo ristruttura («KIT DEL PROGETTO» / «ALTRO»):
  la F6 **non tocca** quel file (O7). Su origin/main, oltre al nostro
  merge: `crypto ^3.0.7` in `pubspec.yaml`, wizard e Rust, aggiornamenti
  di Crafting Apps, una riga di `ai_chat_controller.dart`; nessun cambio a
  `.claude/CLAUDE.md`. La F6 non tocca `mcp/`, `craft_apps/`, il catalogo
  degli strumenti, Impostazioni → AI.
- **Decisioni**: `decision_service.dart` non salva niente; le «decisioni»
  del piano sono il verdetto, lo stop code e il motivo nelle note delle
  esecuzioni.

### 1.7 Lo stato che i test hanno lasciato sulla macchina

- `~/.var/app/md.obsidian.Obsidian/` esiste dal primo avvio di prova del
  2026-10-18, quando **`~/Downloads` è stata aperta come vault** da un
  clic nella finestra dei vault (`~/Downloads/.obsidian/` e la voce
  `394a044e37f67206` nel registro). **Non ho tolto niente** (domanda 4,
  §15). Il registro vero non è più stato toccato: ultima modifica
  2026-10-18 11:19:15, un solo vault registrato, CLI spenta.
- Vault di prova e configurazioni: `/tmp/claude-1000/f6-vault/` (più
  `critic-ux/` e `arch/`), `/tmp/claude-1000/f6-xdg/`,
  `/tmp/claude-1000/f6-critic-ux-xdg/`, `/tmp/claude-1000/f6-arch-xdg/`
  (CLI accesa solo qui). Ogni istanza è stata chiusa per pid; nessuna è
  rimasta aperta.

---

## 2. Decisioni (e perché)

| # | Decisione | Perché |
|---|---|---|
| D1 | Il vault è una **proiezione**: l'app lo scrive e non legge mai le note, solo il proprio manifest e il journal | §0.1; due scrittori sulla stessa verità divergono (piano §7.3-B) |
| D2 | Le note del codice vengono da `SourceGraph`, non da `graphify export obsidian` | graphify c'è in 1 progetto su 11; ~16k note di simboli con community rinumerate; una CLI di terzi; un secondo proprietario nel vault. La scansione dell'app gira su ogni progetto in ≤ 191 ms e ha per chiave il path |
| D3 | Di default **solo la memoria**; le note di tutto il codice per progetto, a scelta, al più **2.000** file di codice e test | Il vault di partenza resta di ~60 file; il carico di Obsidian con migliaia di note non è misurato |
| D4 | **Mai toccare un file che l'app non ha scritto; una nota dell'app che l'utente cambia diventa sua.** «Cambiata» si decide sull'impronta di proprietà (§8.2): apici e link non contano, quindi una riserializzazione o un aggiornamento dei link fatti da Obsidian non bastano. Una nota rinominata o spostata viene **seguita**. Si adotta solo ciò che è certamente dell'app: un file che il journal nomina, uno identico al piano, uno vuoto | Il manifest prova cosa ha scritto l'app; Obsidian riscrive da solo `.base`, `.canvas` e il frontmatter quando aggiorna un link (§1.4): con un'impronta sui byte una sola rinomina congelerebbe decine di note |
| D5 | Le note della memoria sono un **archivio**: un'esecuzione potata dalla memoria resta. Si cancellano solo le note del **livello codice**, intatte, e mai dopo una scansione dubbia (§8.4) | La memoria ha un tetto di 200; il codice si rigenera dal disco, la memoria potata no |
| D6 | Nomi **leggibili**, decisi alla prima scrittura e **congelati nel manifest**; ` (2)` solo su una collisione vera; link sempre con percorso intero **e** `.md` | Il titolo in linea di Obsidian è il nome del file; fuso orario e regole possono cambiare; `[[…/README.md]]` si risolve male appena c'è un altro `README.md` |
| D7 | **Privacy**: struttura sì; il riassunto solo delle esecuzioni passate o con riserva; delle altre il motivo e il suggerimento. Opt-in spenti per richiesta, comandi, testo degli errori, memoria dei progetti; mai output, contenuti, chat, segreti; ogni testo libero filtrato e neutralizzato | La disciplina delle label Prometheus (F4); `summary` e `rationale` di un'esecuzione fallita sono il testo grezzo di un'eccezione (§11) |
| D8 | Cartella di default `<documenti XDG>/BrainiacPlus Vault`; rifiutata sotto `/tmp`, dentro una radice dei progetti o `agent_workspace`, dentro un repo git sotto `$HOME`, dentro o alla radice di un vault esistente, non vuota senza manifest; con il Flatpak solo in `$HOME`, `/media`, `/mnt`, `/run/media` (path risolto) | §1.5; gli agenti scrivono in `agent_workspace`; un vault in un repo finisce in `git status`; un vault esistente porta i plugin e la sincronizzazione dell'utente (D18) |
| D9 | `.obsidian/` si scrive **una volta**, alla creazione: `app.json` (apre l'indice, in lettura), `graph.json`, `types.json`. Mai dopo, mai `core-plugins.json`, `workspace.json`, plugin, temi | I default 1.14.4 bastano (§1.4); in lettura un tasto premuto per sbaglio non trasforma una nota dell'app in una nota tua; dopo il primo giorno le impostazioni sono dell'utente |
| D10 | «Apri in Obsidian» = `obsidian://open?path=` con `%20` (e `%23<vista>` per una vista Bases). Se Obsidian non conosce il vault, l'app spiega una volta come aprirlo. L'app **legge** il registro di Obsidian, non ci scrive mai | Un URI su un vault sconosciuto dà solo una finestra d'errore; la configurazione di un'altra app non è nostra |
| D11 | **Una memoria per vault, uno scrittore alla volta**: il manifest nomina il file di memoria (path risolto); un lock creato in esclusiva con pid e ora d'avvio del processo | `flutter run` e l'app installata hanno memorie diverse e le stesse preferenze; un pid può essere riusato |
| D12 | Si esporta **5 s dopo l'ultima esecuzione**, una volta **~20 s dopo l'avvio** e su «Rigenera»; in un isolate; un'esportazione alla volta; il grafo si legge al momento di esportare | Idempotente: un'esportazione persa si recupera alla prossima; `memory.md` può cambiare con l'app chiusa (server MCP) |
| D13 | Il kanban raggruppa per una **formula** sul tono (`stato`), con **5 colonne fisse** in `groupOrder`, una per `RunTone` | Una formula rende il kanban di sola lettura; il tono è un insieme chiuso: nessuna esecuzione sparisce, nessuna colonna resta vuota per sempre (UX-2) |
| D14 | I riepiloghi sono per **giorno locale** (da mezzanotte a mezzanotte, 23 o 25 ore nei cambi d'ora); esecuzioni, token ed energia dalla memoria per `startedAt`; dal registro solo le risposte in chat; un riepilogo **solo cresce** | Prometheus può essere giù; il registro è per macchina; una memoria potata non deve ridurre i conti di un giorno passato; un'esecuzione iniziata alle 23:50 entra quando finisce |
| D15 | La card sta in **Generali**; le preferenze su una chiave propria (`obsidian_vault_v1`) | Impostazioni → AI è della sessione delle impostazioni AI; la card rimanda all'Osservabilità di là |
| D16 | Solo Linux: su Android la card e i pulsanti non compaiono | Verificato solo qui |
| D17 | `.base` e `.canvas` si scrivono **byte per byte nel formato di Obsidian** (golden catturati dall'app); il frontmatter con gli apici solo dove la libreria `yaml` li metterebbe | Altrimenti Obsidian li riscrive alla prima apertura (§1.4) e, anche con le impronte giuste, l'app li riscriverebbe a sua volta a ogni esportazione |
| D18 | **Solo vault dedicato** in F6; una cartella dentro un vault che l'utente usa già è rifiutata | Un vault esistente porta Templater (che esegue `<% %>` nei file nuovi), Shell commands, Advanced URI, Sync o Publish: va controllato plugin per plugin, in una fase sua (§14) |
| D19 | Impronte **SHA-256** (`crypto`, già dipendenza su main dal commit 3e6918ea) | Confrontabili con `sha256sum` nelle verifiche; nessun pacchetto nuovo |
| D20 | Il codice di `vault/` è **Dart puro**, tranne `vault_sync.dart` e `widgets/`; un test lo controlla | Gira in un isolate e in `dart run tool/vault_preview.dart`; `day_recap`, `grafana_links`, `usage_ledger` non sono puri (§1.6) |

---

## 3. Il vault: posizione e struttura

### 3.1 Dove

- **Default**: `<documenti>/BrainiacPlus Vault`, con `<documenti>` da
  `getApplicationDocumentsDirectory()` (su Linux la cartella XDG
  `DOCUMENTS`, qui `~/Documents`). Obsidian mostra il vault con il nome
  della cartella.
- **Scelta**: «Cambia…» apre `FilePicker.platform.getDirectoryPath()`.
  Solo cartelle nuove o vuote, o un vault di BrainiacPlus già creato (ha il
  manifest).
- **Controlli prima di «Crea il vault»** (pura, `checkVaultRoot`, ognuno
  con la sua frase):
  - sotto `/tmp`, `/var/tmp`, `/run/user` → «È una cartella temporanea:
    Obsidian non la vede e sparirebbe al riavvio.»
  - dentro o uguale a una radice dei progetti, a un progetto, ad
    `agent_workspace` → «Gli agenti scrivono qui: scegli una cartella fuori
    dai progetti.»
  - la cartella o un antenato **sotto `$HOME`** ha `.git` → «È dentro un
    repository git: finirebbe in git status.» (Un `$HOME` che è un repo di
    dotfile non blocca tutto.)
  - la cartella o un antenato ha `.obsidian/` e la cartella non ha il
    nostro manifest → «È dentro un vault Obsidian che usi già. Per ora il
    vault di BrainiacPlus è una cartella sua: scegline una fuori.» (D18)
  - Obsidian è un Flatpak e il path **risolto** (link simbolici seguiti)
    è fuori da `$HOME`, `/media`, `/mnt`, `/run/media` → «Obsidian non la
    vedrebbe.» L'URI usa comunque il path scelto (Obsidian confronta le
    stringhe, §1.4).
  - esistente, non vuota (oltre a `.obsidian/`, `.brainiac-vault/`,
    `.trash/`) e senza manifest → «Ci sono già dei file tuoi.»
  - manifest di un'altra memoria → D11 (§8.6).
- **Creazione** solo su «Crea il vault». Se poi la cartella sparisce,
  l'app non la ricrea da sola: la card dice «La cartella del vault non c'è
  più» e offre «Ricrea la cartella».

### 3.2 Cartelle e nomi

| Cosa | Percorso nel vault | Tipo nel manifest |
|---|---|---|
| Indice | `BrainiacPlus.md` | `home` |
| Esecuzione datata | `esecuzioni/<AAAA-MM>/<AAAA-MM-GG HH.MM> <progetto>.md` | `run` |
| Esecuzione senza data (legacy) | `esecuzioni/senza-data/<progetto> <h6>.md` | `run` |
| File di un progetto | `codice/<progetto>/<path relativo>.md` (`lib/main.dart` → `lib/main.dart.md`) | `file` (scritto da un'esecuzione) o `code` (solo dal livello codice) |
| File fuori dai progetti | `codice/_fuori/<path relativo a $HOME, o «radice/…»>.md` | `file` |
| File legacy senza cartella nota | `codice/_senza-cartella/<path com'è>.md` | `file` |
| Progetto | `progetti/<progetto>.md` | `project` |
| Sandbox degli agenti | `progetti/Sandbox degli agenti.md` | `project` |
| Riepilogo | `riepiloghi/<AAAA-MM-GG>.md` | `recap` |
| Board | `canvas/<progetto>.canvas` | `canvas` |
| Viste | `Esecuzioni.base`, `Codice toccato.base`, `Riepiloghi.base` | `base` |
| Pre-semina | `.obsidian/app.json`, `graph.json`, `types.json` | non nel manifest (§7) |
| Dell'app, nascosto | `.brainiac-vault/manifest.json`, `journal.jsonl`, `lock`, `tmp/`, `backup/` | — |

- `<progetto>` = nome della cartella del progetto, sanitizzato. Due
  progetti con lo stesso nome in radici diverse: il secondo (in ordine di
  path) diventa `<nome> (<cartella madre>)`. La chiave nel manifest è
  `project:<path assoluto>`.
- `HH.MM` è l'**ora locale** alla prima scrittura; il manifest la congela,
  quindi un cambio di fuso o l'ora legale (25/10) non sposta niente.
- **Collisioni**: fra le note nuove di un'esportazione, in ordine di
  (`startedAt`, id), la seconda prende ` (2)`, la terza ` (3)`; un nome
  già congelato non viene mai spostato da uno nuovo.
- `<h6>` = le prime 6 cifre esadecimali dello SHA-256 dell'id: solo per le
  legacy, che non hanno un'ora da mostrare.
- Le esecuzioni della sandbox hanno `sandbox` come `<progetto>`.
- La cartella nascosta si chiama `.brainiac-vault/`, non `.brainiac/`: quel
  nome ha già un significato per l'app (le cartelle di progetto, i
  `contextPaths` della guardia di scrittura, `${cwd}/.brainiac/knowledge_graph.json`).
- Le tre `.base` e l'indice hanno nomi unici alla radice (§1.4).

### 3.3 Sanitizzazione (`vaultSafeComponent`)

Per ogni componente di un percorso:

1. NFC.
2. `\ / : * ? " < > | # ^ [ ]`, NUL, i controlli C0 e C1, DEL → `-`.
3. Spazi ripetuti → uno; spazi e punti in testa e in coda tolti; un
   componente che inizierebbe con `.` prende `_` davanti.
4. Nomi riservati di Windows (`CON`, `PRN`, `AUX`, `NUL`, `COM1`…,
   `LPT1`…, anche con estensione) → `_` in coda.
5. Al più **120 byte UTF-8**, tagliati al confine di un carattere.
6. Vuoto → `senza-nome`.

Due percorsi che differiscono solo per le maiuscole → il secondo in
ordine prende ` (2)`. Deterministico; congelato nel manifest.

### 3.4 Link

- Sempre `[[<percorso intero>.md|<testo>]]`, anche nel frontmatter (fra
  doppi apici: `"[[…|…]]"`). `.canvas` e `.base` con la loro estensione.
- Il **testo**: per una nota che si nomina (progetto, file) il nome
  congelato della nota, così una rinomina in Obsidian resta anche nel
  testo; per un'esecuzione la data con il mese in lettere («11 ott 18:12»);
  per un file nel corpo il path relativo. Mai la richiesta. Nel testo `[`
  → `(`, `]` → `)`, `|` → `/`, un a capo → spazio (`app/[slug]/page.tsx`
  → `app/(slug)/page.tsx`).
- Link fuori dal vault: Markdown normali, `[regole](file:///…)` e
  `[Grafana](http://localhost:3001/…)`. Mai altri schemi.

---

## 4. Le note, per tipo

Proprietà con nomi italiani, minuscoli, con `_`; nessuna si chiama `file`,
`note`, `formula` o `this` (sono namespace di Bases, §1.4). I valori di
parole sono quelli che l'app mostra (`RunToneInfo.word`, `StopCode.label`).
Ogni nota ha `tipo` e un tag `brainiac/<tipo>`. **Nel frontmatter solo ciò
che Bases e il grafo interrogano**; il resto va nel corpo. Nessun titolo
`#` nel corpo: il titolo in linea di Obsidian è il nome del file.

### 4.1 Esecuzione

```yaml
---
tipo: esecuzione
progetto: "[[progetti/rete7.md|rete7]]"
inizio: 2026-10-11T18:12:53
fine: 2026-10-11T18:31:04
durata_s: 1091
esito: fallita
motivo: errore di comunicazione
tono: esterno
file_scritti: 3
token_out: 9120
energia_gpu_wh: 88.9
tags:
  - brainiac/esecuzione
  - brainiac/tono/esterno
---
```

- `inizio`/`fine`: ora locale senza fuso, al secondo; assenti per le legacy.
- `esito`, `motivo`, `tono`: da `runToneOfInfo(run)`: `word`, `reason`
  (assente se nullo) e il tono come parola: `passata` · `attenzione` ·
  `fallita` · `esterno` · `senza-verdetto`. Il tag del tono c'è per ogni
  esecuzione (colora il grafo, §7).
- `energia_gpu_wh` solo se misurata, mai per un contenitore (F4 D9).
- Squadre: un contenitore ha `file_scritti: 0` e nel corpo «## Parti»;
  un figlio ha nel corpo «Parte di [[…]]» e l'agente
  (`AgentRegistry.displayName`).
- Piano: `file_scritti: 0` e nel corpo «## File proposti (modalità Piano)».

Corpo:

```markdown
**fallita** · errore di comunicazione · 11 ott 2026, 18:12–18:31 · [[progetti/rete7.md|rete7]]

> [!warning] Il motore AI non ha risposto: i file scritti possono essere a metà.

%% brainiac:richiesta %%
> [!quote] Richiesta
> ‹prime 80 lettere, filtrate e neutralizzate›
%% brainiac:fine %%

## Riassunto
‹solo per passata e con riserva: summary filtrato, neutralizzato, ≤ 600›

## File scritti
- [[codice/rete7/lib/game/water_grid.dart.md|lib/game/water_grid.dart]]

## Comandi
- 1 comando: `cat`
%% brainiac:comandi %%
- ‹prima riga, ≤ 120, filtrata e neutralizzata›
%% brainiac:fine %%

%% brainiac:errore %%
## Errore
‹prima riga del testo dell'errore, ≤ 200, filtrata e neutralizzata›
%% brainiac:fine %%

## Numeri
- Esecuzione task-1791735173214 · agente · dalla chat
- 18 min 11 s · 25 passi (3 falliti) · 12 iterazioni · 1 comando
- Token: 846.990 in ingresso, 9.120 in uscita
- Energia GPU nella finestra: 88,9 Wh (un massimo: comprende altro lavoro della GPU)
```

- La **prima riga** è parola, motivo, giorno, ore e progetto; il callout
  c'è solo con `RunToneInfo.hint`.
- Il **riassunto** (D7): `summary` solo se il verdetto è `passed` o
  `passedWithConditions`, ≤ 600; `rationale` solo per quei verdetti, ≤ 300
  e solo se dice più della parola e del motivo. Per fallite e bloccate il
  testo dell'errore (`rationale`, o un `summary` che lo ripete) va solo nel
  blocco `brainiac:errore`, con l'opt-in «Testo degli errori».
- I **comandi**: di default solo i programmi, contati (`flutter ×2, cat`),
  con `commandPrograms` (§11); con l'opt-in «Comandi» anche la prima riga.
- I marcatori `%% brainiac:<nome> %%` … `%% brainiac:fine %%` sono
  commenti di Obsidian, nascosti in lettura (il vault si apre in lettura,
  D9): servono a togliere il blocco (§8.4).
- L'id va nel corpo, intero e sanitizzato (`:` e `/` → `-`), mai nel
  frontmatter (`task:…` sembra un URI, §1.4).
- Numeri nel corpo in formato italiano (`88,9`), nel frontmatter con il
  punto; date con il mese in lettere («11 ott»), mai «11/10», che in
  un'interfaccia inglese si legge 10 novembre.

### 4.2 File

```yaml
---
tipo: file
progetto: "[[progetti/rete7.md|rete7]]"
percorso: lib/game/water_grid.dart
genere: codice
esecuzioni: 2
ultimo_esito: fallita
ultima_scrittura: 2026-10-11T18:31:04
importato_da: 3
dipendenti: 4
tags:
  - brainiac/file
---
```

- `genere`: `codice` o `test` (`SourceKind`); per un file scritto ma non
  scansionato (un `.yaml`) `altro`.
- `esecuzioni`, `ultimo_esito`, `ultima_scrittura`: da `RunTouches`
  (vince l'ultima finita, F4 D16), mai le proposte di Piano. Un file solo
  del livello codice ha `esecuzioni: 0` e niente `ultimo_*`.
- `importato_da`, `dipendenti`: dalla scansione e da `BlastIndex`
  (dipendenti non test entro 2). Solo per i progetti scansionati (§8.5).
- Corpo: il path (testo neutralizzato), «## Scritto da» (link · parola ·
  motivo), «## Importa» e «## Importato da» (≤ 50 link, poi «e altri N»),
  «## Librerie», «È in un ciclo d'import» se c'è. **Mai il contenuto del
  file.** Niente liste di link nel frontmatter: i link del corpo bastano a
  backlink e grafo.

### 4.3 Progetto

```yaml
---
tipo: progetto
cartella: /home/…/agent_workspace/rete7
genere: Flutter
esiste: true
esecuzioni: 14
file_toccati: 21
codice_nel_vault: false
file_scansionati: 47
tags:
  - brainiac/progetto
---
```

Corpo: la **prima riga della descrizione** (come il sottotitolo della
dashboard; senza descrizione «Nessuna descrizione: la scrivi nella pagina
del progetto»); il link alla board; «## Descrizione» (tutta, ≤ 1.200, solo
se è più lunga della prima riga); «## Esecuzioni» (le 50 più recenti, link
e parola); «## File toccati»; «## Memoria del progetto» (di default un link
`file://` a `.brainiac/memory.md` se esiste; il testo, filtrato e ≤ 4.000,
solo con l'opt-in «Memoria dei progetti»); «## Skill» (i nomi); «## Regole»
(un link `file://`, mai il testo). La descrizione è scritta dall'utente o
accettata da lui: passa da `scrubSecrets` e `mdText`. La sandbox ha la
stessa forma, con la memoria globale.

### 4.4 Riepilogo del giorno

I conteggi sono quelli veri del 13 ottobre (ora locale); token, energia e
risposte sono d'esempio.

```yaml
---
tipo: riepilogo
giorno: 2026-10-13
esecuzioni: 6
passate: 1
da_guardare: 2
fallite: 0
fermate_da_fuori: 3
prima_dei_verdetti: 0
motivo_principale: modello non raggiungibile
token_in: 1203400
token_out: 18200
energia_gpu_wh: 140.2
risposte_chat: 0
tags:
  - brainiac/riepilogo
---
```

- **Il giorno** è `[DateTime(a, m, g), DateTime(a, m, g + 1))` in ora
  locale: 25 ore il 25 ottobre 2026, 23 a fine marzo. Niente
  `summariseDay` (finestra di 24 h e non puro, §1.6): il conto è in
  `vault_recap.dart`.
- **Esecuzioni** per `startedAt`; **token ed energia** dai props delle
  stesse esecuzioni (`promptTokens`, `completionTokens`, `energyWh`), così
  un'esecuzione che passa la mezzanotte ha tutto nel giorno in cui è
  partita. `energia_gpu_wh` è un massimo (F4 D9) e il corpo lo dice.
- **Dal registro** solo le righe `chat` del giorno: «Risposte in chat su
  questa macchina: N (token …)». Il registro è per macchina, non per
  memoria (§1.1).
- Un giorno ha un riepilogo se ha un'esecuzione o una risposta in chat.
- Corpo: «**martedì 13 ottobre 2026** · 6 esecuzioni: 1 passata, 2 da
  guardare, 3 fermate da fuori. Motivo più frequente: modello non
  raggiungibile (3 volte).»; l'elenco delle esecuzioni (link e parola); i
  consumi; il link «Apri il dashboard degli agenti su Grafana per questo
  giorno» (`from`/`to` = le due mezzanotti in ms epoch, la base di Grafana
  arriva nell'ingresso del piano, D20); sotto: «Prometheus tiene 15 giorni:
  dal 28 ottobre questo dashboard sarà vuoto.»
- **Solo cresce** (D14): il manifest tiene per ogni riepilogo gli id delle
  sue esecuzioni (`runs`). Si riscrive se le esecuzioni del giorno in
  memoria contengono tutte quelle registrate (un'esecuzione finita dopo
  mezzanotte entra); se la memoria ne ha perse (potatura), il riepilogo
  resta com'era.

### 4.5 Indice (`BrainiacPlus.md`)

- Tre righe: «Le note di queste cartelle le scrive BrainiacPlus e si
  aprono in lettura. Se ne cambi una diventa tua e l'app smette di
  aggiornarla; se la rinomini o la sposti, l'app la segue. Per appunti tuoi
  usa altre cartelle.»
- Link alle tre viste, alle board, ai progetti; i riepiloghi degli ultimi 7
  giorni; `![[Esecuzioni.base#Da guardare]]` (4 colonne strette).
- **Legenda** del grafo, che ha solo colori mentre l'app usa anche i
  glifi: «verde passata ✓ · ambra da guardare ! · rosso fallita ✕ ·
  lavanda fermata da fuori ⏻ o prima dei verdetti ◯ · indaco i file ·
  arancio i progetti · viola i riepiloghi. Ogni nota dice anche la parola.»
- «Per le date in italiano nelle proprietà: Settings → General → Language
  → Italiano.»

### 4.6 Scrittura: YAML e Markdown

- **YAML** (`yamlValue`): una stringa è **nuda** quando la libreria `yaml`
  di Obsidian la lascerebbe nuda, con una regola prudente: non vuota; il
  primo carattere non è fra ``- ? : , [ ] { } # & * ! | > ' " % @ ` `` e
  non è uno spazio; nessun `: `, nessun ` #`, non finisce con `:` o con
  uno spazio; non si legge come numero, booleano o null (`true`, `No`,
  `~`, `1e3`, `0x1F`…); solo caratteri stampabili. Altrimenti fra **doppi
  apici** con `\\`, `\"`, `\n`, `\t` e `\uXXXX` per C0, DEL, C1, U+2028,
  U+2029, U+FEFF. Numeri, booleani, date e date-ora nudi; liste a blocchi
  `  - `; chiavi solo dal codice; mai stringhe su più righe. Così una
  riserializzazione di Obsidian (§1.4) non cambia niente; quello che la
  regola non prevede lo assorbe l'impronta di contenuto (§8.2).
- **Markdown** (`mdText`), per **ogni** testo libero: NUL e controlli C0
  tolti, a capo → spazio; `&` → `&amp;`, `<` → `&lt;`, `>` → `&gt;`
  (niente HTML, e `<%` di Templater non resta mai nel testo); una barra
  rovescia davanti a ``\ ` * _ [ ] # | = % ^ ~ $ { }`` (niente code span,
  quindi niente `$=` di Dataview, niente `{{`); `<schema>:` di ogni URI che
  non sia `http`/`https` → `<schema>\:` (verificato al commit 2: non è un
  link, il ripiego `꞉` U+A789 non serve).
- **Al commit 2** (verificato in un'istanza di prova 1.14.4): `%` solo
  dentro `%%`; anche `@` (un indirizzo diventerebbe un link `mailto:`); un
  URL http(s) resta intero, con `&` → `&amp;`, perché Obsidian mostra gli
  escape dentro un autolink e li mette nell'href; un `-`, `+` o `1.` in
  testa riga escapato. Fra doppi apici C0 come li scrive la libreria
  (`\0`, `\t`, `\x01`, `\e`…); `'…'` quando c'è `"` e non `'`. Dopo un
  `processFrontMatter` vuoto il frontmatter dei quattro tipi di nota resta
  byte per byte uguale; cambiano solo i casi prudenti (`-x`, `?x`, `:x`,
  `No`, `yes`, `...x` restano nudi), un a capo (blocco `|-`), un tab
  interno (nudo), DEL, C1, U+2028/9 e U+FEFF (crudi): lo assorbe
  l'impronta di contenuto.
- I test non hanno un parser YAML (`package:yaml` è solo transitivo e
  `pubspec.yaml` non si tocca): l'app ha un lettore del **sottoinsieme**
  che scrive e che Obsidian riscrive (mappe e liste a blocchi, liste
  `[a, b]`, scalari nudi, `'…'` e `"…"`), che serve anche alle impronte
  (§8.2).

---

## 5. Bases

Tre file, scritti alla creazione e poi solo se intatti (D4), **nel formato
che Obsidian scrive** (D17): liste a blocchi, espressioni senza apici. I
test confrontano byte per byte con golden catturati da Obsidian 1.14.4
(`test/fixtures/vault/golden/`; il primo è
`/tmp/claude-1000/f6-arch/golden/Esecuzioni.base`). Ogni colonna di ogni
vista ha un `displayName`.

**`Esecuzioni.base`** (qui con liste e mappe in una riga per spazio; il
file ha liste e mappe a blocchi, come il golden):

```yaml
filters:
  and:
    - file.inFolder("esecuzioni")
    - tipo == "esecuzione"
formulas:
  stato: if(tono == "passata", "passata", if(tono == "attenzione", "da guardare", if(tono == "fallita", "fallita", if(tono == "esterno", "fermata da fuori", "prima dei verdetti"))))
  minuti: (durata_s / 60).round(1)
  giorno: inizio.format("YYYY-MM-DD")
properties:
  file.name: {displayName: Esecuzione}
  note.progetto: {displayName: Progetto}
  note.inizio: {displayName: Inizio}
  note.esito: {displayName: Esito}
  note.motivo: {displayName: Motivo}
  note.file_scritti: {displayName: File scritti}
  note.token_out: {displayName: Token in uscita}
  note.energia_gpu_wh: {displayName: "Energia GPU (Wh, massimo)"}
  formula.stato: {displayName: Stato}
  formula.minuti: {displayName: Minuti}
  formula.giorno: {displayName: Giorno}
views:
  - type: table
    name: Tutte
    order: [file.name, progetto, inizio, esito, motivo, formula.minuti, file_scritti, token_out, energia_gpu_wh]
    sort: [{property: inizio, direction: DESC}]
    summaries: {token_out: Sum, energia_gpu_wh: Sum}
  - type: kanban
    name: Per stato
    groupBy: {property: formula.stato, direction: ASC}
    groupOrder: [passata, da guardare, fallita, fermata da fuori, prima dei verdetti]
    order: [file.name, progetto, motivo]
  - type: table
    name: Da guardare
    filters:
      or:
        - tono == "fallita"
        - tono == "attenzione"
        - tono == "esterno" && file_scritti > 0
    order: [file.name, progetto, esito, motivo]
    sort: [{property: fine, direction: DESC}]
  - type: table
    name: Fermate da fuori
    filters: {and: [tono == "esterno"]}
    groupBy: {property: formula.giorno, direction: DESC}
    order: [file.name, progetto, motivo, file_scritti]
  - type: table
    name: Ultimi 7 giorni
    filters: {and: [inizio >= today() - "7d"]}
    order: [file.name, progetto, esito, motivo]
    sort: [{property: inizio, direction: DESC}]
  - type: table
    name: Per progetto
    groupBy: {property: progetto, direction: ASC}
    order: [file.name, inizio, esito]
```

- **«Per stato»** (D13): cinque colonne, una per `RunTone`, in Dart nella
  stessa tabella che genera formula e `groupOrder`; un test controlla che
  ogni `RunTone` abbia la sua colonna. «Fermata da fuori» e non «dal
  motore AI»: il tono esterno vale anche per l'app chiusa a metà
  (`interrupted`).
- **«Da guardare»**: fallite, da guardare, e le fermate da fuori che hanno
  **scritto file** (il caso «il file può essere a metà»). Sui dati veri 8
  su 15; le 5 fermate senza file stanno solo in «Fermate da fuori». La
  terza riga del filtro (`&&` in un'espressione) funziona: **verificato
  al commit 12** (`base:query` nell'istanza di prova dà le 8 esecuzioni
  attese sui dati veri); il ripiego non serve.
- **Al commit 12** (verificato in un'istanza di prova 1.14.4, golden in
  `test/fixtures/vault/golden/`): qualunque sia l'ordine letto, Obsidian
  scrive le chiavi del file nell'ordine `filters` · `formulas` ·
  `summaries` · `properties` · `views`, quelle di una vista nell'ordine
  `type` · `name` · `filters` · `groupBy` · `groupOrder` · `order` ·
  `sort` · `limit` · `summaries`, e `property` prima di `direction`;
  `formulas`, `properties` e `summaries` restano nell'ordine del file.
  Ogni vista aperta (anche con `#<vista>`) e chiusa lascia sha256 e mtime
  uguali.
- La vista scelta in Obsidian non finisce nel file; un ordinamento, una
  larghezza di colonna, un filtro cambiato sì: è uso normale, e la card lo
  chiama «viste personalizzate da te» con «Ripristina le viste» (§10).

**`Codice toccato.base`**: filtri `file.inFolder("codice")` e `tipo ==
"file"`; viste «Toccati dalle esecuzioni» (`esecuzioni > 0`, `groupBy:
progetto`, ordine per `ultima_scrittura` decrescente; colonne File,
Percorso, Esecuzioni, Ultimo esito, Ultima scrittura, Dipendenti), «Più
dipendenti» (`dipendenti` decrescente, `limit: 50`), «Tutto il codice»
(`groupBy: progetto`).

**`Riepiloghi.base`**: `file.inFolder("riepiloghi")` e `tipo ==
"riepilogo"` (come le altre due, così una nota tua nella cartella non
entra nelle somme); una tabella per
`giorno` decrescente con Esecuzioni, Da guardare, Fallite, Fermate da
fuori, Token in uscita, Energia GPU e `summaries` a somma.

---

## 6. Canvas

Una board **per progetto con esecuzioni** in memoria,
`canvas/<progetto>.canvas`, JSON Canvas 1.0 scritto a mano
(`vault_canvas.dart`, nessuna dipendenza), **nel formato di Obsidian**
(D17): `{\n\t"nodes":[\n\t\t{nodo},…\n\t],\n\t"edges":[\n\t\t{arco}\n\t]\n}`,
nodi compatti in una riga, chiavi in ordine fisso, testo non ASCII non
escapato, nessun a capo finale (golden:
`/tmp/claude-1000/f6-arch/golden/rete7.canvas`).

- **Intestazione**: nodo `text` a (0, −200), 400×120: `## [[progetti/x.md|x]]`
  e «14 esecuzioni · +8 senza file (5 fermate da fuori, 3 da guardare)».
- **Esecuzioni**: solo quelle che hanno **scritto o proposto file**, le 30
  finite per ultime, colonna a x = 0, passo 130, 400×110; nodo `text` con
  `**[[<nota>|11 ott 18:12]]**`, parola e motivo, «N file». Colore dal tono,
  in esadecimale dell'HUD: passata `#4ADE80`, attenzione `#F59E0B`, fallita
  `#EF4444`, esterno e senza verdetto `#C4C1E6` (`GraphNodeStyle.neutral`,
  come in app). Oltre 30: «e altre N in [[Esecuzioni.base|Esecuzioni]]».
- **File**: un `group` per cartella (etichetta il path della cartella;
  quella del progetto «(radice del progetto)»), a x = 560, impilati con 40
  px fra l'uno e l'altro; dentro, nodi `text` 360×60 con il link.
- **Archi** senza etichetta, `fromSide: right`, `toSide: left`: verso il
  **gruppo** quando l'esecuzione tocca più di 3 file di quella cartella
  (verificato: un arco verso un gruppo si disegna), verso il file
  altrimenti. Un'esecuzione da 17 file disegna un arco per cartella, non 17.
- Id stabili: `run-<h6>`, `file-<h6 del path>`, `group-<h6 della cartella>`;
  coordinate intere.
- Spostare le carte è ciò che una board invita a fare: da lì la board è
  dell'utente (D4) e la card lo dice («Board di rete7 sistemata da te: la
  lascio com'è» · «Ripristina»).
- **Niente board per esecuzione**: la nota elenca i suoi file e il grafo
  locale li mostra.
- **Al commit 13** (verificato in un'istanza di prova 1.14.4, golden
  `test/fixtures/vault/golden/rete7.canvas`): Obsidian ha riscritto una
  versione indentata e con `\u00b7` della board della fixture negli stessi
  byte che scrive l'app; aperta e chiusa, sha256 e mtime restano uguali,
  anche quella dei dati veri («14 esecuzioni · +8 senza file (3 da
  guardare, 5 fermate da fuori)», 6 esecuzioni, 7 cartelle; l'esecuzione
  da 17 file disegna 10 archi). Scelte: la board c'è solo per un progetto
  (mai la sandbox) con almeno un'esecuzione che ha scritto o proposto un
  file disegnabile (un file legacy senza cartella non lo è); il
  contenitore di una squadra non è un'esecuzione della board (le parti sì,
  con i loro file, F4 D15), quindi l'intestazione può contare una
  esecuzione meno della nota del progetto; i toni fra parentesi
  nell'ordine dei riepiloghi; le cartelle per nome, la radice per ultima;
  la nota del progetto ha «Board: [[…]]» dopo la prima riga e l'indice
  «## Board».

---

## 7. `.obsidian/`: la pre-semina

Solo in un **vault appena creato** (nessun `.obsidian/` nella cartella o
sopra), una volta (D9). Non nel manifest: da lì `.obsidian/` è di Obsidian
e dell'utente; il manifest registra solo `preseeded: true`.

- **`app.json`**: `{"openBehavior": "file:BrainiacPlus.md",
  "defaultViewMode": "preview"}` (verificato: Obsidian tiene le due chiavi).
  Niente `alwaysUpdateLinks`: la scelta sui link resta all'utente.
- **`graph.json`**: `"search": "-path:canvas"` (la board fuori dal
  grafo), `showArrow: true`, `showOrphans: true` e i gruppi di colore, uno
  per tag, esatti e senza prefissi:
  1. `tag:#brainiac/tono/passata` → `HudTheme.ok` `#4ADE80`
  2. `tag:#brainiac/tono/attenzione` → `HudTheme.amber` `#F59E0B`
  3. `tag:#brainiac/tono/fallita` → `HudTheme.danger` `#EF4444`
  4. `tag:#brainiac/tono/esterno` → `GraphNodeStyle.neutral` `#C4C1E6`
  5. `tag:#brainiac/tono/senza-verdetto` → `GraphNodeStyle.neutral` `#C4C1E6`
  6. `tag:#brainiac/file` → `HudTheme.indigo` `#6366F1`
  7. `tag:#brainiac/progetto` → `HudTheme.accentGlow` `#FB923C`
  8. `tag:#brainiac/riepilogo` → `HudTheme.violetSoft` `#A78BFA`

  I colori stanno come interi in `vault/` (puro); un test Flutter li
  confronta con `RunToneStyle.of(tono).color` e `HudTheme`.
- **`types.json`**: `inizio`, `fine`, `ultima_scrittura` → `datetime`;
  `giorno` → `date`; `durata_s`, `file_scritti`, `token_in`, `token_out`,
  `energia_gpu_wh`, `esecuzioni`, `importato_da`, `dipendenti`,
  `file_toccati`, `file_scansionati`, `passate`, `da_guardare`, `fallite`,
  `fermate_da_fuori`, `prima_dei_verdetti`, `risposte_chat` → `number`;
  `esiste`, `codice_nel_vault` → `checkbox`. Il vault è dedicato (D18):
  nessun conflitto con i tipi di un vault dell'utente.
- Niente `core-plugins.json`, `workspace.json`, plugin, temi.
- **Al commit 14** (verificato in un'istanza di prova 1.14.4 su una copia
  della memoria vera, in una cartella senza `.obsidian/` sopra): il vault
  si apre su `BrainiacPlus.md` in lettura; il grafo ha 54 nodi su 55 file
  (la board fuori), i colori del tono, dei file, dei progetti e dei
  riepiloghi; `inizio` ha il widget data e ora, `durata_s` numero.
  Obsidian completa `graph.json` con i suoi default e tiene le nostre
  chiavi; l'esportazione dopo non tocca `.obsidian/`. I tre file sono
  scritti come Obsidian scrive la sua configurazione (due spazi, nessun a
  capo finale). Una cartella che ha già `.obsidian/`, o che sta dentro un
  vault, non riceve niente, né allora né dopo; nemmeno un manifest
  illeggibile ricostruito per adozione (non è un vault nuovo).

---

## 8. Manifest di proprietà e rigenerazione

### 8.1 Formato

`<radice>/.brainiac-vault/manifest.json`, scritto in modo atomico (`tmp/`,
`flush`, `rename`):

```json
{
  "schema": 1,
  "app": "BrainiacPlus 2.x",
  "memory": "/home/utente/.brainiac/knowledge_graph.json",
  "preseeded": true,
  "createdAt": "2026-10-19T09:30:00Z",
  "exportedAt": "2026-10-19T09:31:12Z",
  "dirs": ["esecuzioni", "esecuzioni/2026-10", "codice", "codice/rete7"],
  "scans": {"/home/…/agent_workspace/rete7": {"files": 47}},
  "entries": {
    "esecuzioni/2026-10/2026-10-11 18.12 rete7.md": {
      "kind": "run", "source": "task:1791735173214",
      "raw": "<sha256>", "content": "<sha256>", "own": "<sha256>",
      "gone": false
    },
    "riepiloghi/2026-10-13.md": {
      "kind": "recap", "source": "recap:2026-10-13",
      "raw": "…", "content": "…", "own": "…", "gone": false,
      "runs": ["task:1791842512345", "…"]
    }
  }
}
```

- `source`: `task:…`, `file:/abs/path`, `rel:<path>` (legacy),
  `project:/abs`, `recap:2026-10-13`, `canvas:/abs/progetto`,
  `base:Esecuzioni`, `home`. Da `source` si ritrova il nome congelato (D6).
- `touched` (solo `file`/`code`): vero se un'esecuzione l'ha scritto
  almeno una volta; resta vero.
- `dirs`: le cartelle create dall'app (per toglierle solo se vuote, §8.4).
- `scans`: quanti file aveva l'ultima scansione affidabile di ogni
  progetto (guardia delle cancellazioni, §8.4).

### 8.2 Tre impronte

| Impronta | Su cosa | Serve a |
|---|---|---|
| `raw` | i byte | «è identico»: niente da scrivere |
| `content` | la forma semantica: `.md` → frontmatter riletto dal lettore del sottoinsieme (valori senza apici, ordine canonico) + corpo con gli spazi in coda alle righe tolti; `.base` → l'albero riletto, in ordine canonico; `.canvas` → il JSON decodificato, chiavi ordinate | «vuol dire la stessa cosa»: una riserializzazione di Obsidian non è una modifica, e non si riscrive una nota per cambiarle solo gli apici |
| `own` | `content` con ogni `[[…]]` ridotto a `[[]]` (destinazione **e** testo), nei `.md` e nei testi e nelle etichette dei `.canvas` | «è ancora dell'app»: un aggiornamento dei link dopo una rinomina (§1.4) non la rende dell'utente |

- Un file che il lettore non sa rileggere ha `content = own = raw`: ogni
  byte cambiato lo rende dell'utente (la scelta prudente).
- Il prezzo dichiarato: un utente che cambia **solo** la destinazione o il
  testo di un link in una nota dell'app se lo vede riscritto. È raro; la
  rinomina che congela decine di note no.
- Si legge e si fa l'impronta di **ogni** file a ogni esportazione: niente
  scorciatoie su `size` e `mtime`, che su FAT/exFAT hanno 2 s di grana
  (con 1.400 note da ~1 KB sono pochi ms, §8.7).
- **Al commit 5** (verificato in un'istanza di prova 1.14.4, file in
  `test/fixtures/vault/obsidian/`): stessa `own` dopo la rinomina di §1.4 e
  dopo una nuova (progetto, file e contenitore di una squadra rinominati:
  link corti nel frontmatter e nel corpo); stesso `content` per la `.base`
  e la `.canvas` riserializzate; e stesso `content` dopo un
  `processFrontMatter` vuoto anche nei casi che la regola di §4.6 non
  prevede, perché il lettore ora legge i blocchi letterali (`|-`, `|2-`,
  `|`, `|+`) con cui Obsidian scrive un a capo.

### 8.3 Regole di scrittura (`applyVaultPlan`)

Per ogni file del piano:

| Sul disco | Nel manifest | Cosa fa |
|---|---|---|
| non c'è | non c'è | **scrive** (crea le cartelle, le registra in `dirs`) |
| non c'è | c'è, `gone: false` | **cerca dove è andato**: un solo file fuori dal manifest, con la stessa estensione e la stessa `own` → la voce **segue** (path nuovo, nome congelato lì); se no `gone: true` |
| non c'è | `gone: true` | niente, finché l'utente non preme «Rimetti le note tolte» |
| c'è, `own` = manifest | c'è | **dell'app**: se il `content` pianificato è diverso da quello sul disco, riscrive (dopo una rinomina tornano i link col percorso intero); se è uguale, al più aggiorna `raw` |
| c'è, `own` ≠ manifest | c'è | **cambiato dall'utente**: non lo tocca, lo conta (note: «cambiate da te»; `.base`: «viste personalizzate da te»; `.canvas`: «board sistemate da te») |
| c'è | non c'è | **adotta** se il journal lo nomina con lo stesso `raw`, se il suo `content` è esattamente quello pianificato, o se è vuoto (solo spazi: un link cliccato in Obsidian crea un file vuoto); altrimenti **non suo**: non lo tocca, lo conta, il piano non lo scrive |

- **Ordine** di un'esportazione: `tmp/` svuotata → journal riletto →
  rinomine seguite (un giro sui file del vault fuori dalle cartelle
  nascoste, solo se manca qualche voce) → piano, con i nomi del manifest
  per `source` → scritture → cancellazioni → manifest. Così una nota
  rinominata non viene riscritta al suo vecchio posto.
- **Scrittura**: in `.brainiac-vault/tmp/`, poi una riga nel **journal**
  (`journal.jsonl`: path, `raw`, `content`, `own`, `kind`, `source`) con
  `flush`, poi `rename` sul posto. Subito prima del `rename` si ricalcola
  `own` sul disco: un salvataggio dell'utente arrivato prima vince; uno che
  cade fra il ricontrollo e il `rename` (microsecondi) si perde, e resta nel
  recupero file di Obsidian. Non è una garanzia, è una finestra piccola.
- **Inizio di ogni esportazione**: `tmp/` svuotata; il journal riletto (le
  voci il cui file ha ancora quel `raw` entrano nel manifest), il manifest
  salvato con `flush`, il journal svuotato.
- **Durante**: il manifest si salva ogni 100 scritture e alla fine,
  anche dopo un errore, sempre con `flush`.
- **Manifest illeggibile o perso** in una cartella che ha note dell'app: si
  ricostruisce per **adozione** (ogni file uguale al piano torna dell'app);
  il resto è contato come «non suo». La card lo dice.

### 8.4 Archivio, cancellazioni, sezioni opzionali

- Un file del manifest **fuori dal piano**:
  - `run`, `file` toccato, `project`, `recap`, `canvas`, `base`, `home` →
    **resta** (archivio, D5). Non si riscrive: la fonte non c'è più.
  - `code` non toccato → si **cancella** se intatto, quando il suo
    progetto non è più nel livello codice o il file non è più nella
    scansione; se cambiato resta e lascia il manifest.
- **Guardia delle cancellazioni**: niente cancellazioni di `code` per un
  progetto se la scansione è fallita, è `truncated`, o ha meno della metà
  dei file della precedente (`scans`) con il livello ancora acceso (un
  disco smontato, un cambio di branch): la card dice «Scansione di X
  incompleta: non tolgo note».
- Le cartelle in `dirs` rimaste vuote si tolgono; le altre mai.
- **Sezioni opzionali**: spegnere un opt-in toglie i blocchi
  `%% brainiac:richiesta %%` / `comandi` / `errore` e il testo della
  memoria da **ogni** nota dell'app intatta, anche d'archivio. Le note
  cambiate restano con il testo e la card lo dice («3 note cambiate da te
  contengono ancora il testo delle richieste»). Copie già fatte dal
  recupero file di Obsidian, dal cestino, da backup o sincronizzazioni
  restano: la card lo dice (§10). Accendere un opt-in lo aggiunge solo alle
  note che si rigenerano.

### 8.5 Quando gira

- **Dopo ogni esecuzione**: `observeRun` (una riga, §16) chiama
  `VaultSync.schedule(meta.root ?? meta.project)`; si esporta 5 s dopo
  l'ultima chiamata (una squadra finisce a raffica), un'esportazione alla
  volta, una sola in coda. Un'esecuzione registrata senza `meta` non la fa
  partire: entra alla prossima (il piano è sempre completo).
- **All'avvio**: una esportazione completa ~20 s dopo che l'app è partita,
  se il vault è acceso (cambia `memory.md` dal server MCP, cambia il codice;
  il riepilogo di ieri si completa).
- `VaultSyncController` **non osserva** il grafo: lo legge al momento di
  esportare (osservarlo lo ricostruirebbe a ogni registrazione, perdendo il
  timer).
- **Ambito**: dopo un'esecuzione il piano contiene tutta la memoria, i
  riepiloghi e i progetti, e riscansiona solo il progetto dell'esecuzione;
  le note di codice degli altri progetti sono **fuori ambito**: né scritte
  né cancellate. «Rigenera», l'avvio, accendere il vault, un opt-in o il
  codice di un progetto fanno l'ambito completo.
- **I progetti scansionati**: quelli con il livello codice acceso e quelli
  con file scritti dalle esecuzioni (rete7 costa 1 ms).
- **«Apri in Obsidian»** su una nota non ancora scritta: `flush()`, poi
  apre (un file scritto un istante prima si apre, §1.4).
- Con il vault spento nessuna esportazione; le note già scritte restano.

### 8.6 Una memoria, uno scrittore

- Il manifest nomina la memoria con il path **risolto**. Un'istanza con
  un'altra memoria (`flutter run` dal repo, o l'app lanciata da un'altra
  cartella: `persistPath` dipende da `Directory.current`, §1.6) **non
  esporta** e la card lo dice («Questo vault è della memoria di
  ~/.brainiac; questa istanza usa ~/BrainiacPlus/.brainiac») con «Collega
  questo vault a questa memoria» (conferma; da lì scrive l'altra memoria).
- `.brainiac-vault/lock`: creato con `File.create(exclusive: true)`;
  dentro pid, ora d'avvio del processo (`/proc/<pid>/stat`, campo 22) e
  memoria. Un lock con un processo vivo e la stessa ora d'avvio → si
  aspetta e si riprova una volta, poi «Un'altra istanza di BrainiacPlus sta
  scrivendo qui»; un lock morto o di un pid riusato si riprende. Nello
  stesso processo «Rigenera» e le esportazioni passano dalla stessa coda.

### 8.7 Isolate e budget

- Sul thread UI solo la fotografia degli ingressi: `graph.toJson()` (34 KB
  oggi), la lista dei progetti con le descrizioni, le preferenze, il path
  del registro, la base di Grafana, l'ora. Il resto in `Isolate.run`.
- Il piano è una funzione pura `planVault(VaultInput) → VaultPlan`; le
  regole di §8.3 sono `applyVaultPlan`.

| Passo | Budget | Riferimento |
|---|---|---|
| Fotografia sul thread UI | ≤ 2 ms | `toJson` di 200 esecuzioni |
| `planVault` (200 esecuzioni, 50 file, 11 progetti, 30 giorni) | ≤ 30 ms | stringhe |
| Prima scrittura, ~60 file | ≤ 300 ms | disco locale |
| Dopo un'esecuzione, senza livello codice | ≤ 100 ms, ≤ 12 scritture | |
| All'avvio, senza livello codice | ≤ 400 ms | tutte le impronte |
| Livello codice di verdeurbano, prima volta (727 note) | ≤ 1,5 s | scansione 191 ms |
| … di nuovo senza cambi | ≤ 400 ms, 0 scritture | lettura e SHA-256 di ~1 MB |
| Memoria del piano | ≤ 20 MB | 1.305 note da ~1 KB |

`tool/vault_preview.dart` (commit 9 e 16) misura questi numeri sui dati
veri.

- **Al commit 16** (copie della memoria e del registro del 2026-10-19;
  il tool stampa i budget che valgono, `budgets`): 55 note (15 esecuzioni, 21 file, 9
  progetti, 5 riepiloghi, 3 viste, 1 board, l'indice), 3 di pre-semina e
  il manifest. Compilato AOT, come l'app: piano 3 ms, prima scrittura
  11 ms, di nuovo 13 ms e 0 scritture; il livello codice di
  verdeurbano (727 note) 147 ms la prima volta, 170 ms e 0 scritture
  di nuovo; testo del piano 885 KB. Con `dart run` (JIT) il primo piano di
  un processo nuovo costa 37 ms perché compila il codice che esegue; dal
  secondo 6 ms. La riga lo dice (`aot`).

---

## 9. «Apri in Obsidian»

### 9.1 Rilevare Obsidian

- **Installato**: `canLaunchUrl(Uri.parse('obsidian://open'))`.
- **Flatpak o no**: esiste
  `~/.local/share/flatpak/exports/share/applications/md.obsidian.Obsidian.desktop`
  o lo stesso sotto `/var/lib/flatpak/exports/`. Serve all'avviso sulla
  cartella (§3.1).
- **Conosce il vault?** Si legge (sola lettura) il primo registro che
  esiste fra:
  1. `~/.var/app/md.obsidian.Obsidian/config/obsidian/obsidian.json` (Flatpak, verificato);
  2. `${XDG_CONFIG_HOME:-~/.config}/obsidian/obsidian.json` (deb, AppImage) **[non verificato qui]**;
  3. `~/snap/obsidian/current/.config/obsidian/obsidian.json` (Snap) **[non verificato]**.

  Vale se un `vaults.*.path` normalizzato è la cartella del vault o un suo
  antenato. Registro assente o illeggibile = «non lo so» → la guida di
  §9.2 con «Prova comunque».

### 9.2 Il vault che Obsidian non conosce ancora

Un foglio, `ObsidianFirstOpenSheet`:

> **Obsidian non conosce ancora questo vault**
> Obsidian apre solo le cartelle che hai aperto almeno una volta come
> vault. Serve una volta sola:
> 1. «Apri Obsidian» qui sotto: si apre la finestra dei vault.
> 2. Scegli «Open folder as vault» (in italiano «Apri cartella come vault»)
>    e seleziona `~/Documents/BrainiacPlus Vault` [Copia il percorso].
>
> Poi torna qui e premi «Riprova».

Pulsanti: «Apri Obsidian» (`obsidian://choose-vault`), «Riprova» (rilegge
il registro; se ora c'è, apre la nota), «Prova comunque» (solo se il
registro è illeggibile), «Chiudi». Mai scrivere in `obsidian.json` (D10).

### 9.3 URI

- `obsidian://open?path=${Uri.encodeComponent(pathAssoluto)}`, costruito
  come stringa. **Non** `Uri(queryParameters: …)`: Dart codifica lo spazio
  come `+`, che Obsidian non decodifica; il default ha uno spazio.
- Una vista Bases: `…/Esecuzioni.base` + `%23` + il nome della vista
  codificato (verificato).
- Il path è quello scelto dall'utente, assoluto, senza realpath.
- Lancio come `launchGrafana`: `launchUrl` con
  `LaunchMode.externalApplication`, poi senza, mai un'eccezione verso la
  schermata; dietro `obsidianLauncherProvider` per i test.
- Senza Obsidian: i pulsanti non compaiono; la card dice «Obsidian non
  risulta installato: il vault resta una cartella di Markdown» e offre
  «Apri la cartella» (`Process.start('xdg-open', [path])`, argomenti e non
  una riga di shell).

### 9.4 Dove compare

Solo con il vault acceso, su Linux, e solo dove la nota c'è (nel manifest,
non `gone`):

| Superficie | Cosa apre | Come |
|---|---|---|
| Card in Generali | l'indice | «Apri in Obsidian» |
| Dettaglio dell'esecuzione (`showRunDetailSheet`) | la nota dell'esecuzione | pulsante «Obsidian» accanto a «Vicinato» |
| Intestazione di Agent Runs | `Esecuzioni.base` (con il vault spento: Impostazioni → Generali, dalla rotta `AppRoutes.settings` con `SettingsTab.general`) | icona accanto a quella di Grafana, «Apri le esecuzioni in Obsidian» |
| Grafo della memoria, barra d'info | esecuzione, file o progetto | una `GraphNodeAction` «Obsidian» |
| Grafo del codice, barra d'info su un file | la nota del file, se c'è | una `GraphNodeAction` «Obsidian» |

La pagina progetto **non** ha una voce: il suo menu è di altre due
sessioni (§1.6); la nota del progetto si apre dal grafo della memoria,
dall'indice e dalla prima riga di ogni nota d'esecuzione.

Icona `AppIcons.vault` = `LucideIcons.gem` (un segno generico, non il
logo). Tooltip «Apri la nota nel vault Obsidian».

---

## 10. La card in Impostazioni → Generali

Una sezione **«VAULT OBSIDIAN»** dopo «GUIDA INIZIALE», widget proprio
(`vault/widgets/vault_settings_card.dart`), inserita con due righe in
`preferences_tab.dart`. Componenti del design system (`SettingsCard`,
`SettingsSwitchRow`, `SettingsAction`, `StatusPill`, `SettingsWarning`,
`SettingsText`), colori dall'HUD, testi sopra la soglia del
`text_contrast_guard_test.dart`.

| Riga | Testo | Note |
|---|---|---|
| Interruttore | **Vault Obsidian** — «Scrive la memoria dell'assistente come note Markdown in una cartella tua: esecuzioni, file toccati, progetti, riepiloghi del giorno. Obsidian la apre come un vault; l'app non legge mai quello che scrivi lì.» | spento di default |
| Cartella | il path · «Cambia…» · «La cartella è tua: backup e sincronizzazioni la vedono.» | i controlli di §3.1, ognuno con la sua frase |
| Prima volta | «Crea il vault» | finché non c'è il manifest |
| Stato | «57 note · 3 viste · 1 board · aggiornato 2 min fa» | dal manifest e dall'ultimo rapporto |
| Problemi | «3 note cambiate da te: non le aggiorno [Riprendi le note dell'app]» · «Viste personalizzate da te [Ripristina le viste]» · «Board di rete7 sistemata da te [Ripristina]» · «1 file tuo con lo stesso nome: saltato» · «2 note tolte da te [Rimetti le note tolte]» · «Scansione di X incompleta: non tolgo note» · «La cartella del vault non c'è più [Ricrea la cartella]» · «Vault di un'altra memoria (…) [Collega questo vault a questa memoria]» · «Un'altra istanza sta scrivendo qui» | solo quando ci sono; un tocco elenca i path |
| Azioni | «Apri in Obsidian» · «Rigenera» (sottotitolo «Riscrive le note dell'app; quelle che hai cambiato restano tue») · «Apri la cartella» | «Apri in Obsidian» disabilitato con il motivo senza Obsidian |
| Privacy | **Testo delle richieste** — «Le prime 80 lettere di ciò che hai chiesto, in ogni esecuzione.» · **Comandi** — «La prima riga di ogni comando, al più 120 caratteri; mai il resto (un heredoc porta il contenuto dei file).» · **Testo degli errori** — «La prima riga dell'errore di un'esecuzione fallita, al più 200 caratteri: può contenere indirizzi e risposte di un server.» · **Memoria dei progetti** — «Il testo di `.brainiac/memory.md` nella nota del progetto, al più 4.000 caratteri; senza, un link al file.» Sotto tutti: «Spegnendoli il testo sparisce dalle note dell'app che non hai cambiato; copie già fatte da backup, sincronizzazioni o dal recupero file di Obsidian restano.» | spenti di default, rientrati sotto l'interruttore |
| Codice (comprimibile) | **Note del codice** — «Una nota per ogni file di codice e di test, con import e dipendenti. Mai il contenuto.» e una riga per progetto: «rete7 · 14 file» [interruttore] | oltre 2.000: disabilitato, «troppi file: 2.341 (al più 2.000)» |
| Rimando | «Grafana e Prometheus sono in Impostazioni → AI → Osservabilità.» | testo, nessun link a una scheda d'altri |

- **«Riprendi le note dell'app»**, **«Ripristina le viste»**,
  **«Ripristina»** (board): con conferma che elenca i path, copiano i file
  cambiati in `.brainiac-vault/backup/<AAAA-MM-GG HH.MM>/` e li riscrivono;
  da lì sono di nuovo dell'app.
- Senza vault acceso: solo interruttore e sottotitolo.
- Una sola esportazione alla volta: durante, «Rigenera» mostra «In
  corso…» e la riga di stato non salta.
- Chiavi stabili per i test: `vault.switch`, `vault.folder`, `vault.create`,
  `vault.status`, `vault.open`, `vault.regenerate`, `vault.requests`,
  `vault.commands`, `vault.errors`, `vault.memory`, `vault.code.<i>`,
  `vault.problem.<kind>`.

---

## 11. Privacy

**Entra nel vault**: struttura (tempi, durate, conteggi, token, energia,
esiti, motivi, path dei file e dei progetti, import, librerie, nomi delle
skill), la descrizione dei progetti, e il riassunto delle esecuzioni
**passate o con riserva**, filtrati e neutralizzati.

**Solo con opt-in, spento**: le prime 80 lettere della richiesta; la prima
riga di ogni comando (≤ 120); la prima riga del testo dell'errore di
un'esecuzione fallita o bloccata (≤ 200); il testo della memoria dei
progetti (≤ 4.000).

**Mai, nemmeno con l'opt-in**: output degli strumenti, contenuti dei file,
testo delle regole e delle skill, cronologie delle chat, estratti delle
fonti, comandi oltre la prima riga, qualunque cosa sembri un segreto.
«Mai» vale per quello che l'app copia: un riassunto **scritto dal modello**
può citarli, ed è per questo che arriva solo dalle esecuzioni riuscite,
filtrato e tagliato. Con gli strumenti web della sessione di ricerca una
pagina può guidare il modello: la neutralizzazione (§4.6) vale per ogni
testo.

**Perché il riassunto delle fallite no**: `summary` è «il riassunto di
un'esecuzione riuscita, o il testo d'errore di una fallita»
(`graph_recorder.dart:40`): la chat scrive `e.toString()`
(`ai_chat_controller.dart:2305`), lo sfondo `task.error ?? task.summary`
(`background_agents_provider.dart:336`), la squadra `ERRORE: $e`
(`team_orchestrator.dart:494`), e un verdetto d'errore ha `rationale:
error.trim()` (`run_verdict.dart:237`). Sui dati veri non si perde niente:
i 4 riassunti sono tutti di esecuzioni passate o con riserva (§1.1).

**Filtro dei segreti** (`scrubSecrets`, puro, su ogni testo libero prima
della neutralizzazione): un segmento con `api[_-]?key`, `token`, `secret`,
`passw(or)?d`, `bearer`, `authorization`, `private[_-]?key` seguito da `=`
o `:` e un valore; un'assegnazione `NOME=valore` con un nome in maiuscolo
che contiene `URL`, `DSN`, `KEY`, `TOKEN`, `SECRET`, `PASS`; le credenziali
in un URL (`schema://utente:password@`); forme note (`sk-…`,
`ghp_`/`gho_`/`ghs_…`, `xox[abp]-…`, `AKIA…`, `AIza…`, JWT `eyJ….….…`,
`-----BEGIN … KEY-----`); sequenze esadecimali o base64 di 32+ caratteri.
Il segmento diventa «[nascosto: sembra un segreto]». Oggi nei dati veri: 0.

**I programmi dei comandi** (`commandPrograms`, di default): si saltano un
`cd … &&` iniziale, le assegnazioni `NOME=valore` e gli involucri `sudo`,
`env`, `nohup`, `time`, `command`, `exec`; del primo token resta il nome
base (`/home/x/bin/tool` → `tool`); vale solo se è
`^[A-Za-z0-9._+-]{1,40}$`, altrimenti «altro». Così
`DATABASE_URL=postgres://app:pw@localhost npm run migrate` diventa `npm`.

**Dove finisce**: solo sul disco dell'utente, in una cartella sua. Il vault
è dedicato (D18): niente Sync, Publish o plugin dell'utente finché non li
accende lui. Obsidian all'avvio controlla gli aggiornamenti su GitHub.

**Gli agenti** non scrivono nel vault (non è sotto `agent_workspace`, D8)
e non lo leggono (§14).

---

## 12. Limiti di scala

| Cosa | Limite | Oggi | Oltre |
|---|---|---|---|
| Esecuzioni in memoria | 200 (tetto della memoria) | 15 | le potate restano nel vault come archivio (~1 KB l'una) |
| Esecuzioni per board | 30, solo quelle con file | 6 | «e altre N» |
| Link «Importa»/«Importato da» per nota | 50 | max 12 in rete7 | «e altri N» |
| Livello codice per progetto | 2.000 file di codice e test | 727 (verdeurbano) | interruttore disabilitato con il numero |
| Note del vault in tutto | 10.000 | ~60; ~1.350 con tutto il codice | nessun nuovo progetto nel livello codice (misurato al commit 16: 778 note `.md` indicizzate a freddo in ~1,8 s; oltre non misurato) |
| Scansione | 5.000 file | 1.048 il più grande | `truncated`: il livello codice si rifiuta e non cancella |
| Riassunto | 600 caratteri | 740 il più lungo | «…» |
| `rationale` | 300 | 81 | «…» |
| Testo dell'errore (opt-in) | 200, prima riga | — | «…» |
| Descrizione del progetto | 1.200 (il tetto del servizio) | 0 | «…» |
| Memoria del progetto (opt-in) | 4.000 | 0 | «… (troncata)» |

---

## 13. Casi limite

| Caso | Oggi nei dati | Cosa fa la F6 |
|---|---|---|
| Esecuzione legacy senza props | molte (sviluppo) | `esecuzioni/senza-data/…`, «prima dei verdetti», nessun riepilogo |
| File con id relativo e senza base | 4 (sviluppo) | `codice/_senza-cartella/…`, mai su una board |
| Esecuzione nella sandbox | 1 | progetto «Sandbox degli agenti» |
| Contenitore e sottocompiti di squadra | 0 | id interi e sanitizzati, nessuno uguale all'altro (§1.3); «## Parti» e «Parte di» |
| Esecuzione di Piano | 1 legacy | «File proposti», mai fra gli scrittori del file |
| Stessa esecuzione registrata di nuovo (ripresa) | possibile | stessa nota, riscritta se dell'app |
| Esecuzione potata (oltre 200) | 0 | resta nel vault (D5) |
| Esecuzione che passa la mezzanotte | possibile | tutto nel giorno in cui è partita; il riepilogo di quel giorno cresce quando finisce (D14) |
| Giorno di 25 ore (25/10/2026) | fra 6 giorni | conta da mezzanotte a mezzanotte locale |
| Righe del registro dell'altra istanza | 3 su 15 | ignorate per i conti delle esecuzioni; le risposte in chat sono «su questa macchina» |
| Progetto rinominato o spostato sul disco | — | nuova nota del progetto; la vecchia resta, `esiste: false` finché la memoria la nomina |
| **L'utente rinomina o sposta una nota in Obsidian** | — | la voce la **segue**; i link aggiornati da Obsidian non contano come modifica; alla prossima esportazione tornano col percorso intero e il nome nuovo (§8.3) |
| L'utente cambia una nota | — | sua: non più aggiornata; contata; «Riprendi le note dell'app» |
| L'utente cancella una nota | — | `gone`; «Rimetti le note tolte» |
| L'utente clicca un link a una nota tolta | — | Obsidian crea un file vuoto: alla prossima esportazione, se il piano lo vuole, è adottato |
| L'utente trascina una carta nel kanban | — | sola lettura (D13) |
| L'utente apre una `.base` o una `.canvas` | — | niente: sono già nel formato di Obsidian (D17); se Obsidian le riserializza comunque, `content` non cambia |
| L'utente cambia una vista Bases o sposta carte nella board | — | «viste personalizzate» / «board sistemata»; «Ripristina» |
| Una nota sua con il nome di una nostra | — | non toccata; la nostra non si scrive; contata |
| L'app si chiude a metà esportazione | — | il journal e l'adozione la riprendono (§8.3) |
| Manifest cancellato o rovinato | — | ricostruito per adozione |
| Scansione parziale, disco smontato, cambio di branch | — | nessuna cancellazione di note del codice (§8.4) |
| Testo con `#tag`, `[[x]]`, `==`, `%%`, `<b>`, `<%`, `` `$=` ``, `{{`, `obsidian://`, `$` | possibile | neutralizzato (§4.6) |
| Route Next.js `app/[slug]/page.tsx` | possibile | nome sanitizzato, testo del link con `(slug)` |
| Heredoc con il contenuto di un file | 2 comandi | solo `cat`; opt-in: prima riga ≤ 120 |
| Credenziali in un comando (`DATABASE_URL=…`) | possibile | il programma è `npm`; l'opt-in filtra la riga |
| Cartella dentro un vault Obsidian dell'utente | — | rifiutata (D18) |
| Cartella del vault dietro un link simbolico | — | controllo Flatpak sul path risolto, URI con quello scelto |
| `$HOME` è un repo di dotfile | — | il controllo git si ferma sotto `$HOME` |
| Vault su FAT/exFAT | — | impronte sempre dai byte, mai da `mtime` |
| Disco pieno, permessi | — | errore nel rapporto e nella card; manifest e journal coerenti |
| `flutter run` e app installata insieme | due memorie | §8.6 |
| Android | — | niente vault (D16) |

---

## 14. Fuori scope, di proposito

- **Un vault che l'utente usa già** (la vecchia «modalità prefisso»): in
  una fase sua, con i controlli in sola lettura di
  `.obsidian/community-plugins.json` e `core-plugins.json`: rifiuto con
  `templater-obsidian`, `obsidian-shellcommands`, `obsidian-advanced-uri`
  o Dataview con JavaScript; conferma esplicita con Sync, Publish o un
  plugin di sincronizzazione; chiavi dei tipi con un prefisso.
- **Leggere il vault nell'app** (sincronizzazione a due vie): la memoria
  resta la verità (D1).
- `graphify export obsidian`, note dei **simboli** e delle **community**:
  manuale, in una cartella dell'utente (D2).
- **Obsidian a runtime**: `obsidian-cli` (solo nei test, §17.2), Local
  REST API, server MCP di Obsidian, plugin community, Dataview.
- Le **fonti** dei progetti (`.brainiac/sources.json`) nelle note: schema
  della sessione di ricerca, nato da pochi giorni.
- I **modelli** del giorno nei riepiloghi: la memoria non registra il
  modello di un'esecuzione, e il registro è per macchina.
- Board per esecuzione, note per comando, cronologie delle chat.
- Gli agenti che leggono o scrivono il vault (una F7 bis).
- Le skill `kepano/obsidian-skills` (niente download: il formato è
  scritto dalle specifiche pubbliche e verificato sull'app).
- Scrivere nel registro di Obsidian, `workspace.json`, plugin, temi.
- Una voce nel menu della pagina progetto (§9.4).
- ~~«Togli le note dell'app» (commit 27, facoltativo).~~ Fatto dopo, al
  commit 27 (§19).
- Android e Obsidian mobile. Una nuova dipendenza: nessuna.

---

## 15. Domande per l'utente (nessuna blocca l'inizio)

Ogni domanda ha un default con cui il piano funziona.

1. **Merge di main** (commit 0): mi hai detto che un altro agente sta
   facendo un merge su main. *Default*: il commit 0 fonde origin/main nel
   branch F6 solo dopo che quel merge è pushato e main è fermo; nessun
   push. Fino ad allora il branch non compila per due file di Crafting Apps
   mancanti, ereditati da main (§16, commit 0): nessun codice F6 parte
   prima.
2. **Cartella**: `~/Documents/BrainiacPlus Vault` va bene? *Default*: sì,
   la card la propone e chiede conferma prima di creare.
3. **Opt-in** (testo delle richieste, comandi, testo degli errori, memoria
   dei progetti): *default* tutti spenti.
4. **`~/Downloads` come vault** (§1.7): era voluto? *Default*: lasciato
   com'è; se non serve, si toglie a mano con Obsidian chiuso
   (`~/Downloads/.obsidian/` e la voce `394a044e37f67206` del registro).
5. **Note del codice**: per quali progetti? *Default*: nessuno; il primo
   candidato è rete7 (l'unico con esecuzioni nella memoria installata, 14
   file di codice e test).
6. **Quale memoria** (F8.8 del piano, aperta): *default* quella dell'app
   installata (`~/.brainiac`), che è quella con i verdetti.
7. **Descrizione dei progetti nelle note**: *default* sì, filtrata (è
   scritta o accettata da te, la dashboard la mostra già).
8. **Un vault che usi già** (D18): ne hai uno dove vorresti queste note?
   *Default*: no, vault dedicato; l'altro caso è una fase a parte con i
   controlli dei plugin (§14).
9. **Copiare le skill di kepano** (MIT) come skill di progetto, in una
   fase a parte con il download: *default* no.

---

## 16. Commit, in ordine

Ogni commit è una micro-change: una responsabilità, test **prima**
(rossi), poi il codice. Gate prima di ogni commit: `dart format lib test
tool && flutter analyze && flutter test` (la suite intera in un file sotto
`/tmp/claude-1000/`, codice d'uscita e riassunto controllati, mai in una
pipe). Coverage ≥ 80% sui file nuovi. Messaggio in inglese, cosa e perché,
con `Co-Authored-By`. Stage per path, mai `graphify-out/`. Niente push.
Codice in `lib/features/ai_assistant/vault/` (Dart puro tranne
`vault_sync.dart` e `widgets/`, D20), test in
`test/features/ai_assistant/vault/`. Fixture **inventate** con le forme di
§1.1 (`test/fixtures/vault/memory.json`: verdetti, stop code, basi,
squadre con sottocompiti, Piano, legacy, testi con `#`, `[[`, `|`, `<%`,
`` `$=` ``, `obsidian://`, un'eccezione con un corpo HTTP e una finta
chiave), mai una copia della memoria vera. Golden di Obsidian in
`test/fixtures/vault/golden/`, catturati con la ricetta di §17.2.

**File di altri toccati**, ognuno nel suo commit e dichiarato nel
messaggio: `observability/metrics_providers.dart` (1 riga, commit 18),
`settings/screens/tabs/preferences_tab.dart` (2 righe, 20),
`core/theme/app_icons.dart` (1 riga, 20), `ai_assistant/screens/agent_runs_screen.dart`
(un pulsante nel dettaglio e un'icona nell'intestazione, 22),
`ai_assistant/knowledge/knowledge_graph_screen.dart` (un'azione, 22),
`dashboard/screens/code_graph_screen.dart` (un'azione, 23),
`docs/observability/README.md` e `.claude/CLAUDE.md` (1 riga, 26).
**Non** toccati: `project_detail_screen.dart`, `mcp/`, `craft_apps/`, il
catalogo degli strumenti, Impostazioni → AI, `lib/main.dart`,
`pubspec.yaml`, `android/`, `ios/`.

**Ordine**: prima una **fetta verticale** (le note d'esecuzione su disco,
con manifest, journal, rinomine seguite e un controllo in Obsidian vero),
poi il resto del vault, poi l'app. Dipendenze: 0 prima di tutto; 1 → 2 →
3 → 4; 5 dopo 2; 6 dopo 5; 7 dopo 6; 8 dopo 4, 6, 7; 9 dopo 8. 10, 11, 14
dopo 8; 12, 13 dopo 2; 15 dopo 10; 16 dopo 10–15. 17 e 19 indipendenti; 18
dopo 8 e 17; 20 dopo 17–19; 21 dopo 19 e 20; 22 e 23 dopo 21; 24 e 25 dopo
20; 26 per ultimo.

**Stima.** ~8 giorni-persona: PR 6.1 ~3 · 6.2 ~2,5 · 6.3 ~2,5.

### 0 · `Merge origin/main into the F6 branch` (prima del codice)

- Dopo che il merge in corso su main è pushato e main è fermo (§15, domanda 1).
  Porta `crypto` (D19), wizard e Rust, Crafting Apps. Gate verdi; §1.6
  ricontrollato su quel main (una riga «Stato verificato su …» nel
  documento, nello stesso commit del merge o in quello dopo).
- **Serve anche a far compilare il branch**: a d7b89c59 i gate sono rossi
  per una causa che non è della F6. Il commit 995afe69 («show suite updates
  in Packages and on the app cards», genitore 5fa80645) è arrivato su main,
  e da lì nel nostro merge, senza i commit che creano
  `craft_updates_provider.dart` e `craft_release.dart` (b06a3ee1, 2b4e8756,
  f9da1fc4, 48eb07a5, 3e6918ea). Misurato il 2026-10-19: `dart format` 0
  cambi; `flutter analyze` 64 problemi, gli errori tutti in `craft_apps/` e
  nei loro test; `flutter test` +5264 ~7 −92, e le 92 sono tutte «Failed to
  load» per quei due file. Su origin/main f351cc08 i due file ci sono.

### PR 6.1 — Una nota d'esecuzione su disco, di proprietà sicura

**1 · `feat(vault): readable note names, safe path components and vault links`**
- **File**: nuovo `vault/vault_names.dart` (`vaultSafeComponent`,
  `runNotePath`, `fileNotePath`, `projectNotePath`, `recapNotePath`,
  `canvasPath`, `vaultLink`, `linkText`, `runIdText`, `resolveCollisions`,
  `hex6`); test.
- **Test prima**: ogni carattere vietato, NUL, C0, C1, DEL → `-`; NFC;
  `.env` → `_.env`; `CON.md` → `CON_.md`; 300 byte di emoji → ≤ 120 byte,
  mai a metà di un carattere; vuoto → `senza-nome`; `startedAt` UTC → `2026-10-11
  18.12 rete7.md` in ora locale (fuso del test fissato); due esecuzioni
  nello stesso minuto → ` (2)`, in ordine di (`startedAt`, id); un nome
  già congelato non si sposta; legacy → `senza-data/<progetto> <h6>.md`;
  `bgtask:…/sub-0` → `bgtask-…-sub-0`, diverso dal contenitore;
  `README.md` e `readme.md` → ` (2)`; link `[[….md|testo]]` con
  `app/[slug]/page.tsx` → testo `app/(slug)/page.tsx`, `|` → `/`.
- **Accettazione**: i nomi della memoria vera (script di §1.3 rifatto con
  queste funzioni): 0 collisioni non risolte.

**2 · `feat(vault): frontmatter and Markdown text that Obsidian reads as written and never runs`**
- **File**: nuovo `vault/vault_text.dart` (`yamlValue`, `frontmatter`,
  `mdText`, formattatori italiani: numeri, durate, mesi in lettere);
  nuovo `vault/vault_yaml_reader.dart` (il sottoinsieme di §4.6); test.
- **Test prima**: stringhe nude e fra apici secondo §4.6 (`fallita`,
  `errore di comunicazione`, `lib/main.dart` nudi; `[[…]]`, `- x`, `a: b`,
  `a #b`, `true`, `1e3`, `''` fra apici); `\u007F`, `\u0085`, ` `,
  `﻿` escapati; il lettore rilegge uguale ogni valore, nudo,
  `'…'` o `"…"`, e le liste `[a, b]`; `mdText`: `<%* x %>` → `&lt;%\* x
  %&gt;`, `` `$= x` `` → senza code span, `{{x}}` → `\{\{x\}\}`,
  `obsidian://open` → `obsidian\://open`, `https://x` invariato, NUL
  tolto, a capo → spazio; «88,9»; «18 min 11 s»; «11 ott».
- **Accettazione**: in un'istanza di prova (§17.2) il frontmatter di ogni
  tipo di nota resta byte per byte uguale dopo un
  `app.fileManager.processFrontMatter(file, () => {})` via `obsidian-cli
  eval` (golden); le righe di `Prova escape.md` prodotte da `mdText` si
  leggono letterali; `obsidian\://` non è un link (se lo è, ripiego `꞉`).

**3 · `feat(vault): secrets never reach a note, and commands show only their programs`**
- **File**: nuovo `vault/vault_privacy.dart` (`scrubSecrets`,
  `commandPrograms`, `commandFirstLine`, `errorFirstLine`); test.
- **Test prima**: ogni forma di §11 → «[nascosto: sembra un segreto]»,
  comprese `DATABASE_URL=…` e `postgres://app:pw@host`; 10.000 stringhe
  casuali non lanciano e non crescono oltre il segnaposto; «7.000 token in
  uscita» resta; `cd /p && flutter test` → `flutter`; `sudo env A=1
  /usr/bin/make x` → `make`; `DATABASE_URL=postgres://… npm run m` → `npm`;
  `bash -c "…"` → `bash`; un primo token fuori dalla regex → `altro`;
  `cat > f <<'EOF'\n…` → `cat` e, per la prima riga, ≤ 120 e mai il resto.
- **Accettazione**: 0 corrispondenze sui testi veri (script di §1.1, solo
  conteggi).

**4 · `feat(vault): run notes from the memory — tone, numbers, files, team, plan`**
- **File**: nuovo `vault/vault_run_note.dart` (`renderRunNote(run,
  touches, commands, options, names)`); fixture; test.
- **Test prima**: il frontmatter di §4.1 esatto (le sole 12 chiavi) per
  una fallita esterna con file, una passata, una con riserva, una
  bloccata, una legacy; nessuna chiave è `file`, `note`, `formula`,
  `this`; nessun `# ` nel corpo; prima riga con parola, motivo, giorno con
  il mese in lettere e progetto; Piano → «File proposti»; contenitore →
  «Parti», niente energia; figlio → «Parte di» e agente; id intero nel
  corpo; riassunto solo per `passed`/`passedWithConditions` e ≤ 600;
  `rationale` ≤ 300; fallita: nessun testo d'errore senza l'opt-in, con
  l'opt-in solo la prima riga ≤ 200 nel blocco `brainiac:errore`, filtrata
  (l'eccezione della fixture con corpo HTTP e chiave finta non passa);
  blocchi `richiesta` e `comandi` solo con i loro opt-in.
- **Accettazione**: la nota della fixture «18.12 rete7» uguale a quella
  del vault di prova `arch/`, salvo i dati.

**5 · `feat(vault): ownership manifest — raw, content and ownership fingerprints, and a journal`**
- **File**: nuovo `vault/vault_manifest.dart` (modello, JSON, salvataggio
  atomico con `flush`, journal), nuovo `vault/vault_fingerprint.dart`
  (`raw`, `content`, `own` per `.md`, `.base`, `.canvas`, SHA-256 da
  `crypto`); test.
- **Test prima**: round-trip; schema sconosciuto → «illeggibile», mai
  un'eccezione; SHA-256 sui vettori noti (`""` →
  `e3b0c442…b855`); `esito: "fallita"` e `esito: fallita` → stesso
  `content`; `[[progetti/rete7.md|rete7]]` e `[[Water Seven|Water
  Seven]]` → stessa `own`, `content` diverso; un `.canvas` con tab e uno
  con un indent di 1 → stesso `content`; una `.base` con espressioni fra
  apici e una senza → stesso `content`; un file illeggibile → `content =
  own = raw`; salvataggio interrotto → il manifest vecchio resta intero;
  journal: righe aggiunte con `flush`, rilette, svuotate.

**6 · `feat(vault): apply a plan without touching what the app did not write — adoption, renames followed, crash-safe`**
- **File**: nuovo `vault/vault_writer.dart` (`applyVaultPlan` →
  `VaultReport`); test su cartelle temporanee.
- **Test prima**: ogni riga di §8.3; un file rinominato con gli stessi
  byte → la voce lo segue; due candidati → `gone`; la riscrittura di
  Obsidian dopo una rinomina (le diff vere di §1.4: link corti, testo
  cambiato, frontmatter senza apici) → ancora dell'app, e la nota torna
  con i link col percorso intero; un valore del frontmatter cambiato →
  dell'utente; un lancio di eccezione dopo N `rename` → l'esportazione
  dopo adotta i file dal journal, anche se il piano nel frattempo è
  cambiato; manifest cancellato → ricostruito per adozione; manifest
  rovinato → idem, con il rapporto che lo dice; un file vuoto in un path
  del piano → adottato; `tmp/` con avanzi → svuotata; cartelle in `dirs`
  vuote → tolte, le altre no; disco in sola lettura → errore nel
  rapporto, manifest e journal coerenti; il ricontrollo prima del
  `rename` (un salvataggio simulato prima vince).
- **Accettazione**: due applicazioni di fila dello stesso piano → la
  seconda 0 scritture.

**7 · `feat(vault): one memory per vault, one writer at a time`**
- **File**: `vault_writer.dart` (lock, guardia sulla memoria); nuovo
  `vault/vault_lock.dart`; test.
- **Test prima**: manifest con un'altra memoria → nessuna scrittura,
  rapporto «altra memoria»; stessa memoria via link simbolico → vale;
  lock creato in esclusiva (due creazioni insieme: una sola vince); lock
  con pid vivo e stessa ora d'avvio → attesa e rinuncia; pid riusato (ora
  d'avvio diversa) o morto → ripreso; il lock sparisce anche dopo un
  errore; «collega a questa memoria» riscrive solo `memory`.

**8 · `feat(vault): export runs and the index in an isolate, into a dedicated vault`**
- **File**: nuovo `vault/vault_plan.dart` (`VaultInput`, `VaultPlan`,
  `planVault` per esecuzioni e indice), nuovo `vault/vault_exporter.dart`
  (`exportVault(VaultRequest)` con `Isolate.run`, `checkVaultRoot`); nuovo
  test `vault_pure_imports_test.dart`; test con cartelle temporanee.
- **Test prima**: ogni controllo di §3.1 con la sua frase (un antenato con
  `.obsidian/` → rifiutata; `.git` in `$HOME` non blocca; uno sotto `$HOME`
  sì; il path risolto di un link simbolico per il Flatpak); due volte lo
  stesso ingresso → stesso piano; un nome già nel manifest vince anche
  cambiando il fuso; nessun link del piano punta a un file che non c'è;
  il rapporto conta scritte, uguali, cambiate, non nostre, tolte, seguite,
  adottate, errori, ms; **la guardia**: nessun file di `vault/` (fuori da
  `vault_sync.dart` e `widgets/`) importa, nemmeno di transito, `package:flutter*`,
  `flutter_riverpod`, `url_launcher`, `path_provider`, `shared_preferences`.

**9 · `feat(tool): vault_preview writes the runs of a copy of the memory, and checks them in a scratch Obsidian`**
- **File**: nuovo `tool/vault_preview.dart` (`dart run`, argomenti
  `--memory`, `--ledger`, `--out`, `--code <progetto>`, `--grafana`; una
  riga JSON con conteggi e tempi).
- **Accettazione**: su una copia di `~/.brainiac/knowledge_graph.json` in
  `/tmp/claude-1000/f6/` → `/tmp/claude-1000/f6-preview/`: 15 note
  d'esecuzione e l'indice; un secondo giro con 0 scritture. Nell'istanza
  di prova (§17.2): aprire ogni nota e tornare indietro → sha256 e mtime
  uguali; `obsidian-cli rename` e `move` di una nota d'esecuzione (con
  `alwaysUpdateLinks: true` solo nella configurazione di prova) → il giro
  dopo segue le note, non conta niente come cambiato e rimette i link col
  percorso intero; un valore cambiato con `processFrontMatter` → contato
  come cambiato.

### PR 6.2 — Tutto il vault

**10 · `feat(vault): file, project and sandbox notes, with imports, dependents and the description`**
- **File**: nuovo `vault/vault_code_notes.dart` (`renderFileNote`,
  `renderProjectNote`), usa `SourceGraph`, `BlastIndex`, `RunTouches`,
  `ProjectDescriptionService`, `ProjectMemoryService`; test con un
  `SourceGraph.build` da file finti e cartelle temporanee.
- **Test prima**: frontmatter di §4.2 e §4.3 esatti (niente liste di
  link); un file toccato e importato → `esecuzioni`, `ultimo_esito`
  dell'ultima **finita**, `dipendenti` come `BlastIndex`; un file solo del
  livello codice → `esecuzioni: 0`; 60 import → 50 link e «e altri 10»; un
  file non scansionato → `genere: altro`; descrizione: prima riga in testa,
  tutta sotto «## Descrizione», una descrizione da template → «Nessuna
  descrizione», una finta chiave → nascosta; `memory.md` → un link
  `file://` senza opt-in, righe filtrate ≤ 4.000 con; `rules.md` → solo il
  link; skill → solo i nomi; sandbox con la memoria globale.
- **Accettazione**: mai un byte del contenuto di un file sorgente nelle
  note (un sorgente con una stringa sentinella).

**11 · `feat(vault): a recap per local day from the memory, chat answers from the ledger, with the Grafana link`**
- **File**: nuovo `vault/vault_recap.dart` (`daysOf`, `renderRecapNote`,
  `grafanaDayLink`), nuovo `vault/vault_ledger.dart` (lettore puro delle
  righe del registro); test, più un test Flutter che confronta il lettore
  con `UsageRecord.toJson`.
- **Test prima**: 5 giorni dalle date di §1.1; il 25 ottobre 2026 (fuso
  `Europe/Rome` fissato) conta 25 ore e un'esecuzione delle 00:30 è sua, il
  giorno di fine marzo 23; un'esecuzione partita alle 23:50 e finita alle
  00:20, con un'esportazione alle 00:05 e una dopo la fine → entra nel
  riepilogo del giorno in cui è partita, con token ed energia; righe `inline` del registro che non sono esecuzioni di questa
  memoria → ignorate; righe `chat` → `risposte_chat`; la memoria potata →
  il riepilogo non si riscrive; `from`/`to` = le due mezzanotti in ms;
  «Prometheus tiene 15 giorni: dal …».
- **Accettazione**: i conti dei 5 giorni veri uguali a quelli della
  memoria per `startedAt` (script di §1.1).

**12 · `feat(vault): Bases views in Obsidian's own serialisation`**
- **File**: nuovo `vault/vault_bases.dart` (i tre file, la tabella
  `RunTone` → colonna); golden; test.
- **Test prima**: i tre file uguali byte per byte ai golden; ogni
  `RunTone` ha una colonna in `groupOrder` e nella formula; ogni colonna
  di ogni vista ha un `displayName`; nessuna chiave fuori da quelle di
  §1.4; le viste incorporate hanno ≤ 4 colonne.
- **Accettazione**: nell'istanza di prova, ogni vista aperta (anche via
  `#<vista>`) e chiusa → sha256 e mtime uguali; «Da guardare» con la terza
  riga (`&&`) dà le esecuzioni attese (se no, ripiego di §5); somme in
  fondo; «Fermate da fuori» per giorno.

**13 · `feat(vault): one JSON Canvas 1.0 board per project, in Obsidian's format`**
- **File**: nuovo `vault/vault_canvas.dart` (`renderProjectCanvas`,
  `validateJsonCanvas`); golden; test.
- **Test prima**: il validatore rifiuta id doppi, coordinate non intere,
  archi verso nodi assenti, colori fuori da `"1"`–`"6"` e `#RRGGBB`; la
  board di rete7 della fixture uguale al golden; solo le esecuzioni con
  file; 45 → 30 e «e altre 15»; più di 3 file di una cartella → un arco
  verso il gruppo; il gruppo della radice si chiama «(radice del
  progetto)»; niente etichette sugli archi; id stabili fra due chiamate;
  nessun a capo finale; `·` non escapato.
- **Accettazione**: aperta e chiusa in Obsidian → sha256 e mtime uguali;
  nessuna sovrapposizione (cattura).

**14 · `feat(vault): first-run .obsidian preseed — opens on the index, in reading mode, graph colours by tone`**
- **File**: `vault_plan.dart`, `vault_writer.dart`; test.
- **Test prima**: cartella nuova → `app.json`, `graph.json`, `types.json`
  di §7, `preseeded: true`; `.obsidian/` già presente → niente; seconda
  esportazione → niente, anche se l'utente li ha cancellati; un test
  Flutter: gli `rgb` uguali a `RunToneStyle` e `HudTheme`.
- **Accettazione**: nell'istanza di prova il vault si apre sull'indice in
  lettura; il grafo senza la board, con i colori del tono.

**15 · `feat(vault): the code layer per project, with a deletion guard`**
- **File**: `vault_plan.dart`, `vault_writer.dart` (note `code`, `scans`);
  test.
- **Test prima**: accendere il codice di un progetto → una nota per ogni
  file di codice e test; spegnerlo → le `code` intatte cancellate, le
  `file` toccate restano, le cambiate restano e lasciano il manifest;
  scansione fallita, `truncated`, o con meno della metà dei file → nessuna
  cancellazione e il rapporto lo dice; un progetto oltre 2.000 → rifiutato.

**16 · `feat(tool): vault_preview covers files, projects, recaps, bases, board and code`**
- **File**: `tool/vault_preview.dart`.
- **Accettazione**: sui dati veri (copie) i 57 file di §1.1 più
  pre-semina e manifest, i budget di §8.7, un secondo giro con 0
  scritture; con `--code ~/sviluppo/verdeurbano` le 727 note in
  ≤ 1,5 s; nell'istanza di prova: indice, kanban, una nota, la board, il
  grafo in PNG; ogni `.base` e `.canvas` aperta e chiusa → sha256 e mtime
  uguali; il tempo d'indicizzazione di Obsidian con il livello codice di
  verdeurbano annotato (§12).

### PR 6.3 — Nell'app

**17 · `feat(vault): settings on their own key, off by default`**
- **File**: nuovo `vault/vault_settings.dart` (`obsidian_vault_v1`:
  `enabled`, `root`, `requests`, `commands`, `errors`, `projectMemory`,
  `codeProjects`; stesso schema di `MetricsProjectLabelsController`); test.
- **Test prima**: default spento; una scelta fatta prima che il valore
  salvato arrivi non viene annullata; illeggibile → default; su Android il
  provider dice sempre spento.

**18 · `feat(vault): sync after every run, debounced and serial, and once at startup`**
- **File**: nuovo `vault/vault_sync.dart` (`VaultSyncController`:
  `schedule`, `flush`, `regenerate`, ultimo rapporto; legge il grafo
  all'esportazione); `observability/metrics_providers.dart` (**una riga**
  in `observeRun`, protetta come le altre: file della F4, dichiarato);
  test con orologio ed esportatore finti.
- **Test prima**: tre esecuzioni in 2 s → un'esportazione 5 s dopo
  l'ultima; un'esecuzione durante un'esportazione → una sola dopo; il
  progetto è `meta.root ?? meta.project`; ~20 s dopo l'avvio una completa;
  vault spento → nessuna; un esportatore che lancia non rompe `observeRun`
  né la registrazione; `flush` esporta subito e attende; il controller non
  si ricrea a ogni registrazione.
- **Accettazione**: i test di `observeRun` esistenti verdi senza cambiare
  le attese.

**19 · `feat(vault): find Obsidian, and whether it knows the vault`**
- **File**: nuovo `vault/obsidian_app.dart` (`obsidianInstalledProvider`,
  `isFlatpakObsidian`, `obsidianKnowsVault`, `obsidianOpenUri`,
  `obsidianLauncherProvider`, `openFolder` con `Process.start` e
  argomenti); test con cartelle e launcher finti.
- **Test prima**: il registro Flatpak con il vault, con un antenato, senza;
  registro corrotto → «non lo so»; `/a/b` non vale per `/a/bc`; l'URI di
  `~/Documents/BrainiacPlus Vault/x y.md` ha `%20` e nessun `+`; una vista
  → `%23Da%20guardare`; `choose-vault`; un launcher che lancia → logga, non
  propaga.

**20 · `feat(settings): the «Vault Obsidian» card under Generali`**
- **File**: nuovo `vault/widgets/vault_settings_card.dart`;
  `settings/screens/tabs/preferences_tab.dart` (**due righe**: etichetta e
  card); `core/theme/app_icons.dart` (**una riga**, `vault`); test di
  widget a 800×600 e 1366×768.
- **Test prima**: spento → solo interruttore; acceso senza manifest →
  cartella di default e «Crea il vault»; ogni controllo di §3.1 → la sua
  frase, «Crea» disabilitato; stato e problemi dal rapporto finto, con i
  nomi di §10; «Rigenera» con il suo sottotitolo; il rimando
  all'Osservabilità; senza Obsidian «Apri in Obsidian» disabilitato con il
  motivo; Android → la sezione non c'è; `text_contrast_guard_test.dart` e
  `settings_icon_family_test.dart` verdi.
- **Accettazione**: PNG della card con i font veri nei tre stati: spenta,
  appena creata, con problemi.

**21 · `feat(vault): first open — Obsidian learns the folder once`**
- **File**: nuovo `vault/widgets/obsidian_first_open_sheet.dart`; il
  percorso unico `openInObsidian(context, ref, notePath, {view})`; test.
- **Test prima**: vault non registrato → il foglio; «Copia il percorso»
  copia il path; «Apri Obsidian» lancia `choose-vault`; «Riprova» con il
  registro aggiornato → lancia la nota; registro illeggibile → «Prova
  comunque»; nota non ancora scritta → `flush` poi lancio.

**22 · `feat(ai): «Obsidian» on the run detail, the runs header and the memory graph`**
- **File**: `ai_assistant/screens/agent_runs_screen.dart` (un pulsante
  accanto a «Vicinato» e un'icona accanto a Grafana),
  `ai_assistant/knowledge/knowledge_graph_screen.dart` (una
  `GraphNodeAction`); test di widget.
- **Test prima**: vault spento o nota assente → nessun pulsante; l'icona
  dell'intestazione con il vault spento porta a Impostazioni → Generali;
  acceso → il launcher finto riceve l'URI giusto (esecuzione, file,
  progetto, `Esecuzioni.base`); i test esistenti dei due schermi verdi
  senza cambiare le attese.

**23 · `feat(dashboard): «Obsidian» on code graph files`**
- **File**: `dashboard/screens/code_graph_screen.dart` (una
  `GraphNodeAction` sui file); test.
- **Test prima**: l'azione c'è solo dove la nota del file c'è; i test
  esistenti verdi.

**24 · `feat(vault): the opt-ins — request text, command lines, error text, project memory, code per project`**
- **File**: `vault_settings_card.dart` (le righe di privacy e la sezione
  codice), `vault_sync.dart` (un cambio di opt-in = ambito completo); test.
- **Test prima**: accendere ogni opt-in → il suo blocco nelle note in
  memoria; spegnerlo → sparisce da tutte le note dell'app, archivio
  compreso, e la card conta le cambiate; un progetto oltre 2.000 file →
  interruttore disabilitato con il numero; spegnere il codice di un
  progetto → come al commit 15.

**25 · `feat(vault): put back removed notes and take back changed ones, with a backup`**
- **File**: `vault_writer.dart` («Rimetti le note tolte», «Riprendi le note
  dell'app», «Ripristina le viste», «Ripristina» board),
  `vault_settings_card.dart`; test.
- **Test prima**: «Rimetti» riscrive solo le `gone` e le toglie da `gone`;
  «Riprendi» copia ogni nota cambiata in `.brainiac-vault/backup/<data>/`
  con il suo path e poi la riscrive; la conferma elenca i path; i file
  «non nostri» non si toccano mai.

**26 · `docs: the F6 vault in the observability README, the map line and the spec outcome`**
- **File**: `docs/observability/README.md` (sezione «Vault Obsidian»: cosa
  scrive, dove, come aprirlo la prima volta, cosa succede se rinomini o
  cambi una nota, come si toglie); `.claude/CLAUDE.md` (**una riga** nella
  Mappa, alla voce AI assistant: «vault Obsidian (`vault/`, proiezione
  della memoria, manifest con impronte e journal)»; dopo il push delle
  sessioni parallele); questo documento, «Esito».

**27 (facoltativo) · `feat(vault): «Togli le note dell'app» removes only what the app wrote and nobody changed`**
- Cancella i file del manifest ancora dell'app e le cartelle vuote di
  `dirs`, con conferma; lascia le cambiate, le non nostre e `.obsidian/`;
  dice cosa è rimasto.

---

## 17. Verifica di fine fase (in un passaggio)

### 17.1 Sui dati veri

1. Tre gate verdi.
2. `tool/vault_preview.dart` su una **copia** della memoria e del
   registro: i 57 file, i budget di §8.7, un secondo giro con 0 scritture.
3. Nell'app (`flutter run -d linux` accanto all'app installata, con
   `DBUS_SESSION_BUS_ADDRESS=unix:path=/tmp/claude-1000/no-session-bus
   GDK_BACKEND=x11`, la ricetta della F4): Generali → Vault Obsidian →
   «Crea il vault» in una cartella di prova sotto `$HOME` scelta
   dall'utente; «Apri in Obsidian» → il foglio di §9.2.
4. **Con l'utente**: apre la cartella come vault una volta; «Riprova» → la
   nota si apre. È qui che si verifica il lancio di `obsidian://` dall'app
   di sviluppo con quella ricetta: lanciarlo da soli avvierebbe l'Obsidian
   vero dell'utente.
5. Un'esecuzione in Agent mode su rete7 → entro ~5 s la sua nota, il
   file, il progetto, il giorno e la board aggiornati; «Obsidian» nel
   dettaglio apre la nota; l'icona nell'intestazione apre le esecuzioni.
6. In Obsidian: cambiare un valore in una nota → l'esecuzione dopo non la
   tocca e la card la conta; rinominare un'altra nota accettando
   l'aggiornamento dei link → nessuna nota contata come cambiata.

### 17.2 Ricetta per guardare Obsidian senza toccare quello dell'utente

Verificata il 2026-10-19 (`/tmp/claude-1000/f6-arch/`). **`--user-data-dir`
sempre**: un lancio senza apre la configurazione vera.

```bash
V=/tmp/claude-1000/f6-vault/arch            # il vault di prova
C=/tmp/claude-1000/f6-arch-xdg/obsidian     # configurazione a parte
mkdir -p "$C" && printf '{"vaults":{"f6arch0000000001":{"path":"%s","ts":1,"open":true}},"cli":true}' "$V" > "$C/obsidian.json"
nohup flatpak run --nosocket=wayland --filesystem=/tmp/claude-1000 \
  md.obsidian.Obsidian --user-data-dir="$C" >/tmp/claude-1000/f6-arch/run.log 2>&1 &
# il pid da chiudere, e solo quello:
ps -eo pid,args | awk '$2=="/app/obsidian" && $0 ~ /f6-arch-xdg/ && $0 !~ /type=/ {print $1}'
# aprire una nota o una vista (passa dal socket all'istanza aperta):
flatpak run --nosocket=wayland --filesystem=/tmp/claude-1000 md.obsidian.Obsidian \
  --user-data-dir="$C" "obsidian://open?path=$(python3 -I -c 'import urllib.parse,sys;print(urllib.parse.quote(sys.argv[1],safe=""))' "$V/Esecuzioni.base#Da guardare")"
# comandi e prove (solo con la propria istanza aperta: il socket è uno per utente):
flatpak run --nosocket=wayland --filesystem=/tmp/claude-1000 --command=/app/obsidian-cli \
  md.obsidian.Obsidian eval code='app.workspace.getActiveFile()?.path'
# cattura senza portare la finestra davanti (xwd dà immagini vecchie se è coperta):
…/obsidian-cli eval code="(async()=>{const w=require('electron').remote.getCurrentWindow();const i=await w.webContents.capturePage();require('fs').writeFileSync('/tmp/claude-1000/f6-arch/x.png',i.toPNG());return 1})()"
# chiudere: kill -TERM <pid>
```

- `"cli": true` solo nella configurazione di prova; `cli.sh` rifiuta se
  gira un'altra istanza di Obsidian (il socket CLI è uno per utente).
- `alwaysUpdateLinks: true` nell'`app.json` **del vault di prova** serve a
  `obsidian-cli rename` (senza, Obsidian aspetta una risposta nel
  dialogo); mai nella pre-semina del vault vero.
- Per scegliere cosa mostrare all'avvio si scrive `.obsidian/workspace.json`
  del vault di prova con Obsidian chiuso.
- `snap.sh` stampa sha256 e mtime di ogni file del vault: la prova «aperto
  e chiuso senza riscritture».
- **Mai `pgrep -f`/`pkill -f`**; mai `xdotool` per mandare tasti (andrebbero
  alla finestra dell'utente).
- Il primo avvio con la configurazione vera mostra la finestra dei vault
  sul desktop dell'utente, che può cliccarla (§1.7): non farlo.

### 17.3 Ancora da verificare, e dove

| Cosa | Commit | Come | Ripiego |
|---|---|---|---|
| Frontmatter di ogni tipo uguale dopo `processFrontMatter` | 2 | `obsidian-cli eval` | **verificato** (2026-10-19, §4.6) |
| `obsidian\://` non diventa un link; `&lt;%` si legge `<%` | 2 | cattura | **verificato**, ripiego non servito |
| `&&` in un filtro di «Da guardare» | 12 | cattura e `base:query` | **verificato** (2026-10-19), ripiego non servito |
| Golden `.base` e `.canvas` stabili all'apertura | 12, 13, 16 | `snap.sh` | `.base` **verificato** al 12, `.canvas` al 13; al 16 sui dati veri le 10 viste delle tre `.base` (aperte per nome) e la board aperte e chiuse: sha256 e mtime uguali per tutti i 55 file, e l'esportazione dopo 0 scritture |
| Rinomina e spostamento seguiti | 9 | `obsidian-cli rename`/`move` | **verificato** al 26 (2026-10-19) su una copia della memoria vera (`/tmp/claude-1000/f6-vault/c24`, `alwaysUpdateLinks: true` solo nella configurazione di prova): una nota d'esecuzione rinominata e la nota del progetto rinominata e spostata alla radice con `app.fileManager.renameFile`; l'esportazione dopo: 2 seguite, 0 cambiate, 33 riscritte (i link tornano col percorso intero), poi 0. Le note d'archivio tengono i link corti di Obsidian: non si riscrivono (D5), e si risolvono |
| Lancio di `obsidian://` dall'app di sviluppo | §17.1 punto 4 | con l'utente | «Prova comunque» |
| Obsidian con 1.400 note | 16 | tempo d'indicizzazione | **misurato** al 16 con il livello codice di verdeurbano (782 file, 778 `.md`): metadati di tutte le note ~1,8 s dopo l'avvio della finestra, a freddo; il grafo ne disegna 781. Il tetto resta 2.000 per progetto e 10.000 in tutto |

---

## 18. Revisione (2026-10-18)

Trenta obiezioni (12 UX, 18 di architettura) sulla prima stesura. Ognuna
verificata sul codice, sul bundle di Obsidian, sui file e sulle catture del
revisore, e per le più pesanti con un'istanza di prova mia
(`/tmp/claude-1000/f6-vault/arch/`, 2026-10-19 00:51–00:55, chiusa per pid).
**Accettate 24, accettate in parte 6, respinte 0.**

| ID | Esito | Verifica | Cosa cambia |
|---|---|---|---|
| UX-1 (blocker) | **Accettata** | Rifatta da me: `Esecuzioni.base` con espressioni fra apici riscritta alle 00:52:17 chiudendo la vista (stessa diff del revisore); `rete7.canvas` alle 00:53:01, JSON uguale; al secondo giro sha256 e mtime fermi. Nel bundle il serializzatore è `yaml.stringify` con `lineWidth: 0`. In più: aggiornando un link nel frontmatter Obsidian **riserializza tutto il frontmatter** | D17; tre impronte invece di una (§8.2); frontmatter nudo dove la libreria lo lascerebbe nudo (§4.6); golden; prove «aperto e chiuso» ai commit 9, 12, 13, 16; «viste personalizzate» e «Ripristina le viste» |
| UX-2 | **Accettata** | `getAllGroups` (`groups`/`unlisted`), cattura s08 del revisore; la formula annidata regge (mia cattura del kanban) | D13: `stato` su 5 colonne fisse, un test per ogni `RunTone`. La colonna si chiama «fermata da fuori», non «dal motore AI»: `RunTone.external` vale anche per `interrupted` (`run_tone.dart`) |
| UX-3 | **Accettata** | Catture s03, s04, s12; titolo in linea acceso di default (bundle) | Frontmatter ridotto (12 chiavi per un'esecuzione); niente liste di link; nomi leggibili senza hash; niente `#` nel corpo. `stato` resta una formula e non una proprietà, così il kanban resta di sola lettura; `durata_s` resta perché la usa `minuti` |
| UX-4 | **Accettata** | Default del bundle; mia cattura: si apre su `BrainiacPlus` in lettura | `app.json` nella pre-semina (D9, §7); l'indice lo dice |
| UX-5 | **Accettata in parte** | 13 su 15 con `tono != "passata"`, 9 esterne | «Da guardare» = fallite + da guardare + **fermate da fuori che hanno scritto file** (8 su 15 oggi): le 4 esterne con file sono il caso «il file può essere a metà», l'unico che l'utente deve guardare; le altre 5 solo in «Fermate da fuori», per giorno (verificato). Viste incorporate ≤ 4 colonne |
| UX-6 | **Accettata** | `v$` nel bundle | Nessuna proprietà `file` (le liste sono sparite con UX-3); test sulle chiavi riservate |
| UX-7 | **Accettata** | `run_tone_style.dart`: esterno e senza verdetto → `GraphNodeStyle.neutral`; mia cattura del grafo: gruppi per tag del tono e `-path:canvas` funzionano | Un gruppo per tono e per tipo, per tag; la board fuori dal grafo; legenda nell'indice |
| UX-8 | **Accettata** | Catture s03, s05 | Mesi in lettere in ogni testo dell'app; l'indice dice come avere le date in italiano |
| UX-9 | **Accettata** | `getDisplayName`; mia cattura: «Esecuzione» al posto di «file name» | `displayName` per ogni colonna; «Ultimi 7 giorni» ordinata. Il rischio dei tipi in un vault esistente sparisce con D18 |
| UX-10 | **Accettata** | Mia cattura: un arco verso un gruppo si disegna; rete7 ha 6 esecuzioni con file su 14 | Archi per cartella oltre 3 file; «(radice del progetto)»; solo esecuzioni con file e il resto contato in testa |
| UX-11 | **Accettata in parte** | `agent_runs_screen.dart` 174–182; `SettingsTab.general` e `AppRoutes.settings` esistono | Icona accanto a Grafana; nomi «Rimetti le note tolte», «Ricrea la cartella»; sottotitolo di «Rigenera». La card **resta in Generali**: Impostazioni → AI è della sessione delle impostazioni AI (vincolo del compito); un rimando testuale all'Osservabilità |
| UX-12 | **Accettata in parte** | `git diff 092b5e8e..d7b89c59`: descrizione nello scanner, menu del progetto cambiato tre volte | La descrizione entra nella nota del progetto (filtrata). Le **fonti no** (§14): schema nuovo della sessione di ricerca. `project_detail_screen.dart` non si tocca più (O7); §1.6 e §16 rifatti su d7b89c59 e origin/main |
| O1 | **Accettata** | Il manifest si salvava solo alla fine; `knowledge_graph_controller.dart` documenta lo stesso rischio | Journal con `flush` prima di ogni `rename`, adozione, `tmp/` svuotata, manifest ogni 100 scritture; la frase sul ricontrollo riscritta (finestra piccola, non garanzia) |
| O2 | **Accettata**, e il punto (4) verificato | Mia rinomina con `obsidian-cli`: link corti, **testo** del link cambiato quando era il vecchio nome, frontmatter riserializzato; rinomina con gli stessi byte | Le rinomine si seguono; l'impronta `own` toglie destinazione **e** testo dei link e gli apici; «Riprendi le note dell'app» con un backup |
| O3 | **Accettata** | `graph_recorder.dart:40`, `ai_chat_controller.dart:2305`, `background_agents_provider.dart:336`, `team_orchestrator.dart:494`, `run_verdict.dart:237`. Sui dati veri i 4 riassunti sono tutti di esecuzioni riuscite: non si perde niente | D7: riassunto solo per passate e con riserva; per le altre motivo e suggerimento; opt-in «Testo degli errori» (≤ 200); `rationale` ≤ 300; §11 riscritto; fixture con un'eccezione HTTP e una finta chiave |
| O4 | **Accettata** (la via semplice) | D8 controllava solo `.git`; `\<%` lascia `<%` | D18: solo vault dedicato, il resto in una fase sua (§14). Neutralizzazione in ogni caso: `&lt;`, niente code span, `\{`, schemi non http(s) |
| O5 | **Accettata in parte** | `day_recap.dart` 69–80, `usage_ledger.dart:68`; misurato: 12 su 15 righe `inline` sono di questa memoria, il 9 e 10 ottobre sono dell'altra istanza | (a) mezzanotti locali; (b) token ed energia dai props; (c) dal registro solo le righe `chat`; (d) «solo cresce» per insieme di esecuzioni invece della regola delle 2 ore, che non sa delle esecuzioni ancora in corso (la memoria registra solo quelle finite). Il modello per esecuzione non c'è nella memoria: tolti i «modelli» |
| O6 | **Accettata** | Sonde del revisore (dill solo per i moduli puri) e righe d'import (`day_recap.dart:1`, `grafana_links.dart:3-4`, `usage_ledger.dart:4`) | D20; giorno e lettore del registro dentro `vault/`; base di Grafana nell'ingresso; test di guardia sugli import |
| O7 | **Accettata** | `git log` su `project_detail_screen.dart`; spec di `feat/project-kit` | Nessuna voce nel menu del progetto |
| O8 | **Accettata** | `graph_recorder.dart` 220–229; 2 primi token su 17 sono path nella memoria di sviluppo | `commandPrograms` salta assegnazioni e involucri, nome base, regex; credenziali negli URL e `NOME=valore` nel filtro |
| O9 | **Accettata in parte** | `git rev-parse origin/main` = f351cc08, 26 commit, `crypto` in `pubspec.yaml`. **Ma** nessun cambio a `.claude/CLAUDE.md` (`git diff --name-only HEAD...origin/main`) | Commit 0 (merge, dopo quello in corso); §1.6 rifatto; SHA-256 (D19); «decisioni» = verdetto, stop code, motivo (`decision_service.dart` non salva niente). `proposti:` sparisce con UX-3; nel corpo «File proposti (modalità Piano)» |
| O10 | **Accettata** | `brainiac_mcp_server.dart` 668–779 | Di default un link a `memory.md`; il testo con l'opt-in «Memoria dei progetti» |
| O11 | **Accettata** | `knowledge_graph_controller.dart:260`; `File.create(exclusive:)` c'è nell'SDK | Lock esclusivo con ora d'avvio, path risolti, «Collega questo vault a questa memoria», una coda per «Rigenera» |
| O12 | **Accettata in parte** | — | Invece di riconoscere i filesystem non POSIX, **si legge sempre tutto** (niente `size`+`mtime`: pochi ms). Link simbolici, controllo git fermo sotto `$HOME`, cartelle create nel manifest: sì |
| O13 | **Accettata** | — | Guardia delle cancellazioni (`scans`); in più, generalizzata: un file vuoto in un path del piano si adotta sempre |
| O14 | **Accettata** | `team_orchestrator.dart:501`, `background_agent_queue.dart:196`. La ricetta Next.js (`catalogue.dart` 79–100, `create-next-app --app --src-dir`) non genera `[slug]`; le route dinamiche sì | Testo dei link sanitizzato; id intero e sanitizzato; escape YAML di DEL, C1, U+2028/9, U+FEFF; NUL e C0 tolti dal Markdown |
| O15 | **Accettata** | `knowledge_graph_controller.dart:132` (solo con `meta`), `metrics_providers.dart:185`, `project_detail_screen.dart:1424` | Grafo letto all'esportazione; `meta.root ?? meta.project`; esportazione all'avvio; `Process.start('xdg-open', [path])` |
| O16 | **Accettata** | — | `tmp/` svuotata a ogni esportazione; il testo della card dice delle copie che restano |
| O17 | **Accettata** | `knowledge_graph_controller.dart:260`; spec del Kit, riga 29 | `.brainiac-vault/` |
| O18 | **Accettata** | Le tre cose aperte: l'URI su un file appena scritto apre (visto) e su uno non indicizzato dà un avviso senza creare niente (letto); `summaries` e `.round(1)` visti (s05 del revisore); il lancio di `obsidian://` dall'app di sviluppo resta da fare **con l'utente**, perché da solo avvierebbe la sua configurazione | Fetta verticale (commit 1–9) prima del resto; una PR per gruppo, commit micro; `--user-data-dir` obbligatorio e la CLI per le prove (§17.2); tabella di §17.3 |

---

## 19. Esito (2026-10-19)

La F6 è fatta: i 26 commit di §16 e poi il 27, facoltativo, su
`claude/development-status-99cbce`, **non pushati**. Tre gate verdi a ogni
commit; al 25, 7.150 test (29 saltati: i gruppi dei PNG, che girano su
richiesta). Nessuna dipendenza nuova (`crypto` è arrivata da main al
commit 0), nessun file locked toccato. Fuori da `vault/` solo i file
dichiarati in §16 e nei messaggi dei commit.

| # | Commit | # | Commit | # | Commit | # | Commit |
|---|---|---|---|---|---|---|---|
| 0 | `d1f852b5` | 7 | `f901a65c` | 14 | `587ab3c1` | 21 | `aadb69e0` |
| 1 | `be0c6c43` | 8 | `71903a12` | 15 | `9dcdd2d4` | 22 | `8bd1a113` |
| 2 | `338ebb8a` | 9 | `22c81c43` | 16 | `0c49a037` | 23 | `48becf99` |
| 3 | `71c6e4ac` | 10 | `0d6e9e87` | 17 | `c5b0cc92` | 24 | `31cd2b2b` |
| 4 | `ca422548` | 11 | `1aeebf6c` | 18 | `20ec829a` | 25 | `d46d9bbc` |
| 5 | `cf971194` | 12 | `b2800bb0` | 19 | `0cdc72cd` | 26 | questo documento |
| 6 | `89dd796f` | 13 | `a5dd74a0` | 20 | `ad46cd52` | | |

Ogni commit dice nel suo messaggio cosa ha misurato e cosa ha cambiato
rispetto a questo documento.

### 19.1 Misure sui dati veri (copie)

- **Commit 16** (§8.7): 55 note (non 57: `WorkspaceScanner` vede 8
  progetti della plancia, quindi 9 note di progetto con la sandbox), 3 di
  pre-semina e il manifest. AOT: piano 3 ms, prima scrittura 11 ms, di
  nuovo 13 ms e 0 scritture; livello codice di verdeurbano (727 note)
  147 ms, poi 170 ms e 0 scritture.
- **Commit 24**: con i quattro opt-in accesi 15 note con la richiesta, 3
  con le righe dei comandi, 11 con l'errore, 0 con la memoria dei progetti
  (nessun progetto ha un `memory.md`). Dimenticate le tre esecuzioni più
  vecchie e spenti tutti: 0 blocchi in tutto il vault, le 3 note d'archivio
  ancora lì senza, e l'esportazione dopo 0 scritture, anche dopo che
  un'istanza di prova di Obsidian ha aperto il vault.
- **Commit 25**: una nota cambiata con `processFrontMatter`, una messa nel
  cestino e `Esecuzioni.base` riscritta, tutte dall'istanza di prova: il
  recupero ne ha rimessa 1 e riprese 2, il backup tiene le due versioni
  dell'utente byte per byte, l'esportazione dopo 0 scritture. La rinomina
  di §17.3, sullo stesso vault.

### 19.2 Diverso da questo documento

Le scelte puntuali stanno nei messaggi dei commit; le più visibili:

- **NFC** senza pacchetti: `vault_nfc.dart` e la tabella generata da
  `tool/gen_vault_nfc_data.py` (Unicode 15.1), confrontata con Python.
- **`mdText`** dopo la verifica in Obsidian 1.14.4 (commit 2): `%` solo
  dentro `%%`, `@` escapato, URL http(s) lasciati interi.
- **Opt-in spenti** (commit 24): il writer toglie i blocchi anche dalle
  note d'archivio intatte (`VaultWork.withheld`), e il rapporto conta le
  cambiate che li hanno ancora (`keptText`). Un cambio di opt-in o del
  codice di un progetto fa un'esportazione completa perché la coda ascolta
  quelle impostazioni (`vaultExportChoices`), non perché la card la chiede.
- **Recupero** (commit 25): un file d'archivio chiesto indietro non si può
  riscrivere (la sua fonte non c'è più): esce dal manifest e la card lo
  dice («non si può riscrivere: la memoria non lo ha più»). Per un
  riepilogo tolto, la prossima esportazione ne scrive uno nuovo di quel
  giorno con le esecuzioni che la memoria ha ancora.
- La card sta in **Generali** (UX-11); l'icona del vault è `LucideIcons.gem`.
- **Riassunto** (revisione, 2026-10-23): il verdetto non basta. Niente
  `summary` per `noProgress` (è la domanda dell'autopilota, che cita la
  verifica rossa) né per una squadra con una parte fallita, bloccata,
  fermata o non più in memoria (le righe delle parti, con `ERRORE:
  <eccezione>`); il `rationale` resta. Decidono le parti: una squadra che
  non cambia niente è `noOp` anche con una parte fallita, e una di sola
  lettura con ogni parte finita mostra la sua sintesi; `done` o in prosa
  bastano da soli.
- **Filtro del grafo** (revisione, 2026-10-23), diverso da §7:
  `"search": "-path:/\\.canvas$/"`, non `-path:canvas`, che in Obsidian
  1.14.4 cerca la parola in tutto il percorso e toglieva anche le note con
  «canvas» nel nome (`canvas_painter.dart`, un progetto `canvas-demo`). Un
  vault già creato tiene il suo (D9).
- **Nomi lunghi dei progetti** (revisione, 2026-10-23), oltre a §3.2:
  in una collisione si taglia `<nome>` per fare posto, mai la cartella
  madre (al più 100 byte) né ` (2)`; prima due progetti con lo stesso
  nome di 120 byte bloccavano l'esportazione.
- **Nomi e link** (revisione, 2026-10-23): U+2028 e U+2029 → `-` (§3.3);
  il testo di un link Markdown di ripiego passa da `mdText`, perché
  Obsidian lo legge come Markdown, HTML compreso.
- **Filtro dei segreti** (revisione, 2026-10-23), oltre a §11: `PWD` e un
  nome con la parte `pass`/`pwd` in minuscolo (`db_pass=`, non `pass ==`),
  i webhook di Slack, le password letterali di SQL (`PASSWORD 'x'`,
  `IDENTIFIED BY 'x'`), e in una frase «password è X» quando X non è una
  parola sola di lettere, un numero (`12ms`) o il nome di una variabile
  (`GITHUB_TOKEN`). Le forme da riga di comando solo dove il testo è una
  riga di comando o sta dietro un opt-in (comandi, richiesta, errore,
  memoria), non nella prosa che si vede senza (riassunto, `rationale`,
  descrizione), dove nasconderebbero parole: un'opzione col nome di un
  segreto e il valore dopo uno spazio (`--password X`, `-storepass X`),
  `mysql -pX`, `curl -u utente:pw` anche in gruppo (`-su`, `-fsSLu`),
  `sshpass -p X`, `redis-cli -a X`, `mongosh -p X`, `zip -P X`, `7z -pX`,
  `openssl -k X` e `pass:X`, il `-p X` dopo ogni `login` (`docker login`
  anche dopo un altro `docker`, `az login`).
- **Filtro dei segreti, gli avanzi** (revisione, 2026-10-25), oltre a §11:
  sulla riga di comando anche il valore di `gh secret set … --body X`
  (`-b X`, `--body=X`; il `--body` di `gh pr create` è prosa e resta), il
  codice usa e getta `--otp X` (`npm publish`) e un header HTTP dato con
  `-H`/`--header` quando il nome dice che porta una credenziale (`Cookie`,
  `X-Auth`, una parte `key` o `session`), con tutto il valore fra le
  virgolette; `Content-Type` e `Accept` restano.
- **Filtro dei segreti, gli header** (revisione, 2026-10-25): `-H` è un
  header solo per i programmi che ne prendono uno (`curl`, `wget`, `ab`,
  `gh api`…), non per `grep -rnH`, `rsync -aH` o `gh pr create -H`; una
  virgoletta aperta dentro il valore (`Cookie:"a=1; b=2"`) arriva alla sua
  chiusura, come la legge la shell; le virgolette ANSI-C di bash
  (`$'…'`, `\'` compreso); un nome composto che finisce con la parola di
  una credenziale (`AccessKey`, `X-AccessToken`). E `gh secret -R x set`
  (`--repo`), perché `gh secret` prende il repository anche prima di `set`.
- **Registro perso** (revisione, 2026-10-23): una cartella senza
  `manifest.json` ma con il journal o `tmp/` in `.brainiac-vault/` è un
  vault dell'app (§13): ogni esportazione la riscrive e ricostruisce il
  manifest per adozione, e la card la mostra come vault («Il registro del
  vault non c'è più: lo ricostruisco alla prossima esportazione», con
  «Rigenera»), non con «Crea il vault» (§10); senza nemmeno quelli resta
  «non vuota senza manifest» (D8), come dopo «Togli» (§19.4).
- **Cartella spostata durante un'esportazione** (revisione, 2026-10-23):
  l'esportazione si ferma (`missingRoot`) e non ricrea niente dov'era
  (§3.1); il lock ora dice anche in che cartella è stato preso, e uno di
  questo processo trovato altrove si riprende (§8.6), invece di «Un'altra
  istanza sta scrivendo qui» fino al riavvio.
- **Lock di questo processo** (revisione, 2026-10-23): uno con il pid e
  l'ora d'avvio di questo processo si riprende sempre, in qualunque
  cartella sia stato preso — anche una cartella spostata durante
  un'esportazione e rimessa al suo posto (Ctrl+Z, cestino) — perché la coda
  di §8.6 esclude un secondo scrittore dello stesso processo; la cartella
  nel lock resta solo come informazione, e nei test due «processi» sono
  isolate con pid diversi.
- **Cartella spostata durante «Togli»** (revisione, 2026-10-23): la
  rimozione si ferma (`missingRoot`) e dice cosa ha tolto prima («se n'è
  andata a metà: ho tolto …, il resto è andato con lei»), invece di una
  rimozione completa o di «niente da togliere».
- **Registro perso nella card** (revisione, 2026-10-23): niente riga di
  stato senza un manifest letto (né perso né illeggibile: conti e ora
  vengono da lì), la pillola dice «Da ricostruire», e «Togli le note
  dell'app» resta spento finché «Rigenera» non ricostruisce il registro
  («Senza il registro non so quali note sono dell'app: prima «Rigenera»»).
- **«Togli» e l'altra istanza** (revisione, 2026-10-23): solo «Crea il
  vault» fa di una cartella senza i registri dell'app un vault, e
  l'esportazione lo ricontrolla sotto il lock (`notVault`, prima e dopo
  averlo preso): quella dell'altra istanza (§8.6), con la richiesta fatta
  quando il manifest c'era ancora e il lock trovato in mano a «Togli», non
  riscrive le note appena tolte (§19.4). Così anche `tool/vault_preview.dart`:
  un `--out` che c'è ma senza i registri passa dai controlli di «Crea il
  vault» (vuoto va bene, con file dell'utente è rifiutato).
- **Commenti e a capo** (revisione, 2026-10-23), diverso da §8.2: i
  commenti YAML del frontmatter e di una `.base` (su una riga loro o dopo
  un valore; le righe di un blocco letterale sono testo) e gli spazi in
  coda alle righe del corpo (due spazi sono un a capo in Markdown) ora
  contano per `content` e `own`: l'app non li scrive e Obsidian non li
  aggiunge, quindi li mette solo l'utente, e una nota così è sua — né
  riscritta né tolta da «Togli». Un file senza commenti né spazi in coda
  ha le impronte di prima: i manifest già scritti valgono.
- **Note gemelle** (revisione, 2026-10-23), oltre a §8.3: lo stesso file
  in due progetti con la stessa struttura (una copia, due progetti di una
  ricetta) ha la stessa `own`, perché il progetto sta solo nei link. Più
  voci mancanti con la stessa `own` si seguono a coppie: ognuna va al
  candidato che tiene più del suo percorso (le cartelle in testa e in
  coda, il nome compreso), quando sono l'una per l'altro l'unico migliore;
  un pari merito, o una voce senza coppia, è `gone`. Così una cartella
  spostata sopra i due progetti (`codice/` → `archivio/codice/`) porta con
  sé le loro note. Una voce sola segue ancora solo un candidato unico.
- **Link Markdown di ripiego** (revisione, 2026-10-23), diverso da §8.2 e
  §3.4: `own` riduce a `[]()` anche i link Markdown verso una nota del
  vault (il ripiego per un nome che l'utente ha dato con `#`, `^`, `[`,
  `]` o `|`, che Obsidian aggiorna a ogni rinomina come un wikilink), non
  quelli con uno schema (`http(s):`, `file:`); e nel frontmatter quel
  ripiego è il nome come testo, perché in una proprietà Obsidian legge
  come link solo un wikilink. Un file senza link Markdown verso il vault
  ha le impronte di prima.
- **Impronte di una versione precedente** (revisione, 2026-10-23), oltre
  a §8.1 e §8.3: il manifest dice di che versione sono le sue impronte
  (`fingerprints`: 2; senza, 1, la F6 com'era). All'apertura, dopo il
  journal e prima delle rinomine, ogni voce di un manifest più vecchio (o
  ricostruito dal solo journal, di versione ignota: come la più vecchia)
  prende la `own` di adesso se il suo file ha ancora i byte registrati o
  la stessa `own` per l'una o l'altra versione, e il manifest si salva;
  una che non si può controllare (file assente o cambiato) resta segnata
  (`ownVersion`), si riprova a ogni esportazione e le rinomine la cercano
  con la sua versione. Così una nota della F6 con un link Markdown di
  ripiego resta dell'app, non «cambiata da te», anche per «Togli»; una
  che Obsidian aveva già aggiornato prima dell'aggiornamento dell'app
  resta dell'utente: la sua `own` di adesso non si può più sapere.
- **Fuori ambito, il verdetto dell'ultima scansione** (revisione,
  2026-10-23), oltre a §8.1 e §8.5: il manifest tiene per ogni progetto
  del livello codice cosa ha detto l'ultima esportazione che lo ha
  riscansionato (`verdicts`: `inVault` e `files`), e un'esportazione che
  lo lascia fuori ambito lo ripete in `codice_nel_vault`, in
  `file_scansionati` e nei link alle sue note del codice. Prima lo deduceva
  da `scans`, che è solo la guardia delle cancellazioni: un progetto
  rifiutato (troppi file, scansione incompleta) risultava nel vault dopo
  ogni esecuzione altrove, e le sue note si riscrivevano a ogni alternanza
  con un'esportazione completa. Un manifest senza `verdicts` (la F6
  com'era) va ancora per `scans` fino alla prossima scansione.
- **Registro di Obsidian** (revisione, 2026-10-23), diverso da §9.1: quello
  del Flatpak conta solo con il Flatpak installato (`isFlatpakObsidian`).
  `flatpak uninstall` lascia `~/.var/app/md.obsidian.Obsidian/`, e quel
  registro rispondeva «no» per ogni vault dell'Obsidian deb, AppImage o
  Snap in uso: il foglio di §9.2 senza «Prova comunque», e «Riprova» per
  sempre.
- **Tutti i registri** (revisione, 2026-10-25), diverso da §9.1: si leggono
  tutti quelli che ci sono, non il primo: sì se uno conosce il vault, no
  solo se tutti si leggono e dicono di no, altrimenti «non lo so». Anche
  `apt remove` e un AppImage lasciano `~/.config/obsidian/`, che prima
  nascondeva il registro dello Snap in uso.
- **Flatpak dell'utente** (revisione, 2026-10-25), diverso da §9.1: il
  `.desktop` si cerca dove Flatpak tiene l'installazione dell'utente,
  `${FLATPAK_USER_DIR:-${XDG_DATA_HOME:-~/.local/share}/flatpak}/exports/`,
  per il controllo della cartella (§3.1) come per il registro.
- **«aggiornato»** (revisione, 2026-10-23), più preciso di §10: l'ora della
  riga di stato è solo quella del manifest (`exportedAt`, l'ultima
  esportazione che ha scritto), come i conti; dall'ultimo rapporto viene la
  pillola. Prima un'esportazione ferma, non riuscita o di un'altra memoria
  diceva «Fermo» o «Non riuscito» accanto ad «aggiornato ora».

### 19.3 Ancora aperto

- **Con l'utente** (§17.1, punti 3–6): «Crea il vault» e il lancio di
  `obsidian://` dall'app di sviluppo accanto a quella installata;
  un'esecuzione vera in Agent mode su rete7; cambiare e rinominare una
  nota nell'Obsidian vero.
- Nei PNG di `flutter_tester` le etichette dei pulsanti primari («Apri in
  Obsidian», «Crea il vault») sono rettangoli: lo stile non ha una
  famiglia e il font di default del tester non si sostituisce. Nell'app
  vera non verificato, perché una build di sviluppo non gira accanto a
  quella dell'utente senza la ricetta di §17.1.
- Una scansione che si restringe davvero sotto la metà resta «incompleta»
  finché non si spegne e riaccende il codice di quel progetto.
- Dopo la rinomina della nota di un progetto, le note del codice nuove di
  quel progetto vanno sotto `codice/<nome nuovo>/` (le vecchie restano dove
  erano: nomi congelati, D6).
- Un link a una nota tolta non punta a niente finché non si preme
  «Rimetti le note tolte» (§13).
- Il riassunto tagliato a 600 caratteri può spezzare una parola.
- Commit 27 («Togli le note dell'app»): fatto, vedi §19.4. La rimozione
  vera dalla card, nel vault dell'utente, resta da fare **con l'utente**
  insieme ai punti 3–6 di §17.1.

### 19.4 Commit 27: «Togli le note dell'app»

Nella card, sotto «Rigenera», con conferma (`vault.remove`,
`vault.remove.dialog`, `vault.remove.confirm`). Scelte che questo documento
lasciava aperte:

- **Prima spegne il vault**, poi toglie, attraverso la stessa coda delle
  esportazioni (dopo quella che gira; quelle in attesa cadono): nessuna
  esportazione dopo riscrive le note. A vault spento la card dice cosa ha
  tolto e cosa è rimasto (`vault.removal`, `vault.left.<kind>`), con «Apri
  la cartella» e, se il disco ha rifiutato qualcosa, «Riprova».
- **Cosa è dell'app** si decide come nell'esportazione: l'impronta `own`
  del manifest (un aggiornamento dei link di Obsidian non salva una nota),
  più le scritture finite di un'esportazione interrotta (il journal). Una
  nota rinominata o spostata **non** si segue: si toglie solo ai path del
  manifest. Un link o una cartella al posto di una nota, una nota dietro
  una cartella che è un link, un path che esce dal vault: mai toccati.
- **Ogni file** è controllato, spostato in `tmp/`, controllato di nuovo, e
  solo allora cancellato: un salvataggio che arriva fra i due controlli
  torna al suo posto (o, se lì c'è già altro, in `backup/`).
- **Il registro**: tolto tutto, se ne vanno anche `journal.jsonl`, `tmp/` e
  per ultimo `manifest.json` — la cartella non è più un vault dell'app, e
  un'esportazione non la riscrive (serve «Crea il vault»). Se il disco
  rifiuta qualcosa il manifest resta con quello che è rimasto, per
  «Riprova». `.brainiac-vault/` se ne va solo vuota: le copie di
  `backup/` restano.
- **Senza un manifest di questa memoria** (mancante, illeggibile, di
  un'altra memoria) non toglie niente e non crea `.brainiac-vault/`; con
  il lock tenuto da un altro scrittore, nemmeno.
- `.obsidian/` resta, quindi «Crea il vault» nella **stessa** cartella la
  rifiuta dopo («È dentro un vault Obsidian che usi già», D18) finché
  l'utente non toglie `.obsidian/`; un'altra cartella va bene. Il README
  lo dice.
- `_removeEmptyDirs` (anche dell'esportazione) ora toglie una cartella di
  `dirs` solo se ci si arriva per cartelle vere: niente link per strada e
  nessun path fuori dal vault.

