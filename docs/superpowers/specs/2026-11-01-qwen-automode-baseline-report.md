# Qwen automode baseline — 2026-11-01

Server: llama-server b11081 ROCm, Qwen3.8-27B-UD-Q4_K_XL, -c 65536, 4 slot, MTP n=3. Driver: tool/project_agent_drive_test.dart (worktree qwen-brainiacplus-automode-baseline-b9855a, main 69123775), progetto = clone di BrainiacPlus main, Agente profile dell'utente (thinking on, 8192+8192 token, mappa accesa). Un braccio = 2 compiti × 3 ripetizioni, GPU libera (waitMs ≤ 11 ms ovunque).

T1 = aggiungi un gruppo di test verifyCommandForKind + flutter test mirato (verify via .brainiac/project.json). T2 = spiega fallbackFor/defaultFallback senza scrivere.

Colonne: mediane su 3 run. genTokS = decode tok/s dal server; promptTokS = lettura prompt tok/s; srvPromptS = secondi di lettura prompt per compito; srvPromptCachedTok = token di prompt serviti dalla cache KV; thinkShare = 1 − token visibili/token generati; modelMs = tempo modello per compito.

| cfg | task | n | ok | genTokS | promptTokS | srvPromptS | srvPromptTok | srvPromptCachedTok | promptEvalMsMax | thinkShare | steps | modelCalls | toolCalls | completionTokens | modelMs | wall_s | acceptRate |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| base | T1 | 3 | 3 | 53.8 | 914.5 | 12.4 | 11526.0 | 67812.0 | 3544.0 | 0.8 | 7 | 7 | 9 | 5069 | 107407 | 127 | 0.7 |
| base | T2 | 3 | 3 | 54.2 | 919.4 | 3.6 | 2928.0 | 17211.0 | 1921.0 | 0.6 | 3 | 3 | 4 | 1210 | 27310 | 29 | 0.7 |
| cram | T1 | 3 | 3 | 55.8 | 886.9 | 10.3 | 9115.0 | 67306.0 | 3262.0 | 0.8 | 7 | 7 | 9 | 3856 | 86651 | 108 | 0.7 |
| cram | T2 | 3 | 3 | 52.1 | 960.1 | 4.8 | 4544.0 | 17280.0 | 2324.0 | 0.5 | 3 | 3 | 3 | 1050 | 25912 | 27 | 0.7 |
| lowreason | T1 | 3 | 3 | 57.7 | 912.7 | 13.8 | 13690.0 | 53375.0 | 3741.0 | 0.6 | 6 | 6 | 9 | 1852 | 45621 | 66 | 0.8 |
| lowreason | T2 | 3 | 3 | 52.8 | 969.3 | 4.6 | 4475.0 | 17244.0 | 2301.0 | 0.5 | 3 | 3 | 3 | 947 | 24325 | 26 | 0.7 |
| medreason | T1 | 3 | 3 | 56.3 | 935.6 | 11.0 | 10254.0 | 58148.0 | 4601.0 | 0.6 | 6 | 6 | 8 | 1626 | 40862 | 61 | 0.7 |
| medreason | T2 | 3 | 3 | 50.9 | 947.9 | 4.8 | 4537.0 | 17097.0 | 2298.0 | 0.2 | 3 | 3 | 2 | 533 | 16337 | 18 | 0.6 |
| mtpng | T1 | 3 | 3 | 56.2 | 926.0 | 12.2 | 11331.0 | 57859.0 | 3352.0 | 0.7 | 7 | 7 | 9 | 2822 | 67610 | 88 | 0.6 |
| mtpng | T2 | 3 | 3 | 53.4 | 750.8 | 2.1 | 1543.0 | 17211.0 | 1413.0 | 0.5 | 3 | 3 | 3 | 965 | 21649 | 24 | 0.7 |
| nomap | T1 | 3 | 3 | 55.5 | 929.9 | 14.6 | 13878.0 | 71646.0 | 4859.0 | 0.7 | 7 | 7 | 9 | 2695 | 63649 | 84 | 0.7 |
| nomap | T2 | 3 | 3 | 53.3 | 959.5 | 4.7 | 4544.0 | 18042.0 | 2298.0 | 0.6 | 3 | 3 | 2 | 892 | 22627 | 24 | 0.7 |
| np1 | T1 | 3 | 3 | 55.4 | 942.1 | 15.0 | 14157.0 | 65046.0 | 4677.0 | 0.7 | 7 | 7 | 9 | 3284 | 73823 | 94 | 0.7 |
| np1 | T2 | 3 | 3 | 53.1 | 838.0 | 2.5 | 2077.0 | 15664.0 | 1587.0 | 0.5 | 3 | 3 | 2 | 895 | 20785 | 22 | 0.7 |

base/T1/r1 completed completed steps 7 tools {'readFile': 4, 'grep': 1, 'editFile': 1, 'run': 1, 'verify': 1, 'done': 1} gen 56.2 tok/s think 0.743 wall 98
base/T1/r2 completed completed steps 7 tools {'readFile': 4, 'grep': 1, 'editFile': 1, 'run': 1, 'verify': 1, 'done': 1} gen 53.8 tok/s think 0.833 wall 127
base/T1/r3 completed completed steps 6 tools {'readFile': 4, 'grep': 1, 'editFile': 1, 'run': 1, 'verify': 1, 'done': 1} gen 51.9 tok/s think 0.838 wall 138
base/T2/r1 completed completed steps 5 tools {'grep': 1, 'readFile': 3, 'done': 1} gen 54.2 tok/s think 0.499 wall 29
base/T2/r2 completed completed steps 3 tools {'readFile': 2, 'done': 1} gen 54.2 tok/s think 0.573 wall 30
base/T2/r3 completed answered steps 3 tools {'grep': 2, 'listDir': 1, 'readFile': 1} gen 53.3 tok/s think 0.57 wall 24
cram/T1/r1 completed completed steps 7 tools {'readFile': 4, 'grep': 1, 'editFile': 1, 'run': 1, 'verify': 1, 'done': 1} gen 55.8 tok/s think 0.785 wall 108
cram/T1/r2 completed completed steps 7 tools {'readFile': 4, 'grep': 1, 'editFile': 1, 'run': 1, 'verify': 1, 'done': 1} gen 56.6 tok/s think 0.778 wall 97
cram/T1/r3 completed completed steps 7 tools {'readFile': 4, 'grep': 1, 'editFile': 1, 'run': 1, 'verify': 1, 'done': 1} gen 53.2 tok/s think 0.805 wall 117
cram/T2/r1 completed completed steps 3 tools {'readFile': 2, 'done': 1} gen 49.6 tok/s think 0.542 wall 32
cram/T2/r2 completed completed steps 3 tools {'grep': 1, 'readFile': 2, 'done': 1} gen 54.1 tok/s think 0.511 wall 27
cram/T2/r3 completed completed steps 3 tools {'readFile': 2, 'done': 1} gen 52.1 tok/s think 0.459 wall 27
lowreason/T1/r1 completed completed steps 5 tools {'readFile': 4, 'grep': 1, 'editFile': 1, 'run': 1, 'verify': 1, 'done': 1} gen 58.6 tok/s think 0.64 wall 66
lowreason/T1/r2 completed completed steps 8 tools {'readFile': 4, 'grep': 1, 'editFile': 2, 'run': 2, 'verify': 1, 'done': 1} gen 57.7 tok/s think 0.576 wall 78
lowreason/T1/r3 completed completed steps 6 tools {'readFile': 4, 'grep': 1, 'editFile': 1, 'run': 1, 'verify': 1, 'done': 1} gen 56.5 tok/s think 0.617 wall 60
lowreason/T2/r1 completed completed steps 3 tools {'readFile': 2, 'done': 1} gen 52.8 tok/s think 0.458 wall 23
lowreason/T2/r2 completed completed steps 3 tools {'readFile': 2, 'done': 1} gen 52.6 tok/s think 0.489 wall 26
lowreason/T2/r3 completed completed steps 3 tools {'readFile': 2, 'done': 1} gen 54.3 tok/s think 0.447 wall 27
medreason/T1/r1 completed completed steps 7 tools {'readFile': 3, 'grep': 1, 'editFile': 1, 'run': 1, 'verify': 1, 'done': 1} gen 56.3 tok/s think 0.589 wall 71
medreason/T1/r2 completed completed steps 5 tools {'readFile': 3, 'grep': 1, 'editFile': 1, 'run': 1, 'verify': 1, 'done': 1} gen 58.0 tok/s think 0.403 wall 50
medreason/T1/r3 completed completed steps 6 tools {'readFile': 2, 'grep': 1, 'editFile': 1, 'run': 1, 'verify': 1, 'done': 1} gen 56.2 tok/s think 0.628 wall 61
medreason/T2/r1 completed answered steps 3 tools {'readFile': 2} gen 50.9 tok/s think 0.194 wall 18
medreason/T2/r2 completed answered steps 3 tools {'readFile': 2} gen 49.4 tok/s think 0.382 wall 20
medreason/T2/r3 completed answered steps 3 tools {'readFile': 2} gen 51.4 tok/s think 0.124 wall 18
mtpng/T1/r1 completed completed steps 7 tools {'readFile': 4, 'grep': 1, 'editFile': 1, 'run': 1, 'verify': 1, 'done': 1} gen 56.2 tok/s think 0.739 wall 88
mtpng/T1/r2 completed completed steps 6 tools {'readFile': 4, 'grep': 1, 'editFile': 1, 'run': 1, 'verify': 1, 'done': 1} gen 51.9 tok/s think 0.793 wall 99
mtpng/T1/r3 completed completed steps 7 tools {'readFile': 4, 'grep': 1, 'editFile': 1, 'run': 1, 'verify': 1, 'done': 1} gen 56.6 tok/s think 0.666 wall 72
mtpng/T2/r1 completed completed steps 3 tools {'grep': 1, 'readFile': 1, 'done': 1} gen 53.4 tok/s think 0.548 wall 24
mtpng/T2/r2 completed answered steps 3 tools {'readFile': 2} gen 53.0 tok/s think 0.537 wall 24
mtpng/T2/r3 completed completed steps 4 tools {'grep': 2, 'readFile': 1, 'done': 1} gen 53.6 tok/s think 0.407 wall 24
nomap/T1/r1 completed completed steps 7 tools {'readFile': 3, 'grep': 1, 'editFile': 1, 'run': 1, 'verify': 1, 'done': 1} gen 54.0 tok/s think 0.811 wall 123
nomap/T1/r2 completed completed steps 7 tools {'readFile': 4, 'grep': 1, 'editFile': 1, 'run': 1, 'verify': 1, 'done': 1} gen 57.2 tok/s think 0.695 wall 84
nomap/T1/r3 completed completed steps 7 tools {'readFile': 4, 'grep': 1, 'editFile': 1, 'run': 1, 'verify': 1, 'done': 1} gen 55.5 tok/s think 0.654 wall 70
nomap/T2/r1 completed answered steps 3 tools {'readFile': 2} gen 53.9 tok/s think 0.552 wall 24
nomap/T2/r2 completed answered steps 3 tools {'readFile': 2} gen 53.3 tok/s think 0.489 wall 21
nomap/T2/r3 completed answered steps 3 tools {'readFile': 2} gen 52.0 tok/s think 0.653 wall 37
np1/T1/r1 completed completed steps 7 tools {'readFile': 4, 'grep': 1, 'editFile': 1, 'run': 1, 'verify': 1, 'done': 1} gen 58.4 tok/s think 0.746 wall 94
np1/T1/r2 completed completed steps 6 tools {'readFile': 4, 'grep': 1, 'editFile': 1, 'run': 1, 'verify': 1, 'done': 1} gen 55.0 tok/s think 0.808 wall 103
np1/T1/r3 completed completed steps 7 tools {'readFile': 4, 'grep': 1, 'editFile': 1, 'run': 1, 'verify': 1, 'done': 1} gen 55.4 tok/s think 0.723 wall 90
np1/T2/r1 completed completed steps 3 tools {'readFile': 2, 'grep': 1, 'done': 1} gen 53.7 tok/s think 0.495 wall 28
np1/T2/r2 completed answered steps 3 tools {'grep': 1, 'readFile': 1} gen 50.9 tok/s think 0.34 wall 21
np1/T2/r3 completed answered steps 3 tools {'grep': 1, 'readFile': 1} gen 53.1 tok/s think 0.489 wall 22

## Webui
# Webui llama.cpp :8081 — «cosa ne pensi del progetto /home/utente/BrainiacPlus ?» (2026-11-01 12:52)
Server flags: --spec-type draft-mtp --spec-draft-n-max 3 --tools read_file,file_glob_search,grep_search,get_info (already running, pid 561205, started 12:25)
Stats webui: prompt 13 409 tokens in 14 s (952 tok/s); generation 4 503 tokens in 1 min 37 s (46.4 t/s); 12 reasoning blocks.
Tools used: file_glob_search ×7 (*, lib/*.dart, go_backend/*.go, lib/features/*, .github/*, test/*.dart, docs/dev-loop/*), read_file ×12 (README.md, pubspec.yaml, main.go, TASKS.md, CLAUDE.md ×3, SYSTEM_ARCHITECTURE.md ×2, lcov.info 1-40, .git, LOOP_ENGINEERING.md 1-80). grep_search and get_info never used.
Verdict: 8.5/10 process+security, 7/10 doc coherence. Strengths: three gates, coverage thresholds, loopback-only, honest docs, dev-loop guardrails, graphify. Criticisms: README drift (social module, default model mistral-medium-3.5, SYSTEM_ARCHITECTURE.md describes JWT/CORS backend that no longer exists), no CI workflow in .github/, TASKS.md debt (two schedulers, legacy provider, routes.dart barrel — stale: swept 2026-08-25), workstation-specific surface, mobile roadmap mostly planned.

## T3 — hard task (2026-11-01 16:16–17:09): reasoning effort on a multi-file change

Task T3: add Zig to `lib/core/services/project_kind.dart` (new enum value, marker, commands, verify,
description), fix every exhaustive switch that stops compiling, add a `zig` test group, run the narrow
test. Three arms, 3 reps each, same clone reset per run, GPU free. Verify = narrow test file; the
whole-project gate (`flutter analyze` + `dart format`) was run afterwards on each saved diff.

| arm | n | verify green | analyze clean | model time (median) | wall (median) | gen tokens | think share | steps | tool calls | files touched |
|---|---|---|---|---|---|---|---|---|---|---|
| xhigh (template default) | 3 | 3/3 | 3/3 | 326 s | 350 s | 15 537 | 0.80 | 14 | 34 | 4 |
| high | 3 | 3/3 | **1/3** | 292 s | 313 s (120–991) | 13 397 | 0.78 | 14 | 36 | 3–4 |
| medium (applied) | 3 | 3/3 | 3/3 | 178 s | 206 s | 8 371 | 0.55 | 16 | 33 | 4–5 |

- medium vs xhigh: −45 % model time, −41 % wall, same four files (project_kind, toolchain_probe,
  legacy_files, the test), verify and analyze both green in every run. One medium run also fixed
  `projects_tool.dart` on its own.
- high: r1 ran 991 s and left `legacy_files.dart` with an unterminated string literal (63 analyze
  errors, narrow test still green); r3 skipped `legacy_files.dart` (1 non-exhaustive switch). Not better
  than xhigh and worse than medium — not applied.
- `dart format` would have asked for a reflow in 7/9 diffs, spread evenly across arms (not an effort
  effect).
- Decode and prompt speed unchanged across arms (51–55 tok/s, 830–890 tok/s prompt, ~90 % of prompt
  tokens from the KV cache: 266k–283k cached vs 25k–27k processed per run).

Applied and committed: `~/ai` 5a09a16 `perf(qwen): default --reasoning-effort medium for llama-server`
(not pushed). Server restarted on the committed flags: `--spec-type draft-mtp --spec-draft-n-max 3
--reasoning-effort medium`, no `--tools`. All five app profiles have `effort: server`, so the default
reaches chat, agent, background and quick tools alike; a profile can still raise it in Impostazioni → AI.
