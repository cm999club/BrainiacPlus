# BrainiacPlus per iPhone e iPad

L'app del telefono e del tablet, con l'aspetto del computer: la notte con le
stelle, il vetro, «lei». La barra è la stessa del computer: in alto l'**Isola**
dice dove sei e aperta porta ogni sezione; il **Binario** dice dove vai
(Plancia, Progetti, Core, Chat, Agenti), in colonna a sinistra su iPad, sotto
il pollice su iPhone. Dentro un progetto, su iPhone, diventa Thread, File,
Core, Brand, Skill.

- **Plancia**: cosa ti aspetta, il progetto da cui ripartire, cosa succede
  adesso, i progetti. In fondo il campo per chiedere: apre una chat col
  computer o col modello dell'iPad («Chi risponde»).
- **Progetti**: le copertine di quello che stai creando. Dentro un progetto
  la chat, i file (cartelle, immagini, testi in sola lettura), i lavori degli
  agenti (si scrive, si accetta, si ferma), le skill e il brand (nome, colori e
  caratteri si cambiano da qui; loghi e grafiche si guardano).
- **Nuovo progetto**: la galleria di cosa si può creare, la stessa del
  computer, con la ricerca; due domande (di cosa parla, il formato o il
  tono), poi il computer crea e l'app racconta a che punto è. Alla fine si
  apre il progetto, o la sua prima chat con una richiesta già scritta. Quello
  che esegue comandi (app, bot, codice) chiede «Può far lavorare l'agente»:
  senza, la scheda ha un lucchetto e dice come accenderlo. Foto e video da
  qui non si mandano ancora: vanno nella cartella `inbox` del progetto, dal
  computer.
- **Chat**: la chat aperta sul PC, quelle libere e quelle di ogni progetto.
  La risposta del Core cresce dal vivo, si scrive e si ferma. Si legge
  formattata (titoli, elenchi, tabelle, codice da copiare, artefatti che si
  aprono a parte), e un lavoro dell'agente è una risposta sola coi passaggi
  chiusi: un tocco li apre. Scrivere porta
  il computer su quella chat; in modalità Agente l'agente lavora solo col
  permesso del pannello, altrimenti conversa: una card sopra il campo lo dice
  e lo chiede al computer («Chiedi il permesso»), dove si dà il sì. Su iPad anche la chat col
  modello che gira lì dentro.
- **Agenti**: le domande del Core che aspettano te (si risponde scegliendo
  fra le opzioni o scrivendo in «Altro…», solo col permesso «Può far lavorare
  l'agente»), gli invii WhatsApp che hai chiesto («Invia» / «Non inviare»),
  chi lavora e gli errori recenti. Le altre approvazioni si danno sempre sul
  computer, come dal telefono Android.
- **Automazioni**: quello che il computer fa da solo; si mette in pausa, si
  fa partire, se ne crea una (nasce in pausa: la accende il computer).
- **Modelli**: i motori AI del computer e i modelli di Ollama. Col permesso
  «Può far lavorare l'agente» si accende e si spegne un motore, si cambia
  modello, si scarica, si carica in memoria, si elimina. Ollama si accende
  solo dal computer (lì chiede la password). Su iPad, «Questo iPad» ha i
  modelli che girano dentro: vedi «Un modello dentro l'iPad».
- **Macchina**: processore, memoria, scheda grafica e disco del computer, coi
  numeri di adesso e l'andamento.
- **Voce**: parli da un'altra stanza, il computer ascolta, capisce e
  risponde: la risposta compare qui e, se vuoi, te la legge ad alta voce.

L'app regge ogni orientamento e le finestre strette dell'iPad; dove questa
guida dice iPhone vale anche per l'iPad.

Salvo il modello dentro l'iPad, il telefono non fa niente di intelligente: cattura la voce e la manda al
computer (PCM 16 kHz mono) su un WebSocket della rete di casa o, fuori
casa, attraverso il **punto d'incontro** del computer (vedi sotto). Parola d'ordine, trascrizione e risposta stanno sul computer,
dove c'è la GPU. L'audio non passa da nessun servizio esterno.

Il collegamento è **cifrato** (`wss://`) anche sulla sola Wi-Fi di casa.
Il computer ha un certificato suo, autofirmato, e il QR ne porta
l'**impronta** (`fp=`, SHA-256 del certificato): l'iPhone si fida di quel
certificato e di nessun altro. Se risponde un certificato diverso, il
collegamento si chiude prima che parta qualunque codice o token
(«non è il computer che hai collegato»). Un QR senza impronta — o un
iPhone collegato prima di questa versione — va rifatto una volta col QR
nuovo. L'appaiamento scritto a mano non ha l'impronta: l'iPhone si fida
del computer che risponde la prima volta e da lì in poi pretende quel
certificato. Il QR è più sicuro, perché l'impronta la porta lui.

## Com'è fatto

| Parte | Cosa fa | Dove si verifica |
|---|---|---|
| `Sources/BrainiacLink` | Protocollo: link del QR (v1 e v2, impronta del certificato, punto d'incontro), messaggi `pair`/`stream`/`session`, rifiuti, eventi, letture della sessione dati, creazione di un progetto (`ProjectCreation`), elenco e tokenizer dei modelli per iPad, conversione PCM, backoff, registro della conversazione | `swift test`, anche su Linux |
| `Sources/BrainiacPlus` | App SwiftUI. Cornice: `BarIsland` (l'Isola, `.isola(…)`), `BarRail` (il Binario, il pannello del Core), `RootView` (dove stanno), `Router` (sezioni, pagine, pannelli), `Look` (colori, cielo, vetro, pulsanti, `Page`: ogni pagina nasce da qui). Una vista per sezione (`DashboardView`, `ProjectsView`, `ChatView`…). Collegamento: `SessionClient` (sessione dati), `LinkClient` (voce), scanner QR, socket `wss://` col pinning dell'impronta, `RelayBridge`, Portachiavi. Modello dentro l'iPad: `Tablet*.swift` | Solo con l'SDK iOS (vedi sotto) |
| `Sources/BrainiacPlus/Art` | Le copertine della galleria, «lei», i loghi dei modelli e i segni dei servizi (`app-*`: Google com'è, WhatsApp, Supabase, GitHub, GitLab e Git dai loro SVG), copiati dagli asset del computer | `test/core/widgets/outcomes/ios_covers_test.dart` |
| `tool/screens.sh`, `tool/demo.json` | Le foto della CI: un computer d'esempio, risposta per risposta | `swift test` legge `demo.json` |
| `Tests/BrainiacLinkTests/Fixtures` | Le fixture JSON del protocollo, condivise col desktop | Fonte di verità: se Swift e Dart divergono, ha ragione la fixture |

> **Stato**: il target app (`BrainiacPlus`) **non è mai stato provato su un
> iPhone**, e su un iPad vero è stata aperta solo una versione precedente. Su Linux i suoi file sono dentro `#if canImport(UIKit)` e il
> modulo risulta vuoto. Lo compila il workflow `ios-build` su un Mac
> (Simulatore iOS) e ne fotografa le schermate con dati d'esempio su iPad e
> iPhone: prova che compila e come appare, non che funziona; il primo
> `xtool dev` dopo `xtool setup` è la prima verifica vera.

## Un modello dentro l'iPad

Qwen3 8B (4,3 GB, per iPad con 16 GB di memoria) o Qwen3 4B (2,1 GB, per
quelli con 8 GB), Apache 2.0, con [MLX](https://github.com/ml-explore/mlx-swift-lm)
di Apple. Si scarica da Hugging Face una volta, solo in Wi-Fi, a revisione
fissa e con l'impronta SHA-256 controllata; dopo funziona senza rete.
Conversa e basta: niente strumenti, file o internet, e la conversazione
sparisce chiudendo l'app.

- **Permesso di memoria.** Senza «Increased Memory Limit» iPadOS ferma
  l'app prima che un modello da 8 miliardi di parametri ci stia. L'app lo
  chiede in `Resources/BrainiacPlus.entitlements`; va acceso una volta anche
  sull'App ID: [developer.apple.com](https://developer.apple.com/account/resources/identifiers/list)
  → `com.cm999club.brainiacplus` → «Increased Memory Limit» → Save. L'app
  legge quanta memoria ha davvero e, se non basta, lo dice prima di
  scaricare.
- **Dove c'è MLX.** Solo nel progetto Xcode (`project.yml`, TestFlight). La
  build di `xtool` parte da `Package.swift`, che non lo ha: lì «Questo iPad»
  non compare. Serve Xcode 26.4 o più nuovo.
- **Solo in primo piano.** iOS vieta la GPU alle app in secondo piano: se esci
  mentre risponde, la risposta si ferma. Il modello lascia la memoria quando
  chiudi la chat.
- **Mai provato su un iPad vero**: il Simulatore non fa girare MLX. In CI si
  controlla che compili anche per il dispositivo.

Il tokenizer (`QwenTokenizer`) è nostro, per non portare altri pacchetti. Si
confronta con la libreria originale mettendo in una cartella i file del
modello, `expected.json` e `expected_chats.json` (testi e numeri attesi):

```bash
QWEN_TOKENIZER_DIR=<cartella> swift test --filter QwenTokenizerTests
```

## Progetti dentro l'iPad

In Progetti, «Questo iPad»: cartelle in `Documenti/Progetti`, che si vedono
anche nell'app File. Il modello dell'iPad ci lavora con sette comandi diretti
(elencare, leggere, cercare, scrivere, cambiare un pezzo, spostare, eseguire
un programmino), che sono codice dell'app: iPadOS non lascia avviare altri
programmi.

- **Confine**: ogni percorso resta nella cartella del progetto
  (`TabletWorkspace`); collegamenti e nomi col punto davanti sono rifiutati.
- **Niente si perde**: prima di riscrivere un file l'app ne tiene la versione
  di prima in `.prima/`, e la pagina del file ha «Com'era prima».
- **I programmini** (`TabletScript`, `TabletScriptRunner`) sono JavaScript nel
  motore di Safari: niente rete, dieci secondi al massimo, ricevono i testi e
  li restituiscono. Sul disco scrive solo l'app.
- **Un lavoro** (`TabletWork`) va avanti finché il modello chiede comandi, al
  massimo dodici giri; dopo «Ferma» non si scrive più niente.
- **Dove**: `TabletWorkspace`, `TabletCommand`, `TabletWork`, `TabletScript`, `TabletProjects`
  (solo Foundation, si provano su Linux), `TabletProjectsView`.
- **Mai provati su un iPad vero**: quanto bene lavori un modello da 4 o 8
  miliardi di parametri è da vedere lì.

## App creative dentro l'iPad

PhotoCraft 0.24.6 (33 MB, MIT o Apache 2.0) nella versione per il web di chi
la fa. L'app scarica l'archivio a versione fissa, controlla lo SHA-256, lo
apre (`ZipArchive`) e serve i file su `127.0.0.1:9470` (`CraftSite`) finché la
pagina è aperta. Dopo funziona senza rete e senza computer.

- **Dove**: `CraftWeb.swift` (elenco, archivio, risposte del sito: solo
  Foundation, si prova su Linux), `CraftSite`,
  `CraftStore`, `CraftView`.
- **Salvare** apre «File»: la pagina non vede altro dell'iPad. I link fuori
  dal suo indirizzo si aprono in Safari.
- **Limiti di iPadOS**: fuori dal primo piano il sito si ferma, e la pagina
  può chiudersi se manca la memoria.
- **Mai provata su un iPad vero.** In CI `tool/screens.sh` la scarica e la
  apre nel Simulatore (`ipad-41-photocraft`).

## Provare il protocollo (su Linux, subito)

```bash
cd mobile/brainiacplus_ios
swift build
swift test
```

## Preparare la macchina (una volta sola)

Serve [xtool](https://github.com/xtool-org/xtool) (già in `~/.local/bin/xtool`)
e un Apple ID.

1. **Scarica Xcode** (`Xcode_*.xip`) dal browser, accedendo col tuo Apple ID
   su <https://developer.apple.com/download/all/>. Non serve un Mac: xtool
   ne estrae solo l'SDK.
2. **Esegui `xtool setup`** e segui le domande: accesso con l'Apple ID e
   percorso del `.xip` appena scaricato.
3. Su Linux serve anche `usbmuxd` per parlare con l'iPhone via cavo
   (`sudo apt install usbmuxd`, se non c'è già).

Con un **Apple ID gratuito** il certificato dura **7 giorni**: dopo, l'app
non si apre più e basta reinstallarla con `xtool dev`. Con un account
sviluppatore a pagamento dura un anno.

## Installare sull'iPhone

1. Collega l'iPhone col cavo, sbloccalo e rispondi **«Autorizza»** alla
   domanda «Vuoi autorizzare questo computer?».
2. Dalla cartella del pacchetto:

   ```bash
   cd mobile/brainiacplus_ios
   xtool dev
   ```

   compila, firma e installa.
3. La prima volta, sull'iPhone:
   - attiva la **Modalità sviluppatore** (Impostazioni → Privacy e
     sicurezza → Modalità sviluppatore; l'iPhone si riavvia);
   - autorizza il tuo Apple ID come sviluppatore (Impostazioni → Generali
     → VPN e gestione dispositivi → il tuo Apple ID → «Autorizza»).

## Collegarlo al computer

1. Sul computer, in BrainiacPlus: **Impostazioni → Telefoni → Collega un
   telefono → iPhone**. Compare un QR (vale 10 minuti, si usa una volta).
2. Sull'iPhone apri BrainiacPlus e tocca **«Inquadra il QR del computer»**
   (oppure inquadralo con la Fotocamera di sistema: il link apre l'app).
   Concedi la fotocamera, poi il microfono e la «Rete locale» quando
   l'iPhone li chiede.
3. Fatto: l'iPhone si appaia e comincia subito a trasmettere. Di'
   «Brainiac, che ore sono?».

Le volte dopo basta **«Parla»**: l'iPhone ricorda il computer (il token
sta nel Portachiavi, solo su questo dispositivo). **«Ferma»** chiude il
microfono.

Se non riesci a inquadrare il QR, sotto il pulsante c'è «Scrivilo a
mano»: indirizzo (`192.168.1.20:9465`) e invito di 8 caratteri, entrambi
scritti sotto il QR sul computer. A mano l'iPhone si fida del computer
che risponde la prima volta (poi pretende sempre quello): se puoi,
inquadra il QR, che porta l'impronta.

## Fuori casa

Se sul computer è acceso «Fuori casa» (Impostazioni → Telefoni), il QR
porta anche il **punto d'incontro** (`relay=` e `room=`): un Worker
Cloudflare che inoltra solo byte già cifrati. L'iPhone lo prova per
ultimo, dopo gli indirizzi di casa, con un ponte sul proprio `127.0.0.1`:
la cifratura e il controllo dell'impronta restano da capo a capo, il
punto d'incontro non legge niente. Niente Tailscale. Se il computer
cambia punto d'incontro, l'iPhone lo impara alla prima sessione dati
(`link.info`); un iPhone collegato prima va ricollegato
una volta col QR nuovo per conoscerlo.

La strada diretta (WebRTC) che usa Android sull'iPhone non c'è ancora.

### Se qualcosa non va

- **«Il punto d'incontro risponde, ma il computer non è collegato»**: BrainiacPlus sul
  computer è chiuso, o «Fuori casa» è spento.
- **«Non riesco a raggiungere…»** con un indirizzo `100.x.x.x`: l'iPhone
  deve essere nella tailnet — apri Tailscale e accedi con lo stesso
  account del computer.
- **«Non riesco a raggiungere…»** con un indirizzo di casa: stessa Wi-Fi
  del computer? BrainiacPlus ha il permesso «Rete locale» (Impostazioni →
  Privacy e sicurezza → Rete locale)?
- **«Questo QR non porta l'impronta del computer»**: il computer ha una
  versione di BrainiacPlus di prima del collegamento cifrato; aggiornala
  e genera un QR nuovo.
- **«Il computer risponde con un certificato diverso…»**: a quell'indirizzo
  risponde un altro computer, o quello collegato ha rigenerato il suo
  certificato. Ricollega l'iPhone col QR.
- **«Invito scaduto o già usato»**: genera un QR nuovo sul computer.
- **«Questo telefono è stato scollegato dal computer»**: l'iPhone ha già
  dimenticato le credenziali; inquadra un QR nuovo.
- **«Il computer non sta ascoltando dal telefono»**: sul computer, in
  Impostazioni → Telefoni, accendi l'orecchio e scegli «telefono». L'iPhone
  riprova da solo.

I motivi dei rifiuti li scrive il computer: l'app li mostra così come
arrivano.
