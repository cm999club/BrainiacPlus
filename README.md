<p align="center">
  <img src="docs/readme/img/hero.png" alt="BrainiacPlus: your personal AI, on your own computer. It doesn't just answer, it does the work." width="100%">
</p>

<p align="center">
  <b>Your personal assistant that works on your own computer:</b> local AI, agents
  that carry out tasks, your projects, and your phone linked to the PC.
</p>

<p align="center">
  <a href="https://flutter.dev"><img src="https://img.shields.io/badge/Flutter-3.50-7D44F1?style=for-the-badge&logo=flutter&logoColor=white&labelColor=140A2E" alt="Flutter 3.50"></a>
  <a href="https://dart.dev"><img src="https://img.shields.io/badge/Dart-3.14-E040FB?style=for-the-badge&logo=dart&logoColor=white&labelColor=140A2E" alt="Dart 3.14"></a>
  <a href="https://go.dev"><img src="https://img.shields.io/badge/Go-1.27%2B-3B5BFF?style=for-the-badge&logo=go&logoColor=white&labelColor=140A2E" alt="Go 1.27+"></a>
  <img src="https://img.shields.io/badge/Linux-today-FF7A1A?style=for-the-badge&logo=linux&logoColor=white&labelColor=140A2E" alt="Linux today">
  <img src="https://img.shields.io/badge/Android-coming-F2604F?style=for-the-badge&logo=android&logoColor=white&labelColor=140A2E" alt="Android app coming">
</p>

Linux is the main platform (the desktop app); Android is the "phone" face of
the same app; the iPhone app, also called BrainiacPlus, lives in `mobile/brainiacplus_ios/`.
Both phone apps use the id `com.cm999club.brainiacplus`.
Version and build come from `version:` in `pubspec.yaml` and show in
**Settings → System → About the app**.

---

## What it does

<p align="center"><img src="docs/readme/img/features.png" alt="What it does: Dashboard, Projects, Agent, Artefatti, Local AI, Images, ArtCraft apps, Browser, WhatsApp, Automations, Claude over MCP, Local services, Voice, Phones, Workspace V.3D, Control Center" width="100%"></p>

<details>
<summary><b>Every area in detail</b></summary>

| Area | What you get |
|---|---|
| **Dashboard** | A widget board (Ctrl+Shift+P to edit) with your projects, live CPU / memory / GPU / disk, and detail pages per machine part |
| **Projects** | New project wizard (Ctrl+N) for many stacks and "creative" projects, project kit and identity, git history with branches and "try this version", environment variables (with GitHub secrets and an encrypted `.env.age` copy) |
| **Agent** | Chat and an agent that **runs** tasks, with a Chat · Plan · Agent mode remembered per conversation: tools, MCP servers, skills, subagents, a serial background queue, threads with their own git worktree and "review and merge", attached folders (read, and write folder by folder when you turn on the pencil), questions and confirmations as chat cards |
| **Answers** | Formatted answers (headings, lists, tables, code) and **Artefatti**: documents, code and pages the model writes open as a card and in a side panel |
| **Local AI** | Engine presets: Ollama, DwarfStar (DS4), Qwen via llama.cpp, or a custom OpenAI-compatible endpoint, with failover; per-use model profiles; optional cloud engines per project with your own API key and a monthly cap |
| **Images** | ComfyUI engine card (start, stop, free VRAM, models, suggestions, trial runs) and image reading in chat |
| **Phones** | Device link over TLS with QR pairing: the phone is a microphone, chats with the PC, creates creative projects, sends files to a project's `inbox/`, and can mirror its screen in the settings |
| **Voice** | Ctrl+M anywhere: transcription with Handy (whisper.cpp as fallback), screen commands, dictation into chat; approvals are never spoken |
| **ArtCraft apps** | Creative apps linked per project (from the ArtCraft Launcher), with their MCP tools in the agent's runs |
| **Browser** | The agent drives a real Chrome (your everyday one or a dedicated profile) through Playwright MCP or Chrome DevTools MCP |
| **Automations** | Scheduled automations with a clear gate (area on × autonomy) and run history |
| **Workspace V.3D** | An alternative 3D room with the Core in the middle and your subagents at their desks |
| **Connections** | GitHub (via `gh` and the BrainiacPlus GitHub App), gateway clients for Claude Code / Claude Desktop, MCP servers page |
| **Control Center** | Tray menu with live rows (machine · agents · engine) and a quick panel (Linux); on GNOME 46–50 an optional Shell extension (`tool/install_gnome_extension.sh`) opens it from its own top-bar icon |

Also: terminal, file manager and package management (apt / snap / flatpak on
Linux), knowledge and code graphs, "Deepen" research with sources and
NotebookLM.

</details>

## Settings at a glance

Six tabs: **Engine · Agent · Tools · Voice · Phones · System**.

- **Engine**: AI engines and their models (GPU detection, VRAM fit),
  routing/failover, model parameters, image engine.
- **Tools**: MCP servers page (status, trust, tools per server), browser.
- **Phones**: linked phones, pairing QR, screen, "get the app".
- **System**: appearance (power saving, **text size**, Inter font),
  notifications, autostart, live machine card and diagnostics, the tour,
  **language** (Italian, English, Spanish, Brazilian Portuguese, Simplified
  Chinese, or follow the system) and **About the app** (version, build,
  system, links, open source licenses, "copy details" for a bug report).

---

## Quick start

### Prerequisites
- Flutter 3.50 / Dart 3.14 ([install](https://docs.flutter.dev/get-started/install/linux))
- Go ≥ 1.27, for a release build (the gateway is built into the bundle;
  Debug and Profile warn and run without it)
- A local engine for AI features, for example Ollama
  (`curl -fsSL https://ollama.com/install.sh | sh`)

### Run

```bash
flutter pub get
flutter run -d linux                 # dev loop with hot reload
flutter run -d linux --flavor dev    # same, in build/linux/x64/dev/: leaves the installed bundle alone
```

---

## Architecture

<p align="center"><img src="docs/readme/img/architecture.png" alt="Architecture: the Flutter app talks to the Go gateway (127.0.0.1:9466) over stdio JSON-RPC, MCP clients such as Claude Code and Claude Desktop connect to the gateway, phones link over pinned TLS on port 9465, and local engines and services (Ollama, DwarfStar, llama.cpp, ComfyUI, SearXNG, OpenWA, n8n) answer on loopback only" width="100%"></p>

- AI endpoints are **loopback only** by design; cloud engines are opt-in per
  project with the key in that project's `.env`.
- The agent's `run` commands execute in a **bubblewrap sandbox**: token
  folders, credentials and session sockets are hidden, `~/.brainiac` is
  read-only inside.
- Every git command the app launches goes through **SafeGit**.

Full diagram: [`docs/architecture/SYSTEM_ARCHITECTURE.md`](docs/architecture/SYSTEM_ARCHITECTURE.md)

## How the agent works

<p align="center"><img src="docs/readme/img/agent-loop.png" alt="How the agent works: goals, local model, tools, results, reviewer, repeated until done" width="100%"></p>

The agent is a loop, not a special kind of thinking: it sends the
conversation and the tool list to the local model, the model answers in text
or asks for tools (read and edit files, `run` in the sandbox, search, browser,
MCP…), the app runs them and sends back the results, and it repeats until the
model calls `done` or reaches the step limit
(`lib/features/ai_assistant/services/agentic_runner.dart`).

Around the loop:
- **Goals up front and a reviewer at the end**: in unattended runs the request
  becomes a short list of goals, and before `done` a second, skeptical call
  checks the changed files against them (`done_reviewer.dart`).
- **Run ledger**: long runs keep a compact record of the steps instead of
  dropping old ones (`run_ledger.dart`).
- **Team**: a background task can be split by a planner into subtasks for the
  project's subagents, run one at a time because the GPU handles one
  inference at a time (`team_orchestrator.dart`, `background_agent_queue.dart`).
- **Guards**: risky commands, publishing and MCP servers ask for confirmation
  in a chat card; nothing can lift a deterministic block.
- **Evals**: `tool/agent_eval.dart` runs a small task battery on your GPU to
  measure changes to the agent.

---

## Project layout

```
brainiac_plus/
├── lib/
│   ├── core/          # shared services, theme, l10n, gateway, git, sandbox, graphs, window
│   ├── features/      # one folder per domain:
│   │                  #   activity, ai_assistant, automation, connections, craft_apps,
│   │                  #   dashboard, devices, file_manager, onboarding, packages,
│   │                  #   phone, settings, terminal, voice, workspace3d
│   ├── l10n/          # ARB files (Italian source + en, es, pt, zh) and generated code
│   └── routes/
├── gateway/           # Go gateway (MCP edge, loopback only)
├── mobile/            # iPhone companion app (SwiftUI)
├── test/              # mirrors lib/
├── tool/              # Dart CLI tools (recipe smoke tests, benches, .mcpb build)
├── docs/              # specs, plans, guides (index: docs/README.md)
└── android/  linux/   # platform runners
```

---

## Tech stack

- **App**: Flutter 3.50 · Dart 3.14 · Riverpod · Material widgets from
  `material_ui` · glass design system with Lucide icons · Inter
- **Rendering on Linux**: Impeller on OpenGL ES
- **Localization**: gen-l10n, five languages
- **Gateway**: Go, MCP Streamable HTTP with the official SDK
- **AI**: OpenAI-compatible `/v1` client with native tool calling, for every
  local engine and the cloud bridge

---

## Common commands

```bash
dart format lib test && flutter analyze && flutter test   # quality gates
./gateway/gate.sh                                         # Go: gofmt, vet, test -race, govulncheck
flutter gen-l10n                                          # after editing lib/l10n/*.arb
flutter build linux --release
flutter build apk
```

---

## Documentation

- [Documentation index](docs/README.md)
- [Example projects](examples/README.md): five made-up projects (a game, a restaurant site, a neighbourhood association, a video studio, a data lab), each with its identity and sample chats
- [Setup → Quick Start](docs/setup/QUICK_START.md)
- [Architecture overview](docs/architecture/SYSTEM_ARCHITECTURE.md)
- [GPU / ROCm optimization](docs/GPU_OPTIMIZATION.md)
- [AI agents (multi-agent dev workflow)](.github/agents/README.md)
- [Claude Code instructions](.claude/CLAUDE.md)

---

## Security

<p align="center"><img src="docs/readme/img/privacy.png" alt="Privacy by design: loopback only, sandboxed commands, SafeGit, secrets scrubbed" width="100%"></p>

- **Never commit `.env`**: it's in `.gitignore`.
- Rotate any token / secret if accidentally pushed.
- Issues: please email rather than open a public ticket.

---

## License

Open source, sotto [Apache License 2.0](LICENSE) — © 2026 Giuseppe Genna, Cotton Mouth 999 Club (cm999club). Puoi usare, modificare e ridistribuire BrainiacPlus, anche in prodotti tuoi, citando il titolare e indicando cosa hai cambiato; nome e logo BrainiacPlus restano del titolare ([NOTICE](NOTICE)). Componenti di terzi in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Open source under the [Apache License 2.0](LICENSE). You may use, modify and redistribute BrainiacPlus, also in your own products, keeping the copyright notice and stating your changes; the BrainiacPlus name and logo stay with the owner ([NOTICE](NOTICE)).
