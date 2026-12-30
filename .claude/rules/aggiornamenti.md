---
paths:
  - "lib/core/app_update/**"
  - "lib/core/providers/app_update_provider.dart"
  - "lib/core/window/close_app_dialog.dart"
  - "lib/core/widgets/main_news_card.dart"
  - "lib/features/settings/widgets/system/updates_section.dart"
  - "lib/features/phone/update/**"
  - "android/tester/**"
  - "macos/Runner/Release.entitlements"
  - "tool/packaging/**"
  - ".github/workflows/beta-release.yml"
---

# Aggiornamenti dell'app

Come l'app scopre una versione nuova, la installa e si riavvia, e come si
prepara una release. Codice in `lib/core/app_update/` (Dart puro, IO in
`io/`), pacchetti in `tool/packaging/`.

## Da non rompere

- I nomi dei file di una release sono **fissi**: `brainiac-plus_amd64.deb`,
  `brainiac-plus-linux-x64.tar.gz`, `brainiac-plus-android-arm64.apk`,
  `brainiac-plus-windows-x64-setup.exe` e
  `SHA256SUMS`, che elenca proprio quei nomi. Con un altro nome l'aggiornamento dall'app non parte.
- Una release segnata «pre-release» non compare in `releases/latest`: chi sta
  su Stabile non la vede.
- L'app non scarica niente da sola: parte solo da un clic, e il file si
  controlla con `SHA256SUMS` prima di installarlo.
- Nessun dato della macchina esce, su nessuno dei due canali.
- Una pull request unita è codice, non un pacchetto: l'app dice che c'è e offre
  la Beta, mai un «Aggiorna» che non potrebbe mantenere.
- Tornare a Stabile non reinstalla mai una versione più vecchia.
- Le beta le pubblica **solo** il workflow `beta-release` del repository
  pubblico, sempre come pre-release. Nel privato parte solo a mano e non
  pubblica niente.
- Nel `.deb` il trattino della versione beta diventa `~`, o apt crederebbe la
  beta più nuova della stabile.

## I due canali (`UpdateChannel`, scelta dell'utente del 2026-12-21)

| Canale | Da dove legge | Da sapere |
|---|---|---|
| **Stabile**, di serie | il rimando di `releases/latest`, senza API | non vede le pre-release |
| **Beta**, solo per chi la sceglie | l'elenco delle release dall'API anonima di GitHub | una stabile più nuova vince sulla beta; se l'elenco non risponde lo dice, senza ripiegare sull'altro canale |

- Si sceglie in Impostazioni → Sistema → «AGGIORNAMENTI»
  (`updates_section.dart`).
- Una beta nasce a ogni merge sul main del repository pubblico, salvo quelli di
  soli documenti: tag
  `vX.Y.Z-beta.N` (numero da `tool/packaging/beta_version.sh`), restano le
  ultime cinque. La versione entra nell'app con `--build-name`.

## Preparare una release stabile

Solo su richiesta scritta dell'utente.

1. Alza `version:` nel pubspec e i due ripieghi in
   `lib/core/config/app_version.dart`, scrivi le note in `docs/releases/`
   (un file per versione, «vX.Y.Z.md»), unisci.
2. Avvia a mano `beta-release` sul main con `stable`: costruisce, firma e lascia
   una **bozza** con le note. Si ferma se la versione non è nuova, se mancano le
   note o uno dei file che il sito e il README scaricano.
3. Prova i file della bozza, poi pubblicala come release normale, non
   «pre-release»: il tag nasce lì.

## Come funziona

- Su Linux controlla 20 secondi dopo l'avvio, poi quando la risposta ha più di
  un'ora (letta sull'orologio ogni 10 minuti: i timer si fermano col computer
  che dorme), e **ogni volta che si apre il dialogo di chiusura** se ha più di 3
  minuti. Scelta dell'utente del 2026-12-22: coi controlli ogni 6 ore una
  versione appena uscita non si vedeva.
- Dopo la release chiede cosa ha il **main** in più (`main_news.dart`, confronto
  dell'API anonima, 60 richieste l'ora): si conta dalla release offerta o, senza
  offerta, dal commit della build (`BRAINIAC_COMMIT`, dato da
  `build-in-docker.sh` e `beta-release`), e se GitHub non lo conosce dal tag
  della versione. I soli documenti non contano, come nel workflow.
- La card delle novità (`main_news_card.dart`) sta nel dialogo e in
  Impostazioni; «Passa alla Beta» cambia canale e ricontrolla subito.
- «Aggiorna e riavvia» sta nel dialogo di chiusura (`CloseChoice.update`,
  `core/window/close_app_dialog.dart`).
- Come si installa lo dice il percorso dell'eseguibile:

| Percorso | Tipo | Installazione |
|---|---|---|
| `/opt/brainiac-plus` | deb | `pkexec apt-get install` |
| `~/.local/opt/brainiac_plus` | tar.gz | l'`install.sh` del pacchetto nuovo, senza root |
| altro | a mano | apre la pagina della release |

- I file scaricati stanno in `~/.brainiac/updates/<tag>/` e si tolgono alla
  fine.

## Sistemi

- **Linux**: l'app si aggiorna da sola (`.deb` e `.tar.gz`).
- **macOS**: firmata e controllata da Apple (sezione sotto). Si controlla dal
  pulsante e si scarica dalla pagina della release.
- **Windows**: installer e zip, non firmati (sezione sotto). Come sul Mac, si
  scarica dalla pagina della release.
- **Android**: due build della stessa app (sezione sotto).
- **iPhone e iPad** passano da TestFlight e dall'App Store.

## APK dei tester (scelta dell'utente, 2026-12-27)

- **Due varianti.** Quella per i tester si aggiorna dalle beta di GitHub;
  quella per Google Play no, perché Play vieta alle app di aggiornarsi da sé. Le
  separano la define `BRAINIAC_ANDROID_TESTER` (`kAndroidTesterBuild`) e il
  manifesto `android/tester/AndroidManifest.xml` col permesso d'installare, che
  `build_tester_apk.sh` mette in `app/src/release/` solo per la durata della
  build. Quel permesso non entra mai in `android/app/src/`
  (`tester_apk_guard_test.dart`).
- **Una chiave sola** (`setup_tester_key.sh`, la lancia l'utente): sta
  nell'ambiente GitHub `android-tester`, leggibile solo dal `main`. Non è quella
  di Play. Cambiarla obbliga ogni tester a disinstallare e ricollegare il
  telefono. Senza chiave la beta esce senza APK.
- Il `versionCode` viene dalla versione (`version_code.sh`): la stabile sta
  sopra le sue beta. Android rifiuta un numero che non cresce.
- Sul telefono (`lib/features/phone/update/`) si guarda sempre il canale Beta;
  la card della Home c'è anche senza computer collegato, perché una versione
  vecchia può non collegarsi. Si scarica solo col tocco su «Aggiorna».
- `android_update.dart` controlla l'impronta di `SHA256SUMS`, poi
  `AppUpdateInstaller.kt` controlla id, firma e `versionCode` prima di passare
  l'APK al sistema. Da Android 12 di solito non serve un'altra conferma; se il
  telefono la vuole, si apre la sua finestra.
- Android chiude l'app per aggiornarla e non la riapre: resta una notifica
  (`AppUpdatedReceiver.kt`).
- Solo arm64.

## App per Mac firmata (scelta dell'utente, 2026-12-28)

- **Fuori dal Mac App Store**, col certificato «Developer ID» e il controllo di
  Apple (notarizzazione): si apre con un doppio clic. Lo Store chiede la
  sandbox, che toglierebbe progetti, terminale e motori locali.
- `beta-release` firma con `tool/packaging/macos/sign_and_notarize.sh` e
  pubblica `brainiac-plus-macos.zip`. Senza certificato, o fuori dal `main`, il
  file si chiama `brainiac-plus-macos-unsigned.zip`: il nome dice sempre la
  verità. Se Apple rifiuta, quella beta esce senza Mac.
- Il certificato sta nell'ambiente GitHub `mac-signing`, leggibile solo dal
  `main`; lo manda l'utente con `setup_signing_key.sh`. Lo può creare solo il
  titolare dell'account dal sito di Apple: con una chiave API risponde 403.
  Scaduto o cambiato, le app già firmate continuano ad aprirsi.
- L'app firmata gira col «hardened runtime». Un permesso nuovo (fotocamera,
  altri programmi da comandare) vuole la sua riga in
  `macos/Runner/Release.entitlements` e la frase in `Info.plist`, o sul Mac
  firmato non funziona e su quello non firmato sì. Le librerie da caricare
  devono stare nel pacchetto, firmate con lui.
- La prima stabile firmata è la 2.3.0. I nomi dei file che il sito scarica
  stanno in `src/content/brainiacplus.ts` del suo repository.

## Installer di Windows (scelta dell'utente, 2026-12-30)

- **Un `.exe` solo con tutto ciò che serve per aprirsi**: nessuno deve
  installare a mano Visual C++. `tool/packaging/windows/`: `brainiac-plus.iss`
  (Inno Setup), `build_setup.ps1`, `try_setup.ps1`.
- Il runtime C++ di Microsoft sta nella cartella dell'app, zip compreso
  (`windows/CMakeLists.txt`), così non chiede l'amministratore. Non si aggiorna
  da sé: lo rinnova ogni release.
- WebView2 (le pagine web dentro l'app) lo mette l'installer solo se manca,
  scaricandolo da Microsoft; se non riesce lo dice e l'app si apre lo stesso.
- I programmi facoltativi (Git, Docker, Ollama…) non stanno nell'installer: li
  propongono il primo avvio e la pagina «Dipendenze», che valgono su ogni
  sistema.
- Si installa per la sola persona in `%LOCALAPPDATA%\Programs\BrainiacPlus`;
  quello nuovo si installa sopra. L'`AppId` non cambia mai. Toglierlo non
  tocca `~/.brainiac` né i progetti.
- `try_setup.ps1` lo prova a ogni build (installa, apre, aspetta 90 secondi
  sulla plancia col Core, aggiorna, toglie) e lascia le schermate; toglie WebView2 dalla macchina, quindi gira solo su
  GitHub.
- Senza firma SmartScreen avvisa: un installer non cambia questo.

## Prove

- `test/macos/signed_app_guard_test.dart`.
- `test/windows/setup_package_test.dart`.
- `test/core/app_update/`, `test/features/phone/update/`,
  `test/android/tester_apk_guard_test.dart`.

## Perché

- `docs/superpowers/specs/2026-12-21-beta-channel-design.md`.
- `docs/superpowers/specs/2026-12-22-main-news-design.md`.
- `docs/superpowers/specs/2026-12-27-android-tester-updates-design.md`.
- `docs/superpowers/specs/2026-12-28-mac-signing-design.md`.
