---
paths:
  - "pubspec.yaml"
  - "lib/core/theme/**"
  - "lib/core/widgets/**"
  - "test/support/**"
  - "linux/CMakeLists.txt"
---

# Flutter 3.50 e Material

- Dal 2026-11-15 (lock e formattazione sono di questa versione).
- Su Linux ogni bundle ricostruito con la 3.50 disegna con **Impeller su
  OpenGL ES** (default dalla 3.47; non Skia, non Vulkan: il runner GTK accetta
  solo `opengl` o `software`).
- `flutter test` disegna ancora con Skia software: le PNG di revisione
  (`WORKSPACE3D_PNG`, `DASHBOARD_PNG`, `HISTORY_PNG`, `AUTOMATIONS_PNG`) non
  sono i pixel dell'app.
- I widget Material vengono da `package:material_ui/material_ui.dart`, **mai**
  da `package:flutter/material.dart` (deprecato: sono classi diverse, un
  widget dell'una non vede `Theme`/`Material` dell'altra).
- Nei test un suggerimento si cerca con `findTooltip`
  (`test/support/find_tooltip.dart`): `find.byTooltip` conosce solo il Tooltip
  vecchio (guardia accanto).
- Un pacchetto che porta widget di `flutter/material.dart` nell'albero chiede
  `MaterialUiCompatibilityBridge` attorno al suo sottoalbero; oggi nessuno.
- Marionette (solo debug) riconosce i tipi vecchi: può non vedere un pulsante
  senza chiave.
- `xterm`, `flutter_speed_dial`, `glassmorphism_ui` e `supabase_flutter` non
  hanno importatori in lib: toglierli chiede l'ok dell'utente.
- AGP 9.1.1 in `android/app` resta escluso (file locked).
