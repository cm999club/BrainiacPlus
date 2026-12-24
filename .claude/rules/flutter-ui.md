---
paths:
  - "pubspec.yaml"
  - "lib/core/theme/**"
  - "lib/core/widgets/**"
  - "lib/core/platform/primary_shortcut.dart"
  - "test/support/**"
  - "linux/CMakeLists.txt"
---

# Flutter 3.50 e Material

Le regole dei widget e del disegno. Lock e formattazione sono di Flutter
3.50.0 / Dart 3.14 (dal 2026-11-15). Design system in `lib/core/theme/`,
widget comuni in `lib/core/widgets/`.

## Da non rompere

- I widget Material vengono da `package:material_ui/material_ui.dart`, **mai**
  da `package:flutter/material.dart`: sono classi diverse, e un widget
  dell'una non vede `Theme` e `Material` dell'altra.
- Un pacchetto che porta widget di `flutter/material.dart` nell'albero chiede
  `MaterialUiCompatibilityBridge` attorno al suo sottoalbero. Oggi nessuno.
- Nei test un suggerimento si cerca con `findTooltip`
  (`test/support/find_tooltip.dart`), non con `find.byTooltip`, che conosce
  solo il Tooltip vecchio. C'è una guardia.
- Un cambio di versione di Flutter chiede l'ok dell'utente e riformatta tutto:
  mai con un'altra versione installata per caso.

## Disegno

- `HudBackground` è scuro anche col tema chiaro del sistema, e dà a ciò che
  contiene il tema scuro: un dialogo sullo stesso sfondo se lo mette da sé.
- Su Linux l'app disegna con **Impeller su OpenGL ES** (non Skia né Vulkan: il
  runner GTK accetta solo `opengl` o `software`).
- `flutter test` disegna con Skia software: le PNG di revisione
  (`WORKSPACE3D_PNG`, `DASHBOARD_PNG`, `HISTORY_PNG`, `AUTOMATIONS_PNG`,
  `CONTROL_CENTER_PNG`) servono per la disposizione, **non sono i pixel
  dell'app**.
- Marionette (solo debug) riconosce i tipi vecchi: a un pulsante che non vede
  serve una chiave.

## Sistemi

- Tasti: Ctrl su Linux e Windows, ⌘ su macOS, con una regola sola in
  `primary_shortcut.dart`. Non scrivere `control: true` a mano.
- Un testo che nomina una scorciatoia («Ctrl+N») passa da `.withKeys`, che sul
  Mac scrive «⌘N». C'è una guardia.

## Aperti

- `xterm`, `flutter_speed_dial`, `glassmorphism_ui` e `supabase_flutter` non
  hanno importatori in lib: toglierli chiede l'ok dell'utente.
- AGP 9.1.1 in `android/app` resta escluso (file locked).
