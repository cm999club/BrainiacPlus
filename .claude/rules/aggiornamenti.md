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

- Due canali (`UpdateChannel`, scelta dell'utente del 2026-12-21), in
  Impostazioni → Sistema → «AGGIORNAMENTI»; di serie **Stabile**, che legge
  l'ultima release dal rimando di `releases/latest` del repository pubblico
  (`lib/core/app_update/`), senza API e senza dati della macchina.
- **Beta** chiede l'elenco delle release all'API anonima di GitHub, solo per
  chi l'ha scelta. Una stabile più nuova vince sulla beta; tornare a Stabile
  non reinstalla mai una versione più vecchia. Se l'elenco non risponde si
  dice, senza ripiegare sull'altro canale.
- I nomi dei file di una release sono **fissi**: `brainiac-plus_amd64.deb`,
  `brainiac-plus-linux-x64.tar.gz` e `SHA256SUMS`, che elenca proprio quei
  nomi. Con un altro nome l'aggiornamento dall'app non parte.
- Una release segnata «pre-release» non compare in `releases/latest`: chi sta
  su Stabile non la vede.
- Le beta le pubblica solo il workflow `beta-release`, a ogni merge sul main
  del repository pubblico: tag `vX.Y.Z-beta.N` (numero da
  `tool/packaging/beta_version.sh`), sempre pre-release, restano le ultime
  cinque. La versione entra nell'app con `--build-name`; nel `.deb` il
  trattino diventa `~`, o apt crederebbe la beta più nuova della stabile.
- Nel repository privato il workflow parte solo a mano e non pubblica niente.
- L'app si aggiorna da sola solo su Linux (`.deb` e `.tar.gz`); su macOS e
  Windows i pacchetti non sono firmati: si controlla dal pulsante e si scarica
  dalla pagina della release.
- Design: `docs/superpowers/specs/2026-12-21-beta-channel-design.md`.
