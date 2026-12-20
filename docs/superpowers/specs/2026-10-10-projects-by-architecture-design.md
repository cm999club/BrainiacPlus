<!-- Data: 2026-10-10 · Estende 2026-10-09-new-project-v2-design.md, non lo sostituisce. Richiesta dell'utente: «migliora la gestione di un progetto, il flusso di creazione e lo sviluppo in base al tipo di architettura: Next.js, Flutter, Java, Spring Boot, qualsiasi altro». -->

# Progetti per architettura

## Il problema, misurato

La v2 ha dato ai progetti **nuovi** una ricetta e un manifest
(`.brainiac/project.json`) che dicono come si avviano, si testano e si
verificano. I progetti **esistenti** — tutti quelli dell'utente oggi — non
hanno un manifest e ricadono su `commandsForKind`, che conosce il
linguaggio ma non l'architettura:

| Progetto | Cosa fa «Avvia» oggi | Cosa servirebbe |
|---|---|---|
| Vite (brainiac-keynote) | `npm start` — lo script non esiste, esce con errore | `npm run dev -- --host 127.0.0.1 --port P` |
| Next.js | `npm start` — serve una build che non c'è | `npm run dev -- -H 127.0.0.1 -p P` |
| pnpm / yarn / bun | `npm install && npm start` — gestore sbagliato | il gestore del lockfile |
| Spring Boot (Gradle) | `./gradlew run` — task inesistente | `./gradlew bootRun --args=…` |
| Spring Boot (Maven) | `mvn exec:java` — senza mainClass fallisce | `./mvnw spring-boot:run …` |
| Qualsiasi Java | `java` non è nel PATH: «command not found» | il JDK di Android Studio come `JAVA_HOME` |
| Django / Flask / FastAPI | `python3 main.py` o niente | `manage.py runserver`, `flask run`, `fastapi dev` |
| Sito statico | porta fissa 8788 per tutti | una porta propria |

E un server avviato si apre nel browser solo dalla card «Primi passi»:
chiusa quella, l'indirizzo non compare più da nessuna parte.

Nel catalogo mancano Next.js e Spring Boot, i due stack che l'utente nomina.

## Le parti

1. **`detectStack(path)`** — `lib/core/services/stack_detector.dart`. Pura
   sul nucleo (elenco file + contenuti letti), come `detectKindFromListing`.
   Restituisce uno `DetectedStack`: id (`node.next`, `java.spring-maven`…),
   etichetta italiana, kind, `RunShape`, se serve una porta, percorso da
   aprire, e i comandi `run/build/test/verify/clean` come template con
   `{port}`. Il gestore dei pacchetti viene dal lockfile. `null` quando non
   riconosce niente di più del kind: allora vale `commandsForKind`.
2. **Comandi dei progetti esistenti** — l'ordine diventa manifest → stack
   rilevato → kind. Un server senza manifest riceve una porta da
   `PortAllocator` (5100–5199, mai 8080 che è del backend e del container
   llama.cpp). Ogni comando passa da `CommandGuard` come quelli del manifest.
3. **«Adotta il progetto»** — nella scheda del progetto, se c'è uno stack
   rilevato e nessun manifest: «Riconosciuto: Next.js · pnpm», i comandi
   che userà, e «Usa questi comandi» che scrive il manifest con una porta
   fissa. Da lì il progetto si comporta come uno creato dal wizard.
4. **Java senza installare niente** — `toolEnv()` aggiunge il `jbr` di
   Android Studio quando `java` non è nel PATH, e imposta `JAVA_HOME`.
   `ToolchainProbe` vede quindi `java`. Nessun `apt install`.
5. **Ricetta Spring Boot** — `api.spring-boot`: Spring Initializr
   (`start.spring.io`, versione di Boot fissata) scaricato con `curl`,
   estratto con `unzip`, Maven wrapper incluso. Web + Actuator + test.
   Porta su 127.0.0.1, apre `/actuator/health`, verifica `./mvnw -q test`.
6. **Ricetta Next.js** — nuovo tipo «Full-stack», `fullstack.next`:
   `create-next-app` con versione fissata, TypeScript, App Router, ESLint,
   senza git e senza telemetria. Verifica `npm run lint && npm run build`.
7. **«Apri nel browser» nella barra del progetto** — per ogni progetto a
   forma di server, manifest o stack rilevato, non solo in «Primi passi».

## Sicurezza

Come la v2: gli argv delle ricette non passano da una shell; `curl` e
`unzip` entrano nella tabella binario→strumento e nei `requires`. I comandi
rilevati sono template fissi scelti dal codice, mai testo letto dal
progetto: da `package.json` si legge solo **quali** script esistono, e il
comando eseguito è `<gestore> run <nome>` con il nome validato
(`^[a-zA-Z0-9:_-]+$`). Porte e indirizzi solo loopback.

8. **Le altre famiglie** — consegnate insieme, ciascuna con il suo tipo e
   una ricetta verificata da `tool/recipe_smoke.dart`: sito statico (con un
   controllo dei link) e Astro, C++ con CMake/Ninja/ctest, pacchetto Dart e
   Python, gioco Flutter + Flame, bot Telegram con bun + grammY, notebook
   marimo + polars.
9. **Contesto per l'agente** — `projectAssistantContext` termina con un
   blocco PROJECT STACK per i progetti non creati dal wizard: stack, sue
   convenzioni, gestore dei pacchetti, comandi.

## Fuori

Expo/React Native, Electron come ricetta, .NET, PHP, Ruby, Rust (i
toolchain non ci sono); l'estensione browser (wxt) della v2; monorepo; più
servizi per progetto (Postgres in compose).
