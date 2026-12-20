# Settings → AI Models v2 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Stop lying about model size/VRAM as "0" when a backend (DS4) reports none; make the downloadable-models catalog backend-scoped so GLM 5.2 (and the existing DeepSeek V4 family) show up as real DS4 entries; make the Download button honest about what it can and can't do per backend.

**Architecture:** `sizeBytes`/`sizeGB`/`vramRequiredMB` become nullable at their source types (`OllamaModel`, `OllamaModelInfo`) instead of defaulting to `0`. `OllamaModelInfo` gains an optional `backends` scope field (default = all backends, zero diff on existing ~20 entries). Filtering by active backend happens where the tab widget already resolves it — no provider signature changes.

**Tech Stack:** Flutter/Dart, Riverpod 2.x. No new dependencies. No locked files.

## Global Constraints

- Spec: `docs/superpowers/specs/2026-07-24-settings-ai-models-design.md` — read first. It has verified root-cause evidence (live curl output), exact line numbers, and the exact new catalog entries' field values — use them verbatim, don't re-derive.
- No fabricated size/VRAM numbers anywhere — `null` is correct when the data is genuinely unknown; this is the entire point of the fix.
- Every task: failing test → verify → implement → pass → `flutter analyze` clean → commit with `Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>` trailer. Adapt test-helper shapes to each existing test file's conventions (read before writing; check `test/core/services/model_suggestions_service_test.dart` and `test/features/settings/` for existing patterns before assuming a new file is needed).

---

### Task 1: `OllamaModel` — nullable size, honest `sizeFormatted`

**Files:**
- Modify: `lib/core/services/ollama_service.dart`
- Test: extend the existing `OllamaModel`/`fromOpenAiJson` test coverage (check `test/core/services/ollama_service_*test.dart` for where `fromOpenAiJson` is already tested; add cases there rather than a new file unless none exists)

**Interfaces (produced):**
- `OllamaModel.sizeBytes` → `int?` (constructor param `required` → optional, default omitted = `null`).
- `OllamaModel.sizeMB` → `int?` getter (`null` when `sizeBytes == null`).
- `sizeFormatted` (String, non-nullable return type unchanged) → returns `'—'` when `sizeBytes == null`; existing KB/MB/GB/`B` formatting otherwise, unchanged.
- `fromOpenAiJson`: `sizeBytes: meta is Map ? meta['size'] as int? : null` (drop the trailing `?? 0`).

**Test behavior:**
1. `fromOpenAiJson({'id': 'x', 'created': 0})` (no `meta` key) → `sizeBytes == null`, `sizeFormatted == '—'`.
2. `fromOpenAiJson({'id': 'x', 'created': 0, 'meta': {'size': 2048}})` → `sizeBytes == 2048`, `sizeFormatted == '2.00 KB'` (existing formatting, unchanged behavior for the known-size path).
3. `sizeMB` on a `null`-sized instance → `null`; on a known-sized instance → unchanged existing rounding behavior.

- [x] Step 1: failing tests → run → confirm failure
- [x] Step 2: implement → tests PASS, `flutter test test/core/services/` all green, analyze clean
- [x] Step 3: commit `fix(ollama): OllamaModel.sizeBytes is nullable — unknown is not zero`

---

### Task 2: `OllamaModelInfo` — nullable size/VRAM, `backends` scope, null-safe rating

**Files:**
- Modify: `lib/core/services/model_suggestions_service.dart`
- Test: extend `test/core/services/model_suggestions_service_test.dart` if it exists (check first), else create it following the conventions of a sibling service test in the same directory

**Interfaces (produced):**
- `OllamaModelInfo.sizeGB` → `double?` (was `required double`); `vramRequiredMB` → `int?` (was `required int`). Both become optional named params (default `null`) so every existing `_modelDatabase` entry compiles unchanged (do NOT touch existing entries' call sites unless the compiler requires it — it shouldn't).
- New field `final Set<LocalAiBackend>? backends;` (optional named param, default `null` = available for every backend). Import `local_ai_presets.dart` for `LocalAiBackend`.
- New method: `bool availableFor(LocalAiBackend backend) => backends == null || backends!.contains(backend);`
- `_rateModels` (`:308-345` per the spec): before the existing `requiredMem > availableMem * ...` comparison chain, add:
  ```dart
  final requiredMem = model.vramRequiredMB;
  if (requiredMem == null) {
    return OllamaModelInfo(
      name: model.name,
      displayName: model.displayName,
      description: model.description,
      sizeGB: model.sizeGB,
      vramRequiredMB: null,
      tags: model.tags,
      rating: ModelRecommendationRating.good,
      reason: 'VRAM requirement not reported by this backend',
      isQuantized: model.isQuantized,
      quantization: model.quantization,
      backends: model.backends,
    );
  }
  ```
  then continue with the existing `final availableMem = ...` / rating-chain logic unchanged for the non-null path (existing behavior fully preserved for every current entry, since none has a null `vramRequiredMB` today).
- Three new `_modelDatabase` entries (deepseek-v4-flash, deepseek-v4-pro, glm-5.2) with the EXACT field values from the spec's §2 code block — copy verbatim, do not invent different tags/reasons/ids.

**Test behavior:**
1. `availableFor`: an entry with `backends: null` → true for `LocalAiBackend.ollama`, `.ds4`, and `.custom`; an entry with `backends: {LocalAiBackend.ds4}` → true only for `.ds4`.
2. `_rateModels`/`getAllModelsRated()` (via whatever hardware-fixture mechanism the existing test file already uses): an entry with `vramRequiredMB: null` in the input list → output entry has `rating == good` and `reason` containing "not reported"; an entry with a real `vramRequiredMB` → unchanged rating behavior (regression: re-run the existing rating test cases if any, confirm they still pass with the new nullable type).
3. `getAllModelsRated()` includes the three new DS4 entries with `backends == {LocalAiBackend.ds4}` and `sizeGB == null`.

- [x] Step 1: failing tests → confirm failure
- [x] Step 2: implement → PASS + analyze clean
- [x] Step 3: commit `feat(models): backend-scoped catalog entries — DeepSeek V4 + GLM 5.2 for DS4, honest null size/VRAM`

---

### Task 3: `ModelCatalog.mergeWithInstalled` — honest nulls

**Files:**
- Modify: `lib/features/settings/services/model_catalog.dart`
- Test: extend `test/features/settings/model_catalog_test.dart` if it exists (check first; the file is 44 LOC so a test file likely already covers `mergeWithInstalled`/`installedNames`)

**Change:** in the synthesized `OllamaModelInfo` (`:24-33`):
```dart
sizeGB: model.sizeBytes != null ? model.sizeBytes! / _bytesPerGB : null,
vramRequiredMB: null,
```
(was `sizeGB: model.sizeBytes / _bytesPerGB` and `vramRequiredMB: 0`).

**Test behavior:**
1. `mergeWithInstalled` given an installed `OllamaModel` with `sizeBytes: null` → the synthesized entry has `sizeGB == null` AND `vramRequiredMB == null` (not `0`/`0.0`).
2. Given `sizeBytes: 2147483648` (2 GB) → synthesized `sizeGB == 2.0` (unchanged division behavior for the known-size path).

- [x] Step 1: failing tests → confirm failure
- [x] Step 2: implement → PASS + analyze clean
- [x] Step 3: commit `fix(models): mergeWithInstalled reports unknown VRAM/size as null, not 0`

---

### Task 4: Backend-scoped filtering + honest detail chips + backend-aware download

**Files:**
- Modify: `lib/features/settings/screens/modern/tabs/ai_services_tab.dart`
- Test: check for an existing `ai_services_tab_test.dart` or similar widget test under `test/features/settings/`; extend it, or add a narrowly-scoped new test file matching that directory's conventions if the tab has no widget test today (a full-tab pump may need provider overrides — mirror how `test/features/dashboard/dashboard_agents_badge_test.dart` or similar recent widget tests in this repo override providers)

**Sub-changes (all in this one file, one task since they share the same render pass and are tightly coupled — see spec §3/§4/§5):**

1. In `_buildModelSelector` (~line 540+): after resolving `settings`, add
   ```dart
   final activeBackend = LocalAiPresets.parse(settings.aiBackendPreset);
   ```
   and filter both async lists before they reach their consumers:
   ```dart
   final recommended = (recommendedAsync.asData?.value ?? const [])
       .where((m) => m.availableFor(activeBackend))
       .toList();
   final allRated = (allRatedAsync.asData?.value ?? const [])
       .where((m) => m.availableFor(activeBackend))
       .toList();
   ```
   Route these filtered lists into whatever currently consumes the raw `recommendedAsync.when(...)`/`allRatedAsync` values (read the surrounding code first — the `.when(...)` pattern at ~656 and the dropdown call at ~865 need their data sourced from the filtered lists instead of the raw provider values, while still handling loading/error states from the original `AsyncValue`s for the loading/error UI branches).

2. Detail chips (~line 1066/1070): replace the two `_buildDetailChip` calls with the null-safe versions from spec §4, verbatim.

3. `_downloadModel()` (~line 1212): before calling `_installer.pullModel(...)`, look up the selected model's catalog entry (from the same merged/rated model list already available in the widget's state/providers — read how `selectedModel` is resolved elsewhere in the file, e.g. near the detail-chip section, and reuse that lookup) and:
   ```dart
   final entry = /* lookup by model name from the merged list */;
   if (entry != null && !entry.availableFor(LocalAiBackend.ollama)) {
     setState(() {
       _log = '$model is served by DS4, not Ollama — pulling won\'t '
           'install it. Reconfigure which GGUF ds4-server loads instead '
           '(see ds4 setup).';
     });
     return;
   }
   ```
   before the existing `setState(() { _isDownloading = true; ... })` block. No button-disabling — the button stays present; only the outcome for a DS4-only model changes.

**Test behavior:**
1. With `LocalAiBackend.ollama` active and a mixed model list (some `backends: {ds4}`, some `backends: null`), the dropdown/recommended data passed to rendering excludes the DS4-only entries.
2. With `LocalAiBackend.ds4` active, the DS4-only entries (including the new `glm-5.2`) are present.
3. Detail chip for a model with `sizeGB: null` renders `'Size unknown'`; `vramRequiredMB: null` renders `'VRAM unknown'`; a model with real values renders the existing formatted text unchanged.
4. `_downloadModel()` with a DS4-only selected model → `_installer.pullModel` NOT called (mock/spy the installer per this file's existing test setup, or verify via `_log`'s content if the installer isn't directly mockable), `_log` contains "DS4"; with an unscoped model name → `pullModel` IS called as today (regression).

- [x] Step 1: failing tests → confirm failure
- [x] Step 2: implement → `flutter test test/features/settings/` all PASS, analyze clean
- [x] Step 3: commit `feat(settings): backend-scoped model list, honest size/VRAM chips, backend-aware download`

---

### Task 5: Full verification (orchestrator's task — skip if executing standalone)

- [ ] `flutter analyze` clean; full `flutter test`; `flutter build linux --debug`.
