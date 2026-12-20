# Export OTLP delle run agent verso openlit — design (osservabilità fase 3)

Data: 2026-08-25 · Stato: approvato (automode) · Branch: `feat/otlp-export`

## Obiettivo

Ogni run agent diventa uno span OTLP inviato all'ingest **openlit** già
attivo nello stack Docker della workstation (`127.0.0.1:4318/v1/traces`,
verificato vivo: risponde `{"partialSuccess":{}}`). Con Prometheus abbiamo i
numeri aggregati; con openlit (ClickHouse) arrivano le run singole navigabili
nella UI LLM-observability. Fase 1 = knowledge graph, fase 2 = Prometheus,
fase 3 = questa.

## Decisioni

1. **OTLP/HTTP con JSON**, scritto a mano: encoding legale da spec OTLP,
   nessun protobuf, zero dipendenze (pubspec locked). Un solo span per run
   (`agent.run`), niente span per singola generazione in v1.
2. **Stesso choke point**: il hook del `KnowledgeGraphController` si estende a
   `onRunObserved(taskId, request, meta)` — l'exporter OTLP ha bisogno di
   taskId e testo della richiesta, che `recordRun` già possiede. Il wiring
   del provider chiama metrics facade E exporter OTLP, entrambi guardati.
3. **Endpoint fisso loopback** `http://127.0.0.1:4318/v1/traces`: coerente
   con la postura del progetto; niente config di endpoint in v1.
4. **La richiesta viaggia nello span** (cap 500 char, attributo
   `gen_ai.prompt`): è il valore aggiunto di openlit rispetto a Prometheus,
   e resta sulla macchina dell'utente. Summary/step NO (v1 minima).
5. **Toggle `otlpExportEnabled` default ON** accanto a quello Prometheus:
   fire-and-forget con timeout 3s, collector spento = tentativo silenzioso
   fallito (le run durano minuti: costo trascurabile), l'osservabilità non
   rompe mai la run.
6. **Id deterministici**: traceId/spanId derivati da hash FNV di
   (taskId, startedAt) — testabili, sempre non-zero, niente RNG.

## Componenti

- `observability/otlp_exporter.dart`: `OtlpRunExporter` con
  `buildPayload(taskId, request, meta)` (pura → testabile: resourceSpans/
  scopeSpans/span con `service.name: brainiacplus`, kind INTERNAL,
  start/end da `startedAt`+`durationMs` in nanos, status ERROR se outcome
  failed, attributi `gen_ai.operation.name`, `gen_ai.prompt` cappato,
  `gen_ai.usage.{input,output}_tokens` se presenti, `brainiac.{task_id,
  outcome,source,plan_mode,iterations}`) e `Future<void> export(...)`
  (POST JSON, timeout 3s connect+send, errori loggati e inghiottiti).
- `ExtendedAppSettings.otlpExportEnabled` (default true) + switch nella
  RuntimeHeroCard ("OTLP traces (openlit)").
- Hook: `onRunMetrics` → `onRunObserved(String taskId, String request,
  RunMeta meta)`; provider del grafo → metrics + OTLP (se abilitato,
  `ref.read` a call time: nessun lifecycle, l'exporter è stateless).

## Testing

Payload: id esadecimali di lunghezza giusta e non-zero, tempi in nanos
coerenti, status/attributi, prompt cappato, token assenti quando null.
Export: POST ricevuto da un HttpServer effimero (body decodificabile,
content-type json); disabilitato → nessuna richiesta; porta chiusa → nessun
throw. Settings: roundtrip default true. Regressione: wiring test aggiornati
alla nuova firma del hook. Gate soliti.

## Fuori scope

Span per generazione/tool-call, metriche OTLP, batching/retry/coda, endpoint
configurabile, TLS/auth.
