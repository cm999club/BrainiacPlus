---
paths:
  - "lib/core/graph/**"
  - "lib/core/widgets/graph/**"
  - "lib/features/ai_assistant/knowledge/**"
  - "lib/features/dashboard/**/code_{graph,map}*"
  - "tool/graph_*.dart"
---

# Grafi

Il grafo del codice di un progetto e quello della conoscenza. Calcolo in
`lib/core/graph/` (Dart puro), disegno in `lib/core/widgets/graph/`.

## Da non rompere

- Il grafo del codice **non dipende da graphify**: `source_graph` legge file e
  import Dart nell'app, in un isolate. I simboli di graphify sono un'aggiunta
  a richiesta.
- La disposizione è **deterministica** (seed fisso): stesso grafo, stesso
  disegno.
- I grafi grandi non girano sul thread della UI: `layout_runner.dart` passa a
  un isolate sopra 500 nodi e resta inline sotto 400.

## Dove

| Pezzo | File |
|---|---|
| Livelli Cartelle · File, librerie, simboli | `code_graph_view.dart` |
| Vicinato | `graph_topology.dart`, `local_graph.dart` |
| Lingua di filtri, gruppi e ricerca | `graph_query.dart` |
| Preferenze: grafo della memoria nelle prefs, quello del codice in `.brainiac/graph.json` | `graph_view_settings.dart` |
| Forze (d3-force con Barnes-Hut) | `force_layout.dart` |
| Disegno, pannello Filtri · Gruppi · Display · Forze | `GraphCanvas`, `KeyedGraphCanvas` |
| Schermate | `CodeGraphScreen` (`features/dashboard/screens/`, ⤢ dalla mappa del codice), `features/ai_assistant/knowledge/` |

## Sistemi

- Dart puro e Canvas: niente che cambi fra Linux, macOS e Windows.

## Prove e misure

- `test/core/graph/`, `test/core/widgets/graph/`.
- Prima e dopo un cambio di prestazioni: `dart run
  tool/graph_layout_bench.dart`, `tool/graph_canvas_bench.dart` in `--profile`
  (`MODE=lod` per il codice), `dart run tool/graph_lod_stats.dart`.

## Perché

- `docs/superpowers/specs/2026-10-11-graph-f3-obsidian-design.md`.
