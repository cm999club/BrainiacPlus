# Voice everywhere with Handy (P5 v2) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Supersedes** `2026-11-05-craft-voice-commands.md` (P5 v1, ambient-only Craft
commands). Its matcher becomes Task 4 here.

**Goal:** One voice, in every section of BrainiacPlus: the user speaks
(through Handy, the offline speech-to-text app already installed at
`/usr/bin/handy`) and the app does it — moves between sections, runs the
project's operations (Avvia, Compila, Test, Ferma, panels), opens and drives
the ArtCraft apps, and talks to the chat (free chat or a project's chat),
which in Agent mode carries out the request with its tools.

**Spec:** `docs/superpowers/specs/2026-11-05-craft-projects-chat-design.md`,
new decision **D11** (appended to the spec by this plan's Task 0).

## What Handy gives us (measured 2026-11-07 on this machine)

- `handy --toggle-transcription` / `--cancel`: start, stop or cancel the
  running instance's recording (sent to the instance; works on Wayland,
  where Handy's own global hotkeys do not).
- `handy -f <wav> --json` (`--transcribe-file`): headless transcription of a
  16 kHz mono WAV with the selected model, JSON out, then exits.
- `~/.local/share/com.pais.handy/history.db` (SQLite, table
  `transcription_history`: `id`, `timestamp`, `transcription_text`,
  `post_processed_text`, …): every transcription the instance made.
- After a transcription the instance pastes into the focused window
  (xdotool on X11; on this Wayland session, with no `wtype`, through the X11
  clipboard). BrainiacPlus runs under XWayland (`GDK_BACKEND=x11`), and our
  own notes say synthetic input does not always reach it: the plan never
  depends on the paste.

## Decisions (D11)

1. **Handy is the ears, BrainiacPlus is the brain.** The app owns the
   shortcut and the routing; Handy only turns speech into text. Two ways in,
   picked in Task 0 by measurement:
   - **A, file:** our recorder (`pw-record`, already in `VoiceInputService`)
     writes a WAV, `handy -f --json` transcribes it. Simple and testable;
     costs one model load per utterance.
   - **B, instance:** `handy --toggle-transcription` twice (start/stop), then
     read the newest `history.db` row newer than the start. Model already
     loaded; depends on the running instance.
   whisper.cpp stays as the fallback engine when Handy is missing.
2. **One key everywhere.** Ctrl+M (today only inside the chat) becomes
   app-wide: press to talk, press again (or a pause) to stop. Handy's own
   hotkey keeps working as before for other apps.
3. **One router, three layers, in order:**
   1. a pending question card in the visible chat (P1 `spokenAnswerFor`):
      the voice answers it — never an approval;
   2. a deterministic app command for the current section (registry,
      Task 3): sections, project operations, panels, Craft apps and files;
   3. otherwise the text goes to the chat of where you are — the project's
      chat on a project page, the global chat elsewhere — exactly as if
      typed, in the chat's current mode. In Agent mode that runs the agent,
      so «apri il logo in VectorCraft e rendilo blu» works through
      `apps` and the Craft MCP tools.
4. **Changes D10.** v1 said spoken input never runs agent tools. With D11 a
   spoken request is a typed request: it can run the agent in Agent mode.
   What stays: approvals (MCP untrusted, risky command, package) are never
   answered by voice; destructive deterministic commands (Ferma, delete)
   ask for a click. **Confirmed by the user on 2026-11-07** («Sì, come
   scritta»).
5. Spoken feedback through the existing voice output (piper) only when the
   speaker toggle is on; always a visible toast and an Orca announcement
   (`SemanticsService.sendAnnouncement`, Linux has no live regions).

## Global Constraints

- No new pub dependency. SQLite reading of `history.db` reuses the
  `sqflite_common_ffi` already in the pubspec, read-only, URI `mode=ro`.
- Handy is optional: missing binary → whisper.cpp; both missing → the key
  says what to install. Never spawn Handy if it is not already installed.
- Background runs and automations never use the voice path.
- Commands match the whole sentence (same rule as `matchCommand`): «cosa sa
  fare PhotoCraft?» is a question for the chat, not a command.
- Gates: `dart format lib test && flutter analyze && flutter test`.

## Review Focus

- Speaking while a run is busy: layer 3 queues or refuses like the
  composer does, never a second concurrent send.
- Handy's paste lands in the focused composer *and* the router sends: one
  send, not two (B mode must clear or ignore the pasted copy).
- A section with no chat on screen (Settings, Packages): layer 3 goes to the
  global chat and says so.
- «Ferma» on a project with nothing running; «Compila» on a project kind
  with no build command → spoken reason, nothing runs.
- Handy installed but its instance not running (B mode) → falls back to A.

---

### Task 0: Spike — measure A vs B, write D11 into the spec

**Files:**
- Modify: `docs/superpowers/specs/2026-11-05-craft-projects-chat-design.md` (append «D11 — Voce ovunque con Handy» from the Decisions above, with the numbers)
- Create: `tool/handy_spike.dart` (dev tool, not shipped)

- [ ] Record 3 Italian sentences (3 s, 8 s, 15 s) with `pw-record --rate 16000 --channels 1`.
- [ ] A: time `handy -f <wav> --json` ×3 each; B: time toggle→stop→newest history row ×3; whisper.cpp ggml-small as baseline.
- [ ] Pick the default mode (fastest p50 with correct Italian text); keep the other as fallback. Commit `docs: D11 voice everywhere with Handy, measured`.

### Task 1: Speech engine abstraction

**Files:**
- Create: `lib/core/services/speech/speech_engine.dart` (`abstract class SpeechEngine { String get id; Future<bool> available(); Future<String> transcribe(File wav, {String language = 'it'}); }`)
- Create: `lib/core/services/speech/handy_engine.dart` (mode A and/or B per Task 0; process runner injectable)
- Create: `lib/core/services/speech/whisper_engine.dart` (today's whisper.cpp path moved out of `VoiceInputService`)
- Modify: `lib/core/services/voice_input_service.dart` (uses a `SpeechEngine`)
- Test: `test/core/services/speech/handy_engine_test.dart`, `whisper_engine_test.dart`

- [ ] Failing tests: Handy JSON parsed into text (fixture from Task 0); non-zero exit → error with stderr tail; binary missing → `available() == false`; B mode reads only rows newer than the start timestamp; `VoiceInputService` picks Handy when available, else whisper.
- [ ] Implement; existing voice tests stay green. Commit `feat(voice): Handy as the speech engine, whisper.cpp as fallback`.

### Task 2: One key in every section

**Files:**
- Create: `lib/features/voice/voice_key.dart` (`VoiceKeyController`: idle → listening → transcribing → routing; state as a provider)
- Modify: the app shell that hosts every section (the dashboard shell; ask before touching `lib/main.dart`, which is locked) — app-wide `Shortcuts` for Ctrl+M; the chat panel's own Ctrl+M binding removed in favour of it
- Create: `lib/features/voice/widgets/voice_indicator.dart` (small listening/transcribing pill in the app's title bar)
- Test: `test/features/voice/voice_key_test.dart`

- [ ] Failing tests: Ctrl+M from Settings starts listening; second press stops and hands the text to the router; Esc cancels (and `handy --cancel` in B mode); the pill shows each state and is announced.
- [ ] Implement. Commit `feat(voice): Ctrl+M listens in every section`.

### Task 3: Command registry per section

**Files:**
- Create: `lib/features/voice/voice_actions.dart` (`class VoiceAction { String id; List<String> phrases; bool Function(VoiceContext) available; Future<String> Function(VoiceContext, VoiceMatch) run; bool needsClick; }`, `VoiceContext` = current route, active project, project kind)
- Create: `lib/features/voice/voice_action_registry.dart` (all actions, one list; `matchVoiceAction(text, context)` with the whole-sentence rule, fillers and negation from `voice_commands.dart`)
- Modify: `lib/features/ai_assistant/services/voice_commands.dart` (its five sections become registry entries; `matchCommand` kept as a thin wrapper for the ambient path)
- Test: `test/features/voice/voice_action_registry_test.dart`

Actions in v1 (each with Italian phrases and a spoken confirmation):
sections (dashboard, progetti, terminale, file, automazioni, pacchetti,
impostazioni, app creative); project page: «avvia», «compila», «test»,
«ferma» (needsClick), «apri <pannello>» (regole, memoria, skill, piano,
identità, kit, app creative, git, mappa), «nuovo progetto» (wizard); chat:
«modalità agente/chat», «nuova chat», «stop» (stops the agent run);
global: «stato del sistema», «zitto».

- [ ] Failing tests: each action matches its phrases and only in its sections; «cosa fa compila?» does not match; «non compilare» does not match; «compila» on a kind without build → spoken reason; needsClick actions return a confirmation card, not a run.
- [ ] Implement. Commit `feat(voice): a command registry for every section`.

### Task 4: Craft apps by voice

**Files:**
- Create: `lib/features/craft_apps/craft_voice_commands.dart` (P5 v1 Task 1 matcher: `apri PhotoCraft`, `apri il fotoritocco`, `apri logo.svg`, `apri il logo in VectorCraft`; app names with one-edit tolerance ≥ 8 chars)
- Modify: `voice_action_registry.dart` (registers them; files resolved among `craftFilesOf(activeProject)`; launch through `craftSuiteProvider.notifier.launch`)
- Test: `test/features/craft_apps/craft_voice_commands_test.dart`

- [ ] Failing tests: the v1 Global Constraints and Review Focus cases (ambiguity spoken, nothing opens; not installed; no project for a file).
- [ ] Implement. Commit `feat(voice): open Craft apps and project files by voice`.

### Task 5: The router

**Files:**
- Create: `lib/features/voice/voice_router.dart` (`Future<VoiceOutcome> routeVoice(String text, VoiceContext ctx)`: card answer → registry → chat)
- Modify: `chat_input_bar.dart` / `ai_chat_controller.dart` (a `ComposeOrigin.voice` send path that obeys the composer's busy gate; B-mode paste de-duplicated)
- Modify: `controllers/ambient_listening_provider.dart` (the ambient ear routes through the same router)
- Test: `test/features/voice/voice_router_test.dart`

- [ ] Failing tests: pending card answered first; registry next; else the visible chat gets exactly one message with origin voice, in its mode; approval cards never answered; busy chat → spoken «sto ancora lavorando», nothing sent; no chat on screen → global chat, said.
- [ ] Implement. Commit `feat(voice): one router from voice to app and chat`.

### Task 6: Settings, docs, live check

**Files:**
- Modify: Settings → Voce (engine: Handy / whisper.cpp / auto; mode A/B; spoken feedback toggle)
- Modify: `.claude/CLAUDE.md` («Mappa»: voice line), spec «Esito»

- [ ] Gates green.
- [ ] Live (GPU free, user present): Ctrl+M on the dashboard «apri i progetti»; on a project «compila»; «apri il logo in VectorCraft»; in Agent mode «crea in assets una stella blu con VectorCraft»; record latency per layer and errors in «Esito».
- [ ] Commit `docs: voice everywhere in the map, live numbers`.
