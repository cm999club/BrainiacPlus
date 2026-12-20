# Tray icon Linux + conferma di chiusura — design

Data: 2026-09-10 · Stato: approvato in brainstorming, da implementare ·
Filone: wake word v4 (dopo WAKE-A, icona+autostart già shipped)

## Tesi

L'ascolto ambientale sopravvive già a un minimizza e (da WAKE-A) a un
riavvio del PC. L'unico buco rimasto: **chiudere la finestra (la X)
termina il processo**. Questo pezzo lo chiude — la X mostra una scelta
invece di uccidere il processo, e una tray icon vera dà un modo di
tornare o uscire davvero. Decisioni prese in brainstorming: tray icon
nativa (l'utente installa `libayatana-appindicator3-dev`, sudo
esplicito quando si arriva a compilare), conferma **sempre chiesta**
(niente "non chiedermelo più"), menu tray minimale (Mostra finestra +
Esci, nessuno stato duplicato dentro).

## Architettura

**Nativo (`linux/runner/my_application.cc`, `linux/CMakeLists.txt`)**
`pkg_check_modules` su `ayatana-appindicator3-0.1`, indicatore creato in
`my_application_activate()` con la stessa `icon.png` già installata per
la finestra (nessun asset nuovo). Menu: «Mostra finestra»
(`gtk_window_present`) e «Esci» (`g_application_quit`, **senza**
conferma — è già un'azione esplicita, la X è l'unica ambigua). Il
segnale `delete-event` della finestra viene intercettato: blocca la
chiusura di default e invoca il MethodChannel `brainiac/window`,
metodo `closeRequested`. `delete-event` è sincrono (GTK vuole `TRUE`/
`FALSE` subito, non può aspettare un giro asincrono su Dart senza
bloccare il loop nativo) — l'handler ritorna sempre `TRUE` all'istante,
e l'azione vera (nascondere o uscire) arriva DOPO, quando Dart richiama
il canale con `hideToTray` o `quit`. Vedi «Gestione errori» per cosa
succede se quella risposta non arriva mai.

**Istanza singola** — necessario perché la finestra può restare
nascosta: senza, riaprire dal launcher mentre è in tray creerebbe una
seconda istanza che litiga per lo stesso microfono. `GtkWindow* window`
diventa un campo di `_MyApplication` (oggi è solo una variabile locale
di `my_application_activate()`); si toglie `G_APPLICATION_NON_UNIQUE`
da `my_application_new()`; un secondo tentativo di avvio richiama
`gtk_window_present(self->window)` sull'esistente invece di crearne
un'altra.

**Flutter** — `LinuxWindowLifecycleService` (nuovo,
`lib/core/services/`) registra l'handler di `brainiac/window`. Su
`closeRequested`, mostra un dialogo con lo stesso pattern già in uso
per `confirmPackageActionDialog` (`scaffoldMessengerKey.currentContext`
+ `showDialog`, coerente con lo stile del resto dell'app — non un
dialogo nativo spaiato): due pulsanti sempre presenti, «Minimizza nella
tray» e «Esci davvero». La risposta richiama il canale con
`hideToTray` (→ nativo `gtk_widget_hide`) o `quit` (→ nativo
`g_application_quit`). Wiring eager-init da `DashboardScreen`, stesso
schema di `ambientListeningSyncProvider`.

## Flusso

1. Utente clicca la X → `delete-event` → bloccato, invoke
   `closeRequested`.
2. Dialogo Flutter mostrato.
3a. «Minimizza» → invoke `hideToTray` → finestra nascosta, processo
    (e l'ascolto) restano vivi.
3b. «Esci davvero» → invoke `quit` → chiusura pulita.
4. Tray «Mostra finestra» → nativo diretto, nessun giro su Dart.
5. Tray «Esci» → nativo diretto, nessuna conferma.

## Gestione errori

Se l'indicatore non si crea (libreria assente a runtime, non solo in
compilazione), `delete-event` **non** viene intercettato: la X torna al
comportamento di sempre (chiude il processo). Una tray inesistente che
nasconde comunque la finestra sarebbe irraggiungibile — la funzione
resta opzionale, mai una trappola.

Se invece l'indicatore c'è e `delete-event` blocca la chiusura, ma il
dialogo Flutter non può mostrarsi (`context` nullo, come già gestito da
`confirmPackageActionDialog`), il servizio non lascia la finestra
bloccata senza risposta: richiama direttamente `quit` sul canale, lo
stesso comportamento che avrebbe una X in un'app Linux qualunque —
la sorpresa minore quando non si può chiedere, non una finestra che
non si chiude più e non spiega perché.

## Testing

`LinuxWindowLifecycleService`: `TestDefaultBinaryMessengerBinding` per
simulare `closeRequested` e verificare `hideToTray`/`quit` invocati in
risposta a ciascun pulsante. Dialogo: widget test classico (due
pulsanti sempre presenti, nessuna spunta "non chiedere più"). Lato
nativo (C++): fuori dalla portata dell'infrastruttura di test
esistente — verifica manuale avviando l'app (X → popup → minimizza →
riapertura dal launcher non duplica l'istanza → Esci davvero termina
tutto pulito, `errors.log` invariato).

## Fuori scope

Nessuna persistenza della scelta ("non chiedere più" — deciso: sempre
chiesto). Nessuno stato dell'ascolto nel menu tray (resta solo in
`AmbientEar`, nella finestra). Windows/macOS: fuori, come tutto il
filone Linux-only.
