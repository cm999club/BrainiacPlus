# Tool calling nativo — design

**Data**: 2026-08-19
**Stato**: proposed
**Domini**: `core`, `ai_assistant`

---

## 1. Problema

Oggi il modello viene istruito a emettere i tool come blocchi ` ```tool ` con
dentro JSON, e `ToolCallParser` li estrae con una regex. Il commento che apre
quel file (`tool_call_parser.dart:6-15`) documenta il difetto meglio di
qualunque analisi:

> «un modello locale produce regolarmente JSON **non valido** per `write_file` —
> infila newline e virgolette reali dentro `content` perché è così che è fatto
> il codice sorgente. `jsonDecode` stretto lo rifiuta, e la fix che il modello
> proponeva non verrebbe mai scritta.»

La passata di recupero indulgente che ne è nata funziona, ma sta rattoppando un
problema che il protocollo risolve all'origine: **Ollama e llama.cpp supportano
il function calling nativo OpenAI** (`tools` in richiesta, `tool_calls` in
risposta). I modelli sono fine-tunati per quel formato, e il parsing lo fa il
server invece della nostra regex.

Serve anche come fondamenta: i tool MCP (prossimo incremento) vanno esposti al
modello come tool veri, non come istruzioni in un system prompt.

---

## 2. DIM1 — Logica

### Contratto

```dart
// Richiesta: i tool sono opzionali e per-chiamata.
Future<String> chatCollected(
  List<ChatMessage> messages, {
  List<Map<String, dynamic>>? tools,   // schemi OpenAI
  ...
});

/// Tool call che il backend ha riportato nell'ultima chiamata, come
/// [lastUsage]: azzerato a ogni chiamata, vuoto se il modello non ne ha
/// emessi (o se il backend non li supporta).
List<NativeToolCall> get lastToolCalls;
```

### Accumulo dallo stream

I `tool_calls` arrivano frammentati sui delta SSE: ogni delta porta un `index`,
e in modo sparso `id`, `function.name`, e **pezzi** di `function.arguments`. Si
accumulano per `index` concatenando gli argomenti; l'oggetto è completo solo a
fine stream.

### La trappola già presente nel codice

`chatCollected` oggi solleva `OllamaException('Invalid response format')` quando
il testo raccolto è vuoto. Con i tool nativi **una risposta di soli tool call ha
testo vuoto** — cioè il caso normale e desiderabile diventerebbe un errore. La
condizione va cambiata in: testo vuoto **e** nessun tool call = risposta non
valida. Senza questa modifica la feature fallisce esattamente quando funziona.

### Fallback: nessuna rottura per i backend che non li supportano

Non tutti i backend accettano `tools` (DS4 è da verificare). Il degrado è a due
livelli, entrambi automatici:

1. **Errore di richiesta** (400/422 mentre `tools` era presente) → una sola
   ritentata senza `tools`, e il risultato viene **memorizzato per
   `(baseUrl, model)`**: le chiamate successive non ripagano il round-trip.
2. **Nessun `tool_calls` in risposta** → il runner ricade sul parser a blocchi
   ` ```tool ` esistente, invariato.

Il parser attuale **non viene rimosso**: resta la strada per i modelli senza
tool calling, e la sua passata di recupero indulgente viene **riusata** sugli
`arguments` nativi, che i modelli locali sbagliano allo stesso modo.

### Edge case

- **`arguments` JSON malformato** → recupero indulgente, come oggi per i blocchi.
- **`index` fuori ordine o con buchi** → si accumula su mappa, non su lista.
- **Tool sconosciuto** → `ToolType.unknown`, esattamente come il percorso a blocchi.
- **Tool call e testo insieme** (il modello narra e poi chiama) → entrambi
  conservati; il runner esegue i tool e tiene il testo come step.

---

## 3. DIM2 — Evidenza e scelte

**Perché nativo e non un parser migliore.** Il parser indulgente è
intrinsecamente euristico: ogni nuovo modello sbaglia il JSON in un modo nuovo.
Il formato `tool_calls` sposta il problema sul server, che ha il grammar-
constrained decoding: Ollama e llama.cpp vincolano l'output alla struttura,
quindi il JSON *non può* essere malformato nello stesso modo.

**Perché `lastToolCalls` e non un tipo di ritorno nuovo.** `chatCollected`
restituisce `String` e ha già dei consumer. `lastUsage` risolve lo stesso
problema (dato accessorio della chiamata) con un getter azzerato per-chiamata:
seguire quel pattern è zero-diff per i chiamanti e coerente col file.

**Perché la memoizzazione della capability.** Senza, ogni chiamata su un backend
che non supporta i tool paga un 400 + ritentata — su DS4, dove una generazione
dura minuti, è un costo reale. Con, si paga una volta per `(baseUrl, model)`.

**Perché il parser resta.** È la rete di sicurezza per i modelli piccoli che i
worker useranno dopo i modelli per-agente. Rimuoverlo trasformerebbe un degrado
morbido in un fallimento.

---

## 4. DIM3 — Rischi e mitigazioni

**P(bug critico) ≈ 10%** — più alta del solito perché tocca il trasporto usato
da ogni run agentica. Il rischio si concentra nell'accumulo SSE.

| Rischio | Mitigazione |
|---|---|
| **Testo vuoto trattato come errore** (vedi sopra) — romperebbe il caso normale | Test dedicato: risposta di soli tool call, nessun testo, deve riuscire |
| Frammenti `arguments` concatenati male | Test con `arguments` spezzato su più delta, incluso a metà di una stringa JSON |
| Backend che 400-a sui `tools` | Ritentata singola + memoizzazione, con test su entrambi |
| Regressione sul percorso a blocchi | Il parser non viene toccato; i suoi test restano verdi come gate |
| Tool call parziale a fine stream (`id` senza `name`) | Scartato: un tool call senza nome non è eseguibile |

---

## 5. Non in scope

- **Client MCP** — è l'incremento successivo, e questo ne è il prerequisito.
- **Rimozione del parser a blocchi.** Resta finché non c'è evidenza che ogni
  modello in uso supporti i tool nativi.
- **Tool paralleli.** Il formato li consente (più `tool_calls` per risposta) e
  li parseremo tutti, ma l'esecuzione resta sequenziale come oggi: una GPU.

---

## 6. Verifica

- Risposta di soli tool call (testo vuoto) → riesce, con i tool call raccolti.
- `arguments` frammentati su più delta → ricomposti correttamente.
- `arguments` malformato → recuperato dalla passata indulgente.
- Backend che rifiuta `tools` → una ritentata, poi memoizzato, poi nessun
  ulteriore tentativo con tool per quel `(baseUrl, model)`.
- Nessun `tool_calls` in risposta → il parser a blocchi funziona come prima.
- `flutter analyze` 0 errori, `flutter test` verde.
