---
paths:
  - "lib/features/ai_assistant/research/**"
  - "lib/features/ai_assistant/services/web_search_service.dart"
---

# Approfondisci e ricerca web

La ricerca lunga con fonti e proposte («Approfondisci») e la ricerca web
dell'agente. Codice in `lib/features/ai_assistant/research/`.

## Da non rompere

- Una ricerca per volta, e ogni chiamata al modello passa da `InferenceGate`.
- In `.brainiac/` gli agenti **non scrivono** `description.md`,
  `sources.json`, `proposals/` e `research.json`: possono solo proporre
  (`propose_update`). Unica eccezione, le spunte dei passi di `plan.md`.
- SearXNG resta sul loopback, per scelta.
- Anche la query esce dal computer: passa dal filtro di
  `segreti-in-uscita.md`.

## Dove sta cosa

| Pezzo | File |
|---|---|
| Pipeline | `research_pipeline.dart` |
| Proposte | `context_proposal.dart` |
| Registro delle fonti | `project_sources_service.dart` |
| Client NotebookLM | `notebooklm_client.dart` |
| Ricerca web dell'agente | `lib/features/ai_assistant/services/web_search_service.dart` |

## Servizi esterni

- **SearXNG**: container di `~/ai/compose/search.yml`, porta 8888. Spento, la
  ricerca ripiega su DuckDuckGo. Se il file manca lo scrive il kit di «Servizi
  locali» (`connessioni.md`), su ogni sistema con Docker.
- **NotebookLM**: CLI `nlm` (`~/.local/bin`). L'accesso scade e si rinnova con
  `nlm login` nel terminale: l'app non lo fa da sé.

## Prove

- `research_*_test.dart` in `test/features/ai_assistant/`; dal vivo
  `test/live/research_live_check_test.dart`.

## Perché

- `docs/superpowers/specs/2026-10-13-research-sources-design.md`.
