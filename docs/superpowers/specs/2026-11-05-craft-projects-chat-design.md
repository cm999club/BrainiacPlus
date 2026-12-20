# ArtCraft projects, interactive chat, skills — design

Date: 2026-11-05. Status: **proposed** (research done in automode; every
decision below was taken by the assistant and is open to override — the
ones that need the user are listed in «Decisions for the user»).

The user asked (2026-11-05): better project creation and development; a
category that creates a project around the ArtCraft tools; the Craft apps
integrated in chat and in project detail, so that **any** project can use
one or more of them, also by chat and by voice; better invocation of apps
and skills; a better chat with **interactive boxes** when the agent must ask
or make the user choose; learn from how Claude Desktop behaves and from
`storytold/craft-anything`.

This spec records what was measured and read, the decisions, and the order.
Five plans implement it:

| # | Plan | Depends on |
|---|---|---|
| P1 | `plans/2026-11-05-chat-ask-cards.md` — `ask` tool, question and approval cards in chat, voice answers | — |
| P2 | `plans/2026-11-05-craft-project-link.md` — project ↔ Craft apps link, project card, per-project tools | — |
| P3 | `plans/2026-11-05-craft-project-category.md` — «Progetto creativo» type and recipes, apps picker in the wizard | P2 |
| P4 | `plans/2026-11-05-skills-invocation.md` — skill frontmatter, `skill` tool, `/` menu, MCP prompts as skills | — (P2 for craft prompts per project) |
| P5 | `plans/2026-11-05-craft-voice-commands.md` — «apri PhotoCraft», «apri il logo in VectorCraft» | P2 |

P1, P2 and P4 touch different files and can run in parallel sessions. P3
and P5 start after P2 is merged.

## Measured facts (2026-11-05, this machine)

- **Installed suite**: 12 apps + launcher, all newer than the October
  spec: photocraft 0.20.1, vectorcraft 0.21.0, filmcraft 0.17.0,
  lightcraft 0.18.0, pdfcraft 0.18.1, effectcraft 0.21.0, designcraft
  0.17.1, wordcraft 0.15.1, soundcraft 0.17.0, deckcraft 0.15.0, cadcraft
  0.17.0, gridcraft 0.16.0, launcher 0.6.1.
- **Allowlists still valid**: a `tools/list` probe of every installed
  `<app>-cli mcp` (protocol `2025-06-18`) finds every name in
  `CraftMcpProfile.allowedTools`; none missing.
- **Suite size grew**: ~815 tools / ~600 KB of schemas (lightcraft 397 /
  221 KB, pdfcraft 184 / 199 KB, vectorcraft 33 / 41 KB …). Per-project
  selection and deferred loading matter more than in October.
- **MCP prompts and resources exist**: vectorcraft exposes 5 prompts
  (`poster`, `icon-set`, `recolor`, `trace-and-style`, `export-set`);
  gridcraft declares the prompts capability (0 today). Every app exposes
  resources `<app>://document` and `<app>://commands` (gridcraft also
  `://functions`). None of the 12 declares elicitation.
- **BrainiacPlus's MCP client speaks tools only**: no `prompts/*`, no
  `resources/*`, no elicitation (`lib/features/ai_assistant/mcp/mcp_client.dart`).
- **New ArtCraft apps with Linux Flatpak releases** (not installed):
  texturecraft 0.3.2, materialcraft 0.1.2, figcraft 0.15.1 (+ a
  `figcraft-server` tarball), craft-anything 0.3.0. AniCraft has no
  release yet. Releases now also ship OpenPGP `.asc` signatures next to
  `SHA256SUMS.txt` (B verifies SHA-256 only).
- `storytold/craft-skills` («corpus of shared skills») is empty (README
  only) — nothing to import yet.

## What BrainiacPlus has today (code map, file:line in the plans)

- Craft: catalogue (`craft_suite.dart`), page `/craft-apps`, attended-only
  `apps list|open` tool, MCP presets with allowlist + path hint +
  `--filesystem` per root, global «Usa con l'agente» switch, verified
  updates. **No link between a project and any Craft app**; the agent
  learns the apps only from the `apps` tool and the MCP schemas.
- Wizard: 14 `AppType`s × 21 recipes; `.brainiac/project.json` has no
  Craft field; the chat `projects create` uses the same controller.
- Chat: hand-rolled Markdown bubbles, suggestion chips; confirmations
  (MCP trust gate, risky command, package) are **modal `AlertDialog`s**;
  **no tool to ask the user**; `done` is the only way to say «blocked»;
  the autopilot's «⏸ Mi fermo. … Mi serve: …» is a stop, not a question.
- Skills: `.brainiac/skills/<slug>.md`, index of name + first line in the
  system prompt, «Usa» prefills the composer with the whole body; the
  model cannot load a skill; no `/` commands; `@` skills are a hard-coded
  plugin list.
- Voice: deterministic `VoiceCommand` enum (navigation, stop, quiet,
  status); anything else becomes a spoken chat message, which **never
  runs tools** even in Agent mode (`ai_chat_controller.dart:1611-1627`).

## What we learned

### Claude Desktop / Claude Code (public docs, read 2026-11-05)

- **AskUserQuestion**: 1–4 questions per call, each with `header`
  (≤12 chars), `question`, 2–4 `options` {label, description},
  `multiSelect`; an automatic «Other» free-text row; answers return keyed
  by question text; never auto-approved; common in plan mode.
- **Permission prompts**: allow once / always for *exactly what was shown* /
  deny, each with an optional comment sent to the model. Plan mode ends in
  an approval of the plan.
- **MCP elicitation** (spec 2025-11-25, reworked 2026-07-28): flat
  primitive form schemas (string/number/boolean/enum), accept / decline /
  cancel, never secrets in form mode; Claude Code supports it, Desktop chat
  unconfirmed; unattended sessions cancel.
- **MCP Apps** (SEP-1865, stable 2026-01-26): HTML widgets in tool results
  rendered in sandboxed iframes. Not for us now (no webview in the Flutter
  desktop app; out of scope).
- **Agent Skills**: name + description always in context (~100 tokens),
  body loaded on trigger, bundled files on demand; `/name` invocation;
  user-only and model-only flags.
- **Many tools**: Claude Code defers MCP tool schemas by default and loads
  them through tool search; accuracy drops past 30–50 loaded tools.
  Desktop chat has «Tool access: on demand» for 30+ tools.

### craft-anything (read only, never built or run)

- One **request shape for questions and approvals**: `kind`, `title`,
  `detail`, `choices` (≤6), `allow_text`, `action`; answer `choice`,
  `text`, `allow`, `always`. Approval card «May I …?» with **Allow once /
  Always for this project / Don't allow** and «Nothing happens until you
  say so».
- **No answer is not a failure**: unattended or timed out, the tool tells
  the agent «continue with your best judgement and state the assumption».
  Refusals coach («Find another way or ask»).
- «Always» is stored per **action kind** in the project, never globally.
- Questions and answers stay in the conversation history.
- Live status in plain words from a verb table; the agent's own todo list
  is the user-facing plan.
- Progressive MCP toolsets (`list_toolsets` / `enable_toolset` +
  `tools/list_changed`) and a 10-tool allowlist for local models.
- A file inbox (`inbox/<id>.request|answer.json`) lets the app, its MCP
  server and the agent share one asking channel across processes.
- It does **not** integrate the other Crafting Apps; it builds projects
  through an external coding agent (Claude Code by default) — that part
  conflicts with BrainiacPlus's loopback-only AI (see R4).

«Reverse engineering» of Claude Desktop was done on public documentation
only. Craft Anything's own default is Clean room (look only at what a
visitor sees); that is the rule we keep for any study of third-party
software.

## Decisions

### D1 — One interaction model for questions and approvals (P1)

`InteractionRequest` covers both kinds. Questions follow AskUserQuestion
(1–4 questions, 2–4 options, header ≤12, multiSelect, «Altro…»), because
that is the schema the local Qwen has most likely seen; small models may
send the shorthand `{question, options: ["a","b"]}` and the parser accepts
it. Approvals follow craft-anything's three buttons.

### D2 — Cards live in the chat, not in modal dialogs (P1)

Pending interactions render as the last item of the message list; answered
ones stay in the transcript as a compact record («Hai scelto: …»). When no
chat panel is on screen, the existing modal dialogs are the fallback, so a
run started from a page without chat is never stuck.

### D3 — «Sempre» only where it cannot weaken a guard (P1)

«Sempre per questo progetto» exists only for MCP calls to an untrusted
server, stored per project as the action kind `mcp:<server>` in
`~/.brainiac/approvals.json` keyed by project path — never inside the
project, where an agent run or a cloned repo could write it and open the
trust gate (moved there by the final review, 2026-11-06). Risky commands (the decision engine's second
opinion) and package actions keep «una volta / no»: the CLAUDE.md rule
that the decision engine can only add caution stays true.

### D4 — Unattended runs never wait (P1)

The background queue passes no asker: `ask` returns «Nessuno a cui
chiedere: decidi tu e scrivi l'ipotesi all'inizio del riepilogo.»
Approvals keep refusing there, as today.

### D5 — Voice answers questions, never approvals (P1, P5)

A spoken sentence may pick an option of a pending **question** (by label
or «la prima / la seconda»). It never approves an action: a sentence
caught from the room must not run something on the machine. Same reason
voice stays conversation in Agent mode today.

### D6 — The project ↔ Craft link is its own file (P2)

`.brainiac/craft.json` = `{ "schema": 1, "apps": ["photocraft", …] }`.
Not in `project.json`, because scanned projects without a manifest must be
linkable too, and the manifest's schema check would drop them. Written by
the project card and by the attended `apps link|unlink` tool; never by
background runs.

### D7 — Per-project tools, deferred for the rest (P2)

A run's request carries the allowlisted Craft tools of the **active
project's linked apps** only. Enabled-but-unlinked apps are deferred: their
tools enter the run after `apps tools name=<app>` (craft-anything's
`enable_toolset`, Claude Code's tool search). Without an active project no
Craft schemas are sent upfront. Linking an app turns its suite server on if
it was off; trust stays in Settings.

### D8 — «Progetto creativo» is a new AppType (P3)

`AppType.creative` with files-only recipes (no toolchain): `creative.brand`,
`creative.video`, `creative.photo`, `creative.docs`, `creative.cad`,
`creative.custom`. Each recipe names its apps (`Recipe.craftApps`), writes
`assets/<app>/`, `exports/`, `brief.md` and `.brainiac/craft.json`. Every
other type gets the same apps picker in the wizard (optional), which is
how «any project» starts with Craft apps.

### D9 — Skills: progressive disclosure (P4)

Optional frontmatter (`description`, `when`, `apps`, `user_only`) in
`.brainiac/skills/<slug>.md`; the index shows the description; the model
loads a body with the `skill` tool; the user invokes with `/` in the
composer. MCP prompts of connected servers (vectorcraft's five) appear as
skills named `<server>:<prompt>`, fetched with `prompts/get`.

### D10 — Voice opens apps deterministically (P5)

«apri PhotoCraft», «apri il fotoritocco», «apri logo.svg in VectorCraft» are
matched by code (like «apri il terminale»), not by the model, and run only
on the attended ambient path. The rule «spoken input never runs agent
tools» stays: opening a window is a deterministic app action, not a tool.

### Esito D9 — live check (2026-11-07)

`SKILLS_LIVE=1 flutter test test/live/skills_live_check_test.dart`: Qwen3.8-27B
(llamacpp), Agent mode, a temporary project linked to VectorCraft 0.21.0, the
real `vectorcraft-cli mcp` server (untrusted, every call approved), request
«Fai una locandina per sabato sera», at most 6 steps.

- `prompts/list` returned the five prompts; all but `export-set` require one
  argument (`poster` → `brief`). The index listed them as `vectorcraft:<name>`.
- **Yes**: the first tool call was `skill vectorcraft:poster`, before any
  VectorCraft tool. Without arguments it got «Mancano gli argomenti: brief.»
  and retried at once with a `brief` it wrote itself; the trust gate asked
  for the arguments (approved), the body came back, then `doc_inspect` and
  `command_list` on VectorCraft. 20 s of model time for the 6 steps; stopped
  by the step cap, not finished.
- Cost seen: one wasted call, because the index did not show a prompt's
  required arguments. Since then the index line names them
  (`- vectorcraft:poster: … (argomenti: brief)`); not re-measured live.

## Roadmap after P1–P5 (not planned in detail)

- **R1 — File inbox** `.brainiac/inbox/<id>.request|answer.json`, same
  shapes as P1: background runs could *wait* for an answer when the user
  allows it, and the BrainiacPlus MCP server could let external assistants
  ask through the app's cards.
- **R2 — MCP elicitation in the client**: declare `elicitation: {form: {}}`,
  map `requestedSchema` to P1 cards, cancel in unattended runs, never
  collect secrets. None of the Craft apps needs it today.
- **R3 — New Craft apps** (texturecraft, materialcraft, figcraft): install
  through `CraftUpdater` (download needs the user's OK), probe CLI name,
  MCP tools, extensions and sandbox folders, then one catalogue entry
  each; the disjoint-extensions test decides routing.
- **R4 — Craft Anything**: its inspect tools need no AI and could feed the
  Kit (colours, fonts, layout of a reference site, Clean room only). Its
  builder needs an external coding agent; using Claude Code (cloud) breaks
  the loopback-only rule unless the user decides otherwise, and an ACP
  agent on the local llama.cpp is unverified upstream.
- **R5 — OpenPGP check** of release bundles next to SHA-256, once the
  signing key's fingerprint is published somewhere we can pin.
- **R6 — «Chiedimi / Decidi tu» per project** (craft-anything's switch)
  once P1 has been used for a while.

## Decisions for the user

1. Install the three new Craft apps (downloads from github.com) — R3.
2. Craft Anything: install it for its inspect tools only, or also allow
   its builder with an external agent (breaks loopback-only) — R4.
3. Order: P1 first (recommended: the cards are what every other plan
   uses to ask), then P2 → P3/P5, P4 in parallel.

## Security

- No new network endpoint. Craft MCP servers stay untrusted by default,
  sandboxed to the project roots.
- Cards never carry secrets: they have no hidden-text field, the answer
  is shown in the transcript, and the `ask` tool description tells the
  model never to ask for passwords, keys or tokens (point the user at
  Settings instead).
- «Sempre» stored per project and per server only; risky commands and
  packages never get it.
- Voice: questions only, deterministic app opening only.

## Testing

TDD per unit (fakes as in the existing Craft and MCP tests). Gates:
`dart format lib test && flutter analyze && flutter test`. Live checks:
P1 with Qwen on an ambiguous request (expect one `ask` call, card,
answer, run continues); P2 on a linked project (expect only linked
schemas in the request body); P5 through the ambient path with a recorded
transcript. Real-app checks via the ui-commands spool + Marionette.

### D11 — Voce ovunque con Handy (2026-11-07, sostituisce D10)

Handy (`/usr/bin/handy`, cjpais/Handy, STT offline) trascrive; BrainiacPlus ha
un tasto solo in tutta l'app (Ctrl+M) e un router: card con domanda in attesa
→ comando dell'app per la sezione → chat di dove si è, come testo scritto. In
modalità Agente una richiesta a voce fa lavorare l'agente (confermato
dall'utente il 2026-11-07); le approvazioni restano solo a clic, i comandi
distruttivi chiedono un clic. Piano:
`docs/superpowers/plans/2026-11-07-voice-everywhere-handy.md`.

Misura (2026-11-07, voce sintetica piper it_IT-paola → WAV 16 kHz mono):

| frase (durata) | `handy -f --json` (Parakeet Q8, Vulkan) | whisper.cpp ggml-small |
|---|---|---|
| 1,3 s | 902 ms la prima volta, 521 ms poi · «Apri i progetti.» | 1503 ms · «Aprii progetti!» |
| 3,0 s | 524 / 468 ms · «Compila il progetto e poi apri il logo in Vectorcraft.» | 1454 ms · «Compile … VictorCraft.» |
| 6,8 s | 488 / 495 ms · un errore («cartell», «puoi») | 1722 ms · tre errori («Convector Craft») |

Quasi tutto il tempo di Handy è il caricamento del modello (210-640 ms), la
trascrizione 30-85 ms. Scelta: **modalità A** (il nostro `pw-record` scrive
il WAV, `handy -f --json` lo trascrive) di serie; whisper.cpp riserva. La
modalità B (l'istanza aperta con `--toggle-transcription` e `history.db`) non
è misurata — serve la voce vera al microfono — e resta fuori dalla v1: il suo
incolla nella finestra attiva doppierebbe il testo.
