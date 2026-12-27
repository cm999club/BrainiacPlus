---
paths:
  - "lib/features/dashboard/console/**"
  - "lib/features/dashboard/controllers/project_run_controller.dart"
  - "lib/features/dashboard/services/project_runner.dart"
  - "lib/core/platform/{shell_service,process_tree,port_owner}.dart"
  - "lib/core/services/agent_command_feed.dart"
---

# Console dei progetti

La barra e il pannello in fondo alla pagina di un progetto: il servizio
avviato, tutto ciò che il progetto scrive, i suoi pacchetti e i suoi SDK.
Il perché: `docs/superpowers/specs/2026-12-27-project-console-design.md`.

## Da non rompere

- **Un processo per comando**: «Avvia» è `projectRunProvider`, tutto il resto
  (build, test, installazioni, comandi scritti) è un compito di
  `projectConsoleProvider`. Un test non cancella l'output del server.
- **Fermare chiude tutto l'albero** (`killProcessTree`): `npm run dev` è npm,
  una shell e Vite, e il solo primo processo lasciava la porta occupata. Su
  Windows `taskkill /T` da solo non basta: Git Bash, con `exec`, spezza la
  catena dei padri, e la famiglia si legge dai suoi numeri (`gitBashFamily`).
- **Chi esce ferma tutto**: `ProjectRunController.stopAll` gira prima di ogni
  uscita (dialogo, tray con `quitRequested`, `onExitRequested` su macOS e
  Windows). Un server lasciato acceso teneva la porta al lancio seguente.
- **Liberare una porta** (`port_owner.dart`) dice quale programma la tiene e
  chiede conferma; mai un processo di BrainiacPlus stesso.
- **L'orario è una colonna a parte**: mai dentro il testo che si seleziona,
  si copia o si salva.
- **Esc nella console non lascia mai il progetto** (lasciarlo ferma il server):
  chiude il menu, poi restituisce la pagina.
- Un file nell'output è un collegamento solo se esiste **dentro** il progetto
  (`console_links.dart`).
- La barra conta il doppio clic da sé: un riconoscitore ritardava i pulsanti.
- **Ogni modifica è un comando in vista** nella console, uno per volta per i
  pacchetti. I nomi passano da `isPackageName` e `shellQuote`; ogni comando,
  scritto a mano o da uno script del progetto, passa da `CommandGuard`.
- **Rete solo con un clic**: leggere pacchetti e SDK guarda i file e chiede le
  versioni ai programmi; solo «Cerca aggiornamenti» interroga i registri.
- Un SDK vale per tutto il computer: aggiornarlo chiede conferma, toglierlo
  non è offerto.
- `ConsoleLogBuffer` legge ogni riga una volta sola, all'arrivo. La vista non
  rilegge mai tutto il log e pubblica al massimo ogni 60 ms.
- Le stelle (`ConsoleSky`) stanno ferme con «riduci animazioni», risparmio
  energetico, app nascosta, modello locale al lavoro e output che corre.
- Il tono di una riga ha sempre un segno accanto (✕ ▲ ✓ ›), mai solo il colore.
- I comandi dell'agente arrivano da `AgentCommandFeed` a comando finito e già
  senza segreti: mai prima del filtro.

## Per aggiungere

| Cosa | Passi |
|---|---|
| un servizio riconosciuto | `ServiceKind`, `serviceName`/`serviceIcon`, le frasi in `console_service.dart` |
| un gestore di pacchetti | `PackageManager`: nomi, lettura, `outdatedArgs`, `PackageCommands` |
| un'operazione dei menu | `ConsoleMenuItem` in `console_dock.dart` o `console_output.dart`, e il gesto in `console_gestures.dart` |
| un comando pronto | `quickCommands` in `project_sdks.dart` |
| un SDK | `sdkNeeds`, `installWay`/`updateWay`, `latestSdkAddress` |

## Prove

`test/features/dashboard/console/`; lo stesso server vero gira su Linux, macOS
e Windows (`test/support/console_check.dart`). Immagini: `CONSOLE_PNG=<cartella>
flutter test test/features/dashboard/console/console_png_test.dart`.
