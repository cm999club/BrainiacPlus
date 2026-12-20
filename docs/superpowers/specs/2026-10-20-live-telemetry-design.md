# Telemetria dal vivo — tok/s, card del compito e ragionamento sopra la barra

Data: 2026-10-20 · Stato: proposto — design vincente di due («stream-notifier», 15 punti contro i 14,5 di «activity-model»), con gli innesti dell'altro; ogni punto che i design lasciavano aperto è chiuso qui e segnato «scelta mia» · Branch: `feat/live-inference-meter` da `main`, dopo il merge di `fix/research-thinking-budget` e del lavoro in corso su `lib/core/services/ollama_service.dart` · Letto su HEAD `2133663b` (righe riancorate: dopo i merge del 2026-10-21 citare i simboli, non le righe). Nessuna app lanciata, nessun modello chiamato. Fatti sui motori da `2026-10-20-model-params-backends.md` (stessi tag: [src] sorgente, [bin] binario, [log], [inf] da verificare).

## Intento

L'utente: «migliora gestione del ragionamento sopra la textbar per i prompt … i tok/s non si vedono, sono bloccati su '0', migliora visualizzazione dei dati; sistema e migliora».

Tre viste leggono **una misura sola**, presa dove passano i token (il client dell'app), per tutti i motori:

- il **chip in testata** della chat (oggi «0 tok/s · al lavoro»);
- la **card del compito** sopra la barra di scrittura (`NeuralDashboard`, oggi «thinking · 11 steps · 0.0 tok/s»), che diventa la vista onesta della run e mostra il **ragionamento** mentre il modello pensa;
- la **riga sotto la risposta** (`AnswerMeta`) e il resoconto del compito.

Criteri di accettazione, misurabili:

1. Con una chiamata in streaming, chip e card mostrano una velocità > 0 entro 1 s dal primo token (test con orologio finto e prova dal vivo).
2. Nessun testo del chip, della card o della riga combacia con `\b0([.,]0)? tok/s` (invariante su tutti gli stati).
3. Nessun numero che non sia della chiamata in corso compare senza la sua fonte scritta nel testo («ultima», «media»).
4. La card di un compito non mostra mai i numeri di un'altra chiamata (ricerca, coda in background, altra chat).
5. Un tick del misuratore non ricostruisce il pannello della chat né la lista dei messaggi (conteggio delle build); la card a 320 px non va in overflow.
6. Su un passo agente che ragiona su llama-server il ragionamento si vede dal vivo nella card (oggi non si vede mai).

## Causa

**Lo «0» viene da `/metrics`, che non può dire la velocità di adesso.**

1. llama-server aggiorna `llamacpp:predicted_tokens_seconds` e i contatori `tokens_predicted_*` solo quando una richiesta **finisce** (brief: tre letture a 1 s, `requests_processing 1`, contatori fermi, gauge 0). Un passo agente che genera per un minuto mostra 0 per un minuto.
2. Quel gauge è un **secchio per scrape**: ogni GET `/metrics` lo svuota [src llama.cpp `handle_metrics` → task METRICS con `metrics_reset_bucket`; da confermare sulla b11081 nella prova dal vivo]. Lo leggono in tre: l'app ogni 3 s (`inference_telemetry_provider.dart`), l'eventuale istanza release aperta, Prometheus (`qwenctl --metrics`). Anche a richiesta finita lo vede solo il primo che passa.
3. `n_decode_total` (≈ 16/s nella prova) conta le `llama_decode`, non i token: con MTP (`--spec-draft-n-max 3`) un decode accetta fino a 4 token. Non si usa.
4. Ollama e ds4 non hanno `/metrics`.

**Lo stream sa già tutto, e il client lo butta.** In `ollama_service.dart` (HEAD):

- `chatCollected` (r. 598), il trasporto di **ogni passo agente**, ignora `reasoning_content`/`reasoning` e il `finish_reason`. Su Qwen il pensiero dell'agente non si vede mai, né dal vivo né nel messaggio del passo. La «gestione del ragionamento sopra la textbar» oggi non ha dati.
- `_parseUsage` (r. 738) tiene `prompt_tokens`, `completion_tokens`, `predicted_per_second` e lascia cadere `timings.prompt_n`, `cache_n`, `predicted_n`, `prompt_per_second`. In `chatStream` (r. 555) un chunk con solo `timings` **sostituisce** l'usage precedente.
- `AnswerClock` (`answer_stats.dart`) conta un pezzo come un token: vero su llama-server, falso su Ollama (più token per delta, una chiamata a strumento in un delta solo).

**I lettori di oggi.**

| Lettore | Riga (HEAD) | Mentre il modello lavora |
|---|---|---|
| chip `_buildTelemetryLine` | `ai_chat_panel.dart:810` | «0 tok/s · al lavoro» |
| card `_heartbeatRow` | `neural_dashboard.dart:181` | «0.0 tok/s» |
| strumento `status` dell'agente `_systemStatus` | `ai_chat_controller.dart:614` | «Inference: 0.0 tok/s (busy)»: l'agente si crede fermo |
| `EngineProfile.speedLine` (Impostazioni) | `engine_profiles.dart:141` | «ora X» col secchio dello scrape prima |
| resoconto del compito `runStats` | `ai_chat_controller.dart:2223` | nessuna velocità; senza usage, nulla |

**E il pannello ridisegna troppo.** `ai_chat_panel.dart:192` guarda lo stato intero e `_buildTelemetryLine` fa `ref.watch(inferenceTelemetryProvider)` dentro il build del pannello (il commento a r. 208 lo dice): ogni 3 s si ricostruisce anche la lista dei messaggi col Markdown. La spina della card pulsa a 60 fps senza `RepaintBoundary`.

## Decisioni

| # | Decisione |
|---|---|
| D1 | **Un misuratore per processo**, `InferenceActivity` (`lib/core/services/inference_activity.dart`): `ChangeNotifier` che è anche `ValueListenable<InferenceActivitySnapshot>`. Lo alimenta **ogni** `OllamaService` (default `InferenceActivity.instance`), così i client per persona della coda in background, la ricerca, l'architetto e le automazioni passano tutti di lì. Indipendente dal motore. |
| D2 | Il servizio dà a ogni chiamata un **manico** (`InferenceCall`) e lo tocca in quattro punti: `begin`, `servedBy`, `onEvent(json)` (o `onResponse(body)`), `end`. Il manico legge da sé l'evento SSE già decodificato: il parsing del servizio non cambia. |
| D3 | **Attribuzione per ambito**, `InferenceScope` (valore di zona letto a `begin`): `run` attorno a `driver.drive` (compito in chat), attorno a `pipeline.run` (ricerca) e al corpo di ogni compito in background; `bind` attorno al `chatStream` della risposta in chat. La card mostra solo le chiamate del suo ambito. Un ambito ha un `kind` e un `owner` (il controller della chat che l'ha aperto): il chip sa se una chiamata è di questa chat. Nessuna firma cambia in `AgenticRunner`, `AgentChat`, `buildOllamaChat`. |
| D4 | **Velocità** = rapporto pesato esponenziale token/secondi con τ = 2 s, aggiornato a **ogni pezzo** dal primo token in poi (prefill escluso). Il valore mostrato è quello **all'ultimo pezzo**: non decade da solo in lettura, così un silenzio non inventa numeri che scendono (~20 → ~1 tok/s in 13 s). Si mostra da 0,5 s di generazione e 4 token; sotto 0,5 tok/s non è un numero. |
| D5 | **Stallo con un nome**: oltre `max(2 s, 4 × EWMA degli intervalli fra pezzi)` senza pezzi, la velocità sparisce e il testo dice «in silenzio da N s» (ambra). La parte adattiva tiene ds4 (2,4 tok/s, intervalli irregolari) lontano dal falso allarme. |
| D6 | **Token**: esatti quando l'evento lo dice (`usage.completion_tokens`, `timings.predicted_n`); altrimenti `max(pezzi·k, caratteri/c)`, con `k` e `c` imparati per `(url, modello)` dalle chiamate che hanno riportato l'usage. Al passaggio da stima a esatto il misuratore si riallinea (`nPrec = n`) e la velocità non salta. Ogni numero stimato porta «~». |
| D7 | **llama-server dice i token dal vivo**: `timings_per_token: true` e `return_progress: true` si mandano **solo** al tentativo il cui url è `LocalAiPresets.llamacppBaseUrl` (b11081: OK [src]; i campi sconosciuti sono ignorati da llama.cpp, Ollama e ds4 [src], ma non si mandano agli altri lo stesso). Token esatti senza «~» e un «legge il contesto · 41 %» misurato. Il memo dei rifiuti (400/422) non vede mai quelle chiavi, perché a quell'url non si rifiutano: la preoccupazione del D7 di stream-notifier cade. |
| D8 | **La fonte di ogni numero non vivo sta nel testo**, non solo nel tooltip: «media 47 tok/s» (`/metrics`, dall'avvio del server), «ultima ~47 tok/s» (l'ultima chiamata finita). Mai un numero nudo che non sia della chiamata in corso. |
| D9 | **Il chip dice di chi è la chiamata** quando non è di questa chat: «· in background», «· ricerca», «· altra chat», «· altro» (architetto, automazioni). Le ultime due sono scelta mia. Il chip preferisce la chiamata aperta di questa chat, poi quella corrente degli altri (scelta mia). |
| D10 | `predictedTokensPerSecond` e `promptTokensPerSecond` (due secchi) **si cancellano** da `InferenceTelemetry`: nessun lettore può più mostrarli. `/metrics` resta per la media dall'avvio (`averagePredictedTps`, `averagePromptTps`) e per occupato/in coda (`requestsProcessing`, `requestsDeferred`). |
| D11 | Anche `chat()` (non in streaming) è misurata, `streaming: false`: «al lavoro · 4 s», «la velocità si vede alla fine». A fine chiamata conta come «ultima» solo se il corpo portava i `timings` di llama-server. |
| D12 | Il **resoconto del compito** prende i totali dell'ambito: «~4,1k token · ~38 tok/s · 3 min 41 s», con la velocità sul **solo tempo di generazione** (somma di ultimo − primo token per chiamata: niente prefill, niente strumenti). |
| D13 | **Finestra di contesto**: `GET /slots` → `[0].n_ctx` (visto dal vivo nel brief), poi `GET /props` → `default_generation_settings.n_ctx` [inf], poi `EngineProfile.serverContextTokens` (65 536 llamacpp, 100 000 ds4, null; la stessa riga del task 2 di model-params: chi arriva secondo la trova), poi nascosta. Ollama: nascosta. Colore: bianco sotto l'80 %, ambra dall'80 %, rosso dal 95 % (scelta mia). |
| D14 | **Onestà sulla cache**: `usage.prompt_tokens` è il contesto intero; con la cache di llama-server la GPU ne rilegge solo `timings.prompt_n`. I totali tengono i due numeri separati e il tooltip lo dice («182k di contesto, riletti 41k: il resto era in cache»; senza `prompt_n`: «con la cache ne rilegge solo una parte»). Mai «ogni chiamata rilegge il contesto». |
| D15 | **Ragionamento nella card**, sul posto e non in un foglio modale (scelta mia: l'utente lo chiede «sopra la textbar», e un foglio coprirebbe la chat); corsivo attenuato come `ReasoningPanel`, non monospace (scelta mia, diverge dal brief); resta raggiungibile dopo il pensiero finché la chiamata successiva non ragiona (scelta mia). «1 comando / 3 comandi» invece di «1 run» (scelta mia: il resto della riga è italiano). |
| D16 | **16 ms**: al più 4 notifiche al secondo, da un orologio di 250 ms che gira solo con una chiamata aperta **e** qualcuno in ascolto; ascoltano solo le foglie (chip, righe vive della card, indicatore di attesa); il pannello smette di guardare `/metrics`; `RepaintBoundary` attorno alla spina. |
| D17 | Impostazioni: `speedLine` perde «ora X» (leggeva il secchio) e scrive la fonte: «media 47 tok/s · lettura 900 tok/s». La firma non cambia; coordinato col design delle Impostazioni AI in corso (vedi Rischi R10). |
| D18 | Testi in italiano (lo strumento `status` resta in inglese come il resto del suo testo), `AppIcons`, nessuna dipendenza nuova, solo loopback. |

## Modello dati

### File

| File | Cosa |
|---|---|
| `lib/core/services/inference_call.dart` (nuovo) | `InferenceCall` (manico mutabile), `InferenceCallSnapshot`, `InferencePhase`, `CallEnd`, `PromptProgress`, `RateMeter`, `TokenCalibration` |
| `lib/core/services/inference_activity.dart` (nuovo) | `InferenceActivity`, `InferenceActivitySnapshot`, `InferenceScope`, `ScopeKind`, `ScopeTotals`, `ThoughtSnapshot` |
| `lib/core/services/context_window_service.dart` (nuovo) | `/slots` → `/props` → preset, cache per url |
| `lib/core/providers/inference_activity_provider.dart` (nuovo) | `inferenceActivityProvider` (`Provider<InferenceActivity>` → `InferenceActivity.instance`, sovrascrivibile), `contextWindowProvider` |
| `lib/features/ai_assistant/widgets/chat/inference_chip.dart` (nuovo) | `inferenceView` (pura), `InferenceChip`, `ReplyWaitIndicator` |
| `lib/features/ai_assistant/widgets/chat/run_card_text.dart` (nuovo) | testi puri della card: fase, metriche, plurali, coda del pensiero |
| `lib/features/ai_assistant/widgets/chat/run_card_live.dart` (nuovo) | righe vive della card e riga del ragionamento |

Dart puro più `package:flutter/foundation.dart`, come `ollama_service.dart`. Un `Provider` e non un `ChangeNotifierProvider`: quest'ultimo distruggerebbe il singleton del processo alla dispose. Le foglie fanno `ref.watch(inferenceActivityProvider)` per avere l'istanza (non cambia mai, quindi non iscrive a niente) e ascoltano con `ValueListenableBuilder`.

### Tipi

```dart
enum InferencePhase { reading, thinking, writing, calling }
enum CallEnd { ok, cancelled, error }
enum ScopeKind { chat, task, research, background }

@immutable
class PromptProgress {          // llama-server `prompt_progress` (T6)
  final int total, cached, processed;
  double get fraction;          // vedi «Backend»: la forma la fissa la prova dal vivo
}

@immutable
class InferenceCallSnapshot {
  final int id;
  final InferenceScope? scope;
  final String backendUrl, model;   // aggiornati da servedBy (riserva)
  final bool reserve, streaming;    // streaming false: chat(), niente numeri vivi
  final DateTime startedAt;
  final DateTime? firstTokenAt, lastDeltaAt, endedAt;
  final InferencePhase phase;
  final int outputTokens;           // esatti o stimati (D6)
  final bool outputExact;
  final int? promptTokens;          // contesto: usage.prompt_tokens ?? prompt_n + cache_n
  final int? promptReread;          // timings.prompt_n: la parte riletta (D14)
  final PromptProgress? promptProgress;
  final double? tokensPerSecond;    // vivo (D4); null in riscaldamento, in stallo, a fine
  final double? finalTokensPerSecond;
  final bool finalRateFromServer;
  final Duration? silentFor;        // solo oltre la soglia (D5)
  final Duration? thinking;
  final String reasoningTail;       // ≤ ReasoningPanel.liveTailChars (6000)
  final List<String> toolNames;     // chiamate native nominate finora
  final String? finishReason;
  final CallEnd? end;
  bool get open => end == null;
  Duration? get generation;         // lastDeltaAt − firstTokenAt
  int? get contextTokens;           // promptTokens + outputTokens
  Duration elapsed(DateTime now);
}

class InferenceCall {               // ciò che OllamaService tocca; non lancia mai
  void servedBy(String url, String model, {bool reserve = false});
  void onEvent(Object? sseJson);    // un evento SSE decodificato, in sola lettura
  void onResponse(Object? body);    // corpo non in streaming: usage e timings
  void end(CallEnd how);            // idempotente
}

class InferenceScope {
  InferenceScope(this.kind, {this.owner});
  final int id;                     // contatore statico
  final ScopeKind kind;
  final Object? owner;              // il controller della chat, o null
  static InferenceScope? get current;            // Zone.current[_key]
  Future<T> run<T>(Future<T> Function() body);   // runZoned(body, zoneValues: …)
  Stream<T> bind<T>(Stream<T> stream);           // ascolta [stream] dentro la zona
}

@immutable
class ScopeTotals {
  final int calls, promptTokens, outputTokens, generationMs;
  final int? promptReread;          // null se nessuna chiamata l'ha detto
  final bool exact;                 // tutte le chiamate con usage
  final int? lastContextTokens;
  double? get generationRate;       // outputTokens / generationMs, da 500 ms
}

@immutable
class ThoughtSnapshot { final int callId; final String text; final bool live; final Duration thinking; }

@immutable
class InferenceActivitySnapshot {
  final InferenceCallSnapshot? current;        // per il chip, vedi sotto
  final List<InferenceCallSnapshot> open;      // poche: le chiamate aperte
  final InferenceCallSnapshot? lastCompleted;
  InferenceCallSnapshot? ownOpen(Object owner);   // l'aperta più recente di quel controller
  InferenceCallSnapshot? callOf(InferenceScope s); // l'ultima dell'ambito, aperta o chiusa
  ScopeTotals? totalsOf(InferenceScope s);
  ThoughtSnapshot? thoughtOf(InferenceScope s);
  bool get busy => open.isNotEmpty;
}

class InferenceActivity extends ChangeNotifier
    implements ValueListenable<InferenceActivitySnapshot> {
  InferenceActivity({DateTime Function()? now,
      Duration frame = const Duration(milliseconds: 250),
      Duration tau = const Duration(seconds: 2)});
  static final InferenceActivity instance = InferenceActivity();
  InferenceCall begin({required String url, required String model, bool streaming = true});
  InferenceActivitySnapshot get value;          // fresco se nessuno ascolta
  InferenceCallSnapshot? callOf(InferenceScope scope);  // fresco, senza limite
  ScopeTotals? totalsOf(InferenceScope scope);
  void closeScope(InferenceScope scope);
}
```

`bind` serve perché il corpo di un `async*` gira nella zona dove viene **ascoltato**, non dove viene creato: è uno `StreamController` il cui `onListen` si iscrive dentro `runZoned` e inoltra pausa, ripresa e annullamento (che fa girare il `finally` dell'`async*`). Stream-notifier l'ha provato con uno script usa e getta; il task 1 lo inchioda con un test.

### Quale chiamata, e cosa resta

- **`current`** (solo il chip) è appiccicosa: la prima chiamata aperta che ha ricevuto un pezzo, finché non chiude; se nessuna, la più vecchia aperta. Due stream insieme (Ollama in parallelo, i 4 slot di llama-server) non fanno lampeggiare il chip.
- **`lastCompleted`**: l'ultima chiamata chiusa con una `finalTokensPerSecond` — `ok`, oppure `cancelled` dopo ≥ 32 token e ≥ 1 s di generazione (una risposta fermata ha misurato la GPU lo stesso). Gli errori non la sostituiscono mai. Una `chat()` vale solo coi `timings` di llama-server.
- **Fra una chiamata e l'altra** si azzera tutto (token, velocità, fase `reading`, coda vuota); restano `lastCompleted`, i totali dell'ambito, l'ultimo pensiero dell'ambito (`thoughtOf`, D15) e la calibrazione. `lastUsage`, `lastFinishReason`, `lastToolCalls` del servizio restano come sono.
- **Memoria limitata**: le aperte, un'ultima chiamata, un totale e un pensiero (≤ 6 KB) per ambito, potati da `closeScope` e comunque ai 32 ambiti più recenti; la calibrazione (due double per `(url, modello)`) vive **nell'istanza**, non in un campo statico (scelta mia: un'istanza nuova nei test parte pulita).

### Velocità, stallo, stima

**Misuratore (D4).** Con `d = exp(−Δt/τ)`, a ogni pezzo che porta `n` token: `S = S·d + n·w`, `T = T·d + τ(1 − d)`, col peso `w = τ(1 − d)/Δt` (1 a Δt = 0) che spalma i token del pezzo sull'intervallo che hanno impiegato; velocità = `S/T` calcolata in quel momento e tenuta ferma fino al pezzo dopo. Il primo pezzo avvia solo l'orologio: non ha un intervallo su cui misurarsi. **Non** la forma senza peso `S = S·d + n`: quella legge alta di circa `Δt/(2τ)` — il 21 % a un pezzo ogni 0,8 s — e la prova «stream tipo ds4 → 1,25 tok/s» non passa; `RateMeter.piece` è la forma pesata e questa riga è il suo testo di riferimento. 50 tok/s costanti leggono 50; un blocco di 10 token in una sola lettura di rete alza la velocità con dolcezza (nessuna divisione per zero); un passaggio da 50 a 20 tok/s è assorbito al 63 % in 2 s, al 95 % in 6 s.

**Stallo (D5).** EWMA degli intervalli fra pezzi, `g ← 0,8·g + 0,2·intervallo` dal primo intervallo; soglia `max(2 s, 4g)`. Oltre la soglia: `tokensPerSecond = null`, `silentFor = ora − lastDeltaAt`. Ollama trattiene una chiamata a strumento finché non è completa e la manda in un delta: sul filo il silenzio è vero anche se la GPU lavora, per questo il testo dice «in silenzio» e non «fermo», e la GPU % accanto racconta il resto.

**Stima (D6).** Token vivi = `max(pezzi·k, caratteri/c)`, default `k = 1`, `c = 4`.

- `pezzi` = eventi con un delta non vuoto di pensiero, testo o argomenti di strumento; `caratteri` = la loro lunghezza. I pezzi sono quasi esatti su llama-server dalla prima chiamata; i caratteri prendono il delta intero di Ollama.
- Dopo una chiamata con `completion_tokens ≥ 32`: `c ← ½c + ½·caratteri/completion` (limiti 1,5–8) e, **solo se nessun delta di strumento ha superato 256 caratteri** (scelta mia: il blocco unico di Ollama gonfierebbe `k` per la chiamata dopo), `k ← ½k + ½·completion/pezzi` (limiti 0,5–16). In memoria, per `(url, modello)`: un cambio di modello renderebbe bugiardo un valore salvato.
- `timings.predicted_n` (T6, a ogni pezzo) o `usage.completion_tokens` (alla fine) sostituiscono la stima: `outputExact = true`, via il «~», e il misuratore si riallinea al nuovo conteggio senza contare la differenza come pezzo.
- Un motore che non dice mai l'usage (ds4 da verificare) resta «~» per tutta la chiamata e nella riga sotto la risposta. Vero.

**Velocità finale.** `timings.predicted_per_second` se il server l'ha mandata (`finalRateFromServer`), altrimenti `outputTokens / generation`, da 0,5 s e 4 token. È il numero dell'«ultima» del chip **e** della riga sotto la risposta: chat e chip dicono la stessa cosa per costruzione (test).

## Alimentazione dal client

### Dove il servizio tocca il manico

`OllamaService` prende `InferenceActivity? activity` nel costruttore (default `InferenceActivity.instance`); `llmClientForAgentProvider` (`llm_client_provider.dart:69`) passa `ref.read(inferenceActivityProvider)`, così un test con l'override resta coerente. I servizi costruiti a mano (`project_architect`, `automation_assistant_service`) usano l'istanza di default e accendono il chip («· altro»).

| Punto | `chat` (r. 256) | `chatStream` (r. 504, `async*`) | `chatCollected` (r. 598) |
|---|---|---|---|
| begin | prima riga, `streaming: false`, url/modello del primo tentativo | prima riga del corpo, **prima** di `_postStream` | prima riga |
| servedBy | dopo un POST riuscito, `reserve: i > 0` | dentro `_postStream` quando un tentativo accetta la connessione (un parametro nuovo, `InferenceCall? call`) | come lo stream |
| eventi | `onResponse(response.data)` | `call.onEvent(json)` subito dopo `jsonDecode(payload)`, **prima** del `continue` sui `choices` vuoti | lo stesso |
| end | `finally` | `finally` | `finally` |

**Esito nel `finally`.** `var how = CallEnd.cancelled;` passa a `ok` su `[DONE]` (prima del `return`) o a fine ciclo, a `error` nei rami che non sono un annullamento. Il default conta per `chatStream`: quando chi ascolta esce dall'`await for` («Ferma» della chat), Dart fa girare il `finally` al `yield` dopo, senza eccezione, ed è un annullamento. `OllamaCancelledException` → `cancelled`. `OllamaEmptyReplyException` di `chatCollected` → `error` (scelta mia: niente testo e niente strumento non diventa «ultima»). Oggi `_postStream` sta fuori dal `try` di `chatStream`: il corpo va in un `try/finally` unico.

**Riserva.** Una chiamata, non due: `begin` nomina il primario, `servedBy` sposta url e modello sulla riserva e accende `reserve` (la card scrive «riserva»). L'orologio del prefill parte da `begin`: l'utente ha aspettato tutto quel tempo. I tentativi ripetuti dei rifiuti (interruttori del pensiero, `tools`) stanno dentro la stessa chiamata.

**Cosa legge `onEvent`** (forma OpenAI del chunk, in sola lettura):

| Campo | Effetto |
|---|---|
| `prompt_progress {total, cache, processed, time_ms}` (T6) | `promptProgress`; non chiude il prefill |
| `choices[0].delta.reasoning_content` o `.reasoning` non vuoti | fase `thinking`, pezzo + 1, caratteri, coda del pensiero |
| `choices[0].delta.content` non vuoto | fase `writing`; fra `<think>` e `</think>` resta `thinking` e il testo va nella coda (i marcatori non contano, come in `AnswerClock.onChunk`) |
| `choices[0].delta.tool_calls[].function` | fase `calling`, pezzo + 1, caratteri degli `arguments`, `name` in `toolNames` una volta |
| `choices[0].finish_reason` | `finishReason` (anche per `chatCollected`, che oggi lo perde) |
| `usage.prompt_tokens / completion_tokens` | esatti: `promptTokens`, `outputTokens`, `outputExact` |
| `timings.predicted_n` | token in uscita esatti e cumulativi (T6: a ogni pezzo) |
| `timings.prompt_n`, `cache_n` | `promptReread = prompt_n`; `promptTokens = prompt_n + cache_n` se `usage` non c'è |
| `timings.predicted_per_second` | velocità finale del server (l'ultima vince) |

Primo token = il primo delta **non vuoto** di qualunque tipo: un server può mandare un chunk col solo `role` prima del primo token vero, e quello non chiude il prefill. `chatCollected` ritorna esattamente il testo di oggi: il pensiero che riceve va solo al misuratore, mai nel testo che il runner rimanda al modello.

### Il servizio, nei suoi campi

- `Usage` (r. 987) cresce di campi nullable, additivi, col costruttore compatibile: `promptProcessed` (`prompt_n`), `promptCached` (`cache_n`), `predicted` (`predicted_n`), `promptTokensPerSecond`; e `Usage mergedOver(Usage? older)` (per campo vince l'ultimo non nullo). `chatStream` e `chatCollected` fondono invece di sostituire: con `timings_per_token` ogni chunk porta `timings`, e un chunk di soli `timings` dopo quello dell'usage oggi cancellerebbe `completion_tokens`.
- Le due chiavi T6 entrano nel corpo di `_postStream` (r. 381) con un `if (url == liveTimingsBaseUrl)` sull'url del tentativo; `liveTimingsBaseUrl` è un parametro del costruttore, default `LocalAiPresets.llamacppBaseUrl` (normalizzato come `baseUrl`), che solo i test cambiano. Se il task 3 di model-params (la mappa delle capacità per motore) entra prima, le due chiavi vanno nella colonna llamacpp di quella mappa invece dell'`if`.
- Diff atteso in `ollama_service.dart`: costruttore, `begin`/`end` con la variabile d'esito in tre metodi, `servedBy` in `_postStream`, una riga `onEvent` in due cicli, `onResponse` in `chat`, `Usage` + `_parseUsage`, le due chiavi. Circa 60 righe, nessun cambio di comportamento salvo la fusione dell'usage.

### Dove si aprono gli ambiti

| Dove | Riga (HEAD) | Come |
|---|---|---|
| risposta in chat | `ai_chat_controller.dart:3024` | `final scope = InferenceScope(ScopeKind.chat, owner: this)`; `await for (… in scope.bind(llm.chatStream(…)))`; il ripiego non in streaming (r. 3102) in `scope.run`; `closeScope` nel `finally`, dopo le statistiche finali |
| percorso `chat()` della pipeline | r. 2790 | `InferenceScope(ScopeKind.chat, owner: this).run(…)` |
| compito in chat | `_runAgent` r. 1878, `driver.drive` r. 1968 | `InferenceScope(ScopeKind.task, owner: this)` all'inizio; `state.activity.copyWith(inferenceScope: scope)` subito; ogni `AgentActivity.start` dentro `_runAgent` lo porta; `await scope.run(() => driver.drive(…))`; `closeScope` dopo il resoconto |
| compito in background | `background_agents_provider.dart:159` (`run:`) | il corpo in `InferenceScope(ScopeKind.background).run(…)`, uno per compito; planner, persone e sintesi ne fanno parte |
| ricerca | `research_controller.dart:223` | `await InferenceScope(ScopeKind.research).run(() => pipeline.run(…))` |

`AgentActivity` guadagna `InferenceScope? inferenceScope` e `DateTime? lastStepAt` (messo da `_applyStep`, r. 2470); `copyWith` li porta. `phaseLabel` (inglese, un solo lettore) lascia il posto a `run_card_text.dart`. Il controller prende `InferenceActivity? inferenceActivity` nel costruttore (default l'istanza; il provider a r. 731 passa `ref.read(inferenceActivityProvider)`) e legge `callOf`/`totalsOf` freschi a fine risposta e a fine compito. Nessuno stato del misuratore entra in `AiChatState`: i tick non toccano lo stato della chat (niente trappola di `copyWith` che azzera `error`).

## Chip e card

### Il chip (`InferenceChip`, testata)

`ConsumerWidget` accanto a `JarvisVoiceLine` (`ai_chat_panel.dart:512–513`, al posto di `_buildTelemetryLine`), `maxWidth: 190` con ellissi: la testata sta a 320 px. Legge lo snapshot, il proprietario (`ref.read(aiChatControllerProvider.notifier)`, identità stabile) e `inferenceTelemetryProvider.select((t) => (t?.averagePredictedTps, t?.requestsProcessing, t?.requestsDeferred))`. Testo e tooltip vengono da `inferenceView(...)`, pura. Numeri con `EngineProfile.formatRate` (≥ 10 interi, sotto una decimale con la virgola).

Quale chiamata: l'aperta di questa chat (`ownOpen`), altrimenti `current` degli altri, altrimenti lo stato a riposo.

| Stato | Condizione | Testo | Tono | Tooltip |
|---|---|---|---|---|
| legge | aperta, streaming, nessun primo token | «⏳ legge il contesto · 3 s» (T6: «· 41 % · 3 s») | indigo | «Il motore legge la richiesta prima della prima parola. Su DS4 può durare minuti.» + «un'altra chiamata è aperta: il motore le serve insieme o in fila» se ce n'è più d'una |
| in coda | come sopra e `requestsDeferred > 0` | «⏳ in coda · 5 s» | indigo | «llama.cpp ha tutte le sue richieste occupate: questa aspetta il turno.» |
| al lavoro | aperta, `chat()` | «⏳ al lavoro · 4 s» | indigo | «Richiesta senza flusso: la velocità si vede alla fine.» |
| riscalda | primo token, velocità non ancora | «⚡ ragiona…» / «scrive…» / «prepara write_file…» | indigo | «Prima misura fra mezzo secondo.» |
| scrive | velocità | «⚡ ~41 tok/s · ragiona» / «· scrive» / «· strumento»; esatta su llama-server con T6: «41 tok/s» | indigo | «Ultimi 2 s, stimata dal flusso (o: contata dal server) · ~1,2k token finora · prima parola dopo 3 s · Qwen (llama.cpp) · qwen3.8-27b» + «· riserva» |
| silenzio | `silentFor` | «⚡ in silenzio da 4 s» | ambra | «Il motore non manda token da 4 s: può preparare una chiamata a strumento (Ollama la manda tutta insieme) o essersi fermato.» |
| occupato | nessuna chiamata aperta nell'app, `requestsProcessing > 0` | «⏳ motore occupato» | bianco 50 % | «llama.cpp serve una richiesta che non viene da questa app.» |
| ultima | `lastCompleted` | «⚡ ultima 47 tok/s» («~» se stimata) | bianco 50 % | «Ultima risposta: 1,2k token in 26 s · qwen3.8-27b · misurata dal server» (o «dall'app») |
| media | nessuna chiamata in questa sessione, `averagePredictedTps` | «⚡ media 47 tok/s» | bianco 50 % | «Media di llama.cpp dall'avvio del server (/metrics).» |
| nascosto | niente di tutto questo | — | — | — |

Per una chiamata non di questa chat la parola della fase lascia il posto all'origine (D9): «⚡ ~41 tok/s · in background», «⏳ legge il contesto · ricerca», «⚡ ultima 47 tok/s · altra chat». Origine: `ScopeKind.background` «in background», `research` «ricerca», `chat`/`task` di un altro proprietario «altra chat», ambito nullo «altro».

### L'attesa in chat (`ReplyWaitIndicator`)

«Sto pensando…» (`_buildTypingIndicator`, r. 845, visibile fino alla prima parola) diventa una foglia sul misuratore, sulla chiamata aperta di questa chat:

- nessuna chiamata ancora (l'instradamento viene prima): «Sto pensando…»;
- legge: «Legge il contesto… 3 s» (T6: «· 41 %»);
- in coda: «In coda dietro una ricerca… 5 s» (l'origine di `current`, se è di altri; altrimenti «dietro un'altra richiesta»);
- `chat()`: «Al lavoro · 4 s · la velocità si vede alla fine».

Dalla prima parola in poi parla la bolla, come oggi.

### La card del compito (`NeuralDashboard`)

La card esterna (spina, bordo, autopilota, orologio di 1 s) si ricostruisce come oggi su `AgentActivity` e sull'orologio, e smette di guardare `inferenceTelemetryProvider`. Le righe vive sono `RunCardLive(activity: a, compact: …, tailChars: …)`, una foglia che ascolta il misuratore e legge `snapshot.callOf(a.inferenceScope)`: mai una chiamata che non sia della sua run. Un `LayoutBuilder` **fuori** dall'`IntrinsicHeight` (dentro lancerebbe) decide `compact` (contenuto < 300 px) e quanti caratteri tiene la coda del pensiero (`(larghezza − 40) / 6,2`). Le righe riscritte usano `AppIcons`; le voci che mancano entrano in un blocco in `app_icons.dart` (`contextWindow` = `layers`, `shieldCheck`, `shieldAlert`, `bookOpen`, `filePlus`, `codeMap` = `map`, `externalLink`).

**Riga 1 — dove è la run.** Icona + etichetta (la spina ne prende il colore) + «passo N» (N = `stepCount + 1` mentre lavora, «N passi» a compito fatto) + tempo a destra. Badge ambra «riserva» se la chiamata è servita dalla riserva, «al limite» se l'ultima chiamata ha `finishReason == 'length'` (tooltip: «L'ultima chiamata si è fermata al tetto di 16 384 token»). Etichetta `Flexible` con ellissi.

| Situazione | Etichetta | Icona · spina |
|---|---|---|
| `waitUntil != null` | «aspetta il motore» | `hourglass` · ambra |
| chiamata della run aperta, `reading` | «legge il contesto» | `hourglass` · indigo |
| `thinking` | «ragiona» | `brain` · viola |
| `writing` | «scrive» | `edit` · verde |
| `calling` | «prepara write_file» (l'ultimo di `toolNames`), altrimenti «prepara uno strumento» | `edit` · ciano |
| ultima chiamata chiusa dopo `lastStepAt` (gli strumenti girano) | per l'ultimo strumento: «esegue il comando» (`run`), «verifica» (`verify`), «salva il file» (`write_file`/`edit_file`), «legge il file» (`read_file`), «usa `<tool>`»; senza nomi «esegue gli strumenti» | `terminal` / `shieldCheck` / `edit` / `fileText` / `activity` · ciano o ambra |
| altrimenti, da `AgentPhase` | `stepCount == 0` «avvio»; thinking «valuta» · writing «ha scritto» · running «ha eseguito» · verifying «verifica» · done «fatto» | come oggi |

La riga del file (`fileCode` + percorso monospace con ellissi) resta com'è, sotto la riga 1: i percorsi sono lunghi e già testati.

**Riga 2 — il motore, adesso.** Un `Wrap(spacing 12, runSpacing 4)`:

| Metrica | Testo | Tooltip |
|---|---|---|
| velocità | «⚡ ~41 tok/s» · «⏳ legge il contesto 3 s» (T6 «· 41 %») · «⏳ in coda 5 s» · «in silenzio da 4 s» (ambra) · fra due chiamate «ultima ~47 tok/s» | «Ultimi 2 s, dal flusso» / «contata dal server» / «misurata dal server» |
| token della chiamata | «~1,2k tok» (nascosto in compatto, va nel tooltip della velocità) | «Questa chiamata: ~1,2k token generati, stimati dai pezzi arrivati · 38k di contesto» |
| contesto | «▦ 38k/65,5k» (bianco < 80 %, ambra ≥ 80 %, rosso ≥ 95 %) | «38 412 di 65 536 token (59 %) · finestra dichiarata dal server (/slots)» o «… dallo script di avvio» · «dell'ultima chiamata» se non è quella in corso |
| GPU | «▣ 99% · 24G/32G ↗» | invariato: apre Grafana |

Il contesto si nasconde se la finestra non è nota (Ollama) o se nessuna chiamata ha ancora detto i suoi token di prompt.

**Riga 3 — il lavoro della run.** «2 scritti · 19 letti · mappa ×3 · 1 comando · verifica in sospeso · token 182k → ~9,4k» (`ValueKey('activity.mapLookups')` resta). Tooltip dei token: «Somma delle 11 chiamate del compito: 182k token di contesto, riletti 41k (il resto era in cache), ~9,4k generati.» Senza `promptReread`: «… di contesto (con la cache il motore ne rilegge solo una parte), …».

**Riga 4 — il ragionamento** (sezione dopo). **Riga 5** — l'autopilota, com'è oggi.

**A 320 px.** Il contenuto è largo 268 px (margini 12 + 12, spina 4, padding 12 + 12): i token della chiamata vanno nel tooltip, il resto va a capo. Test a 320 × 800 con tutti i dati, un percorso lungo, un nome di strumento lungo e la riga dell'autopilota: nessuna eccezione di overflow.

```
largo, mentre ragiona
▌ 🧠 ragiona · passo 12                                         3:41
▌ ▤ lib/features/ai_assistant/widgets/chat/neural_dashboard.dart
▌ ⚡ 41 tok/s   ~380 tok   ▦ 14k/65,5k              ▣ 99% · 24G/32G ↗
▌ 2 scritti · 19 letti · mappa ×3 · 1 comando · token 182k → ~9,4k
▌ 🧠 sta ragionando · 12 s  «…quindi il test deve coprire il caso vuoto»  ›
▌ Autopilota · segmento 2 di 8 · 12 di 90 min

320 px, mentre legge il contesto
▌ ⏳ legge il contesto · passo 13   3:52
▌ ⏳ legge il contesto 3 s · 41 %
▌ ▦ 14k/65,5k   ▣ 99% · 24G/32G ↗
▌ 2 scritti · 19 letti · mappa ×3
▌ 1 comando · token 182k → ~9,4k
```

### La riga sotto la risposta (`AnswerStats`, `AnswerMeta`)

- Nuovo campo persistito facoltativo `measuredTokensPerSecond` (JSON `'measuredTokensPerSecond'`; una cronologia vecchia si legge come prima). Mentre `live` è la velocità degli ultimi 2 s, a fine chiamata la `finalTokensPerSecond` quando non è del server (quella va in `reportedTokensPerSecond`, come oggi). Un campo solo invece di due (scelta mia).
- `tokensPerSecond` = `reported` → `measured` → il calcolo di oggi (messaggi vecchi).
- `AnswerClock.snapshot(..., InferenceCallSnapshot? call)`: con la chiamata prende i token calibrati (`estimatedTokens`), quelli esatti quando li ha, i token di prompt e la velocità; l'orologio tiene i tempi (prima parola, ragionamento, totale). Senza chiamata (i finti dei test) fa quello di oggi.
- Tooltip di `AnswerMeta`: «Velocità: 41 tok/s (ultimi 2 s, dall'app)» dal vivo; poi «(misurata dal server)», «(misurata dall'app)», «(stimata dall'app)». I token stimati: «stimati dal flusso: il server non li ha riportati». La regola del «~» di `answerMetaLine` non cambia.
- **Resoconto del compito** (r. 2223): `AnswerStats(totalMs, promptTokens: totals.promptTokens, completionTokens: totals.exact ? totals.outputTokens : null, estimatedTokens: totals.outputTokens, measuredTokensPerSecond: totals.generationRate, model)` → «~4,1k token · ~38 tok/s · 3 min 41 s». Senza totali (finti dei test) resta la regola di oggi. Il registro dei costi non cambia (i compiti passano da `RunMeta`).

## Reasoning in card

**Da dove viene.** La coda del pensiero è quella della chiamata della run: `reasoning_content`/`reasoning` dei delta, più il `<think>` scritto nel content dai modelli che non separano. Ripiego: `activity.reasoning` (il `<think>` dell'ultimo passo, oggi riempito e mai letto). Su llama-server è la prima volta che il pensiero dell'agente si vede.

**Riga 4, chiusa.** Visibile quando la chiamata della run ragiona, oppure finché l'ambito ha un pensiero (`thoughtOf(scope)`) e la run lavora ancora. Dal vivo: «🧠 sta ragionando · 14 s» seguito dall'ultima riga non vuota della coda; dopo: «🧠 ha ragionato · 41 s ›», più attenuata. Corsivo, 11 px, bianco 55 %, una riga. Per far vedere la parola che il modello sta scrivendo, `tailLine(text, maxChars)` (pura) tiene gli ultimi `maxChars` caratteri dell'ultima riga con «…» in testa; `maxChars` viene dal `LayoutBuilder` della card. Niente `TextAlign.end` con `softWrap: false`: l'esito sul taglio dipende dal motore del testo.

**Riga 4, aperta.** Un tocco la sostituisce **sul posto** con `ReasoningPanel(key: ValueKey(thought.callId), reasoning: thought.text, live: thought.live, initiallyExpanded: true, thinkingMs: …)`: lo stesso widget della bolla, corpo al più 300 px, ancorato in basso mentre è vivo, con la sfumatura in alto, dentro il `ValueListenableBuilder` della foglia, quindi continua a scorrere. Aperta una volta, resta aperta per tutta la run: la chiamata dopo che ragiona ne apre una nuova (chiave nuova), espansa. `ReasoningPanel` prende un solo parametro facoltativo in più, `ValueChanged<bool>? onExpandedChanged` (scelta mia): quando l'utente lo richiude dalla sua testata, la card torna alla riga chiusa. Nessun foglio modale: coprirebbe la chat e verrebbe spinto su un `Navigator` che in `panel_window.dart` vive sotto un altro `ProviderScope`.

**Quanto resta.** Il pensiero dell'ambito si sostituisce solo quando la chiamata successiva manda il suo primo pezzo di pensiero, e sparisce con `closeScope`. Così durante gli strumenti si rilegge ancora «ha ragionato», e una chiamata che non pensa non lo cancella.

**Fuori da qui.** Tenere il pensiero di ogni passo nel suo messaggio (oggi si perde su llama-server) è un'altra responsabilità (Fuori scopo).

## Backend

| | llama-server (llamacpp `:8081`, b11081) | Ollama 0.40.3 `/v1` | ds4 (binario vivo, luglio) | custom |
|---|---|---|---|---|
| velocità viva | dal flusso; con T6 token esatti | dal flusso, stimata | dal flusso, stimata | dal flusso, stimata |
| pezzi per token | ~1 [inf: la prova dal vivo misura `k`]; con MTP un pezzo può portare fino a 4 token [inf] | più token per delta; una chiamata a strumento in un delta solo | [inf] | — |
| pensiero | `reasoning_content` (`reasoning_format` auto) | `reasoning` | separato [src] | l'uno o l'altro |
| token esatti | `timings.predicted_n` a ogni pezzo (T6), `usage` alla fine | `usage` alla fine con `include_usage` [inf] | [inf] | se li manda |
| prompt | `usage.prompt_tokens` + `timings.prompt_n` (riletti) e `cache_n` | `usage.prompt_tokens` | [inf] | `usage` |
| lettura del prompt | `prompt_progress` con `return_progress` (T6) | — | — | — |
| velocità finale | `timings.predicted_per_second` (server) | dell'app: token / tempo di generazione | dell'app | dell'app |
| finestra (D13) | `/slots` `n_ctx` 65 536 (visto nel brief), poi `/props`, poi 65 536 (`qwenctl -c 65536`); 4 slot su un pool KV condiviso | nascosta (dipende dalla VRAM, `/v1` non la dice) | 100 000 (`ds4-server.sh --ctx 100000`) | `/slots` se risponde, altrimenti nascosta |
| `/metrics` | media dall'avvio, `requests_processing/deferred` | — | — | — |
| chiavi in più nel corpo | `timings_per_token`, `return_progress` | nessuna | nessuna | nessuna (un OpenAI vero risponde 400) |
| stallo tipico | raro | chiamata a strumento trattenuta: silenzio vero sul filo | intervalli irregolari a 2,4 tok/s: soglia adattiva | — |

**Forma di `prompt_progress`** [inf finché la prova dal vivo non la vede]: `{total, cache, processed, time_ms}`, in un chunk con `choices` vuoti o con un delta vuoto (il manico lo legge in cima, prima dei `choices`). Si assume che `processed` includa la cache: `fraction = (processed − cache) / (total − cache)`, la parte che la GPU sta davvero rileggendo, cioè l'attesa che l'utente vede. La prova dal vivo stampa primo e ultimo evento; se l'ultimo non ha `processed == total`, la formula diventa `processed / (total − cache)` e il test puro si aggiorna con lei.

**`ContextWindowService.windowFor(url) → Future<ContextWindow?>`** (`tokens`, `source`: server o preset): fetcher iniettabile come `MetricsFetcher`, timeout 1 s, cache per url per 10 minuti invalidata al primo errore (i riavvii di `qwenctl` possono cambiare `-c`), solo url di loopback, non lancia mai. `contextWindowProvider` è un `FutureProvider.autoDispose.family<ContextWindow?, String>` sull'url della chiamata della run, o `settings.aiTarget.baseUrl` prima della prima chiamata.

**`/metrics` dopo (D10).** `InferenceTelemetry` tiene totali, `requestsProcessing`, `requestsDeferred`, draft; `hasData` diventa `averagePredictedTps != null || requestsProcessing != null`; `read()` ritorna `t.hasData ? t : null`. Il polling di 3 s resta, col suo effetto collaterale noto (svuota il secchio anche a Prometheus); spostare occupato/in coda su `/slots` (`is_processing`, nessun reset) è un seguito.

**Lo strumento `status` dell'agente** (`_systemStatus`, r. 614): la riga viene da una funzione pura nuova, `inferenceStatusLine(InferenceActivitySnapshot, InferenceTelemetry?)` in `system_status_report.dart`: «Inference: last answer 47.0 tok/s on qwen3.8-27b (server-measured)» (o «measured by the app», «estimated»), altrimenti «Inference: llama.cpp average since server start 47.0 tok/s», altrimenti «Inference: local LLM speed unknown»; più «; busy: 1 call open» dallo snapshot o «; llama.cpp busy with a request from outside the app» da `/metrics`.

## Prestazioni

| Cosa | Cadenza | Costo | Ridisegna |
|---|---|---|---|
| `onEvent` per pezzo | ~70/s su Qwen | O(1): qualche lettura di mappa, contatori, misuratore, coda con taglio ammortizzato (buffer ≤ 12 000 caratteri, tagliato a 6 000) | niente |
| tick del misuratore | 4 Hz, solo con una chiamata aperta e un ascoltatore | uno snapshot (una stringa ≤ 6 KB) se qualcosa è cambiato, comunque ogni quarto tick (tempo e silenzio si muovono senza pezzi) | chip, righe vive della card, indicatore d'attesa, pannello del pensiero se aperto |
| `begin`/`end` | per chiamata | pubblicati subito se l'ultima pubblicazione ha più di 250 ms, altrimenti al tick | le stesse foglie |
| card esterna | 1 Hz (orologio) e a ogni passo | come oggi | la card |
| spina | 60 fps | — | solo il suo `RepaintBoundary` |
| pannello della chat | come oggi in chat (20 Hz di messaggi); **non** più ogni 3 s per `/metrics` | — | lista dei messaggi |

Regole, da controllare in review:

1. Un pezzo non notifica mai. Massimo 4 notifiche al secondo, qualunque sia la velocità del modello.
2. Senza ascoltatori niente timer: i lettori fuori dall'albero (`_systemStatus`, `callOf` del controller) ricevono uno snapshot costruito alla lettura. `removeListener` ferma il timer quando l'ultimo ascoltatore se ne va: un test che smonta l'albero non lascia timer pendenti. Il timer nasce nella zona di chi ascolta (`addListener` la tiene), così nei `testWidgets` lo guida il tempo finto.
3. `inferenceActivityProvider` si fa `ref.watch` solo per avere l'istanza; il `ValueListenableBuilder` sta nella foglia. `AiChatPanel` e `MessageBubble` non ascoltano il misuratore. La bolla tiene il suo limite di 50 ms (`kStreamRepaintMs`).
4. Il pannello non fa più `ref.watch(inferenceTelemetryProvider)`: il chip lo fa per sé, con un `select` di tre campi. Il commento di r. 208 si aggiorna.
5. Ciò che si ricostruisce a 4 Hz è piccolo: una `Row` (chip), un `Wrap` di ≤ 4 metriche e una riga di testo (card), una riga (attesa). Il pannello del pensiero aperto disegna ≤ 6 000 caratteri (~1–2 ms), come oggi nella bolla.

Misura: un test conta le ricostruzioni dell'elemento di `AiChatPanel` (con `debugOnRebuildDirtyWidget`) durante 20 pubblicazioni del misuratore: zero. In `--profile`, quando l'utente lancerà l'app, si guarda un compito di un minuto con DevTools: nessun frame oltre i 16 ms dovuto a card o chip (non si può fare in questa sessione).

## Test

Prima rossi, poi il codice, nell'ordine del piano. Nessuna chiamata a un modello fuori dalla prova dal vivo; i finti `HttpServer` nello stile di `ollama_service_stream_usage_test.dart`.

**Misuratore, puro** — `test/core/services/inference_activity_test.dart` (orologio iniettato, `frame: Duration.zero` pubblica subito):
- velocità: 50 tok/s costanti → 50 ± 1 dopo 3 s; 50 → 20 tok/s → entro il 37 % dello scarto dopo 2 s, entro il 5 % dopo 6 s; un blocco di 10 token a Δt = 0 non legge mai oltre il doppio del vero; null in riscaldamento; mai un numero sotto 0,5; **in silenzio il valore resta quello dell'ultimo pezzo** finché la soglia non lo nasconde;
- stallo: 2,5 s di silenzio dopo 50 tok/s → `silentFor`, velocità null; dopo uno stream tipo ds4 (EWMA ~0,8 s, soglia 3,2 s) gli stessi 2,5 s no;
- stima: stream a un token per pezzo → `k ≈ 1`; 3 token per delta con usage → la chiamata dopo stima entro il 5 %; un delta di strumento da 3 000 caratteri → contato dai caratteri, e `k` non impara da quella chiamata; senza usage resta «~»; passaggio stima → esatto (usage, o `predicted_n` per pezzo) senza salto della velocità;
- fasi: pensiero → `thinking`, testo → `writing`, strumenti → `calling` + `toolNames`; `<think>` nel content → `thinking`; il chunk col solo `role` non chiude il prefill; coda ≤ 6 000 caratteri con 50 000 in ingresso, tiene la fine;
- usage, `prompt_n + cache_n` senza usage, `promptReread`; `prompt_progress` → `PromptProgress.fraction` sulle due forme;
- reset: la seconda chiamata parte da 0, velocità null, `reading`; `lastCompleted` è la prima; un errore non la sostituisce, un annullamento sotto 32 token nemmeno; `end` due volte non fa danni;
- ambiti: `run` e `bind` attribuiscono (anche un `async*` ascoltato nella zona, e il suo `finally` all'uscita dall'`await for`); due ambiti insieme; `current` appiccicosa; `ownOpen`; totali sommati, `exact`, `generationMs` senza prefill; `thoughtOf` sopravvive a una chiamata che non pensa; `closeScope` pota; tetto di 32;
- `test/core/services/inference_activity_throttle_test.dart` (`testWidgets`, tempo finto: `fake_async` non è una dipendenza diretta): 1 000 pezzi in 2 s con un ascoltatore → ≤ 9 notifiche; `begin` su un misuratore quieto pubblica subito; nessun timer senza ascoltatori; togliere l'ultimo lo ferma; nessun timer pendente a albero smontato.

**Servizio** — `test/core/services/ollama_service_activity_test.dart`, un `InferenceActivity` nuovo iniettato:
- `chatStream`: pensiero, testo, usage → fasi, token esatti alla fine, `finalTokensPerSecond` dai `timings`; il testo emesso è identico a oggi;
- `chatCollected`: il pensiero (non nel testo ritornato) arriva alla coda; strumenti → `calling` e nomi; `finish_reason` registrato;
- `chat`: una chiamata `streaming: false`, `onResponse` con usage; con `timings` diventa `lastCompleted`, senza no;
- consumatore che esce con `break` → `cancelled`, non `error`; `CancelToken` → `cancelled`; 500 → `error` e `lastCompleted` invariata; risposta vuota di `chatCollected` → `error`;
- riserva (primario rifiutato) → una chiamata, `servedBy` sulla riserva, `reserve`;
- `scope.bind(chatStream)` e `scope.run(chatCollected)` attribuiscono; `buildOllamaChat` dentro `scope.run` anche (il percorso dell'agente);
- T6: le due chiavi nel corpo **solo** quando l'url del tentativo è `liveTimingsBaseUrl` (parametro del costruttore, default `LocalAiPresets.llamacppBaseUrl`: il test lo punta al suo `HttpServer` su porta casuale, come `ollama_service_thinking_test.dart`, perché la 8081 può essere del llama-server vero), e mai alla riserva su un altro url; `timings.predicted_n` per pezzo → `outputExact` a metà stream; un chunk `prompt_progress` → `promptProgress`; **un chunk di soli `timings` dopo quello dell'usage tiene `completion_tokens`** (`Usage.mergedOver`);
- `ollama_service_stream_usage_test.dart`, `ollama_service_reasoning_test.dart`, `ollama_service_thinking_test.dart` invariati e verdi.

**Finestra** — `test/core/services/context_window_service_test.dart`: `/slots` `n_ctx`; `/slots` 404 → `/props` `default_generation_settings.n_ctx`; tutti e due giù → preset (65 536, 100 000); url di Ollama → null; JSON malformato → preset; timeout → preset; cache (un fetch in due letture); non loopback → null senza fetch.

**Widget**
- `test/features/ai_assistant/inference_chip_test.dart`: ogni riga della tabella del chip, le origini, «ultima» e «media» col loro prefisso, l'invariante «niente 0 tok/s» e «niente numero nudo non vivo» su tutti gli stati; `ReplyWaitIndicator` nei quattro casi; nascosto senza dati; il timer muore allo smontaggio.
- `test/features/ai_assistant/neural_dashboard_test.dart` (riscritto in italiano, `ProviderScope` con l'override di `inferenceActivityProvider`): ogni etichetta della tabella delle fasi; «passo 3», «2 scritti», «19 letti», «3 comandi», «verifica in sospeso»; riga 2 con e senza velocità, «in silenzio», «ultima»; contesto nascosto con un url di Ollama e colorato a 80/95 %; badge «riserva» e «al limite»; la chiamata di un altro ambito non si vede; la riga del pensiero solo con un pensiero, un tocco → `ReasoningPanel` espanso con la coda, la sua testata la richiude; **320 × 800 con tutti i dati → nessun overflow**; l'orologio si chiude allo smontaggio (resta il test di oggi).
- `test/features/ai_assistant/run_card_text_test.dart` (puro): etichette, plurali, `tailLine`, tooltip della cache con e senza `promptReread`.
- `test/features/ai_assistant/reasoning_panel_test.dart`: `onExpandedChanged` chiamato al tocco della testata.
- `test/features/ai_assistant/models/answer_stats_test.dart`: precedenza reported > measured > calcolata; «~» con measured e senza usage; JSON avanti e indietro, la cronologia vecchia senza la chiave; **accordo**: per una chiamata finita, il numero dell'«ultima» del chip e quello della riga sono lo stesso double.
- `test/features/ai_assistant/answer_meta_test.dart`: le parole della fonte.
- `test/features/ai_assistant/ai_chat_controller_inference_test.dart`: una risposta in chat apre un ambito `chat` di questo controller e lo chiude; un compito apre `task`, `activity.inferenceScope` impostato, il resoconto ha «~… token · ~… tok/s» dai totali; **conteggio build**: 20 pubblicazioni del misuratore, zero ricostruzioni di `AiChatPanel` (con `chat_send_harness.dart`).
- Aggiornati: `agent_activity_test.dart` (via `phaseLabel`, `copyWith` di `inferenceScope`/`lastStepAt`), `inference_telemetry_service_test.dart` (via le aspettative sui gauge, r. 57–58, 77, 108), `engine_profiles_test.dart` («media»), `system_status_report_test.dart` (`inferenceStatusLine`).

## Prova dal vivo

`test/live/inference_activity_live_test.dart`, `@Tags(['live'])`, saltata senza `TELEMETRY_LIVE=1`, come `research_live_check_test.dart`:

```bash
TELEMETRY_LIVE=1 flutter test test/live/inference_activity_live_test.dart
```

Condizioni: llama-server del preset llamacpp su 127.0.0.1:8081 (`~/ai/scripts/qwenctl`), **app non lanciata** dalla prova (se un'istanza release è aperta, che non stia rispondendo: la GPU regge una inferenza per volta), nessun'altra chiamata al modello. Un `OllamaService` vero col suo `InferenceActivity` nuovo e un ascoltatore che registra ogni snapshot pubblicato. Circa 25 s di GPU.

1. `GET /slots` e `GET /props`: stampa i due `n_ctx` (D13).
2. Chiamata A: prompt di ~6 000 token (un paragrafo ripetuto), `thinking: false`, `maxTokens: 200`, `chatStream`. Asserisce: uno snapshot con `tokensPerSecond > 0` **prima** della fine; con T6 uno snapshot a metà con `outputExact`; almeno un `promptProgress`; dopo la fine `promptTokens != null` e `outputExact`. Stampa: velocità viva mediana, finale del server e finale dell'app; pezzi per token (`k`) e caratteri per token (`c`); prima parola; primo e ultimo `prompt_progress` (fissa la formula di `fraction`).
3. Subito dopo la fine di A, `GET /metrics` due volte a 50 ms: stampa `predicted_tokens_seconds` delle due letture con l'ora. Se la prima è > 0 e la seconda 0, il secchio si svuota alla lettura (Causa 2) — **stampato, non asserito** (scelta mia): Prometheus o l'istanza release possono leggere in mezzo, e il design non dipende da quel fatto (i gauge spariscono comunque).
4. Chiamata B: lo stesso prompt di A, `maxTokens: 50`: stampa `usage.prompt_tokens` e `timings.prompt_n`. Con la cache `prompt_n` ≪ `prompt_tokens` è la prova del D14.
5. Chiamata C: prompt breve, pensiero acceso, `chatCollected`, `maxTokens: 400`: asserisce che la fase `thinking` è stata vista e che la coda non è vuota, mentre il testo ritornato non contiene il pensiero.

I numeri vanno nel report e nell'«Esito» del design in `docs/`. Ollama e ds4 non sono in questa prova (non convivono sulla GPU con Qwen): stessa prova con `TELEMETRY_LIVE_URL`, quando girano, come seguito.

## Rischi

| # | Rischio | Mitigazione |
|---|---|---|
| R1 | Un pezzo non è un token (delta multi-token di Ollama, chiamate a strumento trattenute, MTP) | `max(pezzi·k, caratteri/c)` calibrato; «~» su ogni stima; esatto alla fine; con T6 esatto dal vivo su llama-server; `k` non impara dai blocchi di strumento |
| R2 | `ollama_service.dart` lo sta modificando un altro agente; model-params tocca `_postStream`, `chat` (task 1) e le firme (task 3) | il task 2 parte solo a lavoro parallelo in `main` (precondizione, come model-params); diff di ~60 righe; il parsing vive nel manico, quindi un cambio al parsing del servizio non confligge; le chiavi T6 vanno nella mappa delle capacità se quella entra prima |
| R3 | `onEvent` legge il chunk diversamente dal servizio (un nome nuovo del campo del pensiero) | il test del servizio passa una sola fixture a entrambi e controlla insieme testo emesso e pezzi contati |
| R4 | Attribuzione persa (una chiamata cominciata fuori dal suo ambito) | test sui percorsi veri (`bind` della chat, `run` attorno a `driver.drive`, `buildOllamaChat` nell'ambito, ricerca, background); una chiamata senza ambito accende comunque il chip («· altro») e la card non la mostra |
| R5 | Il singleton lascia stato fra i test | i test che guardano il misuratore iniettano un'istanza nuova; calibrazione per istanza; senza ascoltatori niente timer |
| R6 | Due stream insieme (Ollama in parallelo, 4 slot di llama-server) | `current` appiccicosa per il chip; la card mostra solo il suo ambito; «in coda» solo da `requests_deferred`, un fatto del server (scelta mia) |
| R7 | ds4 a 2,4 tok/s: velocità rumorosa, intervalli irregolari | riscaldamento (0,5 s, 4 token), soglia di stallo adattiva |
| R8 | Costo di ricostruzione che torna nel pannello | solo foglie in ascolto (regola di review), test del conteggio build, `RepaintBoundary` sulla spina |
| R9 | `LayoutBuilder` dentro `IntrinsicHeight` lancia | `LayoutBuilder` fuori, `compact` e `tailChars` passati giù; il test a 320 px lo copre |
| R10 | Il design delle Impostazioni AI (model-params) legge «tok/s dal vivo da `/metrics` di Qwen» per la stima di durata | il campo `predictedTokensPerSecond` sparisce in questo lavoro: quella stima deve leggere `averagePredictedTps` (o `lastCompleted` per l'url llamacpp). Da segnalare a chi esegue quel piano; il gate `flutter analyze` lo scopre al rebase comunque |
| R11 | La forma di `prompt_progress` o dei `timings` per pezzo non è quella attesa sulla b11081 | il manico tollera l'assenza; la prova dal vivo la vede; se manca, T6 si ferma lì e restano le stime, senza regressioni |
| R12 | Il secchio di `/metrics` resta svuotato per Prometheus dal polling dell'app | nessun lettore del gauge nell'app; spostare occupato/in coda su `/slots` è un seguito |

## Fuori scopo

- Pannelli Grafana; un gauge Prometheus della velocità viva esportato dall'app (`metrics_providers.dart`, :9464), valido per tutti i motori: chiede l'ok.
- I parametri del modello nelle Impostazioni (design separato in corso); `speedLine` cambia solo per togliere il secchio (D17).
- Ollama `/api/ps` e `context_length` (darebbe a Ollama la sua metrica di contesto).
- Occupato/in coda da `/slots` invece che da `/metrics`.
- Tenere il pensiero di ogni passo agente nel suo messaggio.
- Ambiti propri per architetto e automazioni (oggi «· altro»); la stessa prova dal vivo su Ollama e ds4.
- Android: la card e il chip si vedono uguali, ma non si provano lì in questo lavoro.

## Piano

Il piano completo, con file, interfacce, test rossi per primi e messaggi di commit, è `../plans/2026-10-20-live-telemetry.md`. Sei task, una responsabilità ciascuno (il secondo in due commit), gate verdi dopo ognuno (`dart format lib test && flutter analyze && flutter test`), `merge --no-ff`, nessun push senza ok esplicito.

| # | Task | Dipende da |
|---|---|---|
| 1 | Il misuratore: manico, snapshot, velocità, stallo, stima, ambiti, provider | — |
| 2 | Il client lo alimenta (`chat`, `chatStream`, `chatCollected`, riserva, usage fuso) e llama-server conta i token dal vivo (T6) | 1 e il lavoro parallelo su `ollama_service.dart` in `main` |
| 3 | Gli ambiti nella chat, nei compiti, nella coda e nella ricerca; la riga sotto la risposta e il resoconto del compito | 2 |
| 4 | La card: finestra di contesto, righe vive, ragionamento sul posto, `RepaintBoundary` | 3 |
| 5 | Il chip e l'attesa in chat; via i gauge, lo strumento `status`, le Impostazioni | 3 (∥ 4) |
| 6 | Prova dal vivo, design in `docs/` con l'Esito, una riga nei fatti di `.claude/CLAUDE.md` | 4, 5 |

Ordine: 1 → 2 → 3 → (4 ∥ 5) → 6. Fra il 3 e il 4 la riga sotto la risposta e il resoconto sono già giusti e niente regredisce: ci si può fermare lì.

## Esito (2026-10-22)

Costruito in sei task su `feat/live-inference-meter` (`41ed6f6e` … questo
commit), ognuno con la sua revisione e, dove serviva, i suoi giri di
correzione; il sesto è la prova dal vivo e i documenti. Nessuna dipendenza
aggiunta (`git diff main...HEAD -- pubspec.yaml pubspec.lock` è vuoto),
`lib/main.dart` non toccato, nessun lettore mostra più un numero di
`/metrics` come velocità di adesso.

### Consegnato

| Task | Commit | Cosa |
|---|---|---|
| 1 | `41ed6f6e`, `ca5968ab`, `45ea602d` | `InferenceCall` (`RateMeter`, `TokenCalibration`, `PromptProgress`, snapshot), `InferenceActivity` (ambiti per zona, orologio a 250 ms solo con un ascoltatore e una chiamata aperta, 32 ambiti), `inferenceActivityProvider` |
| 2 | `1a875a0b`, `aff998fc` | `OllamaService` tocca il manico in `chat`, `chatStream`, `chatCollected` (riserva compresa, `Usage.mergedOver`); `timings_per_token` e `return_progress` solo all'url `liveTimingsBaseUrl` |
| 3 | `b2a45ecc`, `916f17c6`, `aea1a9de` | ambiti in chat, compito, coda e ricerca; `AnswerStats.measuredTokensPerSecond` (riportata → misurata → calcolata); resoconto del compito dai totali dell'ambito |
| 4 | `3ffcadac`, `cf0cf681`, `424611c0` | `ContextWindowService` (`/slots` → `/props` → preset), `RunCardLive`, ragionamento sul posto, `RepaintBoundary` sulla spina |
| 5 | `2960f3a4`, `1dd0b93c` | `InferenceChip`, `ReplyWaitIndicator`, via i due gauge da `InferenceTelemetry`, `speedLine` dice «media», `inferenceStatusLine` dello strumento `status` |
| 6 | `test(llm): a live check…` e questo commit | `test/live/inference_activity_live_test.dart`, questo Esito, la riga nei fatti di `.claude/CLAUDE.md` |

### Prova dal vivo

llama-server `b11081-161755f29`, Qwen3.8-27B (`qwen3.8-27b`), 4 slot,
`-c 65536`, GPU libera, nessuna app in ascolto:

```bash
TELEMETRY_LIVE=1 flutter test test/live/inference_activity_live_test.dart
```

Due giri (il secondo dopo aver corretto l'ultimo passo della prova, che
leggeva lo snapshot pubblicato prima del tick di chiusura), ~11 s di GPU
l'uno, 5 test verdi. I numeri sono del secondo giro, il primo fra parentesi
dove differisce. Il misuratore è un `InferenceActivity` nuovo con un
ascoltatore che registra ogni snapshot pubblicato: quello che il chip e la
card avrebbero mostrato.

1. **Finestra (D13).** `/slots[0].n_ctx` 65 536, `/props
   default_generation_settings.n_ctx` 65 536, `ContextWindowService` →
   `ContextWindow(65536, server)`.
2. **Chiamata A** (prompt di 6 063 token, `thinking: false`, `maxTokens:
   200`, `chatStream`). Primo token dopo 5 738 ms (prefill a 1 144,7 tok/s),
   77 token esatti (`usage.completion_tokens` = `timings.predicted_n` = 77;
   92 nel primo giro), `finish_reason` «stop», generazione 1 814 ms.
   **Velocità viva**: mediana 40,9 tok/s su 6 snapshot con un numero (min
   32,0, max 46,3); finale del server (`timings.predicted_per_second`) 40,7;
   finale dell'app (token / generazione) 42,4. Primo giro: 38,3 viva, 38,4
   server, 38,9 app. A +6 752 ms lo snapshot diceva «41 tok · 40,8 tok/s»
   mentre `/metrics` avrebbe detto 0 fino alla fine. `outputExact` vero dal
   primo pezzo (T6: `timings.predicted_n` a ogni chunk). Calibrazione dopo
   A: `k` 1 → 1,007 token per pezzo (su llama-server un pezzo è un token),
   `c` 4 → 4,396 caratteri per token (questa chiamata 4,79). Prima parola
   «Il». 16 snapshot in 7,6 s: il tetto delle quattro notifiche al secondo
   tiene (D16), e nei tratti fermi l'orologio pubblica ogni quarto tick.
   **`prompt_progress`** (`return_progress`): cinque forme, `{total: 6063,
   cache: 0, processed: 0 → 2048 → 4096 → 5547 → 6063, time_ms}` —
   `processed` parte da zero e arriva a `total` a passi di batch. Con la
   cache (chiamata B): `{total: 6063, cache: 6059, processed: 6059 → 6063}`,
   quindi **`processed` conta anche la parte in cache** e `fraction =
   (processed − cache) / (total − cache)` è la formula giusta (0 all'inizio
   della rilettura, 1 alla fine, come scritto nel manico): la variante
   `processed / (total − cache)` prevista dal piano per l'altro caso non
   serve.
3. **`/metrics` subito dopo A**, due letture a 53 ms l'una dall'altra:
   `predicted_tokens_seconds` 40,66 → **0**, `prompt_tokens_seconds`
   1 144,95 → **0**, `requests_processing` 0 → 0. Il secchio si svuota alla
   lettura (Causa 2, confermata sulla b11081): quel gauge non può essere la
   velocità di nessuno, e chi lo legge per primo lo toglie agli altri.
   Stampato, non asserito.
4. **Chiamata B** (lo stesso prompt, `maxTokens: 50`). `usage.prompt_tokens`
   6 063, `timings.prompt_n` **4**, `cache_n` 6 059: la GPU ha riletto lo
   0,1 % del contesto (D14), primo token dopo 122 ms invece di 5 738, 50
   token a 45,2 tok/s. Il tooltip della card che scrive «riletti 4» dice il
   vero; «ogni chiamata rilegge il contesto» sarebbe falso.
5. **Chiamata C** (`chatCollected`, pensiero acceso, `maxTokens: 400`,
   «Rispondi con una sola parola: qual è la capitale d'Italia?»). Fase
   `thinking` negli snapshot a +372 ms e +1 122 ms (45 token, 57,0 tok/s),
   pensiero 932 ms, coda di 206 caratteri («We need answer user's request in
   Italian…»), 54 token esatti, 56,8 tok/s dal server; testo tornato «Roma»,
   senza il pensiero. `thoughtOf` dell'ambito resta dopo la fine (`live:
   false`). La fase `writing` non è stata campionata: «Roma» e la chiusura
   sono caduti nello stesso frame da 250 ms — un fatto del campionamento a
   4 Hz, non del manico, che la fase l'ha attraversata.
6. **Dopo.** Nessuna chiamata aperta, orologio fermo (`frameRunning` falso)
   un frame dopo la chiusura, `lastCompleted` = C a 56,8 tok/s (server).

### D4, nella forma che il codice usa

`RateMeter.piece` è la forma **pesata**: a ogni pezzo con `n` token dopo un
intervallo `Δt`, con `d = exp(−Δt/τ)` e τ = 2 s,

```
S ← S·d + n·w        w = τ(1 − d)/Δt   (1 a Δt = 0)
T ← T·d + τ(1 − d)   velocità = S/T, tenuta ferma fino al pezzo dopo
```

Il peso spalma i token del pezzo sull'intervallo che hanno impiegato. La
forma senza peso, `S ← S·d + n`, legge alta di circa `Δt/(2τ)`: il 21 % a
un pezzo ogni 0,8 s (uno stream tipo ds4, la prova «ds4-like → 1,25 tok/s»
non passerebbe), lo 0,6 % ai ~24 ms per pezzo di questa prova. Dal vivo la
mediana pesata (40,9) sta entro lo 0,5 % dal conteggio del server (40,7):
la misura dell'app e quella del server sono la stessa cosa, e il chip, la
card e la riga sotto la risposta la mostrano prima che il server la sappia.

### Diverso dal testo sopra

- `ScopeKind` e `InferenceScope` vivono in
  `lib/core/services/inference_scope.dart` (Dart puro), riesportati da
  `inference_activity.dart`: lo snapshot nomina l'ambito e viaggia con
  `AnswerStats` nella storia della chat che il server MCP legge, e quella
  chiusura non deve toccare Flutter.
- Tre correzioni dalle revisioni, dentro i task: una `chat()` (un corpo, un
  pezzo) non insegna più `k` (`45ea602d`); una risposta misurata non mostra
  mai una velocità che il misuratore ha trattenuto, né «0 tok/s»
  (`aea1a9de`); le sonde della finestra seguono il prefisso dell'url e
  cadono alla scadenza, la card taglia sui caratteri e sparisce senza buco
  (`424611c0`).
- `PromptProgress.fraction` resta `(processed − cache) / (total − cache)`:
  la prova dal vivo ha fissato la forma (punto 2 sopra).

### Seguiti

- Ollama e ds4: la stessa prova con `TELEMETRY_LIVE_URL` (e
  `TELEMETRY_LIVE_MODEL`) quando girano — non convivono con Qwen sulla GPU.
  Lì niente T6: restano le stime con «~» fino all'usage di fine chiamata, e
  la prova ne tiene conto (asserzioni di T6 solo sull'url del preset
  llamacpp).
- Occupato/in coda da `/slots` invece che da `/metrics` (R12), ora che
  l'app non legge più i gauge e il secchio resta a Prometheus.
