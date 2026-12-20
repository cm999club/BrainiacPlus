# Export Prometheus delle metriche agent — design (osservabilità fase 2)

Data: 2026-08-24 · Stato: approvato in chat · Branch: `feat/prometheus-export`

## Obiettivo

Le run degli agenti (esiti, durata, iterazioni, token, coda, stato backend)
diventano metriche Prometheus scrape-abili, così il Grafana dello stack Docker
della workstation (`127.0.0.1:3001`) le grafica accanto a quelle GPU
(`amd-exporter`) e llama.cpp. Fase 1 (già in main): il knowledge graph registra
ogni run con `RunMeta`; la schermata Agent Runs le mostra in-app. Fase 2
(questa): le stesse informazioni escono dall'app in un formato standard.

## Decisioni prese (e perché)

1. **Exporter dentro l'app Flutter** (approccio A). Le run nascono e muoiono
   nell'app: il ciclo di vita dell'exporter coincide per costruzione. Il
   backend Go è spesso spento e la 8080 è contesa (llamacpp) — l'approccio B
   (endpoint Gin) resta possibile in futuro per metriche *del backend*, che è
   un concern separato. L'approccio C (OTLP → openlit/ClickHouse, già nello
   stack) è la pipeline "LLM observability" nativa ma non è Prometheus: rinvio.
2. **Formato di esposizione scritto a mano.** `pubspec.yaml` è locked
   («Sicurezza e file locked»): niente dipendenza `prometheus_client`. Il
   formato è testo semplice (~150 righe di codice con test).
3. **Bind loopback + gateway dei bridge Docker, mai `0.0.0.0`.** Un processo
   che ascolta solo su `127.0.0.1` è irraggiungibile dai container (llamacpp
   "funziona" perché binda tutto). I gateway dei bridge (`172.16-31.x.1`,
   interfacce `docker0`/`br-*`) sono host-locali: i container arrivano via
   `host.docker.internal` (extra_host già configurato nel compose), la LAN no.
   La postura loopback-only del progetto resta intatta.
4. **Instrumentare il choke point, non ricalcolare dallo storage.**
   `KnowledgeGraphController.recordRun` vede TUTTE le run (inline, background,
   team) già oggi. I counter sono in-process e ripartono da zero al riavvio:
   semantica Prometheus standard (`rate()`/`increase()` la gestiscono). Il
   grafo pruna a 200 run, quindi NON è una base valida per counter monotoni.
5. **Solo numeri e label a cardinalità chiusa.** Mai prompt, summary, path di
   progetto o nomi di modello liberi nelle metriche: niente leak e niente
   esplosione di serie.

## Architettura

Tre unità nuove in `lib/features/ai_assistant/observability/`:

### `metrics_registry.dart`
`MetricsRegistry` con tre primitive: `Counter`, `Gauge`, `Histogram`
(bucket cumulativi + `_sum` + `_count`), tutte con label. `render()` produce il
formato di esposizione Prometheus (`# HELP`/`# TYPE` + serie, label escapate,
ordine deterministico). Nessuna dipendenza da Flutter: puro Dart, testabile.

### `metrics_http_server.dart`
`MetricsHttpServer.start(registry, {port: 9464})`: enumera con
`NetworkInterface.list()` gli indirizzi IPv4 di loopback e dei bridge Docker
(interfaccia `docker0`/`br-*` con IP in `172.16.0.0/12`), binda un
`HttpServer` per indirizzo. `GET /metrics` → 200 `text/plain; version=0.0.4`;
tutto il resto → 404. Se l'enumerazione fallisce → solo loopback, log. Se la
porta è occupata → log e stato `disabled(reason)`: **l'osservabilità non fa
mai crashare l'app**.

### `metrics_providers.dart`
- `metricsRegistryProvider` (keepAlive) — il registry con le metriche
  dichiarate.
- `metricsExporterProvider` — guarda `metricsExporterEnabled` nei settings e
  fa start/stop del server a runtime.
- Wiring degli eventi: `KnowledgeGraphController.recordRun` chiama
  `registry.onRunRecorded(meta)` (guardato, non solleva mai); un listener
  sulla coda background aggiorna `queue_depth`; i provider di stato backend
  (model management v1) aggiornano `backend_up` e `failover_active`.

### Settings
`ExtendedAppSettings.metricsExporterEnabled` (bool, **default true**; chiave
assente = true). Toggle «Prometheus metrics» nella tab AI Services, vicino a
stato backend/failover. Porta fissa 9464: niente configurabilità inutile.

## Metriche v1

| Metrica | Tipo | Label (cardinalità chiusa) |
|---|---|---|
| `brainiacplus_runs_total` | counter | `outcome`: completed\|failed\|stopped\|cancelled\|interrupted · `source`: inline\|background\|team · `plan_mode`: true\|false |
| `brainiacplus_run_duration_seconds` | histogram | `source` — bucket: 1, 5, 15, 60, 300, 900, 1800 |
| `brainiacplus_run_iterations` | histogram | `source` — bucket: 1, 2, 4, 8, 12 |
| `brainiacplus_run_tokens_total` | counter | `direction`: prompt\|completion (incrementato solo se `RunMeta` porta i token) |
| `brainiacplus_queue_depth` | gauge | `state`: queued\|running |
| `brainiacplus_backend_up` | gauge | `backend`: ollama\|ds4 |
| `brainiacplus_failover_active` | gauge | — |
| `brainiacplus_build_info` | gauge (=1) | `version` (costante di build) |

## Regola del set chiuso (2026-10-12)

Dalla F4 ([`2026-10-12-graph-f4-runs-meet-code-design.md`](2026-10-12-graph-f4-runs-meet-code-design.md),
§4) il punto 5 qui sopra è una regola del registro, non più una buona
intenzione di chi scrive le metriche.

**Ogni label dichiara i suoi valori.** `MetricsRegistry.counter/gauge/
histogram(nome, help, labels: {label: valori})` (tutte le combinazioni) o
`series: [{…}, …]` (solo quelle tuple; con `labels` insieme, i valori si
controllano su `labels` e partono a 0 solo le tuple). Gli insiemi sono
funzioni pure in `observability/metrics_labels.dart`:

| Funzione | Restituisce | Fuori dall'insieme |
|---|---|---|
| `outcomeLabel` | i 5 esiti | `other` |
| `sourceLabel` | `inline` · `background` · `team` | `other` |
| `toolLabel` | `ToolType.name` (17; `mcp` resta `mcp`, mai il server) | — |
| `toolResultLabel` | `ok` · `error` · `refused` | — |
| `stopLabels` | stop code (14) e verdetto (4) | senza verdetto → `none`/`none` |
| `agentLabel` | le 12 persone del registro | null → `none`, altro → `other` |
| `projectLabels` / `projectLabelOf` | nome della cartella sanitizzato, al più 20 progetti della dashboard (i primi per nome) | gli altri e i nomi in collisione → `other`; senza progetto → `none` |

- Un valore fuori dall'insieme si registra come `other`, poi scatta un
  `assert` in debug (il messaggio non riporta mai il valore: potrebbe essere
  un prompt o un path). Una chiave di label diversa da quelle dichiarate fa
  scattare lo stesso `assert`; in release le chiavi in più si scartano e
  quelle mancanti valgono `other`.
- `other` non parte a 0 quando è un'anomalia (una persona sconosciuta), così
  la serie compare solo se qualcosa non va.
- **Mai** in una label: prompt, summary, rationale, path, comandi, URL, nome
  del modello, nome del server MCP, nome utente, path del progetto. Un test
  registra esecuzioni e strumenti con stringhe avvelenate e le cerca in
  `render()`, opt-in acceso e spento: zero.

**Perché le serie partono a 0.** Prima una serie nasceva al primo `inc()`, già
a 1 (o a N): il primo campione che Prometheus leggeva conteneva l'evento, e
`increase()`/`rate()` non lo contano mai, perché misurano la differenza fra
campioni. In un'app desktop le sessioni sono brevi e quasi ogni combinazione
di label scatta una volta per sessione: misurato il 2026-10-12, 4 esecuzioni
finite in 15 giorni, `sum(increase(brainiacplus_runs_total[15d]))` = 3,0036.
Ora ogni serie dichiarata esiste, a 0, dal costruttore di `BrainiacMetrics`:
lo scrape dopo l'avvio la vede, e il primo evento è un incremento.

Fanno eccezione i gauge che leggerebbero una bugia a 0 prima della prima
sonda (`backend_up` = «giù», `queue_depth`, `failover_active`): restano con
valori aperti e nascono al primo `set`, dal wiring all'avvio.

**Le query aggregano, mai filtrano per `instance`.** Il 2026-10-11 il target è
passato da `host.docker.internal:9464` a `127.0.0.1:9464`: ogni espressione
del dashboard su un counter o un istogramma usa `sum by (…)`, nessuna nomina
`instance`, e ogni metrica che legge esiste nel registro appena creato;
`test/docs/grafana_dashboard_test.dart` lo controlla.

### Serie aggiunte dalla F4

| Metrica | Tipo | Label | Serie a 0 dall'avvio |
|---|---|---|---|
| `brainiacplus_tool_executions_total` | counter | `tool` (17), `result` | 51 |
| `brainiacplus_tool_duration_seconds` | histogram, bucket 0,05 · 0,25 · 1 · 5 · 30 · 120 · 300 | `tool` | 17 |
| `brainiacplus_run_stop_total` | counter | `stop_code` (14 + `none`), `verdict` (4 + `none`) | 75 |
| `brainiacplus_agent_runs_total` | counter | `agent` (12 + `none`), `outcome` | 65 |
| `brainiacplus_run_energy_joules_total` | counter | `source` | 3 |
| `brainiacplus_knowledge_edges_total` | counter | `source_type`, `target_type`, `relation` | task→file `wrote`, task→command `ran`, task→task `partOf` |
| `brainiacplus_knowledge_nodes` | gauge | `type` (8) | 8, poi dal grafo caricato all'avvio |
| `brainiacplus_knowledge_runs_pruned_total` | counter | — | 1 |
| `brainiacplus_project_runs_total` | counter, **opt-in** | `project`, `outcome` | ≤ 110 all'accensione |
| `brainiacplus_project_tokens_total` | counter, **opt-in** | `project`, `direction` | ≤ 44 all'accensione |
| `brainiacplus_project_energy_joules_total` | counter, **opt-in** | `project` | ≤ 22 all'accensione |

- Il padre di un team è un contenitore: conta in `runs_total`,
  `run_stop_total` e `agent_runs_total`, mai in token, energia e serie di
  progetto (le contano i sottocompiti).
- L'energia è quella **dell'intera GPU** nella finestra dell'esecuzione, in
  joule (unità di base; i pannelli in Wh dividono per 3600). Finestre
  concorrenti si sovrappongono: la somma è un massimo.
- **L'opt-in dei progetti** (Impostazioni → AI → Osservabilità, «Nomi dei
  progetti nelle metriche», spento di default, `metrics_labels_v1` nelle
  SharedPreferences): fuori dallo scrape finché è spento, HELP compreso;
  all'accensione e a ogni cambio della lista della dashboard le serie dei
  progetti partono a 0; spegnendolo spariscono subito, ma Prometheus tiene
  quello già letto fino alla ritenzione (15 giorni; l'admin API è spenta).
  Lo span OTLP porta `brainiac.project` solo con l'opt-in, con lo stesso
  valore della label.

Il punto «Metriche per-modello o per-progetto (cardinalità aperta)» fra i
fuori scope resta vero: i progetti entrano solo come insieme chiuso e su
richiesta, i modelli no.

## Configurazione stack (fuori repo, concordata)

1. Job scrape in `~/ai/monitoring/prometheus/prometheus.yml`:
   ```yaml
   - job_name: brainiacplus
     static_configs:
       - targets: ["host.docker.internal:9464"]
   ```
   Reload: `docker kill -s HUP prometheus` (config montata read-only, basta HUP).
2. Dashboard Grafana **«BrainiacPlus Agents»** — JSON versionato in
   `docs/observability/grafana-brainiacplus-agents.json`: esiti run (rate per
   outcome), durata p50/p95, iterazioni, token/h, profondità coda, stato
   backend + failover. Installata via provisioning se la dir è montata nel
   container `grafana`, altrimenti istruzioni di import in
   `docs/observability/README.md` (si verifica all'implementazione).

## Error handling

- Porta occupata / bind fallito → exporter `disabled` con motivo, app viva.
- Toggle OFF a runtime → server chiuso, socket rilasciati.
- Callback delle metriche sempre try/catch: un bug nell'exporter non deve
  rompere `recordRun` né la coda.
- Scrape assente/fallito: non è un problema dell'app.

## Testing

- Registry: formato di esposizione (HELP/TYPE, escaping, ordinamento),
  increment con label, bucket cumulativi + sum/count.
- Server: porta **effimera** (mai 9464 nei test), `GET /metrics` 200 col
  content-type giusto, altro path 404, porta occupata → disabled senza throw.
- Wiring: `recordRun` con `RunMeta` finti → serie attese; token null → nessuna
  serie token; toggle OFF→ON→OFF start/stop.
- Settings: roundtrip json con chiave assente = true.
- Gate soliti: `dart format`, `flutter analyze` 0, `flutter test` verdi.

## Fuori scope (esplicito)

- Metriche del backend Go (approccio B) — concern separato, eventuale spec futura.
- OTLP/openlit (approccio C) — rinviato.
- Persistenza dei counter tra riavvii, Pushgateway, porta configurabile.
- Metriche per-modello o per-progetto (cardinalità aperta).
