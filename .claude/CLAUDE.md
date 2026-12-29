# BrainiacPlus

App Flutter desktop per Linux, macOS e Windows (Linux è il sistema di
riferimento) e per Android, un'app SwiftUI per iPhone, un gateway Go
(`gateway/`) al bordo; cuore Dart e AI locale. È l'assistente personale
dell'utente, con un agente AI che **esegue** task. Vision:
[`.github/agents/AI_VISION.md`](../.github/agents/AI_VISION.md).

Questo file si carica in ogni sessione: tiene solo ciò che vale **ovunque**.
Le regole di un'area stanno in `.claude/rules/<area>.md` e Claude Code le
carica da solo quando legge un file di quell'area (elenco in «Mappa»). Con un
altro strumento, o prima di **creare** file in un'area, apri la sua regola a
mano.

## Prima di cominciare

1. Trova l'area in «Mappa» e leggi la sua regola.
2. Se la cartella ha una guida (`README.md` che comincia con `# Guida:`)
   parti da lì: dice cosa fa ogni file. Tutti i documenti: `docs/MAPPA.md`.
3. Per domande sul codice, se c'è graphify: `graphify query|path|explain`
   prima di grep (grafo in `graphify-out/`, hook git e PreToolUse).
4. Il perché di una scelta sta nella spec citata dalla regola; se spec e
   codice non coincidono, vale il codice.

## Ogni sistema, ogni modifica

Regola fondamentale dell'utente (2026-12-21): ogni modifica all'app si
verifica **subito** anche sugli altri sistemi, non solo su Linux.

- Controlla come si comporta su Linux, macOS e Windows, e su Android e iPhone
  quando tocca le app del telefono. Percorsi, comandi di sistema, permessi,
  servizi e scorciatoie sono i punti che cambiano.
- Dove serve, prevedi la variante per sistema (`lib/core/platform/`); una
  funzione solo di un sistema si nasconde altrove o dice perché non c'è.
- Prove sui sistemi veri: `test/macos/` e `test/windows/`, eseguite dai
  workflow `macos-build` e `windows-build`; per iPhone `ios-build`.
- Nel resoconto e nella PR scrivi, sistema per sistema, cosa è stato
  verificato e cosa no. «Compila» non vuol dire «provato».

## Fatti non deducibili dal codice

- **AI solo sul loopback**, per scelta di sicurezza deliberata dell'utente:
  non è un bug da sistemare. Unica eccezione i motori cloud con chiave API,
  accesi per singolo progetto (`rules/motori-cloud.md`).
- **La GPU regge una inferenza per volta**: gli agenti in background girano su
  una coda seriale, non parallelizzarli. Una generazione di immagini o video
  si prende la scheda da sola (`rules/immagini.md`).
- **Porte**, tutte sul loopback salvo la 9465 e la 9468: 11434 Ollama · 8000 DS4 ·
  8081 Qwen (llama.cpp) · 8017 Rizzo Flow · 8888 SearXNG · 8899 Lophius ·
  9465 telefoni (TLS) · 9466 gateway · 9467 callback di Google · 2790 WhatsApp ·
  5678 n8n · 9468 risposte agli Echo (`rules/connessioni.md`).
  La 8080 è del container Docker `llamacpp` della workstation dell'utente (per
  liberare GPU e porta, `sudo docker stop llamacpp`).
- **Material**: i widget vengono da `package:material_ui/material_ui.dart`,
  **mai** da `package:flutter/material.dart` (`rules/flutter-ui.md`).
- **Testi della UI**: `context.l10n.<chiave>`, con ogni chiave in tutte e
  cinque le lingue (`rules/lingue.md`).
- **Logo del modello** ovunque compare un modello: `ModelMark`, o `EngineMark`
  dove c'è solo il motore (`rules/motori-ai.md`).
- **Ogni git lanciato dall'app** passa da SafeGit, mai
  `Process.run('git', …)` (`rules/github.md`).
- **Ogni testo che esce dal cuore** passa da un filtro di
  `outgoing_scrub.dart`; ogni scrittura in `<progetto>/.brainiac/` passa da
  `writeBookkeepingFile` o controlla i link da sé
  (`rules/segreti-in-uscita.md`).
- Le approvazioni non si danno mai a voce, e il motore decisioni può solo
  aggiungere cautela, mai sbloccare un blocco.

## Sicurezza e file locked

Modifica **solo su richiesta esplicita dell'utente**: `lib/main.dart`,
`go_backend/.env`, `android/app/build.gradle.kts`.

`pubspec.yaml` — dipendenze (deciso dall'utente il 2026-09-30):
- **Si possono aggiungere senza chiedere** pacchetti con publisher verificato
  `dart.dev` / `flutter.dev` / `google.dev`, oppure molto usati e mantenuti
  (pub.dev: publisher verificato, aggiornato negli ultimi 12 mesi, licenza
  permissiva BSD/MIT/Apache). Una dipendenza per PR, nel messaggio di commit
  il **perché** e la **licenza**, gate verdi.
- **Chiedi prima** per tutto il resto: pacchetti senza publisher verificato,
  plugin nativi che toccano permessi o `android/`, licenze copyleft, cambi di
  versione di Flutter/SDK, upgrade maggiori, e qualunque rimozione.
- Motivo: l'app esegue comandi, legge file e apre il microfono — ogni
  pacchetto è codice di terzi dentro quel perimetro.

Dipendenze Go (`gateway/go.mod`): senza chiedere solo `golang.org/x/*` e
l'SDK MCP ufficiale con le sue dipendenze (go-cmp, jsonschema-go,
segmentio/encoding, uritemplate, golang-jwt); ogni altra si chiede. Una
dipendenza per commit, nel messaggio il **perché** e la **licenza**.

Mai toccare senza chiedere: segreti e credenziali (`.env*`, `*.key`, `*.pem`,
`key.properties`), artefatti di build, config di firma/store (`android/app/`,
`ios/`), file di sistema fuori dal repo. Niente comandi distruttivi (`rm -rf`,
`git push --force`, drop di DB) senza approvazione.

## Gate di qualità

Prima di dire «fatto», tutto verde:

```bash
dart format lib test && flutter analyze && flutter test    # Flutter
gateway/gate.sh                                            # Go: gofmt, vet, test -race, govulncheck
dart run tool/docs_map.dart                                # se hai toccato un .md, una regola o una cartella con guida
```

- Sul repository pubblico il workflow `checks` li ripete a ogni PR (suite
  intera e `gateway/gate.sh`, su Linux); la copia privata non lancia nulla da
  sola: lì il gate è in locale.
- Coverage: codice critico (auth, JWT, OAuth social, pagamenti) **≥ 90%**,
  resto ≥ 80%, prototipi esenti ma dichiarati tali.
- Per output non-codice il gate è aprire e verificare il file prodotto. Mai
  marcare un task completato con test rossi o lavoro parziale.

## Comandi

```bash
flutter run -d linux        # dev loop (hot reload); -d macos o -d windows sugli altri
flutter run -d linux --flavor dev   # come sopra, in build/linux/x64/dev/: non tocca il bundle né l'icona del dock
```

## Convenzioni

- **Commit semantici in inglese** (`feat:` `fix:` `docs:` `chore:` `style:`
  `test:` `perf:`), messaggio = cosa + perché. Branch per feature,
  `merge --no-ff` su `main`. **Niente push senza ok esplicito.**
- Spec e piani in `docs/superpowers/{specs,plans}/AAAA-MM-GG-<topic>[-design].md`.
- **Riverpod** per lo stato, `ConsumerWidget`. UI col design system di
  `lib/core/theme/`: `GlassCard`/`BlurContainer` (`glassmorphism.dart`) +
  `AppIcons` (Lucide).
- **Micro-change**: una responsabilità per PR, niente refactor opportunistici.
  Lavoro extra scoperto in corsa → segnalalo, non farlo di nascosto.
- Ambiguità che cambia il lavoro, file locked, trade-off rilevanti, o
  un'istruzione di questo file che contraddice la richiesta → **chiedi prima**
  (`AskUserQuestion`).
- Niente `print`/`debugPrint` in produzione; niente segreti hardcoded; nuove
  dipendenze motivate esplicitamente.
- **Licenza** Apache 2.0; il titolare è l'utente, personalmente.
- **Queste istruzioni**: una regola nuova va nel file della sua area, una
  frase per punto, col perché e la data se è una scelta dell'utente; qui solo
  se vale ovunque (sotto le 200 righe, lo controlla `tool/docs_map.dart`).
  Una regola superata si corregge o si toglie, non se ne aggiunge una accanto.
  I titoli delle sezioni sono citati da altri file: non rinominarli.

## Debito noto

Chiedi prima di sistemare. Aperti:

- Dipendenze senza importatori in lib, da togliere solo con l'ok dell'utente:
  `fl_chart`, `font_awesome_flutter`, `flutter_secure_storage` (plugin nativo,
  ancora linkato nel runner Linux), `xterm`, `flutter_speed_dial`,
  `glassmorphism_ui`, `supabase_flutter`.
- `instagram_cli_service.dart` serve solo a `tool/instagram_cli_runner.dart`.
- Token vecchi: possibili voci nel portachiavi di sistema (prima di maggio) e
  nell'Auto Backup di Android (`android/app` è locked).
- Automazioni: il vecchio «Connect X» è codice morto (`rules/automazioni.md`).

## Mappa

`lib/features/<dominio>/` — activity, ai_assistant, automation, companion,
connections, craft_apps, dashboard, devices, file_manager, onboarding,
packages, phone, settings, terminal, voice, workspace3d (se aggiungi un
dominio, aggiorna questa riga). `lib/core/` è condiviso: servizi, tema, db,
network, providers. `test/` specchia solo `lib/`; indice di `docs/`:
`docs/README.md`. Domain agent e «reparti»: `.github/agents/` (`README.md`).

| Area | Regola in `.claude/rules/` | Dove, in breve |
|---|---|---|
| **AI assistant** (agente, coda, thread, artefatti, skill) | `ai-assistant.md` | `lib/features/ai_assistant/` |
| **Approfondisci**, ricerca web | `ricerca.md` | `ai_assistant/research/` |
| **App ArtCraft** | `craft-apps.md` | `lib/features/craft_apps/` |
| **Motori AI locali**, velocità, loghi | `motori-ai.md` | `lib/core/services/`, Impostazioni → Motore |
| **Parametri del modello** | `parametri-modello.md` | `lib/core/model_params/` |
| **Motori cloud** | `motori-cloud.md` | `lib/core/services/cloud/` |
| **Consumi e risparmio** | `consumi.md` | `lib/features/ai_assistant/usage/` |
| **Immagini**, una generazione per volta, ComfyUI | `immagini.md` | `lib/core/{model_catalog,image_engine}/` |
| **Immagini dal web** nei progetti | `immagini-web.md` | `lib/core/web_images/` |
| **Heretic** | `heretic.md` | `lib/core/heretic/` |
| **Lophius** | `lophius.md` | `lib/core/lophius/` |
| **Voce ovunque** | `voce.md` | `lib/features/voice/` |
| **Automazioni** | `automazioni.md` | `lib/features/automation/` |
| **Browser** e finestra web | `browser.md` | `lib/core/{browser,webview}/` |
| **Git, GitHub, GitLab**, SafeGit, variabili su GitHub | `github.md` | `lib/core/git_hosts/`, `lib/core/services/{git,github,env_vault}/` |
| **Cronologia del progetto** | `cronologia.md` | `lib/core/git_history/` |
| **Nuovo progetto** | `nuovo-progetto.md` | `lib/core/project_recipes/` |
| **Kit del progetto** | `kit-progetto.md` | `lib/core/{brand_hub,services/brand_apply}/` |
| **Database del progetto** (Supabase) | `database.md` | `lib/core/supabase/`, `lib/features/dashboard/database/` |
| **Plancia a widget**, pagine della macchina | `plancia.md` | `lib/features/dashboard/{board,machine}/` |
| **Console dei progetti**, pacchetti e SDK | `console.md` | `lib/features/dashboard/console/` |
| **Grafi** | `grafi.md` | `lib/core/graph/` |
| **Connessioni**: WhatsApp, n8n, SEO, servizi locali, strumenti esterni, Google, Echo, Instagram, 3D | `connessioni.md` | `lib/features/connections/` |
| **Telefoni** e fuori casa | `telefoni.md` | `lib/features/{devices,phone}/`, `mobile/`, `relay/` |
| **Workspace V.3D** | `workspace3d.md` | `lib/features/workspace3d/` |
| **Finestra**, barra dell'app (Isola e Binario), centro di controllo, estensione GNOME | `finestra-e-desktop.md` | `lib/core/{window,widgets/bar}/`, `linux/runner/` |
| **Core sullo schermo e mani** | `core-sullo-schermo.md` | `lib/features/companion/`, `linux/hands/` |
| **Gateway** (Go, MCP, client collegati) | `gateway.md` | `gateway/`, `lib/core/gateway/` |
| **Sandbox dei comandi** (`run`) | `run-sandbox.md` | `run_sandbox.dart` |
| **Segreti e testo in uscita** | `segreti-in-uscita.md` | `outgoing_scrub.dart`, `bookkeeping_io.dart` |
| **Aggiornamenti dell'app** e nomi dei file di release | `aggiornamenti.md` | `lib/core/app_update/`, `tool/packaging/` |
| **Lingue** | `lingue.md` | `lib/l10n/` |
| **Flutter 3.50 e Material** | `flutter-ui.md` | `pubspec.yaml`, `lib/core/{theme,widgets}/` |
