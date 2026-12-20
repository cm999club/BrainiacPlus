# Guida: grafiche del README

Le immagini della pagina GitHub (`README.md` in cima al repository).
Stile: cielo «Neon cosmico» (i colori di `CosmicBackdrop`) con le card di
«Vetro morbido» sopra; font Inter; icone Lucide (ISC).

- `img/hero.png`: banner in cima (2560×1280).
- `img/social-preview.png`: lo stesso a 1280×640, sotto 1 MB, per
  Settings → General → Social preview del repository (si carica a mano).
- `img/icon.png`: l'icona del repository (logo v2 su una piastrella cosmica).
  L'icona dell'app (`linux/assets/icon.png`, Android, iPhone) non cambia da qui.
- `img/features.png`, `img/architecture.png`, `img/agent-loop.png`,
  `img/privacy.png`: le infografiche delle sezioni.
- `source/render.mjs`: una scena per immagine, in HTML, fotografata con
  Playwright a 2×. `source/logo.png` è il logo v2 (orbita compresa),
  `source/lucide.json` i tracciati delle icone.

Rigenerare (servono Playwright, Pillow e `pngquant`):

```bash
docs/readme/source/build.sh               # tutte
docs/readme/source/build.sh features      # solo una
```

Quando cambia una funzione dell'app, si cambia il testo nella scena e si
rigenera: le immagini non vanno ritoccate a mano.

Loghi dei servizi: quelli dell'app (`assets/images/engine_logos/`,
`model_logos/`) più `source/logos/` (fonti in `source/logos/FONTI.md`), su un
tondo chiaro e mai ricolorati. Un servizio nuovo: una riga in `logoFiles` di
`render.mjs` e il nome nella card.

## Icone dell'app

La stessa piastrella di `img/icon.png` è l'icona dell'app (scelta dell'utente,
2026-12-17): `linux/assets/icon.png` (dock e finestra), l'`AppIcon.appiconset`
di macOS, Android (adattiva: `ic_launcher_foreground` + `ic_launcher_background`
nelle `mipmap-*`, e `ic_launcher` per Android < 8) e l'iPhone
(`mobile/brainiacplus_ios/Resources/AppIcon.png`, letto da `iconPath` in
`xtool.yml`, 1024 opaca). Si rigenerano tutte insieme:

```bash
docs/readme/source/app_icons.sh
```

Su Android il logo sta nel 58 % centrale, dentro la zona che nessuna
maschera taglia.
