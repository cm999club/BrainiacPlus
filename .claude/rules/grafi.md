---
paths:
  - "lib/core/graph/**"
  - "lib/core/widgets/graph/**"
  - "lib/features/ai_assistant/knowledge/**"
  - "lib/features/dashboard/**/code_{graph,map}*"
  - "tool/graph_*.dart"
---

# Grafi

- `lib/core/graph/`, Dart puro.
- `source_graph` (file e import Dart di ogni progetto, letti in app in un
  isolate: il grafo del codice non dipende da graphify), `code_graph_view`
  (livelli Cartelle · File, librerie, simboli di graphify a richiesta),
  `graph_topology` + `local_graph` (il Vicinato), `graph_query` (lingua di
  query di filtri, gruppi e ricerca), `graph_view_settings` (memoria nelle
  prefs, codice in `.brainiac/graph.json`); `force_layout.dart` (d3-force con
  Barnes-Hut, seed deterministico; `dart run tool/graph_layout_bench.dart`)
  guidato da `layout_runner.dart` (isolate sopra 500 nodi, inline sotto 400).
- Il disegno è `lib/core/widgets/graph/` (`GraphCanvas`, `KeyedGraphCanvas`
  per chiave, pannello Filtri · Gruppi · Display · Forze); le schermate sono
  `CodeGraphScreen` (`features/dashboard/screens/`, ⤢ dalla mappa del codice)
  e il grafo della conoscenza (`features/ai_assistant/knowledge/`).
- Misure: `tool/graph_canvas_bench.dart` in `--profile` (`MODE=lod` per il
  codice) e `dart run tool/graph_lod_stats.dart`.
- Design: `docs/superpowers/specs/2026-10-11-graph-f3-obsidian-design.md`.
