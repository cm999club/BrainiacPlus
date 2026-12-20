# Prometheus Export Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Le run degli agenti diventano metriche Prometheus su `:9464`, scrape-ate dallo stack Docker e graficate in Grafana.

**Architecture:** Registry di metriche in puro Dart (formato di esposizione scritto a mano, pubspec locked), HTTP server su loopback + gateway dei bridge Docker, wiring Riverpod agganciato a `KnowledgeGraphController.recordRun` (choke point di tutte le run) + coda background + provider di stato backend.

**Tech Stack:** Dart puro (`dart:io HttpServer`, `NetworkInterface`), Riverpod 2.x, zero dipendenze nuove.

**Spec:** `docs/superpowers/specs/2026-08-24-prometheus-export-design.md`

## Global Constraints

- `pubspec.yaml` è locked: NESSUNA dipendenza nuova.
- Porta esporta: **9464** fissa. Nei TEST sempre porta **0** (effimera), mai 9464.
- Mai `0.0.0.0`: bind solo loopback + IPv4 di interfacce `docker0`/`br-*` in `172.16.0.0/12`.
- Nelle metriche solo numeri e label chiuse: MAI prompt, summary, path, nomi modello.
- L'osservabilità non solleva mai: ogni callback guardato, bind fallito → disabled.
- Prefissi metrica: `brainiacplus_`. Default setting: `metricsExporterEnabled = true`.
- Gate per ogni task: `dart format lib test` + `flutter analyze` + test mirati verdi.

---

### Task 1: MetricsRegistry + facade BrainiacMetrics (puro Dart)

**Files:**
- Create: `lib/features/ai_assistant/observability/metrics_registry.dart`
- Test: `test/features/ai_assistant/observability/metrics_registry_test.dart`

**Interfaces:**
- Produces: `MetricsRegistry` con `Counter counter(String name, String help, {List<String> labelNames})`, `Gauge gauge(...)`, `Histogram histogram(..., {required List<double> buckets, ...})`, `String render()`. `Counter.inc({Map<String,String> labels, double by})`, `Gauge.set(double v, {labels})`, `Histogram.observe(double v, {labels})`. Facade `BrainiacMetrics` con `MetricsRegistry registry`, `void onRun(RunMeta meta)`, `void setQueueDepth({required int queued, required int running})`, `void setBackendUp(String backend, bool up)`, `void setFailover(bool active)`. Costante `kBrainiacVersion = '2.0.0'`.
- Consumes: `RunMeta` da `../knowledge/graph_recorder.dart` (campi: `outcome`, `durationMs`, `iterations`, `source`, `planMode`, `promptTokens?`, `completionTokens?`).

- [ ] **Step 1: test del formato di esposizione** — `metrics_registry_test.dart`:

```dart
import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_registry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MetricsRegistry', () {
    test('counter renders HELP/TYPE and labeled series', () {
      final r = MetricsRegistry();
      final c = r.counter('x_total', 'help text', labelNames: ['a']);
      c.inc(labels: {'a': 'v'});
      c.inc(labels: {'a': 'v'}, by: 2);
      final out = r.render();
      expect(out, contains('# HELP x_total help text\n'));
      expect(out, contains('# TYPE x_total counter\n'));
      expect(out, contains('x_total{a="v"} 3'));
    });

    test('label values are escaped (backslash, quote, newline)', () {
      final r = MetricsRegistry();
      r.gauge('g', 'h', labelNames: ['p']).set(1, labels: {'p': 'a"b\\c\nd'});
      expect(r.render(), contains(r'g{p="a\"b\\c\nd"} 1'));
    });

    test('histogram renders cumulative buckets, +Inf, sum and count', () {
      final r = MetricsRegistry();
      final h = r.histogram('d_seconds', 'h', buckets: [1, 5]);
      h.observe(0.5);
      h.observe(3);
      h.observe(60);
      final out = r.render();
      expect(out, contains('d_seconds_bucket{le="1"} 1'));
      expect(out, contains('d_seconds_bucket{le="5"} 2'));
      expect(out, contains('d_seconds_bucket{le="+Inf"} 3'));
      expect(out, contains('d_seconds_sum 63.5'));
      expect(out, contains('d_seconds_count 3'));
    });

    test('series without observations render nothing but HELP/TYPE', () {
      final r = MetricsRegistry();
      r.counter('never_total', 'h', labelNames: ['a']);
      expect(r.render(), isNot(contains('never_total{')));
    });
  });

  group('BrainiacMetrics', () {
    RunMeta meta({String outcome = 'completed', int? pTok, int? cTok}) => RunMeta(
      outcome: outcome,
      startedAt: DateTime(2026, 8, 24),
      durationMs: 2500,
      iterations: 3,
      source: 'background',
      planMode: false,
      promptTokens: pTok,
      completionTokens: cTok,
    );

    test('onRun increments runs_total and observes histograms', () {
      final m = BrainiacMetrics();
      m.onRun(meta());
      final out = m.registry.render();
      expect(
        out,
        contains(
          'brainiacplus_runs_total{outcome="completed",plan_mode="false",source="background"} 1',
        ),
      );
      expect(out, contains('brainiacplus_run_duration_seconds_bucket{le="5",source="background"} 1'));
      expect(out, contains('brainiacplus_run_iterations_bucket{le="4",source="background"} 1'));
    });

    test('tokens only counted when present', () {
      final m = BrainiacMetrics();
      m.onRun(meta());
      expect(m.registry.render(), isNot(contains('run_tokens_total{')));
      m.onRun(meta(pTok: 10, cTok: 20));
      expect(m.registry.render(), contains('brainiacplus_run_tokens_total{direction="prompt"} 10'));
      expect(m.registry.render(), contains('brainiacplus_run_tokens_total{direction="completion"} 20'));
    });

    test('gauges: queue, backend_up, failover, build_info', () {
      final m = BrainiacMetrics();
      m.setQueueDepth(queued: 2, running: 1);
      m.setBackendUp('ds4', true);
      m.setBackendUp('ollama', false);
      m.setFailover(true);
      final out = m.registry.render();
      expect(out, contains('brainiacplus_queue_depth{state="queued"} 2'));
      expect(out, contains('brainiacplus_queue_depth{state="running"} 1'));
      expect(out, contains('brainiacplus_backend_up{backend="ds4"} 1'));
      expect(out, contains('brainiacplus_backend_up{backend="ollama"} 0'));
      expect(out, contains('brainiacplus_failover_active 1'));
      expect(out, contains('brainiacplus_build_info{version="$kBrainiacVersion"} 1'));
    });
  });
}
```

- [ ] **Step 2:** `flutter test test/features/ai_assistant/observability/metrics_registry_test.dart` → FAIL (file inesistente).
- [ ] **Step 3: implementazione** — `metrics_registry.dart`. Struttura: classe base `_Metric(name, help, type, labelNames)` con `Map<String, double> _series` keyed dalla stringa-label già renderizzata (chiavi ordinate, valori escapati con `\\`→`\\\\`, `"`→`\"`, `\n`→`\n`); `Counter.inc` somma, `Gauge.set` assegna. `Histogram` tiene per label-set `List<double> bucketCounts` (len = buckets+1 per +Inf), `sum`, `count`; il render emette bucket cumulativi con label `le` AGGIUNTA alle altre (ordinamento alfabetico delle label). `render()`: per ogni metrica in ordine di dichiarazione `# HELP`, `# TYPE`, poi serie ordinate; numeri interi senza `.0` (helper `_fmt(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString()`). `BrainiacMetrics` dichiara le 8 metriche della spec (bucket durata `[1,5,15,60,300,900,1800]`, iterazioni `[1,2,4,8,12]`), `build_info` settata a 1 nel costruttore, `onRun` fa: `runsTotal.inc(labels: {'outcome': meta.outcome, 'source': meta.source, 'plan_mode': '${meta.planMode}'})`, `durationSeconds.observe(meta.durationMs / 1000.0, labels: {'source': meta.source})`, `iterationsHist.observe(...)`, e SOLO se non-null i due token counter.
- [ ] **Step 4:** stesso comando test → PASS.
- [ ] **Step 5:** `git add … && git commit -m "feat(observability): hand-rolled Prometheus registry + BrainiacMetrics facade"`.

---

### Task 2: MetricsHttpServer

**Files:**
- Create: `lib/features/ai_assistant/observability/metrics_http_server.dart`
- Test: `test/features/ai_assistant/observability/metrics_http_server_test.dart`

**Interfaces:**
- Produces: `MetricsHttpServer(String Function() render, {int port = 9464})` con `Future<MetricsServerStatus> start()`, `Future<void> stop()`, `int? get boundPort`; `MetricsServerStatus({required bool running, required List<String> addresses, String? reason})`; statico puro `List<InternetAddress> selectBindAddresses(Iterable<({String name, List<InternetAddress> addresses})> interfaces)` (record type, così i test costruiscono interfacce finte senza mock).
- Consumes: `render()` dal Task 1 (iniettato come closure: il server non conosce il registry).

- [ ] **Step 1: test** — porta 0, loopback:

```dart
test('serves /metrics with the Prometheus content type', () async {
  final srv = MetricsHttpServer(() => 'x_total 1\n', port: 0);
  final status = await srv.start();
  expect(status.running, isTrue);
  final port = srv.boundPort!;
  final rsp = await HttpClient()
      .getUrl(Uri.parse('http://127.0.0.1:$port/metrics'))
      .then((r) => r.close());
  expect(rsp.statusCode, 200);
  expect(rsp.headers.contentType.toString(),
      startsWith('text/plain; version=0.0.4'));
  expect(await utf8.decodeStream(rsp), 'x_total 1\n');
  await srv.stop();
});

test('non-/metrics path is 404', () async { /* GET /altro → 404, poi stop */ });

test('busy port -> disabled status, no throw', () async {
  final blocker = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final srv = MetricsHttpServer(() => '', port: blocker.port);
  final status = await srv.start();
  expect(status.running, isFalse);
  expect(status.reason, isNotNull);
  await blocker.close();
});

test('selectBindAddresses: loopback always; docker bridges only in 172.16/12', () {
  // NetworkInterface non è costruibile: usare una classe fake che implementa
  // l'interfaccia minima (name, addresses) — selectBindAddresses accetta
  // Iterable<({String name, List<InternetAddress> addresses})>? NO: firma con
  // tipo record custom `NetIface({required String name, required List<InternetAddress> addresses})`
  // dichiarato nel file di produzione, così il test lo costruisce direttamente.
  final picked = MetricsHttpServer.selectBindAddresses([
    (name: 'docker0', addresses: [InternetAddress('172.17.0.1')]),
    (name: 'br-abc123', addresses: [InternetAddress('172.18.0.1')]),
    (name: 'br-abc123', addresses: [InternetAddress('192.168.1.5')]),
    (name: 'eth0', addresses: [InternetAddress('192.168.1.10')]),
    (name: 'wlan0', addresses: [InternetAddress('172.20.10.2')]), // 172.16/12 ma non bridge
  ]);
  expect(picked, contains(InternetAddress.loopbackIPv4));
  expect(picked, contains(InternetAddress('172.17.0.1')));
  expect(picked, contains(InternetAddress('172.18.0.1')));
  expect(picked.where((a) => a.address == '192.168.1.5'), isEmpty);
  expect(picked.where((a) => a.address == '192.168.1.10'), isEmpty);
  expect(picked.where((a) => a.address == '172.20.10.2'), isEmpty);
});
```

- [ ] **Step 2:** run → FAIL.
- [ ] **Step 3: implementazione.** `selectBindAddresses(Iterable<({String name, List<InternetAddress> addresses})>)`: parte da `[InternetAddress.loopbackIPv4]`, aggiunge gli IPv4 di interfacce con `name == 'docker0' || name.startsWith('br-')` il cui primo ottetto è 172 e secondo in 16..31. `start()`: se `port != 0` chiama `NetworkInterface.list(type: InternetAddressType.IPv4)` e mappa in record; con `port == 0` (test) binda SOLO loopback. Binda un `HttpServer` per indirizzo; ogni bind fallito viene loggato (`debugPrint` no — usare `log` di `dart:developer`) e saltato; se il bind del loopback fallisce → `MetricsServerStatus(running: false, reason: ...)` e `stop()` di quelli parziali. `boundPort` = porta del primo server. Handler: `GET /metrics` → 200, header `content-type: text/plain; version=0.0.4; charset=utf-8`, body `render()`; altrimenti 404. `stop()` chiude tutti con `force: true`.
- [ ] **Step 4:** run → PASS. `flutter analyze` pulito.
- [ ] **Step 5:** commit `feat(observability): /metrics HTTP server bound to loopback + docker bridges`.

---

### Task 3: setting `metricsExporterEnabled`

**Files:**
- Modify: `lib/features/settings/models/extended_settings.dart` (pattern identico a `aiFailoverEnabled`)
- Test: `test/features/settings/metrics_setting_test.dart`

**Interfaces:**
- Produces: `ExtendedAppSettings.metricsExporterEnabled` (bool, default `true`), in ctor / `copyWith` / `fromJson` (`json['metricsExporterEnabled'] as bool? ?? true`) / `toJson`.

- [ ] **Step 1: test** — roundtrip: default true da `{}`, false sopravvive a toJson/fromJson, copyWith cambia solo quel campo.
- [ ] **Step 2:** FAIL → **Step 3:** aggiungere il campo nei 4 punti accanto a `aiFailoverEnabled` → **Step 4:** PASS → **Step 5:** commit `feat(settings): metricsExporterEnabled flag, default on`.

---

### Task 4: provider e wiring eventi

**Files:**
- Create: `lib/features/ai_assistant/observability/metrics_providers.dart`
- Modify: `lib/features/ai_assistant/knowledge/knowledge_graph_controller.dart` (ctor riga 22, `recordRun` riga 42)
- Modify: `lib/features/dashboard/dashboard_screen.dart` (~riga 109, accanto all'eager-init della coda)
- Test: `test/features/ai_assistant/observability/metrics_wiring_test.dart`

**Interfaces:**
- Consumes: `BrainiacMetrics` (T1), `MetricsHttpServer` (T2), `metricsExporterEnabled` (T3), `backgroundAgentQueueProvider` (`BackgroundQueueState.tasks`, `TaskStatus.queued/running`), `backendStatusProvider` (`FutureProvider<({bool primary, bool? fallback})>`), `activeBackendUrlProvider` (`StateProvider<String?>`), `LocalAiPresets.parse/resolve`, `extendedSettingsProvider`.
- Produces: `metricsProvider` (`Provider<BrainiacMetrics>`), `metricsExporterProvider` (lifecycle del server), `metricsWiringProvider` (listener), `({String primary, String? fallback}) metricBackendNames(String? presetId)`, hook `KnowledgeGraphController.onRunMetrics`.

- [ ] **Step 1: hook nel controller.** Ctor: `KnowledgeGraphController({this.persistPath, this.maxTaskNodes = 200, this.onRunMetrics})` con campo `final void Function(RunMeta meta)? onRunMetrics;`. In `recordRun`, dentro il try esistente, dopo la registrazione: `if (meta != null) onRunMetrics?.call(meta);`. Nel `knowledgeGraphProvider`: `onRunMetrics: (meta) { try { ref.read(metricsProvider).onRun(meta); } catch (_) {} },`.
- [ ] **Step 2: providers.**

```dart
final metricsProvider = Provider<BrainiacMetrics>((ref) => BrainiacMetrics());

final metricsExporterProvider = Provider<void>((ref) {
  final enabled = ref.watch(
    extendedSettingsProvider.select((s) => s.metricsExporterEnabled),
  );
  if (!enabled) return;
  final server = MetricsHttpServer(
    () => ref.read(metricsProvider).registry.render(),
    port: ref.read(metricsExporterPortProvider), // Provider<int>, default 9464; 0 nei test
  );
  unawaited(server.start().then((s) {
    if (!s.running) log('metrics exporter disabled: ${s.reason}');
  }));
  ref.onDispose(() => unawaited(server.stop()));
});

final metricsWiringProvider = Provider<void>((ref) {
  final m = ref.read(metricsProvider);
  ref.listen(backgroundAgentQueueProvider, (_, next) {
    m.setQueueDepth(
      queued: next.tasks.where((t) => t.status == TaskStatus.queued).length,
      running: next.tasks.where((t) => t.status == TaskStatus.running).length,
    );
  }, fireImmediately: true);
  ref.listen(backendStatusProvider, (_, next) {
    next.whenData((s) {
      final names = metricBackendNames(
        ref.read(extendedSettingsProvider).aiBackendPreset,
      );
      m.setBackendUp(names.primary, s.primary);
      if (names.fallback != null && s.fallback != null) {
        m.setBackendUp(names.fallback!, s.fallback!);
      }
    });
  }, fireImmediately: true);
  ref.listen(activeBackendUrlProvider, (_, servedUrl) {
    final st = ref.read(extendedSettingsProvider);
    final primary = LocalAiPresets.resolve(
      presetId: st.aiBackendPreset,
      customEndpoint: st.ollamaEndpoint,
      customModel: st.ollamaModelName,
    ).baseUrl;
    m.setFailover(servedUrl != null && !servedUrl.startsWith(primary));
  }, fireImmediately: true);
});
```

- [ ] **Step 3: eager init** in `dashboard_screen.dart` accanto al commento "eager-inits the queue": `ref.watch(metricsExporterProvider); ref.watch(metricsWiringProvider);`.
- [ ] **Step 4: test wiring** con `ProviderContainer` (pattern dei test provider esistenti): (a) `recordRun` con `RunMeta` → `runs_total` presente nel render (override `knowledgeGraphProvider` non serve: costruire il controller a mano con `onRunMetrics` che punta al facade e `persistPath: null`); (b) toggle exporter: container con settings `metricsExporterEnabled=false` → nessun server; true→dispose→stop (usare il provider con un `MetricsHttpServer` su porta 0? il lifecycle usa la 9464 fissa: nel TEST verificare solo che il provider non sollevi con enabled=false — lo start reale su 9464 va evitato overridando `metricsExporterProvider` NO. Soluzione: estrarre la porta in `metricsExporterPortProvider` (`Provider<int>`, default 9464) e nei test overridarla a 0); (c) `metricBackendNames`: ollama→(ollama, ds4), ds4→(ds4, ollama), custom→(custom, null).
- [ ] **Step 5:** `flutter test test/features/ai_assistant/observability/` + `flutter analyze` → verdi. Commit `feat(observability): wire runs, queue and backend state into the exporter`.

---

### Task 5: toggle in Settings UI

**Files:**
- Modify: `lib/features/settings/widgets/ai/runtime_hero_card.dart` (dopo lo switch failover, ~riga 268)
- Test: aggiornare `test/features/settings/widgets/ai/runtime_hero_card_test.dart`

- [ ] **Step 1:** replicare il pattern dello switch `aiFailoverEnabled`: titolo "Prometheus metrics", sottotitolo "Expose agent-run metrics on :9464 (loopback + Docker)", `value: settings.metricsExporterEnabled`, `onChanged: (v) => ref.read(extendedSettingsProvider.notifier).setSettings(settings.copyWith(metricsExporterEnabled: v))`.
- [ ] **Step 2:** widget test: lo switch esiste, riflette il valore, il tap chiama setSettings col campo flippato (stesso harness del test failover esistente).
- [ ] **Step 3:** gate + commit `feat(settings): Prometheus metrics toggle in the runtime card`.

---

### Task 6: stack di monitoring (fuori repo, approvato) + dashboard

**Files:**
- Create: `docs/observability/grafana-brainiacplus-agents.json`
- Create: `docs/observability/README.md`
- Modify (fuori repo): `~/ai/monitoring/prometheus/prometheus.yml`

- [ ] **Step 1:** aggiungere al `prometheus.yml` il job (dopo `llamacpp`, stesso stile):

```yaml
  # BrainiacPlus — metriche agent run (exporter in-app, porta 9464)
  - job_name: brainiacplus
    static_configs:
      - targets: ["host.docker.internal:9464"]
```

- [ ] **Step 2:** reload: `docker kill -s HUP prometheus`; verifica: `curl -s localhost:9090/api/v1/targets | grep brainiacplus` (comparirà `down` finché l'app non gira: atteso).
- [ ] **Step 3: dashboard JSON.** Panels (datasource prometheus di default, `schemaVersion` ≥ 39, uid `brainiacplus-agents`): (1) timeseries "Run per esito" `sum by (outcome) (increase(brainiacplus_runs_total[1h]))`; (2) timeseries "Durata run p50/p95" `histogram_quantile(0.5|0.95, sum by (le) (rate(brainiacplus_run_duration_seconds_bucket[1h])))`; (3) stat "Iterazioni p95" `histogram_quantile(0.95, sum by (le) (rate(brainiacplus_run_iterations_bucket[6h])))`; (4) timeseries "Token/h" `sum by (direction) (increase(brainiacplus_run_tokens_total[1h]))`; (5) stat "Coda" `brainiacplus_queue_depth`; (6) stat "Backend up" `brainiacplus_backend_up` (value mapping 0=DOWN rosso, 1=UP verde); (7) stat "Failover attivo" `brainiacplus_failover_active`.
- [ ] **Step 4:** installazione: `docker inspect grafana` per la dir di provisioning montata; se esiste, copiare il JSON lì + provider yaml; altrimenti `docs/observability/README.md` documenta l'import manuale (Dashboards → Import → upload JSON). Il README documenta anche job scrape e porta.
- [ ] **Step 5:** commit `docs(observability): Grafana dashboard + scrape config for agent metrics`.

---

### Task 7: verifica end-to-end + merge

- [ ] **Step 1:** gate completi: `dart format lib test` (invariato), `flutter analyze` (0), `flutter test` (tutti verdi), `flutter build linux --debug` OK.
- [ ] **Step 2:** smoke reale: lanciare la build per ~30s, `curl -s 127.0.0.1:9464/metrics | head` deve mostrare `brainiacplus_build_info`; poi `curl -s localhost:9090/api/v1/targets` → job `brainiacplus` `health: up` (se l'app resta su).
- [ ] **Step 3:** merge `--no-ff` su `main`, knowledge graph rigenerato dagli hook, memoria di sessione aggiornata. Push solo su ok esplicito.
