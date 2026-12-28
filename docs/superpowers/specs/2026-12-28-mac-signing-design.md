# App per Mac firmata e controllata da Apple

Richiesta dell'utente (2026-12-28): l'app per Mac si apre con un doppio clic,
senza passare da «Privacy e sicurezza». Prima il pacchetto non era firmato e
macOS lo fermava alla prima apertura.

## Scelte

| Tema | Scelta | Perché |
|---|---|---|
| Dove si distribuisce | fuori dal Mac App Store, col certificato «Developer ID» | lo Store chiede la sandbox, che toglierebbe progetti, terminale e motori locali |
| Chi crea il certificato | il titolare dell'account, dal sito di Apple | con una chiave API Apple risponde 403, «only the Account Holder» |
| Dove sta | ambiente GitHub `mac-signing`, solo per il `main` | un ramo o un fork non lo legge; è lo stesso schema della chiave dei tester Android |
| Chi firma | `codesign` e `notarytool` sul Mac di GitHub (`sign_and_notarize.sh`) | sono gli strumenti di Apple, e il pacchetto si costruisce già lì |
| Se Apple dice no | quella beta esce senza Mac | un pacchetto firmato e non controllato sarebbe fermato lo stesso |
| Nome del file | `brainiac-plus-macos.zip`; senza certificato resta `…-unsigned.zip` | il nome dice sempre la verità |

## Che cosa cambia per l'app

La notarizzazione vuole il «hardened runtime»: macOS nega ciò che l'app non
dichiara. Oggi servono due permessi:

- `device.audio-input`: ⌘M, che registra con ffmpeg;
- `automation.apple-events`: il Cestino dal Finder, prima di macOS 15.

Nessun permesso `security.cs.*`: Dart compilato non ne ha bisogno, e le
librerie del pacchetto sono firmate con lui.

## Limiti

- La prima apertura mostra ancora la domanda di macOS «è stata scaricata da
  Internet, vuoi aprirla?». Quella resta per ogni app presa fuori dallo Store.
- Il controllo di solito dura meno di un'ora, dice Apple; il primo, il
  2026-12-28, fra 15 e 35 minuti. Lo script aspetta 45 minuti: oltre, quella
  beta esce senza Mac.
- Il certificato scade: le app già firmate continuano ad aprirsi, per quelle
  nuove se ne crea un altro e si rilancia `setup_signing_key.sh`.
- Windows resta non firmato.

## Da sapere se si firma da Linux

`rcodesign` 0.29 con un `.p12` che contiene anche l'intermedio di Apple firma
con quello, esce con 0 e produce una firma non valida: chiave e certificato
vanno passati da soli, e ogni binario va riletto con `rcodesign verify`.

## Fonti (lette il 2026-12-28)

- <https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution.md>
- <https://developer.apple.com/documentation/security/hardened-runtime.md>
- <https://developer.apple.com/help/account/certificates/create-developer-id-certificates/>
