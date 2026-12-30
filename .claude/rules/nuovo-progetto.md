---
paths:
  - "lib/core/project_recipes/**"
  - "lib/core/widgets/outcomes/**"
  - "lib/core/services/project_{kind,manifest}.dart"
  - "lib/core/platform/system_install*.dart"
  - "lib/features/dashboard/widgets/new_project/**"
  - "lib/features/dashboard/providers/project_creation*.dart"
  - "lib/features/ai_assistant/services/projects_tool.dart"
---

# Nuovo progetto

Creare un progetto dal wizard (Ctrl+N), dalla chat o dal telefono, e
riconoscere la tecnologia di uno che c'è già. Codice in
`lib/core/project_recipes/` e `lib/core/services/project_kind.dart`.

## Da non rompere

- **Una creazione sola**: wizard, strumento `projects create` e telefono
  passano tutti da
  `features/dashboard/providers/project_creation_controller.dart`.
- **Prima cosa si crea, poi con cosa** (scelta dell'utente, 2026-12-25: più
  intuitivo): la galleria è `project_outcome.dart` (`ProjectOutcome`), un
  elenco solo per computer, Android, iPhone ed elenco dei progetti; stack,
  cartella e database stanno in «Altre opzioni».
- **Ogni tipo di progetto resta creabile** (scelta dell'utente, 2026-12-25),
  da «Altre opzioni» se non ha una scheda sua.
- Nel wizard «Crea» è sempre premibile: ogni domanda ha una risposta di
  partenza, il nome compreso (`titleFromIdea`, `freeProjectName`).
- Gli id di `projectOutcomes` sono protocollo: un telefono non aggiornato li
  manda ancora. Non si rinominano.
- Ogni progetto creato ha `.brainiac/project.json` (run/build/test/verify, e
  `outcome`: cosa si sta creando).
- **Ogni progetto nasce con la sua squadra** di sottoagenti (scelta
  dell'utente, 2026-12-26: senza passare da un pannello), scritta dal
  controller prima del primo commit; il wizard la mostra in una riga con
  «Cambia» (`team_field.dart`), mai come passo in più. `CreationRequest.team`
  null = quella di serie, vuota = nessuno.
- **Ogni sito e ogni app web nasce con la skill «cinematic-scroll»** (scelta
  dell'utente, 2026-12-30): `cinematic_scroll.dart` porta skill, motore e
  pagina di partenza come testo, il controller li scrive in
  `.brainiac/skills/` senza rete. Il corpo della skill resta sotto
  `AgentToolExecutor.maxSkillChars`: oltre, un modello locale la legge tagliata.
- I progetti sono **poliglotti**: niente che valga solo per Flutter.
- Le app creative stanno dietro un pulsante per i tipi non creativi: flatpak
  si legge solo se serve.

## Per aggiungere

| Cosa | Passi |
|---|---|
| Una cosa da creare | un `ProjectOutcome` in `projectOutcomes`, le sue parole nelle cinque lingue (`outcome_words.dart`), un disegno (`outcome_art.dart`), il simbolo e il disegno per l'iPhone (`ProjectCreation.swift`, `ios_covers_test.dart`) e, se la ricetta non basta, la squadra (`kSquadByOutcome`) |
| Uno stack | una `Recipe` in `catalogue.dart`, la sua squadra in `kSquadByRecipe` (`ai_assistant/models/project_squad.dart`), poi `dart run tool/recipe_smoke.dart --only <id>` |
| Un linguaggio riconosciuto | una riga in `kindMarkers` + i suoi comandi (`project_kind.dart`) |
| Il logo di uno stack o di un programma | un `StackLogo` (`core/services/stack_logo.dart`, file ufficiale, mai ricolorato) e la sua riga in `recipeLogo`, `kindLogo` o `toolLogo` |
| Un programma necessario | un `ToolSpec` coi pacchetti apt e la ricetta di `system_install.dart` per macOS e Windows |

## Da sapere

- Rust: `api.axum`, `cli.rust`, `library.rust`.
- **Blood** (`cli.blood`, `api.blood`, `cli.blood-mcp`; scelta dell'utente,
  2026-12-30: solo sperimentale, e `Recipe.alpha` lo dice dove si sceglie)
  cambia a ogni versione: `Recipe.pinsTool` scrive in `package.blood` quella
  del computer, e il progetto nasce con la guida `blood_files.dart` in
  `.brainiac/skills/`, anch'essa sotto `maxSkillChars`. Alzare la versione:
  spec `2026-12-30-blood-stack-design`.
- Uno stack `experimental` lo sceglie solo la persona: wizard, telefono e
  proposta non ci arrivano da soli (la proposta sì, se la persona lo nomina).
- «Progetto creativo» (`AppType.creative`, `creative_recipes.dart`): solo file
  (`brief.md`, `assets/<app>/`, `exports/`), le app in `Recipe.craftApps`.
- `site.scroll` («Sito animato») parte da una storia che scorre già:
  `scroll.js` è lo stesso file che sta accanto alla skill, e
  `tools/check_scroll.py` dice cosa non va negli attributi.
- `creative.3d` e `creative.video` sono le creative con comandi: Sculta fa la
  forma, Blender tutto il resto, `node flusso3d.mjs` li guida
  (`sculta3d_files.dart`). È il flusso di tutti i progetti 3D (scelta
  dell'utente, 2026-12-24) e di serie anche dei video (2026-12-25).
- `creative.video` non ha `requires` né `steps`: è la ricetta di serie del
  telefono, che crea solo cartelle e file.
- Dal telefono si creano solo le creative senza `requires`.
- Le scelte rapide e le parole della persona diventano `brief.md`
  (`outcome_brief.dart`); i file dati alla creazione si copiano in `inbox/`.
- Una cartella a metà va nel **cestino** del sistema (`system_trash.dart`), mai
  cancellata: `gio trash` su Linux, `/usr/bin/trash` o il Finder su macOS, il
  Cestino su Windows.
- Un progetto di soli file (`madeOfFiles`) si apre su «I tuoi file»
  (`project_files_panel.dart`: `exports/`, `assets/`, `inbox/`) e negli elenchi
  ha per copertina l'ultima immagine finita (`project_face.dart`); uno di
  codice tiene mappa e git al loro posto.
- Gli elenchi chiamano un progetto con cosa fa (`whatIn`, `whatInFullIn` in
  `project_words.dart`), lo stack solo accanto o se non si sa altro.
- In un progetto di soli file non compaiono Avvia, Compila, stack, grafo né
  modifiche di git; se la ricetta sa fare il render c'è «Genera il video 3D».
- `prova.png` e `anteprima-modello.png` in `exports/` sono prove del flusso 3D:
  mai «Pronti», mai copertina (`work_files.dart`).
- Il nome scritto dalla persona sta in `title` di `.brainiac/project.json`
  (`projectTitleProvider`, `WorkspaceProject.title`): si mostra ovunque al posto
  della cartella, e «Cambia nome» cambia solo lui.
- Ogni tipo può partire con app ArtCraft: `CreationRequest.craftApps`, o
  l'argomento `apps` di `projects create`, finisce in `.brainiac/craft.json`.

## Sistemi

- Un programma che manca si installa dal wizard: «Installa (apt)» con polkit
  su Linux (`ToolSpec.aptPackages`, `PackageService`), Homebrew su macOS,
  winget su Windows (`combinedRecipe`).
- I comandi partono in `scaffold_runner.dart`, che ha i rami dei tre sistemi.

## Prove

- `test/core/project_recipes/`, `test/core/widgets/outcomes/`; `new_project_*`
  e `step_*` in `test/features/dashboard/`; creazione vera in
  `test/macos/new_project_on_mac_test.dart` e
  `test/windows/new_project_on_windows_test.dart`.
- PNG: `NEW_PROJECT_PNG=<cartella> flutter test
  test/features/dashboard/new_project_png_test.dart`.

## Perché

- In `docs/superpowers/specs/`: `2026-12-25-new-project-outcomes-design.md`,
  `2026-12-26-project-squad-design.md`,
  `2026-10-09-new-project-v2-design.md`,
  `2026-08-26-polyglot-projects-design.md`,
  `2026-10-18-wizard-rust-toolchains-design.md`,
  `2026-12-24-sculta-3d-flow-design.md`,
  `2026-12-30-cinematic-scroll-design.md`.
