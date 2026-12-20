# Project Rules — Design (v1)

**Status:** approved 2026-07-20 · **Domain:** `ai_assistant` + `dashboard` mount · **Branch:** `feat/project-rules` (stacked on `feat/background-agents`)

## Problem

The assistant has no place for user-authored, persistent per-project instructions.
Today it auto-briefs from the file list (`_projectBrief`) for agent runs, and chat
mode injects only the domain agent's system prompt — neither carries rules the user
wants honored every session ("use Riverpod", "API on :8080", "never touch main.dart").
This is the `CLAUDE.md` / `.cursorrules` / `AGENTS.md` pattern, missing here.

## Decisions (confirmed with user)

1. **Storage:** a file inside the project (travels with the repo, git-visible).
2. **Auto-detect** existing `CLAUDE.md` / `AGENTS.md` / `.cursorrules` / `.brainiac/rules.md`.
3. **UI:** a `⋯` "Project settings" menu in the project header with labeled, icon'd
   entries — **Rules** functional now; **Memory** and **Skills** shown as disabled
   "Coming soon" siblings (structure visible, no logic yet).

## Storage & detection

`ProjectRulesService` resolves a project's rules file in priority order:

1. `.brainiac/rules.md` — our canonical, app-written
2. `CLAUDE.md`, else `.claude/CLAUDE.md`
3. `AGENTS.md`
4. `.cursorrules`

`resolve(path)` → `ProjectRules { content, filePath, source }` where `source` ∈
`{ canonical, claudeMd, agentsMd, cursorRules, none }`. **Saving always writes
`.brainiac/rules.md`** — never clobbers a repo's `CLAUDE.md`. If rules were adopted
from an external file, editing creates the canonical file, which then wins (non-destructive).

## Injection

`String projectRulesBlock(String path)` reads the resolved rules, caps to ~6000 chars
(appends a truncation note if longer), and wraps them:

```
PROJECT RULES (authored by the user — follow these strictly; they override defaults):
<rules>
```

Empty/absent rules → empty string (no block). Injected into **both** paths when a
project is active:

- **Agent/Plan** (`buildAgenticRunner`): prepended to `projectContext`, before the file brief.
- **Chat** (`sendMessage` / `sendMessageStream`): prepended to the domain `systemPrompt`
  in the `_buildChatHistory` path — so chat, which today ignores project context, now
  honors the rules.

## UI

- **`ProjectSettingsMenu`** — a `⋯` popup in the project header. Entries, each icon + label:
  - **📜 Rules** → opens the rules panel.
  - **🧠 Memory** — disabled, "Coming soon".
  - **🧩 Skills** — disabled, "Coming soon".
- **`ProjectRulesPanel`** — a dockable panel (like the AGENTS panel): shows the detected
  source (badge, e.g. "adopted from CLAUDE.md" / "no rules yet"), a multiline editor
  pre-filled with the current content, and **Save** (writes `.brainiac/rules.md` via the
  service and refreshes). A hint line explains rules are injected into every chat/agent run.

## Testing

- **Service**: detection priority (`.brainiac` > CLAUDE.md > AGENTS.md > .cursorrules > none);
  `.claude/CLAUDE.md` fallback; save writes `.brainiac/rules.md` and creates the dir;
  block wrapping + cap/truncation; empty when no rules.
- **Injection**: block present in agent `projectContext` and chat `systemPrompt` when a
  project + rules exist; absent when no project or no rules.
- **Widget**: panel loads current content and source badge; Save calls the service;
  the `⋯` menu lists Rules (enabled) + Memory/Skills (disabled).

## Files

- NEW `services/project_rules_service.dart` (+ provider), `widgets/project/project_rules_panel.dart`,
  `widgets/project/project_settings_menu.dart` + tests.
- EDIT `controllers/ai_chat_controller.dart` (two injection points + a `projectRulesBlock` helper),
  `dashboard/screens/project_detail_screen.dart` (⋯ menu in header + mount panel).

## Out of scope (future)

- Memory management (siblings entry is a stub).
- Skills management (siblings entry is a stub).
- Rule templates / per-domain rules / rule inheritance.
