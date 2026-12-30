# Un Core solo, sempre sullo schermo

Data: 2026-12-29

## Cosa ha chiesto la persona

Il Core sempre visibile su tutto il computer diventa **il** Core: dentro l'app
non ce n'è un altro. Dà tutte le notifiche e con lui si parla. Sostituisce la
regola «uno solo alla volta» del 27 dicembre
([2026-12-26-core-screen-look-design](2026-12-26-core-screen-look-design.md)).

## Le scelte

1. **Mai due, mai nessuno.** Il Core del desktop saluta (`coreHello`): solo da
   quel momento l'app smette di disegnare il suo. Dove non può vivere, o è
   spento, il Core è la sfera del Binario. Le pagine (plancia, progetto, chat
   vuota, stanza 3D) non ne disegnano in nessuno dei due casi
   (`coreElsewhere`).
2. **Nel Binario** la sfera diventa la voce «Core»: un clic apre quello del
   desktop, pronto per scrivere.
3. **Chiuso** è il cervello col numero degli avvisi da leggere; un avviso nuovo
   spunta accanto per qualche secondo. **Aperto** è «lei» col pannello: prima
   ciò che aspetta la persona, poi il resto, tre pulsanti (Progetto, Chat,
   Agenti) e il campo per scriverle.
4. **Un avviso si dà una volta sola.** Col Core fuori tacciono la barra in
   basso dell'app e la notifica di sistema; il registro delle attività resta
   completo. «Non mostrare gli avvisi nuovi» lascia solo il numero, salvo per
   ciò che aspetta una risposta.
5. **Si risponde lì solo a una domanda semplice** (una, a scelta singola). Una
   conferma apre l'app sulla card: il messaggio dal pannello attraversa il bus
   di sessione, che altri programmi della persona possono usare.
6. **Scrivere e parlare fanno la stessa strada**: comandi della schermata, poi
   chat. A voce non si approva mai. Col motore spento il Core dice che è
   spento, non «sto ancora lavorando».
7. **Acceso di serie**, perché ora è quello principale. Si spegne in
   Impostazioni, Sistema.

## Sistemi

| Sistema | Come vive | Verificato |
|---|---|---|
| Linux, GNOME | estensione | GNOME Shell 46 senza schermo, con l'app vera; la 50 no |
| macOS | finestra trasparente del runner, `CoreWindow.swift` | disegno e logica nei test; il codice Swift solo letto dal parser, mai compilato né aperto |
| Windows | finestra trasparente del runner, `core_window.cpp`, dal 2026-12-30 in un processo suo (`core_process.cpp`) | aperta dal runner di GitHub a ogni build; su un PC vero faceva cadere l'app finché stava nel suo processo |
| Altri desktop Linux | sfera del Binario | test |
| Android, iPhone, iPad | quello della loro app | non toccati |

Su macOS e Windows il desktop non si può disegnare: serve una finestra sempre
sopra, grande quanto il pannello aperto (620×460), con un motore Flutter suo.
Non cambia mai misura, così non lampeggia; ciò che non è disegnato lascia
passare i clic. Il posto lo ricorda l'app: due motori che scrivono lo stesso
file di preferenze si cancellerebbero a vicenda.

Da provare su macchine vere prima di pubblicare: trasparenza (su Windows
passa da ANGLE e DWM), clic che passano attorno a lei, tastiera nel campo senza
rubare il posto all'app in uso, più schermi, chiusura dell'app.

## Rimasto apposta

`CoreOverlay`, `ProjectBrainiac` e la scheda Core della plancia restano nel
codice: sul computer, col Binario, non compaiono più. Toglierli è un lavoro a
parte.
