---
paths:
  - "lib/core/app_update/**"
  - "lib/core/providers/app_update_provider.dart"
  - "lib/core/window/close_app_dialog.dart"
  - "lib/features/settings/widgets/system/updates_section.dart"
  - "tool/packaging/**"
  - ".github/workflows/beta-release.yml"
---

# Aggiornamenti dell'app

Come l'app scopre una versione nuova, la installa e si riavvia, e come si
prepara una release. Codice in `lib/core/app_update/` (Dart puro, IO in
`io/`), pacchetti in `tool/packaging/`.

## Da non rompere

- I nomi dei file di una release sono **fissi**: `brainiac-plus_amd64.deb`,
  `brainiac-plus-linux-x64.tar.gz` e `SHA256SUMS`, che elenca proprio quei
  nomi. Con un altro nome l'aggiornamento dall'app non parte.
- Una release segnata «pre-release» non compare in `releases/latest`: chi sta
  su Stabile non la vede.
- L'app non scarica niente da sola: parte solo da un clic, e il file si
  controlla con `SHA256SUMS` prima di installarlo.
- Nessun dato della macchina esce, su nessuno dei due canali.
- Tornare a Stabile non reinstalla mai una versione più vecchia.
- Le beta le pubblica **solo** il workflow `beta-release` del repository
  pubblico, sempre come pre-release. Nel privato parte solo a mano e non
  pubblica niente.
- Nel `.deb` il trattino della versione beta diventa `~`, o apt crederebbe la
  beta più nuova della stabile.

## I due canali (`UpdateChannel`, scelta dell'utente del 2026-12-21)

| Canale | Da dove legge | Da sapere |
|---|---|---|
| **Stabile**, di serie | il rimando di `releases/latest`, senza API | non vede le pre-release |
| **Beta**, solo per chi la sceglie | l'elenco delle release dall'API anonima di GitHub | una stabile più nuova vince sulla beta; se l'elenco non risponde lo dice, senza ripiegare sull'altro canale |

- Si sceglie in Impostazioni → Sistema → «AGGIORNAMENTI»
  (`updates_section.dart`).
- Una beta nasce a ogni merge sul main del repository pubblico, salvo quelli di
  soli documenti: tag
  `vX.Y.Z-beta.N` (numero da `tool/packaging/beta_version.sh`), restano le
  ultime cinque. La versione entra nell'app con `--build-name`.

## Preparare una release stabile

1. `tool/packaging/` crea file **con la versione nel nome**: rinominali coi nomi
   fissi.
2. Rigenera `SHA256SUMS` dopo averli rinominati.
3. Pubblica come release normale, non «pre-release».

## Come funziona

- Su Linux controlla 20 secondi dopo l'avvio, poi ogni 6 ore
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

- **Linux**: l'app si aggiorna da sola (`.deb` e `.tar.gz`).
- **macOS e Windows**: i pacchetti non sono firmati. Si controlla dal pulsante
  e si scarica dalla pagina della release.
- **Android e iPhone** passano dai loro store.

## Prove

- `test/core/app_update/`.

## Perché

- `docs/superpowers/specs/2026-12-21-beta-channel-design.md`.
