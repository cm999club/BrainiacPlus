---
paths:
  - "lib/core/app_update/**"
  - "lib/core/providers/app_update_provider.dart"
  - "lib/core/window/close_app_dialog.dart"
  - "tool/packaging/**"
---

# Aggiornamenti dell'app

- L'app legge l'ultima release dal rimando di `releases/latest` del repository
  pubblico (`lib/core/app_update/`), senza API e senza dati della macchina.
- I nomi dei file di una release sono **fissi**: `brainiac-plus_amd64.deb`,
  `brainiac-plus-linux-x64.tar.gz` e `SHA256SUMS`, che elenca proprio quei
  nomi. Con un altro nome l'aggiornamento dall'app non parte.
- Una release segnata «pre-release» non compare in `releases/latest`: chi ha
  l'app non la vede.
