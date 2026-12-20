# BrainiacPlus vs other agent systems — gap analysis (2026-09-30)

Research run on 2026-09-30 (web sources + reading `lib/`). Claims marked
*unverified* could not be confirmed from a primary source.

## What others do better (and could be done locally)

| System | Better at |
|---|---|
| Claude Code | Surgical `Edit`, Grep/Glob tools, automatic context compaction, subagents, hooks, checkpoints/rewind |
| OpenHands | Every command runs in a Docker sandbox; recommends Qwen3.6-35B-A3B for local use ([marktechpost](https://www.marktechpost.com/2026/09/18/best-open-source-agent-harnesses-for-local-llms-in-2026/)) |
| Goose | Shareable parameterised recipes, parallel subagents ([roadmap](https://github.com/aaif-goose/goose/discussions/6973)) |
| Cline / Roo | Diff approval per edit, workspace checkpoints (restore to step N), plan/act split |
| Letta (MemGPT) | Tiered self-edited memory + background consolidation |
| Open WebUI | Local RAG over documents with citations |
| AnythingLLM | Per-project document workspace with vector search |
| ChatGPT agent / Operator | Real browser automation (feasible locally via Playwright MCP) |

## Ranked gaps in BrainiacPlus

| # | Gap | Size | Status |
|---|---|---|---|
| 1 | No surgical edit tool — `write_file` rewrote whole files | S | **Done 2026-09-30** (`edit_file`) |
| 2 | No fast-model tier/routing: presets are only ollama/ds4/custom | M | **Done 2026-10-01** (`llamacpp` preset: Qwen3.8-27B + MTP, 67 tok/s, per-agent assignable) |
| 3 | No checkpoints/undo of agent writes | S–M | **Done** — inline runs 2026-09-30, background runs 2026-10-01 (record per task on disk, survives restart); per-step rewind still open |
| 4 | No semantic memory / RAG (no embeddings anywhere in `lib/`) | M | Open |
| 5 | No context compaction; `maxIterations = 12` caps runs | M | **Partly done 2026-10-01** — trimming pins the task and names omitted steps, 120K-char budget on Qwen, replies capped at 16K tokens; no summarising compaction, iteration cap unchanged |
| 6 | No code-navigation tools (grep/glob/list_dir); the model shells out via `run` | S | **Done 2026-09-30** (`grep`, `list_dir`) |
| 7 | "Sandbox" is a prompt + working dir, not isolation | M | Open — rootless podman/bwrap for `run` |
| 8 | No browser automation | S | **Done 2026-10-01** — «Browser (Playwright)» template in the MCP dialog (pinned 0.0.83, headless, isolated, untrusted); MCP commands from nvm/~/.local/bin now found from the desktop launcher. Not yet run end to end |
| 9 | BrainiacPlus is only an MCP client, not a server | M | Open — expose queue/memory/runs/voice to Claude Code over stdio |
| 10 | Flat memory, no consolidation | M | Open — nightly cron agent that dedupes memory.md |
| 11 | No agent eval suite run on model/preset changes | M | **Done 2026-10-01** (`test/eval`, tag `eval`; Qwen3.8-27B 4/4 in 73 s) |

## Fast local coding model for this machine (R9700 32 GB, RDNA4)

- **Qwen3.8 Flash Next is not an option here**: in ds4 it is a Metal-only
  graph and the Q2 file is 137 GiB with 41.7 GiB resident
  (`~/ai/ds4/docs/QWEN38_FLASH_NEXT.md`). llama.cpp merged the `qwen4exp`
  architecture ([PR #27742](https://github.com/ggml-org/llama.cpp/pull/27742)),
  but the smallest quant is ~75 GB ([Unsloth](https://unsloth.ai/docs/models/qwen3.8-next)).
- Candidates, with R9700 measurements from
  [kyuz0/amd-r9700-ai-toolboxes](https://github.com/kyuz0/amd-r9700-ai-toolboxes):
  1. **Qwen3.6-35B-A3B UD-Q4_K_XL** — 20.8 GiB; ~75 tok/s ROCm, ~86 Vulkan,
     ~122 with MTP-3; 73.4% SWE-bench Verified (vendor claim).
  2. **Qwen3-Coder-30B-A3B Q4_K_M** — ~19 GB; ~70–85 tok/s *unverified*.
  3. **gpt-oss-20b MXFP4** — 11.3 GiB; ~144 tok/s; weaker code, good for
     mechanical edits and summaries.
- On disk today: `qwen3:32b`, `qwen2.5-coder:32b` (dense, a generation old,
  much slower than the A3B MoE models).
- It cannot share VRAM with ds4 (~31.8 GB in use), so it needs start/stop
  like `ds4ctl`. Serve on loopback on a free port (not 8000/8080), e.g.
  `llama-server --jinja -fa on -ngl 99 -c 65536 --host 127.0.0.1 --port 8081`.
- Claude Code integration: an MCP server that delegates bounded tasks to an
  OpenAI-compatible endpoint (candidates, maintenance *unverified*:
  [houtini-lm](https://github.com/houtini-ai/houtini-lm),
  [Codetoil/local-llm-mcp](https://github.com/Codetoil/local-llm-mcp),
  [koyakimu/local-llm-mcp](https://github.com/koyakimu/local-llm-mcp)).
- BrainiacPlus integration: the `custom` preset already accepts
  `http://127.0.0.1:8081/v1`; the proper version is a `llamacpp` preset
  assigned per persona via `AgentModelOverride` (coder/test on the fast
  model, planner/synthesis on ds4).

## Update — kyuz0 repositories (checked 2026-09-30)

- **kyuz0/amd-r9700-ai-toolboxes**: no repo commits since 2026-09-12 (the last
  added R9V, a Qwen3.8 Flash Next package needing 2× R9700 + 64 GB RAM).
  Images are rebuilt daily; current tags `rocm-10.0`, `vulkan-radv`,
  `therock-nightly` — pin a timestamped one
  (e.g. `rocm-10.0_20260930T042435`).
- **kyuz0/terminal-bench-mini** (Core-19, Terminal-Bench 2.1 tasks, any
  OpenAI `/v1` endpoint). Its results change the local-model pick:
  Qwen3.6-35B-A3B Q4 MTP **11/19**, Qwen3.6-27B Q8 14/19,
  **Qwen3.8-27B Q4 MTP 17–18/19**, DS4 Flash IQ2XXS 18/19 (not measured on a
  single R9700). A full run is 9–20 h on Strix Halo; the smoke tier is the
  realistic one here.
- **kyuz0/ds4**: `main` equals upstream; branch `gfx1201-discrete-gpu`
  (stale, 465 behind) has real gfx12 WMMA builtins (`d9be29f`) where our
  patch disables WMMA — worth porting the ~46-line hunk and A/B-testing
  (always with `--ssd-streaming`).
- **Upstream antirez/ds4**: ROCm is first-class but tuned for gfx1151 only;
  our PR #599 is still open and unreviewed; competing PR #744 reports
  0.3 tok/s.
- **gufo** (MIT, C++/HIP): builds only for gfx1151 — not usable here yet.
- **ai-toolbox-cockpit**: patterns worth copying (command preview, port
  probe, per-model profiles, update check); it binds 0.0.0.0 by default,
  so copy ideas, not the tool. The port probe is now in BrainiacPlus
  (DS4 refuses to «start» over another server on :8000).

Revised local-model plan: test **Qwen3.8-27B (Q4, MTP)** first for agent
work (quality close to DS4 Flash on Core-19, ~26 tok/s base / ~44 with MTP
by analogy with Qwen3.6-27B — *unverified on this card*), Qwen3.6-35B-A3B
only for speed-bound chat.

## Update — 2026-10-01

- Qwen3.8-27B (unsloth UD-Q4_K_XL) runs via `~/ai/scripts/qwenctl` on
  llama.cpp b11081 ROCm: 29 tok/s plain, **67 tok/s with the GGUF's built-in
  MTP** (`--spec-type draft-mtp --spec-draft-n-max 3`), ~1,100 tok/s
  prefill, native tool calls, ~26 GB VRAM at 64K context.
- Rizzo Flow (open, local Jev-style typed decisions) runs via
  `~/ai/scripts/rizzoctl`: ~45 ms per boolean on the R9700 next to Qwen.
  First caller: a second opinion before destructive `run` commands.
- Eval: `flutter test test/eval -t eval --run-skipped` (EVAL_BASE_URL /
  EVAL_MODEL pick the engine). DS4 has not been run through it yet.
