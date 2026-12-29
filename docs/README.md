# BrainiacPlus — Documentation

Welcome. Pick the entry point that matches what you're trying to do.

---

## I want to run the app

→ [`setup/QUICK_START.md`](setup/QUICK_START.md) — install + first run (5 min)
→ [`setup/INSTALLATION_GUIDE.md`](setup/INSTALLATION_GUIDE.md) — full install (Linux / macOS / Windows)

## I want to connect a social account

The in-app «Servizi collegati» settings and the dashboard's Social section
were removed on 2026-10-01 (the connection test was simulated and tokens
were stored in plain text): there is no in-app way to connect an account
today. The guides below are kept for their Meta-side steps (developer app,
tokens, Graph API checks); their «configure it in BrainiacPlus» parts
describe screens that no longer exist. The Instagram CLI runs only through
`tool/instagram_cli_runner.dart`.

| Service | Quick start | Full guide |
|---|---|---|
| Facebook | — | [`setup/FACEBOOK_TOKEN_GUIDE.md`](setup/FACEBOOK_TOKEN_GUIDE.md) |
| Instagram | [`setup/INSTAGRAM_QUICK_START.md`](setup/INSTAGRAM_QUICK_START.md) | [`setup/INSTAGRAM_SETUP_GUIDE.md`](setup/INSTAGRAM_SETUP_GUIDE.md) |
| Instagram (CLI) | [`setup/INSTAGRAM_CLI_SETUP.md`](setup/INSTAGRAM_CLI_SETUP.md) | — |

## I want to find a document, or understand a folder of the code

- [`MAPPA.md`](MAPPA.md) — every `.md` in the repository in one catalogue: instructions, code guides, user docs, specs and plans grouped by area (● = still cited as a reference, the rest is history)
- [`GUIDE_DEL_CODICE.md`](GUIDE_DEL_CODICE.md) — code guides, one per folder with a line for every file (gateway, Workspace V.3D, Automazioni, devices so far), why not one `.md` per source file, and `tool/docs_map.dart`, which checks that guides and catalogue stay current

## I want to understand the system

- [`architecture/SYSTEM_ARCHITECTURE.md`](architecture/SYSTEM_ARCHITECTURE.md) — high-level design with diagrams
- [`architecture/AI_ASSISTANT_INTEGRATION.md`](architecture/AI_ASSISTANT_INTEGRATION.md) — Ollama integration
- [`architecture/FACEBOOK_AUTOMATION_README.md`](architecture/FACEBOOK_AUTOMATION_README.md) — Facebook automation flow
- [`architecture/INSTAGRAM_AUTOMATION_GUIDE.md`](architecture/INSTAGRAM_AUTOMATION_GUIDE.md) — Instagram automation flow
- [`architecture/METRICS_REFACTOR.md`](architecture/METRICS_REFACTOR.md) — system-metrics provider design

## I want the big picture in one deck

- [`analisi/2026-12-03-brainiacplus/`](analisi/2026-12-03-brainiacplus/README.md) — 38-slide analysis (Italian): tools and integrations, implementation scorecard, architecture, RAM/GPU per OS, market and demand, dataset and Unsloth, roadmap

## I want to connect Claude Desktop or Claude Code to BrainiacPlus

- [`mcp-server.md`](mcp-server.md) — the MCP server: what an external assistant can read (projects, chats, memory, agent runs, the code map of every known project), its two writes, its boundaries, and how to build and install it. `code_map` is the cross-project code map; where `graphify-out/` exists, graphify stays the source for symbols ([«graphify»](mcp-server.md#graphify))

## I want to use the terminal dashboard or tune the GPU

- [`DASHBOARD_GUIDE.md`](DASHBOARD_GUIDE.md) — terminal dashboard (metrics, GPU, tasks, launcher); see also [`scripts/README.md`](../scripts/README.md)
- [`GPU_OPTIMIZATION.md`](GPU_OPTIMIZATION.md) — ROCm / Radeon AI PRO R9700 setup, model config, performance tuning

## I want to publish to GitHub, GitLab or my own Git server

- [`superpowers/specs/2026-12-29-git-connections-design.md`](superpowers/specs/2026-12-29-git-connections-design.md) — one section of Connessioni for Git, GitHub and GitLab: who signs, SSH keys, accounts on gitlab.com, on your own GitLab, on Gitea, Forgejo, Codeberg or any other server; where a version goes, from «Salva versione» and from the agent, always after a yes
- [`superpowers/specs/2026-11-05-github-link-design.md`](superpowers/specs/2026-11-05-github-link-design.md) — no GitHub App: the agent uses the `gh` already logged in on the machine, knows the account and the project's repo, and publishes or pushes only after a confirmation (never from an unattended run); OAuth device flow later, where `gh` is missing

## I want BrainiacPlus to do things on a schedule

- [`superpowers/specs/2026-11-03-automations-redesign-design.md`](superpowers/specs/2026-11-03-automations-redesign-design.md) — the «Automazioni» page: one list grouped by what needs you, one editor (instruction, schedule in plain Italian, project), a history that follows each run to the background agent; plan: [`superpowers/plans/2026-11-03-automations-redesign.md`](superpowers/plans/2026-11-03-automations-redesign.md)

## I want projects that use the ArtCraft apps, and a chat that asks

- [`superpowers/specs/2026-11-05-craft-projects-chat-design.md`](superpowers/specs/2026-11-05-craft-projects-chat-design.md) — implemented except skills invocation (spec 2026-11-05; ask cards merged in 98c07d5b, Craft project link in fe457a19, «Progetto creativo» in c5285f5a, voice in 26adca0d; the `skill` tool and `/` menu of `skills-invocation` not yet): question and approval cards in chat, projects linked to Craft apps, a «Progetto creativo» type, skills loaded on demand, Craft voice commands; research on Claude Desktop and craft-anything; plans: [`chat-ask-cards`](superpowers/plans/2026-11-05-chat-ask-cards.md), [`craft-project-link`](superpowers/plans/2026-11-05-craft-project-link.md), [`craft-project-category`](superpowers/plans/2026-11-05-craft-project-category.md), [`skills-invocation`](superpowers/plans/2026-11-05-skills-invocation.md), [`craft-voice-commands`](superpowers/plans/2026-11-05-craft-voice-commands.md) (superseded by [`voice-everywhere-handy`](superpowers/plans/2026-11-07-voice-everywhere-handy.md), 2026-11-07)

## I want to use BrainiacPlus from a phone

- [`superpowers/specs/2026-10-25-mobile-roadmap-design.md`](superpowers/specs/2026-10-25-mobile-roadmap-design.md) — where the app runs today (Linux desktop; Android as the phone face; iPhone through a native xtool companion, not Flutter; a macOS port written but never compiled or run — no Mac, see "BrainiacPlus on a Mac" below; no Windows runner) and the mobile stages M1–M5, S1, D1
- [`superpowers/specs/2026-12-02-project-threads-design.md`](superpowers/specs/2026-12-02-project-threads-design.md) — proposal (phase 1 in progress): a project's coordinator chat opens threads, each with its agent, a derived state (lavora · serve te · da rivedere · fatto · fallito · fermato), outputs, branch and merge; five phases from the data model to the phone hub
- [`superpowers/specs/2026-10-26-phone-projects-chats-design.md`](superpowers/specs/2026-10-26-phone-projects-chats-design.md) — M2 (Android done 2026-11-04, iPhone UI still to do): projects and chats of the PC on the phone, live, new chat in a project, per-device permission to run the agent; plan split into dev-loop tasks: [`superpowers/plans/2026-10-26-phone-projects-chats.md`](superpowers/plans/2026-10-26-phone-projects-chats.md)
- [`superpowers/plans/2026-11-30-store-testing.md`](superpowers/plans/2026-11-30-store-testing.md) — putting the phone apps in test on Google Play (internal/closed testing) and TestFlight: what the repo has, what fits the 4 December beta, Android signing, Italian store texts, data safety, privacy paragraph, screenshot plan, and the steps only the owner can take; build with `scripts/build_android_release.sh`
- [`superpowers/specs/2026-11-05-device-target-design.md`](superpowers/specs/2026-11-05-device-target-design.md) — the PC/phone selector: one shared target for where the agent works (dashboard bar, PC chat, phone), the `phone` tool over the data session, limits of v1
- [`superpowers/specs/2026-10-25-device-link-tls-design.md`](superpowers/specs/2026-10-25-device-link-tls-design.md) — S1: the phone link speaks only TLS, the QR carries the certificate's fingerprint, phones pin it
- [`superpowers/specs/2026-10-25-device-link-v2-design.md`](superpowers/specs/2026-10-25-device-link-v2-design.md) — M1: one-time invites, per-device tokens, the three-step «Collega un telefono» sheet, BrainiacMic for iPhone; plan: [`superpowers/plans/2026-10-25-device-link-v2.md`](superpowers/plans/2026-10-25-device-link-v2.md); the iPhone app: [`../mobile/brainiacplus_ios/README.md`](../mobile/brainiacplus_ios/README.md)

## I want to know how the model is configured

- [`superpowers/specs/2026-11-19-settings-ia-design.md`](superpowers/specs/2026-11-19-settings-ia-design.md) — the settings screen: six tabs (Motore, Agente, Strumenti, Voce, Telefoni, Sistema), the groups inside each, the pages of their own («Parametri del modello», «Registro del motore», «Server MCP») and the one place for the paths the app writes (`settings_paths.dart`); plan: [`superpowers/plans/2026-11-19-settings-ia.md`](superpowers/plans/2026-11-19-settings-ia.md)
- [`superpowers/specs/2026-10-20-model-params-design.md`](superpowers/specs/2026-10-20-model-params-design.md) — Impostazioni → Motore → «Parametri del modello» (a page of its own since 2026-11-19): five profiles (Chat, Agente, Sfondo e team, Ricerca, Strumenti rapidi), what each engine (Qwen, DS4, Ollama, custom) really accepts, and the «Esito» of the live check on a free GPU (2026-10-22); plan: [`superpowers/plans/2026-10-20-model-params.md`](superpowers/plans/2026-10-20-model-params.md); sources: [`…-model-params-backends.md`](superpowers/specs/2026-10-20-model-params-backends.md) (what each server accepts) and [`…-model-params-call-sites.md`](superpowers/specs/2026-10-20-model-params-call-sites.md) (every model call and its budget)
- [`superpowers/specs/2026-10-13-graph-f7-agent-uses-graph-design.md`](superpowers/specs/2026-10-13-graph-f7-agent-uses-graph-design.md) — the code map the agent reads (`code_map`, the brief); its switches moved to the profiles on 2026-10-22 (note under D11)

## I want the big picture, or BrainiacPlus on a Mac

- [`paper/2026-11-09-brainiacplus-technical-paper.md`](paper/2026-11-09-brainiacplus-technical-paper.md) — technical paper (Italian, 2026-11-09): the technologies in use layer by layer, the missing vector database, candidate additions in priority order
- [`../macos/docs/2026-11-07-macos-port-design.md`](../macos/docs/2026-11-07-macos-port-design.md) — macOS port design (proposal): what changes per system, the risks; plan for phases 1-2: [`../macos/docs/2026-11-07-macos-port-plan.md`](../macos/docs/2026-11-07-macos-port-plan.md). The runner in `macos/` is written but has never been compiled or run (no Mac)

## Implementation notes (short technical references)

- [`AUTOMATION_TEMPLATE_PREFILL.md`](AUTOMATION_TEMPLATE_PREFILL.md) — starting from a template: the gallery and the editor pre-fill the automation, which is then created from the editor
- [`SETTINGS_PERSISTENCE.md`](SETTINGS_PERSISTENCE.md) — where settings are stored

---

## Layout

```
docs/
├── README.md              ← you are here
├── architecture/          ← system design
├── setup/                 ← user-facing setup & quick starts
└── *.md                   ← short implementation notes
```

For dev-workflow conventions and Claude Code rules see [`.claude/CLAUDE.md`](../.claude/CLAUDE.md).
For multi-agent dev routing see [`.github/agents/README.md`](../.github/agents/README.md).
