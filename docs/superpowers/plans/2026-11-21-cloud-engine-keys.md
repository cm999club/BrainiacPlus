# Motori cloud con chiave API, per progetto — piano

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** un progetto può usare come motore un servizio cloud con chiave API.
Anthropic arriva per primo, poi OpenAI, Gemini e OpenRouter. La chiave sta
nel `.env` del progetto, con un tetto mensile di spesa e il passaggio al
motore locale quando il cloud non risponde.

**Architecture:**
- Un adattatore Dio (`CloudBridgeAdapter`) sta sotto il client unico
  `OllamaService`: traduce le richieste OpenAI del trasporto in API Messages
  nativa e lo stream Messages nei chunk OpenAI che il trasporto già legge.
- Un provider di client per progetto sceglie fra il client di oggi e quello
  cloud. La scelta del progetto sta in `~/.brainiac/cloud_engines.json`.
- La spesa di ogni chiamata va in `~/.brainiac/cloud_spend.jsonl`, e il tetto
  si controlla prima di ogni chiamata.

**Tech Stack:** Flutter 3.50 / Dart 3.14, Dio 5.11.1, Riverpod 2.6,
`package:material_ui`, `flutter_test`.

**Spec:** `docs/superpowers/specs/2026-11-20-cloud-engine-keys-design.md`
(approvata il 2026-11-21, con la correzione «gli agenti vedono e modificano
sempre i `.env`»).

**Ramo:** `claude/cloud-engine-keys-f1c4ae`, partito da `main` `6ec91d62`.
Prima di proporre l'unione: `git fetch` e merge di `main`, perché un'altra
sessione unisce `feat/images-models` e `claude/clever-northcutt-a85567`.
Niente push.

## Global Constraints

- Nessuna dipendenza nuova: HTTP diretto con Dio, che c'è già.
- Widget da `package:material_ui/material_ui.dart`, mai da
  `package:flutter/material.dart`. Riverpod per lo stato, `GlassCard` /
  `BlurContainer` e `AppIcons` (Lucide). Testi in italiano.
- La chiave viene **solo** dal `.env` della radice del progetto (variabili
  `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `GEMINI_API_KEY`,
  `OPENROUTER_API_KEY`), mai dall'ambiente del processo. Mai stampata,
  loggata, messa in un'eccezione o committata. Nei test solo chiavi finte
  `sk-ant-test-…`.
- La scelta del motore cloud sta in `~/.brainiac/cloud_engines.json`
  (schema 1, file 0600), mai nel `.brainiac/` del progetto. La spesa sta in
  `~/.brainiac/cloud_spend.jsonl` (0600).
- Verso Anthropic:
  - `anthropic-version: 2026-10-21`;
  - mai `temperature`, `top_p` né `top_k`;
  - cache automatica `cache_control: {type: ephemeral}` sempre;
  - `fallbacks: "default"` con
    `anthropic-beta: server-side-fallback-2026-07-01`, solo per
    `claude-fable-5-2`, `claude-opus-5-5` e `claude-sonnet-5-5`, e solo con
    l'interruttore del progetto acceso.
- `max_tokens` predefinito 64 000 quando il profilo non ha limite,
  nell'intervallo da 1 a 128 000. Sono costanti con un nome, non numeri
  sparsi: la guardia `no_hardcoded_params_test.dart` vieta `maxTokens:`
  numerici.
- Predefiniti del progetto cloud:
  - modello `claude-opus-5-5`;
  - tetto 20 $ al mese di calendario locale, con avviso all'80 %;
  - contesto per chiamata 120 000 caratteri, nell'intervallo
    `ParamLimits.contextChars` (da 8 000 a 400 000);
  - ripiego sui rifiuti acceso.
- La coda in background resta seriale.
- Il lavoro avviato da un programma resta locale: `TaskOrigin.automation` e
  `TaskOrigin.mcp`. Telefono e voce passano dalla chat e usano il cloud del
  progetto.
- Nessuna chiamata a pagamento senza l'ok esplicito della persona. La prova
  dal vivo sta dietro `CLOUD_LIVE=1`.
- Gate prima di dire «fatto»: `dart format lib test && flutter analyze &&
  flutter test`. Commit semantici in inglese, cosa + perché, con la riga
  `Co-Authored-By` della sessione.

### Testi esatti

| Dove | Testo |
|---|---|
| Chiave mancante | `Manca ANTHROPIC_API_KEY nel .env del progetto` (con l'`envVar` del servizio) |
| 401 | `Chiave non valida: controlla ANTHROPIC_API_KEY nel .env del progetto` |
| 403 | `La chiave non ha accesso a questo modello` |
| Credito esaurito | `Credito esaurito: ricarica su platform.claude.com/settings/billing` |
| 429 | `Limite di velocità o tetto mensile del tuo livello Anthropic` |
| 500, 502, 503, 504, 529 | `Anthropic è sovraccarico` |
| Rete | `Anthropic non raggiungibile` |
| Rifiuto | `Claude ha rifiutato la richiesta (categoria: <categoria>)`, oppure `(categoria non indicata)` |
| Tetto | `Tetto mensile di 20,00 $ raggiunto per questo progetto` (cifra con 2 decimali e virgola) |
| Avviso 80 % | `Questo progetto ha usato l'80 % del tetto mensile (16,00 di 20,00 $)` |
| Segnaposto | `[valore nascosto: NOME]` |
| Divulgazione | `Cosa esce dalla macchina: il prompt di sistema e il contesto del progetto, i messaggi della chat, i file che gli agenti leggono, l'output dei comandi, i risultati degli strumenti MCP e le immagini. Anthropic cancella input e output entro 30 giorni e non li usa per l'addestramento; i contenuti segnalati dai suoi controlli di sicurezza possono restare fino a 2 anni.` |
| Consiglio Console | `Consiglio: crea nella Console un workspace per questo progetto, con una chiave sua e un limite di spesa. È il blocco vero, lato server.` |
| `.env` tracciato | `.env è nel repository: la chiave finirebbe nei commit` |

## Review Focus

1. **La persona cambia la chiave nel `.env` durante una run.** La chiamata
   successiva usa la chiave nuova, e lo scrubber oscura il valore nuovo.
   Test in Task 3 (`ProjectKeyReader` rilegge quando cambiano data di
   modifica o dimensione) e Task 4.
2. **Un `.env` reale e disordinato**: CRLF, BOM, `export`, `#` dentro le
   virgolette, nomi doppi. Si legge e si riscrive senza perdere righe; per i
   nomi doppi vale l'ultimo, e l'editor lo dice. Test in Task 3 e Task 18.
3. **Lo stesso progetto scritto in due modi** (`/a/b/` e `/a/b`, `/a/x/../b`)
   ha una sola scelta di motore e una sola spesa. Test in Task 5 e Task 6.
4. **Lo stream si interrompe a metà**, per la rete o un annullamento. Nessun
   cambio di motore a metà. La spesa si registra lo stesso: input da
   `message_start`, output stimato dai caratteri arrivati, `estimated: true`.
   Test in Task 10.
5. **Il cambio di mese** (31/12 23:59:59 → 1/1 00:00:00, ora locale): la
   spesa del mese riparte, «Continua in locale questo mese» scade, l'avviso
   dell'80 % può tornare. Test in Task 6 e Task 20.

---

## Struttura dei file

Nuovi, Dart puro in `lib/core/services/cloud/`:

| File | Responsabilità |
|---|---|
| `cloud_provider.dart` | catalogo dei servizi e dei modelli, costanti (foglia: non importa nulla del progetto) |
| `cloud_prices.dart` | listino, `CloudUsage`, costo di una chiamata |
| `project_env_file.dart` | lettura e scrittura del testo di un `.env` |
| `project_env_store.dart` | IO del `.env` del progetto, `ProjectKeyReader` |
| `cloud_engine_store.dart` | `ProjectCloudEngine` e `~/.brainiac/cloud_engines.json` |
| `cloud_spend_ledger.dart` | `~/.brainiac/cloud_spend.jsonl`, spesa del mese, stato del tetto |
| `anthropic_request.dart` | richiesta OpenAI → corpo Messages |
| `anthropic_stream.dart` | eventi Messages → chunk OpenAI, accumulo per le richieste non in streaming |
| `cloud_errors.dart` | i fallimenti cloud e la loro classificazione |
| `cloud_bridge_adapter.dart` | l'`HttpClientAdapter`, e `verifyCloudKey` |

Nuovi nelle feature:

| File | Responsabilità |
|---|---|
| `lib/features/ai_assistant/models/task_origin.dart` | `enum TaskOrigin` |
| `lib/features/ai_assistant/services/cloud_key_scrubber.dart` | oscuramento delle chiavi e ripristino dei segnaposto |
| `lib/features/settings/providers/cloud_engine_providers.dart` | store, scelte, registro della spesa, spesa del mese |
| `lib/features/settings/providers/project_llm_client_provider.dart` | il client per progetto |
| `lib/features/ai_assistant/widgets/project/project_env_panel.dart` | pannello «Variabili d'ambiente» |
| `lib/features/ai_assistant/widgets/project/env_git_ops.dart` | `.gitignore` e tracciamento di `.env` |
| `lib/features/ai_assistant/widgets/project/project_engine_panel.dart` | pannello «Motore AI» |
| `lib/features/ai_assistant/widgets/chat/cloud_engine_chip.dart` | chip della chat e card del tetto |
| `lib/features/settings/widgets/ai/cloud_projects_section.dart` | sezione «Progetti con motore cloud» |
| `test/live/cloud_engine_live_check_test.dart` | prova dal vivo |

---

### Task 1: I `.env` aperti agli agenti

**Files:**
- Modify: `lib/features/ai_assistant/services/credential_file_guard.dart:32-64`
- Modify: `lib/features/ai_assistant/models/execution_policy.dart:281-284`
- Modify: `lib/features/ai_assistant/services/safety_agent.dart:30-31`
- Modify: `lib/features/ai_assistant/mcp/brainiac_mcp_server.dart:243`
- Test (da cambiare): `test/features/ai_assistant/credential_file_guard_test.dart` (gruppi `:5`, `:51`, `:85`), `execution_policy_test.dart` (`:84`, `:319`, `:511`), `execution_policy_narrowing_test.dart:62`, `executor_policy_test.dart` (`:70`, `:125`), `propose_update_tool_test.dart` (`:1095`, `:1195`), `code_map_tool_test.dart:1297`

**Interfaces:**
- Produces:
  - `bool isDotenvFileName(String name)` in `credential_file_guard.dart`:
    vero per `.env`, `*.env` e `.env.*`, salvo `*.env.example` e
    `*.env.sample`. Lo usano Task 4 e Task 18.
  - `isCredentialFileName` smette di prendere i dotenv. Prende invece, per
    nome esatto, `cloud_engines.json` e `cloud_spend.jsonl`.

- [ ] **Step 1: Cambia i test.** Nei test di guardia e policy un `.env` passa
  e un percorso sotto `secrets/` resta vietato. Nuovi casi in
  `credential_file_guard_test.dart`:

```dart
expect(isCredentialFileName('.env'), isFalse);
expect(isCredentialFileName('prod.env'), isFalse);
expect(isDotenvFileName('.env.local'), isTrue);
expect(isDotenvFileName('.env.example'), isFalse);
expect(credentialFileRefusal('cat .env'), isNull);
expect(credentialFileRefusal('cp .env.example .env'), isNull);
expect(credentialFileRefusal('cat ~/.brainiac/cloud_engines.json'), isNotNull);
expect(credentialFileRefusal('echo {} > cloud_spend.jsonl'), isNotNull);
expect(credentialFileRefusal('cat config/client_secret.json'), isNotNull);
```

  In `executor_policy_test.dart` il test `:125` ora afferma che un
  `write_file` sul `.env` di un progetto utente riesce. In
  `brainiac_mcp_server` un test afferma che `code_map` via MCP nasconde
  ancora `.env`.
- [ ] **Step 2:** Esegui `flutter test test/features/ai_assistant/credential_file_guard_test.dart test/features/ai_assistant/execution_policy_test.dart test/features/ai_assistant/executor_policy_test.dart`. Atteso: FAIL sui casi nuovi.
- [ ] **Step 3: Implementa.**
  - `.env` esce da `alwaysForbidden`.
  - `'.env'` esce da `_secretPatterns` di `SafetyAgent`; `go_backend/.env`
    resta in `_lockedPaths` e in `defaultLockedFiles`.
  - `brainiac_mcp_server.dart:243` diventa
    `{...ExecutionPolicy.alwaysForbidden, '.env'}`, così l'MCP esterno resta
    com'è oggi.
  - `apps_tool.dart` e `gh_publisher.dart` non si toccano: non riguardano gli
    agenti.
- [ ] **Step 4:** Esegui `flutter test test/features/ai_assistant/`. Atteso: PASS.
- [ ] **Step 5: Commit** `feat(ai): agents can always read and edit .env files` (perché: decisione dell'utente del 2026-11-21).

### Task 2: Catalogo dei servizi e listino

**Files:**
- Create: `lib/core/services/cloud/cloud_provider.dart`, `lib/core/services/cloud/cloud_prices.dart`
- Test: `test/core/services/cloud/cloud_provider_test.dart`, `test/core/services/cloud/cloud_prices_test.dart`

**Interfaces:**
- Produces in `cloud_provider.dart` (nessun import del progetto):
  - `enum CloudProviderId { anthropic, openai, gemini, openrouter }`
  - `enum CloudWire { anthropicMessages, openAiChat }`
  - `class CloudModel { const CloudModel({required String id, required String label, bool refusalFallback = false}); }`
  - `class CloudProvider { final CloudProviderId id; final String label; final String baseUrl; final String envVar; final String keysUrl; final String billingUrl; final CloudWire wire; final List<CloudModel> models; final String defaultModel; CloudModel? model(String id); }`
  - `abstract final class CloudProviders { static const CloudProvider anthropic; static const List<CloudProvider> all; static CloudProvider? forUrl(String url); }`.
    In fase 1 `all` contiene solo `anthropic`; la fase 2 (Task 22) aggiunge
    gli altri.
  - `const Set<String> kCloudKeyEnvVars = {'ANTHROPIC_API_KEY', 'OPENAI_API_KEY', 'GEMINI_API_KEY', 'OPENROUTER_API_KEY'};`
  - `kAnthropicVersion = '2026-10-21'`,
    `kAnthropicFallbackBeta = 'server-side-fallback-2026-07-01'`,
    `kCloudDefaultMaxTokens = 64000`, `kCloudMaxOutputTokens = 128000`,
    `kCloudDefaultContextChars = 120000`, `kCloudDefaultCapUsd = 20.0`,
    `kCloudWarnShare = 0.8`.
- Produces in `cloud_prices.dart`:
  - `class CloudUsage { const CloudUsage({int inputTokens = 0, int cacheWriteTokens = 0, int cacheReadTokens = 0, int outputTokens = 0}); int get promptTokens; CloudUsage operator +(CloudUsage o); Map<String, int> toJson(); static CloudUsage fromJson(Map); }`
  - `class CloudCost { const CloudCost(double usd, {bool estimated = false}); }`
  - `abstract final class CloudPriceTable { static CloudCost costOf(CloudProviderId provider, String model, CloudUsage usage); static CloudPrice? priceOf(CloudProviderId provider, String model, {int promptTokens = 0}); }`
    (`CloudPrice`: input, scrittura cache 5 min, lettura cache, output per
    milione).

- [ ] **Step 1: Test.**
  - `CloudProviders.anthropic`:
    - `baseUrl == 'https://api.anthropic.com'`, `envVar == 'ANTHROPIC_API_KEY'`;
    - `keysUrl == 'https://platform.claude.com/settings/keys'`;
    - `billingUrl == 'https://platform.claude.com/settings/billing'`;
    - `defaultModel == 'claude-opus-5-5'`;
    - `models.map((m) => m.id) == ['claude-fable-5-2', 'claude-opus-5-5', 'claude-sonnet-5-5', 'claude-haiku-5-5']`;
    - `refusalFallback` vero per i primi tre, falso per Haiku.
  - `forUrl`: `forUrl('https://api.anthropic.com/v1/messages')` è Anthropic,
    `forUrl('http://127.0.0.1:8081')` è null.
  - Listino (fonte `https://platform.claude.com/docs/en/about-claude/pricing`,
    letta il 2026-11-20), ogni voce con un `expect`:
    - Opus 5.5: 1M input = 4,00, 1M scrittura = 5,00, 1M lettura = 0,20,
      1M output = 20,00;
    - Sonnet 5.5: 2 / 2,50 / 0,10 / 10;
    - Fable 5.2: 8 / 10 / 0,20 / 40;
    - Haiku 5.5 con `promptTokens` 100 000: 0,10 / 0,125 / 0,01 / 0,50;
      con 100 001: 0,50 / 0,625 / 0,05 / 2,50;
    - `claude-opus-4-8` e `claude-opus-5`: 5 / 6,25 / 0,50 / 25;
    - `claude-sonnet-5`: 2 / 2,50 / 0,20 / 10;
    - `claude-haiku-4-5-20251001`: il suffisso di data cade, 1 / 1,25 /
      0,10 / 5;
    - `claude-qualcosa-9`: 10 / 12,50 / 1 / 50 con `estimated: true`.
- [ ] **Step 2:** Esegui `flutter test test/core/services/cloud/`. Atteso: FAIL.
- [ ] **Step 3: Implementa.** Il listino copia **tutta** la tabella dei
  modelli correnti della pagina Pricing, Mythos compresi. Le fasce di Haiku
  5.5 dipendono da `promptTokens > 100000`.
- [ ] **Step 4:** Esegui `flutter test test/core/services/cloud/`. Atteso: PASS.
- [ ] **Step 5: Commit** `feat(cloud): catalogue of cloud providers and their list prices`.

### Task 3: Il `.env` del progetto

**Files:**
- Create: `lib/core/services/cloud/project_env_file.dart`, `lib/core/services/cloud/project_env_store.dart`
- Test: `test/core/services/cloud/project_env_file_test.dart`, `test/core/services/cloud/project_env_store_test.dart`

**Interfaces:**
- Produces:
  - `class EnvEntry { const EnvEntry(String name, String value); }`
  - `class ProjectEnvFile { static ProjectEnvFile parse(String text); static const ProjectEnvFile empty; List<EnvEntry> get entries; String? valueOf(String name); Set<String> get duplicateNames; ProjectEnvFile withValue(String name, String value); ProjectEnvFile without(String name); String serialize(); }`
  - `ProjectEnvFile readProjectEnvSync(String projectPath)`, `Future<void> writeProjectEnv(String projectPath, ProjectEnvFile env)`
  - `class ProjectKeyReader { ProjectKeyReader(String projectPath); String? keyFor(String envVar); }`

- [ ] **Step 1: Test di `ProjectEnvFile`.**
  - Andata e ritorno identica byte per byte di questo testo:

```dart
const text = '﻿# db\r\nexport DB_URL="postgres://a#b"\r\n\r\n'
    'ANTHROPIC_API_KEY=sk-ant-test-1 # chiave\r\nNAME=\'x y\'\r\nNAME=z\r\n';
expect(ProjectEnvFile.parse(text).serialize(), text);
```

  - Lettura:
    - `valueOf('DB_URL') == 'postgres://a#b'`;
    - `valueOf('ANTHROPIC_API_KEY') == 'sk-ant-test-1'`;
    - `valueOf('NAME') == 'z'` (vince l'ultimo);
    - `duplicateNames == {'NAME'}`.
  - Scrittura:
    - `withValue('ANTHROPIC_API_KEY', 'sk-ant-test-2')` cambia solo quella
      riga e tiene `\r\n` e il commento della riga;
    - `withValue('NEW', 'a b')` aggiunge in coda `NEW="a b"`;
    - `without('NAME')` toglie le due righe.
  - Una riga che non si legge resta com'è.
- [ ] **Step 2: Test dello store** (su una cartella temporanea):
  - `writeProjectEnv` su un progetto senza `.env` crea il file con modo
    `0600` (`stat -c %a` dà `600`);
  - su un `.env` già a `0644` il modo resta `644`;
  - nessun `.env.tmp` resta dopo la scrittura.
  - `ProjectKeyReader`: `keyFor('ANTHROPIC_API_KEY')` restituisce la chiave.
    Dopo una riscrittura con un'altra chiave, e una data di modifica diversa,
    restituisce quella nuova (Review Focus 1). Senza file restituisce null.
  - `Platform.environment['ANTHROPIC_API_KEY']` non conta mai.
- [ ] **Step 3:** Esegui `flutter test test/core/services/cloud/project_env_file_test.dart test/core/services/cloud/project_env_store_test.dart`. Atteso: FAIL.
- [ ] **Step 4: Implementa.**
  - Formato:
    - nome `[A-Za-z_][A-Za-z0-9_.-]*`, prefisso `export ` facoltativo;
    - valore fra `"…"` (con gli escape `\n`, `\"`, `\\`), fra `'…'`
      (letterale) o nudo, con un ` #commento` dopo uno spazio;
    - una riga modificata si scrive nuda se il valore non ha spazi, `#`,
      virgolette né `=`, altrimenti fra `"…"`.
  - Il BOM resta in testa, e il fine riga del file resta quello del file.
  - Il `chmod 600` usa lo stesso schema di `suspended_run_store.dart:78-79`.
  - `ProjectKeyReader` tiene in cache il file letto, con data di modifica e
    dimensione.
- [ ] **Step 5:** Esegui gli stessi test. Atteso: PASS.
- [ ] **Step 6: Commit** `feat(cloud): read and write a project's .env without losing a line`.

### Task 4: Le chiavi non arrivano al modello

**Files:**
- Create: `lib/features/ai_assistant/services/cloud_key_scrubber.dart`
- Modify: `lib/features/ai_assistant/services/agent_tool_executor.dart`: `_dispatch` a `:593`, `_editFile` a `:2265`, `_writeFile` a `:2358`
- Test: `test/features/ai_assistant/cloud_key_scrubber_test.dart`, `test/features/ai_assistant/executor_cloud_keys_test.dart`

**Interfaces:**
- Consumes: `ProjectEnvFile` e `readProjectEnvSync` (Task 3),
  `kCloudKeyEnvVars` (Task 2), `isDotenvFileName` (Task 1),
  `secretPlaceholder` (`vault_privacy.dart`).
- Produces:
  - `String hiddenValue(String name)`, che restituisce `'[valore nascosto: $name]'`;
  - `class CloudKeyScrubber { CloudKeyScrubber(String workspaceRoot); String scrub(String text); }`.
    Legge `<root>/.env` con la cache per data di modifica e dimensione, e
    sostituisce ogni occorrenza esatta del valore di una variabile di
    `kCloudKeyEnvVars` lunga almeno 8 caratteri;
  - `String restoreEnvPlaceholders(String text, ProjectEnvFile current)`, che
    lavora riga per riga: in `[export ]NOME=<segnaposto>` il segnaposto
    (`hiddenValue(NOME)` oppure `secretPlaceholder`) torna il valore attuale
    di `NOME`, se c'è.

- [ ] **Step 1: Test dello scrubber.** Con un `.env` che contiene
  `ANTHROPIC_API_KEY=sk-ant-test-abc123XYZ` e `PORT=3000`:
  - `scrub('x sk-ant-test-abc123XYZ y') == 'x [valore nascosto: ANTHROPIC_API_KEY] y'`;
  - `scrub('PORT=3000') == 'PORT=3000'`;
  - dopo una riscrittura del `.env` con un'altra chiave, la vecchia non si
    oscura più e la nuova sì.
- [ ] **Step 2: Test dell'esecutore**, con l'agente su un progetto
  temporaneo: in nessun `ToolResult.output` compare `sk-ant-test-abc123XYZ`.
  Gli strumenti provati:
  - `read_file .env`;
  - `grep` del pattern `sk-ant`;
  - `run` di `cat .env` e di `printenv` (con la chiave nell'ambiente del
    comando);
  - un risultato MCP finto che ripete la chiave.

  Poi:
  - `write_file .env` con
    `ANTHROPIC_API_KEY=[valore nascosto: ANTHROPIC_API_KEY]\nNEW=1\n` lascia
    nel file la chiave vera e aggiunge `NEW=1`;
  - lo stesso vale con `secretPlaceholder` al posto del segnaposto;
  - `edit_file` con `old_text: 'ANTHROPIC_API_KEY=[valore nascosto: ANTHROPIC_API_KEY]'`
    e `new_text: 'ANTHROPIC_API_KEY=[valore nascosto: ANTHROPIC_API_KEY]\nDEBUG=1'`
    trova la riga e tiene la chiave.
- [ ] **Step 3:** Esegui `flutter test test/features/ai_assistant/cloud_key_scrubber_test.dart test/features/ai_assistant/executor_cloud_keys_test.dart`. Atteso: FAIL.
- [ ] **Step 4: Implementa.**
  - L'esecutore costruisce un `CloudKeyScrubber(workspaceRoot)`.
  - `_dispatch` applica `scrub` all'output di **ogni** strumento, dopo
    `_redacted` dove c'è.
  - `_writeFile` e `_editFile`, quando `isDotenvFileName(basename)`, passano
    contenuto, `old_text` e `new_text` da `restoreEnvPlaceholders` con il
    file attuale, prima di confrontare e di scrivere.
- [ ] **Step 5:** Esegui `flutter test test/features/ai_assistant/`. Atteso: PASS.
- [ ] **Step 6: Commit** `feat(ai): cloud keys never reach the model, and edits keep them`.

### Task 5: La scelta del progetto

**Files:**
- Create: `lib/core/services/cloud/cloud_engine_store.dart`
- Test: `test/core/services/cloud/cloud_engine_store_test.dart`

**Interfaces:**
- Produces:
  - `class ProjectCloudEngine`, con il costruttore:
    `const ProjectCloudEngine({required CloudProviderId provider, required String model, double capUsd = kCloudDefaultCapUsd, int contextChars = kCloudDefaultContextChars, bool refusalFallback = true, required DateTime acceptedAt, DateTime? localUntil, String? warnedMonth})`;
  - e i metodi:
    `bool localNow(DateTime now); ProjectCloudEngine copyWith({...}); Map<String, Object?> toJson(); static ProjectCloudEngine? tryParse(Object? raw);`
  - `warnedMonth` ha la forma `yyyy-MM`;
  - `class CloudEngineStore { const CloudEngineStore({String? home}); File get file; static String keyFor(String projectPath); ProjectCloudEngine? read(String projectPath); Map<String, ProjectCloudEngine> readAll(); bool write(String projectPath, ProjectCloudEngine? engine); }`.
    `keyFor` vale `p.normalize(p.absolute(path))`, e `write(path, null)`
    toglie la voce.

- [ ] **Step 1: Test.**
  - Andata e ritorno di un engine con tutti i campi.
  - Chiavi equivalenti: `read('/a/b/')`, `read('/a/x/../b')` e `read('/a/b')`
    trovano la stessa voce (Review Focus 3).
  - File che non valgono: un file rotto o con `schema: 2` danno `{}`; una
    voce con un servizio sconosciuto si salta.
  - Normalizzazione dei valori: `contextChars: 999999` si legge come
    `400000`; `capUsd: 0` si legge come `20.0`.
  - Dopo `write` il file ha modo `600`, e `cloud_engines.json.tmp` non esiste.
  - `localNow`: falso senza `localUntil`, vero prima, falso dal momento
    `localUntil` in poi.
- [ ] **Step 2:** Esegui `flutter test test/core/services/cloud/cloud_engine_store_test.dart`. Atteso: FAIL.
- [ ] **Step 3: Implementa.** I/O sincrono come `ProjectApprovals`
  (`project_approvals.dart:15-69`); `{schema: 1, projects: {...}}`; file
  temporaneo + rename; `chmod 600` come in Task 3.
- [ ] **Step 4:** Esegui lo stesso test. Atteso: PASS.
- [ ] **Step 5: Commit** `feat(cloud): a project's cloud engine choice, outside the project`.

### Task 6: Il registro della spesa e il tetto

**Files:**
- Create: `lib/core/services/cloud/cloud_spend_ledger.dart`
- Test: `test/core/services/cloud/cloud_spend_ledger_test.dart`

**Interfaces:**
- Produces:
  - `class CloudSpendRecord`, con il costruttore:
    `const CloudSpendRecord({required DateTime at, required String project, required CloudProviderId provider, required String model, required CloudUsage usage, required double usd, bool estimated = false})`;
    `toJson` e `fromJson`, nessun contenuto della chiamata;
  - `abstract class CloudSpendLedger { Future<void> append(CloudSpendRecord r); Future<List<CloudSpendRecord>> readAll(); }`
  - `class JsonlCloudSpendLedger implements CloudSpendLedger { JsonlCloudSpendLedger(Future<File> Function() file); }`
    crea il file con modo 0600 e salta le righe rotte;
  - `double monthToDateUsd(Iterable<CloudSpendRecord> records, String projectPath, DateTime now)`
    lavora sul mese di calendario locale, e la chiave è
    `CloudEngineStore.keyFor`;
  - `enum BudgetState { ok, warn, capReached }`;
  - `BudgetState budgetState({required double spentUsd, required double capUsd})`:
    `warn` da `spentUsd >= kCloudWarnShare * capUsd`, `capReached` da
    `spentUsd >= capUsd`;
  - `DateTime startOfNextMonth(DateTime now)`;
  - `String monthKey(DateTime now)`, che dà `'2026-11'`.

- [ ] **Step 1: Test.**
  - Con record alle 23:59:59 del 31/12 e alle 00:00:00 dell'1/1, il conto di
    `monthToDateUsd` con `now` = 1/1 12:00 conta solo il secondo (Review
    Focus 5).
  - `startOfNextMonth(DateTime(2026, 12, 31, 23)) == DateTime(2027, 1, 1)`.
  - `budgetState`:
    - con spesa 15,99 su 20 è `ok`;
    - con 16,00 su 20 è `warn`;
    - con 20,00 su 20 è `capReached`.
  - Una riga rotta in mezzo al file si salta.
  - Un record del progetto `/a/b/` conta per `/a/b`.
- [ ] **Step 2:** Esegui `flutter test test/core/services/cloud/cloud_spend_ledger_test.dart`. Atteso: FAIL.
- [ ] **Step 3: Implementa**, sul modello di `JsonlUsageLedger` (`usage_ledger.dart:110-144`).
- [ ] **Step 4:** Esegui lo stesso test. Atteso: PASS.
- [ ] **Step 5: Commit** `feat(cloud): ledger of real cloud spend and the monthly cap`.

### Task 7: La richiesta verso Anthropic

**Files:**
- Create: `lib/core/services/cloud/anthropic_request.dart`
- Test: `test/core/services/cloud/anthropic_request_test.dart`

**Interfaces:**
- Produces:
  - `class AnthropicRequest { const AnthropicRequest(Map<String, Object?> body, List<String> betas); }`
  - `AnthropicRequest toAnthropicRequest(Map<String, Object?> openAi, {required bool refusalFallback})`.
    `refusalFallback` lo calcola chi chiama: interruttore del progetto e
    `CloudModel.refusalFallback`.

- [ ] **Step 1: Test**, uno per regola, con il JSON atteso.
  1. **System**:
     - `[system A, system B, user u]` dà `system: 'A\n\nB'` e
       `messages: [{role: user, content: [{type: text, text: u}]}]`;
     - `[system A, user u, assistant a, system S, user v]` mette `{role:
       system, content: S}` fra `a` e `v`;
     - `[system A, user u, system S, assistant a]` lo mette dopo `u`;
     - `[system A, assistant a, system S]` lo porta nel primo turno `user`
       seguente come `[Istruzione di sistema] S`, o in un `user` nuovo in
       coda.
  2. **Turni**:
     - due `user` consecutivi diventano un turno con due blocchi di testo;
     - se il primo turno è `assistant`, davanti c'è
       `{role: user, content: [{type: text, text: '(inizio)'}]}`;
     - un turno con contenuto vuoto cade.
  3. **Immagini**: `image_url` con `data:image/png;base64,AAAA` diventa
     `{type: image, source: {type: base64, media_type: image/png, data: AAAA}}`;
     un URL `https://…` diventa `{type: image, source: {type: url, url: …}}`;
     `data:image/tiff;…` diventa il testo `[immagine non supportata: image/tiff]`.
  4. **Strumenti**: `{type: function, function: {name: f, description: d,
     parameters: P}}` diventa `{name: f, description: d, input_schema: P}`, e
     `tool_choice: 'auto'` (o un valore qualunque) diventa `{type: auto}`.
  5. **`max_tokens`**: assente dà `64000`, `500000` dà `128000`,
     `max_completion_tokens: 900` dà `900`.
  6. **Chiavi OpenAI**: `stop: [a]` diventa `stop_sequences: [a]`.
     `stream_options`, `temperature`, `top_p`, `top_k`, `presence_penalty`,
     `frequency_penalty`, `seed`, `reasoning_effort` e `n` cadono, e `stream`
     è sempre `true`.
  7. **Cache e chiavi native**: `cache_control: {type: ephemeral}` c'è
     sempre. `thinking` e `output_config` passano identici.
  8. **Ripiego**: con `refusalFallback: true` il corpo ha
     `fallbacks: 'default'` e `betas == ['server-side-fallback-2026-07-01']`;
     con `false` nessuno dei due.
- [ ] **Step 2:** Esegui `flutter test test/core/services/cloud/anthropic_request_test.dart`. Atteso: FAIL.
- [ ] **Step 3: Implementa.** Funzione pura, senza IO. Un `content` a parti
  (testo e immagini) resta in ordine.
- [ ] **Step 4:** Esegui lo stesso test. Atteso: PASS.
- [ ] **Step 5: Commit** `feat(cloud): translate an OpenAI chat request into Anthropic Messages`.

### Task 8: Lo stream di Anthropic

**Files:**
- Create: `lib/core/services/cloud/anthropic_stream.dart`
- Create: `test/fixtures/cloud/anthropic/{text,tool_use,thinking,fallback,refusal,error_midstream}.sse`
- Test: `test/core/services/cloud/anthropic_stream_test.dart`

**Interfaces:**
- Produces:
  - `Stream<Map<String, Object?>> anthropicEvents(Stream<String> text)`:
    divide sulle righe vuote e restituisce il JSON di ogni `data:`;
  - `class AnthropicStreamTranslator`, con:
    - costruttore `AnthropicStreamTranslator({required String requestedModel})`;
    - `List<Map<String, Object?>> onEvent(Map<String, Object?> event)`;
    - `Map<String, Object?> finalUsageChunk()`;
    - getter `CloudUsage usage`, `List<(String, CloudUsage)> billed`,
      `String servedModel`, `String? finishReason`,
      `AnthropicStreamFailure? failure`, `int streamedChars`;
  - `sealed class AnthropicStreamFailure`, con `AnthropicRefusal(String? category)`
    e `AnthropicStreamError(String type, String message)`;
  - `class OpenAiChunkAccumulator { void add(Map<String, Object?> chunk); Map<String, Object?> completion({required String model}); }`

- [ ] **Step 1: Fixture.** Scritte a mano con le forme ufficiali degli eventi
  (`message_start`, `content_block_start/delta/stop`, `message_delta`,
  `message_stop`, `ping`, `error`), una per caso:
  - `text`: due `text_delta`;
  - `tool_use`: un blocco testo e due `tool_use` con `input_json_delta` a
    pezzi;
  - `thinking`: `thinking_delta` e `signature_delta`, poi il testo;
  - `fallback`: un blocco `{type: fallback, from: {model: claude-opus-5-5},
    to: {model: claude-opus-4-8}}` e `usage.iterations` con una voce
    `message` e una `fallback_message`;
  - `refusal`: `stop_reason: refusal`,
    `stop_details: {type: refusal, category: cyber}`;
  - `error_midstream`: un `error` di tipo `overloaded_error` dopo il primo
    testo.
- [ ] **Step 2: Test.**
  - **Testo**: i chunk emessi hanno `choices[0].delta.content` nell'ordine;
    alla fine `finishReason == 'stop'`.
  - **Strumenti**:
    - il primo `tool_use` dà `delta.tool_calls[0]` con `id`, `function.name`
      e `arguments: ''`, il secondo l'indice `1`;
    - i pezzi di `partial_json` arrivano come `function.arguments`;
    - `finishReason == 'tool_calls'`.
  - **Ragionamento**: `thinking_delta` dà `delta.reasoning_content`;
    `signature_delta` non dà nulla.
  - **Uso**: con `message_start` (input 120, scrittura 30, lettura 1000) e
    `message_delta` (output 42), `finalUsageChunk()['usage']` vale:
    - `prompt_tokens: 1150`;
    - `completion_tokens: 42`;
    - `prompt_tokens_details: {cached_tokens: 1000}`.
  - **Ripiego**: `billed` ha due voci con i rispettivi modelli,
    `servedModel == 'claude-opus-4-8'`, e il blocco `fallback` non dà chunk.
  - **Rifiuto**: `failure` è `AnthropicRefusal('cyber')`.
  - **Errore a metà**: `failure` è
    `AnthropicStreamError('overloaded_error', …)`, e `streamedChars` è la
    lunghezza del testo arrivato.
  - **Non streaming**: `OpenAiChunkAccumulator` sui chunk di `tool_use` dà
    `choices[0].message.tool_calls` con gli argomenti interi, e
    `finish_reason: 'tool_calls'`.
- [ ] **Step 3:** Esegui `flutter test test/core/services/cloud/anthropic_stream_test.dart`. Atteso: FAIL.
- [ ] **Step 4: Implementa.** `stop_reason`: `end_turn` e `stop_sequence`
  danno `stop`, `max_tokens` dà `length`, `tool_use` dà `tool_calls`. Ogni
  tipo di evento o di blocco sconosciuto si ignora.
- [ ] **Step 5:** Esegui lo stesso test. Atteso: PASS.
- [ ] **Step 6: Commit** `feat(cloud): translate Anthropic's stream into OpenAI chunks`.

### Task 9: I fallimenti del cloud

**Files:**
- Create: `lib/core/services/cloud/cloud_errors.dart`
- Modify: `lib/core/model_params/rejection.dart` (`_overflow` e i suoi pattern, `:149-180`)
- Test: `test/core/services/cloud/cloud_errors_test.dart`, `test/core/model_params/rejection_test.dart`

**Interfaces:**
- Produces:
  - `sealed class CloudFailure implements Exception { String get message; }`
  - `final class CloudUnavailable extends CloudFailure` (passa al locale)
  - `final class CloudCapReached extends CloudFailure { CloudCapReached({required double capUsd, required double spentUsd}); }`
  - `final class CloudRejected extends CloudFailure { CloudRejected(int status, String body); }`
    (errore HTTP che passa al trasporto)
  - `final class CloudStreamFailed extends CloudFailure`
  - `CloudFailure classifyCloudError(CloudProvider provider, int status, String body)`
  - `String formatUsd(double usd)`, che restituisce `'20,00'`

- [ ] **Step 1: Test** con i testi esatti di Global Constraints:
  - `401` dà `CloudUnavailable` con il testo della chiave non valida;
  - `403` dà quello del modello;
  - `402`, e anche `400` con `Your credit balance is too low to access the
    Anthropic API…`, danno il credito esaurito;
  - `429` dà il limite;
  - `500`, `502`, `503`, `504` e `529` danno il sovraccarico;
  - `400` con `prompt is too long: 250000 tokens > 200000 maximum` dà
    `CloudRejected(400, body)` con il messaggio originale dentro il body;
  - un altro `400` dà `CloudRejected` con un body
    `{"error":{"message":…,"type":"invalid_request_error"}}`;
  - `CloudCapReached(capUsd: 20, spentUsd: 20.4).message` dà il testo del
    tetto.

  In `rejection_test.dart`, il body Anthropic dello stesso
  `prompt is too long: 250000 tokens > 200000 maximum` si legge come
  `ContextOverflow(promptTokens: 250000, contextTokens: 200000)`.
- [ ] **Step 2:** Esegui `flutter test test/core/services/cloud/cloud_errors_test.dart test/core/model_params/rejection_test.dart`. Atteso: FAIL.
- [ ] **Step 3: Implementa.** In `rejection.dart` un pattern
  `prompt is too long: (\d+) tokens > (\d+) maximum`, senza distinzione fra
  maiuscole e minuscole, accanto a quelli di llama, DS4 e OpenAI.
- [ ] **Step 4:** Esegui gli stessi test. Atteso: PASS.
- [ ] **Step 5: Commit** `feat(cloud): classify cloud failures, and read Anthropic's overflow`.

### Task 10: L'adattatore cloud

**Files:**
- Create: `lib/core/services/cloud/cloud_bridge_adapter.dart`
- Test: `test/core/services/cloud/cloud_bridge_adapter_test.dart`, `test/core/services/cloud/cloud_key_leak_test.dart`

**Interfaces:**
- Consumes: Task 2, 5 (`CloudEngineStore.keyFor`), 6, 7, 8, 9.
- Produces:
  - `class CloudGate { const CloudGate({required BudgetState state, required double capUsd, required double spentUsd}); }`
  - `class CloudBridgeAdapter implements HttpClientAdapter`, con il
    costruttore:
    `CloudBridgeAdapter({required CloudProvider provider, required String projectPath, required String? Function() keyOf, required CloudSpendLedger ledger, required CloudGate Function() gate, required bool Function(String model) refusalFallback, void Function(CloudSpendRecord)? onRecord, HttpClientAdapter? inner, DateTime Function()? clock})`
  - `enum KeyCheck { valid, invalid, offline, error }`
  - `Future<KeyCheck> verifyCloudKey(CloudProvider provider, String key, {HttpClientAdapter? adapter})`:
    una `GET <baseUrl>/v1/models` vera, con `x-api-key` e
    `anthropic-version`; 200 dà `valid`, 401 e 403 `invalid`, socket o
    timeout `offline`, ogni altro stato `error`.

Comportamento (ogni punto è un test, con un `inner` finto come `_Adapter` di
`test/core/services/ollama_service_params_test.dart:43`):

1. **Origini.** Una richiesta a un'origine diversa da `provider.baseUrl` va
   all'`inner` identica (la riserva locale).
2. **Elenco dei modelli.** `GET …/v1/models` risponde 200 dal catalogo
   (`{object: list, data: [{id, object: model}]}`) **senza rete**: l'`inner`
   non riceve nulla. Ogni altro percorso sull'origine cloud risponde un 404
   locale, e anche lì l'`inner` non riceve nulla.
3. **Chiave mancante.** `POST …/v1/chat/completions` senza chiave lancia una
   `DioException(type: connectionError, error: CloudUnavailable('Manca …'))`.
4. **Tetto.** Con `gate().state == capReached` lancia una
   `DioException(type: unknown, error: CloudCapReached(...))`, e l'`inner`
   non riceve nulla.
5. **Richiesta.** Con la chiave, l'`inner` riceve `POST
   https://api.anthropic.com/v1/messages` con le intestazioni `x-api-key:
   <chiave>`, `anthropic-version: 2026-10-21` e, se c'è il ripiego,
   `anthropic-beta`. Il corpo è quello di `toAnthropicRequest`.
6. **Stream.** Con `stream: true`, la risposta 200 è uno stream `data: …` dei
   chunk tradotti, più `data: [DONE]`, man mano che arrivano. Senza
   `stream`, è un JSON `chat.completion` (`OpenAiChunkAccumulator`).
7. **Errori HTTP.** Uno stato diverso da 200 legge il corpo, al più
   `kRejectionBodyChars`, e lo classifica:
   - un `CloudUnavailable` lancia una `DioException(type: connectionError,
     error: …)`;
   - un `CloudRejected` restituisce un `ResponseBody` con lo stesso stato e
     il body JSON.
8. **Rete e annullamento.** Un `SocketException` o un timeout dell'`inner`
   diventano `CloudUnavailable('Anthropic non raggiungibile')`. `cancelFuture`
   annulla la richiesta a valle.
9. **Spesa.** Alla fine dello stream c'è un `ledger.append` e un
   `onRecord` con il costo di `CloudPriceTable`, che somma `billed` per
   modello. Il campo `project` del record vale
   `CloudEngineStore.keyFor(projectPath)`.
   - Se lo stream si rompe, per errore o annullamento, si registra lo
     stesso: input da `message_start`, output `streamedChars ~/ 4`,
     `estimated: true` (Review Focus 4).
   - Un `append` che fallisce non fa fallire la chiamata.
10. **Errore a metà.** Rifiuto o `error` a metà stream chiudono lo stream con
    una `DioException(error: CloudStreamFailed(<testo esatto>))`.

- [ ] **Step 1: Test** dei dieci punti sopra.
- [ ] **Step 2: Test della fuga della chiave** (`cloud_key_leak_test.dart`):
  la chiave `sk-ant-test-LEAKCHECK-0001` non compare in:
  - `toString()` di ogni eccezione lanciata;
  - `e.requestOptions.headers` (ogni eccezione porta le `RequestOptions`
    originali, quelle del trasporto);
  - nessuna riga del ledger;
  - nessun chunk emesso.
- [ ] **Step 3:** Esegui `flutter test test/core/services/cloud/cloud_bridge_adapter_test.dart test/core/services/cloud/cloud_key_leak_test.dart`. Atteso: FAIL.
- [ ] **Step 4: Implementa.**
  - L'adattatore costruisce **nuove** `RequestOptions` per Anthropic, con la
    chiave solo lì. Ogni eccezione porta le `options` ricevute dal trasporto.
  - L'`inner` predefinito è `IOHttpClientAdapter()`.
  - Lo stream della risposta è uno `StreamController<Uint8List>`, alimentato
    da `anthropicEvents` sul corpo di Anthropic.
- [ ] **Step 5:** Esegui gli stessi test. Atteso: PASS.
- [ ] **Step 6: Commit** `feat(cloud): the bridge adapter between the transport and Anthropic`.

### Task 11: La colonna Anthropic della tabella dei parametri

**Files:**
- Modify: `lib/core/model_params/backend_caps.dart` (`enum Dialect` `:23-36`, `engineOfDialect` `:55`, ogni riga di `kCapRows`)
- Modify: `lib/core/model_params/model_profile.dart` (`ParamLimits`: `static const NumRange cloudMaxTokens = NumRange(1, 128000);`)
- Modify: `lib/features/settings/widgets/ai/model_params/param_controls.dart` (il pallino per dialetto)
- Test: `test/core/model_params/backend_caps_test.dart`, `test/core/model_params/request_mapper_test.dart`, `test/features/settings/param_controls_test.dart`

**Interfaces:**
- Produces:
  - `Dialect.anthropic`;
  - `engineOfDialect(Dialect.anthropic) == LocalAiBackend.custom`;
  - `dialectFor` non cambia: nessun `LocalAiBackend` dà `anthropic`.

- [ ] **Step 1: Test.** `backend_caps_test.dart:72` fa già esigere una cella
  per ogni dialetto. Si aggiunge, con
  `mapRequest(p, Dialect.anthropic, engine: LocalAiBackend.custom)`:
  - **Lunghezza**: con `maxTokens: 900` il body ha `'max_tokens': 900`; con
    `200000` ha `128000`.
  - **Campionamento e budget**: con temperatura, top-p, top-k, min-p e seed
    impostati il body non ha nessuna di queste chiavi, e tutte compaiono fra
    i «Non inviato». `reasoningBudget` e «JSON extra» non partono.
  - **Ragionamento**:
    - `ThinkingMode.on` e `engineDefault` danno
      `'thinking': {'type': 'adaptive', 'display': 'summarized'}`;
    - `ThinkingMode.off` dà lo stesso `thinking`, più
      `'output_config': {'effort': 'low'}`;
    - `effort: ReasoningEffort.high`, con il ragionamento acceso, dà
      `'output_config': {'effort': 'high'}`.
  - **`stop`**: `stop: ['FINE']` dà `'stop': ['FINE']`.
  - **UI**: in `param_controls_test.dart` la riga «Temperatura» mostra un
    quinto pallino con l'etichetta `A`.
- [ ] **Step 2:** Esegui `flutter test test/core/model_params/ test/features/settings/param_controls_test.dart`. Atteso: FAIL.
- [ ] **Step 3: Implementa** le celle della spec §6.8. Le note di `Drop` sono
  esatte:
  - campionatori: `Claude 5.5 rifiuta i parametri di campionamento (400).`;
  - `thinkingTokens` e `reasoningBudgetMessage`:
    `budget_tokens è rifiutato dai Claude 5: usa l'intensità.`;
  - `keepAlive` e le estensioni dei motori locali:
    `Solo per i motori locali.`;
  - `extraJson`: `Non disponibile sui motori cloud.`

  Le righe `AppSide` copiano la nota della colonna `openai`. Le righe interne
  (`timingsPerToken`, `returnProgress`) restano solo di llama.cpp.
- [ ] **Step 4:** Esegui gli stessi test più `flutter test test/core/model_params/no_hardcoded_params_test.dart test/core/model_params/purity_test.dart`. Atteso: PASS.
- [ ] **Step 5: Commit** `feat(params): Anthropic's column in the capability table`.

### Task 12: I ritocchi al trasporto

**Files:**
- Modify: `lib/core/services/ollama_service.dart`:
  - costruttore `:198-229`;
  - `_wireFor` `:304-318`;
  - `_mapDioError` `:1312`;
  - `_parseUsage` `:1273`;
  - `FailoverEvent.describeCause` `:2027`;
  - le eccezioni `:1816` e seguenti
- Modify: `lib/core/services/local_ai_presets.dart` (`labelForUrl`)
- Modify: `lib/features/ai_assistant/services/agent_git_identity.dart:42`
- Modify: `lib/features/ai_assistant/controllers/background_agents_provider.dart:80-91` (`withModel`)
- Test: `test/core/services/ollama_service_cloud_test.dart`, `test/features/ai_assistant/agent_git_identity_test.dart`

**Interfaces:**
- Produces:
  - `OllamaService` salva l'adattatore passato: `final HttpClientAdapter? adapter;`.
  - `OllamaService copyWithModel(String model)` copia ogni campo,
    l'adattatore compreso.
  - `class CloudCapException extends OllamaException { final double capUsd; final double spentUsd; }`
  - `withModel(base, model)` diventa `model == null ? base : base.copyWithModel(model)`.

- [ ] **Step 1: Test**, con `CloudBridgeAdapter` sopra un `inner` finto:
  - **Corpo**: una `chatStream` a `https://api.anthropic.com` con un profilo
    con temperatura e ragionamento acceso manda all'`inner` un corpo Messages
    con `thinking` e senza `temperature`.
  - **Uso**: un chunk con `prompt_tokens_details.cached_tokens: 1000` dà
    `Usage.promptCached == 1000`.
  - **Ripiego al locale**: un 401 di Anthropic con riserva
    `http://127.0.0.1:8081` serve la risposta dalla riserva. Il
    `FailoverEvent.cause` è `Chiave non valida: controlla ANTHROPIC_API_KEY
    nel .env del progetto`.
  - **Tetto**: `CloudCapReached` arriva come `CloudCapException` e non tocca
    la riserva.
  - **Modello**: `copyWithModel('claude-haiku-5-5')` manda ancora
    all'adattatore cloud.
  - **Nomi**: `labelForUrl('https://api.anthropic.com') == 'Anthropic'`, e
    `agentAuthorFor` con URL cloud dà
    `BrainiacPlus (anthropic · claude-opus-5-5)`.
- [ ] **Step 2:** Esegui `flutter test test/core/services/ollama_service_cloud_test.dart test/features/ai_assistant/agent_git_identity_test.dart`. Atteso: FAIL.
- [ ] **Step 3: Implementa.**
  - `_wireFor`: con `CloudProviders.forUrl(url)` non nullo usa
    `mapRequest(params, wire == anthropicMessages ? Dialect.anthropic :
    Dialect.openai, engine: LocalAiBackend.custom, streaming:)`.
  - `_parseUsage`: `promptCached` vale `cache_n` oppure
    `prompt_tokens_details.cached_tokens`.
  - `describeCause`: un `e.error` di tipo `CloudFailure` dà `message`.
  - `_mapDioError`: `CloudCapReached` dà `CloudCapException`; un altro
    `CloudFailure` dà `OllamaException(message, statusCode:)`.
- [ ] **Step 4:** Esegui `flutter test test/core/services/ test/features/ai_assistant/`. Atteso: PASS.
- [ ] **Step 5: Commit** `feat(cloud): the transport speaks to cloud engines through the bridge`.

### Task 13: Il client per progetto

**Files:**
- Create: `lib/features/ai_assistant/models/task_origin.dart` (`enum TaskOrigin { person, automation, mcp }`)
- Create: `lib/features/settings/providers/cloud_engine_providers.dart`, `lib/features/settings/providers/project_llm_client_provider.dart`
- Test: `test/features/settings/project_llm_client_provider_test.dart`

**Interfaces:**
- Consumes: Task 2, 3, 5, 6, 10, 12, e
  `llmClientForAgentProvider` (`llm_client_provider.dart:24`).
- Produces in `cloud_engine_providers.dart`:
  - `final cloudEngineStoreProvider = Provider<CloudEngineStore>(...)`
  - `final cloudEnginesProvider = StateNotifierProvider<CloudEnginesNotifier, Map<String, ProjectCloudEngine>>(...)`
    con `void set(String projectPath, ProjectCloudEngine? engine)`, che
    scrive lo store e lo stato
  - `final projectCloudEngineProvider = Provider.family<ProjectCloudEngine?, String?>(...)`:
    null senza progetto, senza scelta, o con `localNow(clock())`
  - `final cloudClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);`
  - `final cloudSpendLedgerProvider = Provider<CloudSpendLedger>(...)` su
    `~/.brainiac/cloud_spend.jsonl`
  - `final cloudSpendRecordsProvider = StateNotifierProvider<CloudSpendNotifier, List<CloudSpendRecord>>(...)`
    con `void add(CloudSpendRecord r)`
  - `final projectMonthSpendProvider = Provider.family<double, String>(...)`
  - `final cloudInnerAdapterProvider = Provider<HttpClientAdapter?>((ref) => null);`
    è il punto d'innesto dei test
- Produces in `project_llm_client_provider.dart`:
  - `class ProjectClientKey { const ProjectClientKey({String? projectPath, String? agentId, TaskOrigin origin = TaskOrigin.person, String? model}); }`
    con uguaglianza per valore
  - `final projectLlmClientProvider = Provider.family<OllamaService, ProjectClientKey>(...)`
  - `int? cloudContextCharsFor(Ref ref, String? projectPath)`

Regole:

1. **Nessun motore cloud.** Vale quando `origin != person`, o il progetto non
   ha motore cloud. Senza `model` restituisce l'**istanza** di
   `llmClientForAgentProvider(agentId)`, con `model` restituisce
   `withModel(llmClientForAgentProvider(null), model)`.
2. **Motore cloud.** Il modello è:
   - `model`, se è del catalogo del servizio;
   - se `model` non è del catalogo: regola 1;
   - senza `model`: `engine.model`.

   L'`OllamaService` ha:
   - `baseUrl: provider.baseUrl`;
   - la riserva `settings.aiTarget.baseUrl` e `.model`, **anche** con
     `aiFailoverEnabled` spento;
   - `httpClientAdapter: CloudBridgeAdapter(...)`, con `keyOf` da
     `ProjectKeyReader` e `gate` letto **alla chiamata** con `ref.read`;
   - `onFailover` verso `lastFailoverProvider`.

   Il provider osserva solo la scelta del progetto e i campi della riserva,
   non la spesa.
3. `cloudContextCharsFor` restituisce `engine.contextChars` con un motore
   cloud, null altrimenti.

- [ ] **Step 1: Test** (`ProviderContainer` con override di store, ledger,
  orologio e `cloudInnerAdapterProvider`):
  - un progetto senza cloud riceve `same(...)` l'istanza di
    `llmClientForAgentProvider('x')`;
  - un progetto cloud ha `baseUrl == 'https://api.anthropic.com'`, il modello
    scelto e `fallbackBaseUrl == settings.aiTarget.baseUrl`;
  - `origin: automation` e `origin: mcp` ricevono il locale;
  - `model: 'claude-haiku-5-5'` va al cloud con Haiku, `model:
    'qwen3.8-27b'` al locale;
  - con `localUntil` nel futuro il client è locale;
  - `cloudContextCharsFor` dà `120000` per il cloud e null per un locale.
- [ ] **Step 2:** Esegui `flutter test test/features/settings/project_llm_client_provider_test.dart`. Atteso: FAIL.
- [ ] **Step 3: Implementa.** Il `refusalFallback` dell'adattatore vale
  `engine.refusalFallback && provider.model(m)?.refusalFallback == true`.
- [ ] **Step 4:** Esegui lo stesso test. Atteso: PASS.
- [ ] **Step 5: Commit** `feat(cloud): one LLM client per project, cloud only where turned on`.

### Task 14: L'origine dei compiti in background

**Files:**
- Modify: `lib/features/ai_assistant/models/background_task.dart`: campi `:89-171`, costruttore `:173`, `knownKeys` `:277-300`, `toJson` `:302`, `fromJson` `:331`
- Modify: `lib/features/ai_assistant/services/background_agent_queue.dart` (`enqueue` `:452`, `_add` `:469`)
- Modify: `lib/features/automation/controllers/automation_controller.dart:729-731`
- Modify: `lib/features/ai_assistant/mcp/mcp_spool_provider.dart:45-47`
- Test: `test/features/ai_assistant/background_task_origin_test.dart`

**Interfaces:**
- Produces:
  - `BackgroundTask.origin` (`TaskOrigin`, predefinito `person`). La chiave
    JSON `origin` si scrive solo se il valore non è `person`; un file vecchio
    senza chiave vale `person`.
  - `enqueue(prompt, {..., TaskOrigin origin = TaskOrigin.person})`.

- [ ] **Step 1: Test.**
  - Andata e ritorno JSON con `origin: automation`.
  - Un JSON senza `origin` vale `person`, e `copyWith` lo conserva.
  - Il `dispatchToAgent` delle automazioni accoda con `TaskOrigin.automation`.
  - `drain` dello spool MCP accoda con `TaskOrigin.mcp` e `planMode: true`.
- [ ] **Step 2:** Esegui `flutter test test/features/ai_assistant/background_task_origin_test.dart`. Atteso: FAIL.
- [ ] **Step 3: Implementa.**
  - In `automation_controller.dart`, il closure del controller passa
    `origin: TaskOrigin.automation`. Il typedef `AgentTaskDispatcher` non
    cambia.
  - Lo spool riceve un closure
    `(prompt, {projectPath, planMode = false}) => queue.enqueue(prompt, projectPath: projectPath, planMode: planMode, origin: TaskOrigin.mcp)`.
- [ ] **Step 4:** Esegui `flutter test test/features/ai_assistant/ test/features/automation/`. Atteso: PASS.
- [ ] **Step 5: Commit** `feat(ai): background tasks know who started them`.

### Task 15: Chat, agente in primo piano e «Approfondisci»

**Files:**
- Modify: `lib/features/ai_assistant/controllers/ai_chat_controller.dart`:
  - `agentRunnerProvider` `:201-226`;
  - `buildAgenticRunner` `:431-538`;
  - la costruzione del controller `:1155-1160`;
  - la scelta vision `:3581-3590`
- Modify: `lib/features/ai_assistant/research/research_controller.dart:157`
- Test: `test/features/ai_assistant/chat_cloud_project_test.dart`

**Interfaces:**
- Consumes: `projectLlmClientProvider`, `cloudContextCharsFor` (Task 13),
  `CloudProviders.forUrl` (Task 2).
- Produces: `buildAgenticRunner({..., int? contextChars})`. Non nullo, vince
  su `tuningFor(...).contextChars`.

- [ ] **Step 1: Test**, con `chat_send_harness.dart` e
  `cloudInnerAdapterProvider` finto:
  - **Chat**: con `activeProjectProvider` su un progetto cloud e la chiave
    finta nel suo `.env`, un messaggio arriva all'`inner` come `POST
    https://api.anthropic.com/v1/messages`.
  - **Immagini**: un messaggio con un'immagine non va al modello vision di
    Ollama: l'immagine è un blocco `image` nel corpo Messages.
  - **Agente**: in Agente il runner ha `maxContextChars == 120000`.
  - **Senza cloud**: con un progetto non cloud nulla cambia, e il client è
    quello di `ollamaServiceProvider`.
  - **Ricerca**: «Approfondisci» di un progetto cloud usa il client cloud.
- [ ] **Step 2:** Esegui `flutter test test/features/ai_assistant/chat_cloud_project_test.dart`. Atteso: FAIL.
- [ ] **Step 3: Implementa.**
  - Ogni lettura del client legata al progetto passa da
    `projectLlmClientProvider(ProjectClientKey(projectPath: ref.read(activeProjectProvider)))`.
  - Il vision si salta con `CloudProviders.forUrl(llm.baseUrl) != null`.
  - Telefono e voce passano dalla chat, e non chiedono altro.
- [ ] **Step 4:** Esegui `flutter test test/features/ai_assistant/`. Atteso: PASS.
- [ ] **Step 5: Commit** `feat(cloud): a cloud project's chat, agent and research use its engine`.

### Task 16: Coda in background e team

**Files:**
- Modify: `lib/features/ai_assistant/controllers/background_agents_provider.dart`: `:217`, `:251-271`, `:283-333`, `:359-369`
- Test: `test/features/ai_assistant/background_cloud_project_test.dart`

**Interfaces:**
- Consumes: Task 13 e 14.

- [ ] **Step 1: Test.**
  - **Persona**: un compito con `origin: person` su un progetto cloud manda
    il pianificatore, la sintesi, i lavoratori e un sottoagente senza
    `model` all'adattatore cloud.
  - **Programmi**: lo stesso compito con `origin: automation` resta tutto
    locale.
  - **Sottoagente**: con `model: 'claude-haiku-5-5'` va al cloud con Haiku.
  - **Contesto**: il runner del lavoratore ha `maxContextChars == 120000`.
  - **Tetto**: un `CloudCapException` porta il compito in `failed`, con
    `error` uguale al testo del tetto.
- [ ] **Step 2:** Esegui `flutter test test/features/ai_assistant/background_cloud_project_test.dart`. Atteso: FAIL.
- [ ] **Step 3: Implementa.**
  - Dentro `run:`, un helper `OllamaService client(String? agentId, {String? model})`
    legge
    `projectLlmClientProvider(ProjectClientKey(projectPath: task.projectPath, agentId: agentId, origin: task.origin, model: model))`.
  - La sonda `:217` usa `client(null)`.
  - Il lavoratore passa
    `contextChars: task.origin == TaskOrigin.person ? cloudContextCharsFor(ref, task.projectPath) : null`.
- [ ] **Step 4:** Esegui `flutter test test/features/ai_assistant/`. Atteso: PASS.
- [ ] **Step 5: Commit** `feat(cloud): background and team work of a cloud project use its engine`.

### Task 17: I consumi

**Files:**
- Modify: `lib/features/ai_assistant/knowledge/graph_recorder.dart:14` (`RunMeta`)
- Modify: dove si costruisce `RunMeta`: `ai_chat_controller.dart:2581`, `:2896`; `background_agents_provider.dart:463`; `team_orchestrator.dart:735`
- Modify: `lib/features/ai_assistant/usage/usage_providers.dart:119-126`
- Modify: `lib/features/ai_assistant/usage/usage_screen.dart` (dopo «PER MODELLO», `:149-157`)
- Test: `test/features/ai_assistant/usage/usage_providers_test.dart`, `test/features/ai_assistant/usage/usage_screen_cloud_test.dart`

**Interfaces:**
- Produces:
  - `RunMeta.model` (`String?`), con il `lastModel` del client che ha
    lavorato;
  - `recordRunUsage` usa `meta.model ?? usageModelNameProvider()`.

- [ ] **Step 1: Test.**
  - Con `RunMeta(model: 'claude-opus-5-5')` la riga del registro ha quel
    modello, anche se il client globale ha un altro `lastModel`.
  - La schermata con due record cloud del progetto `/p/alfa` mostra il pannello
    `SPESA CLOUD REALE` con:
    - la riga `alfa`;
    - `Anthropic · claude-opus-5-5`;
    - `3,40 / 20,00 $ questo mese`;
    - il totale da sempre.
  - Senza record cloud il pannello non c'è.
- [ ] **Step 2:** Esegui `flutter test test/features/ai_assistant/usage/`. Atteso: FAIL.
- [ ] **Step 3: Implementa** il pannello nello stile degli altri `HudPanel`
  della schermata. Legge `cloudSpendRecordsProvider` e `cloudEnginesProvider`.
- [ ] **Step 4:** Esegui lo stesso comando. Atteso: PASS.
- [ ] **Step 5: Commit** `fix(usage): a run records the model that worked, and cloud spend shows apart`.

### Task 18: Il pannello «Variabili d'ambiente»

**Files:**
- Create: `lib/features/ai_assistant/widgets/project/project_env_panel.dart`, `lib/features/ai_assistant/widgets/project/env_git_ops.dart`
- Modify: `lib/features/dashboard/screens/project_detail_screen.dart`:
  - `_panelTitles` `:184-201`;
  - le costanti `:206-224`;
  - `_guarded` `:232-241`;
  - `_floatingPanels` `:1423`;
  - il menu ⋯, con l'`onSelected` `:2017-2053` e il gruppo «KIT DEL PROGETTO» `:2095-2148`
- Test: `test/features/ai_assistant/widgets/project_env_panel_test.dart`

**Interfaces:**
- Consumes: Task 3, `verifyCloudKey` (Task 10), `kCloudKeyEnvVars`.
- Produces:
  - `abstract class EnvGitOps { Future<bool> isRepo(String dir); Future<bool> isIgnored(String dir); Future<bool> isTracked(String dir); Future<void> ignore(String dir); Future<void> untrack(String dir); }`
    e `class ProcessEnvGitOps implements EnvGitOps`, con i comandi:
    `git -C <dir> rev-parse --is-inside-work-tree`,
    `git -C <dir> check-ignore -q .env`,
    `git -C <dir> ls-files --error-unmatch .env`, una riga `.env` aggiunta a
    `.gitignore`, e `git -C <dir> rm --cached -- .env`;
  - `ProjectEnvPanel({super.key, required String projectPath, ValueNotifier<bool>? dirty, VoidCallback? onSaved, EnvGitOps gitOps = const ProcessEnvGitOps(), Future<KeyCheck> Function(CloudProvider, String)? verify})`
    con `ReportsUnsavedEdits`, sul modello di `project_rules_panel.dart:36-264`.

- [ ] **Step 1: Test di widget.**
  - **Elenco**: le variabili del `.env` sono in ordine, con il valore
    mascherato `••••••••`. «Mostra» rivela il valore di quella riga.
  - **Modifica**: aggiungere, modificare e togliere una variabile e premere
    «Salva» scrive il file. `ProjectEnvFile.parse(file).valueOf(...)` dà i
    valori nuovi e i commenti restano.
  - **Nomi doppi**: c'è l'avviso
    `NAME compare due volte: vale l'ultima`.
  - **Primo salvataggio in un repo**: con `isIgnored` falso chiama
    `ignore`. Con `isTracked` vero si vede `.env è nel repository: la chiave
    finirebbe nei commit`, e «Smetti di tracciarlo», dopo la conferma,
    chiama `untrack`.
  - **Verifica**: accanto a `ANTHROPIC_API_KEY` c'è `ServiceMark` con il
    logo di Claude, e «Verifica» con un `verify` finto mostra `valida`,
    `non valida` o `nessuna rete`.
  - **Bozza**: una bozza non salvata segna `dirty`.
- [ ] **Step 2:** Esegui `flutter test test/features/ai_assistant/widgets/project_env_panel_test.dart`. Atteso: FAIL.
- [ ] **Step 3: Implementa.**
  - Il pannello: `ProjectPanelHeader(icon: AppIcons.<chiave esistente>,
    title: "Variabili d'ambiente", hint: 'Il file .env del progetto: anche
    gli agenti lo leggono e lo modificano')`.
  - Il pannello flottante `_pEnv = 'env'` ha titolo `VARIABILI D'AMBIENTE`
    e `Size(460, 520)`.
  - La voce del menu è `_menuItem('env', …, "Variabili d'ambiente", 'Il
    file .env del progetto', accent)`.
  - Niente voce vocale: `ProjectPanel` di `voice_action_sets.dart` non
    cambia.
- [ ] **Step 4:** Esegui `flutter test test/features/ai_assistant/widgets/ test/features/dashboard/`. Atteso: PASS.
- [ ] **Step 5: Commit** `feat(projects): edit a project's .env from BrainiacPlus`.

### Task 19: Il pannello «Motore AI»

**Files:**
- Create: `lib/features/ai_assistant/widgets/project/project_engine_panel.dart`
- Modify: `lib/features/dashboard/screens/project_detail_screen.dart`: le stesse cinque zone del Task 18, più il rail `_dockedContext` `:857-925` sul modello di `craftShown` `:867-869`
- Test: `test/features/ai_assistant/widgets/project_engine_panel_test.dart`

**Interfaces:**
- Consumes: Task 2, 3, 5, 6, 13, `verifyCloudKey`.
- Produces: `ProjectEnginePanel({super.key, required String projectPath, ValueNotifier<bool>? dirty, VoidCallback? onSaved, VoidCallback? onOpenEnv})`.

- [ ] **Step 1: Test di widget.**
  - **Accensione**: la scelta «Cloud con chiave API» col modello
    `claude-sonnet-5-5` e il tetto `30` **non** si salva finché «Ho capito»
    è spenta. Dopo il salvataggio lo store ha `provider: anthropic`,
    `model: claude-sonnet-5-5`, `capUsd: 30` e `acceptedAt` di adesso.
  - **Modifica e spegnimento**: una modifica successiva tiene `acceptedAt`;
    «Motore dell'app (locale)» e «Salva» tolgono la voce.
  - **Menu dei modelli**: ogni modello ha il prezzo, per esempio
    `Claude Opus 5.5 · 4/20 $ per milione`.
  - **Stato della chiave**: `ANTHROPIC_API_KEY nel .env: trovata` o
    `manca`. «Apri Variabili d'ambiente» chiama `onOpenEnv`.
  - **Contesto**: il campo vale `120000` di base. La stima con Opus 5.5 dice
    `Una chiamata oltre il limite: circa 0,15 $ con Claude Opus 5.5`, cioè
    120 000 / 4 token × 5 $ / 1M, arrotondato a 2 decimali.
  - **Ripiego**: l'interruttore «Se Claude rifiuta, riprova con un altro
    modello» non c'è con Haiku 5.5; al suo posto la nota `Haiku 5.5 non ha
    il ripiego`.
  - **Testi fissi**: la divulgazione e il consiglio sulla Console hanno i
    testi esatti di Global Constraints.
  - **Rail**: la card c'è solo quando `projectCloudEngineProvider` del
    progetto non è null.
- [ ] **Step 2:** Esegui `flutter test test/features/ai_assistant/widgets/project_engine_panel_test.dart`. Atteso: FAIL.
- [ ] **Step 3: Implementa.**
  - Il pannello flottante `_pEngine = 'engine'` ha titolo `MOTORE AI`, e la
    voce del menu sta nel «KIT DEL PROGETTO».
  - La card nel rail ha `ServiceMark([ServiceLogo.claude])`, il modello e
    `spesa / tetto $`, e al tocco apre il pannello.
  - `onOpenEnv` apre `_pEnv`.
- [ ] **Step 4:** Esegui `flutter test test/features/ai_assistant/widgets/ test/features/dashboard/`. Atteso: PASS.
- [ ] **Step 5: Commit** `feat(projects): turn a project's cloud engine on from its own panel`.

### Task 20: Chat, tetto, avviso e Impostazioni

**Files:**
- Create: `lib/features/ai_assistant/widgets/chat/cloud_engine_chip.dart`, `lib/features/settings/widgets/ai/cloud_projects_section.dart`
- Modify: `lib/features/ai_assistant/widgets/chat/ai_chat_panel.dart` (`backendChips` `:607-611`, il layout stretto da `:615`); `lib/features/ai_assistant/screens/ai_chat_screen.dart:26-37,72`
- Modify: `lib/features/ai_assistant/controllers/ai_chat_controller.dart` (la via d'errore di invio e run)
- Modify: `lib/features/settings/providers/cloud_engine_providers.dart` (l'avviso all'80 %)
- Modify: `lib/features/settings/screens/tabs/ai_services_tab.dart` (dopo `_sectionRouting` `:245`, nell'ordine stretto `:522-589` e nella colonna destra larga `:435-448`)
- Test: `test/features/ai_assistant/widgets/cloud_engine_chip_test.dart`, `test/features/settings/cloud_projects_section_test.dart`, `test/features/settings/cloud_warning_test.dart`

**Interfaces:**
- Produces:
  - `const CloudEngineChip({super.key})`;
  - `final cloudCapNoticeProvider = StateProvider<CloudCapNotice?>((ref) => null);`
    con `class CloudCapNotice { final String projectPath; final double capUsd; final double spentUsd; }`;
  - `CloudCapCard({super.key})`;
  - `CloudProjectsSection({super.key})`.

- [ ] **Step 1: Test.**
  - **Chip**: si vede solo con un progetto cloud attivo e mostra
    `claude-opus-5-5 · cloud · 3,40 / 20,00 $`. Il suggerimento, cercato con
    `findTooltip`, è `Questo progetto usa Claude con la sua chiave API`.
  - **Card del tetto**: un invio che fallisce con `CloudCapException` mette
    un `CloudCapNotice`.
    - «Continua in locale questo mese» imposta
      `localUntil = startOfNextMonth(now)`, e il client torna locale;
    - «Alza il tetto» apre un dialogo col campo del tetto, e il salvataggio
      lo scrive;
    - «Ferma» toglie la card.
  - **Avviso all'80 %**: un `CloudSpendNotifier.add` che porta il progetto
    da `ok` a `warn` chiama `showGlobalSnack` col testo esatto e, con
    `notificationsEnabled`, `systemNotifierProvider.show`. Una seconda
    volta nello stesso mese non lo fa (resta `warnedMonth`); nel mese dopo
    sì (Review Focus 5).
  - **Impostazioni**: la sezione elenca i progetti cloud con
    `ServiceMark`, il modello e `spesa / tetto $`. Senza progetti dice
    `Nessun progetto usa il cloud`.
- [ ] **Step 2:** Esegui `flutter test test/features/ai_assistant/widgets/cloud_engine_chip_test.dart test/features/settings/cloud_projects_section_test.dart test/features/settings/cloud_warning_test.dart`. Atteso: FAIL.
- [ ] **Step 3: Implementa.**
  - La sezione delle Impostazioni:
    `_AiSection(icon: AppIcons.<cloud esistente>, title: 'Progetti con motore cloud', subtitle: 'Si accende dal pannello «Motore AI» del progetto', build: (_) => const CloudProjectsSection())`.
  - L'avviso segue lo schema di `system_health_provider.dart:65-71`.
- [ ] **Step 4:** Esegui `flutter test test/features/`. Atteso: PASS.
- [ ] **Step 5: Commit** `feat(cloud): the chat shows the cloud engine, its spend and the cap`.

### Task 21: `CLAUDE.md`, prova dal vivo e gate

**Files:**
- Modify: `.claude/CLAUDE.md`: la riga «Gli endpoint AI sono **solo loopback**…» della sezione «Fatti non deducibili dal codice», e la Mappa
- Create: `test/live/cloud_engine_live_check_test.dart`

- [ ] **Step 1: `CLAUDE.md`.** La riga diventa: «Gli endpoint AI sono **solo
  loopback per scelta di sicurezza deliberata** dell'utente — non è un bug da
  "sistemare" — salvo i motori cloud con chiave API accesi per singolo
  progetto (spec `2026-11-20-cloud-engine-keys`): chiave nel `.env` del
  progetto, scelta in `~/.brainiac/cloud_engines.json`, spesa in
  `~/.brainiac/cloud_spend.jsonl`». Nella Mappa una voce **Motori cloud**:
  - `lib/core/services/cloud/` (adattatore, listino, registro);
  - i pannelli «Motore AI» e «Variabili d'ambiente»;
  - le regole: lavoro di programmi locale, gli agenti vedono i `.env` con le
    chiavi oscurate;
  - il design.
- [ ] **Step 2: La prova dal vivo.** `skip` senza `CLOUD_LIVE=1`. Legge il
  progetto da `CLOUD_LIVE_PROJECT`, la cui chiave sta nel `.env`, e non
  stampa mai la chiave.
  1. `verifyCloudKey` dà `valid`.
  2. Una `chatStream` con `claude-haiku-5-5` e `max_tokens` 64 risponde
     non vuota.
  3. Una `chatCollected` con uno strumento finto restituisce un
     `NativeToolCall`.
  4. Stampa token e dollari da `cloud_spend.jsonl` (temporaneo per la
     prova), e afferma `usd < 0.01`.
- [ ] **Step 3: Gate.** `dart format lib test && flutter analyze &&
  flutter test`. Atteso: nessun cambio di formato, `No issues found!`, tutti
  i test verdi. `flutter test | tail` nasconde il codice d'uscita: va
  controllato `$?`.
- [ ] **Step 4: Commit** `docs(claude): cloud engines are the per-project exception to loopback`.
- [ ] **Step 5: Prova dal vivo, solo dopo l'ok esplicito della persona.**
  `CLOUD_LIVE=1 CLOUD_LIVE_PROJECT=<progetto> flutter test test/live/cloud_engine_live_check_test.dart`.
  Costo atteso sotto 0,01 $.

### Task 22 (fase 2): OpenAI, Gemini, OpenRouter

**Files:**
- Modify: `cloud_provider.dart`, `cloud_prices.dart`, `cloud_bridge_adapter.dart`, `service_logo.dart` (+ `ServiceLogo.openRouter` e il suo asset), `test/core/services/service_logo_test.dart:53`, `project_engine_panel.dart`
- Test: i test dei Task 2, 10 e 19, estesi

- [ ] **Step 1: Verifica le fonti.** Alla costruzione, dalle pagine
  ufficiali (con data e URL nel codice): gli URL base, i percorsi, gli id
  dei modelli e i prezzi di OpenAI, Gemini (endpoint compatibile OpenAI di
  Google) e OpenRouter (la sua API dei modelli riporta i prezzi), e il logo
  ufficiale di OpenRouter.
- [ ] **Step 2: Test.**
  - **Intestazioni**: le richieste partono con
    `Authorization: Bearer <chiave>`.
  - **Percorsi**: ogni servizio ha il suo, per esempio Gemini
    `…/v1beta/openai/chat/completions`.
  - **Uso**: `stream_options.include_usage` è sempre acceso, e la spesa si
    conta dall'`usage` OpenAI.
  - **Logo**: `service_logo_test.dart:53` accetta i loghi mostrati da un
    motore **o** da un servizio cloud.
  - **Pannello**: il menu del servizio offre i quattro servizi.
  - **Scrubber**: copre già le quattro variabili.
- [ ] **Step 3:** Implementa e porta i test a verde. Poi gate.
- [ ] **Step 4: Commit** `feat(cloud): OpenAI, Gemini and OpenRouter as project engines`.
- [ ] **Step 5: Prova dal vivo per servizio**, solo con l'ok e se la persona
  ha la chiave.
