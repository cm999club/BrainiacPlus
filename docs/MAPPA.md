# Mappa dei documenti

Ogni file `.md` del repository, in un posto solo, con il suo titolo e il
gruppo a cui appartiene. Per orientarsi:

- **Come lavorare qui**: [`.claude/CLAUDE.md`](../.claude/CLAUDE.md) (regole e
  fatti che il codice non dice, uguali ovunque; quelle di ogni area in
  `.claude/rules/`) e [`docs/README.md`](README.md) (da dove
  partire secondo cosa vuoi fare).
- **Com'è fatto il codice di una cartella**: la sua guida, vedi
  [GUIDE_DEL_CODICE.md](GUIDE_DEL_CODICE.md).
- **Perché il codice è così**: le spec in `docs/superpowers/specs/` (design) e
  i piani in `docs/superpowers/plans/`. Il pallino ● segna quelle ancora
  citate come riferimento; le altre sono storia, e un percorso che nominano
  può non esserci più.

Il catalogo qui sotto si rigenera con `dart run tool/docs_map.dart --write`;
`dart run tool/docs_map.dart` controlla che sia aggiornato e che le guide
del codice nominino ogni file della loro cartella.

<!-- BEGIN catalogo: generato da tool/docs_map.dart, non modificare a mano -->

## Catalogo (369 documenti)

### Istruzioni e indici (9)

| Documento | Titolo |
|---|---|
| [`.claude/CLAUDE.md`](../.claude/CLAUDE.md) | BrainiacPlus |
| [`CLAUDE.md`](../CLAUDE.md) | BrainiacPlus |
| [`CONTRIBUTING.md`](../CONTRIBUTING.md) | Contribuire a BrainiacPlus |
| [`README.md`](../README.md) | — |
| [`TASKS.md`](../TASKS.md) | BrainiacPlus — Backlog |
| [`THIRD_PARTY_NOTICES.md`](../THIRD_PARTY_NOTICES.md) | Componenti di terzi · Third-party components |
| [`docs/GUIDE_DEL_CODICE.md`](GUIDE_DEL_CODICE.md) | Guide del codice: una per cartella, non una per file |
| [`docs/MAPPA.md`](MAPPA.md) | Mappa dei documenti |
| [`docs/README.md`](README.md) | BrainiacPlus — Documentation |

### Regole per area (33)

Claude Code le carica quando legge un file della loro area; le elenca la «Mappa» di `.claude/CLAUDE.md`.

| Documento | Titolo |
|---|---|
| [`.claude/rules/aggiornamenti.md`](../.claude/rules/aggiornamenti.md) | Aggiornamenti dell'app |
| [`.claude/rules/ai-assistant.md`](../.claude/rules/ai-assistant.md) | AI assistant |
| [`.claude/rules/automazioni.md`](../.claude/rules/automazioni.md) | Automazioni |
| [`.claude/rules/browser.md`](../.claude/rules/browser.md) | Browser |
| [`.claude/rules/connessioni.md`](../.claude/rules/connessioni.md) | Connessioni |
| [`.claude/rules/console.md`](../.claude/rules/console.md) | Console dei progetti |
| [`.claude/rules/consumi.md`](../.claude/rules/consumi.md) | Consumi e risparmio |
| [`.claude/rules/core-sullo-schermo.md`](../.claude/rules/core-sullo-schermo.md) | Core sullo schermo e mani |
| [`.claude/rules/craft-apps.md`](../.claude/rules/craft-apps.md) | App ArtCraft di un progetto |
| [`.claude/rules/cronologia.md`](../.claude/rules/cronologia.md) | Cronologia del progetto |
| [`.claude/rules/database.md`](../.claude/rules/database.md) | Database del progetto |
| [`.claude/rules/finestra-e-desktop.md`](../.claude/rules/finestra-e-desktop.md) | Finestra, barra dell'app, centro di controllo, estensione GNOME |
| [`.claude/rules/flutter-ui.md`](../.claude/rules/flutter-ui.md) | Flutter 3.50 e Material |
| [`.claude/rules/gateway.md`](../.claude/rules/gateway.md) | Gateway |
| [`.claude/rules/github.md`](../.claude/rules/github.md) | Git, GitHub, GitLab, SafeGit e variabili |
| [`.claude/rules/grafi.md`](../.claude/rules/grafi.md) | Grafi |
| [`.claude/rules/heretic.md`](../.claude/rules/heretic.md) | Heretic |
| [`.claude/rules/immagini-web.md`](../.claude/rules/immagini-web.md) | Immagini dal web |
| [`.claude/rules/immagini.md`](../.claude/rules/immagini.md) | Immagini |
| [`.claude/rules/kit-progetto.md`](../.claude/rules/kit-progetto.md) | Kit del progetto e brand |
| [`.claude/rules/lingue.md`](../.claude/rules/lingue.md) | Lingue |
| [`.claude/rules/lophius.md`](../.claude/rules/lophius.md) | Lophius |
| [`.claude/rules/motori-ai.md`](../.claude/rules/motori-ai.md) | Motori AI locali |
| [`.claude/rules/motori-cloud.md`](../.claude/rules/motori-cloud.md) | Motori cloud |
| [`.claude/rules/nuovo-progetto.md`](../.claude/rules/nuovo-progetto.md) | Nuovo progetto |
| [`.claude/rules/parametri-modello.md`](../.claude/rules/parametri-modello.md) | Parametri del modello |
| [`.claude/rules/plancia.md`](../.claude/rules/plancia.md) | Plancia a widget e pagine della macchina |
| [`.claude/rules/ricerca.md`](../.claude/rules/ricerca.md) | Approfondisci e ricerca web |
| [`.claude/rules/run-sandbox.md`](../.claude/rules/run-sandbox.md) | Sandbox dei comandi (`run`) |
| [`.claude/rules/segreti-in-uscita.md`](../.claude/rules/segreti-in-uscita.md) | Segreti e testo in uscita |
| [`.claude/rules/telefoni.md`](../.claude/rules/telefoni.md) | Telefoni |
| [`.claude/rules/voce.md`](../.claude/rules/voce.md) | Voce ovunque |
| [`.claude/rules/workspace3d.md`](../.claude/rules/workspace3d.md) | Workspace V.3D |

### Guide del codice (5)

Una per cartella, con la riga di ogni file: vedi [GUIDE_DEL_CODICE.md](GUIDE_DEL_CODICE.md).

| Documento | Titolo |
|---|---|
| [`docs/readme/README.md`](readme/README.md) | Guida: grafiche del README |
| [`gateway/README.md`](../gateway/README.md) | Guida: `gateway/` (Go) |
| [`lib/features/automation/README.md`](../lib/features/automation/README.md) | Guida: `lib/features/automation/` — Automazioni |
| [`lib/features/devices/README.md`](../lib/features/devices/README.md) | Guida: `lib/features/devices/` — i telefoni, visti dal PC |
| [`lib/features/workspace3d/README.md`](../lib/features/workspace3d/README.md) | Guida: `lib/features/workspace3d/` — Workspace V.3D |

### Agenti di dominio e reparti (`.github/`) (21)

Le istruzioni dei domain agent e l'organigramma dei reparti; `UpdateRecords/` è la loro storia.

| Documento | Titolo |
|---|---|
| [`.github/agents/AI_VISION.md`](../.github/agents/AI_VISION.md) | 🤖 BrainiacPlus AI Vision - Self-Modifying System |
| [`.github/agents/DEPARTMENTS.md`](../.github/agents/DEPARTMENTS.md) | BrainiacPlus — Org-chart aziendale degli agenti |
| [`.github/agents/EXAMPLE_USAGE.md`](../.github/agents/EXAMPLE_USAGE.md) | 📖 Esempio Pratico: Sistema Multi-Agente |
| [`.github/agents/README.md`](../.github/agents/README.md) | 🤖 BrainiacPlus - Multi-Agent System |
| [`.github/agents/UpdateRecords/2026-03-07_MULTI_AGENT_V2.md`](../.github/agents/UpdateRecords/2026-03-07_MULTI_AGENT_V2.md) | 🔄 Multi-Agent System v2.0 - Update Record |
| [`.github/agents/activity.agent.md`](../.github/agents/activity.agent.md) | 🕐 Activity Agent |
| [`.github/agents/ai_assistant.agent.md`](../.github/agents/ai_assistant.agent.md) | AI Assistant Agent |
| [`.github/agents/automation.agent.md`](../.github/agents/automation.agent.md) | ⚡ Automation Agent |
| [`.github/agents/backend.agent.md`](../.github/agents/backend.agent.md) | 🔧 Backend Agent |
| [`.github/agents/core.agent.md`](../.github/agents/core.agent.md) | ⚙️ Core Agent |
| [`.github/agents/dashboard.agent.md`](../.github/agents/dashboard.agent.md) | 📊 Dashboard Agent |
| [`.github/agents/docs.agent.md`](../.github/agents/docs.agent.md) | 📚 Docs Agent |
| [`.github/agents/file_manager.agent.md`](../.github/agents/file_manager.agent.md) | 📂 File Manager Agent |
| [`.github/agents/ollama_integration.agent.md`](../.github/agents/ollama_integration.agent.md) | 🔧 Ollama Integration Agent |
| [`.github/agents/onboarding.agent.md`](../.github/agents/onboarding.agent.md) | 🎯 Onboarding Agent |
| [`.github/agents/orchestrator.agent.md`](../.github/agents/orchestrator.agent.md) | 🎯 Orchestrator Agent |
| [`.github/agents/packages.agent.md`](../.github/agents/packages.agent.md) | 📦 Packages Agent |
| [`.github/agents/settings.agent.md`](../.github/agents/settings.agent.md) | ⚙️ Settings Agent |
| [`.github/agents/terminal.agent.md`](../.github/agents/terminal.agent.md) | 🖥️ Terminal Agent |
| [`.github/agents/testing.agent.md`](../.github/agents/testing.agent.md) | 🧪 Testing Agent |
| [`.github/copilot-instructions.md`](../.github/copilot-instructions.md) | BrainiacPlus Copilot Instructions |

### Altri README di cartella (16)

| Documento | Titolo |
|---|---|
| [`assets/images/brainiac/README.md`](../assets/images/brainiac/README.md) | Brainiac («lei») |
| [`docs/analisi/2026-12-03-brainiacplus/README.md`](analisi/2026-12-03-brainiacplus/README.md) | Analisi completa di BrainiacPlus (3 dicembre 2026) |
| [`docs/observability/README.md`](observability/README.md) | Osservabilità — export Prometheus + OTLP delle run agent |
| [`examples/README.md`](../examples/README.md) | Progetti d'esempio |
| [`examples/ferro-studio/README.md`](../examples/ferro-studio/README.md) | Ferro Studio |
| [`examples/lumen-bistro/README.md`](../examples/lumen-bistro/README.md) | Lumen Bistrò |
| [`examples/meteolab/README.md`](../examples/meteolab/README.md) | MeteoLab |
| [`examples/rete7/README.md`](../examples/rete7/README.md) | Rete7 |
| [`examples/verde-urbano/README.md`](../examples/verde-urbano/README.md) | Verde Urbano |
| [`lib/features/ai_assistant/README.md`](../lib/features/ai_assistant/README.md) | AI Assistant |
| [`linux/assets/README.md`](../linux/assets/README.md) | icon.png |
| [`mobile/brainiacplus_ios/README.md`](../mobile/brainiacplus_ios/README.md) | BrainiacPlus per iPhone e iPad |
| [`relay/README.md`](../relay/README.md) | Il tuo punto d'incontro su Cloudflare |
| [`scripts/README.md`](../scripts/README.md) | scripts/ |
| [`test/README.md`](../test/README.md) | Tests |
| [`tool/packaging/linux/README.md`](../tool/packaging/linux/README.md) | Pacchetti Linux |

### Documentazione d'uso e architettura (24)

| Documento | Titolo |
|---|---|
| [`docs/AUTOMATION_TEMPLATE_PREFILL.md`](AUTOMATION_TEMPLATE_PREFILL.md) | Partire da un modello |
| [`docs/DASHBOARD_GUIDE.md`](DASHBOARD_GUIDE.md) | BrainiacPlus Terminal Dashboard — Glassmorphism Edition |
| [`docs/DIPENDENZE.md`](DIPENDENZE.md) | Le dipendenze di BrainiacPlus, sistema per sistema |
| [`docs/GPU_OPTIMIZATION.md`](GPU_OPTIMIZATION.md) | GPU Optimization Guide — Radeon AI PRO R9700 |
| [`docs/SETTINGS_PERSISTENCE.md`](SETTINGS_PERSISTENCE.md) | Settings Persistence |
| [`docs/architecture/AI_ASSISTANT_INTEGRATION.md`](architecture/AI_ASSISTANT_INTEGRATION.md) | AI Assistant Integration |
| [`docs/architecture/FACEBOOK_AUTOMATION_README.md`](architecture/FACEBOOK_AUTOMATION_README.md) | 🧠 BrainiacPlus - Sistema Automazioni Facebook |
| [`docs/architecture/INSTAGRAM_AUTOMATION_GUIDE.md`](architecture/INSTAGRAM_AUTOMATION_GUIDE.md) | 📱 Instagram Content Automation - Complete Guide |
| [`docs/architecture/METRICS_REFACTOR.md`](architecture/METRICS_REFACTOR.md) | System Architecture - Optimization Details |
| [`docs/architecture/SYSTEM_ARCHITECTURE.md`](architecture/SYSTEM_ARCHITECTURE.md) | 🏗️ Architettura del Sistema BrainiacPlus |
| [`docs/architecture/adr/0001-backend-consolidation-supabase.md`](architecture/adr/0001-backend-consolidation-supabase.md) | ADR-0001: Ruolo del backend per BrainiacPlus (Go, Supabase, o niente) |
| [`docs/dev-loop/LOOP_ENGINEERING.md`](dev-loop/LOOP_ENGINEERING.md) | Loop Engineering — loop autonomo di sviluppo per BrainiacPlus |
| [`docs/mcp-server.md`](mcp-server.md) | Server MCP di BrainiacPlus |
| [`docs/paper/2026-11-09-brainiacplus-technical-paper.md`](paper/2026-11-09-brainiacplus-technical-paper.md) | BrainiacPlus: architettura di un assistente personale *local-first* con agente AI esecutivo |
| [`docs/readme/source/logos/FONTI.md`](readme/source/logos/FONTI.md) | Loghi aggiunti solo per le grafiche del README |
| [`docs/releases/v2.3.0.md`](releases/v2.3.0.md) | — |
| [`docs/setup/FACEBOOK_TOKEN_GUIDE.md`](setup/FACEBOOK_TOKEN_GUIDE.md) | 🔐 Guida: Come Ottenere un Token Facebook Valido |
| [`docs/setup/INSTAGRAM_CLI_SETUP.md`](setup/INSTAGRAM_CLI_SETUP.md) | Instagram CLI Setup |
| [`docs/setup/INSTAGRAM_QUICK_START.md`](setup/INSTAGRAM_QUICK_START.md) | 📸 INSTAGRAM - Quick Start |
| [`docs/setup/INSTAGRAM_SETUP_GUIDE.md`](setup/INSTAGRAM_SETUP_GUIDE.md) | 📱 Guida Completa di Configurazione Instagram per BrainiacPlus |
| [`docs/setup/INSTALLATION_GUIDE.md`](setup/INSTALLATION_GUIDE.md) | 🛠️ Guida di Installazione Completa |
| [`docs/setup/QUICK_START.md`](setup/QUICK_START.md) | ⚡ Quick Start - 5 Minuti |
| [`docs/testing/TEST_GUIDE.md`](testing/TEST_GUIDE.md) | BrainiacPlus — Guida di test & catalogo verifiche |
| [`docs/ui-commands.md`](ui-commands.md) | Guidare l'interfaccia dal di fuori |

## Spec (design) per area (150)

● = citato in `.claude/` o in `docs/README.md` (riferimento vivo); senza pallino = storico: dice perché il codice è così, non com'è oggi.

### Workspace V.3D (6)

| | Data | Documento | Titolo |
|---|---|---|---|
|  | 2026-10-09 | [`project-workspace-design.md`](superpowers/specs/2026-10-09-project-workspace-design.md) | Spazio di lavoro del progetto — design |
| ● | 2026-11-11 | [`workspace-3d-design.md`](superpowers/specs/2026-11-11-workspace-3d-design.md) | Workspace V.3D — design |
| ● | 2026-11-12 | [`workspace-office-design.md`](superpowers/specs/2026-11-12-workspace-office-design.md) | Ufficio V.3D: design |
|  | 2026-11-12 | [`workspace-v3d-competitors.md`](superpowers/specs/2026-11-12-workspace-v3d-competitors.md) | Workspace V.3D: i concorrenti, come ottimizzano, e le scelte su delega |
|  | 2026-11-13 | [`workspace-environment-materials-design.md`](superpowers/specs/2026-11-13-workspace-environment-materials-design.md) | Ambiente, sfondo e materiali della stanza — design |
| ● | 2026-12-20 | [`google-workspace-design.md`](superpowers/specs/2026-12-20-google-workspace-design.md) | Google nell'app (2026-12-20) |

### Telefoni e collegamento (7)

| | Data | Documento | Titolo |
|---|---|---|---|
|  | 2026-09-13 | [`vox-voice-chat-loop-design.md`](superpowers/specs/2026-09-13-vox-voice-chat-loop-design.md) | VOX — il loop voce→chat→risposta diventa visibile e vero |
| ● | 2026-10-25 | [`device-link-tls-design.md`](superpowers/specs/2026-10-25-device-link-tls-design.md) | S1 — Il collegamento dei telefoni cifrato anche sulla rete di casa |
| ● | 2026-10-25 | [`device-link-v2-design.md`](superpowers/specs/2026-10-25-device-link-v2-design.md) | M1 — Device link v2: voce da Android e iPhone, onboarding del dispositivo |
| ● | 2026-10-25 | [`mobile-roadmap-design.md`](superpowers/specs/2026-10-25-mobile-roadmap-design.md) | Mobile — piano di sviluppo per le altre configurazioni dell'app |
| ● | 2026-10-26 | [`phone-projects-chats-design.md`](superpowers/specs/2026-10-26-phone-projects-chats-design.md) | M2 — Progetti e chat del PC sul telefono |
| ● | 2026-11-05 | [`device-target-design.md`](superpowers/specs/2026-11-05-device-target-design.md) | Selettore del dispositivo — PC o telefono come bersaglio |
| ● | 2026-12-08 | [`device-relay-cloudflare-design.md`](superpowers/specs/2026-12-08-device-relay-cloudflare-design.md) | Telefoni senza Tailscale: punto d'incontro su Cloudflare |

### Gateway, MCP e sicurezza (13)

| | Data | Documento | Titolo |
|---|---|---|---|
|  | 2026-08-20 | [`mcp-client-design.md`](superpowers/specs/2026-08-20-mcp-client-design.md) | Client MCP — design |
|  | 2026-11-03 | [`mcp-script-design.md`](superpowers/specs/2026-11-03-mcp-script-design.md) | Script MCP (programmatic tool calling in locale) — design |
| ● | 2026-11-05 | [`github-link-design.md`](superpowers/specs/2026-11-05-github-link-design.md) | Collegamento GitHub — design |
| ● | 2026-11-22 | [`go-gateway-design.md`](superpowers/specs/2026-11-22-go-gateway-design.md) | Gateway Go di BrainiacPlus — design |
|  | 2026-11-22 | [`go-integration-research.md`](superpowers/specs/2026-11-22-go-integration-research.md) | Go in BrainiacPlus — ricerca e proposta |
| ● | 2026-11-23 | [`env-github-design.md`](superpowers/specs/2026-11-23-env-github-design.md) | Variabili del `.env` su GitHub, e una copia cifrata nel repo — design |
| ● | 2026-11-24 | [`github-app-design.md`](superpowers/specs/2026-11-24-github-app-design.md) | GitHub App «BrainiacPlus» — design |
| ● | 2026-12-07 | [`blender-sculta-mcp-design.md`](superpowers/specs/2026-12-07-blender-sculta-mcp-design.md) | Blender e Sculta come server MCP — design |
|  | 2026-12-08 | [`mcp-catalog-remote-design.md`](superpowers/specs/2026-12-08-mcp-catalog-remote-design.md) | Catalogo MCP e server remoti — design |
| ● | 2026-12-09 | [`app-control-mcp-design.md`](superpowers/specs/2026-12-09-app-control-mcp-design.md) | Guidare BrainiacPlus da Claude via MCP — design |
| ● | 2026-12-14 | [`mcp-library-design.md`](superpowers/specs/2026-12-14-mcp-library-design.md) | Libreria MCP e Libreria skill (2026-12-14) |
| ● | 2026-12-29 | [`mcp-add-dialog-design.md`](superpowers/specs/2026-12-29-mcp-add-dialog-design.md) | La finestra «Aggiungi server MCP» |
| ● | 2026-12-29 | [`obscura-mcp-design.md`](superpowers/specs/2026-12-29-obscura-mcp-design.md) | Obscura fra i server MCP pronti |

### Browser e web (15)

| | Data | Documento | Titolo |
|---|---|---|---|
| ● | 2026-11-18 | [`browser-integrato-design.md`](superpowers/specs/2026-11-18-browser-integrato-design.md) | Browser integrato — design |
|  | 2026-11-21 | [`browser-lettura-compatta-design.md`](superpowers/specs/2026-11-21-browser-lettura-compatta-design.md) | Lettura compatta delle pagine — design |
|  | 2026-11-22 | [`browser-misura-ripetibile-design.md`](superpowers/specs/2026-11-22-browser-misura-ripetibile-design.md) | Misura ripetibile dei motori del browser — design |
|  | 2026-11-22 | [`browser-motori-riserva-design.md`](superpowers/specs/2026-11-22-browser-motori-riserva-design.md) | Motori del browser con riserva — design |
|  | 2026-11-22 | [`browser-profili-paralleli-design.md`](superpowers/specs/2026-11-22-browser-profili-paralleli-design.md) | Profili e più Chrome insieme — design |
|  | 2026-11-23 | [`browser-lettura-isolate-design.md`](superpowers/specs/2026-11-23-browser-lettura-isolate-design.md) | Lettura del browser fuori dall'isolate dell'interfaccia (design) |
|  | 2026-11-23 | [`browser-scheda-titolo-enorme-design.md`](superpowers/specs/2026-11-23-browser-scheda-titolo-enorme-design.md) | Browser: la scheda col titolo enorme, chiusa con una card (2026-11-23) |
| ● | 2026-12-04 | [`app-webview-design.md`](superpowers/specs/2026-12-04-app-webview-design.md) | La finestra web di BrainiacPlus (webview dell'agente) |
| ● | 2026-12-05 | [`browser-beside-chat-design.md`](superpowers/specs/2026-12-05-browser-beside-chat-design.md) | Il browser accanto alla chat |
| ● | 2026-12-06 | [`chrome-logins-design.md`](superpowers/specs/2026-12-06-chrome-logins-design.md) | Importare gli accessi da Chrome nella finestra |
| ● | 2026-12-10 | [`whatsapp-personale-design.md`](superpowers/specs/2026-12-10-whatsapp-personale-design.md) | WhatsApp personale in BrainiacPlus, con OpenWA — design |
| ● | 2026-12-14 | [`seo-tools-design.md`](superpowers/specs/2026-12-14-seo-tools-design.md) | Strumenti SEO in BrainiacPlus (2026-12-14) |
| ● | 2026-12-15 | [`local-services-hub-design.md`](superpowers/specs/2026-12-15-local-services-hub-design.md) | Servizi locali dentro l'app — design |
| ● | 2026-12-27 | [`browser-handoff-design.md`](superpowers/specs/2026-12-27-browser-handoff-design.md) | Passaggio di controllo del browser (2026-12-27) |
| ● | 2026-12-30 | [`browser-own-chrome-design.md`](superpowers/specs/2026-12-30-browser-own-chrome-design.md) | Il browser è il Chrome della persona (2026-12-30) |

### Grafi e osservabilità (10)

| | Data | Documento | Titolo |
|---|---|---|---|
|  | 2026-07-23 | [`run-observability-design.md`](superpowers/specs/2026-07-23-run-observability-design.md) | Agent Run Observability v1 — Design |
|  | 2026-08-24 | [`prometheus-export-design.md`](superpowers/specs/2026-08-24-prometheus-export-design.md) | Export Prometheus delle metriche agent — design (osservabilità fase 2) |
|  | 2026-08-25 | [`otlp-export-design.md`](superpowers/specs/2026-08-25-otlp-export-design.md) | Export OTLP delle run agent verso openlit — design (osservabilità fase 3) |
|  | 2026-10-09 | [`cost-ledger-design.md`](superpowers/specs/2026-10-09-cost-ledger-design.md) | Registro consumi e risparmio — design |
|  | 2026-10-10 | [`graph-observability-design.md`](superpowers/specs/2026-10-10-graph-observability-design.md) | BrainiacPlus — Grafo unificato con Obsidian, graphify, Prometheus e Grafana |
| ● | 2026-10-11 | [`graph-f3-obsidian-design.md`](superpowers/specs/2026-10-11-graph-f3-obsidian-design.md) | F3 — Il grafo come in Obsidian: pannello, vicinato, cartelle |
|  | 2026-10-12 | [`graph-f4-runs-meet-code-design.md`](superpowers/specs/2026-10-12-graph-f4-runs-meet-code-design.md) | F4 — Le esecuzioni incontrano il codice |
| ● | 2026-10-13 | [`graph-f7-agent-uses-graph-design.md`](superpowers/specs/2026-10-13-graph-f7-agent-uses-graph-design.md) | F7 — L'agente usa il grafo |
|  | 2026-10-18 | [`graph-f6-obsidian-vault-design.md`](superpowers/specs/2026-10-18-graph-f6-obsidian-vault-design.md) | F6 — La memoria diventa un vault Obsidian |
| ● | 2026-10-20 | [`live-telemetry-design.md`](superpowers/specs/2026-10-20-live-telemetry-design.md) | Telemetria dal vivo — tok/s, card del compito e ragionamento sopra la barra |

### Automazioni (2)

| | Data | Documento | Titolo |
|---|---|---|---|
| ● | 2026-11-03 | [`automations-redesign-design.md`](superpowers/specs/2026-11-03-automations-redesign-design.md) | Automazioni — redesign |
| ● | 2026-12-30 | [`automation-kit-design.md`](superpowers/specs/2026-12-30-automation-kit-design.md) | Strumenti e skill di un'automazione |

### Motori AI e modelli (23)

| | Data | Documento | Titolo |
|---|---|---|---|
|  | 2026-07-20 | [`ai-settings-redesign-design.md`](superpowers/specs/2026-07-20-ai-settings-redesign-design.md) | AI Settings Tab — Redesign + DS4 runtime control |
|  | 2026-07-24 | [`model-management-design.md`](superpowers/specs/2026-07-24-model-management-design.md) | Model Management v1 — Design |
|  | 2026-07-24 | [`settings-ai-models-design.md`](superpowers/specs/2026-07-24-settings-ai-models-design.md) | Settings → AI Models v2 — Design |
|  | 2026-08-18 | [`per-agent-models-design.md`](superpowers/specs/2026-08-18-per-agent-models-design.md) | Per-agent models — design |
|  | 2026-08-19 | [`native-tool-calling-design.md`](superpowers/specs/2026-08-19-native-tool-calling-design.md) | Tool calling nativo — design |
| ● | 2026-10-12 | [`ai-engines-routing-design.md`](superpowers/specs/2026-10-12-ai-engines-routing-design.md) | AI settings: engines that explain themselves, and the routing view |
| ● | 2026-10-20 | [`model-params-backends.md`](superpowers/specs/2026-10-20-model-params-backends.md) | Parametri per richiesta: cosa accetta ciascun backend |
| ● | 2026-10-20 | [`model-params-call-sites.md`](superpowers/specs/2026-10-20-model-params-call-sites.md) | Model call sites, budgets and the Settings → AI map |
| ● | 2026-10-20 | [`model-params-design.md`](superpowers/specs/2026-10-20-model-params-design.md) | Parametri del modello — design |
|  | 2026-11-01 | [`qwen-automode-baseline-report.md`](superpowers/specs/2026-11-01-qwen-automode-baseline-report.md) | Qwen automode baseline — 2026-11-01 |
| ● | 2026-11-20 | [`cloud-engine-keys-design.md`](superpowers/specs/2026-11-20-cloud-engine-keys-design.md) | Motori cloud con chiave API, per progetto — design |
| ● | 2026-11-20 | [`ds4-model-choice-design.md`](superpowers/specs/2026-11-20-ds4-model-choice-design.md) | Scelta del modello di DS4 — design |
| ● | 2026-11-20 | [`engine-service-logos-design.md`](superpowers/specs/2026-11-20-engine-service-logos-design.md) | Loghi ufficiali dei servizi sui motori — design |
| ● | 2026-11-20 | [`images-settings-design.md`](superpowers/specs/2026-11-20-images-settings-design.md) | Immagini: leggerle e crearle, nelle Impostazioni e in chat — design |
| ● | 2026-11-20 | [`model-logos-everywhere-design.md`](superpowers/specs/2026-11-20-model-logos-everywhere-design.md) | Loghi ufficiali dei modelli in tutta l'app — design |
| ● | 2026-11-20 | [`qwen-gguf-choice-design.md`](superpowers/specs/2026-11-20-qwen-gguf-choice-design.md) | Scelta del GGUF di Qwen — design |
| ● | 2026-11-21 | [`engine-deck-design.md`](superpowers/specs/2026-11-21-engine-deck-design.md) | Pagina Motore: la card grande è il motore che guardi — design |
| ● | 2026-11-23 | [`engine-panel-api-key-design.md`](superpowers/specs/2026-11-23-engine-panel-api-key-design.md) | La chiave API nel pannello «Motore AI» — design breve |
| ● | 2026-11-23 | [`image-engine-deck-design.md`](superpowers/specs/2026-11-23-image-engine-deck-design.md) | Motore delle immagini: ComfyUI nella scheda Motore — design |
| ● | 2026-12-05 | [`heretic-design.md`](superpowers/specs/2026-12-05-heretic-design.md) | Heretic in BrainiacPlus — design |
| ● | 2026-12-22 | [`lophius-design.md`](superpowers/specs/2026-12-22-lophius-design.md) | Lophius in BrainiacPlus — design |
| ● | 2026-12-26 | [`web-images-design.md`](superpowers/specs/2026-12-26-web-images-design.md) | Immagini dal web nei progetti (2026-12-26) |
| ● | 2026-12-28 | [`engines-two-steps-design.md`](superpowers/specs/2026-12-28-engines-two-steps-design.md) | I motori in due passi: prima il motore, poi il modello |

### Impostazioni e finestra (5)

| | Data | Documento | Titolo |
|---|---|---|---|
|  | 2026-09-10 | [`linux-tray-close-confirmation-design.md`](superpowers/specs/2026-09-10-linux-tray-close-confirmation-design.md) | Tray icon Linux + conferma di chiusura — design |
|  | 2026-09-13 | [`onboarding-tour-design.md`](superpowers/specs/2026-09-13-onboarding-tour-design.md) | Onboarding «tour + controlli reali» — design |
| ● | 2026-11-06 | [`app-title-bar-design.md`](superpowers/specs/2026-11-06-app-title-bar-design.md) | Barra del titolo dell'app |
|  | 2026-11-15 | [`flutter-3-50-opportunities.md`](superpowers/specs/2026-11-15-flutter-3-50-opportunities.md) | Cosa sblocca Flutter 3.50 per BrainiacPlus |
| ● | 2026-11-19 | [`settings-ia-design.md`](superpowers/specs/2026-11-19-settings-ia-design.md) | Impostazioni: nuova architettura (macro-categorie, sottocategorie, pagine dedicate) |

### Chat, agente e thread (25)

| | Data | Documento | Titolo |
|---|---|---|---|
|  | 2026-07-20 | [`background-agents-design.md`](superpowers/specs/2026-07-20-background-agents-design.md) | Background Agents — Design (v1) |
|  | 2026-07-20 | [`project-rules-design.md`](superpowers/specs/2026-07-20-project-rules-design.md) | Project Rules — Design (v1) |
|  | 2026-07-23 | [`background-agents-design.md`](superpowers/specs/2026-07-23-background-agents-design.md) | Background Agents v1 — Design |
|  | 2026-07-23 | [`team-orchestration-design.md`](superpowers/specs/2026-07-23-team-orchestration-design.md) | Multi-Agent Orchestration v1 ("Team Runs") — Design |
|  | 2026-08-24 | [`multi-chat-design.md`](superpowers/specs/2026-08-24-multi-chat-design.md) | Multi-chat per progetto — design |
|  | 2026-08-25 | [`jarvis-dashboard-design.md`](superpowers/specs/2026-08-25-jarvis-dashboard-design.md) | Dashboard Jarvis — direzione di design e v1 |
|  | 2026-08-25 | [`project-memory-skills-design.md`](superpowers/specs/2026-08-25-project-memory-skills-design.md) | Memory e Skills per progetto — design |
|  | 2026-08-25 | [`remember-tool-design.md`](superpowers/specs/2026-08-25-remember-tool-design.md) | Tool `remember` — design (memory di progetto attiva) |
| ● | 2026-08-26 | [`voice-input-design.md`](superpowers/specs/2026-08-26-voice-input-design.md) | Input vocale v1 — design (shipped) |
|  | 2026-09-30 | [`agentos-gap-analysis.md`](superpowers/specs/2026-09-30-agentos-gap-analysis.md) | BrainiacPlus vs other agent systems — gap analysis (2026-09-30) |
|  | 2026-10-09 | [`chat-scope-design.md`](superpowers/specs/2026-10-09-chat-scope-design.md) | Chat libera o di progetto — design |
| ● | 2026-10-13 | [`craft-suite-design.md`](superpowers/specs/2026-10-13-craft-suite-design.md) | Crafting Apps suite in BrainiacPlus — design |
| ● | 2026-10-13 | [`research-sources-design.md`](superpowers/specs/2026-10-13-research-sources-design.md) | Ricerca e fonti per il contesto di progetto — design |
|  | 2026-10-20 | [`project-subagents-design.md`](superpowers/specs/2026-10-20-project-subagents-design.md) | Sottoagenti del progetto — design |
| ● | 2026-11-05 | [`craft-projects-chat-design.md`](superpowers/specs/2026-11-05-craft-projects-chat-design.md) | ArtCraft projects, interactive chat, skills — design |
| ● | 2026-12-02 | [`project-threads-design.md`](superpowers/specs/2026-12-02-project-threads-design.md) | Progetti con coordinatore e thread — design |
| ● | 2026-12-03 | [`chat-artifacts-design.md`](superpowers/specs/2026-12-03-chat-artifacts-design.md) | Artefatti e risposte formattate in chat |
| ● | 2026-12-03 | [`chat-attached-folders-design.md`](superpowers/specs/2026-12-03-chat-attached-folders-design.md) | Cartelle allegate alla chat (2026-12-03) |
| ● | 2026-12-04 | [`brand-voice-design.md`](superpowers/specs/2026-12-04-brand-voice-design.md) | Voce del brand nell'app (Bram + voce locale) |
| ● | 2026-12-05 | [`chat-neon-glass-file-panel-design.md`](superpowers/specs/2026-12-05-chat-neon-glass-file-panel-design.md) | Chat «neon vetro» e pannello dei file flottante |
| ● | 2026-12-05 | [`ide-editor-chat-views-design.md`](superpowers/specs/2026-12-05-ide-editor-chat-views-design.md) | Editor da IDE, viste della chat, ricerca, disposizione — design |
|  | 2026-12-08 | [`chat-bars-undo-design.md`](superpowers/specs/2026-12-08-chat-bars-undo-design.md) | Chat: barre, menu ⋯ del progetto, Ctrl+Z (2026-12-08) |
| ● | 2026-12-17 | [`background-team-design.md`](superpowers/specs/2026-12-17-background-team-design.md) | Agenti in background come squadra del progetto |
| ● | 2026-12-26 | [`agents-in-conversations-design.md`](superpowers/specs/2026-12-26-agents-in-conversations-design.md) | Agenti in background tra le conversazioni |
| ● | 2026-12-28 | [`agents-in-other-programs-design.md`](superpowers/specs/2026-12-28-agents-in-other-programs-design.md) | Vedere cosa fanno gli agenti negli altri programmi |

### Progetti e plancia (20)

| | Data | Documento | Titolo |
|---|---|---|---|
| ● | 2026-08-26 | [`polyglot-projects-design.md`](superpowers/specs/2026-08-26-polyglot-projects-design.md) | Progetti poliglotti — design (v1 shipped) |
|  | 2026-09-22 | [`shell-plancia-design.md`](superpowers/specs/2026-09-22-shell-plancia-design.md) | Il guscio della plancia — design |
|  | 2026-10-09 | [`embedded-emulator-design.md`](superpowers/specs/2026-10-09-embedded-emulator-design.md) | Emulatore Android integrato — design |
| ● | 2026-10-09 | [`new-project-v2-design.md`](superpowers/specs/2026-10-09-new-project-v2-design.md) | Nuovo progetto v2: the merged design |
|  | 2026-10-10 | [`projects-by-architecture-design.md`](superpowers/specs/2026-10-10-projects-by-architecture-design.md) | Progetti per architettura |
| ● | 2026-10-18 | [`project-kit-design.md`](superpowers/specs/2026-10-18-project-kit-design.md) | Kit del progetto — design |
| ● | 2026-10-18 | [`wizard-rust-toolchains-design.md`](superpowers/specs/2026-10-18-wizard-rust-toolchains-design.md) | Wizard «Nuovo progetto»: Rust, toolchain installabili, UX — design |
| ● | 2026-10-22 | [`machine-pages-design.md`](superpowers/specs/2026-10-22-machine-pages-design.md) | Le pagine della macchina — design |
| ● | 2026-10-26 | [`dashboard-board-design.md`](superpowers/specs/2026-10-26-dashboard-board-design.md) | Plancia a widget — design |
| ● | 2026-11-10 | [`project-history-design.md`](superpowers/specs/2026-11-10-project-history-design.md) | Cronologia del progetto: versioni, rami, diff e AI locale |
| ● | 2026-11-15 | [`project-tabs-brand-hub-design.md`](superpowers/specs/2026-11-15-project-tabs-brand-hub-design.md) | Schede di progetto, dialog comuni e hub del brand — design |
|  | 2026-12-16 | [`project-layout-custom-panels-design.md`](superpowers/specs/2026-12-16-project-layout-custom-panels-design.md) | Schermata del progetto su misura — design |
| ● | 2026-12-25 | [`new-project-outcomes-design.md`](superpowers/specs/2026-12-25-new-project-outcomes-design.md) | Nuovo progetto: scegli cosa creare, due domande, parti |
| ● | 2026-12-26 | [`project-database-design.md`](superpowers/specs/2026-12-26-project-database-design.md) | Database del progetto: Supabase sul computer e nel cloud |
| ● | 2026-12-26 | [`project-squad-design.md`](superpowers/specs/2026-12-26-project-squad-design.md) | Ogni progetto nasce con la sua squadra |
| ● | 2026-12-27 | [`dashboard-canvas-design.md`](superpowers/specs/2026-12-27-dashboard-canvas-design.md) | Personalizza plancia: widget liberi e pannelli propri |
| ● | 2026-12-27 | [`project-console-design.md`](superpowers/specs/2026-12-27-project-console-design.md) | Console dei progetti (2026-12-27) |
| ● | 2026-12-28 | [`brand-page-design.md`](superpowers/specs/2026-12-28-brand-page-design.md) | La pagina Brand, sul computer e sui telefoni |
| ● | 2026-12-28 | [`kit-lens-design.md`](superpowers/specs/2026-12-28-kit-lens-design.md) | Il Kit con la Lente |
| ● | 2026-12-28 | [`kit-panels-glass-design.md`](superpowers/specs/2026-12-28-kit-panels-glass-design.md) | Le schede del Kit in vetro |

### Altro (25)

| | Data | Documento | Titolo |
|---|---|---|---|
| ● | 2026-12-16 | [`core-companion-design.md`](superpowers/specs/2026-12-16-core-companion-design.md) | Il Core sullo schermo e le mani sul PC |
| ● | 2026-12-17 | [`plus-assistants-design.md`](superpowers/specs/2026-12-17-plus-assistants-design.md) | Assistenti Plus — dieci sottoagenti di coding, uno per linguaggio |
| ● | 2026-12-21 | [`beta-channel-design.md`](superpowers/specs/2026-12-21-beta-channel-design.md) | Canale beta degli aggiornamenti |
| ● | 2026-12-21 | [`generation-priority-design.md`](superpowers/specs/2026-12-21-generation-priority-design.md) | Una generazione per volta sulla scheda video (2026-12-21) |
| ● | 2026-12-22 | [`echo-dot-design.md`](superpowers/specs/2026-12-22-echo-dot-design.md) | Vecchi Echo Dot nell'app (2026-12-22) |
| ● | 2026-12-22 | [`main-news-design.md`](superpowers/specs/2026-12-22-main-news-design.md) | Novità del main nel dialogo di chiusura |
| ● | 2026-12-23 | [`usage-savings-redesign-design.md`](superpowers/specs/2026-12-23-usage-savings-redesign-design.md) | Consumi e risparmio, pagina nuova — design |
| ● | 2026-12-24 | [`external-tools-design.md`](superpowers/specs/2026-12-24-external-tools-design.md) | Strumenti esterni: versioni e aggiornamenti |
| ● | 2026-12-24 | [`personal-expenses-design.md`](superpowers/specs/2026-12-24-personal-expenses-design.md) | Le mie spese — design |
| ● | 2026-12-24 | [`sculta-3d-flow-design.md`](superpowers/specs/2026-12-24-sculta-3d-flow-design.md) | Il flusso 3D: Sculta per la forma, Blender per il resto |
| ● | 2026-12-26 | [`core-screen-look-design.md`](superpowers/specs/2026-12-26-core-screen-look-design.md) | Il Core sullo schermo ha il volto dell'app |
| ● | 2026-12-26 | [`google-section-redesign-design.md`](superpowers/specs/2026-12-26-google-section-redesign-design.md) | La sezione Google e i box dei risultati (2026-12-26) |
| ● | 2026-12-27 | [`android-tester-updates-design.md`](superpowers/specs/2026-12-27-android-tester-updates-design.md) | Aggiornamenti dell'app Android per i tester |
| ● | 2026-12-27 | [`save-version-design.md`](superpowers/specs/2026-12-27-save-version-design.md) | «Salva versione»: file, messaggio, GitHub |
| ● | 2026-12-28 | [`dependencies-design.md`](superpowers/specs/2026-12-28-dependencies-design.md) | Le dipendenze, sistema per sistema |
| ● | 2026-12-28 | [`first-run-services-design.md`](superpowers/specs/2026-12-28-first-run-services-design.md) | I servizi dal primo avvio |
| ● | 2026-12-28 | [`instagram-publishing-design.md`](superpowers/specs/2026-12-28-instagram-publishing-design.md) | Pubblicare su Instagram dall'app (2026-12-28) |
| ● | 2026-12-28 | [`mac-signing-design.md`](superpowers/specs/2026-12-28-mac-signing-design.md) | App per Mac firmata e controllata da Apple |
| ● | 2026-12-28 | [`notebooklm-google-api-design.md`](superpowers/specs/2026-12-28-notebooklm-google-api-design.md) | NotebookLM con l'API di Google (2026-12-28) |
| ● | 2026-12-29 | [`barra-unica-design.md`](superpowers/specs/2026-12-29-barra-unica-design.md) | Una barra sola: Isola e Binario |
| ● | 2026-12-29 | [`git-connections-design.md`](superpowers/specs/2026-12-29-git-connections-design.md) | Git, GitHub e GitLab in Connessioni |
| ● | 2026-12-29 | [`one-core-design.md`](superpowers/specs/2026-12-29-one-core-design.md) | Un Core solo, sempre sullo schermo |
|  | 2026-12-30 | [`background-connector-approvals-design.md`](superpowers/specs/2026-12-30-background-connector-approvals-design.md) | I lavori in background e le loro autorizzazioni |
| ● | 2026-12-30 | [`blood-stack-design.md`](superpowers/specs/2026-12-30-blood-stack-design.md) | Blood fra i nuovi progetti (sperimentale) |
| ● | 2026-12-30 | [`cinematic-scroll-design.md`](superpowers/specs/2026-12-30-cinematic-scroll-design.md) | Cinematic scroll nei siti e nelle app web |

## Piani per area (73)

● = citato in `.claude/` o in `docs/README.md` (riferimento vivo); senza pallino = storico: dice perché il codice è così, non com'è oggi.

### Workspace V.3D (9)

| | Data | Documento | Titolo |
|---|---|---|---|
|  | 2026-11-11 | [`workspace-3d-m1.md`](superpowers/plans/2026-11-11-workspace-3d-m1.md) | Workspace V.3D — M1 Implementation Plan |
|  | 2026-11-12 | [`workspace-3d-m2-m4.md`](superpowers/plans/2026-11-12-workspace-3d-m2-m4.md) | Workspace V.3D — M2 (modifica a mano) + M4 (import .glb) Implementation Plan |
|  | 2026-11-12 | [`workspace-office-o1.md`](superpowers/plans/2026-11-12-workspace-office-o1.md) | Ufficio V.3D — O1 Implementation Plan |
|  | 2026-11-12 | [`workspace-office-o4-o6-o7.md`](superpowers/plans/2026-11-12-workspace-office-o4-o6-o7.md) | Ufficio V.3D — O4 · O6 · O7 Implementation Plan |
|  | 2026-11-12 | [`workspace-ux-ugc.md`](superpowers/plans/2026-11-12-workspace-ux-ugc.md) | Workspace V.3D — UX e creazioni personali, implementation plan |
|  | 2026-11-12 | [`workspace-v3d-competitor-round.md`](superpowers/plans/2026-11-12-workspace-v3d-competitor-round.md) | Workspace V.3D — il giro dei concorrenti, implementation plan |
|  | 2026-11-13 | [`workspace-dialogs.md`](superpowers/plans/2026-11-13-workspace-dialogs.md) | Workspace V.3D — i dialoghi della stanza e dell'ufficio, poi la presenza fuori dalla stanza: implementation plan |
|  | 2026-11-13 | [`workspace-environment-materials.md`](superpowers/plans/2026-11-13-workspace-environment-materials.md) | Workspace V.3D — ambiente, sfondo e materiali della stanza: implementation plan |
|  | 2026-11-13 | [`workspace-office-o2-follow.md`](superpowers/plans/2026-11-13-workspace-office-o2-follow.md) | Ufficio V.3D — domande come card, linea del tempo, viste della stanza: implementation plan |

### Telefoni e collegamento (9)

| | Data | Documento | Titolo |
|---|---|---|---|
|  | 2026-09-13 | [`vox-a-sentito-visibile.md`](superpowers/plans/2026-09-13-vox-a-sentito-visibile.md) | VOX-A — Il sentito è visibile e inviabile |
|  | 2026-09-13 | [`vox-b-sessioni-vocali.md`](superpowers/plans/2026-09-13-vox-b-sessioni-vocali.md) | VOX-B — Ogni conversazione vocale è una sessione vera e visibile |
| ● | 2026-10-25 | [`device-link-v2.md`](superpowers/plans/2026-10-25-device-link-v2.md) | Device link v2 Implementation Plan |
| ● | 2026-10-26 | [`phone-projects-chats.md`](superpowers/plans/2026-10-26-phone-projects-chats.md) | M2 — Progetti e chat sul telefono: Implementation Plan |
|  | 2026-11-15 | [`mobile-app-dev.md`](superpowers/plans/2026-11-15-mobile-app-dev.md) | Mobile — piano di sviluppo (Android «telefono» + iPhone BrainiacMic) |
|  | 2026-11-16 | [`phone-chats-skills-questions.md`](superpowers/plans/2026-11-16-phone-chats-skills-questions.md) | Telefono: chat, skill, domande, identità di progetto — piano (2026-11-16) |
|  | 2026-11-21 | [`phone-m4-machine.md`](superpowers/plans/2026-11-21-phone-m4-machine.md) | Telefono M4 — uno sguardo alla macchina (2026-11-21) |
|  | 2026-11-21 | [`phone-project-engine.md`](superpowers/plans/2026-11-21-phone-project-engine.md) | Telefono — il motore del progetto nella sua lista chat (2026-11-21) |
| ● | 2026-11-30 | [`store-testing.md`](superpowers/plans/2026-11-30-store-testing.md) | App in test su Google Play e App Store Connect (TestFlight) |

### Gateway, MCP e sicurezza (9)

| | Data | Documento | Titolo |
|---|---|---|---|
|  | 2026-10-13 | [`craft-suite-c-mcp.md`](superpowers/plans/2026-10-13-craft-suite-c-mcp.md) | Crafting Apps — C: MCP servers of the suite — Implementation Plan |
| ● | 2026-11-22 | [`go-gateway-social.md`](superpowers/plans/2026-11-22-go-gateway-social.md) | Gateway Go, parte B: Instagram e Facebook — piano |
| ● | 2026-11-22 | [`go-gateway.md`](superpowers/plans/2026-11-22-go-gateway.md) | Gateway Go, parte A: fondamenta, spike, scheletro, MCP e ponte — piano |
|  | 2026-11-23 | [`env-encrypted-copy.md`](superpowers/plans/2026-11-23-env-encrypted-copy.md) | Copia cifrata del `.env` nel repo (parte B) Implementation Plan |
|  | 2026-11-23 | [`env-github-secrets.md`](superpowers/plans/2026-11-23-env-github-secrets.md) | Variabili del `.env` su GitHub (parte A) Implementation Plan |
|  | 2026-11-23 | [`gateway-review-fixes.md`](superpowers/plans/2026-11-23-gateway-review-fixes.md) | Gateway Go, parte A: correzioni dalla revisione di DEV B+ — piano |
|  | 2026-11-24 | [`gateway-review-fixes-2.md`](superpowers/plans/2026-11-24-gateway-review-fixes-2.md) | Gateway Go: correzioni dalla revisione dopo il merge (2026-11-24) — piano |
|  | 2026-11-24 | [`gateway-review-fixes-3.md`](superpowers/plans/2026-11-24-gateway-review-fixes-3.md) | Gateway e filtri dei segreti: terzo giro di correzioni (2026-11-24) — piano |
|  | 2026-11-24 | [`run-sandbox-credentials.md`](superpowers/plans/2026-11-24-run-sandbox-credentials.md) | Sandbox di `run` su main, senza credenziali di pubblicazione (2026-11-24) — piano |

### Browser e web (2)

| | Data | Documento | Titolo |
|---|---|---|---|
|  | 2026-11-22 | [`browser-lettura-compatta.md`](superpowers/plans/2026-11-22-browser-lettura-compatta.md) | Lettura compatta delle pagine — piano di implementazione |
|  | 2026-11-23 | [`browser-lettura-isolate.md`](superpowers/plans/2026-11-23-browser-lettura-isolate.md) | Lettura del browser fuori dall'isolate dell'interfaccia — piano di implementazione |

### Grafi e osservabilità (3)

| | Data | Documento | Titolo |
|---|---|---|---|
|  | 2026-07-23 | [`run-observability.md`](superpowers/plans/2026-07-23-run-observability.md) | Agent Run Observability v1 Implementation Plan |
|  | 2026-08-24 | [`prometheus-export.md`](superpowers/plans/2026-08-24-prometheus-export.md) | Prometheus Export Implementation Plan |
|  | 2026-10-20 | [`live-telemetry.md`](superpowers/plans/2026-10-20-live-telemetry.md) | Telemetria dal vivo — Implementation Plan |

### Automazioni (1)

| | Data | Documento | Titolo |
|---|---|---|---|
| ● | 2026-11-03 | [`automations-redesign.md`](superpowers/plans/2026-11-03-automations-redesign.md) | Automazioni redesign — piano di lavoro |

### Motori AI e modelli (14)

| | Data | Documento | Titolo |
|---|---|---|---|
|  | 2026-07-24 | [`model-management.md`](superpowers/plans/2026-07-24-model-management.md) | Model Management v1 Implementation Plan |
|  | 2026-07-24 | [`settings-ai-models.md`](superpowers/plans/2026-07-24-settings-ai-models.md) | Settings → AI Models v2 Implementation Plan |
|  | 2026-08-18 | [`per-agent-models.md`](superpowers/plans/2026-08-18-per-agent-models.md) | Per-agent models — piano di implementazione |
|  | 2026-08-19 | [`native-tool-calling.md`](superpowers/plans/2026-08-19-native-tool-calling.md) | Tool calling nativo — piano di implementazione |
| ● | 2026-10-20 | [`model-params.md`](superpowers/plans/2026-10-20-model-params.md) | Parametri del modello — piano |
|  | 2026-11-20 | [`ds4-model-choice.md`](superpowers/plans/2026-11-20-ds4-model-choice.md) | Scelta del modello di DS4 — piano |
|  | 2026-11-20 | [`engine-service-logos.md`](superpowers/plans/2026-11-20-engine-service-logos.md) | Engine service logos: final design plan (2026-11-20) |
|  | 2026-11-20 | [`images-settings.md`](superpowers/plans/2026-11-20-images-settings.md) | Images phases 1-3: final build plan (2026-11-20) |
|  | 2026-11-20 | [`model-logos-everywhere.md`](superpowers/plans/2026-11-20-model-logos-everywhere.md) | Loghi ufficiali dei modelli in tutta l'app — piano |
|  | 2026-11-20 | [`qwen-gguf-choice.md`](superpowers/plans/2026-11-20-qwen-gguf-choice.md) | Scelta del GGUF di Qwen — piano |
|  | 2026-11-21 | [`cloud-engine-keys.md`](superpowers/plans/2026-11-21-cloud-engine-keys.md) | Motori cloud con chiave API, per progetto — piano |
|  | 2026-11-21 | [`engine-deck.md`](superpowers/plans/2026-11-21-engine-deck.md) | Engine deck Implementation Plan |
|  | 2026-11-23 | [`engine-panel-api-key.md`](superpowers/plans/2026-11-23-engine-panel-api-key.md) | La chiave API nel pannello «Motore AI» — piano |
|  | 2026-11-23 | [`image-engine-deck.md`](superpowers/plans/2026-11-23-image-engine-deck.md) | Image Engine Deck Implementation Plan |

### Impostazioni e finestra (4)

| | Data | Documento | Titolo |
|---|---|---|---|
|  | 2026-09-10 | [`linux-tray-close-confirmation.md`](superpowers/plans/2026-09-10-linux-tray-close-confirmation.md) | Tray icon Linux + conferma di chiusura — Implementation Plan |
|  | 2026-09-13 | [`onboarding-tour.md`](superpowers/plans/2026-09-13-onboarding-tour.md) | Onboarding tour — piano |
|  | 2026-11-06 | [`app-title-bar.md`](superpowers/plans/2026-11-06-app-title-bar.md) | Piano — barra del titolo dell'app |
| ● | 2026-11-19 | [`settings-ia.md`](superpowers/plans/2026-11-19-settings-ia.md) | Impostazioni, nuova architettura: piano |

### Chat, agente e thread (14)

| | Data | Documento | Titolo |
|---|---|---|---|
|  | 2026-07-23 | [`background-agents.md`](superpowers/plans/2026-07-23-background-agents.md) | Background Agents v1 Implementation Plan |
|  | 2026-07-23 | [`team-orchestration.md`](superpowers/plans/2026-07-23-team-orchestration.md) | Multi-Agent Orchestration v1 ("Team Runs") Implementation Plan |
|  | 2026-08-24 | [`multi-chat.md`](superpowers/plans/2026-08-24-multi-chat.md) | Multi-chat Implementation Plan |
|  | 2026-08-25 | [`project-memory-skills.md`](superpowers/plans/2026-08-25-project-memory-skills.md) | Project Memory & Skills Implementation Plan |
|  | 2026-10-13 | [`craft-suite-a-launch.md`](superpowers/plans/2026-10-13-craft-suite-a-launch.md) | Crafting Apps — A: catalogue and launch — Implementation Plan |
|  | 2026-10-13 | [`craft-suite-b-updates.md`](superpowers/plans/2026-10-13-craft-suite-b-updates.md) | Crafting Apps — B: release check and verified updates — Implementation Plan |
|  | 2026-10-13 | [`research-sources.md`](superpowers/plans/2026-10-13-research-sources.md) | Ricerca e fonti per il contesto di progetto — Implementation Plan |
| ● | 2026-11-05 | [`chat-ask-cards.md`](superpowers/plans/2026-11-05-chat-ask-cards.md) | Chat ask cards Implementation Plan |
| ● | 2026-11-05 | [`craft-project-category.md`](superpowers/plans/2026-11-05-craft-project-category.md) | «Progetto creativo» category Implementation Plan |
| ● | 2026-11-05 | [`craft-project-link.md`](superpowers/plans/2026-11-05-craft-project-link.md) | Craft project link Implementation Plan |
| ● | 2026-11-05 | [`craft-voice-commands.md`](superpowers/plans/2026-11-05-craft-voice-commands.md) | Craft voice commands Implementation Plan |
| ● | 2026-11-05 | [`skills-invocation.md`](superpowers/plans/2026-11-05-skills-invocation.md) | Skills invocation Implementation Plan |
| ● | 2026-11-07 | [`voice-everywhere-handy.md`](superpowers/plans/2026-11-07-voice-everywhere-handy.md) | Voice everywhere with Handy (P5 v2) Implementation Plan |
|  | 2026-11-15 | [`artcraft-launcher-sync.md`](superpowers/plans/2026-11-15-artcraft-launcher-sync.md) | ArtCraft: the Launcher is the source of truth — plan |

### Progetti e plancia (7)

| | Data | Documento | Titolo |
|---|---|---|---|
|  | 2026-10-18 | [`project-kit.md`](superpowers/plans/2026-10-18-project-kit.md) | Kit del progetto — Implementation Plan |
|  | 2026-10-18 | [`wizard-rust-toolchains.md`](superpowers/plans/2026-10-18-wizard-rust-toolchains.md) | Wizard: Rust, installable toolchains, UX — Implementation Plan |
|  | 2026-10-26 | [`dashboard-board.md`](superpowers/plans/2026-10-26-dashboard-board.md) | Plancia a widget — Phase 1 Implementation Plan |
|  | 2026-10-27 | [`dashboard-board-phase2.md`](superpowers/plans/2026-10-27-dashboard-board-phase2.md) | Plancia a widget — Phase 2 Implementation Plan (Notizie e GitHub) |
|  | 2026-11-11 | [`project-history.md`](superpowers/plans/2026-11-11-project-history.md) | Project history (versions, branches, diff, local AI) Implementation Plan |
|  | 2026-11-15 | [`project-tabs-brand-hub.md`](superpowers/plans/2026-11-15-project-tabs-brand-hub.md) | Piano: schede di progetto, dialog comuni, hub del brand |
|  | 2026-11-16 | [`brand-management.md`](superpowers/plans/2026-11-16-brand-management.md) | Piano: gestione del brand di un progetto (hub) |

### Altro (1)

| | Data | Documento | Titolo |
|---|---|---|---|
|  | 2026-12-18 | [`windows-macos-port.md`](superpowers/plans/2026-12-18-windows-macos-port.md) | BrainiacPlus su Windows e macOS — quadro e ordine |

## Archivio e materiali

### Report notturni del dev-loop (12)

| Documento | Titolo |
|---|---|
| [`docs/dev-loop/nightly/LEARNINGS.md`](dev-loop/nightly/LEARNINGS.md) | LEARNINGS — memoria del team notturno |
| [`docs/dev-loop/nightly/report-2026-11-02.md`](dev-loop/nightly/report-2026-11-02.md) | Team notturno — report 2026-11-02 |
| [`docs/dev-loop/nightly/report-2026-11-03.md`](dev-loop/nightly/report-2026-11-03.md) | Team notturno — report 2026-11-03 |
| [`docs/dev-loop/nightly/report-2026-11-05.md`](dev-loop/nightly/report-2026-11-05.md) | Team notturno — report 2026-11-05 |
| [`docs/dev-loop/nightly/report-2026-11-06.md`](dev-loop/nightly/report-2026-11-06.md) | Team notturno — report 2026-11-06 |
| [`docs/dev-loop/nightly/report-2026-11-09.md`](dev-loop/nightly/report-2026-11-09.md) | Team notturno — report 2026-11-09 |
| [`docs/dev-loop/nightly/report-2026-11-10.md`](dev-loop/nightly/report-2026-11-10.md) | Team notturno — report 2026-11-10 |
| [`docs/dev-loop/nightly/report-2026-11-11.md`](dev-loop/nightly/report-2026-11-11.md) | Team notturno — report 2026-11-11 |
| [`docs/dev-loop/nightly/report-2026-11-12.md`](dev-loop/nightly/report-2026-11-12.md) | Team notturno — report 2026-11-12 |
| [`docs/dev-loop/nightly/report-2026-11-13.md`](dev-loop/nightly/report-2026-11-13.md) | Team notturno — report 2026-11-13 |
| [`docs/dev-loop/nightly/report-2026-11-15.md`](dev-loop/nightly/report-2026-11-15.md) | Team notturno — report 2026-11-15 |
| [`docs/dev-loop/nightly/report-2026-11-16.md`](dev-loop/nightly/report-2026-11-16.md) | Team notturno — report 2026-11-16 |

### Fixture dei test (6)

Non sono documentazione: sono dati che i test leggono.

| Documento | Titolo |
|---|---|
| [`test/fixtures/vault/obsidian/reserialised-obsidian.md`](../test/fixtures/vault/obsidian/reserialised-obsidian.md) | — |
| [`test/fixtures/vault/obsidian/reserialised-written.md`](../test/fixtures/vault/obsidian/reserialised-written.md) | — |
| [`test/fixtures/vault/obsidian/run-after-rename.md`](../test/fixtures/vault/obsidian/run-after-rename.md) | — |
| [`test/fixtures/vault/obsidian/run-written.md`](../test/fixtures/vault/obsidian/run-written.md) | — |
| [`test/fixtures/vault/obsidian/team-part-after-rename.md`](../test/fixtures/vault/obsidian/team-part-after-rename.md) | — |
| [`test/fixtures/vault/obsidian/team-part-written.md`](../test/fixtures/vault/obsidian/team-part-written.md) | — |

### Il resto (20)

| Documento | Titolo |
|---|---|
| [`.karimo/prds/001_telefono-come-microfono/PRD_telefono-come-microfono.md`](../.karimo/prds/001_telefono-come-microfono/PRD_telefono-come-microfono.md) | PRD — Il telefono come microfono di BrainiacPlus |
| [`.karimo/prds/001_telefono-come-microfono/research/findings.md`](../.karimo/prds/001_telefono-come-microfono/research/findings.md) | Ricerca — telefono come microfono |
| [`examples/ferro-studio/brief.md`](../examples/ferro-studio/brief.md) | Brief |
| [`examples/ferro-studio/chat-di-esempio/01-storyboard.md`](../examples/ferro-studio/chat-di-esempio/01-storyboard.md) | Storyboard |
| [`examples/ferro-studio/chat-di-esempio/02-thread-musica.md`](../examples/ferro-studio/chat-di-esempio/02-thread-musica.md) | Thread musica |
| [`examples/lumen-bistro/chat-di-esempio/01-chat-menu-dal-file.md`](../examples/lumen-bistro/chat-di-esempio/01-chat-menu-dal-file.md) | Chat menu dal file |
| [`examples/lumen-bistro/chat-di-esempio/02-chat-kit-identita.md`](../examples/lumen-bistro/chat-di-esempio/02-chat-kit-identita.md) | Chat kit identita |
| [`examples/lumen-bistro/menu/settimana.md`](../examples/lumen-bistro/menu/settimana.md) | Menù della settimana |
| [`examples/meteolab/chat-di-esempio/01-agente-test.md`](../examples/meteolab/chat-di-esempio/01-agente-test.md) | Agente test |
| [`examples/meteolab/chat-di-esempio/02-motore-cloud.md`](../examples/meteolab/chat-di-esempio/02-motore-cloud.md) | Motore cloud |
| [`examples/rete7/chat-di-esempio/01-agente-primo-prototipo.md`](../examples/rete7/chat-di-esempio/01-agente-primo-prototipo.md) | Agente primo prototipo |
| [`examples/rete7/chat-di-esempio/02-approfondisci-regole.md`](../examples/rete7/chat-di-esempio/02-approfondisci-regole.md) | Approfondisci regole |
| [`examples/verde-urbano/calendario.md`](../examples/verde-urbano/calendario.md) | — |
| [`examples/verde-urbano/chat-di-esempio/01-automazione-promemoria.md`](../examples/verde-urbano/chat-di-esempio/01-automazione-promemoria.md) | Automazione promemoria |
| [`examples/verde-urbano/chat-di-esempio/02-telefono-foto.md`](../examples/verde-urbano/chat-di-esempio/02-telefono-foto.md) | Telefono foto |
| [`examples/verde-urbano/newsletter/2026-12.md`](../examples/verde-urbano/newsletter/2026-12.md) | Verde Urbano · dicembre |
| [`graphify-out/GRAPH_REPORT.md`](../graphify-out/GRAPH_REPORT.md) | Graph Report - BrainiacPlus  (2026-10-12) |
| [`macos/docs/2026-11-07-macos-port-design.md`](../macos/docs/2026-11-07-macos-port-design.md) | BrainiacPlus su macOS — design |
| [`macos/docs/2026-11-07-macos-port-plan.md`](../macos/docs/2026-11-07-macos-port-plan.md) | BrainiacPlus su macOS — piano fasi 1-2 |
| [`scripts/dev_loop_prompt.md`](../scripts/dev_loop_prompt.md) | — |
<!-- END catalogo -->
