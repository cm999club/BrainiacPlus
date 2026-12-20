#!/usr/bin/env bash
#
# Loop Engineering driver for BrainiacPlus.
#
# Invoked by the systemd user timer (see install_dev_loop_timer.sh). It is a
# NO-OP with zero token cost when the dev-loop queue has no todo item — the
# backlog throttles the loop. When there is one, it hands the loop prompt to a
# headless `claude` run that implements exactly one task on a branch and opens a
# DRAFT PR (never merges/pushes main). See docs/dev-loop/LOOP_ENGINEERING.md.
set -euo pipefail

REPO="${BRAINIAC_REPO:-$HOME/BrainiacPlus}"
PROMPT="$REPO/scripts/dev_loop_prompt.md"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/brainiac-dev-loop"
LOCK="$STATE_DIR/loop.lock"
LOG="$STATE_DIR/loop.log"
mkdir -p "$STATE_DIR"

log() { echo "$(date -Is) $*" >>"$LOG"; }

# Single-flight: never let two cycles overlap.
exec 9>"$LOCK"
if ! flock -n 9; then
  log "another cycle is running, skipping"
  exit 0
fi

cd "$REPO"

if [[ ! -f TASKS.md ]]; then
  log "no TASKS.md in $REPO, skipping"
  exit 0
fi

# DISCOVER: the first `- [ ]` under the "## Dev-loop queue" section only.
next_task="$(
  awk '/^## Dev-loop queue/{f=1; next} /^## /{if(f) exit} f' TASKS.md \
    | grep -m1 -E '^- \[ \] ' || true
)"

if [[ -z "$next_task" ]]; then
  log "queue empty (no todo), no-op"
  exit 0
fi

# Guard: at most one loop PR in flight. A cycle marks the task `[~]` only on its
# own branch, so until that PR is merged the queue on the base still shows the
# task as todo — without this guard the next tick would reopen a duplicate.
# Waiting also keeps the human the pace-setter (merge to advance the loop).
if command -v gh >/dev/null 2>&1; then
  open_loop="$(gh pr list --state open --json headRefName \
    --jq '[.[] | select(.headRefName | startswith("loop/"))] | length' 2>/dev/null || echo 0)"
  if [[ "${open_loop:-0}" != "0" ]]; then
    log "a loop PR is open awaiting merge, no-op"
    exit 0
  fi
fi

# Resolve the claude CLI. systemd user services get a minimal PATH, so the
# timer bakes CLAUDE_BIN into the unit (see install_dev_loop_timer.sh); fall
# back to PATH lookup for manual runs.
CLAUDE_BIN="${CLAUDE_BIN:-$(command -v claude 2>/dev/null || true)}"
if [[ -z "$CLAUDE_BIN" || ! -x "$CLAUDE_BIN" ]]; then
  log "claude CLI not found (set CLAUDE_BIN in the unit), cannot run cycle"
  exit 1
fi
if [[ ! -f "$PROMPT" ]]; then
  log "prompt file missing: $PROMPT"
  exit 1
fi

run_log="$STATE_DIR/run-$(date +%Y%m%d-%H%M%S).log"
log "starting cycle for: ${next_task#- \[ \] } (run log: $run_log)"

# EXECUTE: headless claude follows the loop prompt. Guardrails live in the
# prompt + .claude/CLAUDE.md (branch-only, draft PR, QA gate, hard stops).
if "$CLAUDE_BIN" -p "$(cat "$PROMPT")" >"$run_log" 2>&1; then
  log "cycle finished ok"
else
  log "cycle exited non-zero (see $run_log)"
fi
