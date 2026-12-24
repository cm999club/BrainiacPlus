---
paths:
  - "lib/features/ai_assistant/usage/**"
  - "lib/features/dashboard/board/tiles/usage_tile.dart"
  - "lib/core/pdf/**"
  - "lib/core/google/data_portability.dart"
  - "test/features/ai_assistant/usage/**"
---

# Consumi e risparmio

La pagina `/usage`: quanto fa risparmiare l'AI locale rispetto a un modello
cloud di riferimento, chi ha lavorato, quanto costano davvero i motori cloud
dei progetti e cosa si può fare. Ne leggono anche il chip nella testata della
plancia e il widget «Risparmio». Accanto a «Consumi AI» ci sono «Le mie
spese» (bollette, abbonamenti, altro) e «Le mie entrate» (stipendio,
contratti, gestione, altro), con «Cosa resta».

## Da non rompere

- **Una risposta del cloud non è un risparmio**: chi conta il risparmio legge
  `localUsageRecordsProvider`, mai `usageRecordsProvider`. Il registro non
  dice chi ha risposto: `withoutCloudAnswers` lo ricava dalle chiamate pagate
  dello stesso progetto e modello.
- **I prezzi non entrano nel registro**: token ed energia restano, gli euro si
  ricalcolano da `UsageSettings` ogni volta.
- **Corrente non letta non è zero**: si dice («non misurata») o si stima coi
  watt scritti dalla persona (`fallbackWatts`), e una stima porta il «~».
- La pagina è scura anche col sistema in tema chiaro: parte da
  `AppTheme.darkTheme` (`usageTheme`), o moduli e calendario escono neri su
  scuro.
- I giorni sono del calendario, mai multipli di 24 ore: con l'ora legale un
  giorno ne ha 23 o 25 (`usage_period.dart`).
- Tetto e «in locale questo mese» scrivono la stessa scelta della chat
  (`cloudEnginesProvider`), non una copia.

Le mie spese e le mie entrate:

- **Restano sul computer**: `~/.brainiac/expenses` (cartella segreta: chiusa
  agli strumenti dei file e a `run`). Mai a un modello, nemmeno locale, né a
  un servizio: una bolletta porta nome, indirizzo e POD.
- **Un dato non trovato resta vuoto**: `readBill` non indovina, e niente si
  salva prima che la persona abbia visto il modulo.
- **Il prezzo del kWh è quello di un kWh in più** (quota per consumi + accise
  + IVA), mai totale ÷ kWh: i costi fissi si pagano anche a computer spento.
  Entra in `eurPerKwh` solo con la spunta della persona.
- Un file di una versione più nuova o illeggibile è in sola lettura; uno letto
  a metà si copia (`.bad-…`) prima del primo salvataggio.
- Entrate e spese stanno nello stesso archivio e si distinguono da
  `ExpenseKind.isIncome`: un totale non le mescola mai. «Cosa resta» compare
  solo quando ci sono tutte e due, o la cifra sarebbe falsa.
- Con un'entrata il file passa a `schemaVersion` 2: un'app di prima lo mostra
  senza riscriverlo, così non perde le entrate.
- La spesa dei motori cloud si dice, ma non entra nei totali (è in dollari).
- L'accesso per gli abbonamenti di Google è separato da quello della suite:
  Google non lascia unire quel permesso ad altri. Finito l'elenco si restituisce.

## Dove

| Cosa | File |
|---|---|
| Registro delle risposte, watt della GPU | `usage_ledger.dart`, `gpu_energy_meter.dart` |
| Prezzi, totali | `usage_pricing.dart` |
| Periodi e barre | `usage_period.dart` |
| Previsione di fine mese, consigli, esclusione del cloud | `usage_insights.dart` |
| Come si scrivono le cifre | `usage_format.dart` |
| Pagina e pannelli | `usage_screen.dart`, `widgets/` |
| Spese: schermata, moduli | `expenses/expenses_view.dart`, `expenses/widgets/` |
| Spese: ricorrenze, totali, archivio | `expenses/expense{,_figures,_store}.dart` |
| Parole di un PDF con la loro posizione | `lib/core/pdf/` |
| Cosa dice una bolletta | `expenses/bill_reader.dart` |
| Abbonamenti di Google Play: file e accesso | `expenses/google_subscriptions.dart`, `lib/core/google/data_portability.dart` |

## Per aggiungere

- Un consiglio: una sottoclasse di `UsageAdvice`, la sua condizione in
  `usageAdvice` e le sue parole in `usage_advice_panel.dart`.
- Un'etichetta di bolletta non riconosciuta: una riga nelle liste di
  `bill_reader.dart`, dalla più sicura alla più vaga, e un caso in
  `bill_reader_test.dart` con dati inventati, mai una bolletta vera.

## Sistemi

- **Linux**: watt letti dalla scheda, se il driver li dà.
- **macOS e Windows**: i watt non si leggono, quindi la pagina chiede di
  scriverli; il resto è uguale.
- Le spese sono Dart puro, uguali sui tre; i permessi 0700/0600 valgono su
  Linux e macOS, su Windows la cartella è già del profilo della persona.
- Telefoni: la pagina non c'è.

## Prove

- `test/features/ai_assistant/usage/`. PNG: `USAGE_PNG=<cartella> flutter test
  test/features/ai_assistant/usage/usage_png_test.dart`; per le spese
  `EXPENSES_PNG=<cartella>` e `expenses/expenses_png_test.dart`.
- Mai provato dal vivo: l'accesso vero a Google e un'esportazione vera.

## Perché

- In `docs/superpowers/specs/`:
  `2026-12-23-usage-savings-redesign-design.md`,
  `2026-12-24-personal-expenses-design.md`.
