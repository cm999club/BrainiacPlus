# Console dei progetti (2026-12-27)

Richiesta dell'utente: migliorare nettamente UX e UI della console, in base al
servizio che si avvia; gestire SDK e pacchetti; una console per tutto; identità
BrainiacPlus, «matrix» in viola e arancio tenue su nero, con piccole stelle che
si accendono a caso.

## Com'era

Un testo verde unico, con i codici di colore del terminale lasciati dentro. Lo
stato era una parola in inglese, l'indirizzo del server andava cercato a occhio.
Un test cancellava il log del servizio. «Ferma» chiudeva solo il primo
processo: Vite restava vivo e il riavvio trovava la porta occupata.

## Cosa fa

- **Barra**: servizio e versione, stato, tempo, indirizzo da aprire o copiare,
  riavvia e ferma. Flutter ha anche ricarica al volo, riavvio e DevTools: legge
  i tasti da una pipe. Vite li legge solo da un terminale, quindi non è offerto.
- **Output**: «Tutto» o una fonte per volta (servizio, installazioni, comandi,
  agente), ricerca, solo errori e avvisi, link da aprire. Chi scorre in su legge
  una pagina ferma e un pulsante dice quante righe sono arrivate.
- **Guasti riconosciuti**: pacchetti mancanti («Installa e riavvia»), porta
  occupata, programma che manca.
- **Comandi**: si scrivono in fondo; quelli pronti vengono dagli script del
  progetto e dalla sua tecnologia.
- **Pacchetti**: npm, pnpm, yarn, bun, pub, uv, pip, cargo, go. Mancanti, da
  aggiornare, aggiungi, togli.
- **SDK**: versione presente, versione chiesta e quale file la chiede, come
  installare o aggiornare su quel sistema.

- **Schede**: Output, Comandi (script del progetto, controlli, usati da poco,
  con esito e durata), Pacchetti, SDK.
- **Testo**: l'orario ha una colonna sua; si seleziona, copia, taglia e incolla
  anche col tasto destro. Indirizzi e file del progetto si aprono con un clic.
- **Mouse**: doppio clic sulla barra per la pagina intera, trascinamento,
  Ctrl e rotella per il testo, rotella sulle schede, tasto centrale per togliere
  un'attività. L'elenco è in «Gesti e scorciatoie».
- **Porta occupata**: «Libera la porta» nomina il programma, chiede, lo chiude
  e riavvia.

## Scelte

- «Console per tutto» letta così: un posto solo per tutto ciò che il progetto
  esegue, comandi dell'agente compresi, che compaiono quando finiscono. Non è un
  terminale completo: per quello c'è la sezione Terminale.
- pip non scrive `requirements.txt`: lo fa l'app dopo un'installazione riuscita.
  Senza un ambiente crea `.venv`, perché il Python di sistema rifiuta i
  pacchetti. Se `.venv` c'è, anche «Avvia» usa quel Python.
- Un salto di versione grande e una rimozione chiedono conferma.
- Maven, Gradle e CMake: la scheda dice che non li gestisce.
- Nessuna dipendenza nuova.

## Per sistema

| | Linux | macOS | Windows |
|---|---|---|---|
| fermare | SIGTERM all'albero, poi SIGKILL | uguale | `taskkill /T /F` |
| chi tiene una porta | `lsof`, poi `ss` | `lsof` | `netstat -ano`, `tasklist` |
| uscire dall'app | dialogo e tray fermano i server | richiesta di uscita | richiesta di uscita |
| scorciatoie | Ctrl | ⌘ | Ctrl |
| Python | `python3` | `python3` | `python` |
| SDK | apt (polkit), rustup, nvm | brew | winget |
| trovare i programmi | `PATH` | `PATH` | `PATH` con `;` e `.exe`/`.cmd` |

Prima, su Windows, ogni programma risultava mancante (il `PATH` si divideva su
`:`): la correzione sta in `toolchain_probe.dart` e vale anche per gli altri
usi della sonda.
