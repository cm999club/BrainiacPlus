# BrainiacPlus — Org-chart aziendale degli agenti

> Questo file è la **fonte unica** dell'org-chart (`.claude/CLAUDE.md`,
> sezione «Mappa», rimanda qui): come è organizzata la "azienda di agenti" che sviluppa e
> manda in funzione BrainiacPlus, quali skill usa ogni reparto, come si
> invoca, e come si attivano i reparti ancora pianificati.

```
                          ┌─────────────────────────┐
                          │   CEO / Orchestratore    │
                          │  (sessione claude-code)  │
                          │  capisce · delega ·      │
                          │  integra · verifica QA   │
                          └────────────┬─────────────┘
        ┌───────────────┬──────────────┼──────────────┬───────────────┐
        ▼               ▼              ▼              ▼               ▼
 ┌────────────┐  ┌────────────┐  ┌───────────┐  ┌───────────┐  ┌───────────┐
 │Engineering │  │  Design    │  │ Marketing │  │  Finance  │  │   Legal   │
 │   🟢       │  │   🟢       │  │   🟡      │  │   🟡      │  │   🟡      │
 └────────────┘  └────────────┘  └───────────┘  └───────────┘  └───────────┘
                            ┌───────────┐  ┌────────────────┐
                            │  Social   │  │ Small Business │
                            │   🟡      │  │   🟡           │
                            └───────────┘  └────────────────┘
```

Legenda: 🟢 attivo (skill installate) · 🟡 pianificato (install on-demand, vedi «Attivare un reparto» qui sotto).

---

## CEO / Orchestratore

La sessione principale `claude-code`. **Non fa il lavoro di reparto in prima
persona**: capisce la richiesta, sceglie il reparto giusto, delega, poi
integra i risultati e passa il gate QA («Gate di qualità»). Strumenti di delega:

- **`Agent` tool** con `subagent_type` — lavoro parallelo o isolato (worktree).
- **`Skill`** — invoca la competenza (es. `superpowers:brainstorming`).
- **Pipeline `karimo`** (`/karimo:plan` → `/karimo:run` → `/karimo:merge`) —
  PRD multi-task con più agenti coordinati.

Regole sempre attive: micro-change, chiedi-prima sulle ambiguità, gate QA (vedi `.claude/CLAUDE.md`, «Convenzioni» e «Gate di qualità»).

---

## 🟢 Engineering (Developers)

**Ruolo**: progettare, scrivere, rivedere e spedire il codice (Flutter + Go + AI).

**Skill installate**
- `superpowers` — brainstorming, test-driven-development, subagent-driven-development,
  systematic-debugging, requesting/receiving-code-review, verification-before-completion,
  writing-plans, using-git-worktrees.
- `skill-creator` — creare/migliorare skill.
- `mcp-server-dev` — progettare/costruire server MCP.
- `agent-sdk-dev` — sviluppare con il Claude Agent SDK (utile per gli agenti in-app).
- `context7` — documentazione aggiornata, versione-specifica, delle librerie.
- `graphify` — knowledge graph del codice (`graphify query|path|explain`).
- `chrome-devtools-mcp` + `agent-browser` — webapp/UI testing e automazione browser.

**Domain agent** (`.github/agents/*.agent.md`, la squadra del reparto):
`core`, `backend`, `ai_assistant`, `dashboard`, `terminal`, `packages`,
`automation`, `settings`, `file_manager`, `onboarding`, `activity`, `testing`,
più `orchestrator`. I path di ciascun dominio sono nel suo `.agent.md`; file
locked e sicurezza in `.claude/CLAUDE.md`, sezione «Sicurezza e file locked».

**Come si invoca**: per un task di codice, il CEO sceglie il domain agent,
apre worktree se serve isolamento, micro-change, gate QA.

---

## 🟢 Design (Designers)

**Ruolo**: UI/UX, design system, artefatti visivi, dashboard.

**Skill installate**
- `frontend-design` — interfacce distintive, direzione estetica, tipografia.
- `artifact-design` — fondamentali di design per artifact.
- `dataviz` — grafici, plot, dashboard coerenti (light/dark).
- `project-artifact` — status page "viva" dei workstream (overview, criteri di
  successo, sequenza, stato).

**Design system del progetto**: glassmorphism in `lib/core/theme/`
(`GlassCard`, `AppColors`, `AppIcons`/Lucide). Ogni UI nuova lo usa («Convenzioni»).

**Come si invoca**: prima di costruire UI, il CEO invoca `frontend-design` per
la direzione, poi Engineering implementa con il design system.

---

## 🟡 Reparti pianificati (install on-demand)

Attivazione = installare skill di terze parti → **governance**: fonti
ufficiali preferite; repo terzi solo dopo review e conferma umana. Install:
`claude plugin install <name>@<marketplace>` (scope user, `~/.claude`).

| Reparto | Ruolo | Fonte | Rischio |
|---|---|---|---|
| **Marketing** | Copywriting, SEO, lead magnet, landing (45 skill) | repo terzo `coreyhaines31/marketingskills` | ⚠️ non verificato → review prima |
| **Social Media** | Post, Reels, thumbnail, calendario (17 skill) | repo terzo `charlie947/social-media-skills` | ⚠️ non verificato → review prima |
| **Finance** | Bilanci, riconciliazioni, audit (8 skill) | `claude.com/plugins/finance` | ✅ ufficiale |
| **Small Business** | Cash flow, payroll, fatturazione (31 skill) | `claude.com/plugins/small-business` | ✅ ufficiale |
| **Legal** | Review contratti, NDA, compliance (9 skill) | `claude.com/plugins/legal` | ✅ ufficiale |

Quando attivi un reparto: installalo, aggiungi le sue skill **qui** (questo
file è la fonte unica) e cambia lo stato 🟡→🟢.

---

## Follow-up noti (non ancora installati)

- **Claude-Mem** (`thedotmack/claude-mem`) — memoria persistente per Dev. Repo
  terzo → review prima di installare. (Nota: esiste già `memory/` di sessione.)
- **Brand Guidelines** (`anthropics/skills`) — brand ufficiale Anthropic; poco
  rilevante per l'identità glassmorphism di BrainiacPlus, opzionale.
- **webapp-testing** (`anthropics/skills`) — già coperto da `chrome-devtools-mcp`
  + `agent-browser`.
