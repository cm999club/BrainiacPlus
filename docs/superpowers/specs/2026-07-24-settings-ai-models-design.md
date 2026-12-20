# Settings → AI Models v2 — Design

> **Date**: 2026-07-24
> **Status**: Approved by user ("Procedi")
> **Branch**: `feat/settings-ai-models`

## Problem

Reported by the user from a live screenshot of Settings → AI: both installed
DS4 models show **"0 B"** size, and the model-detail chips show **"0.0 GB" /
"0 GB RAM"**. Separately, GLM 5.2 — which `ds4` upstream just added ROCm
support for (confirmed via a fresh `git pull` this session) — does not
appear anywhere as a model available for the DS4 backend.

## Root cause (verified, not guessed)

Confirmed live against the running server:

```
curl http://127.0.0.1:8000/v1/models
→ deepseek-v4-flash keys: [context_length, created, id, name, object,
                             owned_by, supported_parameters, top_provider]
```

**There is no `meta` field, and no size field of any kind, anywhere in
DS4's `/v1/models` response.** `OllamaModel.fromOpenAiJson`
(`lib/core/services/ollama_service.dart:518-529`) reads `meta['size']` — an
Ollama-ism — and on a miss falls back to `?? 0`. That `0` is then printed
verbatim as `"0 B"` by `sizeFormatted` (`:498-511`, unconditional `else`
branch) at `ai_services_tab.dart:635`. **The bug is not a parsing mistake —
the data genuinely does not exist on this backend.** The current code lies
by treating "unknown" as "zero"; that is the thing to fix, not the parser.

The same disease appears one layer up: `ModelCatalog.mergeWithInstalled`
(`lib/features/settings/services/model_catalog.dart:18-38`) synthesizes a
catalog entry for every live-detected model not already in the static
catalog, and hardcodes `vramRequiredMB: 0` (`:31`) unconditionally — this is
the exact source of "0 GB RAM" in the screenshot, and it is independent of
the size bug (it is *always* 0 for any auto-detected model, on any
backend). `sizeGB` there (`:30`) is computed from the already-broken
`sizeBytes`, so it inherits the same "0.0 GB" symptom.

**Why GLM 5.2 is missing**: the downloadable-models catalog
(`lib/core/services/model_suggestions_service.dart`, `_modelDatabase`,
~86-262) is a single static list shared by every backend — there is no
concept of "this model is for DS4" anywhere in the codebase. It has zero
`deepseek-v4-*` entries and zero `GLM` entries. The two DeepSeek models
visible today exist ONLY as an artifact of `mergeWithInstalled` reacting to
them currently being loaded — there is no durable, curated knowledge of
them, and nothing for a not-yet-loaded model (GLM 5.2) to hook into.

**Confirmed side finding**: `_downloadModel()`
(`ai_services_tab.dart:1212-1237`) unconditionally shells `ollama pull
<model>` regardless of which backend preset is active. With DS4 selected,
pressing "Download model" fires a command that does nothing for DS4 (whose
served model is fixed externally by `ds4ctl`/the server config) while
silently implying it worked.

## Decisions

1. **Nullable is the correct type, not a UI-layer zero-check.** `unknown`
   and `0` are different facts; the type system should say so.
2. **The static catalog gains backend scoping**, opt-in via an optional
   field so all ~20 existing entries are untouched (no diff on them).
3. **No fabricated sizes.** New DS4 catalog entries (deepseek-v4-flash,
   deepseek-v4-pro, GLM 5.2) get `sizeGB: null, vramRequiredMB: null` —
   DS4 reports none, and hardcoding a guess in Dart source would
   reintroduce the exact honesty problem this fix removes. If DS4 ever
   exposes real sizes, they should flow through the live
   `listModelsDetailed()` path, not a static number in source.
4. **Filtering happens at the point of use**, not by adding a `.family`
   parameter to `recommendedModelsProvider`/`allRatedModelsProvider` —
   both are only ever consumed inside `ai_services_tab.dart`, which
   already resolves the active `LocalAiBackend` from settings for other
   purposes. Changing the provider signature would ripple further than
   the fix requires.
5. **The "Detected on the local AI server" live-merge copy is correct as
   written and needs no change** — those entries genuinely are running
   right now (they come from a live probe of the active endpoint). The
   dropdown already visually distinguishes "live now" (green check +
   "Installed") from "catalog, not active" (rating dot + rating icon) —
   that distinction was invisible before only because DS4 had zero
   catalog entries to contrast against. Adding real ones makes the
   existing mechanism do its job; no separate badge-copy rework needed.

## Design

### 1. Honest unknown size — `OllamaModel`

`lib/core/services/ollama_service.dart`:
- `sizeBytes` becomes `int?` (constructor param becomes optional).
- `fromOpenAiJson`: `sizeBytes: meta is Map ? meta['size'] as int? : null`
  — no more `?? 0`.
- `sizeFormatted` returns `'—'` when `sizeBytes == null`, existing
  KB/MB/GB formatting otherwise. Kept as a non-nullable `String` getter
  (the "unknown" representation lives in the getter, not pushed onto
  every caller) — its one external caller
  (`ai_services_tab.dart:635`) needs no change.
- `sizeMB` becomes `int?` (`null` when `sizeBytes` is `null`). No current
  external callers; kept consistent for future use.

Only two files outside `ollama_service.dart` touch these fields
(confirmed by grep): `model_catalog.dart:30` and
`ai_services_tab.dart:635` — both covered below/above.

### 2. Honest unknown size + VRAM — `OllamaModelInfo` and its catalog

`lib/core/services/model_suggestions_service.dart`:
- `OllamaModelInfo.sizeGB` becomes `double?`; `vramRequiredMB` becomes
  `int?`. Both stop being `required` (default `null`) so **all ~20
  existing `_modelDatabase` entries compile unchanged** — this is an
  additive type change, not a rewrite of the catalog.
- `_rateModels` (`:308-345`) currently does unguarded arithmetic on
  `vramRequiredMB` (`requiredMem > availableMem * 2`, `~/`, etc.). Add a
  null branch **before** the existing comparisons: a model with unknown
  VRAM cannot be hardware-rated, so it gets
  `ModelRecommendationRating.good` with `reason: 'VRAM requirement not
  reported by this backend'` — a neutral, honest middle rating rather
  than a fabricated fit/unfit verdict.
- `OllamaModelInfo` gains `final Set<LocalAiBackend>? backends;` (import
  `local_ai_presets.dart`) — `null` means "available for every backend"
  (every existing entry, unchanged). A new
  `bool availableFor(LocalAiBackend backend) => backends == null ||
  backends!.contains(backend);` helper.

`lib/features/settings/services/model_catalog.dart`:
- `mergeWithInstalled`'s synthetic entry: `sizeGB: model.sizeBytes !=
  null ? model.sizeBytes! / _bytesPerGB : null` (was an unconditional
  division); `vramRequiredMB: null` (was hardcoded `0`) — the merge
  genuinely does not know VRAM for a live-detected model; `null` says so
  instead of implying "runs on nothing".

New static catalog entries in `_modelDatabase`, following the file's
existing entry shape exactly:

```dart
OllamaModelInfo(
  name: 'deepseek-v4-flash',
  displayName: 'DeepSeek V4 Flash',
  description: 'Fast DeepSeek V4 variant served by DS4 (DwarfStar)',
  sizeGB: null,
  vramRequiredMB: null,
  tags: const ['ds4', 'reasoning'],
  rating: ModelRecommendationRating.good,
  reason: 'Size not reported by the DS4 backend',
  backends: {LocalAiBackend.ds4},
),
OllamaModelInfo(
  name: 'deepseek-v4-pro',
  displayName: 'DeepSeek V4 Pro',
  description: 'Higher-quality DeepSeek V4 variant served by DS4',
  sizeGB: null,
  vramRequiredMB: null,
  tags: const ['ds4', 'reasoning'],
  rating: ModelRecommendationRating.good,
  reason: 'Size not reported by the DS4 backend',
  backends: {LocalAiBackend.ds4},
),
OllamaModelInfo(
  name: 'glm-5.2',
  displayName: 'GLM 5.2',
  description: 'GLM 5.2 with ROCm support (added upstream in ds4, '
      '2026-07-24) — requires reconfiguring which GGUF ds4-server loads',
  sizeGB: null,
  vramRequiredMB: null,
  tags: const ['ds4', 'new'],
  rating: ModelRecommendationRating.good,
  reason: 'Not yet loaded — switch the GGUF ds4-server serves to use it',
  backends: {LocalAiBackend.ds4},
),
```

The exact `name` id GLM 5.2 will answer to on this specific DS4 build is
not knowable from source alone (ds4 model ids are server-config-defined,
like `deepseek-v4-flash`/`-pro` are today) — the implementer must verify
by building the rebased `wmma-gfx1201-patch` ds4 branch and checking
`/v1/models` once the model is actually loaded, OR ship `'glm-5.2'` as
the documented best-guess id consistent with ds4's naming convention and
note in the commit that it may need a one-line correction once the model
is actually running. This is explicitly **not blocking** — the catalog
entry's purpose is discoverability/selection, not a live guarantee.

### 3. Backend-scoped filtering at the point of use

`ai_services_tab.dart`, inside `_buildModelSelector` (already resolves
`settings.aiBackendPreset`): compute
`final activeBackend = LocalAiPresets.parse(settings.aiBackendPreset);`
once, and filter both `recommended` and `allRatedAsync`'s data with
`.where((m) => m.availableFor(activeBackend)).toList()` before they reach
`_buildModelDropdown`/the "Recommended for your system" section. No
provider signature changes.

### 4. Detail chips — honest rendering

`ai_services_tab.dart:1066` / `:1070` (the selected-model chips visible
in the screenshot):
```dart
_buildDetailChip(
  icon: AppIcons.apps,
  label: selectedModel.sizeGB != null
      ? '${selectedModel.sizeGB!.toStringAsFixed(1)} GB'
      : 'Size unknown',
),
_buildDetailChip(
  icon: AppIcons.ram,
  label: selectedModel.vramRequiredMB != null
      ? '${(selectedModel.vramRequiredMB! / 1024).toStringAsFixed(1)} GB RAM'
      : 'VRAM unknown',
),
```

### 5. Backend-aware download button

`_downloadModel()` (`ai_services_tab.dart:1212-1237`): before shelling
`ollama pull`, resolve the currently-selected model's catalog entry (by
name, from the same merged/rated list already in scope) and check
`entry?.availableFor(LocalAiBackend.ollama) ?? true` (default true so a
free-typed/unknown model name — not in any catalog — keeps today's
behavior). When false (a DS4-only entry like the three above), skip the
pull entirely and set `_log` to an explanatory message: `'$model is
served by DS4, not Ollama — pulling won't install it. Reconfigure which '
'GGUF ds4-server loads instead (see ds4 setup).'` — no button-disabling
(the button stays generically usable for any model name typed in), just
an honest outcome instead of a silent no-op dressed as success.

## Error handling

- Every change above replaces an implicit lie (0 meaning both "verified
  empty" and "unknown") with an explicit `null`. No new exceptions, no
  new failure modes — this is strictly a truthfulness fix plus additive
  catalog data.
- `_rateModels`'s new null branch is a normal rating outcome, not an
  error path.

## Non-goals (out of scope)

- A real DS4 model-download/switch mechanism (confirmed in the prior
  investigation: ds4 has no such API; the fix is honest UI, not a new
  installer).
- Live-probing DS4 for actual GGUF file sizes (no such endpoint exists
  today).
- Reworking the "Detected on the local AI server" copy (§ Decisions, item 5
  — already correct, no change needed).

## Testing

- `OllamaModel`: `fromOpenAiJson` with no `meta` → `sizeBytes == null`,
  `sizeFormatted == '—'`; with `meta.size` present → unchanged existing
  behavior (KB/MB/GB formatting, exact bytes for < 1KB).
- `ModelCatalog.mergeWithInstalled`: an installed model with
  `sizeBytes == null` → synthesized entry has `sizeGB == null`,
  `vramRequiredMB == null` (not `0`/`0.0`).
- `ModelSuggestionsService._rateModels` (via `getAllModelsRated`/hardware
  fixture): an entry with `vramRequiredMB == null` → rating `good`,
  reason mentions "not reported"; existing entries with real values →
  unchanged rating behavior (regression coverage for the 5-branch
  fit logic).
- `OllamaModelInfo.availableFor`: `backends: null` → true for every
  backend; `backends: {ds4}` → true only for `LocalAiBackend.ds4`.
- Filtering: given a mixed catalog (some backend-scoped, some not) and
  `LocalAiBackend.ollama` active, DS4-only entries are excluded from
  both the recommended and rated lists reaching the dropdown; with
  `LocalAiBackend.ds4` active, they appear.
- `_downloadModel` (widget/unit level as the file's existing test
  conventions allow): a DS4-only selected model does not invoke
  `pullModel`, and `_log` states the redirect reason; an
  unscoped/unknown model name still calls `pullModel` as today.
- Gate: `flutter analyze` clean, full `flutter test`, `flutter build
  linux --debug`.

## Files touched (expected)

| File | Change |
|---|---|
| `lib/core/services/ollama_service.dart` | nullable `sizeBytes`/`sizeMB`, honest `sizeFormatted` |
| `lib/core/services/model_suggestions_service.dart` | nullable `sizeGB`/`vramRequiredMB`, `backends` + `availableFor`, null-safe `_rateModels`, 3 new DS4 entries |
| `lib/features/settings/services/model_catalog.dart` | honest nulls in `mergeWithInstalled` |
| `lib/features/settings/screens/modern/tabs/ai_services_tab.dart` | backend filtering in `_buildModelSelector`, honest detail chips, backend-aware `_downloadModel` |
| `test/…` | new/extended tests per Testing section |
