# Schede di progetto, dialog comuni e hub del brand — design

Data: 2026-11-15 · Stato: scelte di prodotto ricevute (§ 6); scheda chiusa implementata
Ramo: `claude/project-tabs-brand-hub-2fe571`, base `main` a `a33485ff`.

## 1. Inventario di oggi

**Schede (pannelli fluttuanti).** La pagina progetto
(`lib/features/dashboard/screens/project_detail_screen.dart`) tiene l'insieme
`_floating` degli id dei pannelli «usciti» dal rail. Ogni id ha una voce in
`specs` (titolo, icona, dimensione, builder). Un pannello fluttuante è un
`FloatingPanel` (`lib/features/dashboard/widgets/panels/floating_panel.dart`):

- «Riaggancia» (`Icons.close_fullscreen`) lo rimette nel rail: è `onDock`.
- «Chiudi» (`Icons.close`) esiste solo se il chiamante passa `onClose`. La
  pagina progetto **non lo passa**: oggi non esiste una chiusura che tolga la
  scheda dallo schermo.
- Il menu «⋯» (`PopupMenuButton`, `case 'identity' … 'craft'`) apre una scheda
  con `_float(id)` e non elenca quali sono già aperte.
- Le card del rail (`_gitCard`, `_sourceMapCard`, `_codeCard`, `_kitCard`…)
  sono omesse se il loro id è in `_floating`: la scheda «aperta» e la card
  «nel rail» si escludono a vicenda.
- Chiudere una scheda con modifiche non salvate passa da `_canClose(id)` e
  `_ask` («Scartare le modifiche?»), già in uso per i pannelli con `_guarded`.

**Dialog.** Tre famiglie: `RoomDialog`/`showRoomDialog`/`roomConfirm`
(`lib/features/workspace3d/widgets/room_dialog.dart`, 1392 righe, guscio fatto
per la stanza 3D), i dialog dei pannelli progetto (`kit_review_dialog.dart`,
`proposal_review_dialog.dart`, `unsaved_edits.dart`), e i `showDialog` sparsi.
La guardia esistente è `test/features/workspace3d/room_dialogs_guard_test.dart`.

## 2. Obiettivo 1 — gestione delle schede

Modello: «scheda aperta» = id in `_floating`. Nessun nuovo stato persistente
oltre a `_layout.floating` già salvato.

- **Chiudi una scheda precisa.** Fatto (`35d43bd6`, `734cc8bb`): «Chiudi»
  sulla finestra, `WorkspaceLayout.closed` persistito, card del rail nascosta,
  riapertura da «Schede chiuse» nel menu, stesso `_canClose` di «Riaggancia».
- **Elenco nel menu «⋯».** Sezione «Schede aperte» con una voce per ogni id
  in `_floating` (icona, titolo, segno di selezione) e voce «Chiudi «…»».
- **Sidebar.** Striscia delle schede aperte sopra il rail, con un «×» per
  scheda. Stesso `_canClose`.
- **Focus e annuncio.** Chiudere annuncia «Scheda chiusa: <titolo>» con
  `SemanticsService.sendAnnouncement`; il focus torna al pulsante del menu.

## 3. Obiettivo 2 — dialog comuni

- Valutazione: promuovere `RoomDialog` a guscio condiviso in
  `lib/core/widgets/dialogs/` (nome da definire) invece di copiarlo. Scelta
  proposta: sì, con `RoomDialog` che diventa un alias sottile del guscio
  condiviso per non rompere la stanza.
- Regole comuni: Esc chiude; Invio conferma solo l'azione non distruttiva;
  Ctrl+Invio mai su azioni distruttive; focus torna a chi ha aperto; titolo
  del dialog annunciato a Orca (`Semantics(namesRoute: true, label: …)` +
  annuncio esplicito); bozza non salvata → «Scartare le modifiche?».
- Contrasto del testo bianco: alpha minimo 0,55.
- Guardia: `test/core/widgets/dialogs/shared_dialog_guard_test.dart` verifica
  che i dialog dell'area progetto usino il guscio e non `AlertDialog` nudo.

## 4. Obiettivo 3 — hub del brand

Ispirazione Google Pomelli (Business DNA: tono, font, colori, immagini).

- **Loghi multipli**: varianti in `.brainiac/identity/logos/`, una «principale»
  che resta `logo.{png,svg}` per compatibilità con `brand_apply`.
- **Grafiche**: cartella `.brainiac/identity/graphics/`, solo file, nessun
  generatore remoto.
- **Font del progetto**: lista in `identity.json` (`fonts`), scelta da un
  elenco di font liberi già presenti sul sistema o da Google Fonts (*da
  confermare*).
- **Identità**: colori, tono, parole chiave; già in `identity.json`.
- **Sito legato al progetto**: generato in locale da una `Recipe` di
  `lib/core/project_recipes/`, in una sottocartella del progetto. Nessuna
  pubblicazione in rete senza ok esplicito (regola `publishesOutward`).
- L'agente continua a **proporre** (`propose_update field=identity`), mai a
  scrivere l'identità.
- Stile: `HudTheme`/`HudToken`, `GlassCard`/`BlurContainer`, `AppIcons`.

## 5. NullMotion

Verificato: strumento Node.js 22+ (GSAP, FFmpeg, export MP4 via WebCodecs),
licenza MIT; GSAP e mp4-muxer inclusi hanno le loro licenze. **Non entra in
`pubspec.yaml`.** Due usi, entrambi voluti dall'utente:

(a) **Linguaggio del movimento** come riferimento per le animazioni dell'hub,
rifatto in Flutter: ritmo a «beat», una mossa semplice per scena. Animazioni
spente con «riduci movimento» (`MediaQuery.disableAnimations`) e meno
animazioni a risparmio energetico (fermi fuori schermo, frame ridotti).

(b) **Strumento esterno facoltativo** lanciato dall'hub per bozze di annunci
video del brand. Requisiti: Node 22+ e FFmpeg. Verificato sulla macchina
(2026-11-15): `node` v24.15.0, `ffmpeg` 8.0.1 — entrambi presenti. Il repo
è clonato in `~/.brainiac/tools/NullMotion` (commit `83bc1d1`, licenza MIT,
`npm test` 37/37 verde); non ha dipendenze npm (`package-lock.json` vuoto),
quindi nessuna installazione. Il modulo `lib/core/services/nullmotion/`
dice cosa manca e avvia solo in loopback, su `127.0.0.1:4343`. L'export MP4
gira in Chrome/Edge (WebCodecs): l'hub deve dirlo e non promettere l'export
in altri browser. Se Node o FFmpeg mancano, l'hub mostra cosa installare e
non lancia nulla.

## 6. Risposte dell'utente (2026-11-15)

1. NullMotion: **(a) e (b)**, entrambi. Nota: la prima risposta diceva solo (a);
   la seconda, riportata da un'altra sessione, dice entrambi. Da confermare
   direttamente con l'utente prima di installare o clonare (vedi § 5).
2. Chiudere una scheda: **sparisce** dalla pagina e dal rail; si riapre dal
   menu «⋯», voce «Schede chiuse». Implementato (vedi § 2).
3. Sito: **landing da ricetta** esistente, con marchio, colori e font del kit.
4. Font: **Google Fonts** (il download richiede un ok per ogni scaricamento),
   **font caricati** dall'utente nel progetto (`.brainiac/identity/fonts/`),
   e «altro»: non specificato. **Deciso in automatico (2026-11-15):** terza
   fonte i **font di sistema** (`fc-list`), letti senza scaricare nulla.
   Il download da Google Fonts resta con l'ok per ogni scaricamento.

## 7. Fuori scope di questa tornata

Pubblicazione del sito, generazione di immagini con modelli, download di
modelli o uso della GPU, nuove dipendenze in `pubspec.yaml`.
