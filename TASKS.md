# BrainiacPlus — Backlog

Backlog durevole. Le priorità immediate vivono nella TodoList di sessione; qui restano
le idee e i follow-up che sopravvivono tra le sessioni.

---

## Dev-loop queue (autonomo)

Coda **vettata** del loop autonomo di sviluppo ("Loop Engineering", vedi
[`docs/dev-loop/LOOP_ENGINEERING.md`](docs/dev-loop/LOOP_ENGINEERING.md)). Il
driver cron legge **solo questa sezione** e prende il **primo** `- [ ]`; se non
ce n'è, è un no-op a costo zero. Il backlog-idee più in basso NON viene toccato
dal loop.

Stati: `- [ ]` todo (verrà preso) · `- [~]` in review (PR draft aperta) ·
`- [x]` done (mergiato) · `- [!]` blocked (serve decisione umana, il loop lo salta).
Regole del loop: un task per ciclo, micro-change, gate QA obbligatorio, solo
branch + PR **draft**, mai merge/push su main.

- [x] docs: aggiungi `CONTRIBUTING.md` — quickstart che punta a `.claude/CLAUDE.md` («Comandi» e «Gate di qualità»); nessun codice, verificabile da presenza file + link validi · (docs)
- [x] refactor: consolidare i due task scheduler `task_scheduler.dart` + `task_scheduler_service.dart` — Debito noto, decidere quale tenere e migrare i consumer · (core)
- [x] chore: rimuovere `provider` da `pubspec.yaml` dopo migrazione a Riverpod — file locked + Debito noto · (core)
- [x] chore: adottare ovunque o eliminare il barrel inutilizzato `routes.dart` (Debito noto) — verificare zero import prima · (core) — fatto nello sweep del 2026-08-25 (`.claude/CLAUDE.md`, «Debito noto»)
- [!] feat: estendere il pattern desktop-wide (`lib/core/layout/breakpoints.dart`, PR #3) a shell Settings + Dashboard — dipende dal merge di PR #3 · (settings/dashboard)
- [~] feat: browser F1.1 — parser Dart puro dei profili Chrome/Chromium da `Local State` (`profile.info_cache`: nome, email, cartella; mai cookie) in `lib/core/browser/chrome_profiles.dart` + test con fixture (profili, senza email, file assente/rovinato). Spec: `docs/superpowers/specs/2026-11-18-browser-integrato-design.md` §3 · (core)
- [~] feat: browser F1.2 — scelta salvata per progetto/chat libera in `~/.brainiac/browser.json` (mai nel progetto) + test; dipende da F1.1 · (core)
- [~] feat: browser F1.3 — card «Dove lavoro?» via `InteractionBroker` (Il tuo Chrome per profilo · Chrome di BrainiacPlus per account · nuovo profilo) + test widget; dipende da F1.2 · (ai_assistant)
- [~] feat: browser F1.4 — avvio del Chrome di BrainiacPlus (`--user-data-dir=~/.brainiac/browser/<profilo>`, porta di debug su loopback) e strumento `browser` in sola lettura (`forRun(browser: true)`) via client MCP; dipende da F1.3 · (ai_assistant)
- [~] feat: browser F1.5 — collegamento al Chrome di tutti i giorni via `DevToolsActivePort` (debug remoto da chrome://inspect, Chrome ≥ 144), codice e prova nel cloud fatti il 2026-11-29; manca la prova sulla workstation (permesso di Chrome), ripiego estensione ponte · (ai_assistant)

---


## Backend / modelli locali

- [ ] **Valutare Colibri (GLM-5.2 744B) come backend opzionale** — motore in C puro
  (`github.com/JustVugg/colibri`) che streamma gli esperti da SSD per girare un MoE 744B
  su ~25 GB RAM. **Non ora**: nessun supporto AMD/ROCm → CPU-bound e lento (~0,3 tok/s)
  sulla R9700, contro i ~34 tok/s del setup attuale (Mistral-24B). Ha un'API
  OpenAI-compatibile (`coli serve`), quindi in futuro si potrebbe agganciare come backend
  alternativo *solo* per sperimentare GLM-5.2, accettando la lentezza. Precondizione per
  rivalutare: comparsa di un backend ROCm o un test cronometrato reale sulla macchina.
  Vedi memoria `colibri-glm52-engine`.

## Chat assistant — follow-up ("e molto altro")

- [x] Storia della chat separata per progetto (ogni progetto ha il suo file di
  persistenza; la chat globale è a parte).
- [x] Drag & drop di file direttamente nella chat (oltre al menu ＋).
- [ ] Incolla-immagine dagli appunti nel composer.
- [ ] Supporto a un modello multimodale (es. LLaVA/Llama-Vision su Ollama) per vera
  analisi degli screenshot allegati (oggi l'immagine è solo un path referenziabile).

## Agente / knowledge graph

- [ ] Agenti in background (esecuzione asincrona di task lunghi).
- [ ] Sync del knowledge graph verso graphify / NotebookLM.
- [ ] Orchestrazione multi-agente (più agenti specializzati che collaborano).
