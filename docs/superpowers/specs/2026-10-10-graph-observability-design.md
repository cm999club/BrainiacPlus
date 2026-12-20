# BrainiacPlus — Grafo unificato con Obsidian, graphify, Prometheus e Grafana

**Analisi profonda e piano d'azione** · sintesi di cinque ricerche (Obsidian, graphify, osservabilità, rendering, codebase) · stato verificato al **2026-10-10**, worktree `claude/development-status-99cbce` @ `8428044`; **revisione avversaria la sera stessa** (HEAD `9a72eae`): correzioni inline marcate «(rev.)», Fase 1 riscritta in §5, dettagli in §7.

Convenzioni: ogni fatto porta la data/versione a cui si riferisce; ciò che non ho potuto verificare è marcato **[non verificato]**. Le stime sono in PR «micro-change» (una responsabilità ciascuna, tre gate verdi) e in giornate-persona indicative. Nulla è stato modificato nel repository: questo file vive solo nello scratchpad di ricerca. **La Fase 1 in §5 è la versione rivista** (sostituisce F0+F1 della prima stesura); F2–F8 restano come traccia con gli emendamenti di §7.

---

## 1. Sintesi in dieci righe

1. **Il «nuovo grafo» non si compra, si costruisce**: nessun pacchetto pub.dev regge 10k nodi o implementa Barnes-Hut (il migliore, `graphview` 1.5.1, dichiara «small graphs»); Obsidian non ha un'API pubblica per la Graph view; cosmos/cosmograph è CC-BY-NC e vuole compute GPU. Servono ~800 righe di Dart puro: layout d3-force/ForceAtlas2 in un isolate + un `CustomPainter` batchato. Misurato qui: 9.4k nodi / 12.8k archi → **7 ms per tick**, layout completo in ~2 s senza toccare il thread UI.
2. **Prima di tutto rimettere in piedi la pipeline**: Prometheus **non risponde su `127.0.0.1:9090`** (rev.: connessione rifiutata, riconfermato). La prima stesura lo attribuiva al container `prometheus` in `Exited (255)` dal **2026-08-25** — dettaglio **[non riproducibile senza sudo: i container di `monitoring.yml` girano nel demone Docker di root, invisibili a `docker ps` dell'utente]**. Ogni dashboard Grafana, compresa quella degli agenti, è vuota; `docs/observability/README.md` descrive il setup come funzionante senza dire come accorgersi quando non lo è. Costo: minuti, ma la cartella `~/ai/compose` è fuori repo → chiedere.
3. **Un solo grafo in app, a livelli**: codice (da `graphify-out/graph.json`, 9,6k nodi / ~510 community alla revisione — i numeri cambiano a ogni rebuild dell'hook), esecuzioni (run → file scritti / comandi / strumenti / agenti / progetti dal knowledge graph), memoria (`.brainiac/memory.md`, skills, decisioni) e, sopra, le **metriche Prometheus come overlay** (raggio = run, arco = fallimenti, alone = p95). La chiave di join è il **path normalizzato** del file.
4. **Obsidian è una proiezione, non una dipendenza**: non è installato, non è headless (la CLI 1.12 e la Local REST API richiedono l'app aperta). Il vettore vincente non ha bisogno di Obsidian a runtime: scrivere un **vault** (note Markdown con frontmatter + `[[wikilink]]`, viste `.base`, board `.canvas` JSON Canvas 1.0, `.obsidian/graph.json` pre-colorato) dai dati che l'app ha già. graphify esporta già esattamente questa forma per il codice (9.926 note in 0,5 s).
5. **Grafana mostra lo stesso grafo**: endpoint JSON `nodes/edges` serviti dal server metriche esistente su `127.0.0.1:9464` → pannello **Node graph** via datasource Infinity 4.1.1 (plugin Grafana-Labs, da installare → chiedere), con fallback «zero plugin» via `label_join` su Prometheus.
6. **graphify resta la fonte del grafo codice**, ma va aiutato: nella 0.9.12 gli import Dart non si risolvono su nodi file (**0 su 1.490**, rev.) e mancano numeri di riga; un resolver in-app ricompone **1.581 archi file→file** in 21 ms (rev., rimisurato sul grafo corrente). L'upgrade a **0.9.84** (uscita oggi; licenza del repo Apache-2.0, la 0.9.12 installata è MIT) dà `source_location` (verificato in `extractors/dart.py` del branch `v8`), `exports` e `schema_version` (release 0.9.78); `community_name` e `project_path` **[non verificati: assenti da note di release 0.9.65–0.9.84 e README]**. Gli import `package:`/relativi **non sono risolti nemmeno upstream** → il resolver in-app resta anche dopo l'upgrade. → chiedere.
7. Tutto resta **loopback**: niente CDN (il viewer HTML di graphify carica vis-network da unpkg), niente WebView (plugin nativo, fuori policy), niente cloud. Le uniche nuove label metriche sono enum chiusi; il nome progetto esce dal processo solo con opt-in.
8. **Sequenza**: Fase 1 (rev.: pipeline onesta + loader graphify + resolver import + mappa del codice per vicinato + parser unico + path normalizzati; niente `GraphSource` né spostamento del file di persistenza) → F2 motore di rendering → F3 interazioni stile Obsidian + LOD per community → F4 join run↔codice + overlay metriche → F5 Grafana → F6 vault Obsidian (sospesa finché Obsidian non è installato) → F7 agente con `graphify-mcp` → F8 opzionali (upgrade graphify, exemplar/Tempo, Impeller).
9. **Criteri di accettazione misurabili** prima di dire «fatto»: layout < 3 s in isolate, pan/zoom ≥ 55 fps sul grafo completo in `--profile` (da confermare al primo prototipo: i fps **non sono ancora misurati**, solo il layout), hit-test < 1 ms, apertura < 500 ms percepiti, coverage ≥ 80 %.
10. **Decisioni che richiedono l'OK esplicito dell'utente**: riavvio/pin di Prometheus e plugin Infinity in `~/ai/compose`; upgrade graphify; installare Obsidian (AppImage/.deb, gratis); nessuna nuova dipendenza pub.dev (rev.: `graphs` 2.3.2 è fermo da 2 anni e `tools.dart.dev` non è fra i publisher della policy → servirebbe chiedere, e non serve); upgrade Flutter 3.44 → 3.47 per Impeller; container Tempo; esecuzione di `graphify update/export` dall'app (passa da CommandGuard).

---

## 2. Stato attuale di BrainiacPlus (dalle prove del codice)

### 2.1 Le tre viste a grafo

| Vista | Dove | Dati | Layout / rendering | Limiti |
|---|---|---|---|---|
| **Grafo della conoscenza** (`/knowledge-graph`) | `lib/features/ai_assistant/knowledge/knowledge_graph_screen.dart`, `knowledge_graph_view.dart` | `KnowledgeGraph` in `<cwd>/.brainiac/knowledge_graph.json`; nodi `task/file/command` (+`partOf` team), potato a **200 task** | `GraphLayout.positions`: due anelli radiali deterministici (r 0,20 task/project, r 0,42 resto), **un widget `Positioned` per nodo** (Container + BoxShadow blur 12–18 + Icon + Text + Tooltip + GestureDetector), un `CustomPainter` per gli archi, `FittedBox` min 360×240 | Nessun pan/zoom (`InteractiveViewer` non compare in lib/), nessuna fisica, nessun clustering, niente hover di vicinato; le etichette si sovrappongono oltre ~18 chip per anello a 1000 px (~35 a 1920 px); il filtro di ricerca nasconde senza ricalcolare |
| **Mappa del codice** (schermata progetto) | `lib/features/dashboard/services/project_graph_builder.dart` (86 righe, ultimo cambio 2026-07-13) | **Stella**: nodo progetto + primi **40** `lib/**/*.dart` ordinati per path + 7 file di config hard-coded Flutter/Android/Linux, tutti archi `partOf` | Stesso `GraphConstellation`; `HudPanel` «MAPPA DEL CODICE», pop-out 460×380 ma non `DetachablePanel` | Zero archi import/dipendenza, zero community, solo Dart nonostante i progetti poliglotti (`project_kind.dart`); cache per path mai invalidata (`_refreshProject` tocca solo i provider git) |
| **Storico esecuzioni** (`/agent-runs`) + `DayRecap` + MCP `agent_runs` | `agent_runs_screen.dart`, `agent_runs_provider.dart`, `day_recap.dart`, `brainiac_mcp_server.dart` | Stessi nodi task | Lista + sheet di dettaglio (`showRunDetailSheet`, condiviso col grafo) | **Due parser** delle stesse props (rev.: non quattro): `AgentRunInfo.fromNode`, già usato da provider, sheet e `DayRecap`, e la copia a mano in MCP `_agentRuns` → il tool MCP non espone `verdict`/`stopCode` |

### 2.2 Il modello dati

- `NodeType {task, file, config, command, agent, project, note, unknown}`; `EdgeRelation {wrote, ran, produced, relatedTo, partOf, unknown}`. **Dead code**: `agent`, `note`, `produced`, `relatedTo` non sono mai prodotti né letti.
- Props dei task (tutte stringhe): `outcome, startedAt, durationMs, iterations, steps, failedSteps, source, planMode, project, promptTokens, completionTokens, summary, verdict, stopCode, rationale`. **Tutto ciò che serve a una tabella Bases o a un frontmatter esiste già.**
- `GraphRecorder` registra solo `editFile/writeFile` riusciti (→ `file:<path>` + `wrote`) e `run` (→ `command:<cmd>` + `ran`); i tool read-only (grep, readFile, fetch, search, mcp, remember…) e i fallimenti non lasciano traccia. Il path del file è **quello emesso dal modello** (relativo o assoluto: `AgentToolExecutor._resolveWritable` accetta entrambi) → chiave di join eterogenea.
- `KnowledgeGraphController.recordRun`: deep-copy JSON dell'intero grafo + `_prune` O(N·E) + scrittura **sincrona sul thread UI** + `onRunObserved` (unico choke point verso Prometheus/OTLP/ledger). Path **relativo alla cwd del processo**: il checkout principale ha 53 nodi / 30 archi (31 task, 18 legacy senza props, **0 con `verdict`** benché il codice lo scriva dal 2026-08-27 — causa non verificata, forse binario vecchio); il worktree **non ha `.brainiac/`** affatto.
- `neighbors()`, `hasEdges()`, `removeNode()` scandiscono tutti gli archi: va bene a 50 nodi, non a 10k.

### 2.3 Osservabilità

- **Exporter Prometheus** fatto in casa (`metrics_registry.dart`, 258 righe, formato testo 0.0.4, non OpenMetrics, non protobuf): esattamente **8 metriche** — `brainiacplus_runs_total{outcome,source,plan_mode}`, `run_duration_seconds{source}` (bucket 1…1800 s), `run_iterations{source}`, `run_tokens_total{direction}`, `queue_depth{state}`, `backend_up{backend}`, `failover_active`, `build_info{version="2.0.0"}` (hard-coded, pubspec 2.0.0+1 tenuto in sync a mano). Label a **insieme chiuso per scelta** (spec 2026-08-24). Nulla su verdict/stopCode, progetto, strumento, modello, energia, dimensione del grafo. I counter si azzerano al riavvio.
- `MetricsHttpServer`: `GET /metrics` su `127.0.0.1:9464` + gateway dei bridge Docker (`docker0`/`br-*` in 172.16/12), **mai 0.0.0.0**; toggle `metricsExporterEnabled` (default on). Porte 9464 e 4318 riservate in `port_allocator.dart`.
- **OTLP**: uno span `agent.run` per run (JSON OTLP/HTTP) a `http://127.0.0.1:4318/v1/traces` hard-coded; attributi `gen_ai.*`, `brainiac.task_id/outcome/source/plan_mode/iterations`; trace/span id FNV-1a; niente child span per tool/LLM; verdict e stopCode non esportati.
- **Dashboard Grafana** `brainiacplus-agents` (`docs/observability/grafana-brainiacplus-agents.json`, schema 39, 8 pannelli, nessuna variabile) byte-identica alla copia provisionata in `~/ai/monitoring/grafana/dashboards`.
- Verso Grafana l'app **solo linka** (rev.): un unico link, dal chip GPU «tok/s» della chat (`ai_chat_panel.dart:835`) al dashboard GPU `llm-locale-r9700`, coerente con il chip; **nessun link** al dashboard agenti `brainiacplus-agents` da Storico esecuzioni o Impostazioni. Nessun client PromQL. L'app però **consuma** Prometheus: `InferenceTelemetryService` legge `/metrics` di llama.cpp da `localhost:8080` (mentre il preset llamacpp è su :8081; `curl :8081/metrics` → HTTP 501 oggi, causa non verificata).
- 89 test (rev.: 65 knowledge/graph + 24 observability) su ~2.740 occorrenze di `test(`/`testWidgets(` coprono quest'area; nessuno con più di una manciata di nodi, nessun budget di rendering.

### 2.4 Lo stack sulla workstation (probe dal vivo 2026-10-10)

| Componente | Stato | Nota |
|---|---|---|
| `grafana` (grafana/grafana:latest → **13.1.0**, immagine 2026-06-23) | Up | `127.0.0.1:3001`, anonymous Viewer on, feature toggle `dashboardNewLayouts`; pannelli nodeGraph/canvas/flamegraph presenti; **Infinity NON installato**; manca `extra_hosts: host.docker.internal` (c'è solo sul container prometheus) |
| `prometheus` (prom/prometheus:latest = **v3.13.1**) | **Giù** (rev.: `:9090` rifiuta la connessione); «Exited (255) dal 2026-08-25T16:50Z» **[non riproducibile senza sudo: i container di `monitoring.yml` vivono nel demone Docker di root, invisibili a `docker ps` dell'utente]** | `:9090` non risponde; `restart: unless-stopped` non l'ha rialzato; ultimi log = compaction TSDB di routine. Scrape job `brainiacplus` → `host.docker.internal:9464` ogni 15 s, nessun feature flag, nessun receiver OTLP |
| `openlit` | Up ma **unhealthy** | healthcheck sonda `:3000` mentre `PORT=3026`; `POST 127.0.0.1:4318/v1/traces` → 200, quindi gli span arrivano |
| `amd-exporter` (rocm/device-metrics-exporter v1.4.0) | Up | `gpu_*` su `:5000` |
| `llamacpp`, `ollama` container | Exited da mesi | l'inferenza locale gira via `~/ai/scripts/qwenctl|ds4ctl` |
| app `:9464` | non in esecuzione al momento del probe | — |

### 2.5 graphify nel repo

- Installato **graphifyy 0.9.12** (uv tool, Python 3.13, rilasciato 2026-07-10, licenza MIT nel METADATA). Skill `~/.claude/skills/graphify` alla stessa versione. Hook git `post-commit`/`post-checkout` (`graphify hook install`) ricostruiscono in background (flock, 600 s, log in `~/.cache/graphify-rebuild.log`); PreToolUse `hook-guard` in `.claude/settings.json` (solo nudge, mai blocca).
- `graphify-out/graph.json`: node-link NetworkX non diretto; **alla revisione 9.634 nodi / 13.045 archi / 509 community, `built_at_commit` = 9a72eae** (prima stesura: 9.504 / 12.873 / 530 @ 8428044; misure: 9.424 / 12.808 / 502; è cambiato due volte durante la revisione) — i numeri oscillano a ogni rebuild e **gli id di community si rinumerano**: l'hook `post-commit` fissa `PYTHONHASHSEED=0`, quindi il clustering è deterministico a parità di input, ma basta un file in più per rinumerare tutto → la chiave stabile è l'etichetta, non l'id (rev.). Relazioni: defines 6.274 · imports 2.899 · references 1.791 · contains 1.170 · inherits 360 · calls 126 · implements 64 · … Confidence: 12.799 EXTRACTED, 9 INFERRED.
- **Dart è estratto con regex** (nessun tree-sitter-dart): 2 soli archi `calls` da `.dart`, `source_location` null su tutti i nodi Dart, **0 su 1.490 archi `imports` da `lib/` puntano a un nodo file** (rev.) (target = stringhe `package:brainiac_plus/...`, `../x.dart`, `dart:io`). Un resolver di 60 righe Dart (`package:<pubspec>/X` → `lib/X`, relativi contro `source_file`) ne risolve **1.581 su 2.887** su 554 file (rev., rimisurato con `darttiming/load_graph.dart` sul grafo corrente). Lettura completa in Dart: 12 ms read + 52 ms decode + 15 ms indice + 21 ms resolve = **100 ms**, RSS 214 MB (prima misura: 77 ms).
- Etichette community = nome del file hub (`project_detail_screen.dart`, `dart:async`, `StatelessWidget`), in `.graphify_labels.json` **gitignorato**; `graph.json` non porta `community_name` né `schema_version` (arrivano in 0.9.84).
- **Nessun `graph.html`**: l'hook chiama `to_html` senza `node_limit` e sopra 5.000 nodi salta («too large for HTML viz»); il viewer sarebbe comunque vis-network 9.1.6 **da unpkg.com** (dipendenza online). `graphify export html` dalla CLI aggrega a 502 community (674 KB, 0,15 s). Nessun `obsidian/` mai generato qui.
- `graphify-out/` pesa **149 MB** (12 snapshot datati gitignorati + cache 47 MB); `graph.json` (7,9 MB) è tracciato e toccato da **198 commit**.
- Integrazione runtime in app: **zero** (solo lo skip della cartella in `agent_tool_executor.dart` e il TASKS.md «Sync del knowledge graph verso graphify / NotebookLM»).

### 2.6 Debito che il piano intercetta

Dead enum; `fl_chart` dichiarato e mai importato; `partOf`/`config` sovraccaricati nella mappa progetto; colori/icone hard-coded in `_nodeColor/_nodeIcon` con Material invece di `AppIcons` (Lucide); `project_detail_screen.dart` di 2.007 righe (community a coesione 0,026 secondo graphify, domanda suggerita «Should project_detail_screen.dart be split?»); due significati di «metrics» (`SystemMetricsService` /proc vs `BrainiacMetrics` Prometheus).

---

## 3. Cosa portano davvero le tecnologie 2026 — e cosa no

### 3.1 Obsidian (pubblico **1.14.4**, 2026-10-05)

**Porta** (fonti: obsidian.md/changelog, obsidian.md/help, docs.obsidian.md):
- **Graph view** (core plugin): filtri (search query `path:/file:/tag:`, tag, allegati, orfani), **gruppi = query → colore**, display (frecce, *text fade threshold*, dimensione nodo, spessore link, **Animate** time-lapse per data di creazione), **forze** (center/repel/link/distance), **grafo locale** con slider di profondità. Reso con PixiJS/WebGL dopo che d3 «era troppo lento per migliaia di note» **[fonte forum, non doc ufficiale]**. Le impostazioni vivono in `<vault>/.obsidian/graph.json` (`colorGroups[{query,color:{a,rgb}}]`, `search`, `showOrphans`, `centerStrength`, `repelStrength`, `linkStrength`, `linkDistance`, `nodeSizeMultiplier`) **[formato community-sourced, pagina ufficiale 404]**.
- **Bases** (pubblico 1.9.10, 2025-08-18; API plugin + List view 1.10.0, 2025-10-01; **Kanban 1.14**, 2026-10-05): file `.base` YAML con `filters` (and/or/not), `formulas`, `properties`, `summaries` (Sum/Average/Median/…), `views[]` (`table|cards|list|map|kanban`, `groupBy`, `order`, `limit`). Funzioni `file.name/path/mtime/tags/links/backlinks`, `hasTag`, `inFolder`, `date/now/today`, `if`, `icon` (Lucide), `html`. Embed `![[File.base#Vista]]`. **Nessun campo di versione schema**.
- **JSON Canvas 1.0** (spec 2024-03-11, MIT, ancora corrente): `nodes[]` (`text|file|link|group`, `x,y,width,height` interi, `color` preset «1»–«6» o hex) ed `edges[]` (`fromNode/toNode`, `fromSide/toSide`, `toEnd` default arrow, `label`). ~20 campi: si scrive a mano in ~120 righe.
- **Properties/frontmatter**: YAML tra `---`, tipi text/list/number/checkbox/date/datetime/tags; wikilink nel frontmatter **tra virgolette** `"[[Nota]]"`; dal 1.11 (2026-01-12) i link in proprietà si aggiornano al rename.
- **CLI ufficiale** (1.12, 2026-02-27; `~/.local/bin/obsidian`): `search format=json`, `base:query`, `backlinks`, `properties`, `create/append`, `eval` (instabile). **Guida l'app desktop in esecuzione e la lancia se chiusa.**
- **URI** `obsidian://open|new|search|daily|unique…`; dal **1.13** (2026-07-30) ogni azione URI chiede conferma con allow-list.
- **Local REST API with MCP** 5.4.0 (2026-10-06, minApp 1.13.1): HTTPS `127.0.0.1:27124`, bearer, `/vault/{path}` CRUD + PATCH, `/search/`, SSE, **server MCP integrato a `/mcp/`** (streamable HTTP). Dalla 5.4.0 le scritture in `.obsidian/` sono 403 di default.
- **Licenza**: gratis per ogni uso dal 2025-02-20 (Catalyst $25 opz., Commercial $50/u/anno opz.); «le app non raccolgono telemetria» (privacy 2023-11-01, pricing 2026). Linux: AppImage x86-64/ARM64, .deb, Snap, Flatpak community; Wayland default dal 1.11.
- `kepano/obsidian-skills` (MIT, ~49k star): skill `obsidian-markdown`, `obsidian-bases`, `json-canvas`, `obsidian-cli` installabili in Claude Code / come skill di progetto.

**Non porta**:
- **Nessuna API plugin per Graph view o Canvas** (l'indice TypeScript ufficiale non ha classi `graph`/`canvas`); l'estensione sanzionata è `registerBasesView` (API 1.10). Plugin community (`Base Graph`, `Graph Explorer Base View`) mettono un force graph sopra una Base.
- **Non è headless**: `obsidian-headless` (npm, beta, Node ≥ 22) fa solo Sync/Publish a pagamento. Nessun server MCP first-party.
- **Non è installato** su questa macchina (`which obsidian` vuoto, niente `~/.config/obsidian`, niente Flatpak/Snap).

### 3.2 graphify (installato **0.9.12**; upstream **0.9.84** uscito 2026-10-10)

**Porta**: estrazione AST/regex poliglotta senza LLM (`extract --code-only`); clustering Leiden/Louvain; `query` (BFS/DFS con budget token), `path`, `explain`, `affected --relation --depth`; `update` incrementale via `manifest.json` (mtime/ast_hash), `watch`, hook git; export **obsidian** (nota per nodo con frontmatter `source_file/type/community/tags`, «## Connections» con `[[wikilink]]` + relazione + confidenza, `_COMMUNITY_<n>.md` con Dataview, `graph.canvas` community = gruppi colorati, `.obsidian/graph.json` con `colorGroups` per community, **manifest** che protegge le note non sue; misurato: **0,54 s → 9.926 note, 42 MB**), html (aggrega sopra 5.000), graphml, neo4j/falkordb, wiki, svg, callflow-html; **`graphify-mcp`** (stdio o streamable HTTP, default `127.0.0.1:8080/mcp` — **stessa porta del backend Go e del container llamacpp**) con tool `query_graph`, `get_node`, `get_neighbors`, `get_community`, `god_nodes`, `shortest_path`, `graph_stats`; `label --backend openai|ollama` per nominare le community con il modello locale (`OPENAI_BASE_URL=http://127.0.0.1:8081/v1`, `--max-concurrency 1`).

**Upstream 0.9.84 aggiunge** (rev., verificato): `source_location: L<n>` sui nodi/archi Dart e relazione `exports` (letti in `graphify/extractors/dart.py` @ `v8`), `graph.schema_version` + `graphify_version` (note di release 0.9.78, 2026-10-06), `part of` → `includes` (0.9.75). **Non verificati**: `community_name` per nodo e `project_path` sui tool MCP (assenti da note di release 0.9.65–0.9.84 e README; fonte: docs upstream secondo le note di ricerca). **Ancora assente upstream**: la risoluzione degli import `package:`/relativi (il nodo target resta la stringa dell'URI con `source_file=None`). Repo `Graphify-Labs/graphify` (branch `v8`, 125,2k star, 1.565 issue aperte, release quasi giornaliere); licenza del repo **Apache-2.0** (API GitHub; PyPI 0.9.84 `license_expression: Apache-2.0` con `LICENSE-MIT` ancora nel wheel; versione del cambio **[non determinata]**).

**Non porta**: un call-graph Dart (regex), import risolti, label leggibili senza LLM, una visualizzazione offline (vis-network da CDN), determinismo degli id di community tra rebuild. Dart/Flutter **non è nella lista ufficiale** `supported-inputs`.

### 3.3 Prometheus 3.x (ultimo **3.15.0**, 2026-09-24; LTS 3.13.4; locale 3.13.1 ma spento)

**Porta** (prometheus.io/docs, blog 3.0 del 2024-11-14): nomi UTF-8 di default (sintassi quotata `{"my.metric"}`); **receiver OTLP** `--web.enable-otlp-receiver` → `/api/v1/otlp/v1/metrics` con strategie di traduzione e `target_info`; **native histogram stabili dal 3.8** ma **solo via scrape protobuf** («l'estensione del formato testo non è pianificata»); `convert_classic_histograms_to_nhcb: true` per convertire gli istogrammi classici in native-with-custom-buckets; **exemplar** solo in OpenMetrics text (`# {trace_id="…"} v ts`, `# EOF`, content-type `application/openmetrics-text; version=1.0.0`) + `--enable-feature=exemplar-storage`; Remote Write 2.0 ancora rc.5 sperimentale; API `/api/v1/query|query_range|series|labels|metadata` stabile (valori come stringhe JSON, NaN/Inf da gestire).

**Non porta**: autenticazione (il receiver OTLP è off di default proprio per questo; il loopback mitiga); exemplar su query istantanee in Grafana; native histogram dal nostro exporter testo.

### 3.4 Grafana 12–13 (locale **13.1.0**, 2026-06-23; 13.0 lanciato a GrafanaCON 2026-04-21, 13.2 what's-new già pubblicato)

**Porta**: dashboard **dinamiche** (nuovo layout engine) GA e default; **Git Sync** GA (serve un provider remoto, non un path locale); API `/apis/dashboard.grafana.app/v1/...` (il vecchio `/api` è deprecato); schema v2 (`v2beta1`); **Node graph** (frame `nodes`/`edges`: `id, title, subtitle, mainstat, secondarystat, arc__*` somma 1, `detail__*`, `color, icon, nodeRadius, fixedX/Y`; **200 nodi visibili di default**, Force consigliato > 500, Grid alternativo; data link sì, actions no); alimentabile **da Prometheus diretto** con la ricetta `label_join` di Tempo (ma senza statistiche per nodo) o **da JSON via Infinity 4.1.1** (Grafana-Labs, catalogo 2026-10-05, formati «Nodes/Edges - Node Graph», root selector `nodes`/`edges`, alias → `mainStat/arc__x/detail__x`); preinstall plugin con `GF_PLUGINS_PREINSTALL=id@ver`; Canvas panel (posizioni manuali), Flame graph (nested-set da Pyroscope), **Graphviz panel** private preview (DOT, ≥ 12.3, «non per produzione»); exemplar → datasource tracing con «Query with Tempo»; anonymous Viewer configurabile; `allow_embedding` default false.

**Non porta**: **image renderer rimosso in 13.0** (niente PNG/report programmati); kiosk `?kiosk` solo da fonti community **[non verificato nelle doc correnti]**; Node graph da Prometheus senza stat/arc/icone; embedding nell'app Flutter senza WebView (plugin nativo).

### 3.5 Vincoli trasversali

- **Tutto in locale, loopback**: AI endpoint, Prometheus, Grafana, openlit, l'exporter dell'app; l'unico «sporgimento» è il gateway del bridge Docker (host-local). Il grafo del codice è contenuto proprietario → mai su un CDN né su `api.graphify.com/mcp` (OAuth cloud).
- **Licenze**: Obsidian gratis, no telemetria; graphify Apache-2.0 (upstream) / MIT (installato); Infinity Apache-2.0; cosmos **CC-BY-NC** (escluso); `json_canvas` pub.dev uploader non verificato (escluso, si scrive a mano).
- **Policy dipendenze** (CLAUDE.md 2026-09-30): nessun pacchetto grafo pub.dev passa i filtri *e* scala (`graphview` 1.5.1 «small graphs»; `force_directed_graphview` 0.6.2 O(N²), 2 anni ferma; `flutter_force_directed_graph` 13 mesi; `graphview_plus` 0.1.3 di due giorni, repulsione 1/d; `force_graph` non verificato; `flutter_graph_view` 2.1.0 esempio 150 nodi). **Nessun pacchetto grafo passa la corsia «senza chiedere»** (rev.): anche `graphs` 2.3.2 (publisher `tools.dart.dev`, BSD-3) è fermo da 2 anni e il publisher non è `dart.dev`/`flutter.dev`/`google.dev`; comunque non serve (BFS/CSR in casa). WebView = plugin nativo → chiedere; upgrade Flutter 3.44 → 3.47 (Impeller default su Linux dal 2026-08-12) = cambio SDK → chiedere.
- **GPU seriale**: `graphify label` con il modello locale e qualsiasi job LLM vanno in coda, mai in parallelo agli agenti. `graphify update` è AST-only e non tocca la GPU.
- **Flutter stable 3.44** (Skia su Linux): fragment shader ok su Skia e Impeller; **Flutter GPU** (vertex/compute) solo preview su canale main → escluso. API batch disponibili: `drawRawPoints`, `drawRawAtlas`, `drawVertices`, `TextPainter` con layout cachato.

---

## 4. Architettura proposta

### 4.1 Principio: un grafo, quattro livelli, una proiezione per consumatore

```
         ┌────────────── FONTI DI VERITÀ (ognuna per il suo dominio) ──────────────┐
         │ graphify-out/graph.json   .brainiac/knowledge_graph.json   Prometheus TSDB │
         │ (struttura del codice,     (run · file scritti · comandi ·  (serie temporali │
         │  rebuild dall'hook git)     agenti · progetti · verdetti)    counters/hist.)  │
         │                            .brainiac/memory.md · skills/ · rules             │
         └───────┬──────────────────────────┬──────────────────────────┬───────────────┘
                 │ GraphifyGraphLoader       │ KnowledgeGraphSource     │ PrometheusClient
                 │ (isolate, CSR, resolver)  │ (adapter, path canonico) │ (/api/v1/query,
                 ▼                           ▼                          ▼  loopback)
         ┌─────────────────────── UnifiedGraph (in memoria, colonnare) ───────────────────┐
         │ livelli: CODICE · ESECUZIONI · MEMORIA · (overlay) METRICHE                     │
         │ join: path normalizzato del file · id community · nome progetto · ToolType     │
         └───┬──────────────────┬───────────────────┬──────────────────┬──────────────────┘
             ▼                  ▼                   ▼                  ▼
      GraphCanvas (app)   /graph/*.json su :9464   ObsidianVaultExporter   MetricsRegistry
      layout in isolate,  → Grafana Node graph     → note .md + .base +     → gauge grafo
      LOD community,      (Infinity / label_join)    .canvas + .obsidian/   → Prometheus
      interazioni Obsidian
```

**Chi è fonte di verità per cosa**
- *Struttura del codice*: `graphify-out/graph.json`, **sola lettura** in app (l'hook lo riscrive; l'app non scrive mai in `graphify-out/`). Freschezza = `built_at_commit` vs `git rev-parse HEAD` del progetto.
- *Esecuzioni e decisioni*: `KnowledgeGraph` (resta il modello persistito, compatibilità preservata), spostato su un **path canonico** (app data dir o radice del progetto, con migrazione del file esistente) così app, MCP server ed exporter leggono lo stesso file.
- *Serie temporali*: Prometheus. L'app tiene i counter in-process solo per esporli; in UI usa sempre `increase()/rate()`, mai valori grezzi (si azzerano al riavvio). Fallback ai props del grafo (`durationMs`, `tokens`, `outcome`) quando `:9090` non risponde, così la vista non è mai vuota.
- *Memoria e note*: `.brainiac/memory.md`, `skills/<slug>.md`, regole di progetto — file dell'utente, mai riscritti dall'exporter.
- *Vault Obsidian*: **proiezione derivata**, rigenerabile; l'exporter possiede solo i file elencati nel proprio manifest (stessa disciplina di graphify) e non tocca note dell'utente. Il grafo in Grafana è un'altra proiezione degli stessi dati.

### 4.2 Schema unificato di nodi e archi

| Livello | Tipi di nodo | Attributi chiave | Da dove |
|---|---|---|---|
| **Codice** | `code.file`, `code.symbol` (class/mixin/provider/route…), `code.community`, `code.external` (package/dart:) | `path` (scan-root-relative), `label`, `fileType` (code/document/rationale/concept), `community`, `communityName`, `degree`, `line` (0.9.84) | graphify |
| **Esecuzioni** | `run`, `agent` (persona del team, insieme noto + «other»), `tool` (ToolType, ~17 valori), `command`, `project` | `outcome, verdict, stopCode, startedAt, durationMs, iterations, tokens, source, planMode, summary` | KnowledgeGraph + RunMeta |
| **Memoria** | `memory.fact` (riga datata di memory.md), `skill`, `rule`, `decision` (verdetto + rationale) | `date`, `project`, testo breve | project_memory_service, run_verdict |
| **Metriche (overlay, non nodi)** | — | per nodo: `runs24h`, `failRatio`, `p95s`, `tokens24h`; per community: file toccati | PrometheusClient (+ fallback props) |

| Relazione | Da → a | Origine |
|---|---|---|
| `imports`, `exports`, `defines`, `contains`, `inherits`, `implements`, `mixes_in`, `calls`, `references`, `navigates`, `riverpod_reference` | code.* → code.* | graphify (con `confidence`) ; `imports` file→file dal **resolver in-app** |
| `inCommunity` | code.file/symbol → code.community | graphify `community` |
| `wrote`, `ran`, `usedTool` | run → code.file / command / tool | GraphRecorder (già `wrote`/`ran`; `usedTool` nuovo, bounded) |
| `partOf` | run → run (team), code.file → project | esistente |
| `touched` (derivata) | run → code.community | join path → community |
| `decided`, `remembers` | run → decision, run → memory.fact | run_verdict, remember tool |

Tutte le relazioni portano `confidence` (EXTRACTED/INFERRED/DERIVED): gli archi Dart via regex sono **fatti strutturali, mai «calls»**; i join derivati si mostrano come limite inferiore («≥ N file dipendono»).

**Chiave di join**: `normalizePath(raw, projectRoot)` → relativo alla radice del progetto, `./` e `..` collassati, separatori POSIX; `project` di RunMeta decide la radice (null = sandbox → nessun join). Da inserire anche al momento della registrazione (`GraphRecorder`) così i nuovi nodi nascono già normalizzati.

### 4.3 Flussi dati

1. **Codice**: commit → hook graphify (background, flock) → `graph.json` → `GraphifyGraphLoader` (watch mtime; `jsonDecode` in `Isolate.run`; indice id→idx; CSR `Int32List`; tabelle compatte label/community/relation; resolver import) → `UnifiedGraph`. Badge «grafo di N commit indietro» + pulsante «Aggiorna» che lancia `graphify update .` via CommandRunner/CommandGuard (mai in background non presidiato).
2. **Esecuzioni**: `recordRun` → `KnowledgeGraph` (persistenza esistente) → adapter → `UnifiedGraph` (append incrementale, niente deep-copy). Lo stesso evento alimenta già Prometheus/OTLP/ledger via `onRunObserved`: si aggiungono qui le nuove label e l'exporter vault (debounced).
3. **Metriche**: `PrometheusClient` (http, solo `127.0.0.1:9090`, poll ≤ ogni 30 s mentre la vista è aperta) esegue query istantanee tipo `sum by (project)(increase(brainiacplus_project_runs_total[24h]))`, `histogram_quantile(0.95, sum by (le)(rate(brainiacplus_run_duration_seconds_bucket[24h])))` → mapper puro «metriche → stile» (testabile) → raggio/arco/alone dei nodi. Grafana fa il contrario: legge `GET /graph/nodes.json|edges.json` dal server `:9464`.
4. **Vault**: `ObsidianVaultExporter` scrive `runs/<data>-<id>.md`, `files/`, `commands/`, `projects/`, `decisions/`, `memory/`, `recaps/<data>.md`, `Runs.base`, `Decisions.base`, `Recaps.base`, `canvases/run-<id>.canvas`, `canvases/<project>-code-map.canvas`; alla **creazione** del vault (e solo allora) pre-semina `.obsidian/core-plugins.json`, `graph.json` (colorGroups con la palette dell'HUD), `types.json` (startedAt = datetime). `graphify export obsidian --dir <vault>/code/<project>` popola il livello codice; le note run linkano le note codice tramite il nome file sanitizzato di graphify.

### 4.4 Rendering: come si ottiene «il grafo nuovo»

- **Modello colonnare**: posizioni `Float32List` (x,y interleaved), colori/dimensioni in liste tipizzate, adiacenza CSR. Nessun oggetto Dart per nodo nel percorso di disegno.
- **Layout in isolate long-lived** (`Isolate.spawn` + SendPort): porting di d3-force (`manyBody` Barnes-Hut θ 0,9–1,2, `forceLink` con bias per grado, `center`, `alphaDecay = 1−0.001^(1/300)`, `velocityDecay 0.4`), con opzione ForceAtlas2 (repulsione (deg+1)(deg+1), LinLog, gravità) per community più leggibili. Posizioni inviate ogni ~16 ms come `TransferableTypedData` (send O(1)); si ferma sotto `alphaMin`, si riscalda (`alphaTarget 0.3`) su drag/pin/filtro. **Seed deterministico** (phyllotaxis su id ordinato) per test golden e stabilità tra rebuild. Misurato: 7,2 ms/tick sul grafo completo, 0,25 ms/tick sul super-grafo delle community; naive O(n²) 221 ms/tick → Barnes-Hut obbligatorio.
- **`GraphCanvas` CustomPainter**: archi in **una** `drawRawPoints(PointMode.lines)` (12,8k segmenti); nodi via `drawCircle` raggruppati per colore o `drawRawAtlas` con sprite-sheet dei tipi (liste cachate); glow come alpha nel `Paint` (**niente BoxShadow/Opacity/saveLayer**); etichette con `TextPainter` cachati **solo per i nodi visibili sopra una soglia di zoom** (label culling, ≤ ~200 per frame, come il *text fade threshold* di Obsidian e il LabelGrid di sigma.js); culling per viewport e hit-test via quadtree (`find(x,y,r)` invece di 9k GestureDetector); pan/zoom con `InteractiveViewer` (boundaryMargin infinito, `transformationController`).
- **LOD semantico**: vista iniziale = super-grafo delle community (dimensione = cardinalità, etichetta = nome community, archi = conteggio link inter-community; ~63 community «thin» fuse in «altro»); click/zoom espande in place ancorando al centroide; hub (grado ≥ soglia) sempre visibili; archi intra-community attenuati o nascosti durante il pan.
- **Interazioni stile Obsidian**: grafo locale con depth 1–3 (BFS su CSR, cap + «mostra altri N»); filtri per relazione, file_type, orfani, «solo file esistenti»; **gruppi = query → colore** (6 preset JSON Canvas + hex); ricerca con highlight/dimming (riusa «CERCA NEL GRAFO»); hover → vicinato a 1 hop; pin/drag con fisica live; frecce on/off; slider forze collegati ai parametri dell'isolate; **Animate** time-lapse per `startedAt` (run) e per data di nascita del file (`git log --diff-filter=A`, calcolato una volta e cachato; disabilitato se il progetto non è versionato).
- **Compatibilità**: `GraphConstellation` resta come adapter (stessi `onNodeTap`, `selectedNodeId`, `visibleNodeIds`) così i 7 file di test esistenti continuano a passare; `GraphLayout` radiale rimane il fallback per grafi < 60 nodi e per i test deterministici.
- **Estetica HUD**: palette `HudTheme`, icone `AppIcons` (Lucide) spostate in un `GraphNodeStyle` del design system; animazioni che rispettano reduced-motion e si congelano a convergenza (niente jitter perpetuo).

### 4.5 Cosa resta fuori dall'app, di proposito

Il viewer HTML di graphify (CDN), Obsidian a runtime, Grafana embedded (WebView/iframe), Neo4j/FalkorDB (container per nulla che un CSR in memoria non faccia a 10k nodi), Flutter GPU (preview).

---

## 5. Piano d'azione a fasi

Ogni fase = PR micro-change con i tre gate (`dart format && flutter analyze && flutter test`; `gofmt && go vet && go test` dove tocca Go), coverage ≥ 80 % (prototipi dichiarati esenti), commit semantici in inglese, niente push senza ok. Spec e piano andrebbero in `docs/superpowers/specs/2026-10-10-grafo-unificato-design.md` e `docs/superpowers/plans/2026-10-10-grafo-unificato-plan.md` (da creare in una sessione di scrittura, non in questa).

### Fase 1 — Pipeline onesta e fondamenta dati (7 commit, ~3 giorni; **versione rivista**, sostituisce F0+F1)

**Obiettivo**: tre risultati verificabili in un solo passaggio, senza nuove dipendenze, senza toccare file locked né `~/ai/compose`: (1) l'app dice la verità sullo stack di osservabilità; (2) il grafo del codice di graphify entra in app indicizzato e la «Mappa del codice» mostra archi `imports` veri attorno al file selezionato; (3) il grafo delle esecuzioni ha un parser solo, path normalizzati e salvataggio fuori dal thread UI.

**Consegna visibile a fine fase**: Impostazioni → Osservabilità mostra «Ultimo scrape di /metrics: mai» (oggi è la verità) e lo stato ●/○ di Prometheus `:9090`, Grafana `:3001`, openlit `:4318`; da Storico esecuzioni un pulsante apre `localhost:3001/d/brainiacplus-agents`; nella schermata del progetto BrainiacPlus la mappa mostra il file selezionato con i file che importa e che lo importano (≤ 40 chip, archi `imports`) e il badge «grafo a N commit da HEAD»; il tool MCP `agent_runs` riporta verdetto e stop code.

**Fuori da questa fase, di proposito**: riavviare/pinnare Prometheus (`prom/prometheus:v3.15.0` o LTS `v3.13.4`, non `latest`) e aggiungere `extra_hosts: host.docker.internal:host-gateway` a grafana in `~/ai/compose/monitoring.yml` (fuori repo → richiesta separata all'utente, può correre in parallelo e non blocca nulla qui); lanciare `graphify update` dall'app (CLI di terzi eseguita dall'assistente → OK utente, resta in F8); spostare `knowledge_graph.json` fuori dalla cwd (lo leggono anche il server MCP e il README: è una decisione dell'utente, F8.8); qualsiasi renderer nuovo (F2); `UnifiedGraph`/`GraphSource` (§7.3-A: non prima che esista qualcosa in grado di disegnarlo).

**Ordine**: C1 e C2 indipendenti; C3 → C4 → C5 in sequenza; C6 e C7 indipendenti. Ogni commit è una PR micro-change con i tre gate verdi (`dart format lib test && flutter analyze && flutter test`); coverage ≥ 80 % sui file nuovi; test scritti **prima** (un test rosso per ogni comportamento elencato), messaggio di commit = cosa + perché, niente push senza ok.

#### C1 · `feat(observability): remember the last /metrics scrape and show the local stack status`
- **Perché**: Prometheus è giù da settimane e nessuna superficie dell'app lo dice; l'unico segnale onesto e a costo zero è «quando è stato letto `/metrics` l'ultima volta», più un probe loopback dei tre endpoint.
- **File**: `lib/features/ai_assistant/observability/metrics_http_server.dart` (campo `lastScrapeAt` + callback `onScrape`, aggiornati solo su `GET /metrics` 200); `lib/features/ai_assistant/observability/metrics_providers.dart` (`lastScrapeProvider`; `observabilityStackProvider` = `FutureProvider.autoDispose` con prober iniettabile); `lib/features/settings/widgets/ai/observability_section.dart` (riga «Ultimo scrape: mai / N min fa», tre pallini, pulsante «Riprova»); `docs/observability/README.md` (sezione «Come accorgersi che non funziona»: scrape «mai», `curl -s 127.0.0.1:9090/-/ready`).
- **Passi**: (1) test rossi; (2) il server registra l'ora dello scrape; (3) provider di probe: `GET 127.0.0.1:9090/-/ready`, `GET 127.0.0.1:3001/api/health`, TCP connect a `127.0.0.1:4318`, timeout 1 s ciascuno, **nessun timer**: solo mentre la card è montata e su «Riprova»; (4) card; (5) README; (6) gate.
- **Test da scrivere prima**: `metrics_http_server_test.dart`: `lastScrapeAt` nullo all'avvio, non nullo dopo `GET /metrics` su porta 0, invariato dopo un `GET /altro` (404); `stack_probe_test.dart`: con prober finto (su/giù/timeout) il provider produce tre stati e non lancia mai; widget test della card: con `lastScrapeAt == null` mostra «mai», con una data mostra «N min fa».
- **Rischio**: basso. Distinguere «scrape mai ricevuto» da «exporter disattivato dal toggle» (mostrare entrambi); i probe restano loopback e brevi; la riga di presenza Jarvis non si tocca (fuori scope).

#### C2 · `feat(observability): open the agents dashboard from Agent Runs and Settings`
- **Perché**: l'unico link Grafana in app porta al dashboard GPU dal chip tok/s (corretto per quel chip); il dashboard agenti `brainiacplus-agents` non è raggiungibile da nessuna schermata. La prima stesura voleva «correggere» il link GPU: era sbagliato, si **aggiunge**.
- **File**: nuovo `lib/features/ai_assistant/observability/grafana_links.dart` (costanti `grafanaAgentsDashboard` = `http://localhost:3001/d/brainiacplus-agents`, `grafanaGpuDashboard`; `grafanaLauncherProvider` = seam su `launchUrl`); `lib/features/ai_assistant/screens/agent_runs_screen.dart` (azione nell'header); `observability_section.dart` (riga «Apri dashboard agenti»); `lib/features/ai_assistant/widgets/chat/ai_chat_panel.dart` solo per usare la costante (una riga).
- **Passi**: test rosso → costanti + seam → pulsanti → gate.
- **Test da scrivere prima**: widget test: tap sul pulsante in Storico esecuzioni → il launcher finto riceve un `Uri` con path `/d/brainiacplus-agents`; il chip GPU continua ad aprire `/d/llm-locale-r9700`.
- **Rischio**: minimo; `url_launcher` è già in pubspec (publisher flutter.dev), nessuna dipendenza nuova.

#### C3 · `feat(graph): GraphifyGraphLoader parses graphify-out/graph.json off the UI thread`
- **Perché**: il grafo del codice esiste già su disco (9,6k nodi, 8 MB) e l'app lo ignora; il parse costa ~70 ms di JSON che non devono passare dal thread UI. Nessuna dipendenza: `dart:convert`, `dart:isolate`, `dart:typed_data`.
- **File**: nuovi `lib/core/graph/graphify_graph.dart` (modello immutabile: tabelle colonnari di nodi `id/label/fileType/sourceFile/community/sourceLocation?`, archi come `Int32List` + tabella relazioni + `confidence`, adiacenza CSR non diretta, `builtAtCommit`, `schemaVersion?`, `indexOf(id)`, `neighborsOf(i)`, `degree(i)`), `lib/core/graph/graphify_graph_loader.dart` (`load(projectRoot)` → `null` se `graphify-out/graph.json` manca; `Isolate.run` per decode + indicizzazione; `GraphifyFormatException` se malformato); fixture `test/fixtures/graphify/graph-200.json` (sottografo **reale** di ~200 nodi attorno a `ollama_service.dart`, campi originali della 0.9.12, estratto una volta e versionato); una riga nella Mappa di `.claude/CLAUDE.md` (`lib/core/graph`).
- **Passi**: fixture → test rossi → modello → parser tollerante → loader in isolate → gate.
- **Test da scrivere prima**: `test/core/graph/graphify_graph_loader_test.dart`: conta nodi/archi/community della fixture; accetta sia `links` sia `edges`; `built_at_commit` assente → `null`; nodo senza `community` → −1; `schema_version` presente (aggiunto a mano in una copia della fixture) → letto; JSON malformato → `GraphifyFormatException`, mai un crash; cartella senza `graphify-out/` → `null`; CSR simmetrica (grafo non diretto) e `degree` = numero di vicini; `load` restituisce gli stessi conteggi del parse sincrono.
- **Rischio**: deriva di schema fra release graphify (0.9.78 aggiunge `schema_version`, il resto «varia per extractor») → parser difensivo + fixture pinnata alla 0.9.12 + test con i campi nuovi; memoria (214 MB RSS misurati con liste di oggetti) → tabelle tipizzate fin dall'inizio.

#### C4 · `feat(graph): resolve Dart import edges to file nodes (package:, relative, dart:)`
- **Perché**: 0 su 1.490 archi `imports` emessi da file in `lib/` puntano a un nodo file (il target è la stringa dell'URI, anche upstream); 60 righe di Dart puro ne recuperano 1.581 in ~20 ms.
- **File**: nuovo `lib/core/graph/dart_import_resolver.dart` (`resolveDartImport(importUri, sourceFile, packageName)` → path o `null`; `normalizePosixPath`; `pubspecName(yaml)`); `graphify_graph_loader.dart` (dopo il parse: `fileImports` come coppie di indici + `resolvedImportRatio`).
- **Passi**: test rossi → funzioni pure → cablaggio nel loader → gate.
- **Test da scrivere prima**: `test/core/graph/dart_import_resolver_test.dart`: `package:brainiac_plus/core/x.dart` → `lib/core/x.dart`; `package:altro/x.dart` → `null`; `dart:io` → `null`; `../a/b.dart` relativo a `lib/features/c/d.dart` → `lib/features/a/b.dart`; `./x.dart` e `x.dart` → stessa cartella; `..` oltre la radice → `null`; `pubspecName` legge `name:` anche con commenti e spazi; sulla fixture un numero atteso di archi file→file risolti e `resolvedImportRatio` in [0, 1].
- **Rischio**: `part`/`export`/URI condizionali non gestiti (dichiarato nel doc-comment; `exports` arriva con la 0.9.84); nome di pacchetto diverso dal nome cartella → si legge sempre `pubspec.yaml`.

#### C5 · `feat(dashboard): code map shows the import neighbourhood from graphify, with a freshness badge`
- **Perché**: la mappa odierna è una stella finta dei primi 40 file Dart; con C3+C4 può mostrare gli archi `imports` veri attorno al file selezionato **nel renderer esistente**, che resta leggibile fino a ~40 chip. Mostrare «tutti i file» (promessa della prima stesura) nel renderer attuale è illeggibile e aspetta la F2.
- **File**: `lib/features/ai_assistant/knowledge/knowledge_graph.dart` (+ `EdgeRelation.imports`; i file vecchi non lo contengono e `fromJson` mappa l'ignoto su `unknown`: compat garantita); nuovo `lib/features/dashboard/services/code_map_builder.dart` (funzione pura: `GraphifyGraph` + `projectPath` + file selezionato → `KnowledgeGraph` con nodo progetto, il file, importati e importatori, cap 40 per grado; senza selezione → i 40 file a grado maggiore; `props['path']` **assoluto**, perché `_CodeEditor` lo apre così); `lib/features/dashboard/controllers/project_detail_provider.dart` (+ `projectCodeGraphProvider` = `FutureProvider.autoDispose.family` su `GraphifyGraphLoader.load`, invalidato da `_refreshProject`; + `codeGraphFreshnessProvider`); `lib/features/dashboard/services/project_git_service.dart` (+ `headSha()` e `commitsSince(sha)` via `git rev-list --count <sha>..HEAD` sul `CommandRunner` già iniettabile); `lib/features/dashboard/screens/project_detail_screen.dart` **solo** in `_constellation()` (graphify se c'è, altrimenti `ProjectGraphBuilder` come oggi) e nel titolo del pannello «MAPPA DEL CODICE» (badge «grafo a N commit da HEAD · `graphify update .`» / «aggiornato» / «nessun grafo: `graphify .`»). `ProjectGraphBuilder` resta intatto come fallback.
- **Passi**: test rossi → enum → builder puro → helper git → provider → `_constellation()` + badge → gate → prova a mano sul progetto BrainiacPlus.
- **Test da scrivere prima**: `test/features/dashboard/code_map_builder_test.dart`: dalla fixture, selezionando `ollama_service.dart` il grafo contiene il file, chi lo importa e chi importa, archi `imports` nella direzione giusta, ≤ 40 file, path assoluti sotto `projectPath`, nodo progetto presente; senza selezione → top-40 per grado; `project_git_service_test.dart`: `headSha`/`commitsSince` con runner finto (output con newline; errore → `null`); etichetta di freschezza pura `(built, head, n)` → «aggiornato» / «N commit» / «sconosciuto»; widget test della schermata con provider override: con `graphify-out` i chip del vicinato compaiono e il tap su un file apre l'editor; senza, il comportamento è quello di oggi (`project_graph_builder_test.dart` resta verde); `knowledge_graph_test.dart`: relazione sconosciuta → `unknown`, `imports` fa round-trip.
- **Rischio**: `project_detail_screen.dart` ha 2.007 righe (coesione 0,026) → toccare solo due punti, niente refactor opportunistico; il grafo di graphify copre tutto il repo, non il solo `lib/` → i file di `test/` e `go_backend/` entrano nel vicinato (sono veri, va bene); la cache si invalida su `_refreshProject`, non su mtime (semplicità, una riga di doc).

#### C6 · `refactor(knowledge): MCP agent_runs reuses AgentRunInfo and reports verdict and stop code`
- **Perché**: `_agentRuns` nel server MCP ri-parsa i props a mano e tace `verdict`/`stopCode`, che `AgentRunInfo.fromNode` già legge in modo difensivo (e che provider, sheet e `DayRecap` usano). Un parser solo = un posto solo dove aggiungere un campo.
- **File**: `lib/features/ai_assistant/mcp/brainiac_mcp_server.dart` (`_agentRuns`); `test/features/ai_assistant/brainiac_mcp_server_test.dart`.
- **Passi**: test rosso (verdetto atteso nel corpo) → sostituire il parser → gate.
- **Test da scrivere prima**: un nodo con `verdict=passed` e `stopCode` compare come «verdetto passed (<stop_code>)»; i test esistenti («esito passed», «12 run registrate», nodi legacy senza props, messaggio «cartella» quando il file manca) restano verdi **senza modificarne le attese**.
- **Rischio**: il testo del tool è letto dai modelli → cambiare solo per aggiunta, mai riordinare i campi esistenti.

#### C7 · `fix(knowledge): normalise recorded file paths and persist the graph off the UI thread`
- **Perché**: `GraphRecorder` salva il path **come lo emette il modello** (relativo o assoluto) → lo stesso file diventa due nodi e la futura chiave di join run↔codice (F4) nasce sporca; `_save` scrive con `writeAsStringSync` sul thread UI a ogni fine run.
- **File**: `lib/features/ai_assistant/knowledge/graph_recorder.dart` (`normalizeRecordedPath(path, projectRoot)`: dentro il progetto → relativo POSIX con `.`/`..` collassati, fuori → assoluto normalizzato, `RunMeta.project` null → sola normalizzazione sintattica; applicato a id e `props['path']`); `lib/features/ai_assistant/knowledge/knowledge_graph_controller.dart` (`_save` → scritture `writeAsString` incatenate in un'unica `Future` seriale, last-write-wins, `Future<void> get idle` per i test; **il percorso del file non cambia**).
- **Passi**: test rossi → funzione pura → recorder → controller → gate.
- **Test da scrivere prima**: `graph_recorder_test.dart`: con `project=/p`, `lib/x.dart` e `/p/lib/x.dart` producono lo stesso nodo `file:lib/x.dart`; `/altro/y.dart` resta assoluto; `./lib/../lib/x.dart` → `lib/x.dart`; senza progetto un path assoluto resta tale; controller con directory temporanea: due `recordRun` consecutivi → dopo `idle` il file su disco è JSON valido e uguale a `state.toJson()`; errore di scrittura → loggato, stato in memoria intatto; `knowledge_graph_pruning_test.dart` verde.
- **Rischio**: i nodi registrati prima tengono il vecchio id (nessuna migrazione: 15 KB, 31 task; documentato); una run che finisce durante la chiusura dell'app può perdere l'ultimo salvataggio → `idle` atteso in `dispose` dove possibile.

**Verifica di fine fase (in un passaggio)**: tre gate verdi; `flutter run -d linux` → (a) Impostazioni → Osservabilità: «Ultimo scrape: mai», Prometheus ○, Grafana ●, openlit ●; (b) Storico esecuzioni → il pulsante apre `localhost:3001/d/brainiacplus-agents`; (c) Dashboard → progetto BrainiacPlus → Mappa: selezionando `ollama_service.dart` compaiono i suoi import e chi lo importa, badge di freschezza coerente con `git log`; (d) una run che scrive un file → in `.brainiac/knowledge_graph.json` il nodo ha `path` relativo al progetto; (e) dal client MCP `agent_runs` mostra «verdetto». Stime: C1 0,5 g · C2 0,25 · C3 0,5 · C4 0,25 · C5 0,75 · C6 0,25 · C7 0,5 ≈ 3 giorni.

### F2 — Motore di rendering (3 PR, ~5 giorni)

- **Obiettivo**: da ~200 nodi a 10k senza jank, senza WebView, senza CDN.
- **Consegna visibile**: il Grafo della conoscenza e la Mappa del codice si pan-zoomano fluidi; i nodi si trascinano con fisica; le etichette compaiono zoomando.
- **PR 2.1** `feat(graph): force layout engine (Barnes-Hut) as a pure, seeded Dart library` — porting d3-force/FA2, test golden con seed, benchmark in `tool/` (il prototipo esiste già: `scratchpad/research/bh_bench.dart`).
- **PR 2.2** `feat(graph): long-lived layout isolate streaming positions as TransferableTypedData` — Riverpod `StreamProvider`, riscaldamento su interazione, stop a convergenza.
- **PR 2.3** `feat(graph): GraphCanvas painter with batched edges, atlas nodes, culled labels and quadtree hit-testing` — `InteractiveViewer`, adapter in `GraphConstellation`, `GraphNodeStyle` nel design system (Lucide).
- **Gate di accettazione** (in `--profile`, su questa workstation, Skia 3.44 e, se si farà l'A/B, Impeller): layout 9,4k nodi < 3 s con UI > 55 fps durante il calcolo; pan/zoom ≥ 55 fps a 1440p sul grafo completo; hit-test < 1 ms; apertura < 500 ms percepiti. **I fps non sono ancora misurati**: il primo prototipo del painter decide se serve più LOD prima di toccare l'SDK.
- **Test**: painter con `TestRecordingCanvas` (conteggio draw call), hit-test, determinismo del layout, widget test con fixture da 500 nodi; `SchedulerBinding.addTimingsCallback` per il budget.
- **Rischi**: differenze visive Skia↔Impeller (SDF text); il layout del testo resta il costo dominante se non si limita il numero di etichette; versioni debug più lente del profile.
- **Esito (2026-10-11, fatta)**: 11 commit da `c51db9c` a `702ee00`.
  - Misure in `--profile`, Skia, su questa workstation: grafo completo 11.039 nodi / 14.967 archi, finestra 2088×1625 (il 92% dei pixel del 1440p; più larga di così lo schermo Xwayland non la tiene).
  - Layout: 1,97 s con UI a 59,4 fps. Pan e zoom: 60,1 fps (p99 18 ms, 9 frame su ~600 oltre i 16 ms). Hit-test: 0,3 µs. Parse più dati: 68 ms.
  - Gate superati. Comando: `flutter run --profile -d linux -t tool/graph_canvas_bench.dart`, che stampa una riga JSON.
  - Scostamenti dal piano:
    - Nodi disegnati con `drawRawPoints` a punta tonda invece di un atlas.
    - Griglia uniforme invece di un quadtree, per l'hit-test.
    - Trasformazione propria invece di `InteractiveViewer`: etichette a dimensione costante e culling.
    - Provider di factory invece di `StreamProvider`: il layout appartiene alla singola vista.
    - Soglia isolate/inline a 500 nodi, misurata.
    - Niente ForceAtlas2.
    - Il layout radiale sotto i 60 nodi è stato tolto: ora i grafi piccoli riempiono la vista.
  - Resta per F3:
    - I rari frame oltre i 16 ms. Probabile causa: re-layout delle etichette quando lo zoom passa uno scalino di fade; serve un budget di layout per frame.
    - Zoom da tastiera e azioni semantiche increase/decrease.
    - Nel pannello flottante 460×380 una mappa da 14 nodi mostra 12–13 nomi su 14.

### F3 — Esperienza Obsidian in app (3 PR, ~4 giorni)

- **Obiettivo**: le funzioni della Graph view di Obsidian sui nostri dati, più il LOD che Obsidian non ha.
- **Consegna visibile**: pannello laterale con Filtri / Gruppi / Display / Forze; super-grafo delle community che si espande al click; «Grafo locale» con slider di profondità da qualsiasi nodo; time-lapse.
- **PR 3.1** `feat(graph): community level-of-detail with in-place expansion` (community thin → «altro», hub sempre visibili, breadcrumb).
- **PR 3.2** `feat(graph): Obsidian-style filters, colour groups by query, search highlight and local graph depth`.
- **PR 3.3** `feat(graph): forces panel, hover neighbourhood, pin/drag, time-lapse by run date and file birth` (git `--diff-filter=A`, cache).
- **Test**: BFS depth con cap, applicazione gruppi (prima query vince, come Obsidian), filtri su fixture, widget test del pannello.
- **Rischi**: supernodi e bundling sono difficili da leggere (letteratura) → il grafo locale resta la vista di lavoro primaria; depth 2 attorno a un hub (grado 245) esplode → cap + «mostra altri N».
- **Esito (2026-10-12, fatta)**: il design di dettaglio e l'esito sono in [`2026-10-11-graph-f3-obsidian-design.md`](2026-10-11-graph-f3-obsidian-design.md) (§15), 25 commit da `c8ac7ef`.
  - **F3a** (memoria): pannello flottante Filtri · Gruppi · Display · Forze, lingua di query, ricerca che evidenzia, gruppi colore, Vicinato, hover, forze dal vivo, tastiera e screen reader.
  - **F3b** (codice): il grafo del codice non dipende più da graphify. L'app legge i sorgenti di ogni progetto (`SourceGraph`), la panoramica è per **cartelle** che si aprono sul posto (non per community, §7.3-A), con ricerca, filtri, gruppi per progetto, Vicinato e i simboli di graphify a richiesta.
  - Cambiato rispetto a questa sezione: niente LOD per community, niente «altro» né hub estratti, niente pin dei nodi; il **time-lapse passa alla F4**, dove il join run↔codice gli dà un senso (requisiti in F3 §11).

### F4 — Un grafo solo: join run↔codice e overlay metriche (3 PR, ~4 giorni)

- **Obiettivo**: «quale run ha toccato quale file/simbolo, cosa dipende da lì, e come va quel pezzo di sistema».
- **Consegna visibile**: i file brillano per numero/recenza di run che li hanno scritti; il dettaglio run elenca file toccati con community e simboli definiti; «raggio d'impatto» (reverse-import BFS = `graphify affected`) nell'editor e nel piano dell'agente; raggio/arco/alone dei nodi dalle metriche Prometheus, con fallback ai props.
- **PR 4.1** `feat(observability): bounded labels — tool, stop_code/verdict, agent, opt-in project; graph edge metric` — `brainiacplus_tool_calls_total{tool,ok}`, `brainiacplus_tool_duration_seconds{tool}`, `brainiacplus_run_stop_total{stop_code,verdict}`, `brainiacplus_agent_runs_total{agent,outcome}` (persone note + «other»), `brainiacplus_project_runs_total{project,outcome}` e `..._project_tokens_total` **dietro toggle** (basename sanitizzato, allow-list dei progetti scansionati + «other»), `brainiacplus_graph_edges_total{source_kind,target_kind,relation}`; `brainiacplus_run_energy_wh_total` dal ledger; `verdict`/`stopCode` anche sullo span OTLP. Spec 2026-08-24 aggiornata con la regola del set chiuso.
- **PR 4.2** `feat(graph): join runs to code by normalised path; blast radius badge` (solo segnale di cautela, mai blocco: CommandGuard resta l'unico blocker; Rizzo Flow può solo chiedere conferma).
- **PR 4.3** (rivista in §7.3-C) `feat(graph): node styling from run history (graph props); optional Prometheus overlay` — prima lo stile dei nodi dai props già nel grafo (`startedAt`, `durationMs`, `outcome`, `verdict`: ≤ 200 run, calcolo istantaneo, zero dipendenze); il `PrometheusClient` (loopback `127.0.0.1:9090`, parsing difensivo di stringhe/NaN/Inf, poll ≤ 30 s, mapper puro testato) arriva **dopo** e solo per la storia oltre il cap di 200 run, con stato dichiarato in UI («storico: Prometheus ●/○»); se Prometheus è giù la vista è identica, non «in fallback».
- **Test**: cardinalità delle label (allow-list), normalizzazione path (edge case), client con server finto, mapper.
- **Rischi**: un solo `knowledge_graph.json` globale mescola progetti → scope per `RunMeta.project`; task legacy senza `project`; archi regex sottostimano l'impatto → «≥ N».
- **Dalla F3**: il time-lapse (Display › Animate di Obsidian) arriva qui, sul grafo che unisce run e codice; i requisiti raccolti dalla revisione della F3 sono in `2026-10-11-graph-f3-obsidian-design.md` §11.
- **Esito (2026-10-12, fatta)**: il design di dettaglio e l'esito sono in [`2026-10-12-graph-f4-runs-meet-code-design.md`](2026-10-12-graph-f4-runs-meet-code-design.md) (§15), 35 commit da `6243519` a `39a39ff` più il documento, in sei PR (la 4.6 costruita e dormiente finché una memoria non arriva a 200 esecuzioni).
  - **Metriche, nomi cambiati** rispetto alla PR 4.1 di questa sezione: `brainiacplus_tool_executions_total{tool,result}` (era `tool_calls_total{tool,ok}`; `result` = `ok` · `error` · `refused`), `brainiacplus_knowledge_edges_total{source_type,target_type,relation}` (era `graph_edges_total{source_kind,target_kind,relation}`), `brainiacplus_run_energy_joules_total{source}` (era `run_energy_wh_total`: unità di base, i pannelli dividono per 3600; «energia GPU nella finestra», le somme sono un massimo). Nuove: `brainiacplus_knowledge_nodes{type}`, `brainiacplus_knowledge_runs_pruned_total` e, dietro l'opt-in, `brainiacplus_project_energy_joules_total{project}`. Ogni label ha un insieme dichiarato nel registro e ogni serie parte da 0.
  - Cambiato rispetto a questa sezione: i file non «brillano per numero/recenza». Un anello bianco dice «scritto da un agente», un badge col glifo dice il tono dell'ultima esecuzione; numero e recenza stanno nel testo. Prometheus non tocca i nodi: dà solo lo storico di 15 giorni oltre il tetto della memoria, per l'app e, con l'opt-in, per progetto. Il raggio d'impatto conta i dipendenti non test diretti o tramite un altro («impatto alto» da 30), non `graphify affected`, e non entra nel piano dell'agente (F7). I simboli e le community restano fuori dal dettaglio delle esecuzioni.
  - Bench di fine fase (`MODE=lod RINGS=all`, 2088×1625 a 59,96 Hz): sweep File a 59,5 fps, `over_16ms` 0; time-lapse senza frame oltre i 33 ms in due run su tre (5 nel secondo, limitati dal raster).

### F5 — Grafana vede il grafo (2 PR + compose, ~2 giorni)

- **Obiettivo**: «grafo + Prometheus + Grafana integrati» in senso letterale.
- **Consegna visibile**: nuova dashboard provisionata «BrainiacPlus — Grafo» con Node graph agenti → strumenti → progetti (decine di nodi, stat e archi colorati) e Node graph del super-grafo community (top-N per grado, layout Force); riga «Grafo» nella dashboard agenti con `graph_nodes/edges/communities/stale/age/resolved_import_ratio`, `graph_layout_seconds`, `graph_frame_seconds`.
- **PR 5.1** `feat(observability): /graph/nodes.json and /graph/edges.json on the metrics server; graph health gauges` (stesso bind loopback + bridge, allow-list dei campi; mai label per path). **Rivista in §7.3-D**: il server `:9464` è raggiungibile da ogni container sul bridge Docker, quindi il JSON di default espone solo il grafo agenti → strumenti → esiti (enum chiusi); nomi di progetto e nomi di community (= nomi di file del codice) **solo dietro lo stesso opt-in** delle label `project` della F4.
- **PR 5.2** `docs(observability): node-graph dashboards and a tool/grafana_sync.dart that copies and validates dashboard JSON` (fine della copia manuale documentata nel README; `allowUiUpdates: true` significa che le modifiche da UI vengono sovrascritte ogni 30 s — da dire chiaramente).
- **Fuori repo (CHIEDERE)**: `GF_PLUGINS_PREINSTALL=yesoreyeram-infinity-datasource@4.1.1` + restart Grafana. **Fallback senza plugin**: pannello Node graph da due query istantanee Prometheus (`nodes`/`edges`) con la ricetta `label_join` — funziona oggi, ma senza stat/arc/icone.
- **Rischi**: 200 nodi visibili di default (aggregare/top-N); Infinity è un plugin (pinnare la versione); i nomi progetto/agente escono verso il bridge Docker (host-local) → stesso opt-in della F4.

### F6 — Il vault Obsidian (3 PR, ~4 giorni; **sospesa finché l'utente non installa Obsidian** — vedi §7.3-B; nel frattempo `graphify export obsidian --dir …` esiste già a costo zero)

- **Obiettivo**: la memoria dell'assistente diventa Markdown navigabile, interrogabile con Bases, disegnabile con Canvas; una sola cartella per codice e memoria.
- **Consegna visibile**: Impostazioni → «Vault Obsidian» (toggle, cartella, «Rigenera», conteggio note/canvas); pulsanti «Apri in Obsidian» su run, nodo e progetto (attivi solo se `obsidian` è su PATH o esiste un `.desktop`, altrimenti suggerimento di installazione); `Runs.base` con tabella + kanban per verdetto; `recaps/<data>.md` con lo snapshot delle metriche del giorno e il link alla dashboard Grafana.
- **PR 6.1** `feat(vault): ObsidianVaultExporter writes runs/files/commands/projects/decisions/memory with quoted wikilinks and an ownership manifest` (debounced su `recordRun`, mai sovrascrive note non sue; summary sì, prompt grezzo no o opt-in — stessa disciplina delle label Prometheus).
- **PR 6.2** `feat(vault): .base views, JSON Canvas boards per run/project/recap, first-run .obsidian preseed` (writer JSON Canvas 1.0 a mano, ~120 righe; `graph.json` di Obsidian scritto **solo alla creazione**, formato community-sourced).
- **PR 6.3** `feat(vault): "Esporta codice" runs graphify export obsidian into <vault>/code/<project>; "Apri in Obsidian" via url_launcher` (già in pubspec; `obsidian://open?vault=…&file=…`, fallback `obsidian:///path/assoluto`; dal 1.13 Obsidian chiede conferma una volta).
- **Skill**: copiare `obsidian-markdown`, `obsidian-bases`, `json-canvas` da `kepano/obsidian-skills` (MIT) come skill di progetto per l'agente e per Claude Code, dopo averle lette una volta (testo di terzi iniettato nei prompt).
- **Test**: escaping YAML, sanitizzazione nomi file (come `safe_name` di graphify), manifest che protegge file esterni, `.base` che fa parse YAML, `.canvas` che valida contro lo schema 1.0.
- **Rischi**: Obsidian non installato → valore zero finché l'utente non lo installa (gratis, fuori repo, **chiedere**); 10k note di codice sono pesanti per l'indexer e la graph view di Obsidian **[non verificato]** → cartella `code/` opt-in; finché gli import non sono risolti le note graphify portano wikilink brutti (`[[....modelsrun_verdict.dart]]`) → preferire l'upgrade F8.1 o post-processare; Bases senza versione di schema (annotare la versione minima nell'intestazione).

### F7 — L'agente usa il grafo (2 PR, ~1,5 giorni)

- **Sostituita** da [`2026-10-13-graph-f7-agent-uses-graph-design.md`](2026-10-13-graph-f7-agent-uses-graph-design.md). Questa sezione era scritta su graphify-mcp, prima che la F3 e la F4 portassero il grafo del codice in app per ogni progetto. graphify-mcp resta fuori dall'app (D9). Lo strumento dell'agente è `code_map`, sulla scansione dell'app, con l'API dei tipi che arriva senza chiederla. Quello che segue è il piano di allora.
- **Obiettivo**: il planner ragiona sull'architettura prima di leggere file; meno token sulla GPU unica.
- **Consegna visibile**: in Impostazioni → MCP una ricetta pronta «graphify (progetto corrente)» **stdio**, trusted read-only; nelle run si vede `query_graph` chiamato prima dei `readFile`; il tool MCP di BrainiacPlus espone anche nodi/vicini del grafo unificato.
- **PR 7.1** `feat(mcp): graphify-mcp stdio recipe per active project` — `~/.local/share/uv/tools/graphifyy/bin/python -m graphify.serve <project>/graphify-out/graph.json` (mai `--transport http` sulla 8080 contesa; se HTTP, `--port 8079`); una istanza per progetto finché 0.9.12 non ha `project_path`.
- **PR 7.2** `feat(ai): planner persona consults the code graph; run detail shows blast radius` + tool `graph_neighbors` nel `BrainiacMcpServer`.
- **Test**: integrazione con fixture; la trust gate per-server resta: strumenti di scrittura futuri restano «chiedi».
- **Rischi**: il grafo contiene contesto proprietario → stdio/loopback only; il nudge nei prompt va misurato (token in più vs file letti in meno).
- **Esito (2026-10-13, costruita, tutta spenta)**: il design e l'esito sono in [`2026-10-13-graph-f7-agent-uses-graph-design.md`](2026-10-13-graph-f7-agent-uses-graph-design.md) (§15). Sono 14 commit da `5ce660b` a `6fc61d6`, più il documento.
  - Ci sono la mappa al posto della lista dei 60 file, lo strumento `code_map`, la mappa per il planner, l'API dei tipi in `verify`, dopo una scrittura e nel prompt «Risolvi con l'AI», la ricognizione di ogni esecuzione nel dettaglio e l'harness della misura.
  - **Nessun interruttore acceso**: la misura A/B sulla GPU aspetta l'OK dell'utente, quindi in produzione nulla cambia. La PR 7.6 (`code_map` nel server MCP) aspetta il suo OK.
  - Misurato senza GPU: la mappa costa +124 token su rete7 e ne risparmia 450 su bp, nel prompt di sistema del primo turno.

### F8 — Opzionali, ognuno con il suo OK (quando il resto è stabile)

- **8.1 Upgrade graphify 0.9.12 → 0.9.84** (`uv tool upgrade graphifyy`, `graphify claude install`, `graphify update . --force` per lo shrink guard, re-label): line numbers → «apri alla riga» da qualsiasi nodo; `schema_version`/`community_name`; licenza ora Apache-2.0 (documentarlo); churn alto upstream → pinnare la versione nelle doc. **Chiedere.**
- **8.2 Nomi delle community col modello locale**: `graphify label . --backend openai --max-concurrency 1` con `OPENAI_BASE_URL=http://127.0.0.1:8081/v1` (Qwen3.8-27B) in coda seriale; smettere di gitignorare `.graphify_labels.json` o affidarsi a `community_name`. Le label LLM sono INFERRED: tenere visibili i numeri di coesione.
- **8.3 Exemplar → tracce**: exporter in OpenMetrics (`# EOF`, exemplar `trace_id` sui `_total` e sui `_bucket`, ≤ 128 code point), Prometheus `--enable-feature=exemplar-storage`, **container Tempo** (grafana/tempo:3.1.0, OTLP su una porta libera es. `127.0.0.1:4328` perché openlit ha 4317/4318), datasource Prometheus con link exemplar → Tempo, lista di endpoint OTLP in Impostazioni invece della costante. Da un picco in Grafana alla run esatta nel Traces Drilldown già installato. **Chiedere (container).**
- **8.4 Native histogram economici**: `convert_classic_histograms_to_nhcb: true` sul job `brainiacplus` (Prometheus ≥ 3.x). Bucket congelati (le liste non si toccano più). Una riga di config fuori repo.
- **8.5 Impeller / Flutter 3.47 e shader**: A/B `--enable-impeller` vs Skia in `--profile`; fragment shader per il glow dei nodi come post-effetto a passata unica (precache, riuso `FragmentShader`, `#ifdef IMPELLER_TARGET_OPENGLES` per la y invertita). Backend Impeller su Linux: **OpenGL ES, non Vulkan** (corretto il 2026-11-15 sui sorgenti dell'engine 3.50, `shell/platform/linux/fl_engine.cc`: il runner GTK accetta solo `opengl` o `software`, `kVulkan` dà «Unsupported renderer type»). Dal 2026-11-15 l'SDK è la 3.50 e Impeller è già il default: la gamba da chiedere nell'A/B è Skia (`--no-enable-impeller`), ancora da misurare sulla R9700. Upgrade SDK = **chiedere** (2.269+ test da rifar passare).
- **8.6 Pulizia `graphify-out/`**: `GRAPHIFY_NO_BACKUP=1` nell'ambiente dell'hook o pruning degli snapshot > 14 giorni (~95 MB), e una decisione esplicita se `graph.json` resta tracciato (198 commit da 7,9 MB) o diventa artefatto ricostruito dall'hook. Cambia una convenzione del repo → **chiedere**.
- **8.7 Patch upstream** a `extractors/dart.py` per risolvere `package:`/relativi (rev.: `exports` e `part of` sono già nella 0.9.84, la direttiva `part 'x.dart'` lato libreria no) — beneficio per tutta la community Flutter; il resolver in-app resta come fallback pragmatico.
- **8.8 Posizione di `knowledge_graph.json`** (rev., ex PR 1.3): oggi `<cwd>/.brainiac/`, gitignorato, letto anche dal server MCP (`brainiac_mcp_server.dart:79`) e documentato nel README; il worktree non ne ha uno e il checkout principale ha 31 task di cui 0 con `verdict`. Spostarlo (radice del progetto da `RunMeta.project`? app data dir?) cambia cosa vedono MCP, hook e backup → **domanda all'utente**, poi migrazione con copia del file esistente (15 KB).

### Riepilogo stime e dipendenze

| Fase | PR | Giorni | Dipende da | Richiede OK utente |
|---|---|---|---|---|
| **Fase 1** (ex F0+F1, rivista) | 7 commit | ~3 | — | nessuno in repo (il riavvio di Prometheus in `~/ai/compose` resta una richiesta separata, in parallelo) |
| F2 Rendering | 3 | 5 | F1 | — (eventuale `graphs`) |
| F3 Obsidian-like UX | 3 | 4 | F2 | — |
| F4 Join + metriche | 3 | 4 | F1, F0 | toggle progetto = scelta utente |
| F5 Grafana | 2 | 2 | F4 | plugin Infinity |
| F6 Vault | 3 | 4 | F1 (F4 per recap) | installare Obsidian |
| F7 Agente | 2 | 1,5 | F1 | — |
| F8 Opzionali | — | var. | — | tutti |

Totale nucleo (Fase 1 + F2–F7): ~20 PR, ~23 giorni-persona indicativi; MVP visibile già dopo Fase 1 + F2 (~8 giorni): grafo del codice vero, fluido, con freschezza, e un'app che dice quando le dashboard sono vive.

---

## 6. Rischi e alternative scartate (con il perché)

### 6.1 Rischi principali e mitigazioni

| Rischio | Probabilità / impatto | Mitigazione |
|---|---|---|
| I fps del painter non reggono 10k nodi su Skia | media / alto | Misurare al primo prototipo (F2.3) in `--profile`; LOD per community **prima** di tutto; solo poi valutare Impeller (F8.5) |
| `graph.json` cambia formato tra release graphify | alta / medio | Parser tollerante + fixture; pin della versione nelle doc; `schema_version` dalla 0.9.84 |
| Id community instabili tra rebuild | certa / medio | Chiave = etichetta; posizioni iniziali seminate per id di nodo, non per community |
| Cardinalità metriche | bassa / alto | Allow-list in codice + test; `project` opt-in; mai path, prompt, nomi liberi |
| Join run↔codice sbagliato (path eterogenei) | media / medio | Normalizzazione alla registrazione + test sugli edge case; scope per `RunMeta.project` |
| Due scrittori nel vault (app + utente) | media / alto | Manifest di ownership; l'exporter non modifica mai file non suoi; `.obsidian/graph.json` solo alla creazione |
| Prometheus che muore di nuovo in silenzio | alta / alto | Probe in app (F0), tag pinnato, eventuale unità systemd; root cause da indagare |
| Scope creep («migliora tutto») | alta / alto | Fasi e PR micro-change con gate misurabili; extra scoperti in corsa → segnalati, non fatti di nascosto |
| Upstream graphify in churn (1.564 issue, release giornaliere) | alta / basso | Non dipendere dalla roadmap upstream: resolver e loader in casa |

### 6.2 Alternative valutate e scartate

- **Incorporare `graph.html` di graphify in una WebView**: vis-network da unpkg.com (dipendenza online, contro la scelta loopback), plugin WebView nativo (fuori policy, debole su Linux), e vis-network stesso dichiara fluidità «fino a qualche migliaio di nodi» **[doc vis-network 6–9, non misurato]**.
- **Pacchetti grafo da pub.dev**: nessuno documenta 10k nodi o Barnes-Hut; diversi sono fuori finestra di manutenzione o non verificati (vedi §3.5). L'algoritmo è una specifica pubblica stabile da dieci anni: meglio ~800 righe testabili in casa.
- **cosmos / cosmograph (layout su GPU)**: CC-BY-NC (non permissiva) e richiede compute WebGL; Flutter stable non espone vertex/compute shader fuori da Flutter GPU (preview, canale main).
- **Flutter GPU / flutter_scene**: preview senza garanzie API, solo canale main → non per produzione su 3.44/3.47.
- **Obsidian come dipendenza runtime** (CLI, Local REST API, MCP a `/mcp/`): richiede l'app desktop aperta, non è installato, l'API key è un segreto da custodire, il client MCP in app ha solo trasporto stdio (servirebbe un `HttpMcpTransport` con CA self-signed). Resta come **fase 2 opzionale** se l'utente adotta Obsidian; il valore principale si ottiene senza (vault scritto da noi).
- **Dipendenza `json_canvas` da pub.dev**: uploader non verificato, 2 anni, 8 download → scrivere i ~20 campi a mano.
- **Grafana embedded nell'app** (iframe/WebView o PNG): `allow_embedding` false di default, WebView = plugin nativo, **image renderer rimosso in Grafana 13**. Deep link via `url_launcher` + pannelli chiave resi nativamente dall'API HTTP di Prometheus è il compromesso onesto.
- **Node graph solo da Prometheus come vista principale**: senza stat/arc/icone e con attrito sui nomi dei frame (documentato da Grafana stessa) → resta come fallback zero-plugin.
- **Push OTLP delle metriche a Prometheus** invece dello scrape: receiver senza auth, traduzione dei nomi che cambia le dashboard, duplicazione del percorso → esperimento futuro, non ora.
- **Git Sync di Grafana** per i dashboard: GA ma richiede GitHub/GitLab/Bitbucket remoto, non un path locale; il file provisioning + un tool di sync in repo basta.
- **Neo4j / FalkorDB** come store del grafo: un container e un linguaggio di query per 10k nodi che un CSR in memoria interroga in microsecondi; graphify li esporta se un giorno serviranno.
- **Riscrivere il modello `KnowledgeGraph`**: il file persistito e i quattro consumatori restano compatibili; si aggiunge l'astrazione `GraphSource` sopra, non si rompe sotto.
- **Native histogram veri dal nostro exporter**: richiedono protobuf; «estensione del formato testo non pianificata» → `convert_classic_histograms_to_nhcb` lato Prometheus.
- **Server MCP di graphify in HTTP sulla porta di default**: 8080 è già del backend Go e del container llamacpp → stdio, o `--port 8079`.

### 6.3 Cosa resta incerto (dichiarato)

- fps del painter sul grafo completo (misurato solo il layout); ~~backend Impeller Linux (Vulkan vs GLES)~~ **chiuso il 2026-11-15: OpenGL ES** (F8.5); formato di `.obsidian/graph.json` (community-sourced); carico di Obsidian con 10k note; data esatta di rilascio di Grafana 13.0 (press 2026-04-21, terzi 2026-04-14); versione in cui graphify è passato a Apache-2.0; claim prestazionali di sigma.js/cosmos (vendor); perché i task nel grafo live non hanno `verdict` nonostante il codice lo scriva dal 2026-08-27; perché `prometheus` è uscito con 255 il 2026-08-25.

---

## 7. Revisione (revisore avversario, 2026-10-10 sera)

### 7.1 Metodo

Rifatti dal vivo i probe (porte 9090/3001/4318/5000/9464 con `curl` e `ss -ltnp`, `docker ps -a` dell'utente, `docker context ls`, `graph.json` con Python, lo script `darttiming/load_graph.dart`, `graphify-mcp --help`, `which obsidian`); riletti i file del repo citati nel piano (modello, recorder, controller, provider, schermate, exporter OTLP, server HTTP, hook git, test); ri-fetchate le fonti primarie: PyPI `graphifyy`, API GitHub e `extractors/dart.py` di `Graphify-Labs/graphify@v8`, `obsidian.md/changelog` e `obsidian.md/help/bases/views`, `help.obsidian.md/cli`, release GitHub di Prometheus, docs Grafana (node graph, what's-new 2026-04-14), catalogo Infinity + `LICENSE` del repo, pub.dev (`graphs`, `graphview`), blog Flutter 3.47. Nulla toccato nel repo; `sudo` non disponibile in sessione.

### 7.2 Fatti corretti nel testo (claim → verifica → effetto)

| Claim della prima stesura | Verifica | Effetto sul piano |
|---|---|---|
| Container `prometheus` `Exited (255)` dal 2026-08-25 | `docker ps -a` dell'utente non mostra **nessun** container di `monitoring.yml` (girano nel demone di root); `127.0.0.1:9090` rifiuta la connessione, `:3001` risponde Grafana 13.1.0, `:4318` e `:5000` ascoltano | Il fatto che conta (Prometheus giù → dashboard vuote) regge; exit code e data marcati «non riproducibili». Il riavvio resta fuori repo |
| `graph.json` 9.504/12.873/530 @ 8428044; community «non deterministiche» | 9.634/13.045/509 @ 9a72eae (cambiato due volte durante la revisione); l'hook `post-commit` fissa `PYTHONHASHSEED=0` → deterministico a parità di input, rinumerato a ogni variazione | Chiave = etichetta confermata; numeri aggiornati |
| Import Dart: 0/1.464; resolver 1.530/2.830 in 19 ms; parse 77 ms | 0/1.490; 1.581/2.887 su 554 file in 21 ms; totale 100 ms, RSS 214 MB (`load_graph.dart` rieseguito) | Confermato, cifre aggiornate |
| 0.9.84 porta `source_location`, `schema_version`, `community_name`, `project_path` | `source_location` ed `exports` letti in `extractors/dart.py@v8`; `schema_version` nelle note 0.9.78; `community_name`/`project_path` **assenti** da note 0.9.65–0.9.84 e README → non verificati; import `package:`/relativi non risolti nemmeno upstream | Il resolver in-app non è un ripiego temporaneo |
| Licenza upstream Apache-2.0 | API GitHub `Apache-2.0`; PyPI 0.9.84 `license_expression: Apache-2.0` con `LICENSE-MIT` ancora nel wheel; 0.9.12 installata: MIT | Confermato; versione del cambio non determinata |
| «Quattro parser» dei props delle run | Due: `AgentRunInfo.fromNode` (provider, sheet; `DayRecap` riceve già `List<AgentRunInfo>`) e la copia a mano in `_agentRuns` | PR 1.2 ridotta a C6 |
| L'app «linka al dashboard sbagliato per gli agenti» | L'unico link (`ai_chat_panel.dart:835`) parte dal chip GPU tok/s e apre il dashboard GPU: corretto; manca del tutto un link al dashboard agenti | «fix link» → «aggiungi link» (C2) |
| 77 test su 2.701 | 65 knowledge/graph + 24 observability = 89 su ~2.740 occorrenze | Cosmetico |
| `graphs` 2.3.2 «consentita ma da dichiarare» | pub.dev: pubblicata 2 anni fa, publisher `tools.dart.dev`; la policy chiede `dart.dev`/`flutter.dev`/`google.dev` **oppure** aggiornamento negli ultimi 12 mesi | Non ammessa senza chiedere; tolta dal piano (non serve) |
| Impeller su Linux: Vulkan o GLES «in conflitto» | Blog Flutter 3.47 (2026-08-12): «Impeller becomes the default renderer for macOS, Windows, and Linux», «Vulkan on Windows and Linux», testo SDF. **Riletto il 2026-11-15 sui sorgenti dell'engine 3.50** (`shell/platform/linux/fl_engine.cc`): il runner GTK accetta solo `opengl` o `software`, `kVulkan` dà «Unsupported renderer type» | ~~Risolto a favore della fonte primaria~~ La frase del blog non vale per il runner GTK: nell'app Impeller disegna su **OpenGL ES**; resta da misurare sulla R9700 |
| Image renderer rimosso in Grafana 13.0 | What's-new 2026-04-14: supporto al plugin rimosso, resta solo come servizio separato | Confermato |
| Obsidian 1.14.4 pubblico 2026-10-05; Bases kanban 1.14; CLI richiede l'app | Changelog: «1.14 Desktop» 2026-10-05, «1.14.4 Desktop» 2026-10-01; `help/bases/views`: Table/Cards 1.9, List/Map 1.10, Kanban 1.14; CLI: «requires the Obsidian app to be running» | Confermato; Obsidian non installato (`which obsidian` vuoto, niente `~/.config/obsidian`) |
| Prometheus 3.15.0 (2026-09-24), LTS 3.13.x | Release GitHub: 3.15.0 2026-09-24 «Latest», 3.13.4 2026-09-29 LTS | Confermato |
| Infinity 4.1.1 Grafana Labs, Apache-2.0 | Catalogo: 4.1.1, aggiornato 2026-10-05, Grafana Labs; `LICENSE` del repo: Apache 2.0; **non installato** sul Grafana locale (nessun datasource `infinity`) | Confermato |
| Node graph: 200 nodi, Force > 500, data link sì / actions no | Docs Grafana: identico | Confermato |
| README «dice il contrario» | Il README descrive il setup e documenta che il target è `down` ad app chiusa; non sa che Prometheus è giù | Attenuato: manca una sezione «come accorgersi che non funziona» (C1) |
| KG live 53/30, 31 task, 0 `verdict`; worktree senza `.brainiac/` | Confermato (13 task con props, 0 con `verdict`); `.brainiac/` gitignorato, relativo alla cwd, letto anche dal server MCP | Causa dei verdetti mancanti ancora non indagata |
| `graphify-mcp` HTTP di default su 8080 | `--transport {stdio,http}` default stdio; `--port` default 8080 | Confermato: stdio in F7 |

### 7.3 Obiezioni all'architettura e decisioni prese

- **A. «Un grafo solo» da 10k nodi di codice + run: usabile?** Non come vista unica. Il codice domina (9,6k nodi) e le run sono 53 nodi; il join su path funziona solo per progetti con un `graphify-out/` e il worktree in cui gira l'agente non ha nemmeno `.brainiac/` → oggi zero coppie join. Il super-grafo delle community (~510 nodi, 0,25 ms/tick) è l'unica vista «tutto» leggibile; il lavoro vero si fa sul grafo locale (vicinato a 1–2 hop). **Decisione**: niente `UnifiedGraph`/`GraphSource` in Fase 1; due grafi distinti (codice, esecuzioni) e, in F4, una funzione `runsTouching(path)` invece di un modello fuso; LOD per community obbligatorio prima di qualunque vista completa (F3.1 prima di F3.2).
  - **Aggiornata con la F3 (2026-10-11)**: il super-grafo è per **cartelle**, non per community. Solo 30 dei 2.023 archi d'import file→file cadono dentro una community di graphify, che si tiene insieme con `dart:io`, `flutter_test` e le stringhe URI, non con gli import (F3 §1.2). La sostanza della decisione resta: una vista aggregata prima di ogni vista completa (le cartelle, che si aprono sul posto nei loro file) e il grafo locale (il Vicinato) come vista di lavoro. Cambia l'aggregatore, che ora è un posto che chi scrive il codice riconosce, con chiavi stabili (i path) invece di id di community rinumerati a ogni rebuild.
- **B. Il vault Obsidian duplica stato e deriva.** Tre scrittori (exporter dell'app, `graphify export obsidian`, l'utente); 9.926 note di codice riscritte a ogni rebuild con community rinumerate; `.obsidian/graph.json` scritto «solo alla creazione» → `colorGroups` stantii alla prima rinumerazione; Obsidian non è installato → valore zero finché l'utente non lo installa. **Decisione**: F6 sospesa fino all'installazione (richiesta all'utente); quando riparte, il vault contiene **solo** run/memoria/decisioni (centinaia di note, scritte dall'app con manifest), il codice si linka per path (`obsidian://open?path=`) e si esporta a richiesta con `graphify export obsidian`, non in automatico.
- **C. L'overlay metriche da Prometheus lega il grafo a Docker.** La F4.3 originale interrogava `:9090` con fallback ai props: Prometheus è giù da settimane senza che nessuno se ne accorgesse, quindi l'overlay sarebbe stato quasi sempre «in fallback» in silenzio. **Decisione**: lo stile dei nodi si calcola dai props già nel grafo (`startedAt`, `durationMs`, `outcome`, `verdict`: ≤ 200 run, istantaneo, nessuna dipendenza); `PrometheusClient` diventa opzionale, serve solo la storia oltre il cap e dichiara il proprio stato in UI. Il loopback non è violato (è `127.0.0.1:9090`), ma la dipendenza va resa visibile, non nascosta.
- **D. Regola loopback.** Per l'app nessuna violazione: ogni endpoint è `127.0.0.1`. Tre sfumature: `:9464` è sul bridge Docker per scelta (deve esserlo, è il target di scrape) → i JSON `/graph/*` della F5 devono esporre di default solo enum chiusi (agenti → strumenti → esiti) e nomi di progetto/community (= nomi di file) solo con lo stesso opt-in delle label `project`; `graphify-mcp` in HTTP occuperebbe la 8080 contesa → stdio (già nel piano); `GF_PLUGINS_PREINSTALL` e `image: latest` fanno uscire il container Grafana su Internet (lo stack è già così) → pinnare i tag quando si chiede il riavvio.
- **E. Policy dipendenze.** `graphs` non passa la corsia «senza chiedere» (2 anni, publisher fuori lista) e non serve; `url_launcher` è già presente (flutter.dev); WebView mai; `json_canvas` escluso (uploader non verificato). Fase 1–3: **zero** nuove dipendenze. Infinity, Obsidian, Tempo, upgrade graphify/Flutter: tutti «chiedere», come già scritto.
- **F. La Fase 1 era troppo grande e in contraddizione con la F2.** F1 prometteva «tutti i file del progetto con archi veri» nel renderer attuale, che il piano stesso dichiara illeggibile oltre ~18 chip per anello; PR 1.3 spostava il file di persistenza che server MCP e README danno per fisso (decisione dell'utente, non un fix); PR 1.2 introduceva un'astrazione (`GraphSource`) senza consumatori. **Decisione**: Fase 1 = 7 commit (§5), consegna = vicinato import del file selezionato + badge di freschezza + pipeline onesta + link al dashboard agenti + parser unico + path normalizzati e scrittura asincrona; spostamento del file → F8.8 (domanda); `graphify update` dall'app → F8 (OK utente, passa da `CommandGuard` in `lib/features/terminal/services/`).
- **G. Il «fix» al link Grafana era un errore di diagnosi**: il chip GPU apre il dashboard GPU, com'è giusto; manca il link agenti → C2 aggiunge, non sostituisce.
- **H. Determinismo delle community**: più sfumato di «non deterministico» (l'hook fissa il seed), ma la conclusione non cambia: id rinumerati a ogni variazione del codice → chiave = etichetta, posizioni seminate per id di nodo.
- **I. Dettagli che avrebbero rotto la Fase 1 se ignorati**: `_CodeEditor` apre `props['path']` assoluto → il builder del vicinato deve emettere path assoluti; `EdgeRelation` nuovo (`imports`) è compatibile perché `fromJson` mappa l'ignoto su `unknown`; i test MCP esistenti fissano stringhe («esito passed», «12 run registrate») → C6 aggiunge, non riordina; `ProjectGitService` non ha oggi un `headSha()` → va aggiunto sul `CommandRunner` iniettabile, non con un `Process.run` diretto.

### 7.4 Cosa cambia nel piano

- **Fase 1** riscritta (7 commit, ~3 giorni) e sostituisce F0+F1; nessun passo richiede l'OK dell'utente dentro il repo. Il riavvio di Prometheus (tag pinnato, `extra_hosts` su grafana, healthcheck openlit) resta una richiesta separata, in parallelo, fuori repo.
- **F2–F3** invariate (il benchmark Barnes-Hut regge: 7,2 ms/tick su 9,4k nodi; i fps del painter restano la prima cosa da misurare in `--profile`). F3.1 (LOD) prima di F3.2.
- **F4.3** rivista: stile dai props prima, Prometheus opzionale e dichiarato. **F5.1** rivista: enum-only di default sul bridge, nomi opt-in. **F6** sospesa fino all'installazione di Obsidian, con perimetro ridotto (run/memoria/decisioni). **F7** invariata (stdio). **F8**: aggiunta 8.8 (posizione di `knowledge_graph.json`), 8.7 aggiornata (`exports`/`part of` già upstream).
- **Decisioni che restano all'utente**, in ordine di urgenza: riavvio e pin di Prometheus in `~/ai/compose/monitoring.yml`; installare Obsidian (prerequisito di F6); plugin Infinity (F5); upgrade graphify 0.9.12 → 0.9.84; eseguire `graphify update` dall'app; posizione del file di persistenza; pulizia di `graphify-out/` (151 MB, `graph.json` tracciato in 198 commit); Flutter 3.47/Impeller.

### 7.5 Ancora non verificato dopo la revisione

Exit code e data del container `prometheus` (serve `sudo docker ps -a`); ~~perché le run registrate dal 2026-08-27 non hanno `verdict`~~ **spiegato nella F3 (§1.4 del suo design)**: l'unica run `background` è del 2026-07-24, prima di b35530c che ha introdotto il verdetto; le run `inline` hanno `classifyRun` solo da ffe5156 (2026-10-10 14:05); quelle registrate dopo sono uscite da un binario precedente (il bundle release è del 2026-10-06). Il codice di oggi scrive il verdetto, nessuna run registrata è passata da lì; `community_name` e `project_path` nella 0.9.84 (assenti da note e README); fps del painter sul grafo completo (misurato solo il layout); comportamento di Obsidian con 10k note; versione del cambio di licenza di graphify; carico di `Isolate.run` con 8 MB di JSON su una macchina più lenta di questa (Ryzen 9 9950X3D).

---

*File di supporto nello scratchpad: `obsidian-2026-10-10.md`, `graphify-research-notes.md`, `prometheus-grafana-2026-10-10.md`, `bh_bench.dart` + `bench_results.txt` (benchmark Barnes-Hut), `darttiming/load_graph.dart` (loader + resolver import), `gfy/obsidian/` (vault di prova generato da graphify).*
