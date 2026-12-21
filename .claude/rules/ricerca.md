---
paths:
  - "lib/features/ai_assistant/research/**"
  - "lib/features/ai_assistant/services/web_search_service.dart"
---

# Approfondisci

- `lib/features/ai_assistant/research/`.
- Pipeline (`research_pipeline.dart`), proposte (`context_proposal.dart`),
  registro fonti (`project_sources_service.dart`) e client NotebookLM
  (`notebooklm_client.dart`); una ricerca per volta, ogni chiamata al modello
  passa da `InferenceGate`.
- In `.brainiac/`: `description.md`, `sources.json`, `proposals/`,
  `research.json` — gli agenti non li scrivono (solo `propose_update`), salvo
  le spunte dei passi di `plan.md`.
- Design: `docs/superpowers/specs/2026-10-13-research-sources-design.md`.

## Ricerca web

- SearXNG è un container Docker (`~/ai/compose/search.yml`, `docker compose -f
  ~/ai/compose/search.yml up -d`) su `127.0.0.1:8888`, solo loopback per
  scelta; spento, la ricerca ripiega su DuckDuckGo.
- NotebookLM passa dalla CLI `nlm` (`~/.local/bin`): l'accesso scade e si
  rinnova con `nlm login` nel terminale, l'app non lo fa da sé.
