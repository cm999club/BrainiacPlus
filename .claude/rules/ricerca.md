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
| Client NotebookLM | `notebooklm_client.dart`; pannello `widgets/project/project_notebook_section.dart`, accesso `notebook_access.dart` |
| Ricerca web dell'agente | `lib/features/ai_assistant/services/web_search_service.dart` |

## Servizi esterni

- **SearXNG**: container di `~/ai/compose/search.yml`, porta 8888. Spento, la
  ricerca ripiega su DuckDuckGo. Se il file manca lo scrive il kit di «Servizi
  locali» (`connessioni.md`), su ogni sistema con Docker.
- **Gemini Notebook** (prima NotebookLM): l'API di Google su
  `notebook.googleapis.com`, con l'accesso OAuth della persona, lo stesso del
  server MCP in «Connessioni → Google» (`GoogleRemoteService.notebook`). Dal
  2026-12-28, per scelta dell'utente, al posto della CLI `nlm`, che usava i
  cookie del browser: non rimetterla.
  - Nella UI si chiama sempre «Gemini Notebook», con l'icona ufficiale
    (`NotebookMark`) accanto al nome; «prima si chiamava NotebookLM» si dice
    una volta, nel suo pannello (scelta dell'utente, 2026-12-30). È anche la
    scheda del Kit e il titolo del pannello delle fonti, che funzionano pure
    senza Google.
  - Notebook, fonti e file passano da REST; le domande dallo strumento MCP
    `ask_notebook`, perché il riferimento REST non le elenca.
  - Aprire il pannello non chiama Google: si legge, si invia e si chiede solo
    su un clic.
  - Escono solo indirizzi pubblici e i file scelti dalla persona, mai il
    codice del progetto, e niente si cancella.
  - È un'anteprima pubblica: solo account personali, e senza i riepiloghi
    audio e la ricerca web di NotebookLM.

## Prove

- `research_*_test.dart` in `test/features/ai_assistant/`; dal vivo
  `test/live/research_live_check_test.dart`.
- NotebookLM: account finto `test/support/fake_notebook.dart`, lo stesso
  controllo su Mac e Windows veri (`notebook_check.dart`), immagini con
  `SOURCES_PNG=<cartella>` (`project_sources_png_test.dart`).

## Perché

- `docs/superpowers/specs/2026-10-13-research-sources-design.md`;
  NotebookLM: `docs/superpowers/specs/2026-12-28-notebooklm-google-api-design.md`.
