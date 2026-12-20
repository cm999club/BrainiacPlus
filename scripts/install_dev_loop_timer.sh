#!/usr/bin/env bash
#
# Install / remove the systemd *user* timer that drives the BrainiacPlus
# autonomous dev loop. No root needed. See docs/dev-loop/LOOP_ENGINEERING.md.
#
#   scripts/install_dev_loop_timer.sh enable      # start (default: hourly)
#   scripts/install_dev_loop_timer.sh disable     # STOP
#   scripts/install_dev_loop_timer.sh status
#
# Cadence override (systemd OnCalendar syntax):
#   DEV_LOOP_ON_CALENDAR='*-*-* 09,13,17:00:00' scripts/install_dev_loop_timer.sh enable
set -euo pipefail

ACTION="${1:-status}"
REPO="${BRAINIAC_REPO:-$HOME/BrainiacPlus}"
SCHEDULE="${DEV_LOOP_ON_CALENDAR:-hourly}"
UNIT_DIR="$HOME/.config/systemd/user"
DRIVER="$REPO/scripts/dev_loop.sh"

case "$ACTION" in
  enable)
    [[ -x "$DRIVER" ]] || chmod +x "$DRIVER"
    mkdir -p "$UNIT_DIR"
    # systemd user services get a minimal PATH; bake the CLI location and the
    # current PATH (nvm/flutter/gh) into the unit so the headless run finds its
    # tools. Captured at enable time from the interactive shell.
    CLAUDE_BIN="${CLAUDE_BIN:-$(command -v claude || true)}"
    if [[ -z "$CLAUDE_BIN" ]]; then
      echo "warning: 'claude' not found on PATH; set CLAUDE_BIN and re-run enable." >&2
    fi
    cat >"$UNIT_DIR/brainiac-dev-loop.service" <<EOF
[Unit]
Description=BrainiacPlus autonomous dev loop (Loop Engineering) — one cycle

[Service]
Type=oneshot
Environment=PATH=$PATH
Environment=CLAUDE_BIN=$CLAUDE_BIN
Environment=BRAINIAC_REPO=$REPO
ExecStart=$DRIVER
EOF
    cat >"$UNIT_DIR/brainiac-dev-loop.timer" <<EOF
[Unit]
Description=Schedule the BrainiacPlus dev loop

[Timer]
OnCalendar=$SCHEDULE
Persistent=true
RandomizedDelaySec=120

[Install]
WantedBy=timers.target
EOF
    systemctl --user daemon-reload
    systemctl --user enable --now brainiac-dev-loop.timer
    echo "enabled — cadence: $SCHEDULE"
    echo "the loop is a no-op until TASKS.md '## Dev-loop queue' has a '- [ ]' item."
    systemctl --user list-timers brainiac-dev-loop.timer --no-pager || true
    ;;
  disable)
    systemctl --user disable --now brainiac-dev-loop.timer 2>/dev/null || true
    echo "disabled. (unit files kept in $UNIT_DIR; delete them to remove entirely.)"
    ;;
  status)
    systemctl --user list-timers brainiac-dev-loop.timer --no-pager 2>/dev/null || \
      echo "timer not installed. run: $0 enable"
    ;;
  *)
    echo "usage: $0 [enable|disable|status]"; exit 1 ;;
esac
