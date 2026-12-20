# BrainiacPlus su Windows e macOS — quadro e ordine

Data: 2026-12-18. Stato: fase 0 fatta su `claude/project-thread-6sw94g`.
Il piano macOS dettagliato resta in `macos/docs/2026-11-07-macos-port-plan.md`
(fase 1 già fatta: `HostOs`, `ToolLocator`, apertura file, ⌘, LaunchAgent,
guardia della superficie solo-Linux).

## Dove siamo

| Parte | Linux | macOS | Windows |
|---|---|---|---|
| Progetto della piattaforma | sì | `macos/` (icona vera, finestra minima) | `windows/` dal 2026-12-18 |
| Compila | sì | sì, 2026-12-18 (`macos-build`, macos-latest, release) | sì, 2026-12-18 (`windows-build`, VS 2026, release; `webview_all_windows` vuole `_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS`) |
| Gateway Go | sì | compila (`GOOS=darwin`) | compila (`GOOS=windows`); il ponte rifiuta il token (mancano le ACL) |
| Gateway nel bundle | `linux/CMakeLists.txt` | no | no: l'app gira senza |
| Sandbox di `run` | bubblewrap + Landlock | nessuna: solo guardia lessicale | nessuna: solo guardia lessicale |
| Finestra web dell'agente | WebKitGTK | plugin con WKWebView, da provare | plugin con WebView2, da provare |
| Estensione GNOME, Core, mani, tray | sì | no | no |
| Pagine della macchina | `/proc`, `/sys` | da scrivere (AppleGpuReader c'è) | da scrivere |
| Voce (Handy, whisper, pw-record) | sì | da scrivere | da scrivere |
| Ollama / llama.cpp | servizi e script Linux | solo «Personalizzato» e loopback | solo «Personalizzato» e loopback |

## Ordine consigliato

1. **Far compilare** (fatto il 2026-12-18): workflow verdi su Mac e Windows,
   zip non firmati da scaricare fra gli Artifacts della run.
2. **Primo avvio vero** sul PC Windows dell'utente e su un Mac: la plancia
   si apre, chat con un motore su `127.0.0.1`, apertura di cartelle,
   scorciatoie. Esito scritto qui.
3. **Sicurezza prima delle funzioni**: su Windows e macOS `run` non ha
   sandbox. Finché non c'è (AppContainer/Job object su Windows,
   `sandbox-exec` su macOS), l'agente lì deve chiedere conferma a ogni
   `run`, o `run` resta spento. Decisione dell'utente.
4. Gateway nel bundle e controllo del token con le ACL (Windows) o i bit
   0600 (macOS, già validi).
5. Pagine della macchina, voce, motori locali, per piattaforma.
6. **Pacchetti firmati**: Windows MSIX o installer firmato (certificato di
   firma del codice), macOS Developer ID + notarizzazione (Apple Developer
   Program, 99 $/anno). Senza, SmartScreen e Gatekeeper avvisano.

## Cosa serve dall'utente

- Il PC Windows per la prova vera (fase 2) e un Mac, o qualcuno che lo
  provi; Visual Studio 2022 con «Sviluppo di applicazioni desktop con
  C++» solo per costruire sul PC (lo zip del workflow non lo chiede).
- Per firmare: account Apple Developer; per Windows un certificato di firma
  o la Microsoft Store.
- La scelta del punto 3.
