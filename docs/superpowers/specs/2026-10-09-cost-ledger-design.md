# Registro consumi e risparmio — design

Data: 2026-10-09 · Blocco 3 della roadmap UX (vedi memoria `roadmap-2026-10-ux-blocks`).

## Obiettivo

Sapere nel tempo quanto lavoro ha fatto l'AI locale, quanto sarebbe costato
sul cloud, quanto è costata la corrente e quindi quanto si è risparmiato.
Per giorno, per mese e in totale, e per modello.

## Decisioni già prese con l'utente

- Prezzo di riferimento **configurabile**. Default: Claude Sonnet 5.5,
  $2 per milione di token in ingresso e $10 in uscita (listino Anthropic,
  verificato il 2026-10-09). Preset anche Opus 5.5 ($4/$20) e Haiku 5.5
  ($0,10/$0,50), più «personalizzato».
- Cambiare il riferimento **ricalcola tutta la storia**. Il registro salva
  token ed energia, non euro: i prezzi si applicano quando si mostra.
- Il risparmio **sottrae la corrente misurata**: watt reali della R9700 da
  sysfs × tariffa €/kWh impostabile.

## Cosa si registra

Una riga per ogni risposta del modello, in `usage_ledger.jsonl` (una riga
JSON per evento, solo append) nella cartella dati dell'app:

| campo | origine |
|---|---|
| `at` | fine della generazione |
| `source` | `chat`, `agent` (inline), `background`, `automation` |
| `project` | percorso del progetto attivo, se c'è |
| `model` | `OllamaService.lastModel` / modello della run |
| `promptTokens`, `completionTokens` | `usage` del server (blocco 2) |
| `estimated` | true se i token di uscita sono stimati dai chunk |
| `durationMs` | durata della generazione |
| `energyWh` | energia GPU nella finestra della generazione |

Le fonti:
- **chat**: il controller, alla fine dello stream, con le `AnswerStats`
  del blocco 2;
- **agent, background, automation**: l'hook `onRunObserved` che già riceve
  ogni `RunMeta` (token sommati sulla run, `startedAt`, `durationMs`). Così
  una sola strada copre tutte le run, come per Prometheus e OTLP.

Una run senza token riportati e senza stima non entra nel registro: non si
inventano numeri.

## Energia

`GpuEnergyMeter` campiona `power1_average` della GPU discreta ogni 2 s
(riusa la selezione della scheda di `GpuMetricsService`) e tiene l'energia
cumulata in una serie temporale in memoria, ultime 24 ore.
`energyWhBetween(inizio, fine)` integra i campioni nella finestra.

Conta il **consumo intero** della scheda durante la generazione, idle
compreso. Sovrastima un po' la corrente, quindi sottostima il risparmio:
l'errore va nella direzione prudente. CPU, RAM e resto del PC non sono
misurabili da sysfs e non sono contati, e la schermata lo dice.

Senza sensore (altra GPU, sysfs illeggibile) `energyWh` resta null e la
schermata mostra «corrente non misurata».

## Calcolo

- costo cloud = in/1M × prezzo in + out/1M × prezzo out, in $;
- conversione in € con un cambio impostabile (default 0,92, modificabile);
- costo corrente = Wh/1000 × €/kWh (default 0,30 €/kWh, «metti la tua
  tariffa»);
- risparmio = costo cloud in € − costo corrente.

Ipotesi dichiarata nel tooltip: i token in ingresso sono contati interi a
ogni chiamata, come li fatturerebbe un'API senza prompt caching. Con il
caching il cloud costerebbe meno: è l'unico punto in cui la stima favorisce
il locale, e la schermata lo scrive.

## Schermata «Consumi»

Raggiungibile dalla barra in alto della plancia (accanto ai vitali) e da
Impostazioni → AI.

1. Tre totali in alto: **Oggi**, **30 giorni**, **Da sempre**. Ognuno con
   token generati, costo cloud equivalente, corrente, risparmio.
2. Barre giornaliere degli ultimi 30 giorni: risparmio, con la corrente
   sovrapposta.
3. Tabella per modello: token in/out, ore di generazione, kWh, risparmio.
4. In fondo, le impostazioni: modello di riferimento (o prezzi a mano),
   €/kWh e cambio $→€.

Ogni numero stimato porta la «~», come nel blocco 2.

## Fuori da questo blocco

- Prezzi aggiornati in automatico da internet: l'app resta loopback.
- Budget, avvisi di spesa e grafici per progetto: si possono aggiungere
  dopo sullo stesso registro.

## Test

- Calcoli puri: prezzi, conversione, integrazione dell'energia (campioni
  finti con orologio iniettato), aggregazione per giorno e per modello.
- Registro: append e rilettura, riga corrotta saltata senza perdere le
  altre.
- Hook: una `RunMeta` con token produce una riga; senza token, nessuna.
- Widget: la schermata con un registro finto mostra i totali giusti e la
  «~» sulle stime.
- Dal vivo: una risposta in chat aggiunge una riga e la schermata la mostra.
