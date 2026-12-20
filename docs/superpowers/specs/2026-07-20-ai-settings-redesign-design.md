# AI Settings Tab — Redesign + DS4 runtime control

- **Date**: 2026-07-20
- **Domain**: `settings` + `core` (+ new services)
- **Status**: Approved (user approved 2026-07-20; automode implementation)
- **Screen**: Settings → tab **AI** (`lib/features/settings/screens/modern/tabs/ai_services_tab.dart`)

## Problem

The AI tab is a single 1435-line file with all UI inlined as private `_build*`
methods, mixing emoji + raw `Icons.*` instead of the design system
(`GlassCard` / `AppColors` / `AppIcons`). Worse, the green **"Configured"**
badge is *misleading*: it means "an endpoint is set", not "the backend is
running". DeepSeek DS4 is an **on-demand** server (`~/ai/scripts/ds4ctl`,
`127.0.0.1:8000`) that is off most of the time; when it's off the app silently
fails over to Ollama (`local_ai_presets.dart`). So the user sees "Configured"
while requests quietly go elsewhere, and there is no way from the app to see
whether DS4 is up, start/stop it, or read its log.

## Goals

1. **Honest live status** of the selected backend (Online / Offline / Starting / Error), replacing the static "Configured" badge.
2. **DS4 lifecycle control from the app** (Linux only, DS4 backend only): Start / Stop / view Log, by running `ds4ctl` safely.
3. **Visual redesign**: runtime-hero card on top + progressive-disclosure collapsible sections, aligned to the design system.
4. **Refactor** the 1435-line file into a small, testable component set — at behavior parity for everything except the new status/control surface.

Non-goals: touching Ollama/Custom lifecycle (Ollama is a system service, Custom is remote — status is a ping only); changing the failover logic; Android local-AI.

## Key decisions (locked with user)

- **Scope**: aesthetic redesign **+** functional DS4 start/stop/log.
- **Execution**: direct `Process.run` from Flutter Linux desktop (no Go backend), new service in `lib/core/services/`.
- **Layout**: runtime-hero card + collapsible sections.
- **Log**: on-demand `ds4ctl log` (`tail -n 30`) with a refresh button — **not** live `tail -f`.

## Architecture

### Safe process execution
- `ProcessRunner` — thin interface over `dart:io` (`Future<ProcessResult> run(String exe, List<String> args)`), with a real impl and a `FakeProcessRunner` for tests. Makes the whole thing unit-testable without spawning processes (keeps the existing offline test suite green).
- `Ds4ControlService` — wraps `ds4ctl`:
  - Script path resolved from `$HOME` → `<home>/ai/scripts/ds4ctl` (fixed, not user-supplied).
  - **Whitelisted subcommands only**: `enum Ds4Command { status, start, stop, log }`. Executed as `run(script, [subcmd])` — args **list**, never a shell string → no injection (aligns with the shell-injection fix in commit `618aa18`).
  - `Platform.isLinux` guard; script-not-found → `Ds4Status.error` with guidance, never a crash.
  - API:
    - `Future<Ds4Status> status()` → `online | offline | error`.
    - `Future<void> start()` — fire `ds4ctl start`; UI polls `status()` while it runs (script waits up to ~3 min).
    - `Future<void> stop()` — `ds4ctl stop`.
    - `Future<String> tailLog({int lines = 30})` — `ds4ctl log`.
    - Exposes `logFilePath` (`~/ai/logs/ds4-server.log`) for display/copy.

### State (Riverpod)
- `ds4ControlServiceProvider` — the service.
- `backendLiveStatusProvider` — resolves live status for the **currently selected** backend: DS4 → `Ds4ControlService.status()`; Ollama/Custom → HTTP ping (reuse `OllamaService`). Polled ~every 3s while the AI tab is visible + manual refresh; no perpetual background polling.
- `ds4LogProvider` / small controller — on-demand log text for the viewer.

### UI components (new, under `lib/features/settings/widgets/ai/`)
- `RuntimeHeroCard` — live status pill (4 states) + backend name · model · endpoint + backend segmented selector; **Start/Stop/Log** buttons visible only when backend == DS4 on Linux. Shows the "DS4 off → requests fall back to Ollama" note when applicable.
- `Ds4LogViewer` — bottom sheet: `ds4ctl log` output, refresh button, copyable log path.
- `CollapsibleSection` — reusable expand/collapse (uses `AppIcons` chevron).
- `CloudServicesSection` — OpenAI/Higgsfield cards, restyled.
- `SystemSpecsSection` — from `_buildHardwareDiagnostics` (AppIcons, no emoji).
- `ModelsSection` — from `_buildModelSelector`.
- `RuntimeSetupSection` — from `_buildRuntimeActions`.
- `ai_services_tab.dart` shrinks to a composition root (~200 LOC).

Design system: `GlassCard` + `AppColors` (`systemGreen`/`systemOrange`/…) + `AppIcons` (Lucide). Heavy sections (system specs, runtime setup) collapsed by default.

## Error handling
- Script missing / non-Linux → controls hidden or `Error` state with guidance; no crash.
- `start` timeout → "avvio più lento del previsto, controlla il log", non-blocking UI.
- Double Start → button disabled while `Starting…`.
- All `Process` calls behind `Platform.isLinux`.

## Testing
- `test/core/services/ds4_control_service_test.dart` — status/start/stop/log with `FakeProcessRunner` (exit codes, timeout, script-not-found). Target ≥90% on the service (executes shell → critical).
- `test/features/settings/widgets/ai/runtime_hero_card_test.dart` — the 4 states + DS4-only control visibility.
- Full `flutter test` stays green (baseline 120/120).

## QA gate
`dart format` → `flutter analyze` (0 errors) → `flutter test` → `flutter build linux` → run app and drive the AI tab (status, start/stop, log). Then commit; push/PR on request (durable user preference: don't push until asked).

## Open defaults (accepted)
- Status polling only while AI tab visible, ~3s + manual refresh.
- Log on-demand (`tail -n 30`) with refresh, not live-tail.
