#!/usr/bin/env bash
# ComfyUI container entrypoint.
# Phase 1 (root): fix ownership of bind-mounted volumes + /opt/venv.
# Phase 2 (uid 1000 = "ubuntu" user): setup deps and run ComfyUI.
# Result: every file created at runtime is already owned by host user (tester).

set -e

# ====================================================================
# Phase 1 — as root: ownership normalization (idempotent, fast)
# ====================================================================
mkdir -p /home/ubuntu
chown 1000:1000 /home/ubuntu

# GPU access: runuser non eredita group_add del compose. Aggiungiamo ubuntu
# ai gruppi 44 (video) e 990 (render) statici nel container così runuser li trova.
for gid in 44 990; do
  if ! getent group "$gid" >/dev/null; then
    groupadd -g "$gid" "g${gid}" 2>/dev/null || true
  fi
  gname=$(getent group "$gid" | cut -d: -f1)
  [ -n "$gname" ] && usermod -aG "$gname" ubuntu 2>/dev/null || true
done

# Bind mounts + venv -> host user
chown -R 1000:1000 /opt/venv /comfyui 2>/dev/null || true

# ====================================================================
# Phase 2 — as ubuntu (uid 1000): setup + runtime
# ====================================================================
exec runuser -u ubuntu -- bash <<'EOF'
set -e
export PATH=/opt/venv/bin:$PATH
export HOME=/home/ubuntu

# Source clone or update
if [ ! -f /comfyui/main.py ]; then
  git clone https://github.com/comfyanonymous/ComfyUI /tmp/comfyui-src
  cp -an /tmp/comfyui-src/. /comfyui/
  rm -rf /tmp/comfyui-src
else
  git -C /comfyui pull --rebase || true
fi

cd /comfyui
pip install --upgrade pip
pip install -r requirements.txt

# ComfyUI-Manager
if [ ! -f /comfyui/custom_nodes/ComfyUI-Manager/__init__.py ]; then
  rm -rf /comfyui/custom_nodes/ComfyUI-Manager
  timeout 180 git clone --depth=1 https://github.com/ltdrdata/ComfyUI-Manager \
    /comfyui/custom_nodes/ComfyUI-Manager \
    || echo "[WARN] Manager clone failed/timeout, skipping (install later via UI)"
fi
if [ -f /comfyui/custom_nodes/ComfyUI-Manager/requirements.txt ]; then
  pip install -r /comfyui/custom_nodes/ComfyUI-Manager/requirements.txt \
    || echo "[WARN] Manager requirements failed, continuing"
fi

exec python main.py --listen 0.0.0.0 --port 8188
EOF
