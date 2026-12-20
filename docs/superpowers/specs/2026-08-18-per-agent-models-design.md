# Per-agent models — design

**Data**: 2026-08-18
**Stato**: proposed
**Domini**: `ai_assistant`, `core`, `settings`

---

## 1. Problema

Oggi ogni chiamata a un modello passa da `llmClientProvider`
(`lib/features/settings/providers/llm_client_provider.dart`), che risolve **un
solo** `LocalAiTarget` per tutta l'app. Conseguenza: il planner del team, i
worker delle sottotask, la sintesi finale e la chat interattiva girano
**forzatamente sullo stesso modello**.

`AgentProfile` (`lib/features/ai_assistant/models/agent_profile.dart`) non ha
alcun campo relativo al modello: una persona è solo id + prompt + path
consentiti.

Questo è sbagliato per il caso d'uso reale della macchina:

- Il **planner** fa una chiamata corta e strutturata (JSON) ma ha bisogno di
  buon ragionamento → conviene un modello grosso.
- I **worker** fanno molte chiamate lunghe con tool-call → conviene un modello
  veloce.
- La **safety** e il **code review** hanno requisiti diversi ancora.

Con un solo modello si paga il costo del più lento su ogni chiamata, oppure la
qualità del più stupido su quelle che contano.

Il lavoro upstream su DS4 rende il momento giusto: `Add CUDA tensor parallelism
and session batching`, `Add native Metal session batching`, `Stabilize CUDA and
Metal session batching` e `Fix batched server session recovery race` significano
che il server regge **sessioni concorrenti**, quindi far parlare più agenti con
backend diversi in parallelo non è più un modo per mettersi in coda da soli.

---

## 2. DIM1 — Logica

### Contratto

```dart
/// Quale (backend, modello) usa una data persona. Assente = usa il globale.
class AgentModelOverride {
  final String backendId;  // 'ollama' | 'ds4' | 'custom'
  final String? model;     // null/'' = il default del backend
}

/// Risolve il target di UNA persona, non dell'app.
LocalAiTarget resolveForAgent({
  required String? agentId,
  required Map<String, AgentModelOverride> overrides,
  required String? presetId,       // globale, il fallback
  String? customEndpoint,
  String? customModel,
});
```

### Regole di risoluzione

| Caso | Esito |
|---|---|
| `agentId == null` | target globale (comportamento attuale, byte per byte) |
| nessun override per `agentId` | target globale |
| override → `ollama` | `ollamaBaseUrl` + `model` dell'override; se il model è vuoto, `customModel` globale |
| override → `ds4` | `ds4BaseUrl` + `model` dell'override; se vuoto, `LocalAiPresets.ds4Model` |
| override → `custom` senza endpoint configurato | **target globale** — un override non configurabile non deve rompere il run |
| override con `backendId` sconosciuto | target globale |

### Failover

Un agente con override **eredita le stesse coppie di failover del suo backend**
(`ds4 → ollama`, `ollama → ds4`, `custom → nessuno`), e resta soggetto al toggle
globale `aiFailoverEnabled`. Motivo: il failover esiste perché ds4 è on-demand e
spesso spento; questo è vero per ogni agente, non solo per quello globale.

### Edge case

- **Modello disinstallato dopo l'assegnazione**: non lo riscriviamo in silenzio.
  Il backend risponde 404, il failover/errore esistente lo gestisce e l'utente
  vede un errore onesto invece di un modello diverso da quello che ha scelto.
- **Persona rimossa dal registry** con un override orfano in settings:
  l'override resta persistito ma non viene mai risolto. Nessuna migrazione
  distruttiva: se la persona torna, la sua scelta è ancora lì.
- **Override uguale al globale**: consentito, non normalizzato. È una scelta
  esplicita dell'utente, non ridondanza da ripulire.

---

## 3. DIM2 — Evidenza e scelte

**`Provider.family<OllamaService, String?>`** invece di un client mutabile: è la
forma idiomatica Riverpod per parametrizzare un provider, e mantiene intatta la
proprietà che rende `llmClientProvider` affidabile oggi — il client è
*costruito* con o senza fallback, quindi nessun percorso di codice può cambiare
backend di nascosto. `llmClientProvider` resta e diventa
`llmClientForAgentProvider(null)`, così i consumer esistenti non cambiano.

**Override come coppia `(backend, model)`, non come stringa modello.** Il
catalogo è già backend-scoped dopo Settings AI models v2: `deepseek-v4-flash` e
`glm-5.2` esistono solo su DS4, i GGUF solo su Ollama. Un override che
memorizzasse solo il nome del modello sarebbe ambiguo e finirebbe per puntare al
backend sbagliato.

**Persistenza in `ExtendedAppSettings`** come `Map<String, dynamic>` serializzato
in JSON, coerente con come il resto delle impostazioni è già persistito. Non
serve una tabella SQLite: è configurazione utente piccola e a bassa frequenza di
scrittura.

**Perché ora si può.** DS4 upstream ha mergiato il session batching e la fix
alla race di recovery delle sessioni batched; prima, due agenti su DS4 in
parallelo si serializzavano nel migliore dei casi. Inoltre `Add ROCm GLM 5.2
support` rende GLM 5.2 realmente eseguibile sulla R9700, quindi l'entry di
catalogo che abbiamo aggiunto ieri diventa una scelta vera e non aspirazionale.

---

## 4. DIM3 — Rischi e mitigazioni

**P(bug critico) ≈ 5%.** Il rischio è basso per costruzione: l'assenza di
override è il caso di default e produce esattamente il target di oggi; ogni
percorso di errore degrada al globale invece di sollevare.

| Rischio | Mitigazione |
|---|---|
| **Thrashing dei pesi su Ollama**: due agenti con modelli Ollama diversi fanno ricaricare i pesi a ogni swap, e su 32 GB il costo è reale | La UI avvisa quando gli override attivi implicano più di un modello *sullo stesso* backend. Avviso, non blocco: è una scelta legittima se l'utente accetta lo swap |
| **VRAM esaurita** con un modello grosso sul planner e uno sui worker | Il cap del planner (4 subtask) resta; l'avviso di cui sopra copre il caso |
| **Override verso un backend spento** | Failover esistente, invariato |
| **Regressione silenziosa sulla chat** | I consumer attuali passano per `llmClientProvider`, che resta identico. Test dedicato: nessun override ⇒ stesso `baseUrl`/`model`/fallback di prima |
| **Override orfani** che gonfiano le settings | Nessuno: sono stringhe corte, e non cancellarli è una feature (vedi edge case) |

---

## 5. Non in scope

- Scelta **automatica** del modello per agente (routing per costo/qualità). Qui
  l'utente decide; l'automatismo è un passo successivo e ha bisogno di dati di
  telemetria che non abbiamo ancora.
- Override **per singolo run** (one-shot da UI di chat). La configurazione è per
  persona, persistita.
- Parametri di sampling per agente (temperature, top_p). Stessa forma, ma è un
  altro incremento.

---

## 6. Verifica

- `resolveForAgent` senza override ≡ `resolve` (test di equivalenza esplicito).
- Ogni riga della tabella di risoluzione ha un test.
- Il failover di un agente con override segue le coppie del *suo* backend, e si
  spegne col toggle globale.
- `flutter analyze` 0 errori, `flutter test` verde.
