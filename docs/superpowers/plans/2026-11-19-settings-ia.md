# Impostazioni, nuova architettura: piano

> Esecuzione: fasi in sequenza nello stesso worktree (`feat/settings-ia`),
> perché toccano gli stessi file; una review avversaria alla fine.
> Spec: `docs/superpowers/specs/2026-11-19-settings-ia-design.md`.

**Obiettivo:** sei schede (Motore, Agente, Strumenti, Voce, Telefoni,
Sistema), gruppi con descrizione, tre pagine dedicate e un dialog, senza
cambiare il comportamento di nessuna sezione.

## Vincoli globali

- Stessi widget di sezione, stesse chiavi di settings, stesse `ValueKey`.
- Materiale da `package:material_ui/material_ui.dart`, mai
  `package:flutter/material.dart`; nei test i tooltip con `findTooltip`.
- Nessuna dipendenza nuova, nessun file locked, stringhe italiane.
- Ogni fase finisce con `dart format` sui file toccati, `flutter analyze`
  senza problemi e i test della cartella `test/features/settings` più quelli
  dei file toccati; commit semantico in inglese.

## Fase 1 — Macro-categorie

1. `settings_tabs.dart`: `engine, agent, tools, voice, devices, system`,
   `count = 6`, alias `ai` e `general`, `sanitize` 0…5. Test della classe.
2. Widget comuni: `widgets/settings_group_header.dart`
   (`SettingsGroupHeader(label, description)`),
   `widgets/settings_link_row.dart` (`SettingsLinkRow(icon, title, subtitle,
   summary?, onTap)`, estratto da `_ActionRow` di Generali),
   `screens/pages/settings_subpage.dart` (`SettingsSubpage`). Test di ognuno.
3. `settings_paths.dart` e sostituzione di ogni «Impostazioni → AI / Voce /
   Generali» nel codice (elenco nella spec); test che le cercano aggiornati.
4. Nuove schede `AgentTab`, `ToolsTab`, `DevicesTab`; `PreferencesTab` →
   `SystemTab`. Le sezioni si spostano (non si copiano): da AI ad Agente
   (autopilota, motore decisioni, modelli per agente), a Strumenti (browser,
   ricerca, server MCP per ora in linea), a Sistema (osservabilità, il tuo
   sistema); da Generali a Strumenti (vault); da Voce a Telefoni (telefoni,
   sorgente dell'orecchio, stato della porta audio). «Servizi cloud» su Linux
   diventa la nota sotto la testata del motore.
5. Striscia delle schede e `ModernSettingsScreen` a sei schede, scorrevole
   sotto 880 px. Rotte (`app_routes.dart`, `route_generator.dart`), barra
   laterale della chat, `agent_runs_screen.dart`.
6. Test spostati sulle schede nuove (`ai_services_tab_test`,
   `preferences_tab_test` → `system_tab_test`, `voice_tab_test`,
   `settings_shell_test`, `settings_tab_strip_test`,
   `settings_light_theme_contrast_test`, `sidebar_destinations_test`, vault).

## Fase 2 — Sottocategorie

1. Ogni scheda con i gruppi e le descrizioni della spec, nell'ordine della
   spec. Motore: MOTORE, MODELLI, IMMAGINI, COME RISPONDE, layout largo a due
   colonne.
2. `AutonomySection` (Agente), interruttore risparmio energia (Sistema →
   ASPETTO), `ProjectRootsSection` (Strumenti), riga di passaggio a Telefoni
   in Voce quando l'orecchio ascolta dal telefono.
3. Test per ogni sezione nuova e per l'ordine dei gruppi.

## Fase 3 — Pagine dedicate e dialog

1. `ModelParamsPage`, `EngineLogPage`, `McpServersPage` su
   `SettingsSubpage`; righe di collegamento con riassunto; il tocco sul
   riepilogo dei profili apre la pagina sul profilo scelto.
2. Dialog «Come si parla al Core» con icone al posto delle emoji e il tasto
   giusto per piattaforma.
3. Test di navigazione e dei riassunti; test dei parametri spostati sulla
   pagina.

## Fase 4 — Verifica

1. Review avversaria (regressioni, coerenza di testi e UI, accessibilità e
   chiavi), correzioni.
2. Suite intera, render PNG di schede e pagine (1280 e 800), merge locale su
   `main`.
