# Una barra sola: Isola e Binario

Data: 2026-12-29. Richiesta dell'utente: migliorare la barra dell'app su iOS e
Ubuntu, «bigglass e modern neon», per gestire meglio tutto il contenuto. Dopo
due giri di tre disegni la scelta: **«Isola binario e 5 insieme»**, tenendo
conto dell'interfaccia di allora, con i gesti dei tre pulsanti della finestra
propri di macOS, Linux e Windows. Poi, guardando i render: angoli almeno il
30% meno arrotondati.

Sostituisce la barra del titolo di `2026-11-06-app-title-bar-design.md` e la
barra laterale dietro il menu ☰.

## 1. Perché

- Su Ubuntu quasi tutto stava dietro ☰: undici sezioni a due clic, e niente
  che dicesse dove eri.
- La testata di un progetto prendeva circa 140 px dei 900 di altezza.
- Su iPhone il titolo della chat non si leggeva quando un messaggio ci
  scorreva sotto; su iPad in verticale tre icone non avevano nome.
- Su Windows restavano due barre: quella di sistema e la nostra sotto.

## 2. La regola

| Pezzo | Risponde a | Dove sta |
|---|---|---|
| **Isola** | dove sei, e cosa puoi fare qui | in alto; si apre verso il basso |
| **Binario** | dove vai | a sinistra su computer e iPad, sotto il pollice su iPhone |
| **Core** | chiedere, creare, i lavori in corso | al centro del Binario; apre il suo pannello |

- Il marchio compare **una volta sola**, sul Core.
- L'Isola aperta porta ogni sezione dell'app coi nomi di sempre: prima i
  comandi della pagina, poi le sezioni. È quello che era ☰.
- Il Binario ha Plancia, Progetti, Core, Chat, Agenti; sul computer anche i
  quattro indicatori della macchina, su iPad «Chi risponde». Su iPhone dentro
  un progetto diventa Thread, File, Core, Brand, Skill.
- Il campo dove si scrive resta in fondo alla pagina.

## 3. Le misure

Una tabella per lato: `BarMetrics` (`lib/core/widgets/bar/bar_metrics.dart`)
sul computer, `BarRail.swift` e `Look.swift` su iPhone e iPad.

- Pezzi della barra 18, Binario e pannelli 22, pulsanti 14, card 14, righe 9.
  Il Core resta una palla.
- Il Binario occupa 108 px e li annuncia come margine sinistro della
  `MediaQuery`: a una pagina basta un `SafeArea`.
- Sotto i 740 px di altezza il Binario avvicina i suoi pezzi.
- Il vetro è dipinto, senza sfocatura dal vivo: a ogni fotogramma
  costerebbe la pagina intera.

## 4. I pulsanti della finestra

La barra di sistema non c'è più su nessuno dei tre sistemi; i gesti restano
quelli del sistema.

| | Linux (GNOME) | macOS | Windows |
|---|---|---|---|
| − ◾ × | disegnati dall'app, dal lato scelto nel desktop (`gtk-decoration-layout`) | i semafori di Apple, spostati in cima al Binario | disegnati dall'app, 46 px l'uno; × rossa solo sotto il puntatore |
| Trascinare il vuoto della riga | sposta; in alto ingrandisce, di lato mezza finestra | sposta | sposta; ai bordi aggancia |
| Doppio clic | ciò che la persona ha scelto (`gtk-titlebar-double-click`) | ciò che ha scelto in Scrivania e Dock (`AppleActionOnDoubleClick`) | ingrandisce o ripristina |
| Tasto destro | menu della finestra | niente, come le altre app | menu della finestra |
| Fermarsi su ◾ | niente | menu di sistema del semaforo verde | riquadri di aggancio di Windows 11 |

Come:

- **Linux** (`linux/runner/my_application.cc`): prima di dare il puntatore al
  window manager, per lo spostamento o per il menu, il runner consegna a
  Flutter il rilascio del tasto. Senza, Flutter lo crederebbe ancora premuto.
- **macOS** (`MainFlutterWindow.swift`): i tre semafori restano oggetti di
  AppKit; `placeLights` allunga la loro striscia finché il centro cade dove
  vuole il Binario, e lo rifà a ogni ridimensionamento, perché macOS la rimette
  a posto. A schermo intero la striscia è del sistema.
- **Windows** (`windows/runner/window_chrome.cpp`): `WM_NCCALCSIZE` toglie solo
  la fascia in alto, così restano bordi e ombra. Il quadrato risponde
  `HTMAXBUTTON`, l'unico modo per avere i riquadri di aggancio; la vista di
  Flutter lì risponde `HTTRANSPARENT`, altrimenti Windows non lo chiederebbe
  mai alla finestra. Dart dice dov'è il quadrato con `maximizeZone`.
- L'Isola aperta non copre mai − ◾ ×, nemmeno a 800×600.

## 5. iPhone e iPad

- `BarIsland.swift` e `BarRail.swift`. Ogni pagina nasce da `Page` o usa
  `.isola(…)`, che nasconde la barra di Apple e rimette il gesto «indietro» dal
  bordo (`SwipeBack`), perso quando si nasconde quella barra.
- Il Binario di iPhone si nasconde mentre si scrive.
- Su iPad la barra segue la larghezza: colonna quando c'è posto, sotto il
  pollice nelle finestre strette.

## 6. Cosa resta fuori

- L'app Android del telefono tiene la sua barra.
- La configurazione guidata del primo avvio non ha l'Isola: non c'è ancora
  dove andare. Tiene `AppTitleBar`, con − ◾ ×.
- Le finestre staccate (monitor, documenti, pannelli) tengono la barra di
  sistema.

## 7. Prove

- `test/core/widgets/bar/`, `test/core/window/page_bar_guard_test.dart` (ogni
  pagina del computer ha l'Isola), `test/{linux,macos,windows}/runner_window_chrome_test.dart`.
- Render: `DASHBOARD_PNG=<cartella> flutter test
  test/features/dashboard/dashboard_png_test.dart`.
