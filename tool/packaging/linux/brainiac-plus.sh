#!/bin/sh
# Avvio di BrainiacPlus installata dal pacchetto.
# GDK_BACKEND=x11: la stessa scelta del launcher che l'app scrive da sé
# (LinuxDesktopIntegration.backendPrefix), così su Wayland la finestra passa da
# XWayland. Chi vuole Wayland nativo avvia con BRAINIAC_WAYLAND=1.
if [ -z "${BRAINIAC_WAYLAND:-}" ]; then
  GDK_BACKEND=x11
  export GDK_BACKEND
fi
exec /opt/brainiac-plus/brainiac_plus "$@"
