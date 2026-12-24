---
paths:
  - "lib/features/ai_assistant/usage/**"
  - "lib/features/dashboard/board/tiles/usage_tile.dart"
  - "test/features/ai_assistant/usage/**"
---

# Consumi e risparmio

La pagina `/usage`: quanto fa risparmiare l'AI locale rispetto a un modello
cloud di riferimento, chi ha lavorato, quanto costano davvero i motori cloud
dei progetti e cosa si può fare. Ne leggono anche il chip nella testata della
plancia e il widget «Risparmio».

## Da non rompere

- **Una risposta del cloud non è un risparmio**: chi conta il risparmio legge
  `localUsageRecordsProvider`, mai `usageRecordsProvider`. Il registro non
  dice chi ha risposto: `withoutCloudAnswers` lo ricava dalle chiamate pagate
  dello stesso progetto e modello.
- **I prezzi non entrano nel registro**: token ed energia restano, gli euro si
  ricalcolano da `UsageSettings` ogni volta.
- **Corrente non letta non è zero**: si dice («non misurata») o si stima coi
  watt scritti dalla persona (`fallbackWatts`), e una stima porta il «~».
- I giorni sono del calendario, mai multipli di 24 ore: con l'ora legale un
  giorno ne ha 23 o 25 (`usage_period.dart`).
- Tetto e «in locale questo mese» scrivono la stessa scelta della chat
  (`cloudEnginesProvider`), non una copia.

## Dove

| Cosa | File |
|---|---|
| Registro delle risposte, watt della GPU | `usage_ledger.dart`, `gpu_energy_meter.dart` |
| Prezzi, totali | `usage_pricing.dart` |
| Periodi e barre | `usage_period.dart` |
| Previsione di fine mese, consigli, esclusione del cloud | `usage_insights.dart` |
| Come si scrivono le cifre | `usage_format.dart` |
| Pagina e pannelli | `usage_screen.dart`, `widgets/` |

## Per aggiungere

- Un consiglio: una sottoclasse di `UsageAdvice`, la sua condizione in
  `usageAdvice` e le sue parole in `usage_advice_panel.dart`.

## Sistemi

- **Linux**: watt letti dalla scheda, se il driver li dà.
- **macOS e Windows**: i watt non si leggono, quindi la pagina chiede di
  scriverli; il resto è uguale.
- Telefoni: la pagina non c'è.

## Prove

- `test/features/ai_assistant/usage/`. PNG: `USAGE_PNG=<cartella> flutter test
  test/features/ai_assistant/usage/usage_png_test.dart`.

## Perché

- In `docs/superpowers/specs/`:
  `2026-12-23-usage-savings-redesign-design.md`.
