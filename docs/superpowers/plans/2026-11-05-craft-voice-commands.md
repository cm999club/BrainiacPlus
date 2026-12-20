# Craft voice commands Implementation Plan

> **Superseded (2026-11-07)** by `2026-11-07-voice-everywhere-handy.md`: the
> user wants voice in every section through Handy, not only Craft commands on
> the ambient path. This plan's matcher is that plan's Task 4.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** On the ambient voice path, «apri PhotoCraft», «apri il fotoritocco», «apri logo.svg» and «apri il logo in VectorCraft» open the app (and the project's file) deterministically, without the model.

**Architecture:** A pure matcher `matchCraftVoiceCommand` next to `matchCommand`, with the same «the command is the whole sentence» rule. The ambient `_handleRequest` tries it right after `matchCommand`. A file is resolved only among the active project's Craft files (P2's `craftFilesOf`); ambiguity is spoken, nothing opens. Spoken input still never runs agent tools (spec D10).

**Tech Stack:** Dart, Riverpod; `lib/features/ai_assistant/services/voice_commands.dart`, `controllers/ambient_listening_provider.dart`, Craft feature.

**Spec:** `docs/superpowers/specs/2026-11-05-craft-projects-chat-design.md` (D5, D10). **Requires P2 merged** (`craftFilesOf`, `ProjectCraftLink`).

## Global Constraints

- Verbs: `apri`, `aprimi`, `lancia`, `avvia`, `fammi vedere`. App names: `CraftApp.name` and `id` (normalized with `normalizeForWake`), plus the Italian label (`labelIt`, e.g. «fotoritocco»), with or without article (`il`, `lo`, `la`, `l'`).
- Forms: `<verbo> <app>` · `<verbo> <file>` · `<verbo> <file> (in|con) <app>`. Leftover words ≤ 2 fillers (same `_fillers` set); negations (`non`) cancel.
- File match: basename without extension equals the spoken word(s) (normalized), among `craftFilesOf(activeProject)`; with an app named, only that app's files. 0 matches → «Non trovo <parola> nel progetto.»; > 1 → «Ce ne sono <n>: <a>, <b>…» (max 3), nothing opens.
- Spoken confirmations (exact): success «<Name>.»; with file «<file> in <Name>.»; not installed «<Name> non è installata.»; no project for a file command «Apri prima un progetto.».
- Only the attended ambient path; the background queue and automations never call it.
- Gates: `dart format lib test && flutter analyze && flutter test`.

## Review Focus

- «Cosa sa fare PhotoCraft?» → a question, not a command: no match (leftover too long), goes to chat.
- «Non aprire PhotoCraft» → no match.
- «Apri il terminale» still opens the terminal: `matchCommand` runs first.
- Whisper transcribes «Photo Craft» / «fotocraft» → still PhotoCraft (normalize spaces; one-edit tolerance only on app names ≥ 8 chars).
- The launch fails (Flatpak error) → the error reason is spoken, not «PhotoCraft.».

---

### Task 1: Matcher

**Files:**
- Create: `lib/features/craft_apps/craft_voice_commands.dart`
- Test: `test/features/craft_apps/craft_voice_commands_test.dart`

**Interfaces:**
- Consumes: `normalizeForWake` (`lib/core/services/ambient_listening.dart`), `craftSuite`.
- Produces: `class CraftVoiceIntent { final CraftApp? app; final String? fileWords; }` and `CraftVoiceIntent? matchCraftVoiceCommand(String request)` — at least one of `app`/`fileWords` non-null.

- [ ] **Step 1: Failing tests** — `'apri photocraft'` → app photocraft, no file; `'apri il fotoritocco'` → photocraft; `'apri logo in vectorcraft'` → vectorcraft + `'logo'`; `'apri il logo'` → file only; `'cosa sa fare photocraft'` → null; `'non aprire photocraft'` → null; `'apri photo craft'` → photocraft; `'apri il terminale'` → null.
- [ ] **Step 2: Run** `flutter test test/features/craft_apps/craft_voice_commands_test.dart` — FAIL.
- [ ] **Step 3: Implement.** File words only after the verb and only when they are not an app name or a `VoiceCommand` phrase.
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `feat(voice): match Craft app commands`.

### Task 2: Resolve and open

**Files:**
- Create: `lib/features/craft_apps/craft_voice_action.dart`
- Test: `test/features/craft_apps/craft_voice_action_test.dart`

**Interfaces:**
- Consumes: Task 1, P2 `craftFilesOf`, `craftSuiteProvider.notifier.launch`.
- Produces: `Future<String> performCraftVoiceIntent(CraftVoiceIntent intent, {required String? projectPath, required List<({String path, CraftApp app})> Function(String projectPath) files, required Future<CraftLaunchResult> Function(CraftApp app, {String? file}) launch})` — returns the sentence to speak (Global Constraints).

- [ ] **Step 1: Failing tests** (fake files/launch) — app only → launch(app) and «PhotoCraft.»; file `logo` with one `assets/vectorcraft/logo.svg` → launch(vectorcraft, file: abs path) and «logo.svg in VectorCraft.»; two `logo.*` → «Ce ne sono 2: …», launch not called; no project + file → «Apri prima un progetto.»; launch failure → its message.
- [ ] **Step 2: Run** — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `feat(voice): open Craft apps and project files by voice`.

### Task 3: Ambient wiring

**Files:**
- Modify: `lib/features/ai_assistant/controllers/ambient_listening_provider.dart:419-424` (`_handleRequest`: after `matchCommand`, try `matchCraftVoiceCommand`; speak the result like `_runCommand` does, `_engage()` then `_listener.suspend()` around speech)
- Test: `test/features/ai_assistant/voice_craft_command_test.dart`

**Interfaces:**
- Consumes: Tasks 1–2, `activeProjectProvider`.

- [ ] **Step 1: Failing test** (pattern of `voice_navigation_asks_test.dart`) — transcript «apri vectorcraft» with a fake launcher: launcher called once, no chat message sent, voice output «VectorCraft.»; transcript «cosa sa fare vectorcraft» → chat message sent, launcher not called.
- [ ] **Step 2: Run** — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** — PASS; `flutter test test/features/ai_assistant/voice_commands_test.dart` still PASS.
- [ ] **Step 5: Commit** `feat(voice): Craft commands on the ambient path`.

### Task 4: Docs

**Files:**
- Modify: `.claude/CLAUDE.md` («Mappa», Craft line: voice commands)

- [ ] **Step 1: Gates** green.
- [ ] **Step 2: Real app** — ambient ear on, say «apri il fotoritocco»: PhotoCraft opens, the Core says «PhotoCraft.».
- [ ] **Step 3: Commit** `docs: Craft voice commands in the map`.
