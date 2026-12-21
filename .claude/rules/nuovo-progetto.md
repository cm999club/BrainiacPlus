---
paths:
  - "lib/core/project_recipes/**"
  - "lib/core/services/project_{kind,manifest}.dart"
  - "lib/features/dashboard/widgets/new_project/**"
  - "lib/features/dashboard/providers/project_creation*.dart"
  - "lib/features/ai_assistant/services/projects_tool.dart"
---

# Nuovo progetto

- I progetti del workspace sono **poliglotti**: detection per marker e comandi
  per toolchain in `lib/core/services/project_kind.dart` (un linguaggio nuovo =
  1 riga in `kindMarkers` + i suoi comandi).
- Tipi × ricette in `lib/core/project_recipes/` (`catalogue.dart`: uno stack
  nuovo = una `Recipe`, verificata con `dart run tool/recipe_smoke.dart --only
  <id>`); creazione unica in
  `features/dashboard/providers/project_creation_controller.dart` (wizard
  `widgets/new_project/` con Ctrl+N, e il tool chat `projects create`); ogni
  progetto creato ha `.brainiac/project.json` (run/build/test/verify).
- Rust: `api.axum`, `cli.rust`, `library.rust`; un tool mancante si installa
  dal wizard con «Installa (apt)» (`ToolSpec.aptPackages`, via
  `PackageService` e polkit).
- «Progetto creativo» (`AppType.creative`, `creative_recipes.dart`): solo file
  (`brief.md`, `assets/<app>/`, `exports/`), le app in `Recipe.craftApps`.
- Ogni tipo può partire con app ArtCraft collegate:
  `CreationRequest.craftApps` (chip nel passo del piano; per i tipi non
  creativi dietro un pulsante, così flatpak si legge solo se serve, e
  l'argomento `apps` di `projects create`) finisce in `.brainiac/craft.json`.
