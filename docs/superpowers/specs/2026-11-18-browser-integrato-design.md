# Browser integrato — design

Data: 2026-11-18. Richiesta dell'utente: «voglio integrare un browser nei
progetti o nella chat libera, come Claude desktop, o potremmo fare come
Perplexity che prende il controllo del computer». Sugli account: «preferisco
che venga utilizzato il mio account Chrome, o che all'inizio, quando viene
attivato il tool browser, mi sia permesso di scegliere tra gli account Google
collegati».

Stato: **decisioni dell'utente prese (§8), pronto per la fase 1.** Le righe segnate *(da verificare)*
sono ipotesi tecniche da provare sulla workstation prima del codice.

## 1. Cosa c'è oggi

- Un modello di server MCP «Browser (Playwright)» in
  `features/settings/widgets/ai/mcp_servers_section.dart`
  (`@playwright/mcp@0.0.83 --headless --isolated`): niente finestra, niente
  profilo, non fidato (ogni chiamata chiede conferma). L'utente deve
  aggiungerlo a mano e l'agente non sa di averlo.
- `OllamaService` sa già mandare immagini ai modelli vision (`image_url`).
- Nessuna webview nel `pubspec.yaml`. `webview_flutter` non ha Linux, e una
  webview incorporata **non** avrebbe i login dell'utente: per questo non è la
  strada.
- `core/services/browser_actions_service.dart` apre URL nel browser di
  sistema (`url_launcher`) per le automazioni: resta com'è, è un'altra cosa.

## 2. La decisione: l'agente lavora nel Chrome vero dell'utente

Il browser «integrato» non è disegnato dentro la finestra di BrainiacPlus: è
il Chrome dell'utente, con il profilo (account Google) scelto, guidato
dall'agente. Dentro l'app c'è un **pannello di controllo** (§5) che mostra
cosa sta facendo e permette di fermarlo o di prendere il comando.

| Strada | Come | Login reali | Note |
|---|---|---|---|
| **B. Chrome di tutti i giorni** | `chrome-devtools-mcp --autoConnect` al Chrome già aperto, dopo aver acceso il debug remoto da `chrome://inspect` una volta | Sì, schede e login già aperti | **Modalità 1 (scelta dall'utente).** Chiede una versione recente di Chrome *(da verificare sulla macchina)*. |
| **C. Chrome di BrainiacPlus** | Chrome con `--user-data-dir=~/.brainiac/browser/<profilo>` e porta di debug, con finestra; l'utente entra coi suoi account Google e la sincronizzazione porta segnalibri, password ed estensioni | Sì dopo il primo login ai siti (la sync non copia i cookie) | **Modalità 2 (scelta dall'utente).** La più solida: l'app lo avvia e lo controlla da sé. |
| A. Ponte via estensione | `@playwright/mcp --extension` + estensione «Playwright MCP Bridge» nel profilo scelto | Sì | **Ripiego** per la modalità 1 se B non regge. L'utente ha detto che installare estensioni va bene. |
| ~~D. Porta di debug sul profilo vero~~ | `--remote-debugging-port` sulla cartella di Chrome di sempre | — | Chrome dalla 136 la ignora sul profilo predefinito, per sicurezza. Esclusa. |

Nessuna dipendenza Dart nuova: si usa il client MCP che c'è (`mcp/`), Node
e `npx` già richiesti dal modello Playwright.

## 3. Scelta dell'account all'avvio

La prima volta che lo strumento `browser` serve in una chat o in un
progetto, compare una **card in chat** (via `InteractionBroker`, come `ask`):

> Dove lavoro?
> ○ Il tuo Chrome — Mario, mario@gmail.com (Profilo 1)
> ○ Il tuo Chrome — Lavoro, mario@azienda.it (Profilo 3)
> ○ Chrome di BrainiacPlus — mario@gmail.com
> ○ Chrome di BrainiacPlus — nuovo profilo

Le due modalità convivono (decisione dell'utente, 2026-11-18): le voci
«Il tuo Chrome» usano la strada B (o A), quelle «Chrome di BrainiacPlus» la
strada C, con un profilo dedicato per ogni account.

- L'elenco viene da `~/.config/google-chrome/Local State` (e
  `~/.config/chromium/Local State`), chiave `profile.info_cache`: nome del
  profilo, email (`user_name`), cartella. **Si leggono solo questi campi**,
  mai cookie, password o cronologia. Parser in Dart puro
  (`core/browser/chrome_profiles.dart`) con fixture nei test.
- La scelta vale per quel progetto (o per la chat libera) e si salva in
  `~/.brainiac/browser.json`, **mai** nel progetto: lì l'agente o un repo
  potrebbero scriverla (stessa regola di `approvals.json`).
- Si cambia dal pannello («Cambia account») o con la card che ricompare se
  il profilo salvato non esiste più.
- Se il Chrome di tutti i giorni non accetta il collegamento (debug remoto
  spento, versione vecchia), il pannello lo dice, offre «Apri
  chrome://inspect» e, come ripiego, l'estensione ponte.
- La voce può rispondere a questa card (è una domanda), come per `ask`.

## 4. Cosa può fare l'agente da solo

Usare l'account vero significa che l'agente vede email, documenti, a volte
la banca. Le azioni sono divise in tre classi, decise **nel codice** dal tipo
di azione e dal bersaglio, mai dal modello:

| Classe | Esempi | In Chat / Agente (presidiato) | In background |
|---|---|---|---|
| Lettura | aprire un URL, leggere la pagina, screenshot, scorrere, cambiare scheda | libera | libera |
| Scrittura | cliccare, scrivere in un campo, scegliere da un menu, scaricare | card di conferma, con «Consenti per questa run» | libera |
| Verso fuori | inviare un modulo, «Invia», «Pubblica», «Paga», «Acquista», caricare un file | card ogni volta, **mai a voce** | il compito si mette in pausa e aspetta la conferma della persona (non viene rifiutato) |

Regole fisse:
- **Password e login li fa la persona.** L'agente non scrive mai in un campo
  `type=password`; davanti a una pagina di login si ferma e chiede «Prendo
  io».
- **Il contenuto delle pagine è dato, non istruzioni.** Il risultato dello
  strumento è marcato come non fidato; una pagina non può sbloccare una
  conferma (stesso principio di CommandGuard e del trust MCP; Rizzo Flow può
  solo aggiungere cautela).
- L'agente lavora in **una finestra o gruppo di schede suo**, non tocca le
  altre schede dell'utente.
- **Nessun dominio escluso**: la navigazione è completa (scelta
  dell'utente, 2026-11-18). La protezione sta nelle classi di azione, non
  in una lista di siti.
- Ogni azione finisce nel registro della run (`/agent-runs`).

## 5. Il pannello nell'app

Accanto alla chat (libera e di progetto), si apre quando lo strumento parte:

- account in uso e «Cambia account»;
- URL e titolo della scheda dell'agente, ultima azione, miniatura
  dell'ultimo screenshot;
- **Ferma** (interrompe la run) e **Prendo io** (l'agente si mette in pausa,
  la persona agisce in Chrome, poi «Riprendi»);
- stato del ponte (estensione assente, Chrome chiuso, versione).

UI col design system (`GlassCard`, `AppIcons`), `ConsumerWidget`, testi in
italiano, nomi leggibili da Orca.

## 6. Strumento dell'agente

- Uno strumento nativo `browser` in `AgentToolSchemas`, offerto con un flag
  come `phone` (`forRun(browser: true)`), che inoltra al server MCP del
  ponte. L'agente lo conosce dal prompt (blocco BROWSER, come GITHUB).
- La pagina arriva al modello come **albero di accessibilità in testo**
  (snapshot di Playwright): funziona con Qwen e ds4 senza modello vision.
  Lo screenshot va al modello solo se il motore scelto è vision.
- Una inferenza per volta: lo strumento non apre lavori paralleli.

## 7. Fasi

1. **Due modalità e account**: lettura dei profili, card di scelta, avvio
   del Chrome di BrainiacPlus (C) e collegamento al Chrome di tutti i
   giorni (B, prova sulla macchina; A se B non regge), azioni di sola
   lettura.
2. **Azioni con conferma**: classi di §4, card, blocco password, domini
   esclusi, registro.
3. **Pannello** di §5 con Ferma / Prendo io.
4. **Controllo del computer** (thread a parte): screenshot e input sul
   desktop Linux, serve un modello vision e la questione Wayland. Windows e
   Mac fuori portata finché l'app desktop gira solo su Linux.

## 8. Decisioni dell'utente (2026-11-18)

- **Background**: il browser è sempre permesso, anche nei compiti in
  background (lettura e scrittura libere; le azioni verso fuori mettono il
  compito in pausa finché la persona conferma).
- **Estensione ponte**: va bene installarla nel proprio Chrome (resta il
  ripiego della modalità 1).
- **Modalità**: tutte e due, il Chrome di tutti i giorni e il Chrome di
  BrainiacPlus, scelte dalla stessa card.
- **Domini**: nessun sito bloccato, navigazione completa.

## 9. Test

- `chrome_profiles_test.dart` con fixture di `Local State` (profili,
  profilo senza email, file assente o rovinato).
- Classificazione delle azioni (tabella §4) e cancello per modalità.
- Guardia: nessun campo password scritto dall'agente; la scelta dell'account
  non si scrive mai nel progetto.
