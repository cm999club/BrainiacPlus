<!-- Data: 2026-10-11 · Estende 2026-10-10-graph-observability-design.md (§4.4 rendering e interazioni, §5 F2 «Esito», §5 F3, §6, §7.3-A): è il design di dettaglio della F3, non sostituisce il piano. Richiesta dell'utente: «implementa la nuova visualizzazione del grafo con le nuove tecnologie di Obsidian… migliora tutto», poi «continua in automode». Stato verificato su HEAD 5b98905 (worktree claude/development-status-99cbce); graphify-out/graph.json costruito allo stesso commit. Rivisto lo stesso giorno dopo due critiche, UX e ingegneria (44 obiezioni): l'esito è in §14 e ha cambiato l'architettura del grafo del codice (§1.2, §4). -->

# F3 — Il grafo come in Obsidian: pannello, vicinato, cartelle

## 0. In dieci righe

1. La F3 si divide in **due tempi**. La **F3a** (memoria e infrastruttura
   comune) esce per prima, perché è ciò che l'utente raggiunge già oggi. La
   **F3b** (grafo del codice) viene dopo.
2. Le due schermate a tutto schermo hanno un **pannello stile Obsidian**:
   Filtri · Gruppi · Display · Forze. Il pannello **galleggia sopra il
   canvas**, senza velo, e di default è chiuso. Il canvas non cambia
   dimensione: il fit gira attorno al pannello (`viewInsets`).
3. Il grafo del codice **non dipende più da graphify**. Una scansione in app
   dei sorgenti (`SourceGraph`, in un isolate, ≤ 250 ms) dà file, cartelle e
   import Dart risolti per **ogni** progetto della dashboard. Oggi nessuno di
   quei progetti ha un `graphify-out/` (§1.1). graphify, se c'è, aggiunge i
   simboli di un file, a richiesta.
4. La panoramica è per **cartelle**, non per community. Misurato: solo 30
   dei 2.023 archi d'import cadono dentro una community di graphify. Quelle
   community non sono strutture del codice (§1.2). Le cartelle si aprono sul
   posto in file, i file mostrano i loro simboli, e le chiavi sono path
   stabili.
5. Il **Vicinato** (grafo locale) resta la vista di lavoro (§7.3-A del
   piano). È una BFS sul grafo dei file e della memoria, con un tetto per
   profondità (60 · 250 · 600) e il contatore «mostrati X di Y».
6. Una **lingua di query** piccola: campi noti, testo, `-`, `OR`, virgolette
   e `campo:*`. Niente parentesi né regex. `dart:io` resta testo. Ci sono
   alias italiani. «Filtra» si applica con Invio, all'uscita dal campo o
   dopo 500 ms, e un testo sbagliato tiene l'ultimo filtro valido.
7. **Gruppi** come in Obsidian: vince il primo che corrisponde, e quando c'è
   almeno un gruppo tutto il resto diventa neutro. I colori vengono dai
   token HUD esistenti; niente ciano.
8. Display (frecce, soglia del testo relativa al fit, dimensione dei nodi,
   spessore dei collegamenti), Forze dal vivo e hover sul vicinato a 1 hop,
   con una breve sosta prima di attenuare.
9. Restano **fuori dalla F3**: il time-lapse (va nella F4, dove il join
   run↔codice gli dà un senso), il pin dei nodi, «Solo file che esistono» e
   tutto il LOD per community.
10. **25 commit** ordinati, ciascuno con i suoi test da scrivere prima e il
    suo criterio di accettazione: circa 8 giorni-persona (F3a ~4,5, F3b
    ~3,5). Nessuna dipendenza nuova, nessun file locked toccato. Le domande
    per l'utente in §13 non bloccano niente.

---

## 1. Fatti misurati (2026-10-11)

Script in `scratchpad/f3/` e `scratchpad/rev/` (`check.dart`, `scan.dart`,
`folder_fit.dart`), eseguiti con `dart --packages=.dart_tool/package_config.json`
(JIT, Ryzen 9 9950X3D). Il commit 17 li consolida in
`tool/graph_lod_stats.dart`, così i numeri si possono rifare.

### 1.1 Chi raggiunge cosa (obiezione UX-01)

- La dashboard elenca le **sottocartelle dirette** delle radici
  (`workspace_scanner.dart:43-75`). Le radici sono
  `~/BrainiacPlus/agent_workspace`, `~/sviluppo` e `projectRoots`
  (`projects_provider.dart:33-47`), che oggi è `[]`
  (`shared_preferences.json`, `flutter.extended_app_settings`).
- Sotto quelle radici ci sono 10 cartelle: rete7, rainbow_arc, hello_word,
  meteolab_app, bp, lumenbistro, verdeurbano, verdeurbano-gtm,
  brainiac-keynote e _purge_backup_verdeurbano. **Nessuna** ha
  `graphify-out/graph.json`.
- `~/BrainiacPlus`, l'unico progetto con un grafo graphify, **non** è figlio
  di una radice. L'utente può aggiungerne una da «Cartelle dei progetti»
  (`project_roots_sheet.dart`). È una scelta sua: §13.
- **Conseguenza**: un grafo del codice basato su graphify uscirebbe
  invisibile. La F3b legge i sorgenti in app (§4.1), e la verifica a mano
  (§12) si fa su `~/sviluppo/lumenbistro` e `~/sviluppo/bp`, che la
  dashboard mostra.

### 1.2 Le community di graphify non sono strutture del codice (obiezione F3-01)

| Misura (grafo graphify a HEAD 5b98905) | Valore |
|---|---|
| Nodi / archi / community | 11.039 / 14.967 / 551 |
| Nodi-file / archi d'import file→file risolti in app | 764 / 2.023 |
| Archi d'import file→file **dentro** la stessa community | **30 su 2.023 (1,5%)** |
| Community con più file che si disfano togliendo i nodi senza `source_file` (misura del revisore) | 72 su 105 (301 dei loro 412 file) |
| File con nodi in più di una community (misura del revisore) | 175 su 766 |
| Livello per cartelle sugli stessi file | 130 cartelle, 471 coppie di cartelle collegate (501 orientate); file per cartella p50 2 · p90 14 · max 101 |

Le community si tengono insieme con `dart:io`, `flutter_test`,
`flutter_riverpod` e le stringhe URI, non con gli import. La decisione A del
piano (§7.3-A) diceva: «il super-grafo delle community è l'unica vista
"tutto" leggibile». Era presa sulla vecchia ricerca (~510 community, ~63
sottili), e questi numeri la smentiscono nella forma, **non nella
sostanza**. Una vista aggregata prima di ogni vista completa resta
obbligatoria, e il grafo locale resta la vista di lavoro. Cambia solo
l'aggregatore: **la cartella**. Il commit 25 lo annota nel piano.

### 1.3 La scansione in app dei sorgenti (prototipo `scan.dart`)

Regole del prototipo:
- si cammina l'albero saltando le cartelle nascoste e `build`,
  `node_modules`, `Pods`, `ephemeral`, `graphify-out`, `DerivedData`;
- si tengono i file di codice (estensioni delle toolchain di
  `project_kind.dart`) e i `.md`;
- per i `.dart` si leggono le direttive `import`/`export`/`part` con una
  regex e si risolvono con `resolveDartImport` (`dart_import_resolver.dart`);
- `dart:` e `package:<altro>` diventano **librerie**.

| Progetto | File (codice · test · doc) | Cartelle (tutte · solo codice) | Archi d'import risolti | Interni non risolti | Librerie | Tempo (JIT) |
|---|---|---|---|---|---|---|
| BrainiacPlus (questo worktree) | 847 (427 · 342 · 79) | 134 · 88 | **2.748** | 5 | 33 | 94 ms |
| `~/sviluppo/bp` | 324 (254 · 31 · 41) | 76 · 64 | 510 | 1 | 36 | 69 ms |
| `~/sviluppo/lumenbistro` | 396 (285 · 47 · 66) | 94 · 63 | 776 | 1 | 43 | 66 ms |
| `~/sviluppo/verdeurbano` | 889 (608 · 152 · 131) | 148 · 102 | 2.309 | 1 | 62 | 173 ms |
| `agent_workspace/rete7` | 41 (37 · 2 · 2) | 19 · 16 | 13 | 0 | 2 | 2 ms |

- In verdeurbano ci sono 13.171 `.dart` sotto `.claude/worktrees`: la
  regola delle cartelle nascoste li toglie, ed è il caso reale che la
  giustifica.
- 2.748 archi contro i 2.023 di graphify più il resolver: la scansione legge
  anche `export` e `part`, l'albero di oggi e gli URI che la regex di
  graphify perde. Gli import interni di graphify si risolvono al ~95% (non
  al 61%: quel numero contava anche `dart:` e i pacchetti esterni, obiezione
  F3-22). La scansione arriva al 99,8%.

**La panoramica per cartelle** sul solo codice di BrainiacPlus
(`folder_fit.dart`, layout vero di `ForceLayout`):
- 88 unità e 372 coppie di cartelle collegate; 300 tick in 18 ms;
  riquadro 432×436.
- Fit e distanza media dal vicino più prossimo:

  | Canvas | Fit | Distanza dal vicino |
  |---|---|---|
  | 1000×560 (laptop) | 1,09 | 31 px |
  | 1066×628 | 1,24 | 35 px |
  | 1620×940 | 1,92 | 54 px |
  | 460×342 | 0,62 | 18 px |

  Sopra `labelFadeEnd` = 0,85 le etichette sono piene già al primo fit, sul
  laptop come sul 1440p.
- Nomi con il **suffisso di path più corto che resta unico**: 0 su 88 oltre
  i 28 caratteri (`ai_assistant/services`, `onboarding/widgets`, `lib/routes`).
- lumenbistro: 63 unità, 206 coppie, fit 1,35 a 1000×560.

### 1.4 La memoria (obiezione UX-02)

`~/BrainiacPlus/.brainiac/knowledge_graph.json`:

| Misura | Valore |
|---|---|
| Nodi | 53: 31 `task`, 17 `command`, 5 `file`. Nessun `config`, `agent`, `project`, `note` |
| Archi | 30: 20 `ran`, 10 `wrote`. Tutti con un verso |
| Orfani | 22 |
| `outcome` delle run | 18 assente · 8 `completed` · 3 `failed` · 2 `stopped` |
| `verdict` | assente su 31 run su 31 |
| `startedAt` | assente su 18 run (le run legacy senza props) |
| `source` | 18 assente · 12 `inline` · 1 `background` |

**Il verdetto mancante è spiegato** (la domanda aperta di §7.5 del piano):
- l'unica run `background` è del 2026-07-24, prima di b35530c (2026-08-27),
  che ha introdotto il verdetto;
- le run `inline` hanno `classifyRun` solo da ffe5156 (2026-10-10 14:05);
- le run registrate dopo quell'ora sono uscite da un binario precedente (il
  bundle release è del 2026-10-06).

Il codice di oggi scrive il verdetto; nessuna run registrata è passata da
quel codice. Il preset «Per verdetto» resta, ma il primo e quello della
verifica a mano è «Per esito» (§2.5).

### 1.5 Cosa c'è dopo la F2 (letto, non supposto)

**Layout e runner**
- `ForceLayoutParams` è un valore costante senza `==`
  (`force_layout.dart:7-67`). I default sono `chargeStrength −30`,
  `linkDistance 30`, `gravity 0,05` e `linkStrength` nullo (1/min(grado),
  come d3).
- `ForceLayout.params` è `final`. Le rigidità dei link si calcolano nel
  costruttore e `alpha` parte da 1 (`:138`, `:178`, `:300-305`).
- `LayoutInput` non ha un alpha iniziale (`layout_runner.dart:9-26`).
  `LayoutRunner` ha `start/pin/unpin/reheat/cool/dispose` ma non
  `setParams`.
- La soglia fra inline e isolate è 500 nodi (`:127-135`). Un canvas tiene
  il runner che ha anche quando passa la soglia.
- `FakeLayoutRunner.start` dopo `dispose` lancia `StateError`
  (`test/core/widgets/graph/fake_layout_runner.dart:21`). Le factory dei
  test restituiscono un'istanza sola.

**`GraphCanvas`**
- `didUpdateWidget` ignora `layoutParams` (`graph_canvas.dart:222-252`) e
  confronta `hidden` con `listEquals` (`:243`): una lista mutata sul posto
  non ridipinge.
- `_restart` azzera `_everSettled` (`:262`). Con il movimento ridotto la
  build nasconde tutti i nodi finché non arriva il frame assestato (`:597`):
  a ogni cambio di topologia la mappa sparisce.
- Non c'è `Focus`. Hanno un gesto solo rotella, pizzico e `onNodeTap`.
  «Centra» sta a destra 6 e in basso 6 dentro lo `Stack` del canvas
  (`:660-682`).

**`GraphScene`**
- Le etichette sono in cache per (nodo, variante): 4 passi di dissolvenza,
  più la variante selezionata e quella sotto il mouse. La capienza è
  `4·200+64` (`graph_scene.dart:65`, `:820-859`).
- Una variante che manca si impagina subito, senza tetto.
- La dissolvenza va in scala assoluta da 0,5 a 0,85 (`:42-43`).
  `fitPadding` è 28 (`:62`) e il fit gira a ogni paint finché `autoFit`
  (`:403`).
- La semantica di un nodo è la sola etichetta, come pulsante
  (`:450-466`).
- I glifi dei 200 nodi in testa si dipingono nel colore pieno dello stile
  (`:713-729`).

**Schermate**
- `KnowledgeGraphScreen`:
  - la ricerca **nasconde** (`:31-37`, via `visibleNodeIds`, unico
    chiamante);
  - il tap su una run apre il dettaglio modale, ogni altro nodo una
    scheda (`:62-68`);
  - l'intestazione dice `'$nodes NODES · $edges LINKS'` (`:193`);
  - la scheda scrive il tipo in inglese (`:137`, `:157`).
- `ProjectDetailScreen`:
  - invalida `projectCodeGraphProvider` a ogni ritorno dell'app in primo
    piano (`AppLifecycleListener(onResume: _refreshProject)`, `:196`,
    `:582-591`);
  - ha già la finestra documento separata (`_openDocumentWindow`,
    `:740-760`).
- `SettingsCardHeader` è uno `StatelessWidget` con icona, titolo e
  sottotitolo, senza tap né stato aperto/chiuso
  (`settings_card.dart:67-112`).

**Persistenza**
- `UsageSettingsNotifier` parte dai default e carica le prefs dopo la
  prima build (`usage_providers.dart:121-147`).
- Per progetto esiste `<progetto>/.brainiac/workspace.json`
  (`workspace_layout.dart:115-160`).

**Vincoli di design**
- Testo bianco mai sotto alpha 0,55 (`text_contrast_guard_test.dart`).
- `hud_palette_guard_test.dart` vieta `Colors.cyan` e `#4ADE80` grezzo nella
  UI: «coral is the voice, indigo rest…».
- Mancano in `AppIcons` le icone per massimizzare, filtrare, la tavolozza e
  i cursori. Esistono in `lucide_icons_flutter` 3.1.14: `maximize2`,
  `funnel`, `palette`, `slidersHorizontal`, `folder`, `library`.

### 1.6 Obsidian 1.x → BrainiacPlus

| Graph view di Obsidian (1.14.4) | Qui | Commit |
|---|---|---|
| Filters › Search files | «Filtra» nel pannello: **toglie** i nodi, con riassestamento tiepido | 9, 23 |
| Filters › Tags | `type:`, `relation:`, `outcome:`, `verdict:`, `ext:` | 7 |
| Filters › Attachments | «Test», «Documenti», «Librerie» (solo codice, spenti di default) | 23 |
| Filters › Existing files only | Non serve: il grafo del codice **è** il disco (§4.1) | — |
| Filters › Orphans | «Orfani» | 9 |
| Groups (query → colore, vince il primo) | «Gruppi», con il resto neutro | 10 |
| Display › Arrows / Text fade / Node size / Link thickness | «Frecce», «Soglia del testo», «Dimensione dei nodi», «Spessore dei collegamenti» | 14 |
| Display › Animate | **F4** (§11) | — |
| Forces | «Forza centrale», «Repulsione», «Forza dei collegamenti», «Distanza dei collegamenti», dal vivo | 16 |
| Local graph (depth, incoming/outgoing/neighbor links) | «Vicinato»: profondità 1–3, Entranti/Uscenti/Tra vicini, tetto per profondità | 11, 13, 24 |
| Hover → vicinato | Hover dopo 120 ms di sosta | 15 |
| Trascinare i nodi | C'è dalla F2 | — |
| — (Obsidian non ce l'ha) | Cartelle che si aprono sul posto, simboli di un file, ricerca che evidenzia e attenua, barra d'info, azioni da tastiera e screen reader | 6, 12, 19–24 |

---

## 2. Dove vive ogni cosa nella UI

### 2.1 Tre superfici, una pipeline

| Superficie | Pannello | Note |
|---|---|---|
| **Grafo della conoscenza** (`/knowledge-graph`) | Sì: Filtri, Gruppi, Display, Forze | F3a. È la memoria dell'assistente, raggiungibile da sempre |
| **Grafo del codice** (nuova `CodeGraphScreen`, una per progetto) | Sì, più Test/Documenti/Librerie e i livelli Cartelle · File · Vicinato | F3b. Funziona su **ogni** progetto: legge i sorgenti in app |
| **Mappa del codice** (card nel rail e pannello flottante 460×380) | **No**: chip «1·2», «+N», ⤢ | Dal commit 18 legge lo stesso grafo dei file della schermata, quindi ⤢ apre lo stesso grafo, più grande |

Tutte e tre passano dalla stessa pipeline (§3) e dallo stesso `GraphCanvas`.

### 2.2 Grafo della conoscenza

```
┌──────────────────────────────────────────────────────────────────────────────┐
│ ‹ ☰  GRAFO DELLA CONOSCENZA               53 NODI · 30 COLLEGAMENTI   [⚙]   │
│ ● COMPITO 31  ● COMANDO 17  ● FILE 5 │ ● fallite ● fermate ● completate …    │  ← legenda: tipi presenti con conteggio, poi gruppi (cliccabili)
│ [⌕ Evidenzia nel grafo…            ][⏷] 3 risultati ‹ ›   [ Tutto | Vicinato ] │  ← ⏷ copia la query in «Filtra»
├──────────────────────────────────────────────────────────────────────────────┤
│                                                 ┌ IMPOSTAZIONI DEL GRAFO ✕ ┐ │
│                                                 │ ▾ FILTRI                 │ │  ← galleggia sopra il canvas,
│                 GraphCanvas                     │   Filtra                 │ │    300 px, nessun velo,
│   (fit e «Centra» rispettano i viewInsets:      │   [type:compito        ] │ │    chiuso di default
│    pannello, barra d'info, striscia Vicinato)   │   ◉ Orfani               │ │
│                                                 │ ▸ GRUPPI                 │ │
│                                                 │ ▸ DISPLAY                │ │
│                                                 │ ▸ FORZE                  │ │
│                                                 └──────────────────────────┘ │
│ ┌ VICINATO · «build app» · Profondità ━●━━ 2 · ◉ Entranti ◉ Uscenti ◉ Tra vicini · mostrati 9 di 9 ✕ ┐ │
│ ┌ ◆ COMPITO · «build app» · fallita · 08/10/2026 · 3 collegamenti   [Apri] [Vicinato] ┐ │  ← barra d'info del selezionato
└──────────────────────────────────────────────────────────────────────────────┘
```

- **Un tap seleziona** (anello) e apre la **barra d'info**. «Apri» (o
  Invio, o il doppio tap) apre il dettaglio della run o la scheda. Oggi il
  tap apre subito un modale (UX-13).
- **Pannello**: ⚙ «Impostazioni del grafo» lo apre e lo chiude a qualunque
  larghezza. Largo `min(300, larghezza − 48)`, sopra il canvas, senza velo:
  i cursori delle forze si vedono agire dal vivo (UX-11). Lo stato
  aperto/chiuso si salva (§6.6).
- **Legenda**:
  - i tipi **presenti**, con il conteggio: niente CONFIGURAZIONE se non ce
    n'è una;
  - poi i gruppi attivi; un tap su un gruppo lo spegne e lo riaccende.
- **Campo in alto**:
  - si chiama «Evidenzia nel grafo…»: evidenzia e attenua, non toglie
    (§6.5);
  - il pulsante imbuto ⏷ «Usa come filtro» copia la query in «Filtra»;
  - al focus mostra i suggerimenti (§6.1).
- **Chip** «N filtri attivi · Azzera» nell'intestazione, quando i filtri
  differiscono dai default (UX-15).

### 2.3 Grafo del codice a tutto schermo (F3b)

```
┌──────────────────────────────────────────────────────────────────────────────┐
│ ‹  GRAFO DEL CODICE · lumenbistro     63 CARTELLE · 285 FILE  [simboli: assenti] [⚙] │
│ [⌕ Evidenzia nel grafo…            ][⏷] 2 risultati ‹ ›  [Cartelle | File | Vicinato] │
│ Aperte: presentation/widgets ✕ · data/models ✕          Azzera                │  ← striscia delle aperture (se ce ne sono)
├──────────────────────────────────────────────────────────────────────────────┤
│                                                                              │
│     una bolla per cartella (grandezza = quanti file), archi spessi quanto    │
│     gli import fra cartelle, frecce dove il verso c'è; le cartelle aperte    │
│     mostrano i loro file; un file può mostrare i suoi simboli (graphify)     │
│                                                                              │
│ ┌ ▣ FILE · inventory_screen.dart · lib/presentation/screens · importa 12, importato da 3 ┐ │
│ │ [Apri nell'editor] [In una finestra] [Vicinato] [Chiudi la cartella] [⋯]          │ │
│ └───────────────────────────────────────────────────────────────────────────┘ │
└──────────────────────────────────────────────────────────────────────────────┘
```

**Rotta.**
- `CodeGraphScreen({required String projectPath, required String
  projectName, String? focusPath, int? depth})`, avvolta in
  `PageEscapeScope`.
- Si apre con `Navigator.push`, da `_openCodeGraph()` in
  `ProjectDetailScreen` (⤢ della mappa). Il risultato (`String?`) è un path
  da aprire nell'editor.

**Livello iniziale.**
- Con ≤ 150 file di codice visibili: **File** (rete7, 37). Altrimenti
  **Cartelle** (bp 64, lumenbistro 63, BrainiacPlus 88, verdeurbano
  102).
- ⤢ con un file aperto: **Vicinato** attorno a quel file, alla profondità
  del chip della mappa (commit 24; fino ad allora, Cartelle con la sua
  cartella aperta e il file selezionato).

**Azioni sul nodo selezionato** (barra d'info e menu, §2.6):
- cartella: «Apri la cartella» / «Chiudi la cartella», «Vicinato»;
- file:
  - «Apri nell'editor»: pop con il path assoluto, dopo un controllo che il
    file esista ancora;
  - «In una finestra»: `openPanelWindow(DetachablePanel.document)`, la
    schermata resta;
  - «Vicinato»;
  - «Mostra i simboli» (solo se graphify ha quel file);
  - «Chiudi la cartella»;
- libreria: «Vicinato» (i file che la importano);
- simbolo: «Apri nell'editor» del suo file, «Nascondi i simboli».

**Stato di esplorazione** (UX-09):
- livello, aperture, simboli mostrati, modalità, radice e profondità del
  Vicinato, selezione e camera vivono in un provider per progetto che dura
  quanto la sessione dell'app (commit 22);
- tornando con ⤢ si ritrova tutto;
- un ricaricamento dei sorgenti (ritorno in primo piano) porta lo stato per
  chiave e non ridisegna se il grafo è uguale.

**Esc**, in ordine: deseleziona e chiude la barra d'info, poi esce dal
Vicinato, poi torna indietro. Vale anche nella memoria.

### 2.4 Mappa del codice (card e pannello flottante)

```
┌ MAPPA DEL CODICE ──────────────────────────── [↗] ┐   card nel rail
│                                 [1|2] +3  [⤢]     │   ← overlay dentro _constellation(), dichiarato come viewInsets
│        GraphCanvas (vicinato d'import del file    │
│        aperto, o i file più collegati)            │
│                                             [◎]   │   ← «Centra» sopra l'inset in basso
└───────────────────────────────────────────────────┘
```

- Dal commit 18 la mappa legge il `SourceGraph`. Quindi funziona su bp,
  lumenbistro e verdeurbano, ed è lo stesso grafo che ⤢ apre più grande
  (UX-06).
- `ProjectGraphBuilder` resta il ripiego quando il progetto non ha archi
  d'import (non Dart).
- Il badge di freschezza graphify lascia la card: la mappa non usa più
  graphify. Ricompare nella schermata del codice per i simboli.
- **[1|2]** è la profondità del vicinato, con un tetto di 40 file. La 2 è
  nuova. Si salva per progetto (`codeMap.depth`, §6.6).
- **+N**: file tagliati dal tetto. Il tooltip dice «N file non mostrati:
  aprili a tutto schermo»; il tap fa come ⤢.
- **⤢** «Apri a tutto schermo» c'è sempre.
- L'overlay è passato al canvas come `viewInsets` (§8.3): il fit non mette
  etichette sotto i chip (UX-10).

### 2.5 Il pannello

| Sezione | Controllo | Memoria | Codice | Agisce su |
|---|---|---|---|---|
| **Filtri** | «Filtra» (query, §6). Si applica con Invio, all'uscita dal campo o dopo 500 ms di pausa; un testo in errore tiene l'ultimo filtro valido | sì | sì | topologia: riassesta tiepido |
| | «Orfani» (default ◉) | sì | sì | topologia |
| | «Test» (○), «Documenti» (○), «Librerie» (○) | — | sì | topologia |
| **Gruppi** | Righe su due livelli: la query su tutta la larghezza, sotto il pallino colore e ⋯ (Colore, Su, Giù, Elimina). Al massimo 12; «+ Gruppo», «Preset ▾» | sì | sì | solo stili |
| **Display** | «Frecce» (◉), «Soglia del testo» −2…+2, «Dimensione dei nodi» 0,5…2, «Spessore dei collegamenti» 0,5…3 | sì | sì | solo pittura |
| **Forze** | «Forza centrale» 0…0,3, «Repulsione» 5…150, «Forza dei collegamenti» 0,05…1 con «Automatica» (◉), «Distanza dei collegamenti» 10…200, «Reimposta» | sì | sì | parametri del layout acceso |

- **Sezioni.** Ogni sezione ha un'intestazione richiudibile nuova,
  `GraphPanelSection`:
  - `Semantics(expanded:)`;
  - Invio e Spazio la aprono e la chiudono;
  - una freccia ruota;
  - stile HUD.

  `SettingsCardHeader` non lo sa fare (UX-11, F3-19).
- **Query di un gruppo.** Il campo prende tutta la larghezza utile (268 px),
  in modo che la query più lunga dei preset ci stia senza tagli. Un test lo
  verifica.

**Preset dei gruppi** (un preset **sostituisce** i gruppi, con conferma se
ce n'erano):

| Preset | Gruppi, in ordine |
|---|---|
| **«Per esito»** (memoria, il primo) | `outcome:failed OR outcome:interrupted` danger «fallite» · `outcome:stopped OR outcome:cancelled` amber «fermate» · `outcome:completed` ok «completate» · `type:task -outcome:*` indigo «senza esito» |
| «Per verdetto» (memoria) | `verdict:failed` danger · `verdict:blocked` amber · `verdict:passedWithConditions` accentGlow · `verdict:passed` ok · `type:task -verdict:*` indigo «senza verdetto». Oggi colora tutte le run come «senza verdetto» (§1.4) |
| **«Per area»** (codice, calcolato) | Le 6 cartelle di profondità ≤ 2 con più file visibili, per taglia decrescente, nei 6 colori di §6.4. Su un progetto senza impostazioni salvate è il **default non salvato**, così la panoramica ha subito una struttura di colore (UX-04). Si scrive su disco solo quando l'utente cambia qualcosa |
| «Per linguaggio» (codice, calcolato) | Le 6 estensioni più presenti: `ext:dart`, `ext:py`, … |

Nella memoria i gruppi di default sono **vuoti**: 53 nodi nei colori del
tipo dicono già molto. «Per esito» è il primo preset del menu e quello
della verifica a mano.

### 2.6 Nodo selezionato: barra d'info, menu, tastiera, screen reader

Un meccanismo solo, dichiarato dalla schermata e passato al canvas:

```dart
class GraphNodeAction {
  const GraphNodeAction({required this.id, required this.label,
      required this.icon, required this.appliesTo, required this.run,
      this.primary = false});
  final String id;            // chiave stabile della CustomSemanticsAction
  final String label;         // «Vicinato»
  final IconData icon;
  final bool Function(int node) appliesTo;
  final void Function(int node) run;
  final bool primary;         // l'azione di Invio / doppio tap («Apri»)
}
```

- **Puntatore.**
  - Tap: seleziona.
  - Doppio tap: azione primaria.
  - Tasto destro (`onSecondaryTapUp`): menu HUD con le azioni che si
    applicano.
  - Pressione lunga (touch): menu, **solo se** il dito non si è mosso oltre
    lo slop e non c'è un trascinamento in corso. Tenere premuto e poi
    muovere resta un trascinamento (F3-21).
- **Tastiera** (canvas col focus):
  - Invio: azione primaria del selezionato;
  - Maiusc+F10 o il tasto Menu: menu del selezionato;
  - zoom e pan come in §8.4;
  - Esc non lo prende il canvas: lo gestisce la schermata, nell'ordine di
    §2.3.
- **Screen reader.**
  - Ogni nodo ha un'etichetta semantica parlante, fornita
    dall'adattatore: «run fallita, “build app”, 08/10/2026»,
    «cartella lib/core/services, 44 file, chiusa», «file main.dart,
    importa 12, importato da 3, corrisponde alla ricerca».
  - Le stesse azioni sono `customSemanticsActions`, registrate una volta
    per `id` in una mappa statica.
  - Il contatore dei risultati è una `liveRegion` (UX-12).
- **Barra d'info** (`GraphInfoBar`), uguale su tutte e due le schermate:
  - glifo e tipo in italiano, nome, dettagli (esito e data per una run;
    path e import entranti/uscenti per un file; numero di file per una
    cartella);
  - le azioni che si applicano, come pulsanti, la primaria per prima;
  - si chiude con ✕ o con Esc;
  - è un `viewInset` in basso.
- **Azioni.**
  - Memoria: «Apri» (primaria: dettaglio della run o scheda), «Vicinato».
    Il dettaglio della run (`showRunDetailSheet`, `agent_runs_screen.dart`)
    guadagna «Vicinato», che chiude il foglio e apre il Vicinato su quella
    run (UX-13).
  - Codice: §2.3.

### 2.7 Stati (UX-15, F3-10)

| Stato | Cosa si vede | Test (commit) |
|---|---|---|
| Codice, prima scansione in corso | Intestazione e «Leggo i file del progetto…»; nessun canvas | 21 |
| Codice, ricaricamento (ritorno in primo piano) | La vista precedente (`valueOrNull`) e «aggiorno…» discreto nell'intestazione. Se il grafo è uguale: nessun riavvio del layout | 21 |
| Codice, scansione fallita (permessi) | «Non riesco a leggere la cartella del progetto: ‹errore›» e «Riprova» | 21 |
| Codice, progetto senza file sorgente | «Nessun file sorgente in questo progetto» | 21 |
| Codice, oltre 5.000 file | Striscia «Mostro i primi 5.000 file in ordine di path» | 21 |
| Codice, nessun arco d'import (non Dart) | Striscia «Gli import non si leggono per questo linguaggio: vedi cartelle e file, senza collegamenti». «Frecce», «Entranti» e «Uscenti» disabilitati, con questo motivo nel tooltip | 21, 24 |
| Codice, troppe cartelle | Profondità delle cartelle adattiva, così le unità restano ≤ 400 (§4.2) | 19 |
| Simboli: graphify assente / illeggibile / vecchio | Badge «simboli: assenti / illeggibili / di N commit fa» (`CodeGraphFreshness`). «Mostra i simboli» non c'è o porta l'avviso | 24 |
| «Apri nell'editor» su un file che non c'è più | Snackbar «Il file non c'è più: aggiorno il grafo», nessun pop | 21 |
| Filtri che tolgono tutto (entrambi i grafi) | «Nessun nodo con questi filtri» e «Azzera filtri» | 9 |
| Filtri diversi dai default | Chip «N filtri attivi · Azzera» nell'intestazione | 9 |
| Memoria vuota | Lo stato vuoto che c'è oggi | — |

### 2.8 Copy (UX-17)

| Prima | Ora |
|---|---|
| «Locale» | «Vicinato» |
| «Anima» | (fuori dalla F3) |
| `53 NODES · 30 LINKS` | «53 NODI · 30 COLLEGAMENTI» |
| `TASK` (scheda) | «COMPITO», «COMANDO», «FILE», «CONFIGURAZIONE», «PROGETTO», «NOTA», «AGENTE» |
| «tasto destro › …» | Su touch: «tieni premuto» |
| «unità», «comunità» | «cartelle», «file», «librerie», «simboli» |
| «CERCA NEL GRAFO…» | «Evidenzia nel grafo…» |

---

## 3. La pipeline comune

```
 sorgente                 stadi puri (memo per identità degli input)                 widget
 ─────────                ───────────────────────────────────────────                ──────
 KnowledgeGraph ───┐   1 filtri ─► 2 ambito ───────────────► 3 gruppi ─► GraphViewModel ─► KeyedGraphCanvas ─► GraphCanvas
 SourceGraph       │     (toglie)   Tutto | Cartelle/File |    (stili)        │            (posizioni per chiave,
 (+ GraphifyGraph ─┘                 Vicinato (BFS)                           │             carry, alpha tiepido)
    per i simboli)                         │                                  ├─ 4 ricerca → maschera highlighted
                                           └─ topologia nuova = layout        └─ 5 display / forze → props del canvas
                                              che riparte dalle posizioni portate
```

**Cosa riavvia il layout e cosa no.**
- **Topologia**: filtri, ambito (livello, aperture, simboli, radice e
  profondità del Vicinato) e dati nuovi.
  - Il layout riparte dalle posizioni portate per chiave.
  - `initialAlpha` è 0,3 se almeno metà delle chiavi ha già una posizione,
    altrimenti 1.
- **Niente layout**: gruppi, ricerca, hover e display.
- **Forze**: parametri nuovi sul layout che gira (§7.3).
- **Contratto rovesciato dalla F2, dichiarato.** In F2 «filtrare non
  rimescola mai la mappa» (`knowledge_graph_view.dart:52-56`, test
  `visibleNodeIds hides nodes without a new layout`,
  `graph_constellation_test.dart:180`). In F3:
  - «Filtra» del pannello toglie i nodi e **riassesta tiepido**;
  - la ricerca evidenzia senza toccare il layout;
  - `visibleNodeIds` sparisce insieme al suo test, nel commit 6 (F3-23).
- **Movimento ridotto** (F3-09). Un riavvio tiepido (alpha < 1, oppure
  ≥ 50% delle chiavi portate) **non** nasconde i nodi. Restano dove sono
  finché arriva il frame assestato, poi saltano lì. Solo un avvio a freddo
  mostra «Calcolo le posizioni…».

**Determinismo** (F3-10):
- gli adattatori emettono nodi in ordine di chiave e archi ordinati per
  (sorgente, destinazione);
- lo stesso input dà lo stesso `GraphViewModel`, e
  `GraphCanvasData.sameTopology` non vede differenze: zero riavvii a un
  ricaricamento uguale.

**Maschere** (F3-08):
- `highlighted` e le future maschere sono **immutabili per contratto**: chi
  le cambia ne alloca una nuova;
- un test vincola che una maschera nuova con contenuto diverso ridipinga e
  ricostruisca la semantica.

**Impostazioni prima del layout** (F3-05): la schermata costruisce il canvas
solo dopo che le impostazioni sono caricate (§6.6). Un'apertura = un layout.

**Tipi nuovi** (`lib/core/widgets/graph/`):

```dart
/// What a graph view shows: one node per stable key, styles, edges and the
/// optional columns the LOD, the display and accessibility need.
@immutable
class GraphViewModel {
  final List<String> keys;          // ordine = ordine del canvas (contratto)
  final List<String> labels;
  final List<String>? semanticLabels;   // UX-12, commit 6
  final Uint8List styles;            // indice in palette (≤ 256 stili)
  final List<GraphNodeStyle> palette;
  final Int32List edgeSources, edgeTargets;   // ordinati
  final Uint8List? edgeDirected;     // bit 1: freccia sul target · bit 2: sul source (commit 14)
  final Uint8List? edgeWeightClass;  // 0..3, spessore (commit 14)
  final Uint8List? sizeClasses;      // sostituisce la classe dal grado (commit 19)
  final Int32List? rank;             // ordine delle etichette, più alto prima (commit 19)
  final Uint8List? labelPinned;      // etichetta che ignora la soglia (commit 19)
}

/// Positions for [newKeys], given the last layout of [oldKeys]. Runs inside
/// KeyedGraphCanvas, so positions never leave the widget.
typedef GraphCarry = Float32List Function(
    List<String> oldKeys, Float32List oldPositions, List<String> newKeys);
```

**`KeyedGraphCanvas`** (`keyed_graph_canvas.dart`) è lo state di
`_GraphConstellationState` estratto e generalizzato (F3-06):
- tiene una memoria `chiave → Offset` (tetto 20.000) e il layout corrente
  (chiavi e posizioni);
- a ogni modello nuovo con chiavi diverse:
  1. se il chiamante passa un `carry`, usa quello (cartelle aperte e chiuse,
     §4.2);
  2. altrimenti il carry per chiave di default;
  3. poi la memoria riempie i NaN che restano;
  4. un `seed` esplicito vince sempre sulla memoria;
- costruisce `GraphCanvasData` e inoltra `hidden`, `highlighted`, `display`,
  `layoutParams`, `nodeActions`, `viewInsets` e `controller`.

`GraphConstellation` diventa un adattatore,
`KnowledgeGraph → MemoryGraphModel → GraphViewModel → KeyedGraphCanvas`,
con la stessa API pubblica (tranne `visibleNodeIds`, che il commit 6
toglie).

---

## 4. Il grafo del codice (F3b)

### 4.1 `SourceGraph`: i sorgenti letti in app (commit 17)

`lib/core/graph/source_graph.dart` contiene il modello e le funzioni pure;
`source_graph_scanner.dart` fa la camminata e l'`Isolate.run`.

```dart
enum SourceKind { code, test, doc }

class SourceGraph {
  static Future<SourceGraph> scan(String projectRoot, {int maxFiles = 5000});
  final String root;
  final List<String> files;        // path relativi, ordinati
  SourceKind kindOf(int file);
  final List<String> folders;      // dirname distinti, ordinati
  int folderOf(int file);
  final Int32List arcs;            // coppie (importatore, importato), ordinate, senza doppioni
  final List<String> libraries;    // 'dart:io', 'flutter_riverpod', … ordinate
  Int32List librariesOf(int file);
  final bool truncated;            // > maxFiles
  final int unresolvedImports;     // URI interni senza file
  final String fingerprint;        // hash di files + arcs + librerie: uguaglianza e memo
  Map<String, Object?> toJson();   // per le fixture
  static SourceGraph fromJson(Map<String, Object?> json);
}

List<({String directive, String uri})> parseDartDirectives(String source);
SourceKind classifySourcePath(String relativePath);
```

**Camminata.**
- `followLinks: false`.
- Si saltano le cartelle che iniziano con `.` e `build`, `node_modules`,
  `Pods`, `ephemeral`, `graphify-out`, `DerivedData`, `__pycache__`.
- Una cartella che non si legge si salta.
- Dopo `maxFiles`, in ordine di path, si ferma: `truncated` e la striscia
  di §2.7.

**File tenuti.**
- Le estensioni delle toolchain di `project_kind.dart` (Dart, Python, Go,
  Rust, Java/Kotlin, JS/TS, C/C++, ASM, shell, Swift) e i `.md`.
- `test`: sotto `test/`, `tests/`, `integration_test/`, `__tests__/`,
  oppure con `_test.`, `.test.`, `.spec.` o il prefisso `test_` nel nome.
- `doc`: i `.md`.
- `code`: tutto il resto.

**Direttive Dart.**
- `^\s*(import|export|part)\s+['"]([^'"]+)['"]` multilinea, sui file fino a
  1 MB. `part of` non corrisponde, perché dopo `part` viene `of` e non una
  virgoletta.
- Dell'import condizionale si prende il primo URI.
- `dart:x` → libreria `dart:x`.
- `package:<altro>/…` → libreria `<altro>`.
- `package:<questo>/…` e i relativi passano da `resolveDartImport`. Se il
  file esiste nasce l'arco, altrimenti si conta in `unresolvedImports`.
  **Mai indovinare**, come dice `dart_import_resolver.dart`.
- Gli altri linguaggi danno file e cartelle, senza archi: §2.7.

**Budget.** ≤ 250 ms in isolate per 1.000 file. Misurato: 94 ms per 847 file
e 173 ms per 889, in JIT.

**Provider e ricaricamento.**
- `projectSourceGraphProvider(path)` è un `FutureProvider.family`, accanto
  a `projectCodeGraphProvider`.
- `_refreshProject` lo invalida come fa con l'altro (una riga in
  `project_detail_screen.dart`).
- Le schermate usano `valueOrNull` durante il ricaricamento, e il modello
  è memoizzato su `fingerprint`.

### 4.2 `CodeGraphView`: livelli per percorso (commit 19)

`lib/core/graph/code_graph_view.dart`, Dart puro.

```dart
enum CodeLevel { folders, files }

@immutable
class CodeViewState {
  final CodeLevel level;
  final List<String> openFolders;    // in ordine di apertura (per l'LRU)
  final Set<String> closedFolders;   // nel livello File
  final List<String> symbolFiles;    // file che mostrano i simboli
}

class CodeGraphView {
  static CodeGraphView build(SourceGraph source, CodeViewState state, {
      Uint8List? excludedFiles, bool libraries = false,
      GraphifyGraph? symbols, int folderBudget = 400});
  int get unitCount;
  List<String> get keys;      // 'dir:<path>' | 'file:<path>' | 'lib:<nome>' | 'sym:<id graphify>'
  CodeUnitKind kindOf(int unit);
  String labelOf(int unit);
  String semanticLabelOf(int unit);
  int cardinalityOf(int unit);          // file per una cartella, 1 altrimenti
  Int32List get edgeSources, edgeTargets, edgeWeights;
  Uint8List get edgeDirected;           // bit 1 = a→b, bit 2 = b→a
  Uint8List get sizeClasses; Int32List get rank; Uint8List get labelPinned;
  int unitOfFile(int file);             // −1 se escluso
  int get folderDepth;                  // profondità adattiva usata
}

GraphCarry codeCarry(CodeGraphView from, CodeGraphView to);
List<String> fitOpenings(List<String> openFolders, Map<String, int> sizes,
    {int cap = 2000, required int baseUnits});   // aperture da richiudere (LRU)
```

**Unità.**
- Livello **Cartelle**: una bolla per cartella; quelle in `openFolders`
  diventano i loro file.
- Livello **File**: un nodo per file; quelli delle cartelle in
  `closedFolders` tornano bolla.
- Il livello iniziale è File con ≤ 150 file di codice visibili, altrimenti
  Cartelle (§2.3).
- **Profondità adattiva** (UX-15, F3-10): la cartella di un file è il suo
  `dirname`, troncato alla profondità *d* più grande per cui le cartelle
  distinte visibili sono ≤ `folderBudget` (400). Su tutti i progetti
  misurati *d* è la profondità piena (al massimo 148 cartelle).
- **Librerie** (interruttore «Librerie»): un nodo per libreria, con archi
  dai file, o dalle loro cartelle chiuse, che la importano. Solo `dart:` e i
  pacchetti esterni. Le «reference» non risolte e il rumore regex di
  graphify **non entrano mai** (UX-16).
- **Simboli**: per ogni file in `symbolFiles` che graphify conosce.
  - Sono i nodi con quel `source_file`, tranne il nodo-file: al massimo
    120 per grado; il resto è «+N simboli» nella barra d'info.
  - Prendono gli archi fra di loro e verso il file, più gli archi verso
    nodi di altri file, attribuiti all'unità che contiene quel file. Tutti
    senza verso.
  - Gli estremi senza `source_file` si scartano.

**Archi.**
- Ogni arco file→file con estremi visibili in unità diverse aggiunge +1
  alla coppia di unità non ordinata e accende il bit del suo verso.
- Spessore per classe di peso: 1 → 0, 2–3 → 1, 4–9 → 2, ≥ 10 → 3.
- Fra cartelle il verso ha senso: le frecce dicono «questa cartella importa
  quella» (F3-01).

**Nomi** (UX-05): il **suffisso di path più corto che resta unico** fra le
unità visibili dello stesso tipo.
- File: si parte dal basename (`main.dart`; `models/automation.dart` e
  `widgets/automation.dart` se il basename si ripete).
- Cartelle: si parte da due segmenti (`ai_assistant/services`).
- Ellissi **in mezzo** a 28 caratteri, che tiene intero l'ultimo segmento.
- Librerie: `dart:io`, `flutter_riverpod`.
- Simboli: la prima riga dell'etichetta graphify, al massimo 48 caratteri.
- Nessun nome dipende dai filtri della query: la query guarda i path
  completi, quindi non c'è circolarità (F3-03).

**Grandezza e rango.**

| Unità | Classe di grandezza | Rango delle etichette |
|---|---|---|
| Cartella | file contenuti: 1 · 2–3 · 4–9 · 10–29 · ≥ 30 | file × 1000 + import |
| File | import entranti + uscenti: 0–1 · 2–4 · 5–14 · 15–39 · ≥ 40 | import |
| Libreria | file che la importano, stesse classi del file | importatori |
| Simbolo | grado graphify, stesse classi del file | grado |

- `labelPinned` va alle **12 unità di rango più alto**, qualunque sia lo
  schermo.
- Le etichette semantiche sono in italiano (§2.6).

**Carry** (`codeCarry`, passato a `KeyedGraphCanvas`, F3-06):
- le chiavi comuni restano esatte;
- il *k*-esimo file (in ordine di rango) di una cartella appena aperta nasce
  in `centro + 6·√(k + 0,5)·(cos kφ, sin kφ)`, con φ l'angolo aureo;
- una cartella appena chiusa nasce nel baricentro dei suoi file;
- i simboli sbocciano attorno al loro file.

**Tetto.**
- Al massimo **2.000** unità.
- Un'apertura che lo supera richiude prima le più vecchie (`fitOpenings`,
  LRU), con lo snackbar «Ho richiuso X per restare sotto i 2.000 nodi».
- Il livello File con più di 2.000 file è disabilitato, con il motivo nel
  tooltip.

**Striscia delle aperture.** «Aperte: …» elenca le cartelle aperte
(livello Cartelle) o chiuse (livello File) e i file con i simboli, ognuno
con ✕. «Azzera» torna al livello di partenza.

**Fuori.** Il semantic zoom (aperture guidate dallo zoom) e le cartelle
annidate che si chiudono in una cartella madre: §11.

### 4.3 I simboli di graphify (commit 24)

- graphify, se c'è, si legge come oggi (`projectCodeGraphProvider`,
  nell'isolate del loader) e serve **solo** ai simboli.
- La freschezza resta `CodeGraphFreshness`. Il badge passa dalla card della
  mappa all'intestazione della schermata del codice («simboli: aggiornati /
  di N commit fa / assenti / illeggibili»).
- «Mostra i simboli» esiste solo per i file che graphify conosce. Se graphify
  è più vecchio del file, la barra d'info lo dice.
- **Ricerca dei simboli** (UX-07):
  - la ricerca valuta anche i simboli di **tutti** i file, non solo quelli
    mostrati;
  - raggiungere un simbolo con ‹ › o Invio apre la cartella e mostra i
    simboli del file, poi lo seleziona e lo centra;
  - la striscia delle aperture registra il passaggio.

### 4.4 Runner e budget

**Runner** (commit 20, F3-18):
- la regola pura `layoutRunnerKindFor(current, nodeCount)` va nell'isolate
  sopra i 500 nodi e torna inline solo sotto i 400 (isteresi);
- `GraphCanvas._restart` cambia runner quando la regola lo dice e chiude il
  vecchio;
- le factory dei test creano un fake **nuovo** a ogni chiamata e tengono la
  lista di quelli creati.

| Passo | Budget | Riferimento |
|---|---|---|
| `SourceGraph.scan` | ≤ 250 ms in isolate per 1.000 file | 94 / 173 ms in JIT (§1.3) |
| `CodeGraphView.build` | ≤ 5 ms per 1.000 file | — |
| `codeCarry` | ≤ 2 ms | — |
| Assestamento della panoramica per cartelle | ≤ 300 ms | 88 unità, 300 tick in 18 ms |
| Pan e zoom: livello File di BrainiacPlus (427) e con 6 cartelle aperte | ≥ 55 fps, `over_16ms` ≤ 3 (mediana di 3 run) | F2 sul grafo intero: 60,1 fps |
| Frame dell'apertura (dal tap al primo frame) | nessuno > 33 ms | — |
| Spostamento mediano delle unità **non** aperte dopo un'apertura, a layout assestato | ≤ 1 `linkDistance` (F3-06) | Se non regge: pin delle unità vecchie per i primi 60 tick, oppure alpha 0,1. Si decide sul numero |

`tool/graph_lod_stats.dart` stampa scansione, livelli, nomi (lunghezza
massima, troncati, quota di test e documenti con i default = 0) e lo
spostamento. Gira su BrainiacPlus, bp, lumenbistro e verdeurbano.

`tool/graph_canvas_bench.dart` guadagna `--dart-define=MODE=lod`:
- costruisce `CodeGraphView` dal `SourceGraph` del repo;
- misura l'assestamento e lo sweep della F2 sul livello Cartelle e sul
  livello File;
- apre le 6 cartelle più grandi, una al secondo (fase `expand`).

---

## 5. Vicinato (grafo locale)

`lib/core/graph/graph_topology.dart` e `lib/core/graph/local_graph.dart`
(commit 11), Dart puro:

```dart
class GraphTopology {
  GraphTopology(int nodeCount, Int32List sources, Int32List targets, Uint8List directedBits);
  int get nodeCount;
  Int32List incidentEdges(int node);    // CSR degli id d'arco incidenti
  int otherEnd(int edge, int node);
  bool forwardFrom(int edge, int node); // l'arco esce da [node] nel suo verso
  bool backwardInto(int edge, int node);
}

class LocalGraphRequest {
  const LocalGraphRequest({required this.roots, this.depth = 1,
      this.incoming = true, this.outgoing = true, this.neighbourLinks = true,
      this.extra = 0, this.excluded});
  final Int32List roots;                // una cartella = i suoi file
  final int depth;                      // 1..3
  final bool incoming, outgoing, neighbourLinks;
  final int extra;                      // «Mostra altri»: +150 per clic, tetto 2.000
  final Uint8List? excluded;
}
class LocalGraphResult {
  final Int32List nodes, depthOf;       // ordine BFS, radici prima
  final Int32List edges;                // id d'arco fra nodi tenuti
  final int reached;                    // Y: raggiunti entro la profondità
}
LocalGraphResult localGraph(GraphTopology t, LocalGraphRequest r,
    {required int Function(int a, int b) byRank});
```

- **Attraversamento.**
  - Un arco con verso si percorre se `outgoing` e si esce da lui nel suo
    verso, oppure se `incoming` e ci si entra.
  - Un arco senza verso (i simboli) si percorre con almeno uno dei due.
  - Tutti e due spenti: restano le radici, come in Obsidian.
- **Conteggio esatto.** La BFS esplora **tutto** fino alla profondità e
  conta `reached`. Sui grafi dei file e della memoria costa O(archi).
- **Tetto per profondità** (UX-06):
  - 60 nodi a profondità 1, 250 a 2, 600 a 3, più `extra`;
  - si tengono livello per livello, in ordine di rango, finché c'è posto;
  - la striscia dice «mostrati X di Y» e «Mostra altri» compare se X < Y.
- **Rango.**
  - Memoria: prima le run per `startedAt` decrescente, poi il grado, poi
    l'id.
  - Codice: prima i file di codice, poi le librerie, poi il grado d'import,
    poi il path.
- **Tra vicini.** Acceso: tutti gli archi fra i nodi tenuti. Spento: solo
  quelli fra il livello *d* e *d + 1*.
- **Su che grafo.**
  - Memoria: il `KnowledgeGraph` filtrato. Tutti gli archi hanno un verso:
    Entranti da un file = le run che l'hanno scritto.
  - Codice: il grafo **dei file** (più le librerie, se «Librerie» è
    acceso). Entranti = chi importa, Uscenti = cosa importa.
  - Il Vicinato di una cartella parte dai suoi file. Quello di un simbolo
    parte dal suo file, e la barra lo dice.
  - Senza archi con un verso (non Dart), Entranti e Uscenti sono
    disabilitati con il motivo.
- **Mappa del codice a profondità 2**: stessa funzione, `neighbourLinks:
  false`, tetto 40, `hidden = reached − X`.
- **Ingresso.**
  - «Vicinato» nella barra d'info, nel menu e nel dettaglio della run.
  - Il selettore in alto («Tutto | Vicinato», nel codice «Cartelle | File |
    Vicinato») usa il nodo selezionato. Senza selezione è disabilitato, con
    il tooltip «Seleziona un nodo, poi Vicinato» (UX-13).

---

## 6. Query, filtri, gruppi, ricerca

### 6.1 Grammatica (`lib/core/graph/graph_query.dart`, commit 7)

```
query  = and { "OR" and } ;              (* "OR" maiuscolo e isolato; "or" è testo *)
and    = unary { unary } ;               (* giustapposizione = AND *)
unary  = [ "-" ] term ;                  (* "-" attaccato al termine; "-" isolato è testo *)
term   = field ":" fvalue | text ;       (* field solo se è un campo NOTO di questo grafo *)
fvalue = quoted | bare | "*" ;           (* "*" = il nodo ha il campo, con un valore qualsiasi *)
text   = quoted | bare ;
quoted = '"' { char | '\"' } '"' ;
bare   = 1+ caratteri che non sono spazio né '"' ;
```

- **Campi noti soltanto** (F3-02). Un `x:y` dove `x` non è un campo di
  questo grafo è **testo**: `dart:io`, `package:flutter`, `fix: build`.
  `path:/home/x/` è il campo `path` con valore `/home/x/`.
- **Niente parentesi e niente regex** in F3 (UX-21): poco uso nei gruppi,
  molto lavoro di parser e di messaggi. Sono in §11.
- **Errori**, con offset:
  - virgolette non chiuse;
  - valore vuoto (`path:`);
  - `OR` all'inizio, alla fine o doppio.
- **Cosa fa un errore.**
  - In «Filtra» si tiene **l'ultimo filtro valido** e il messaggio compare
    sotto il campo, in `HudTheme.danger`.
  - Un gruppo in errore si salta e non va in legenda.
  - Una ricerca in errore non evidenzia nulla.
  - Una query in errore **non si salva** (UX-08, F3-04).
- **Suggerimenti** (UX-13). Al focus, sotto il campo, compare una lista di
  campi ed esempi presi da `QueryableGraph.fields`:
  - memoria: `type:compito`, `outcome:fallita`, `-outcome:*` («run senza
    dati»), `relation:scritto`, `path:lib/`;
  - codice: `path:lib/core/`, `ext:dart`, `type:test`, `type:libreria`,
    `file:controller`.

  Un tap inserisce il testo nel campo.

### 6.2 Campi e semantica

Tutto è senza distinzione fra maiuscole e minuscole.
- **Sottostringa** per i campi di testo.
- **Uguaglianza** per i campi a insieme chiuso: `verdict:passed` non prende
  `passedWithConditions`.
- Un nodo senza il campo non corrisponde, e `-campo:x` lo prende.
  `campo:*` prende chi ha il campo.
- I path passano `\` → `/` e perdono un `./` iniziale.

| Campo | Memoria | Codice | Confronto |
|---|---|---|---|
| *testo* | etichetta o `props['path']` | nome, path relativo o etichetta del simbolo | sottostringa |
| `path:` | `props['path']` | path della cartella, del file o del file del simbolo | sottostringa |
| `file:` | basename del path | basename | sottostringa |
| `ext:` | — | estensione senza punto (`dart`, `py`) | uguaglianza |
| `label:` | etichetta | etichetta | sottostringa |
| `type:` (alias `tag:`) | `task file config command agent project note unknown`, alias `compito comando configurazione progetto nota agente` | `folder file library symbol code test doc`, alias `cartella libreria simbolo codice documento`. Un file è insieme `file` e `code`, `test` o `doc` | uguaglianza |
| `relation:` | arco incidente con quella relazione: `wrote ran partOf imports produced relatedTo`, alias `scritto eseguito partedi importa` | `imports` (file con archi), più le relazioni graphify sui simboli | uguaglianza |
| `outcome:` | `completed stopped failed cancelled interrupted`, alias `completata fermata fallita annullata interrotta` | — | uguaglianza |
| `verdict:` | `passed passedWithConditions blocked failed`, alias `superata conriserva "con riserva" bloccata fallita` | — | uguaglianza |

- Un valore sconosciuto per un campo a insieme chiuso non è un errore: la
  query non prende nulla.
- Un campo di un altro grafo è testo, per la regola dei campi noti.

```dart
abstract interface class QueryableGraph {
  int get nodeCount;
  Set<String> get fields;                         // campi noti, minuscoli
  String lowerTextOf(int node);                   // per il testo nudo
  String? lowerFieldOf(int node, String field);   // path, file, ext, label, outcome, verdict
  bool hasType(int node, String type);
  int relationMaskOf(int node);
  int relationBit(String relation);               // −1 se sconosciuta
}
Uint8List evaluate(GraphQuery q, QueryableGraph g);   // 1 = corrisponde
```

**Adattatori.**
- Memoria: `memory_graph_query.dart` (commit 7).
- Codice: in `code_graph_model.dart` (commit 23), con nodi per cartelle,
  file, librerie e, se c'è graphify, simboli.
- Etichette, path e maschere delle relazioni minuscole si calcolano una
  volta per grafo.

**Budget.** Una query su 11k nodi ≤ 5 ms; 12 gruppi ≤ 30 ms. La ricerca
attende 150 ms di debounce; «Filtra» la regola di §2.5.

### 6.3 Filtri

- Si applicano **sul grafo sorgente**, prima dell'ambito, e danno una
  maschera `excluded`.
- **«Filtra»**: esclude chi non corrisponde.
- **«Orfani» spento**: esclude i nodi senza archi verso nodi non esclusi.
  Si calcola dopo gli altri filtri, come in Obsidian.
- **«Test», «Documenti»** (solo codice, spenti di default): escludono i
  file di quel tipo. Una cartella senza file visibili sparisce.
- **«Librerie»** (solo codice, spento di default): §4.2.
- **Filtri che tolgono tutto**: lo stato di §2.7 e il chip «N filtri
  attivi · Azzera».

### 6.4 Gruppi

- `GraphGroup {String query; int argb; bool enabled}`, al massimo 12.
  **Vince il primo** che corrisponde. Si riordinano dal menu ⋯ (Su, Giù);
  il trascinamento è in §11.
- **Il resto diventa neutro** (UX-03, F3-12). Con almeno un gruppo valido
  e acceso:
  - i nodi che non corrispondono si dipingono in `GraphNodeStyle.neutral`
    ad alpha 0,55 (#7976A0 sullo sfondo: 3,74:1), con il glifo del tipo;
  - il gruppo porta il colore e il glifo porta il tipo, come in Obsidian;
  - senza gruppi restano i colori per tipo di oggi.
- **Colori**, dai token HUD (UX-18):

  | # | Token | Valore | Contrasto su background | Contrasto su panel |
  |---|---|---|---|---|
  | 1 | `danger` | #EF4444 | 4,25 | 3,77 |
  | 2 | `accentGlow` | #FB923C | 7,06 | 6,27 |
  | 3 | `amber` | #F59E0B | 7,44 | 6,61 |
  | 4 | `ok` | #4ADE80 | 9,17 | 8,15 |
  | 5 | `indigo` | #6366F1 | 3,58 | 3,18 |
  | 6 | **`violetSoft`** (nuovo, il `violet` del brand schiarito: il violet #7C3AED fa 2,81:1) | #A78BFA | 5,87 | 5,22 |

  - Niente ciano.
  - Un esadecimale libero `#RRGGBB` si accetta. Sotto 3:1 compare l'icona
    `warning`, con il tooltip «Poco contrasto sullo sfondo».
- **Test della palette.**
  - Ogni preset ≥ 3:1 su `background` e su `panel`.
  - ΔE76 a coppie ≥ 15 (la coppia più vicina è accentGlow–amber, 18,1).
  - Ogni preset con ΔE ≥ 35 dal neutro attenuato (il più vicino è
    violetSoft, 40,4).
- **Stili.** Lo stile di un nodo è (colore del gruppo, oppure neutro, oppure
  colore del tipo) × (glifo del tipo). La palette del `GraphViewModel` è
  l'insieme delle coppie distinte: al massimo 13 tipi × 14 colori, sotto i
  256.
- **Bolle.** Una cartella prende il gruppo della **maggioranza** dei suoi
  file visibili; a parità vince l'ordine dei gruppi. Una cartella è un
  posto, non un file, e «Per area» è fatto di cartelle: la maggioranza è
  esatta e costa O(file).
- **Stili base del codice** (`GraphNodeStyle.code(kind)`):

  | Tipo | Colore | Glifo |
  |---|---|---|
  | Cartella | `accentGlow` | `folder` |
  | File di codice | `ok` | `fileCode` |
  | Test | `indigo` | `flaskConical` |
  | Documento | `neutral` | `stickyNote` |
  | Libreria | `neutral` | `library` |
  | Simbolo | `indigo` | `braces` |

- **Legenda.** Prima i tipi presenti, con il conteggio, poi i gruppi
  validi: pallino e nome del preset, oppure la query accorciata a 24
  caratteri. Un tap su un gruppo lo accende e lo spegne (`enabled`).

### 6.5 Ricerca: evidenzia e attenua

- Il campo in alto produce una maschera `highlighted` **sulla vista**, con
  150 ms di debounce. Nel codice un'unità è evidenziata se un suo membro
  corrisponde: una cartella chiusa per i suoi file, un file per i suoi
  simboli.
- **Pittura** (commit 6):
  - i nodi non evidenziati sono `neutral` ad alpha 0,25, una
    `drawRawPoints` per classe di grandezza: **niente glifo, niente disco
    interno, niente etichetta** (F3-15);
  - gli archi che non toccano un evidenziato usano `_edgeDimPaint`;
  - gli evidenziati restano nei loro colori ed entrano nella precedenza
    delle etichette di §8.2: **ignorano la soglia di dissolvenza**, con
    tetto 200 e regola di non sovrapposizione (UX-04).
- **Semantica.** I nodi attenuati restano nell'albero, con il valore «non
  corrisponde alla ricerca»; gli evidenziati con «corrisponde alla ricerca».
  Il contatore è una `liveRegion` (UX-12).
- **Contatore e navigazione.**
  - «N risultati» conta i **nodi** del grafo sorgente. Nel codice aggiunge
    «· K in cartelle chiuse» quando ce ne sono.
  - ‹ ›, Invio e Maiusc+Invio scorrono le corrispondenze in ordine di
    rango.
  - Raggiungerne una dentro una cartella chiusa **la apre**; un simbolo
    mostra i simboli del suo file (§4.3). Poi la seleziona e chiama
    `centreOn(node, minScale: fadeEnd effettivo)`, cioè la soglia **dopo**
    lo spostamento di «Soglia del testo» (F3-15).
- **Precedenza.** Con l'hover attivo (§7.2) vince l'hover; senza, la
  ricerca.
- **Cambio di comportamento dichiarato.** Oggi la ricerca nasconde, e
  `knowledge_graph_interaction_test.dart:49-69` lo vincola. Il commit 6
  cambia le attese, e il messaggio di commit spiega perché: nascondere
  toglieva il contesto; togliere ora lo fa «Filtra», nel pannello, dal
  commit 9.

### 6.6 Persistenza (commit 8)

**Dove** (F3-05):

| Grafo | Store | Chiave o file |
|---|---|---|
| Memoria | `shared_preferences` | `graph_view.memory.v1` |
| Codice | per progetto, accanto a `workspace.json` | `<progetto>/.brainiac/graph.json` |

Un filtro scritto su BrainiacPlus non segue l'utente negli altri progetti,
come in Obsidian, dove `.obsidian/graph.json` è per vault.

```json
{
  "v": 1,
  "panelOpen": false,
  "filters": { "query": "", "orphans": true, "tests": false, "docs": false, "libraries": false },
  "groups":  [ { "query": "outcome:failed OR outcome:interrupted", "color": "#EF4444", "enabled": true } ],
  "display": { "arrows": true, "textFade": 0.0, "nodeSize": 1.0, "linkThickness": 1.0 },
  "forces":  { "center": 0.05, "repel": 30, "linkStrength": null, "linkDistance": 30 },
  "local":   { "depth": 1, "incoming": true, "outgoing": true, "neighbourLinks": true },
  "codeMap": { "depth": 1 }
}
```

- **Modello.** `GraphViewSettings` è puro, in
  `lib/core/graph/graph_view_settings.dart`: `toJson`, `fromJson`,
  `copyWith`, `==`. I default dipendono dallo scope: il codice parte con il
  preset calcolato «Per area» (§2.5).
- **Lettura tollerante.**
  - Ogni sezione si legge da sola; una che manca o non si legge prende i
    default.
  - I numeri si bloccano negli intervalli di §2.5; `codeMap.depth` 1–2.
  - I gruppi con un colore illeggibile cadono; oltre 12 si taglia.
  - Una query di filtro non valida torna vuota.
  - Una `v` diversa da 1 riparte dai default.
  - Nella memoria si ignorano `tests`, `docs`, `libraries` e `codeMap`.
- **Provider.**
  - `graphViewSettingsProvider` è un
    `AsyncNotifierProvider.family<…, GraphViewSettings, GraphSettingsScope>`,
    con `GraphSettingsScope.memory()` e `.code(projectPath)`.
  - La schermata mostra il canvas **solo** quando il valore è pronto:
    un'apertura, un layout.
  - `update(next)` cambia lo stato subito e salva dopo 300 ms di debounce.
  - `flush()` lo chiamano la schermata nel suo `dispose` e l'app quando
    passa in pausa. Non si conta sul dispose di un provider family che non
    è autoDispose (F3-05c).
- **Non si salvano**: la ricerca in alto e l'esplorazione (che ha il suo
  provider di sessione, §2.3).

---

## 7. Display, hover, forze

### 7.1 Display (commit 14)

`GraphDisplay {bool arrows; double textFade; double nodeSize; double
linkThickness}` è un valore immutabile con `==`, parametro di `GraphCanvas`.
Quando cambia, ridipinge senza toccare il layout.

- **Soglia del testo, relativa al fit** (UX-04).
  - La scena ricorda `fitScale`, la scala dell'ultimo fit automatico della
    topologia corrente.
  - `fadeEnd = min(labelFadeEnd, fitScale) · 2^textFade` e
    `fadeStart = fadeEnd · labelFadeStart / labelFadeEnd`.
  - Al primo fit le etichette sono **piene su ogni schermo**, e il numero lo
    decidono la non sovrapposizione e il tetto. Zoomando sotto il fit
    sfumano.
  - Le costanti statiche restano come default (i test le usano), e
    `labelOpacity(scale, {double fadeEnd = labelFadeEnd})` prende la soglia.
- **Dimensione dei nodi.** È un moltiplicatore dentro `screenRadius`. Lo
  usano pittura, hit-test, culling, `_spread` **e il raggio del fit**
  (F3-15).
- **Spessore dei collegamenti.**
  - Gli archi si scrivono in regioni per classe di peso: al massimo 4
    `drawRawPoints(lines)`, con larghezze `[1, 1,6, 2,4, 3,4] × spessore`.
  - Più gli archi evidenziati, come oggi.
- **Frecce.**
  - Solo dove `edgeDirected` ha un bit acceso; con tutti e due i bit, una
    punta per estremo.
  - Due segmenti a «V» accodati nello stesso buffer dell'arco: nessuna
    chiamata in più.
  - La punta sta sul bordo del nodo (raggio a schermo + 1,5 px), con ali di
    6 px × spessore a ±25°.
  - Si disegnano solo se l'arco sullo schermo è più lungo di 3 ali.
    `_edgeBuf` cresce a 12·m float.
  - Nella memoria tutti gli archi hanno un verso; nel codice gli import e
    le librerie.

### 7.2 Hover sul vicinato a 1 hop (commit 15)

- **Sosta.** La maschera di fuoco (h e `adjacency(h)`, la CSR derivata di
  `GraphCanvasData`) si accende dopo **120 ms** fermi sullo stesso nodo e
  sfuma in 150 ms. Non si accende durante il pan o il trascinamento. Con il
  movimento ridotto è immediata e senza sfumatura (UX-19).
- **Pittura.** Quella attenuata della ricerca (§6.5); gli archi di h
  evidenziati, come oggi.
- **Etichette.** Quelle di h, e dei vicini **al massimo 30**, per rango.
  Usano la variante già in cache più vicina e contano nel budget di §8.1
  (F3-13).
- **Costo.** La maschera si ricalcola solo quando cambia il nodo che ha
  completato la sosta. Un hub da 226 vicini costa 226 scritture.

### 7.3 Forze dal vivo (commit 16)

- `ForceLayoutParams` guadagna `==` e `hashCode`.
- **`ForceLayout.updateParams(next)`**:
  - `params` smette di essere `final`;
  - ricalcola le rigidità con i gradi dell'init;
  - lascia stare posizioni, velocità, pin e `alpha`.
- **`LayoutRunner.setParams(params, {double alpha = 0.3, bool paced =
  true})`**:
  - è un comando nuovo, `_cmdParams`, nell'isolate e nel `_LayoutLoop`;
  - porta `alpha` a `max(alpha, 0,3)`: è il `alpha(0.3).restart()` di d3;
  - lo implementano tutti e due i runner **e `FakeLayoutRunner`**, nello
    stesso commit.
- `GraphCanvas.didUpdateWidget` chiama `setParams` quando `layoutParams`
  cambia, mai con parametri uguali.
- **Cursori.**
  - «Forza centrale» → `gravity`.
  - «Repulsione» r → `chargeStrength = −r`.
  - «Forza dei collegamenti» → `linkStrength`; «Automatica» = `null`.
  - «Distanza dei collegamenti» → `linkDistance`.
  - Il canvas riceve i parametri con 100 ms di debounce. «Reimposta» torna
    a `ForceLayoutParams()`.

---

## 8. Etichette, fit e tastiera: i residui della F2 (PR 3.0) e le regole comuni

### 8.1 Un tetto ai layout di testo per frame (commit 1)

**Causa probabile.** Quando lo zoom passa uno dei 4 scalini della
dissolvenza, fino a 200 etichette chiedono una variante nuova nello stesso
frame (`graph_scene.dart:820-859`).

**Design.**
- `GraphScene.labelLayoutBudget`, default **24** per paint: un campo
  statico non `const`, così il bench lo cambia. Contatori
  `_layoutsThisPaint` e `lastLabelLayouts`.
- **Contano nel budget** tutte le etichette, comprese quelle della ricerca,
  dei vicini dell'hover e delle fissate (F3-13). **Esenti**: il selezionato,
  il nodo sotto il mouse e le misure di `_spread`.
- **A budget esaurito:**
  1. si usa la variante già in cache più vicina per lo stesso nodo;
  2. altrimenti l'etichetta salta il frame e si registra **una sola**
     `addPostFrameCallback` di repaint.
- **Taratura.** Un micro-bench all'avvio del bench stampa
  `label_layout_us`. Il tetto vale `floor(2 ms / label_layout_us)` in
  [8, 48], scritto nel codice con la misura nel commento.

**Misura** (`tool/graph_canvas_bench.dart`):
- fase nuova **`fade`**, 5 s di zoom fra 0,45 e 0,9 su un fuoco fisso;
- nella riga JSON `label_layout_us` e `label_layouts_per_frame
  {avg,p99,max}`;
- A/B a tre vie, in `--profile`, Skia, 2088×1625: `LABEL_BUDGET=0` (oggi),
  il default, e il default con **2** passi di dissolvenza invece di 4
  (`LABEL_FADE_STEPS=2`, F3-13).

**Gate.**
- Il gate deterministico è **`label_layouts_per_frame.max` ≤ tetto**.
- `fade.over_16ms` e `sweep.over_16ms` si riportano come **mediane di 3
  run** (F2 ne aveva 9 su ~600: rumore). Si tiene la variante più
  economica che passa `sweep.over_16ms` ≤ 3.
- Se il run senza tetto non mostra il picco, l'ipotesi è falsa: si scrive
  nell'«Esito» e si guarda `raster_ms`.

### 8.2 Precedenza delle etichette (tabella unica, F3-16)

`_select` costruisce i candidati in quest'ordine. Il test a tabella
`graph_label_policy_test.dart` nasce al commit 1, ogni commit che aggiunge
una riga ce la mette, e nessuno lo rompe.

| # | Candidato | Soglia di dissolvenza | Tetto 200 | Budget layout | Collisioni | Dal commit |
|---|---|---|---|---|---|---|
| 1 | Selezionato | ignora | conta | esente | vince | F2 |
| 2 | Sotto il mouse | ignora | conta | esente | vince dopo 1 | F2 |
| 3 | Vicini dell'hover (dopo la sosta), ≤ 30 per rango | ignora | conta | conta | sì | 15 |
| 4 | Corrispondenze della ricerca | ignora | conta | conta | sì | 6 |
| 5 | Fissate (`labelPinned`, top 12 per rango) | ignora | conta | conta | sì | 19 |
| 6 | Le altre, per rango | **applica** | conta | conta | sì | F2 |

- Un nodo **attenuato** (fuori dalla ricerca o dal vicinato dell'hover) non
  ha mai un'etichetta, tranne le righe 1 e 2.
- Con l'hover attivo, le righe 4 e 5 valgono solo dentro il vicinato.

### 8.3 Il fit dei grafi piccoli e gli inset (commit 3)

**Sintomo** (F2). Nel pannello flottante (460×342 utili), una mappa da 14
nodi mostra 12 o 13 nomi.

**Causa.**
- `_spread` cerca la scala più grande in cui le scatole stanno nella vista,
  senza guardare le collisioni.
- `_paintLabels` sposta un'etichetta in collisione solo dentro la vista: a
  scala massima il grafo tocca i bordi, e l'etichetta cade.

**Design.**
- **`GraphCanvas.viewInsets`** (`EdgeInsets`, UX-10). Lo usano `fitTo`,
  `_spread`, `placeLabels` (nessuna etichetta dentro un inset) e la
  posizione di «Centra», che si alza sopra l'inset in basso. Le schermate
  passano i rettangoli di overlay: chip della mappa, pannello, barra d'info,
  striscia del Vicinato.
- **`placeLabels`.** Il piazzamento diventa una funzione pura,
  `placeLabels(centres, radii, sizes, focus, viewport, insets) → placed`,
  usata sia per dipingere sia nel fit.
- **Scala del fit.**
  - Per n ≤ 64, `fits(s)` chiede anche che tutte le etichette trovino
    posto.
  - Se nessuna scala ci riesce, vince quella con più etichette piazzate:
    12 scale scansionate, poi una bisezione attorno alla migliore.
- **Memo** (F3-14). Il risultato si ricorda per (versione delle posizioni,
  viewport, inset) e non si ricalcola a ogni paint. Il bench stampa il costo
  del fit per paint.

**Accettazione.**
- Dalla fixture `graph-200.json`, la mappa attorno a `ollama_service.dart`
  con 13 file e il nodo progetto, in 460×342, con l'overlay della mappa
  (120×32 in alto a destra) come inset: `lastLabelCount == 14`, e nessuna
  scatola di etichetta interseca l'overlay.
- Test di proprietà su 50 semi, 14 nodi, etichette di 20–32 caratteri:
  le etichette piazzate sono **pari al massimo fra le scale scansionate**.
  Il 14 su 14 si chiede solo alla fixture vera (F3-14).

### 8.4 Tastiera, focus e semantica del canvas (commit 2)

- **Focus.**
  - `GraphCanvas` avvolge l'area interattiva in un `Focus` e lo chiede al
    `pointerDown`.
  - Con il focus, un bordo di **2 px `HudTheme.accent` pieno** (5,13:1 sullo
    sfondo; quello da 1 px ad alpha 0,4 faceva 1,84:1, UX-12).
- **Tasti** (F3-20):
  - lo zoom si riconosce dal **carattere** di `KeyEvent.character`, `+`,
    `-` e `0`, con Maiusc o senza: su un layout US il `+` è Maiusc+=, su
    quello italiano ha il suo tasto;
  - anche `numpadAdd`, `numpadSubtract` e `numpad0`;
  - `+` ×1,25 e `-` ÷1,25 attorno al centro della vista; `0` = «Centra»;
  - frecce: pan di 64 px; con Maiusc, 256;
  - con Ctrl, Alt o Meta il canvas non gestisce niente: sono le scorciatoie
    dell'app;
  - Esc non lo prende.
- **Semantica.** Un `Semantics(container: true)` attorno al `CustomPaint`:
  - `label: 'Grafo, N nodi'`;
  - `value: 'zoom 120%'`, con `increasedValue` e `decreasedValue`;
  - `onIncrease` e `onDecrease`.

  Il valore viene da un `ValueNotifier<int>` della percentuale arrotondata,
  e si ricostruisce solo l'involucro.
- **API.** `GraphCanvasController.zoomBy(double)` e `centreOn(int node,
  {double? minScale})` nascono **qui**. Le usano la ricerca (6), le
  aperture (21) e il Vicinato (13). F3-11 lo chiedeva.

---

## 9. Commit, in ordine

Ogni commit è una PR micro-change. I test si scrivono **prima** (rossi),
poi il codice. Prima di dire «fatto», tre gate: `dart format lib test &&
flutter analyze && flutter test`. Coverage ≥ 80% sui file nuovi. Il
messaggio dice cosa e perché, in inglese. Niente push senza ok. I test di
schermata girano a **800×600 e a 1366×768**, e i campi hanno chiavi
(`graph.search`, `graph.filter`, `graph.group.<i>`; UX-20).

**Dipendenze.**
- 1, 2, 3, 4, 7, 11, 17 partono indipendenti.
- 5 dopo 4.
- 6 dopo 1, 2, 4.
- 8 dopo 7.
- 9 dopo 3, 5, 6, 8.
- 10 dopo 9.
- 12 dopo 6.
- 13 dopo 9, 11, 12.
- 14 dopo 1, 9.
- 15 dopo 6, 14.
- 16 dopo 9.
- 18 dopo 3, 8, 11, 17.
- 19 dopo 14, 17.
- 20 dopo 5.
- 21 dopo 12, 18, 19, 20.
- 22 dopo 21.
- 23 dopo 10, 21.
- 24 dopo 13, 23.
- 25 per ultimo.

**Stima.** Circa 8 giorni-persona. La F3a (1–16) esce per prima, ~4,5
giorni; la F3b (17–25) ~3,5.

### F3a — Memoria e infrastruttura comune

#### PR 3.0 — Residui della F2

**1 · `perf(graph): cap text layouts per frame so a fade step never stalls a frame`**
- **File**: `lib/core/widgets/graph/graph_scene.dart`,
  `lib/core/widgets/graph/graph_canvas.dart` (`controller.lastLabelLayouts`),
  `tool/graph_canvas_bench.dart` (fase `fade`, `LABEL_BUDGET`,
  `LABEL_FADE_STEPS`, mediane), `test/core/widgets/graph/graph_scene_test.dart`,
  nuovo `test/core/widgets/graph/graph_label_policy_test.dart`.
- **Test prima**:
  - 200 etichette in vista: uno scalino di dissolvenza dà `lastLabelLayouts
    ≤ labelLayoutBudget`;
  - entro `ceil(200/budget)` paint le etichette disegnate tornano al numero
    senza tetto;
  - al primo frame dopo lo scalino il conteggio non scende (variante in
    cache);
  - selezionato e hover si impaginano anche a tetto esaurito;
  - con etichette in sospeso si registra una sola richiesta di repaint;
  - la cache resta ≤ `labelCacheCapacity`;
  - tabella di precedenza: righe 1, 2 e 6 (§8.2).
- **Accettazione**: A/B a tre vie di §8.1, con le righe JSON nel messaggio di
  commit. Gate `label_layouts_per_frame.max` ≤ tetto. `sweep.over_16ms` ≤ 3
  come mediana di 3 run.

**2 · `feat(graph): keyboard zoom and pan, zoom as an adjustable semantic value, a visible focus ring`**
- **File**: `graph_canvas.dart` (`Focus`, tasti, semantica,
  `GraphCanvasController.zoomBy/centreOn`), `test/core/widgets/graph/graph_canvas_test.dart`.
- **Test prima**:
  - carattere `+` con e senza Maiusc → scala ×1,25 attorno al centro; `-`
    ÷1,25; `0` → `autoFit` vero; tasti del tastierino idem;
  - frecce: pan di 64 px; con Maiusc, 256;
  - Esc arriva a un `CallbackShortcuts` padre; Ctrl+= non è gestito;
  - il nodo semantico del canvas ha `increase`/`decrease` e il valore «zoom
    100%»; `performAction(increase)` fa crescere la scala;
  - con il focus si dipinge il bordo da 2 px;
  - `centreOn(n, minScale: 1)` porta il nodo al centro con scala ≥ 1.
- **Accettazione**: i test semantici sono il gate a11y; verifica a mano
  nell'app.

**3 · `fix(graph): small maps fit every label, around the overlays laid on them`**
- **File**: `graph_scene.dart` (`placeLabels` puro, `_spread` attento alle
  collisioni per n ≤ 64, memo del fit, raggio con il moltiplicatore dei
  nodi), `graph_canvas.dart` (`viewInsets`, posizione di «Centra»),
  `graph_scene_test.dart`, `graph_canvas_test.dart`,
  `test/features/ai_assistant/graph_constellation_test.dart` (caso nuovo;
  quello da 12 nodi resta com'è).
- **Test prima**:
  - fixture vera in 460×342 con inset 120×32 → `lastLabelCount == 14` e
    nessuna scatola di etichetta nell'inset;
  - proprietà su 50 semi: piazzate = massimo fra le scale scansionate;
  - con le posizioni invariate il fit non si ricalcola (contatore);
  - «Centra» sta sopra l'inset in basso.
- **Accettazione**: nel pannello flottante, a mano, 14 nomi su 14; il bench
  stampa il costo del fit per paint.

#### PR 3.A1 — Vista per chiave e ricerca che evidenzia

**4 · `refactor(graph): GraphViewModel and KeyedGraphCanvas carry positions by key; GraphConstellation sits on them`**
- **File**: nuovi `lib/core/widgets/graph/graph_view_model.dart` e
  `keyed_graph_canvas.dart`, nuovo
  `lib/features/ai_assistant/knowledge/memory_graph_model.dart`;
  `knowledge_graph_view.dart` (diventa adattatore); nuovo
  `test/core/widgets/graph/keyed_graph_canvas_test.dart`.
- **Test prima**:
  - chiavi nuove → `initialPositions` con le posizioni ricordate e NaN per
    le altre;
  - stesse chiavi e topologia → nessun secondo `start`;
  - un `carry` passato riceve chiavi vecchie, posizioni e chiavi nuove, e il
    suo risultato si usa;
  - un `seed` esplicito vince sulla memoria;
  - l'ordine del canvas è l'ordine di `keys`; gli archi escono ordinati;
  - un modello ricostruito da input uguale non riavvia;
  - `initialAlpha` 0,3 con ≥ 50% ricordato, altrimenti 1 (registrato nel
    fake).
- **Accettazione**: **tutti** i test di `graph_constellation_test.dart` e
  `knowledge_graph_view_test.dart` verdi senza toccarli.

**5 · `feat(graph): warm layout restarts that keep the map on screen`**
- **File**: `lib/core/graph/layout_runner.dart` (`LayoutInput.initialAlpha`
  in tutti e due i runner), `graph_canvas.dart` (`initialAlpha`; un riavvio
  tiepido non azzera `_everSettled`), `keyed_graph_canvas.dart`,
  `test/core/graph/layout_runner_test.dart`, `graph_canvas_test.dart`.
- **Test prima**:
  - il primo frame di uno `start` con `initialAlpha: 0.3` ha `alpha ≤ 0.3`,
    inline e in isolate;
  - posizioni portate e alpha 0,3 spostano i nodi meno della metà di alpha 1
    (stessa fixture, stessi tick);
  - con `disableAnimations`, un riavvio tiepido lascia presenti i nodi
    semantici; un avvio a freddo li nasconde fino all'assestamento, come
    oggi.
- **Accettazione**: gate verdi.

**6 · `feat(graph): search highlights matches and dims the rest, also for screen readers`**
- **File**: `graph_canvas_data.dart` (`semanticLabels`), `graph_canvas.dart`
  (`highlighted`), `graph_scene.dart` (pittura attenuata senza glifi né
  dischi, riga 4 della precedenza, valore semantico),
  `memory_graph_model.dart` (etichette semantiche: tipo in italiano, esito,
  data), `knowledge_graph_view.dart` (via `visibleNodeIds`),
  `knowledge_graph_screen.dart` («Evidenzia nel grafo…», chiave
  `graph.search`, contatore `liveRegion`, ‹ ›, Invio e Maiusc+Invio),
  `test/features/ai_assistant/knowledge_graph_interaction_test.dart` (attese
  nuove, due dimensioni), `graph_constellation_test.dart` (via il test di
  `visibleNodeIds`), `graph_scene_test.dart`, `graph_label_policy_test.dart`.
- **Test prima**:
  - con `highlighted`, i non evidenziati sono una chiamata per classe nel
    neutro attenuato, senza etichetta e senza glifo (conteggio dei glifi);
  - gli evidenziati sono etichettati a scala 0,3;
  - una maschera nuova con contenuto diverso ridipinge (F3-08);
  - «main» lascia «build app» nell'albero semantico con il valore «non
    corrisponde alla ricerca»;
  - il contatore «1 risultato» è una live region;
  - ‹ › seleziona e centra a scala ≥ `fadeEnd`;
  - l'etichetta semantica di una run fallita dice «run fallita» e la data.
- **Accettazione**: a mano. Il messaggio di commit dichiara il cambio di
  comportamento e la rimozione di `visibleNodeIds`.

#### PR 3.A2 — Lingua di query, impostazioni, pannello, gruppi

**7 · `feat(graph): a small Obsidian-like query language for filters, groups and search`**
- **File**: nuovi `lib/core/graph/graph_query.dart` e
  `lib/features/ai_assistant/knowledge/memory_graph_query.dart`; test
  `test/core/graph/graph_query_test.dart` e
  `test/features/ai_assistant/memory_graph_query_test.dart`.
- **Test prima**:
  - tabella di parse, con gli errori e i loro offset: `"a b"`, `"aperta`,
    `path:`, `OR a`, `a OR`, `-`, `dart:io` (testo), `package:flutter`
    (testo), `fix: build` (testo), `path:/home/x/` (campo), `outcome:*`,
    `-outcome:*`;
  - AND prima di OR; negazione; `or` minuscolo è testo;
  - alias: `outcome:fallita` = `failed`, `type:compito` = `task`,
    `verdict:"con riserva"`;
  - uguaglianza contro sottostringa;
  - nessuna distinzione maiuscole/minuscole; `\` → `/`;
  - campo assente → falso, negato → vero;
  - `relation:` dalla maschera; query vuota → tutto;
  - un campo del codice nella memoria è testo.
- **Accettazione**: gate verdi; i suggerimenti per campo escono da `fields`.

**8 · `feat(graph): graph view settings, per scope, loaded before the first layout and saved with a debounce`**
- **File**: nuovi `lib/core/graph/graph_view_settings.dart` e
  `lib/core/widgets/graph/graph_view_settings_provider.dart` (store prefs
  per la memoria, store file per progetto); test
  `test/core/graph/graph_view_settings_test.dart` e
  `test/core/widgets/graph/graph_view_settings_provider_test.dart`
  (`SharedPreferences.setMockInitialValues`, cartella temporanea,
  `fakeAsync`).
- **Test prima**:
  - round-trip JSON; ogni intervallo bloccato;
  - sezione rotta → default solo per lei; `v: 2` → tutto default;
  - colore illeggibile scartato; oltre 12 gruppi si taglia;
  - query di filtro non valida → vuota, e non si salva;
  - 10 `update` in 100 ms → una scrittura dopo 300 ms; `flush()` scrive il
    sospeso;
  - il provider è in caricamento finché lo store non ha risposto;
  - lo scope `code(A)` scrive `A/.brainiac/graph.json` e non tocca `B`;
  - lo scope memoria scrive solo `graph_view.memory.v1`.
- **Accettazione**: gate verdi.

**9 · `feat(knowledge): a floating settings panel with filters on the knowledge graph`**
- **File**: nuovi `lib/core/widgets/graph/graph_settings_panel.dart`
  (sovrapposto, senza velo), `graph_panel_section.dart` (intestazione
  richiudibile), `graph_filters_section.dart` e `graph_query_field.dart`
  (errore in linea, suggerimenti, ⏷ «Usa come filtro»);
  `knowledge_graph_screen.dart` (⚙, pannello, `viewInsets`, filtri →
  vista, stato vuoto, chip «N filtri attivi · Azzera», «NODI ·
  COLLEGAMENTI», canvas dopo il caricamento delle impostazioni);
  `lib/core/theme/app_icons.dart` (`funnel`, `slidersHorizontal`); test
  `test/core/widgets/graph/graph_settings_panel_test.dart` e
  `knowledge_graph_interaction_test.dart`.
- **Test prima**:
  - ⚙ apre il pannello: nessun velo, il canvas resta della stessa misura e
    il fit rispetta l'inset;
  - la sezione annuncia aperta/chiusa e cambia con Invio e Spazio;
  - «Filtra» `type:compito` + Invio toglie file e comandi, con un `start`
    con `initialAlpha` 0,3;
  - scrivere `path:lib/core/` un carattere alla volta, senza pause, non
    riavvia; dopo 500 ms riavvia **una** volta;
  - un testo in errore mostra il messaggio e tiene il filtro valido di
    prima;
  - «Orfani» spento toglie gli orfani della fixture;
  - un filtro che toglie tutto mostra lo stato vuoto, e «Azzera filtri» lo
    ripristina;
  - il chip conta i filtri attivi;
  - con le prefs già scritte c'è **un solo** `start`;
  - lo stato aperto del pannello si salva;
  - ⏷ copia la ricerca in «Filtra».
- **Accettazione**: a mano a 1366×768 e a 800×600;
  `text_contrast_guard_test.dart` verde.

**10 · `feat(graph): colour groups — first match wins, everything else goes neutral`**
- **File**: nuovo `lib/core/widgets/graph/graph_groups_section.dart` (righe
  su due livelli, ⋯ con Colore/Su/Giù/Elimina, «+ Gruppo», «Preset ▾»);
  `lib/core/theme/graph_node_style.dart` (neutro attenuato, stili colore ×
  glifo); `lib/features/dashboard/widgets/hud/hud_theme.dart`
  (`violetSoft`); `memory_graph_model.dart`; `knowledge_graph_screen.dart`
  (legenda dei tipi presenti con conteggi, gruppi cliccabili, preset «Per
  esito» e «Per verdetto»); test `graph_groups_section_test.dart`,
  `test/core/theme/graph_group_palette_test.dart` e
  `knowledge_graph_interaction_test.dart`.
- **Test prima**:
  - `outcome:failed` colora le run fallite; con un gruppo valido i nodi che
    non corrispondono sono neutri attenuati con il loro glifo; senza gruppi,
    colori per tipo come oggi;
  - vince il primo; Su/Giù scambiano l'esito;
  - un gruppo in errore si salta e non è in legenda;
  - la legenda elenca solo i tipi presenti con i conteggi (COMPITO 31,
    COMANDO 17, FILE 5 sulla fixture realistica); un tap su un gruppo lo
    spegne;
  - palette: §6.4 (contrasti, ΔE a coppie ≥ 15, ΔE dal neutro ≥ 35);
  - «Per esito» ha `outcome:stopped` e «senza esito»;
  - la query più lunga dei preset entra senza taglio nel campo da 300 px.
- **Accettazione**: a mano con «Per esito»: 3 run rosse, 2 ambra, 8 verdi,
  18 «senza esito» indigo; file e comandi neutri con i loro glifi.

#### PR 3.A3 — Nodo selezionato, azioni, Vicinato

**11 · `feat(graph): bounded local graph by BFS with depth, direction and per-depth caps`**
- **File**: nuovi `lib/core/graph/graph_topology.dart` e
  `lib/core/graph/local_graph.dart`; test `test/core/graph/graph_topology_test.dart`
  e `test/core/graph/local_graph_test.dart`.
- **Test prima**:
  - CSR coerente: ogni arco in tutti e due gli estremi, i self-loop una
    volta;
  - profondità 1/2/3 su una catena e su una stella;
  - Entranti/Uscenti sugli archi con verso (bit 1, 2, 3); un arco senza
    verso si percorre con uno dei due; tutti e due spenti → solo le radici;
  - più radici;
  - tetto per profondità (60/250/600) per rango, con `reached` esatto;
    `extra` +150 fino a 2.000;
  - «Tra vicini» spento tiene solo gli archi fra livelli consecutivi;
  - gli esclusi non si attraversano.
- **Accettazione**: micro-bench nel test (non vincolante): < 2 ms su un
  grafo sintetico di 5k nodi.

**12 · `feat(graph): select, open and act on a node with pointer, keyboard and screen reader`**
- **File**: `graph_canvas.dart` (`GraphNodeAction`, `onNodeSelect`,
  `onNodeOpen`, menu dal tasto destro, pressione lunga solo da fermi,
  doppio tap, Invio, Maiusc+F10 e tasto Menu), `graph_scene.dart`
  (`customSemanticsActions`, mappa statica per id), nuovo
  `lib/core/widgets/graph/graph_info_bar.dart`,
  `knowledge_graph_screen.dart` (tap = selezione e barra d'info; «Apri»;
  scheda con i tipi in italiano; ordine di Esc); test `graph_canvas_test.dart`
  e `knowledge_graph_interaction_test.dart`.
- **Test prima**:
  - il tasto destro su un nodo apre il menu con le azioni che si applicano;
  - pressione di 600 ms senza movimento → menu; 600 ms e poi movimento →
    trascinamento, nessun menu;
  - Invio con una selezione → `onNodeOpen`; Maiusc+F10 → menu;
  - l'azione semantica personalizzata esiste e funziona;
  - il tap su una run la seleziona, senza modale, e la barra mostra esito e
    data;
  - «Apri» apre il dettaglio;
  - la scheda dice «COMANDO»;
  - Esc prima deseleziona, poi torna indietro.
- **Accettazione**: a mano; test semantici verdi.

**13 · `feat(knowledge): Vicinato on the knowledge graph — depth, direction, show more`**
- **File**: `knowledge_graph_screen.dart` (selettore «Tutto | Vicinato»,
  striscia, Esc), nuovo `lib/core/widgets/graph/graph_local_strip.dart`,
  `memory_graph_model.dart` (rango delle run per `startedAt`),
  `lib/features/ai_assistant/screens/agent_runs_screen.dart` («Vicinato»
  nel dettaglio della run, via callback); test.
- **Test prima**:
  - «Vicinato» su una run → la run, i file che ha scritto e i comandi che ha
    eseguito;
  - profondità 2 aggiunge il secondo anello;
  - Uscenti spento su una run → nessun file;
  - «mostrati X di Y» e «Mostra altri» alza X;
  - selettore disabilitato senza selezione, con il tooltip;
  - «Vicinato» dal dettaglio della run apre la modalità;
  - la striscia è un inset;
  - Esc esce dal Vicinato prima di tornare indietro.
- **Accettazione**: a mano.

#### PR 3.A4 — Display, hover, forze

**14 · `feat(graph): display settings — arrows, text fade relative to the fit, node size, link thickness`**
- **File**: nuovo `lib/core/widgets/graph/graph_display.dart`;
  `graph_canvas_data.dart` (`edgeDirected`, `edgeWeightClass`),
  `graph_canvas.dart`, `graph_scene.dart` (frecce nel buffer, `fitScale`,
  regioni per peso); nuovo `graph_display_section.dart`;
  `memory_graph_model.dart` (tutti gli archi con un verso); test.
- **Test prima**:
  - frecce: +2 segmenti per arco con un bit acceso e lungo abbastanza, +4
    con tutti e due, 0 senza verso;
  - a fit, gli stessi candidati etichettati a 1366×768 e a 1000×560 (soglia
    relativa);
  - `textFade: 1` → nessuna etichetta al fit, sì a 2× fit;
  - `nodeSize: 2` raddoppia `screenRadius`, l'area di hit-test e il raggio
    del fit;
  - lo spessore moltiplica le larghezze, al massimo 4 `drawRawPoints`;
  - nessun cambio di display riavvia il layout.
- **Accettazione**: a mano.

**15 · `feat(graph): hovering a node dims all but its neighbourhood, after a short dwell`**
- **File**: `graph_canvas_data.dart` (CSR derivata), `graph_scene.dart`
  (maschera di fuoco, ≤ 30 etichette dei vicini nel budget),
  `graph_canvas.dart` (sosta, sfumatura, niente durante pan e
  trascinamento), `graph_scene_test.dart`, `graph_canvas_test.dart` e
  `graph_label_policy_test.dart` (riga 3).
- **Test prima**:
  - fermi 120 ms su un hub → i vicini nei loro colori, gli altri attenuati;
  - attraversare più nodi più in fretta della sosta → nessuna maschera
    (contatore a 0); durante il pan nessuna maschera;
  - uscendo, tutto torna;
  - con una ricerca attiva vince l'hover, poi torna la ricerca;
  - etichette dei vicini ≤ 30, contate in `lastLabelLayouts`;
  - movimento ridotto: immediato, senza sfumatura.
- **Accettazione**: bench con lo sweep di hover sul grafo intero della F2:
  `sweep.fps` ≥ 55, mediana di 3 run.

**16 · `feat(graph): forces panel steers the running layout`**
- **File**: `lib/core/graph/force_layout.dart` (`updateParams`, `==`),
  `layout_runner.dart` (`setParams`, `_cmdParams`),
  `test/core/widgets/graph/fake_layout_runner.dart`, `graph_canvas.dart`
  (`didUpdateWidget`), nuovo `graph_forces_section.dart`; test di layout,
  runner e canvas.
- **Test prima**:
  - `updateParams` con parametri uguali lascia posizioni e velocità
    identiche bit per bit;
  - le rigidità dopo `updateParams` sono uguali a quelle di un layout nuovo
    con gli stessi parametri;
  - `setParams` su un layout fermo produce frame e si riassesta, con il
    primo alpha ≈ 0,3, inline e in isolate;
  - il canvas chiama `setParams` quando i parametri cambiano, mai con
    parametri uguali;
  - «Reimposta» → `ForceLayoutParams()`.
- **Accettazione**: a mano. Trascinando la repulsione il grafo si allarga
  dal vivo, senza scatti.

### F3b — Codice

#### PR 3.B1 — Sorgenti e mappa

**17 · `feat(graph): SourceGraph reads every project's files and Dart imports in an isolate`**
- **File**: nuovi `lib/core/graph/source_graph.dart` (modello, `toJson` e
  `fromJson`, `parseDartDirectives`, `classifySourcePath`) e
  `lib/core/graph/source_graph_scanner.dart`;
  `lib/features/dashboard/controllers/project_detail_provider.dart`
  (`projectSourceGraphProvider`);
  `lib/features/dashboard/screens/project_detail_screen.dart` (**solo** la
  riga in `_refreshProject` che lo invalida); nuovo
  `tool/graph_lod_stats.dart`; test `test/core/graph/source_graph_test.dart`
  e `test/core/graph/source_graph_scanner_test.dart` (cartella temporanea).
- **Test prima**:
  - direttive: `import`, `export`, `part`, `part of` scartato, import
    condizionale (primo URI), commenti e stringhe multilinea che non sono
    direttive;
  - classificazione: test, doc e codice nei casi di §4.1;
  - scansione: `package:` e relativi risolti, URI interno mancante contato
    in `unresolvedImports`, `dart:` e pacchetti esterni come librerie;
  - cartelle nascoste e `build` saltate; link simbolico non seguito; file
    > 1 MB saltato; cartella illeggibile saltata;
  - tetto → `truncated`;
  - progetto non Dart → file senza archi;
  - `fingerprint` uguale con input uguale;
  - round-trip `toJson`.
- **Accettazione**: `dart run tool/graph_lod_stats.dart` su BrainiacPlus,
  bp, lumenbistro e verdeurbano riproduce §1.3 (± modifiche del giorno),
  ≤ 250 ms ciascuno; i numeri vanno nell'«Esito».

**18 · `feat(dashboard): the code map reads the source graph, at depth 1 or 2, with a «+N»`**
- **File**: `lib/features/dashboard/services/code_map_builder.dart`
  (`build` prende `SourceGraph`, profondità 1|2 con `localGraph`, tetto 40,
  `hidden`); `project_detail_screen.dart` (**solo** `_constellation()`:
  sorgente, ripiego `ProjectGraphBuilder` senza archi, overlay [1|2] e +N
  come `viewInsets`; il badge graphify esce dalla testata della card);
  `test/features/dashboard/code_map_builder_test.dart` (riscritto sul
  `SourceGraph`); `project_detail_screen_test.dart`.
- **Test prima**:
  - profondità 1 = importatori e importati del file aperto, più il nodo
    progetto;
  - senza file aperto, i file più collegati;
  - profondità 2 ≤ 40 file, con `hidden` coerente;
  - progetto senza archi → la mappa di `ProjectGraphBuilder`;
  - il chip 2 allarga la mappa e «+N» compare;
  - la profondità si salva nello scope del progetto;
  - nessuna etichetta piazzata sotto l'overlay.
- **Accettazione**: a mano su lumenbistro e bp, la mappa mostra il vicinato
  d'import vero; nel pannello flottante nessun nome sotto i chip.

#### PR 3.B2 — Grafo del codice

**19 · `feat(graph): CodeGraphView — folders, files and libraries as levels of detail`**
- **File**: nuovo `lib/core/graph/code_graph_view.dart` (`CodeViewState`,
  `build`, nomi, classi, rango, fissate, `codeCarry`, `fitOpenings`);
  `graph_canvas_data.dart` e `graph_scene.dart` (`sizeClasses`, `rank`,
  `labelPinned`; riga 5 della precedenza); nuova fixture
  `test/fixtures/source_graph/brainiac.json` (il `SourceGraph` del repo,
  estratto una volta con `graph_lod_stats --dump`); test
  `test/core/graph/code_graph_view_test.dart`, nuovo
  `test/core/widgets/graph/graph_canvas_data_test.dart`,
  `graph_scene_test.dart`, `graph_label_policy_test.dart`.
- **Test prima**:
  - livello iniziale: Cartelle sopra 150 file di codice, File sotto;
  - profondità adattiva ≤ 400 unità (sintetico con 2.000 cartelle);
  - chiavi uniche e stabili;
  - cartella aperta → i suoi file; i loro archi verso le altre cartelle
    aggregati con peso e bit di verso;
  - livello File con una cartella chiusa → una bolla;
  - «Librerie» aggiunge unità `lib:` con archi diretti; «Test» e
    «Documenti» spenti tolgono i loro file;
  - nomi: suffisso unico più corto, ellissi in mezzo ≤ 28 caratteri;
    `models/automation.dart` contro `widgets/automation.dart`;
  - classi per file e per import; fissate = top 12;
  - archi ordinati; input uguale → modello identico;
  - carry: chiavi comuni esatte; file aperti entro 6·√(k+0,5)+ε dal centro
    vecchio; cartella chiusa nel baricentro;
  - `fitOpenings` richiude le più vecchie sopra 2.000;
  - etichette semantiche in italiano;
  - un'etichetta fissata si disegna a scala 0,3.
- **Accettazione**: `graph_lod_stats` stampa livelli, unità, archi, nomi
  (massimo, troncati, quota di test e documenti = 0) e lo spostamento
  mediano dopo l'apertura delle 6 cartelle più grandi, ≤ 1 `linkDistance`
  (§4.4); build ≤ 5 ms.

**20 · `feat(graph): the canvas follows the isolate threshold, with hysteresis`**
- **File**: `layout_runner.dart` (`layoutRunnerKindFor`),
  `graph_canvas.dart` (scambio in `_restart`), `fake_layout_runner.dart`
  (factory con un fake nuovo per chiamata e la lista dei creati); i test che
  sovrascrivono `layoutRunnerFactoryProvider`.
- **Test prima**:
  - tabella della regola: 400→600 scambia; 600→450 no; 450→390 torna
    inline; 600→700 no;
  - il canvas con una factory che registra chiude il vecchio runner e usa il
    nuovo;
  - nessun test riceve un fake già chiuso.
- **Accettazione**: gate verdi.

**21 · `feat(dashboard): full-screen code graph for every project`**
- **File**: nuovi `lib/features/dashboard/screens/code_graph_screen.dart` e
  `lib/features/dashboard/services/code_graph_model.dart` (`CodeGraphView` →
  `GraphViewModel`, stili `GraphNodeStyle.code`, azioni);
  `lib/core/theme/graph_node_style.dart` (stili del codice);
  `lib/core/theme/app_icons.dart` (`maximize2`, `folder`, `library`,
  `flaskConical`, `braces`); `project_detail_screen.dart` (**solo**
  `_constellation()` per ⤢, `_openCodeGraph()` e il path al ritorno);
  `tool/graph_canvas_bench.dart` (`MODE=lod`); test
  `test/features/dashboard/code_graph_screen_test.dart` (800×600 e
  1366×768) e `project_detail_screen_test.dart`.
- **Test prima**:
  - la panoramica della fixture mostra le cartelle con i loro nomi;
    [Cartelle | File] cambia livello;
  - tap su una cartella → barra d'info; «Apri la cartella» la apre sul
    posto, la striscia la elenca, ✕ la richiude;
  - «Apri nell'editor» fa pop con il path assoluto; un file sparito dà lo
    snackbar e nessun pop;
  - «In una finestra» chiama l'apertura iniettata;
  - stati di §2.7: prima scansione; ricaricamento uguale con zero riavvii;
    errore con «Riprova»; progetto vuoto; troncato; nessun arco con
    «Frecce» disabilitato;
  - Esc nell'ordine di §2.3;
  - a 1366×768, dopo il primo assestamento, `lastLabelCount ≥ 20`;
  - ⤢ spinge la schermata; con un file aperto parte con la sua cartella
    aperta e il file selezionato.
- **Accettazione**: bench `MODE=lod` (§4.4). A mano su lumenbistro:
  apertura, livelli, apertura di `lib/presentation/widgets`, ritorno
  all'editor.

**22 · `feat(dashboard): the code graph remembers where you were`**
- **File**: nuovo
  `lib/features/dashboard/controllers/code_graph_exploration_provider.dart`
  (per progetto, dura quanto la sessione: livello, aperture, simboli,
  modalità, radice e profondità, selezione, camera);
  `code_graph_screen.dart`; test.
- **Test prima**:
  - ⤢, apertura di una cartella, zoom, indietro, ⤢ → stessa apertura,
    stessa selezione, stessa camera;
  - un ricaricamento che toglie una cartella aperta fa cadere solo quella;
  - due progetti non condividono lo stato.
- **Accettazione**: a mano. «Apri nell'editor» e poi ⤢ ritrovano la vista.

**23 · `feat(dashboard): search, filters and groups on the code graph, saved per project`**
- **File**: `code_graph_model.dart` (adattatore `QueryableGraph` del codice:
  cartelle, file, librerie; preset calcolati «Per area» e «Per
  linguaggio»), `code_graph_screen.dart` (ricerca che apre le cartelle
  chiuse, pannello con Test/Documenti/Librerie, gruppi, legenda),
  `graph_filters_section.dart` (interruttori del codice); test.
- **Test prima**:
  - cercare un file dentro una cartella chiusa e premere Invio apre la
    cartella, seleziona il file e lo centra;
  - «N risultati · K in cartelle chiuse» conta i nodi;
  - «Test» acceso aggiunge i file di test; «Librerie» le librerie;
  - un filtro salvato nel progetto A non vale nel progetto B;
  - «Per area» è il default finché non si cambia nulla e non si scrive su
    disco; i preset calcolati sono deterministici;
  - bolle colorate per maggioranza.
- **Accettazione**: in `graph_lod_stats`, 12 gruppi sul `SourceGraph` di
  BrainiacPlus ≤ 30 ms; a mano su bp.

**24 · `feat(dashboard): Vicinato and graphify symbols on the code graph`**
- **File**: `code_graph_screen.dart` (Vicinato da file, cartella o
  libreria; Entranti = chi importa; disabilitati senza archi; ⤢ da un file
  aperto → Vicinato alla profondità della mappa; badge dei simboli),
  `code_graph_model.dart` (simboli da `GraphifyGraph` per `symbolFiles`;
  ricerca dei simboli), `project_detail_screen.dart` (**solo**
  `_openCodeGraph()` passa la profondità); test (fixture `graph-200.json`
  per i simboli).
- **Test prima**:
  - Vicinato da un file → importatori e importati; Entranti spento → solo
    gli importati;
  - «mostrati X di Y»;
  - il Vicinato di una cartella parte dai suoi file;
  - progetto non Dart → Entranti e Uscenti disabilitati con il motivo;
  - «Mostra i simboli» aggiunge al massimo 120 unità `sym:` attorno al file,
    con «+N simboli» e gli archi verso gli altri file aggregati;
  - la ricerca di un simbolo mostra i simboli del suo file e lo seleziona;
  - senza graphify l'azione non c'è e il badge dice «simboli: assenti»;
  - ⤢ con un file aperto apre il Vicinato attorno a lui.
- **Accettazione**: a mano su un progetto con `graphify-out/` (oggi solo
  BrainiacPlus, se l'utente aggiunge la radice, §13). Altrimenti valgono i
  test sulla fixture.

**25 · `docs(graph): record F3 outcome, the map and decision A`**
- **File**:
  - questo spec: «Esito» con le righe JSON dei bench, i numeri di
    `graph_lod_stats` e gli scostamenti;
  - `docs/superpowers/specs/2026-10-10-graph-observability-design.md`: in
    §7.3-A il super-grafo diventa per cartelle (§1.2); in §7.5 il verdetto
    è spiegato (§1.4); F3 rimanda qui; il time-lapse passa alla F4;
  - `.claude/CLAUDE.md`, la Mappa: `lib/core/graph` (`source_graph`,
    `code_graph_view`, `graph_topology`, `local_graph`, `graph_query`,
    `graph_view_settings`) e `CodeGraphScreen`.
- **Accettazione**: link verificati, numeri riprodotti.

---

## 10. Rischi

| Rischio | Prob. / impatto | Mitigazione |
|---|---|---|
| La scansione in app sbaglia per qualche layout di progetto (monorepo, cartelle generate) | media / basso | Regole chiuse e testate (§4.1); tetto a 5.000 con lo stato «troncato»; i progetti misurati sono tutti sotto i 900 file |
| Lo spostamento delle unità non aperte dopo un'apertura è troppo grande | media / medio | Misurato in `graph_lod_stats` con un gate; ripieghi già scelti (§4.4) |
| Livello File affollato oltre ~400 file | media / medio | Si parte dalle cartelle sopra i 150 file; ricerca, gruppi e Vicinato restano la via; isteresi del runner |
| I gruppi neutralizzano il colore per tipo e confondono | bassa / basso | Il glifo porta il tipo, la legenda lo dice, ed è il comportamento di Obsidian; senza gruppi non cambia niente |
| La ricerca che smette di nascondere sorprende | bassa / basso | Dichiarato nel commit 6; «Filtra» nel pannello arriva nel 9 |
| Il tetto ai layout non è la vera causa dei frame lenti | media / medio | A/B a tre vie con gate deterministico (§8.1); se il picco non c'è, lo si scrive |
| `setParams` rompe chi implementa `LayoutRunner` | certa / basso | Runner e `FakeLayoutRunner` nello stesso commit (16) |
| `project_detail_screen.dart` da 2.061 righe | — | Si tocca solo in `_refreshProject` (17), `_constellation()` (18, 21) e `_openCodeGraph()` (21, 24) |
| Palette oltre 256 stili | bassa / medio | 13 × 14 ≤ 182; `ArgumentError` già in `GraphCanvasData` |
| `violetSoft` non piace all'utente | bassa / basso | I preset scendono a 5 (§13) |

## 11. Fuori scope, di proposito

- **Time-lapse → F4**, dove il join run↔codice gli dà un senso. Requisiti
  raccolti dalla revisione:
  - crescita alla Obsidian per viste ≤ 500 unità (topologia che cresce con
    posizioni portate, `initialAlpha` 0,3, ≤ 10 Hz), e rivelazione statica
    sopra le 500 o con il movimento ridotto (UX-14);
  - disabilitato con meno di ~10 nodi datati (UX-02);
  - nascite git con `--relative` e una sentinella d'uscita
    `; echo "@@EXIT $?"` sotto `timeout 10`, dove l'uscita mancante o
    diversa da zero dà `null` (F3-07);
  - maschera a doppio buffer o con una revisione esplicita (F3-08);
  - ▶ nell'intestazione, non nel pannello.
- **Pin dei nodi** («Fissa la posizione») e pin persistenti.
- **«Solo file che esistono»**: il grafo del codice è il disco.
- **Community di graphify** (§1.2), semantic zoom, cartelle annidate che si
  chiudono nella madre, bundling degli archi, 3D, pesi degli archi nelle
  forze.
- **Lingua di query**: parentesi, regex, `match-case:`, confronti numerici o
  di data, ricerca nel contenuto dei file.
- **Riferimenti graphify** fusi per etichetta nei nodi del repo: sarebbe un
  indovinare (UX-16, in parte).
- Riordino dei gruppi a trascinamento, selezione multipla, modifica del grafo
  dall'interfaccia, navigazione fra i nodi con Tab.
- `graphify update` dall'app (F8, con l'OK dell'utente), upgrade di graphify,
  nomi dal modello locale (F8.1, F8.2), Impeller (F8.5). F5 Grafana. F6
  vault Obsidian: lo schema di §6.6 ne ricalca i campi.
- Dipendenze nuove: nessuna.

## 12. Verifica di fine fase (in un passaggio)

1. **Gate.** Tre gate verdi, compresi `text_contrast_guard_test.dart` e
   `hud_palette_guard_test.dart`.
2. **Bench**, in `--profile`, Skia, 2088×1625, mediane di 3 run:
   - default: `sweep.fps` ≥ 59, `sweep.over_16ms` ≤ 3,
     `label_layouts_per_frame.max` ≤ tetto, A/B di `fade` riportato,
     sweep con hover ≥ 55 fps;
   - `MODE=lod`: assestamento ≤ 300 ms; livello File ≥ 55 fps; fase
     `expand` senza frame > 33 ms.
3. **`dart run tool/graph_lod_stats.dart`** su BrainiacPlus, bp, lumenbistro
   e verdeurbano: scansione, livelli, nomi, spostamento, 12 gruppi. I
   numeri vanno nell'«Esito».
4. **A mano**, `flutter run -d linux`.
   - **Grafo della conoscenza**, a 1366×768 e in una finestra stretta:
     - ⚙ apre il pannello sopra il canvas;
     - «Per esito»: 3 rosse, 2 ambra, 8 verdi, 18 «senza esito»; file e
       comandi neutri con i glifi; la legenda conta i tipi presenti;
     - «main» evidenzia e attenua;
     - «Filtra» `type:compito` + Invio;
     - tap su una run → barra d'info → «Vicinato»: la run con i suoi file e
       comandi; Uscenti spento;
     - Esc in ordine;
     - `+`, `-` e `0` da tastiera;
     - Orca legge «run fallita…».
   - **Progetto lumenbistro** (dalla dashboard):
     - la mappa mostra il vicinato d'import del file aperto; chip 2 e +N;
     - ⤢ apre il grafo a tutto schermo in Cartelle (63 bolle con nomi
       leggibili e colori «Per area»);
     - apri `presentation/widgets`, passa al livello File, cerca un file
       dentro una cartella chiusa: si apre;
     - «Repulsione» allarga dal vivo;
     - «Apri nell'editor» torna con il file aperto, e ⤢ ritrova la vista;
     - alt-tab non rimescola.
   - **bp** di corsa; **rete7** parte dal livello File.
   - **Simboli**: su un progetto con `graphify-out/`, oggi solo BrainiacPlus
     e solo se l'utente aggiunge la radice (§13). Altrimenti li coprono i
     test sulla fixture `graph-200.json`.
   - **Pannello flottante 460×380**: 14 nomi su 14, nessuno sotto i chip.

## 13. Domande per l'utente (nessuna blocca l'inizio)

Questo design è stato rivisto in automode da un agente che non poteva
chiedere. Le tre scelte che spettano all'utente sono rimandate, e il piano
funziona con qualunque risposta:

1. **Aggiungere `~/BrainiacPlus` come radice dei progetti** (Dashboard ›
   «Cartelle dei progetti»), per vedere il grafo del codice dell'app stessa,
   l'unico con i simboli di graphify. Senza, i simboli si verificano solo
   nei test. Aggiungere la home intera elencherebbe anche altre cartelle.
2. **`HudTheme.violetSoft` (#A78BFA)**, il viola del brand schiarito per il
   sesto colore dei gruppi: va bene? Senza, i preset sono 5.
3. **«Genera i simboli»**, cioè lanciare graphify dall'app sugli altri
   progetti: resta F8, perché esegue una CLI di terzi e chiede un OK
   esplicito.

## 14. Revisione (2026-10-11)

Due critiche, UX (UX-01…21) ed ingegneria (F3-01…23), verificate contro
codice e dati (§1). Esito: **44 accolte, di cui 4 in parte; 0 respinte per
intero**. Le parti respinte sono indicate qui sotto.

| Id | Esito | Perché, in una riga |
|---|---|---|
| UX-01 | accolta | Verificato: nessuno dei 10 progetti raggiungibili ha graphify. Il grafo del codice legge i sorgenti in app (§4.1); radice e graphify dall'app sono domande non bloccanti (§13); la verifica a mano è su lumenbistro e bp |
| UX-02 | accolta in parte | Dati confermati e verdetto spiegato (§1.4); «Per esito» con `stopped` e «senza esito», legenda dai tipi presenti, time-lapse fuori. **Respinto**: «Per esito» come gruppi di default nella memoria, perché i colori per tipo dicono già molto su 53 nodi; è il primo preset |
| UX-03 | accolta | I nodi senza gruppo diventano neutri, come in Obsidian; test di ΔE e contrasto (§6.4) |
| UX-04 | accolta | Soglia relativa al fit, ricerca che ignora la soglia, «Per area» come default non salvato, test di ≥ 20 etichette a 1366×768. La panoramica per cartelle fa fit 1,09 sul laptop (§1.3) |
| UX-05 | accolta | Superata dalle cartelle: nomi da path con suffisso unico (0 su 88 oltre 28 caratteri), Test e Documenti spenti, grandezza per numero di file e per import, gate sui nomi in `graph_lod_stats` |
| UX-06 | accolta | Simboli ripiegati e mostrati per file a richiesta; Vicinato sul grafo dei file con tetto per profondità e «mostrati X di Y»; mappa e ⤢ sullo stesso grafo |
| UX-07 | accolta | La ricerca conta i nodi, apre le cartelle chiuse e mostra i simboli per raggiungere la corrispondenza; test (commit 23, 24) |
| UX-08 | accolta | «Filtra» con Invio, all'uscita o dopo 500 ms; si tiene l'ultimo valido; si salva solo una query valida |
| UX-09 | accolta in parte | Stato di esplorazione per la sessione (commit 22), ricaricamento senza salti, ordine di Esc. **Respinto**: «In una finestra» come azione primaria; con lo stato conservato tornare all'editor non perde niente, e la finestra resta come seconda azione |
| UX-10 | accolta | `GraphCanvas.viewInsets` (commit 3), test con il rettangolo dell'overlay |
| UX-11 | accolta | Pannello che galleggia senza velo; righe dei gruppi su due livelli con ⋯; nuova intestazione richiudibile `GraphPanelSection` |
| UX-12 | accolta | Etichette semantiche, live region, Invio, Maiusc+F10 e tasto Menu, barra d'info anche nella memoria, bordo di focus da 2 px pieno (5,13:1) |
| UX-13 | accolta | Il tap seleziona; «Vicinato» nel dettaglio della run; suggerimenti nel campo; «Evidenzia nel grafo…» con ⏷; legenda cliccabile |
| UX-14 | accolta | Il time-lapse esce dalla F3; la crescita vera è un requisito della F4 (§11) |
| UX-15 | accolta | Tabella degli stati (§2.7), filtri per progetto, chip «N filtri attivi», profondità adattiva, comandi disabilitati con il motivo |
| UX-16 | accolta in parte | Solo «Librerie» (`dart:` e pacchetti), mai riferimenti né rumore. **Respinto**: fondere i riferimenti per etichetta, perché sarebbe indovinare, contro la regola del resolver |
| UX-17 | accolta | «Vicinato», «COLLEGAMENTI», tipi e alias in italiano, «tieni premuto» (§2.8) |
| UX-18 | accolta | Niente ciano; preset dai token, più `violetSoft` schiarito dal violet del brand, chiesto all'utente (§13) |
| UX-19 | accolta | Sosta di 120 ms, sfumatura di 150 ms, niente durante pan e trascinamento, ≤ 30 etichette dei vicini nel budget, bench con hover |
| UX-20 | accolta | Test a 800×600 e 1366×768, chiavi sui campi, gate sui nomi, conteggio delle etichette al primo fit, overlay nel test del 14/14, verifica a mano riscritta su dati che esistono |
| UX-21 | accolta in parte | F3a prima, poi F3b; tolti regex, parentesi, «Solo file che esistono» e il time-lapse. **Respinto**: subordinare la F3b a una decisione su UX-01, che la scansione in app ha reso inutile |
| F3-01 | accolta | Verificato: 30 archi d'import su 2.023 dentro una community. La panoramica è per cartelle; via `CommunityIndex`, «altro», hub e deduplicazione dei nomi; la decisione A resta nella sostanza (§1.2) |
| F3-02 | accolta | Solo i campi noti; `dart:io` e `fix: build` sono testo; niente regex; test di parse |
| F3-03 | accolta | Superata: niente `community:`; i nomi non entrano nella query, che usa i path |
| F3-04 | accolta | Regola di applicazione di «Filtra», test carattere per carattere (≤ 1 riavvio), rovesciamento del contratto della F2 dichiarato (§3) |
| F3-05 | accolta | Codice in `<progetto>/.brainiac/graph.json`, memoria nelle prefs; `AsyncNotifier` e canvas dopo il caricamento; `flush` dalla schermata; test |
| F3-06 | accolta | Hook `carry` dentro `KeyedGraphCanvas`, seed che vince sulla memoria, contratto d'ordine, spostamento misurato con un gate |
| F3-07 | accolta | Il time-lapse è fuori; i requisiti (`--relative`, sentinella, timeout) sono scritti per la F4 |
| F3-08 | accolta | Maschere immutabili per contratto, con test che una maschera nuova ridipinge; il doppio buffer è un requisito della F4 |
| F3-09 | accolta | Un riavvio tiepido non nasconde la mappa con il movimento ridotto (commit 5) |
| F3-10 | accolta | Stati, archi deterministici e ordinati, zero riavvii a dati uguali, scansione sempre in isolate, profondità adattiva |
| F3-11 | accolta | Tolti «altro», hub, «Solo file che esistono», time-lapse e pin; pannello e azioni spezzati in più commit; `centreOn` e `zoomBy` al commit 2; inset al commit 3 |
| F3-12 | accolta | Come UX-03, con il test di ΔE |
| F3-13 | accolta | Tutte le etichette contano nel budget tranne selezionato e hover; vicini ≤ 30; gate deterministico; mediane di 3 run; A/B con 2 passi di dissolvenza |
| F3-14 | accolta | Test di proprietà sul massimo fra le scale scansionate; fit ricordato; costo misurato |
| F3-15 | accolta | Glifi e dischi via dai nodi attenuati, valore semantico, `fadeEnd` spostato in `centreOn`, moltiplicatore dei nodi nel fit |
| F3-16 | accolta | Tabella di precedenza (§8.2) con il suo test dal commit 1 |
| F3-17 | accolta | Superata: niente hub estratti; test di unicità delle chiavi in `CodeGraphView` |
| F3-18 | accolta | Isteresi 500/400 in una regola pura; un fake nuovo per chiamata |
| F3-19 | accolta | `GraphPanelSection`, nuova, con il suo test semantico |
| F3-20 | accolta | Zoom sul carattere, test con Maiusc |
| F3-21 | accolta | Pressione lunga solo da fermi; test «tieni premuto e poi muovi = trascina» |
| F3-22 | accolta | Corretto: ~95% sugli import interni di graphify, 99,8% con la scansione in app (§1.3) |
| F3-23 | accolta | `visibleNodeIds` e il suo test si tolgono al commit 6, dichiarato |

## 15. Esito (2026-10-12)

La F3 è fatta: 25 commit, più le correzioni delle revisioni della F3a
(`01d5810`, `d567305`, `6acdca0`, `fbf67c7`, `b0b08aa`, `dd26fa1`,
`99097c7` e i test di `80a6cdb`, `fbd0435`, `a414ca8`, `dc2e916`). Tre gate verdi a ogni commit; all'ultimo
4.103 test. Nessuna dipendenza nuova, nessun file locked toccato.

| # | Commit | # | Commit | # | Commit |
|---|---|---|---|---|---|
| 1 | `c8ac7ef` | 10 | `3e021b3` | 19 | `8a90f7c` |
| 2 | `948ff98` | 11 | `d1610d9` | 20 | `efe9682` |
| 3 | `08a7d71` | 12 | `1f78935` | 21 | `19fb4a7` |
| 4 | `b3e1870` | 13 | `bf9691e` | 22 | `a53da73` |
| 5 | `ad414f3` | 14 | `81b29ed` | 23 | `4c764c2` |
| 6 | `3ddd84f` | 15 | `fce0d1f` | 24 | `136b596` |
| 7 | `5c08525` | 16 | `67ce45c` | 25 | questo documento |
| 8 | `784ee14` | 17 | `fd0305b` | | |
| 9 | `2a71406` | 18 | `1c2b040` | | |

### 15.1 Misure

**Bench**, `--profile`, Skia, finestra 2088×1625, questa workstation
(Ryzen 9 9950X3D), lanciato come seconda istanza accanto all'app.

- Commit 1, sul grafo intero di allora (11.096 nodi): il tetto di 48
  layout per frame toglie il picco da 200. Mediane di 3 run: `fade.over_16ms`
  2 → 0, `sweep.over_16ms` 1 → 0, `sweep.fps` 60,2. Le tre righe JSON sono
  nel messaggio di `c8ac7ef`.
- Commit 15, hover sull'hub più grande: `sweep.fps` 62,0 (gate ≥ 55).
- `MODE=lod`, il grafo del codice di questo repo all'ultimo commit (88
  cartelle, 455 file, 6 cartelle aperte = 240 unità). Tre run:

  | Fase | Run 1 · 2 · 3 | Gate |
  |---|---|---|
  | Assestamento Cartelle | 31 · 29 · 23 ms | ≤ 300 ms: sì |
  | Sweep Cartelle | 56,3 · 59,5 · 60,0 fps; `over_16ms` 31 · 0 · 0 | |
  | Assestamento File | 289 · 286 · 285 ms | |
  | Sweep File | 57,5 · 59,7 · 59,7 fps; `over_16ms` 24 · 9 · 3 | ≥ 55 fps: sì; `over_16ms` ≤ 3 (mediana): **no, 9** |
  | `expand` | nessun frame > 33 ms (peggiore 23,4 · 18,0 · 16,8 ms) | sì |
  | Sweep con 6 aperte | 56,4 · 59,9 · 59,3 fps; `over_16ms` 32 · 2 · 1 | ≥ 55 fps: sì |

  Il primo run dopo la build è sempre il più rumoroso (succedeva anche al
  commit 21). La riga del terzo:

  ```json
  {"bench":"code_graph_lod","source":".","scan_ms":20,"viewport":{"w":2088,"h":1625,"dpr":1.0},"refresh_hz":59.962,"folders":{"units":88,"edges":378,"settle_ms":23,"settle":{"frames":3,"fps":130.43,"build_ms":{"avg":1.11,"p90":2.22,"p99":2.22,"max":2.22},"raster_ms":{"avg":4.98,"p90":8.82,"p99":8.82,"max":8.82},"total_ms":{"avg":7.21,"p90":11.14,"p99":11.14,"max":11.14},"over_16ms":0},"sweep":{"frames":600,"fps":60.0,"build_ms":{"avg":0.12,"p90":0.25,"p99":0.41,"max":0.87},"raster_ms":{"avg":2.13,"p90":3.09,"p99":4.18,"max":4.77},"total_ms":{"avg":4.09,"p90":5.19,"p99":10.17,"max":11.54},"over_16ms":0}},"files":{"units":455,"edges":1567,"settle_ms":285,"settle":{"frames":18,"fps":63.16,"build_ms":{"avg":0.51,"p90":0.91,"p99":1.38,"max":1.38},"raster_ms":{"avg":5.69,"p90":7.04,"p99":7.54,"max":7.54},"total_ms":{"avg":11.79,"p90":17.06,"p99":17.43,"max":17.43},"over_16ms":3},"sweep":{"frames":598,"fps":59.7,"build_ms":{"avg":0.25,"p90":0.45,"p99":0.94,"max":1.5},"raster_ms":{"avg":3.08,"p90":5.55,"p99":8.72,"max":10.13},"total_ms":{"avg":5.69,"p90":10.37,"p99":15.99,"max":18.91},"over_16ms":3}},"expand":{"opened":["lib/core/services","lib/features/ai_assistant/services","lib/features/dashboard/widgets/hud","lib/core/graph","lib/core/widgets/graph","lib/features/ai_assistant/models"],"units":240,"over_33ms":0,"frames":300,"fps":59.02,"build_ms":{"avg":0.15,"p90":0.11,"p99":2.29,"max":4.84},"raster_ms":{"avg":3.37,"p90":4.29,"p99":4.92,"max":7.03},"total_ms":{"avg":5.49,"p90":6.66,"p99":11.86,"max":16.77},"over_16ms":1,"sweep":{"frames":593,"fps":59.3,"build_ms":{"avg":0.17,"p90":0.34,"p99":0.57,"max":1.21},"raster_ms":{"avg":2.5,"p90":4.35,"p99":6.24,"max":6.89},"total_ms":{"avg":4.52,"p90":6.63,"p99":12.89,"max":30.46},"over_16ms":1}},"gates":{"folders_settle_ms_le_300":true,"files_sweep_fps_ge_55":true,"expand_no_frame_over_33ms":true,"expanded_sweep_fps_ge_55":true},"ok":true}
  ```

- Il bench della F2, rilanciato oggi sul grafo graphify di adesso (13.340
  nodi, 18.283 archi, +20% dal commit 1), due volte: `sweep.fps` 59,1 e
  58,0, `sweep.over_16ms` mediane 14 e 21, `fade.over_16ms` 13 e 4,
  `label_layouts_per_frame.max` 48. Build p99 2,7 ms e raster p99
  9,9–10,7 ms: i frame in ritardo non vengono da build né da raster (il
  totale p99 è 24,5 ms). Il codice sul percorso del bench non è cambiato
  da `19fb4a7`, il cui run di stamattina dava 0. Il gate di §12
  (`sweep.over_16ms` ≤ 3) **oggi non regge**: da rimisurare a macchina
  ferma (§15.4). La seconda riga:

  ```json
  {"bench":"graph_canvas","nodes":13340,"edges":18283,"parse_ms":75,"data_ms":8,"viewport":{"w":2088,"h":1625,"dpr":1.0},"refresh_hz":59.962,"label_budget":48,"label_fade_steps":4,"fit_scale":0.27,"label_fade_end":0.27,"label_layout_us":22.54,"label_budget_suggested":48,"fit_us":{"computed":105,"paints":139,"avg":17.28,"p99":38.0,"max":52},"fit_small_us":{"avg":10.61,"max":330},"runs":3,"hover":false,"layout_ms":2334,"layout_frames_received":106,"layout":{"frames":141,"fps":60.41,"build_ms":{"avg":0.46,"p90":0.65,"p99":1.74,"max":5.36},"raster_ms":{"avg":10.99,"p90":11.51,"p99":16.58,"max":23.64},"total_ms":{"avg":13.69,"p90":14.14,"p99":29.06,"max":29.11},"over_16ms":11},"fade":{"frames":300,"fps":60.0,"over_16ms":4,"over_16ms_runs":[4,2,6],"build_ms_p99":1.38,"raster_ms_p99":12.49,"total_ms_p99":16.74,"total_ms_max":31.25,"label_layouts_per_frame":{"avg":2.06,"p99":48.0,"max":48}},"sweep":{"frames":580,"fps":58.0,"over_16ms":21,"over_16ms_runs":[21,20,23],"build_ms_p99":2.73,"raster_ms_p99":9.94,"total_ms_p99":24.55,"total_ms_max":26.71,"label_layouts_per_frame":{"avg":8.44,"p99":45.0,"max":48}},"label_layouts_per_frame":{"avg":6.27,"p99":48.0,"max":48},"labels_per_frame":{"avg":102.1,"p99":182.0,"max":186}}
  ```

**`dart run tool/graph_lod_stats.dart --runs=3`**, all'ultimo commit
(JIT; scansione = mediana di 3 in isolate; build = mediana di 9;
spostamento = mediana delle unità non aperte dopo ciascuna delle 6
aperture, in `linkDistance`; gruppi = i 12 di «Per area» e «Per
linguaggio», mediana di 9):

| Progetto | File (codice · test · doc) | Archi | Scansione | Unità Cartelle / File | Build | Nomi cartelle (max, tagliati) | Spostamento: oggi · tenendo 60 tick | 12 gruppi |
|---|---|---|---|---|---|---|---|---|
| BrainiacPlus (worktree) | 926 (455 · 392 · 79) | 3.245 | 27 ms | 88 / 455 | 0,97 / 2,64 ms | 26, 0 | 2,03 · 0,98 | 0,89 ms |
| bp | 324 (244 · 39 · 41) | 510 | 7 ms | 59 / 244 | 0,26 / 0,82 ms | 28, 1 | 1,33 · 0,74 | 0,18 ms |
| lumenbistro | 396 (284 · 46 · 66) | 776 | 8 ms | 63 / 284 | 0,28 / 0,63 ms | 28, 1 | 1,30 · 0,62 | 0,23 ms |
| verdeurbano | 889 (597 · 161 · 131) | 2.308 | 18 ms | 98 / 597 | 0,40 / 1,21 ms | 26, 0 | 1,46 · 0,79 | 0,28 ms |
| rete7 | 41 (37 · 2 · 2) | 13 | 1 ms | 16 / 37 | 0,04 / 0,07 ms | 17, 0 | 0,68 · 0,26 | 0,02 ms |

- Budget rispettati ovunque: scansione ≤ 250 ms per 1.000 file, build ≤
  5 ms per 1.000 file, `codeCarry` ≤ 1,1 ms, 12 gruppi ≤ 30 ms (lo
  stesso ordine della memoria sintetica: 5,8 ms su 11k nodi, commit 7).
- Test e documenti a 0 fra le unità con i filtri di default; nessun file
  che un'area di «Per area» colora fuori dalla sua cartella.
- Le aree di «Per area»: BrainiacPlus `lib/features`, `lib/core`,
  `scripts`, `tool`, `android/app`, `lib/routes`; lumenbistro
  `lib/presentation`, `lib/data`, `lib/core`, `windows/runner`,
  `supabase/functions`, `ios/Runner`.

### 15.2 A mano (PNG con i font veri)

Al posto della sessione in app di §12.4, ogni commit visibile è stato
disegnato in PNG con il widget vero e i font veri (DejaVu Sans Mono,
Roboto, Lucide) a 460×380, 800×600, 1280×720 e 1440p, e sui progetti
veri (lumenbistro, bp, verdeurbano, rete7, questo repo). Le
immagini stanno negli scratch `/tmp/claude-1000/c21`, `c23`, `c24`.

- Panoramica per cartelle con i colori di «Per area», le etichette piene
  al primo fit (45 a 1280×720, 81 a 1440p).
- Ricerca di un file dentro una cartella chiusa: Invio apre la cartella,
  seleziona e centra.
- Vicinato di `source_graph.dart` a profondità 2 e i suoi 79 simboli dal
  `graphify-out/` vero di questo repo; Entranti e Uscenti spenti col motivo
  su un progetto Python.

### 15.3 Scostamenti dal piano

Ogni commit li elenca nel suo messaggio. Quelli che cambiano il disegno:

- **Scansione**: le direttive Dart si leggono con un piccolo lexer della
  testa del file, non con la regex multilinea, che prendeva anche righe
  dentro commenti e stringhe. Il prefisso `test_` vale solo fuori dal
  Dart.
- **Riavvio tiepido**: ad alpha 0,3 i nodi portati si muovono 0,47–0,58
  volte quelli di un avvio a freddo, non meno della metà (commit 5); il
  test vincola quello che regge.
- **Spostamento dopo un'apertura**: il gate di §4.4 (≤ 1 `linkDistance`)
  regge solo tenendo fermi per 60 tick le unità portate. `graph_lod_stats`
  misura le due varianti; il canvas non applica ancora il ripiego (§15.4).
- **Lingua di query**: un valore di `path:` che comincia con «/» si
  confronta dall'inizio del path, come in un `.gitignore` (commit 23).
  Nel codice i path partono dalla cartella del progetto, così «Per area»
  è `path:/lib/core/` e non colora `pkg/lib/core/`.
- **«Filtra» sul codice** tiene i file e le librerie che la query prende;
  una cartella non tiene né toglie i suoi file.
- **Ricerca sul codice**: conta file, bolle di cartella, librerie e
  simboli che la vista può mostrare; una cartella aperta conta per i suoi
  file. Ordine: codice, librerie, test e documenti, cartelle, simboli.
- **«Per area»** si calcola sul solo codice che «Filtra» tiene: accendere
  «Test» non rimescola i colori. Una cartella viene dopo quelle che
  contiene, perché vince il primo gruppo.
- **Bolle**: il resto (i file senza gruppo) conta nella maggioranza e
  perde i pareggi con un gruppo.
- **Simboli**: sempre collegati al loro file, più gli archi di graphify;
  nella lingua di query il campo `relation:` prende anche le relazioni di
  graphify. Il badge di freschezza parla di simboli («simboli:
  aggiornati / di N commit fa / assenti / illeggibili»).
- **⤢ con un file aperto** apre il Vicinato del file alla profondità della
  mappa, con la sua cartella aperta sotto. Una vista ritrovata cambia solo
  se il file aperto è un altro da quello lasciato selezionato.
- **Componenti condivisi**: la riga di ricerca e la legenda della memoria
  sono diventate `GraphSearchRow` e `GraphLegend`, usate da tutte e due le
  schermate. La barra d'info passa alle icone quando i nomi delle azioni
  non ci stanno.
- **Forze**: il canvas riceve i cursori al più ogni 100 ms (un batch),
  non dopo 100 ms di pausa, perché il grafo deve allargarsi mentre il
  cursore si muove.

### 15.4 Aperto

- ~~Il ripiego dello spostamento (le unità portate ferme per 60 tick dopo
  un'apertura) non è nel canvas: aprire una cartella sposta le altre di
  1,3–2 `linkDistance` sui progetti grandi. Serve un comando di layout
  con maschera e tick, in tutti e due i runner e nel fake.~~ Risolto in
  §18.
- ~~`sweep.over_16ms` sopra 3: 9 sul livello File del codice (mediana di 3)
  e 14–21 sul grafo intero oggi, con build e raster nel budget. Da
  rimisurare a macchina ferma prima di cercare una causa nel codice.~~
  Risolto in §19: la causa non era nel codice del grafo.
- In una finestra di 460×380 la schermata del codice lascia alla mappa
  ~100 px: intestazione, legenda su due righe, ricerca, striscia e barre.
  Vale anche per la memoria.
- ~~Un salvataggio nell'editor o la fine di una run dell'agente non
  rileggono i sorgenti: la mappa cambia al ritorno alla finestra.~~
  Risolto in §17.
- Le tre domande di §13 restano dell'utente; per ora `~/BrainiacPlus` non
  è una radice dei progetti, quindi i simboli si vedono solo sui progetti
  con `graphify-out/` (oggi nessuno di quelli elencati).

## 16. Revisione della F3b (2026-10-12)

Quattro critiche (correttezza, prestazioni, UX, test) sulla F3b, 32
rilievi passati da uno scettico. **31 corretti, 1 era il riepilogo
dell'accettazione** (registrato qui). Nessuno respinto. Tre gate verdi a
ogni commit; all'ultimo 4.164 test. Nessuna dipendenza nuova, nessun file
locked toccato. Dove questa sezione contraddice le precedenti, vale
questa.

### 16.1 Cosa cambia nel disegno

- **Piattaforme** (§2.5, §4.1, F3B-UX-01). In un progetto il cui pubspec
  usa Flutter (`sdk: flutter` o la sezione `flutter:`), i file sotto
  `android/`, `ios/`, `linux/`, `macos/`, `windows/`, `web/` in cima, e i
  plugin registrant generati ovunque, sono `SourceKind.platform`: spenti
  di default come Test e Documenti, dietro l'interruttore «Piattaforme»
  di «Filtri» (solo dove ce ne sono; `platforms` nel JSON; `type:platform`,
  `type:piattaforma`). Non contano per il livello di partenza né per «Per
  area», e la mappa del codice li lascia fuori. `dist/` si salta come
  `build/`. La fixture `brainiac.json` è anteriore al campo `flutter` e
  si legge come un progetto Dart semplice.
- **Import relativi da `lib/`** (§4.1, F3B-R3): i `..` si fermano a `lib/`,
  come risolve Dart `package:<nome>/…`. Fuori da `lib/` o senza nome di
  pacchetto, salire sopra il progetto resta «da nessuna parte».
- **Nomi** (§4.2, F3B-UX-03/04): ogni nome sta in 28 caratteri, che DejaVu
  Sans Mono disegna nei 180 px della scena; prima perdono la fine i
  segmenti iniziali, poi un ultimo segmento troppo lungo perde il mezzo e
  tiene la coda (`event_registr…_provider.dart`). Due nomi uguali tengono
  il primo, l'ultimo e i segmenti che li distinguono
  (`lib/…/ai_assistant/models`); se differiscono dentro un segmento
  tagliato, mostrano dove. Anche le librerie. «L'ultimo segmento resta
  intero» cede dove non ci sta.
- **Tetto** (§4.2, F3B-R5, PERF-01/02, TQ-07): `fitOpenings` diventa
  `fitCodeView`, che conta le unità come le costruisce la vista (i file
  di un'apertura, i simboli mostrati da un file, quelli di una cartella
  che si chiude) e, oltre i 2.000, toglie prima i simboli dei file più
  vecchi, poi le aperture più vecchie (mai una che i filtri nascondono),
  per ultimo quello che l'azione aggiunge. Vale per «Apri la cartella»,
  la ricerca, «Mostra i simboli» (anche dal Vicinato, contro i livelli) e
  ⤢ su un file. Lo snackbar dice cosa è andato.
- **Aperture e filtri** (§2.3, F3B-R1, TQ-01): un'apertura cade solo se la
  sua cartella non c'è più; una che i filtri nascondono resta, non si
  elenca nella striscia, e torna aperta quando si vede.
- **Conti d'import nel Vicinato** (§2.6, F3B-R2): «importa X, importato da
  Y» conta gli archi fra i file che i filtri tengono, disegnati o no
  (`countsExcludedFiles`); grandezza e rango seguono.
- **Stati** (§2.7, F3B-R6, UX-07, UX-09): «Gli import non si leggono…» e i
  comandi disabilitati solo per un progetto senza Dart che mostra codice;
  un progetto Dart senza archi dice «Nessun file del progetto ne importa
  un altro» e tiene Frecce, Entranti e Uscenti. Lo stato vuoto «solo test
  e documenti» ha «Mostra test e documenti». La scansione fallita dice
  perché in italiano («la cartella non c'è più», «permesso negato», «non
  è una cartella», «errore del sistema (codice N)»), con le parole del
  sistema nel tooltip.
- **Ritorno dall'editor** (§15.3, F3B-R7): la vista ritrovata si confronta
  con il file del nodo lasciato selezionato, anche quello di un simbolo.
- **«Azzera filtri»** sulla striscia di una radice nascosta (F3B-R4)
  accende anche l'interruttore che serve al suo tipo (Librerie, Test,
  Documenti, Piattaforme).
- **graphify al ritorno in primo piano** (F3B-PERF-03): se `graph.json` e
  il pubspec hanno data e misura di prima, resta la stessa istanza (tenuta
  debolmente): niente simboli, query, maschere e vista rifatti sul thread
  UI.
- **Mappa del codice** (§2.4, F3B-UX-02, UX-08): il nodo progetto si
  aggancia con `partOf` al file aperto (o al più collegato) e ai file
  senza archi fra quelli mostrati. «+N» conta i file di codice che ⤢
  mostra con i filtri di default: attorno a un file, il suo Vicinato fatto
  solo di codice meno il codice già sulla mappa (lumenbistro: «+86», prima
  «+90» per 86).
- **Finestra stretta** (§15.4, F3B-UX-05/06): l'inset in basso del fit si
  ferma dove la mappa terrebbe meno di 2·`fitPadding` + 40 px (oltre,
  striscia e barra coprono il fondo della mappa); sotto i 700 px
  l'intestazione è «CODICE ‹progetto›», senza conteggi né badge dei
  simboli.
- **«Apri la cartella»** (F3B-UX-10) seleziona il file più collegato della
  cartella e lo screen reader sente «Aperta ‹cartella›: N file»
  (`SemanticsService.sendAnnouncement`).

### 16.2 Verifica

- **Mutazioni**, su una copia del repo: i 30 mutanti sopravvissuti alla
  revisione (27 nominati dai rilievi, più `sg_newline_string`,
  `sg_fromjson_odd` e `cv_carry_nan_known`), o il loro equivalente sul
  codice di adesso, muoiono tutti. I nuovi test: carry su un ricaricamento, link alle librerie nel Vicinato, rango
  delle librerie oltre il tetto, impronta con un solo import rotto, URI
  `file:`/`http:`, cartelle ripiegate contate una volta, ordine della
  palette, confine 14/15, etichette fissate piene e una volta sola,
  `sameContent` con le sole fissate, isolate di una scansione cancellata
  (anche mentre nasce), livello File (ricerca, «Chiudi la cartella», ✕ su
  «Chiuse», «File» dal Vicinato), Forze in un batch, stessa istanza dopo
  un ricaricamento uguale, simboli più vecchi del file, simbolo oltre i
  primi 120.
- **Nomi**: su lumenbistro, bp, verdeurbano, brainiac-keynote, rete7,
  hello_word, questo repo e la sua fixture, a tutti e due i livelli con
  ogni interruttore acceso e spento, 0 etichette che la scena taglia e 0
  uguali, misurate con il font vero.
- **Tetto**: rigiocando la ricerca `type:symbol` 200 volte su questo repo
  con il `graphify-out/` vero, al più 1.992 unità al livello Cartelle e
  2.000 al livello File, mai più di una cartella richiusa per passo, il
  nodo raggiunto sempre sulla mappa.
- **`graph_lod_stats --runs=3`** (JIT), dopo «Piattaforme»:

  | Progetto | File (codice · test · doc · piattaforme) | Archi | Irrisolti | Unità Cartelle / File | Build | Spostamento: oggi · tenendo 60 tick | Aree «Per area» |
  |---|---|---|---|---|---|---|---|
  | BrainiacPlus (worktree) | 927 (442 · 393 · 79 · 13) | 3.259 | 0 | 82 / 442 | 1,02 / 3,12 ms | 1,98 · 0,95 | lib/features, lib/core, scripts, tool, lib/routes, go_backend |
  | bp | 324 (214 · 39 · 41 · 30) | 511 | 0 | 45 / 214 | 0,25 / 0,48 ms | 1,33 · 0,82 | lib/presentation, lib/data, lib/core, supabase/functions, lib/notifications, lib |
  | lumenbistro | 396 (254 · 46 · 66 · 30) | 777 | 0 | 49 / 254 | 0,18 / 0,43 ms | 1,51 · 0,57 | lib/presentation, lib/data, lib/core, supabase/functions, lib/config, scripts |
  | verdeurbano | 889 (566 · 161 · 131 · 31) | 2.309 | 0 | 84 / 566 | 0,39 / 1,28 ms | 1,41 · 0,78 | lib/presentation, lib/data, lib/core, supabase/functions, lib/config, scripts |
  | rete7 | 41 (6 · 2 · 2 · 31) | 13 | 0 | 2 / 6 | 0,01 / 0,01 ms | 0,31 · 0,12 | lib/game, lib |

  Gli import irrisolti scendono a 0 (prima 1 su lumenbistro, bp e
  verdeurbano, 5 archi persi qui).
- **A mano, PNG con i font veri** (DejaVu Sans Mono, Roboto, Lucide) a
  460×380, 600×400, 800×600, 1280×720 e 2560×1440: rete7 parte dai suoi 6
  file del gioco; lumenbistro da 49 cartelle; un progetto di soli `.md` e
  uno Dart a un file dicono la cosa giusta; nomi distinti sui registrant
  di hello_word; scansione di una cartella sparita; Vicinato a 460×380.

### 16.3 Ancora aperto

- **Pannello flottante 460×380 sui dati veri** (§12.4, F3B-ACCEPTANCE):
  su lumenbistro attorno a `order_detail_screen.dart`, a profondità 1,
  ora i nomi sono 17 dei 19 file: quello aperto e 16 dei suoi 18 vicini
  (prima 12 e il nodo progetto). «14 nomi su 14» regge sul sottografo di
  graph-200; con 18 vicini la stella non ha posto per tutti: in cima e in
  fondo i nomi si toccano.
- **Finestra stretta**: a 460×380 con il Vicinato la mappa non è più un
  punto (scala 0,02 → 0,39, 4 nomi), ma resta stretta: intestazione,
  legenda su due righe e ricerca prendono 170 px. Vale anche per la
  memoria, che questa revisione non tocca.
- ~~I due sotto-gate di §12.2 già registrati in §15.1 e §15.4 restano:
  `over_16ms` del livello File (mediana 9, gate ≤ 3) e lo sweep della F2
  (14–21)~~ (risolti in §19); ~~lo spostamento dopo un'apertura (1,3–2 `linkDistance`, gate
  ≤ 1) regge solo tenendo fermi i nodi per 60 tick, che il canvas non fa
  ancora~~ (risolto in §18). Nessuna di queste revisioni tocca il
  percorso del bench.

### 16.4 Commit

| Rilievi | Commit |
|---|---|
| R3 | `a9ce74d` |
| R1, TQ-01 | `2b8c8e8` |
| R2 | `b2741b9` |
| R5, PERF-01, PERF-02, TQ-07 | `ff11aa2` |
| R4 | `6ebb46d` |
| R7 | `ef93686` |
| R6, UX-07 | `112b2f7` |
| PERF-03 | `84915be` |
| UX-01 | `5aec8dc`, `e4b79fa` (`graph_lod_stats` su rete7) |
| UX-03, UX-04 | `6f34e60` |
| UX-02 | `387b939` |
| UX-08 | `2b3a186` |
| UX-05, UX-06 | `5db8436` |
| UX-09, TQ-05 (scanner in linea) | `1b8a8d5` |
| UX-10 | `5a7f57c` |
| TQ-02, TQ-03, TQ-11 | `620aa61` |
| TQ-08 | `11e6efa` |
| TQ-05 | `da0bfd0` |
| TQ-03 (schermata), TQ-04, TQ-06, TQ-09, TQ-10 | `f4987ea` |
| (`cv_carry_nan_known`) | `c59167e` |
| ACCEPTANCE | questo documento |

## 17. Rilettura dopo una scrittura (2026-10-12)

Chiude il quarto punto di §15.4. Prima la mappa del codice e il grafo del
codice a tutto schermo rileggevano i sorgenti solo al ritorno alla
finestra, alla fine di un comando della console e dopo init e sync di git:
un salvataggio nell'editor del pannello, o un agente che scriveva nel
progetto, li lasciava sui file di prima.

### 17.1 Disegno

- **Chi lo dice.** `SourceChanges` (`lib/core/graph/source_changes.dart`,
  Dart puro; il provider in `source_changes_provider.dart`) è dove l'app
  dice cosa ha scritto: un file (`wroteFile`) o una cartella in cui è
  girato un comando (`ranIn`). Lo dicono:
  - l'editor del pannello del codice, a ogni salvataggio (bottone o
    Ctrl+S);
  - l'executor degli agenti, l'imbuto di ogni strumento: il file di un
    `write_file` o `edit_file` che l'ha cambiato, e la cartella di un
    `run`, fallito o no (può aver scritto prima di fallire). Vale per la
    chat, i passi del piano, la coda in background e i sotto-compiti di un
    team, perché passano tutti da `buildAgenticRunner`. La modalità Piano,
    un contenuto identico, una scrittura rifiutata o fallita, un comando
    bloccato non dicono niente;
  - «Annulla le modifiche», in chat e nel pannello degli agenti: ogni file
    rimesso o tolto (un file creato dalla run compariva sulla mappa e
    restava dopo l'annullamento).
- **Chi ascolta.** `projectSourceGraphProvider` di ogni progetto guardato.
  Un cambiamento lo riguarda se è un file sotto la sua radice che la
  scansione legge (`sourceScanReads`: il `pubspec.yaml` in cima, o un
  sorgente fuori dalle cartelle che la camminata salta; non `.brainiac/`,
  `build/`, `graphify-out/`, le cartelle col punto, le immagini), oppure
  una cartella che è il progetto, sta dentro di lui o lo contiene (un
  comando nella cartella dei progetti può aver scritto in tutti).
- **Quando.** `projectSourceRescanPause` = 500 ms dopo l'ultima scrittura
  della raffica: i file di una risposta, un comando dopo una scrittura,
  due Ctrl+S sono una lettura sola. La rilettura cancella quella ancora in
  corso e, durante la nuova, resta il grafo di prima («aggiorno…» nel
  grafo del codice, la mappa vecchia nel pannello).
- **Nessuno che guarda.** Nei 30 s in cui il grafo resta senza vista
  (`projectSourceGraphKeepAlive`) una scrittura non legge niente: invalidarlo allora lo lascerebbe
  subito, e chi torna partirebbe da una mappa vuota. Si segna, e si
  rilegge al ritorno, dal grafo di prima. Oltre i 30 s il grafo è già
  lasciato e la prima vista lo legge comunque.
- **La vista resta.** Il resto c'era già: il grafo del codice confronta la
  `fingerprint` (una rilettura uguale non cambia niente), porta le
  posizioni per chiave (`codeCarry`, layout tiepido), tiene le aperture
  (cade solo quella di una cartella sparita), la selezione e il Vicinato;
  la mappa porta le posizioni per chiave (`KeyedGraphCanvas`). I test
  nuovi lo fissano per una scrittura.
- **La mano resta.** Una rilettura che cambia la mappa riavvia il layout
  mentre l'utente può averla in mano. `KeyedGraphCanvas` dice al canvas
  dove sta ogni chiave di prima (`GraphCanvas.reindex`): un nodo
  trascinato resta sotto il puntatore (il layout nuovo si scalda e lo
  fissa di nuovo lì), un vicinato acceso resta acceso attorno allo stesso
  nodo, una sosta in corso riparte, un pan va avanti. Finisce solo un
  gesto il cui nodo non c'è più. Prima il riavvio lasciava il nodo e
  spegneva il vicinato.

### 17.2 Misure

Scansione in isolate (JIT, file system in cache, mediana di 7):
BrainiacPlus 931 file 24 ms, verdeurbano 889 file 17 ms, lumenbistro
396 file 7 ms, bp 324 file 4 ms, rete7 41 file < 1 ms. La pausa di
500 ms pesa più della lettura: una scrittura si vede sulla mappa in circa
mezzo secondo.

### 17.3 Fuori, di proposito

- La **finestra staccata di un documento** è un altro processo: il suo
  salvataggio arriva al ritorno alla finestra principale, come prima.
- Gli strumenti MCP e `package` non dicono cosa scrivono; `verify`
  controlla e non scrive sorgenti.
- La fine di un compito in chat rilegge il piano, non lo stato git: le
  «modifiche in sospeso» del pannello GIT restano a prima della run fino
  al ritorno alla finestra. Da fare a parte.

### 17.4 Commit

| Cosa | Commit |
|---|---|
| `SourceChanges`, rilettura con pausa nel provider, test di mappa e grafo | `63fef8e` |
| Salvataggio nell'editor del pannello | `0277209` |
| Scritture e comandi degli agenti (chat, piano, background, team) | `deb4de6` |
| «Annulla le modifiche» | `1259345` |
| Questo documento | `85da474` |
| La mano resta su un riavvio (trascinamento, pan, vicinato) | `41e6e0a` |

## 18. Spostamento dopo un'apertura e anello lontano (2026-10-12)

Chiude il primo punto di §15.4 e quello sullo spostamento di §16.3, e
l'anello delle cartelle senza import nella panoramica per cartelle. Dove
questa sezione contraddice le precedenti (§4.4, §15.3), vale questa.

### 18.1 Disegno

- **Tenuta.** `ForceLayout.hold(maschera, ticks:)` ferma i nodi della
  maschera dove sono per i prossimi `ticks` tick, poi li lascia; finisce
  prima se il layout si assesta o a un `reheat` (un trascinamento: la mano
  prende tutta la mappa). Un `pin` o un `unpin` su un nodo tenuto lo
  toglie dalla tenuta; un nodo già fissato non si tiene, e il suo pin
  resta. `LayoutInput.held` e `holdTicks` la portano in tutti e due i
  runner (una maschera della lunghezza sbagliata arriva sullo stream come
  errore, come le posizioni di partenza); il fake li registra negli input.
- **Chi si tiene.** A un riavvio tiepido `KeyedGraphCanvas` tiene le
  chiavi che partono esattamente dov'erano sulla mappa (portate dal carry,
  o rimesse lì dalla memoria), per `warmHoldTicks` = 60 tick
  (`GraphCanvas.held`). Una chiave che il carry o il seed spostano, o che
  non era sulla mappa, è libera; un avvio a freddo non tiene niente. Vale
  per ogni `KeyedGraphCanvas`: grafo del codice, mappa, memoria.
- **Perché 60 tick e non alpha 0,1** (§4.4 lasciava la scelta ai numeri):
  60 tick sono il primo quarto dei 248 di un riavvio tiepido, mentre alpha
  scende da 0,3 a ~0,075. Più tick abbassano ancora lo spostamento ma
  stringono i file aperti contro unità che non si muovono; alpha 0,1 senza
  tenuta non regge il gate (§18.2).
- **Anello lontano.** Al livello Cartelle le cartelle che nessun import
  Dart raggiunge (`scripts`, `go_backend`, `supabase/functions/*`,
  `tool/mcpb`) e le isole di cartelle che si importano solo fra loro (qui
  `core/network` con `settings/controllers`) non hanno archi verso il
  gruppo principale. Con la gravità uniforme di d3 la carica del gruppo le
  spinge su un anello lontano, che decide il fit: il gruppo Dart resta
  piccolo in mezzo, i nomi uno sull'altro. La tenuta non c'entra (agisce
  dopo un'apertura): serve una gravità per unità.
  - `ForceLayoutParams.detachedGravity` moltiplica la gravità dei nodi
    fuori dalla componente connessa più grande, calcolata una volta dagli
    archi. Con 1 (il default) è d3, bit per bit; niente cambia dove nessuna
    componente è più grande di tutte le altre (una sola, nessun arco, due
    uguali). Arriva al layout che gira con `updateParams`, come le altre
    forze.
  - `CodeGraphView.detachedGravity` è `foldersDetachedGravity` = 2 al
    livello Cartelle (anche con cartelle aperte), 1 al livello File e nel
    Vicinato. La schermata la mette sopra le «Forze» dell'utente; memoria e
    mappa del codice restano a d3.
- **Strumenti.** `graph_lod_stats` misura lo spostamento attraverso
  `ForceLayout.hold` e con le forze della schermata (`held` con gate ≤ 1,
  `unheld` per confronto) e stampa `far_ring` (gate: lato ≤ 1,5). Il bench
  `MODE=lod` monta il canvas con le stesse forze.

### 18.2 Misure

**Spostamento** (`graph_lod_stats --runs=3`, JIT): mediana delle unità
non aperte dopo ciascuna delle 6 aperture, in `linkDistance`, la
peggiore e (fra parentesi) tutte e sei insieme.

| Progetto | Prima (d3, senza tenuta) | Senza tenuta, con l'anello a 2 | Oggi (tenuta 60 tick) |
|---|---|---|---|
| BrainiacPlus (worktree) | 1,99 (3,63) | 1,83 (3,22) | 0,86 (2,75) |
| bp | 1,33 (2,97) | 1,42 (2,87) | 0,89 (2,16) |
| lumenbistro | 1,51 (2,98) | 1,45 (2,92) | 0,54 (1,75) |
| verdeurbano | 1,41 (3,98) | 1,33 (3,15) | 0,80 (2,65) |
| rete7 | 0,31 | 0,31 | 0,12 |

Le varianti, misurate in scratch con la gravità di d3 sulle stesse
aperture («coppie» = unità a meno di ¼ di `linkDistance` dopo ciascuna
apertura, su verdeurbano):

| Variante | Apertura peggiore | Coppie |
|---|---|---|
| Senza tenuta | 1,33–1,99 | 0–5 |
| Tenuta 60 tick | 0,57–0,90 | 3–10 |
| Tenuta 90 tick | 0,34–0,61 | 7–11 |
| Tenuta 120 tick | 0,21–0,39 | 10–28 |
| Alpha 0,1 | 0,79–1,15 (no su 3 progetti su 4) | 3–14 |
| Alpha 0,1 e tenuta 60 tick | 0,34–0,58 | 13–26 |

**Anello** (panoramica per cartelle a riposo da freddo; nomi = etichette
che `CodeGraphScreen` disegna a 1280×720 con i font veri, PNG in
`/tmp/claude-1000/hold/png`):

| Progetto | Unità fuori dal gruppo | Lato di tutte / del gruppo: d3 → 2 | Nomi |
|---|---|---|---|
| BrainiacPlus | 8 | 1,60 → 1,18 | 42 → 57 |
| bp | 3 | 1,64 → 1,27 | 36 → 41 |
| lumenbistro | 7 | 2,18 → 1,44 | 36 → 40 |
| verdeurbano | 9 | 2,21 → 1,44 | 40 → 49 |

- Con 2 l'unità staccata più vicina a un'altra resta a ≥ 0,92
  `linkDistance` (1,06 con d3). Con 3 il lato scende a 1,08–1,30, ma
  un'unità staccata arriva a 0,43 `linkDistance` da un'altra e i nomi si
  sovrappongono (`functions/ra-sync` su `lib/config` in lumenbistro).
- Al livello File l'anello è già vicino (1,09–1,47 con d3) e 2
  porterebbe i file staccati a 0,34–0,78 `linkDistance` dentro il bordo
  del gruppo, come se ne facessero parte: lì resta 1.

**Bench** `MODE=lod`, `--profile`, finestra 2088×1625, seconda istanza
accanto all'app, tre run: assestamento Cartelle 23 · 25 · 22 ms; sweep
File 60,0 · 59,6 · 56,7 fps; `expand` senza frame oltre 33 ms (peggiore
12,3 · 11,4 · 24,6 ms); sweep con 6 cartelle aperte 60,0 · 60,0 · 58,5
fps. I quattro gate reggono in tutti e tre. Il refresh letto era 49,9 Hz
(59,96 nelle misure di §15.1).

### 18.3 Fuori, di proposito

- Il grafo della memoria tiene la gravità di d3: i nodi senza archi di
  graphify restano sull'anello, come in Obsidian. Nessuno l'ha chiesto.
- ~~`over_16ms` sopra 3 (§15.4) resta: negli sweep di questi run 1–30, con
  l'app dell'utente accesa sulla stessa macchina. Va rimisurato a macchina
  ferma, come già scritto.~~ Risolto in §19.

### 18.4 Commit

| Cosa | Commit |
|---|---|
| Tenuta delle unità portate dopo un'apertura | `b11fe6c` |
| Gravità delle unità fuori dal gruppo al livello Cartelle | `0d3fa43` |

## 19. Frame in ritardo: il thread della UI (2026-10-12)

Chiude il secondo punto di §15.4, il terzo di §16.3 e il secondo di
§18.3. Il gate `over_16ms` ≤ 3 dello sweep File non si abbassa: regge.

### 19.1 Causa

- **Dove si perde il tempo.** Il bench ora divide ogni frame oltre 16 ms
  in `vsync_ms` (dal tick del vsync all'inizio del build), build,
  `queue_ms` (dalla fine del build all'inizio del raster) e raster. Nei
  frame in ritardo dello sweep File il build è 0,05–0,9 ms, la coda
  0,03 ms, il raster 1,4–9,4 ms; il vsync 14–20 ms. Il frame parte tardi,
  non dura troppo.
- **Chi tiene occupato il thread.** Da Flutter 3.41 l'embedder Linux fa
  girare l'isolate della UI sul thread principale di GTK. Lo stesso thread
  mette a schermo ogni frame: lo swap GL di GTK lì aspetta in `poll()`
  sulla connessione X l'evento dell'estensione Present, fino a un vblank
  (strace del thread principale: attese di 4–14 ms subito dopo una
  `PresentNotifyMSC`). Il vsync di Flutter su Linux è un timer a 60 Hz
  messo nello stesso ciclo GLib: un tick che cade dentro l'attesa fa
  partire il suo frame 10–20 ms dopo. Nella timeline della VM il thread
  della UI in quel buco non fa niente di tracciato.
- **Perché i numeri ballavano.** Quanto spesso un tick cade nell'attesa
  dipende dalla fase fra il timer a 60,000 Hz e lo schermo a 59,96 Hz,
  che gira in ~26 s. Lo stesso build dava 0 un giorno e 14–21 un altro, e
  la F2 nello stesso giorno 8 · 9 · 26 nello sweep e 107–114 nel `fade`.
  Su questa workstation c'è anche uno schermo a 49,93 Hz: la finestra di
  2088×1625 sta su tutti e due, e `refresh_hz` cambiava fra un run e
  l'altro con il posto che le dava il window manager.
- **Escluso, sugli stessi frame** (timeline della VM, sweep File): GC (13
  scavenge in 10 s, al più 0,39 ms), semantica (fase SEMANTICS p99 0,15
  ms, max 0,77), piazzamento delle etichette e layout del testo (dentro il
  build, p99 < 1 ms), allocazioni di LOD, gruppi e filtri (idem).

### 19.2 Correzione

- `linux/runner/my_application.cc` imposta
  `FL_UI_THREAD_POLICY_RUN_ON_SEPARATE_THREAD`, la rinuncia che Flutter
  documenta per questo cambio, prima di `fl_view_new`. Vale per tutta
  l'app, non solo per il grafo: l'attesa di GTK non trattiene più la
  produzione dei frame, e il vsync perde anche il millisecondo di
  arrotondamento di `g_timeout_add` (overhead da 1,7 a 0,05 ms).
- `test/linux/runner_ui_thread_policy_test.dart` tiene la chiamata al suo
  posto: `flutter create` scrive il runner senza.
- L'app non chiama GTK con `dart:ffi`, e i suoi plugin Linux
  (`desktop_drop`, `desktop_multi_window`, `flutter_secure_storage_linux`,
  `gtk`, `url_launcher_linux`) parlano per canali, che cambiano thread da
  soli.
- `graph_canvas_bench` stampa `vsync_ms`, `queue_ms` e `late`, e nella
  testata dice di spostare la finestra sullo schermo a 60 Hz prima di
  ridimensionarla (`xdotool windowmove <id> 0 0`).

### 19.3 Misure

`--profile`, Skia, 2088×1625 sullo schermo a 59,96 Hz, seconda istanza
accanto all'app (la F2 ad app chiusa, prima e dopo), tre run.

| Fase (`MODE=lod`, 82 cartelle / 442 file) | Prima | Dopo | Gate |
|---|---|---|---|
| Sweep Cartelle, `over_16ms` | 3 · 2 · 9 | 0 · 0 · 0 | |
| Sweep File, `over_16ms` | 7 · 3 · 18 (mediana 7) | 0 · 0 · 0 | ≤ 3: sì |
| Sweep File, fps | 58,8 · 59,2 · 59,8 | 59,5 · 59,5 · 59,5 | ≥ 55: sì |
| Sweep File, totale p99 | 20,9 · 11,5 · 18,0 ms | 10,0 · 10,0 · 8,5 ms | |
| Sweep File, vsync max | 19,8 · 18,7 · 15,2 ms | 0,07 · 0,38 · 0,07 ms | |
| Sweep con 6 aperte, `over_16ms` | 3 · 3 · 3 | 0 · 0 · 0 | |
| `expand`, frame > 33 ms | 0 · 0 · 0 | 0 · 0 · 0 | nessuno: sì |

F2 sul grafo intero (13.514 nodi, un'invocazione = 3 run): `fade`
107–114 → 0 · 0 · 0, sweep 8 · 9 · 26 → 0 · 0 · 0, totale p99 dello
sweep 17,2 → 11,1 ms, vsync p99 8,2 → 0,06 ms. Build e raster p99 non
cambiano.

### 19.4 Fuori, e ancora aperto

- Le finestre staccate (`desktop_multi_window`) fanno i loro motori nel
  plugin, con la politica di default: la UI lì resta sul thread di GTK.
  Non ospitano il grafo.
- Provato con il runner vero solo attraverso il bench (stessi plugin
  registrati, tray, canale `brainiac/window`); l'app intera con il thread
  separato non è stata usata a mano.
- Non rimisurato sullo schermo a 49,93 Hz dopo la correzione (lì, prima,
  ogni frame in ritardo perdeva ~20 ms).

### 19.5 Commit

| Cosa | Commit |
|---|---|
| Il bench divide i frame in ritardo | `feca19c` |
| La UI su un thread suo, con il test di guardia | `9bc9ab9` |
| Questo documento | questo commit |
