# AI settings: engines that explain themselves, and the routing view

Date: 2026-10-12. Scope: the «AI» tab of Settings.

## Why

The user asked: «gli engine che posso scegliere sono llama, ds4, qwen3.8 e
personalizzato? llama e qwen3.8 usano architettura diversa? qwen3.8 ha accesso
agli esperti in SSD?». The tab offered four segments with one-line tooltips and
explained none of it. Separately, the reserve engine was broken without saying
so: an agent task died on 2026-10-11 17:24 with «Il motore AI non ha il modello
`bartowski/Mistral-Small-24B-Instruct-2501-GGUF:Q4_K_M`».

## Facts (verified 2026-10-12)

| Engine | Server | Model | Where it lives | Architecture | Speed |
|---|---|---|---|---|---|
| Ollama | `ollama serve` :11434 | the one chosen | VRAM, loaded on demand, unloaded when idle | engine llama.cpp/ggml, same family as Qwen | no `/metrics` |
| DeepSeek (DS4) | ds4-server :8000 via `ds4ctl` | `deepseek-v4-flash`, fixed | experts streamed from SSD (`--ssd-streaming`, 22 GB expert cache) | Mixture-of-Experts | ~2.4 tok/s |
| Qwen (llama.cpp) | llama-server b11081 :8081 via `qwenctl` | `qwen3.8-27b`, GGUF `qwen35` arch, 17.6 GB | all in VRAM, ~24.5 of 32 GB with 64k context | dense, 1 MTP layer for speculative decoding (~0.6 acceptance) | 45–56 tok/s, ~1100 t/s prefill |
| Personalizzato | any OpenAI-compatible URL | the one typed | depends | depends | — |

The GPU holds one big model at a time. `qwenctl` refuses with DS4 up; `ds4ctl`
does not check Qwen, the app does (`Ds4ControlService._gpuHolder`). Neither
looks at models Ollama holds in VRAM (`/api/ps`).

## Root causes

1. `ollamaModelName` had three jobs: the Ollama model, the «Personalizzato»
   model, and the reserve model for DS4/Qwen. The value on this machine is the
   GGUF name of an old custom llama.cpp server, so the reserve asked Ollama for
   a model it never had. The only warning appeared with the primary engine
   already off, and the fix took three trips through the selector.
2. `ollamaEndpoint` is not Ollama's address (fixed at :11434): only
   «Personalizzato» reads it. Its value, `http://localhost:8080`, is the port of
   the Go backend and of the `llamacpp` Docker container, not an engine of the
   app.

## Design

- **Settings**: `aiFallbackBackend` (null = the preset's default pairing) and
  `aiFallbackModel` (null = the model chosen under Ollama, as before).
  `LocalAiPresets.resolve` takes both; `ExtendedAppSettings.aiTarget` is the one
  place that passes them, so client, status dots and HUD agree.
- **Validation**: the reserve model is picked from what Ollama lists, never
  typed. A saved name Ollama lacks is flagged where the route is drawn, with the
  installed models one tap away.
- **Engine picker**: four tiles instead of four segments. Each says model,
  where it lives, architecture, speed (live from llama.cpp `/metrics` totals,
  else the measured reference), start cost, GPU footprint and whether it runs.
  The selected engine gets a paragraph that answers the questions above. An
  engine the GPU cannot take says who holds it and offers the one action that
  frees it (stop Qwen, stop DS4, stop Rizzo, unload the Ollama model).
- **Instradamento**: primary → reserve as two hops with health, «Prova», and
  start/stop for Qwen/DS4; the reserve engine and model chosen there; the last
  failover with its cause, kept across restarts; who answers chat, agent mode,
  background tasks and images, with per-agent overrides.
- **Failover log**: `OllamaService.onFailover` reports each hand-over with the
  primary's failure and the reserve's outcome.
- **:8080**: «Personalizzato» names the Go backend / Docker port when it sees
  it on loopback, and offers to forget the address.

## Added mid-session (user request: «migliora il log e il motore decisioni»)

- **Server log**: titled by engine; a digest above the tail (generating now,
  last answer with tokens/time/tok/s/draft acceptance, DS4 listening since);
  views «Eventi» (default, hides llama-server progress ticks) · «Tutto» ·
  «Problemi (N)»; problem count as a pill; compact when empty; Qwen's log
  path copyable.
- **Decision engine**: device, model and load time from Rizzo's `/health`;
  says the one question the app asks (destructive agent command, confirm
  above 0,85) and that it only adds caution; «Prova su due comandi» runs the
  agent's own question (`kDestructiveQuestion`) on two sample commands.

## Verified

Widgets rendered with Roboto, DejaVu Sans Mono and Lucide at 1280×720,
2560×1440 and 760 wide (`test/zz_render`, local only), and the real tab in
a separate profile instance with live data at 1280×720 and 1600×1100.

## Non-goals

No change to the loopback-only posture, to `~/ai/scripts`, or to the per-agent
pairing rules beyond reading the same reserve choice.
