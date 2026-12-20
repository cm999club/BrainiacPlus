# Per-agent models — piano di implementazione

Design: [`../specs/2026-08-18-per-agent-models-design.md`](../specs/2026-08-18-per-agent-models-design.md)

Un commit per step. Gate QA (§12) all'ultimo step, `flutter analyze` dopo ogni
step che tocca Dart.

---

## Step 1 — `AgentModelOverride` + risoluzione per-agente

**File**: `lib/core/services/local_ai_presets.dart` (nuovo tipo + nuovo metodo).

- `AgentModelOverride { backendId, model }` con `fromJson`/`toJson`.
- `LocalAiPresets.resolveForAgent({agentId, overrides, presetId, customEndpoint, customModel})`.
- Nessun consumer cambia in questo step.

**Test**: `test/core/services/local_ai_presets_agent_test.dart` — la tabella di
risoluzione del design, riga per riga, più l'equivalenza "nessun override ≡
`resolve`".

## Step 2 — Persistenza

**File**: `lib/features/settings/models/extended_settings.dart` (§7: NON è un
file locked).

- Campo `Map<String, AgentModelOverride> agentModelOverrides` (default `{}`).
- `copyWith`, `fromJson`, `toJson`. JSON assente ⇒ mappa vuota (retrocompatibile
  con ogni settings file già su disco).

**Test**: round-trip JSON, e settings vecchie senza la chiave ⇒ mappa vuota.

## Step 3 — Provider family

**File**: `lib/features/settings/providers/llm_client_provider.dart`.

- `llmClientForAgentProvider = Provider.family<OllamaService, String?>`.
- `llmClientProvider` ridefinito come il caso `null` — zero cambi ai consumer.

**Test**: estendere `test/features/settings/llm_client_provider_test.dart`:
override attivo ⇒ baseUrl/model attesi; nessun override ⇒ identico a prima;
failover off ⇒ client costruito senza fallback anche per un agente con override.

## Step 4 — Wiring dell'orchestrazione

**File**: `lib/features/ai_assistant/controllers/ai_chat_controller.dart`,
`lib/features/ai_assistant/services/team_orchestrator.dart`.

- Il planner usa il client della persona `coordinator` (è lui che pianifica).
- Ogni subtask runner usa il client della propria `agentId`.
- La sintesi finale usa il client del `coordinator`.
- `SubtaskRunnerFactory` guadagna l'`agentId` così può chiedere il client giusto.

**Test**: il factory riceve l'agentId del subtask; personas diverse ⇒ client
diversi.

## Step 5 — UI Settings

**File**: `lib/features/settings/screens/modern/tabs/ai_services_tab.dart`.

- Sezione "Modelli per agente": una riga per persona del registry, con
  backend + modello selezionabili e un chip "globale" quando non c'è override.
- Avviso (non bloccante) quando gli override implicano più di un modello sullo
  stesso backend — vedi DIM3 del design.

**Test**: widget test sul rendering della sezione e sul salvataggio.

## Step 6 — Gate QA

`dart format` → `flutter analyze` (0 errori) → `flutter test`.
Poi commit finale, push del branch. **Nessun merge su `main`** senza l'ok
dell'utente.
