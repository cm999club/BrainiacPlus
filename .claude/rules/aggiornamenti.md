---
paths:
  - "lib/core/app_update/**"
  - "lib/core/providers/app_update_provider.dart"
  - "lib/core/window/close_app_dialog.dart"
  - "tool/packaging/**"
---

# Aggiornamenti dell'app

Come l'app scopre una versione nuova, la installa e si riavvia, e come si
prepara una release. Codice in `lib/core/app_update/` (Dart puro, IO in
`io/`), pacchetti in `tool/packaging/`.

## Da non rompere

- I nomi dei file di una release sono **fissi**: `brainiac-plus_amd64.deb`,
  `brainiac-plus-linux-x64.tar.gz` e `SHA256SUMS`, che elenca proprio quei
  nomi. Con un altro nome l'aggiornamento dall'app non parte.
- Una release segnata «pre-release» non compare in `releases/latest`: chi ha
  l'app non la vede.
- L'app non scarica niente da sola: parte solo da un clic, e il file si
  controlla con `SHA256SUMS` prima di installarlo.
- Il controllo segue il rimando di `releases/latest` del repository pubblico:
  niente API e nessun dato della macchina.

## Preparare una release

1. `tool/packaging/` crea file **con la versione nel nome**: rinominali coi nomi
   fissi.
2. Rigenera `SHA256SUMS` dopo averli rinominati.
3. Pubblica come release normale, non «pre-release».

## Come funziona

- Controllo 20 secondi dopo l'avvio, poi ogni 6 ore
  (`core/providers/app_update_provider.dart`).
- «Aggiorna e riavvia» sta nel dialogo di chiusura (`CloseChoice.update`,
  `core/window/close_app_dialog.dart`).
- Come si installa lo dice il percorso dell'eseguibile:

| Percorso | Tipo | Installazione |
|---|---|---|
| `/opt/brainiac-plus` | deb | `pkexec apt-get install` |
| `~/.local/opt/brainiac_plus` | tar.gz | l'`install.sh` del pacchetto nuovo, senza root |
| altro | a mano | apre la pagina della release |

- I file scaricati stanno in `~/.brainiac/updates/<tag>/` e si tolgono alla
  fine.

## Sistemi

- Solo Linux: su macOS e Windows niente controllo né pulsante, l'aggiornamento è
  a mano. Android e iPhone passano dai loro store.

## Prove

- `test/core/app_update/`.
