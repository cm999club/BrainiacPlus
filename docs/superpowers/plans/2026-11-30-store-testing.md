# App in test su Google Play e App Store Connect (TestFlight)

Data: 2026-11-30 · Stato: preparazione. Niente account creati, niente
pagamenti, niente caricamenti: quelli li fa la persona (sotto, «Cosa resta
a te»).

Beta pubblica: 4 dicembre 2026. Questo piano dice cosa è realistico per
quella data e cosa no.

## Cosa c'è nel repository (verificato il 2026-11-30)

| Piattaforma | App | Id | Stato per lo store |
|---|---|---|---|
| Android | l'app Flutter, volto «telefono» (`features/phone/`) | `com.cm999club.brainiacplus` (fino al 2026-12-16 `com.cm999club.brainiac_plus`, mai caricato su Play) | `versionCode` 7, `versionName` 2.0.0 (da `pubspec.yaml`). La release è **firmata con la chiave di debug** (`android/app/build.gradle.kts`, file locked): Play la rifiuta. `key.properties`, `*.jks`, `*.keystore` sono già in `android/.gitignore` |
| iPhone | **BrainiacPlus** (fino al 2026-12-16 «BrainiacMic»), app SwiftUI (`mobile/brainiacplus_ios/`), non Flutter | `com.cm999club.brainiacplus`, lo stesso di Android | **Mai compilata** (manca l'SDK iOS). Pacchetto SwiftPM costruito con xtool, che installa via cavo ma non prepara un archivio per l'App Store. Fa solo la voce: le schede Progetti/chat dell'M2 non ci sono ancora |
| CI | `.github/workflows/macos-build.yml` (manuale, macOS 14) | — | nessun workflow Android né iOS di rilascio, niente fastlane |

## Cosa è realistico per il 4/12

- **Android, test interno: sì**, se l'account sviluppatore è verificato in
  tempo. Il test interno (fino a 100 persone per email) non passa dalla
  revisione e l'app arriva in pochi minuti.
- **Android, beta pubblica sul Play Store: no per il 4/12** con un account
  personale nuovo. Google chiede prima un **test chiuso con almeno 12
  tester iscritti per 14 giorni di fila**, poi si chiede l'accesso alla
  produzione ([regola di Google](https://support.google.com/googleplay/android-developer/answer/14151465)).
  Partendo ora, il test chiuso finisce verso metà dicembre. Un account
  «organizzazione» (serve un D-U-N-S) non ha questa regola.
- **iPhone, TestFlight interno: possibile ma a rischio.** Serve
  l'Apple Developer Program (99 €/anno, approvazione di 1-2 giorni per una
  persona fisica) e una build fatta su un Mac o su un runner macOS di
  GitHub, che oggi non abbiamo (vedi «Percorso iPhone»). Il TestFlight
  esterno (link pubblico, fino a 10.000 persone) passa da una revisione di
  Apple, di solito circa un giorno.

## Percorso Android

### 1. Chiave di caricamento (la crea la persona, una volta sola)

```bash
keytool -genkey -v -keystore ~/.brainiac-release/upload-keystore.jks \
  -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```

La chiave sta **fuori dal repository** e va salvata anche in un posto
sicuro (password manager). Con **Play App Signing** (predefinito) Google
tiene la chiave vera dell'app: se la chiave di caricamento si perde, si
chiede a Google di sostituirla.

Poi `android/key.properties` (ignorato da git):

```properties
storePassword=…
keyPassword=…
keyAlias=upload
storeFile=/home/<utente>/.brainiac-release/upload-keystore.jks
```

### 2. La firma nella build

Fatta in `android/app/build.gradle.kts` (file locked, ok della persona il 2026-11-30): legge `key.properties`
se c'è; senza, la release resta firmata col debug (così `flutter run
--release` continua a funzionare), ma lo script di rilascio si rifiuta di
costruire.

```kotlin
import java.util.Properties
import java.io.FileInputStream

val keystoreProperties = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) load(FileInputStream(f))
}

android {
    // …
    signingConfigs {
        if (keystoreProperties.isNotEmpty()) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }
    buildTypes {
        release {
            signingConfig = if (keystoreProperties.isNotEmpty())
                signingConfigs.getByName("release")
            else
                signingConfigs.getByName("debug")
        }
    }
}
```

### 3. Costruire l'AAB

```bash
scripts/build_android_release.sh
```

Controlla che `android/key.properties` ci sia, costruisce
`build/app/outputs/bundle/release/app-release.aab` e verifica con
`keytool -printcert` che **non** sia firmato con la chiave di debug. Ogni
caricamento su Play vuole un `versionCode` più alto: si alza il numero dopo
`+` in `pubspec.yaml` (oggi `2.0.0+7`).

**Da verificare alla prima build**: dal 31 agosto 2026 Play accetta solo
app che puntano ad **Android 16 (API 36)**. `targetSdk` viene da Flutter
(`flutter.targetSdkVersion`); la 3.50 dovrebbe già essere a 36, ma va letto
nell'output di `aapt dump badging` o nel rapporto di Play Console.

### 4. Play Console (la persona)

1. Account sviluppatore: <https://play.google.com/console/signup>, 25 $ una
   volta, verifica dell'identità (documento; può volerci qualche giorno).
2. «Crea app»: nome **BrainiacPlus**, lingua predefinita italiano, App,
   Gratuita.
3. Test → **Test interno** → crea una release → carica `app-release.aab`
   (accetta Play App Signing) → elenco tester (email) → link di iscrizione
   da mandare ai tester.
4. Prima di qualunque release fuori dal test interno Play chiede di
   compilare: **Norme sulla privacy** (URL), **Accesso all'app**,
   **Annunci** (no), **Classificazione dei contenuti**, **Pubblico di
   destinazione** (18+, l'app esegue comandi su un computer), **Sicurezza
   dei dati**, **Servizi in primo piano** (vedi sotto). Testi pronti nelle
   sezioni seguenti.
5. Test chiuso con 12+ tester per 14 giorni → «Richiedi l'accesso alla
   produzione».

### Servizio in primo piano «microfono»

Il manifest dichiara `FOREGROUND_SERVICE_MICROPHONE`
(`MicForegroundService`): Play Console chiede di spiegare l'uso e un
**video** (anche girato col telefono) che mostri la funzione. Testo:

> Il telefono fa da microfono per l'app BrainiacPlus sul computer della
> persona. Quando la persona preme «Parla» e poi esce dall'app (per esempio
> per bloccare lo schermo), il servizio continua a registrare e manda
> l'audio solo al suo computer sulla rete di casa, con una notifica sempre
> visibile. Si ferma tornando nell'app e fermando l'ascolto.

Video: aprire l'app collegata, premere Parla, tornare alla home, mostrare
la notifica, parlare, mostrare la risposta sul PC, tornare nell'app e
fermare l'ascolto (la notifica sparisce).

### Accesso all'app (per i revisori)

L'app funziona solo collegata a BrainiacPlus su un computer Linux: un
revisore non può collegarla. Testo per «Accesso all'app»:

> BrainiacPlus per Android è il telecomando di BrainiacPlus per Linux: si
> collega inquadrando un QR mostrato dall'app desktop, sulla stessa rete.
> Senza un computer collegato l'app mostra la schermata di collegamento.
> Non ci sono account né credenziali da fornire. Video dimostrativo:
> <link al video>.

Conviene un video di 1-2 minuti (collegamento col QR, voce, chat, invio di
un file) caricato come non in elenco su YouTube.

## Percorso iPhone (TestFlight)

Ordine, dal meno al più costoso:

1. **Prima build vera** con `xtool dev` sull'iPhone della persona (SDK da
   `Xcode.xip`, vedi `mobile/brainiacplus_ios/README.md`). Se non compila
   qui, TestFlight non ha senso.
2. **Apple Developer Program** (99 €/anno) e, in App Store Connect,
   «App» → nuova app iOS, bundle id `com.cm999club.brainiacplus`, nome
   (unico sullo store) «BrainiacPlus», SKU `brainiacplus`.
3. **Build per l'App Store.** Per quanto risulta, xtool firma per lo
   sviluppo e installa via cavo, ma non produce un `.ipa` firmato per la
   distribuzione. Due strade:
   - un Mac con Xcode (anche in prestito): si apre la cartella, si genera
     un progetto app con XcodeGen, Product → Archive → Distribute →
     TestFlight;
   - un workflow **GitHub Actions su macOS** (come `macos-build.yml`)
     che genera il progetto, archivia e carica con una **chiave API di
     App Store Connect** messa nei segreti del repository. Non è in questa
     PR: senza un account Apple non si può provare, e i minuti macOS su un
     repository privato costano 10× quelli Linux. Si scrive appena c'è
     l'account.
4. **TestFlight interno** (fino a 100 persone del team App Store Connect,
   nessuna revisione). Per l'esterno: gruppo, «Cosa provare», email per il
   feedback, URL della privacy, e revisione beta di Apple.

Nota: in Info.plist l'app chiede microfono, fotocamera (QR) e rete locale,
con `UIBackgroundModes` `audio`. Apple accetta l'audio in background solo
se l'app registra davvero in background: va detto nelle note per la
revisione.

## Testi per gli store (italiano)

### Google Play

- **Nome** (max 30): `BrainiacPlus`
- **Descrizione breve** (max 80):
  `Il telecomando del tuo BrainiacPlus: parla, scrivi e manda file al tuo PC.`
- **Descrizione completa**:

> BrainiacPlus per Android porta in tasca l'assistente che gira sul tuo
> computer Linux. Il cervello resta lì, sulla tua GPU: il telefono è la
> sua voce e il suo telecomando.
>
> • **Parla dal divano**: il telefono fa da microfono, il computer
> trascrive, capisce e risponde. Anche con lo schermo spento.
> • **Le tue chat e i tuoi progetti**: leggi le conversazioni del PC,
> scrivi all'assistente, apri una nuova chat in un progetto.
> • **Manda file al PC**: foto, video e documenti finiscono nella cartella
> del progetto, anche se la connessione cade a metà.
> • **Crea un progetto creativo** dal telefono, con le sue cartelle pronte.
> • **Condividi → BrainiacPlus**: un link o un appunto vanno dritti al PC.
>
> **Privato per costruzione.** L'app parla solo col tuo computer, sulla
> rete di casa o sulla tua tailnet, con un collegamento cifrato e il
> certificato verificato dal QR. Nessun account, nessun server nostro,
> nessuna pubblicità, nessun tracciamento.
>
> **Serve BrainiacPlus per Linux** sul tuo computer: il collegamento si fa
> inquadrando il QR che mostra.
>
> Versione beta: segnalaci cosa non va.

- **Categoria**: Produttività · **Tag**: assistente, produttività
- **Email di contatto**: quella pubblica del progetto (da scegliere: non
  l'email personale).
- **Sito**: `https://cm999club.vercel.app`

### TestFlight (BrainiacPlus per iPhone)

- **Descrizione della beta**:
  > BrainiacPlus per iPhone è la porta d'ingresso al tuo computer: parli al
  > telefono, il tuo computer ascolta e risponde. Tutto resta sulla rete di
  > casa, cifrato.
- **Cosa provare**:
  > Collega l'iPhone inquadrando il QR in BrainiacPlus sul computer
  > (Dispositivi → Collega un telefono). Prova a parlare con l'app aperta e
  > con lo schermo bloccato, e dicci se la risposta arriva e se il
  > collegamento si riprende dopo un cambio di rete.
- **Note per la revisione**: come «Accesso all'app» di Play, più: «L'audio
  in background serve a continuare a registrare a schermo bloccato dopo
  che la persona ha premuto Parla».

## Sicurezza dei dati (Play) e Privacy (Apple)

Lettura proposta, **da confermare dalla persona** (le risposte sono sue
legalmente):

- **Nessun dato raccolto né condiviso** dallo sviluppatore. Voce, testo
  della chat, file e foto vanno solo dal telefono al computer della
  persona, che lei controlla; non passano da server nostri né di terzi.
  L'app non ha analytics, crash reporting né pubblicità (in `pubspec.yaml`
  `supabase_flutter` c'è ma nessun codice in `lib/` lo importa).
- **Dati cifrati in transito**: sì (TLS con certificato verificato).
- **Eliminazione dei dati**: nessun account; disinstallare l'app cancella
  token e collegamenti dal telefono, e il computer può revocare il
  dispositivo dal pannello «Dispositivi».
- Apple, «App Privacy»: «Data Not Collected».

Se in futuro arrivano crash report o un servizio cloud, queste risposte
vanno rifatte prima della release.

## Informativa sulla privacy

Play la vuole per forza (l'app chiede microfono e fotocamera), Apple per il
TestFlight esterno. L'URL naturale è `https://cm999club.vercel.app/privacy`,
ma nel repository del sito la pagina è ancora vuota: aspetta il testo
originale (`src/content/legal/index.tsx`, `body: null`). Paragrafo da
aggiungere per le app mobili:

> **App per telefono (BrainiacPlus per Android e per iPhone).**
> Le app usano il microfono, la fotocamera (solo per leggere il QR di
> collegamento, nessuna immagine salvata) e i file che scegli di inviare.
> Questi dati vanno soltanto al computer su cui hai installato
> BrainiacPlus, attraverso la tua rete, con un collegamento cifrato.
> cm.999club non li riceve, non li conserva e non li condivide. Le app non
> usano pubblicità, analytics né tracciamento. Sul telefono restano solo il
> collegamento al tuo computer e i file in attesa di invio; per cancellarli
> basta disinstallare l'app o revocare il dispositivo dal computer.

## Piano degli screenshot

| Store | Cosa serve | Misure |
|---|---|---|
| Play | icona | 512×512 PNG |
| Play | grafica in evidenza | 1024×500 |
| Play | screenshot telefono | 2-8, lato tra 320 e 3840 px, 9:16 consigliato (1080×1920) |
| App Store | screenshot iPhone 6,9" (solo per la pubblicazione, non per TestFlight) | 1320×2868 |

Schermate da catturare (telefono collegato a un PC vero, con dati finti):

1. Voce: il pulsante Parla mentre ascolta, con la risposta sotto.
2. Chat del PC aperta dal telefono, con una risposta dell'assistente.
3. Elenco progetti.
4. Invio di un file in corso (barra e «riprende da dove era»).
5. Collegamento: schermata del QR / dispositivo collegato.
6. (facoltativa) Selettore PC/telefono.

Stile: sfondo «Neon cosmico» con le card in vetro, come la campagna; una
riga di testo per schermata («Parla dal divano», «Le tue chat, in tasca»…).
Niente nomi o profili di persone vere.

## Cosa resta a te

1. Aprire l'account **Google Play Console** (25 $) e completare la
   verifica dell'identità.
2. Creare la **chiave di caricamento** Android e `android/key.properties`
   sul PC (comando sopra), e salvarne una copia sicura.
4. Costruire l'AAB con lo script e caricarlo nel **test interno**.
5. Trovare **12 tester** per il test chiuso di 14 giorni (se vuoi la
   produzione / beta aperta su Play).
6. Confermare le risposte di **Sicurezza dei dati** e pubblicare la pagina
   **/privacy** del sito.
7. Girare il **video** del servizio microfono (e la demo per i revisori).
8. Per l'iPhone: provare `xtool dev`, poi **Apple Developer Program**
   (99 €/anno) e una via per la build macOS.
