# Il browser accanto alla chat

Data: 2026-12-05 · Stato: implementata (ramo `claude/project-thread-43dkx5`)

## Richiesta

La persona (2026-12-06, 00:40): «Migliora la ux e ui di utilizzo del
browser, possiamo aggiungere un'icona del browser che lo apre a metà schermo
con la chat». Poco dopo: importare cookie, JSESSIONID e ogni tipo di accesso
per sincronizzarsi col dispositivo e col browser (vedi «Importare gli accessi»).

## Cosa fa

- **Pulsante del browser** nella testata della chat (`ChatBrowserButton`,
  `widgets/chat/chat_browser_button.dart`), solo dove c'è la finestra web
  (Linux). Chiuso è un globo; aperto diventa una pastiglia col sito della
  pagina (senza `www.`) e un punto che pulsa mentre carica. Un clic apre la
  finestra dell'agente (la stessa che guida lo strumento `browser`) con
  DuckDuckGo se è vuota (`kWebviewStartPage`), o rimette accanto e davanti
  quella aperta senza cambiarle pagina.
- **Metà schermo ciascuna**: ogni finestra web nuova (agente o Artefatto) si
  apre accanto all'app: l'app a sinistra, la pagina a destra, sul monitor
  dove sta l'app, dentro l'area di lavoro (senza barre). Lo fa il runner
  (`tileWithBrowser` su `brainiac/window_chrome`): riceve il `GtkWindow*`
  che il plugin dà a Dart (`nativeWindowHandle`) e lo usa solo se è una
  finestra di questo processo, mai la finestra dell'app. Un'app massimizzata
  si ripristina prima (150 ms per lasciar fare al window manager).
- `AppWebviewWindows` è un `ChangeNotifier`: avvisa quando una finestra si
  apre, cambia pagina o si chiude; il pulsante ascolta quello.

## Limiti

- Su **Wayland** il compositore ignora gli spostamenti: le due finestre
  prendono solo le misure, e le mette lui. Su X11 vanno al loro posto.
- Sotto i 1600 px di larghezza la metà è meno della finestra minima
  dell'app (800 px): l'app resta a 800 e la pagina le sta sopra in parte.
- È una finestra a parte, non un riquadro dentro l'app: il plugin
  (0.4.3) non incorpora la vista WebKit nella finestra di Flutter.

## Importare gli accessi

Scelta della persona del 2026-12-06: «Importa da Chrome, sito per sito», coi
cookie che restano dopo un riavvio. Fatto in
`2026-12-06-chrome-logins-design.md`.
