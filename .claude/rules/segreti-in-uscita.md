---
paths:
  - "lib/features/ai_assistant/services/{outgoing_scrub,gateway_secret_scrubber,cloud_key_scrubber,credential_file_guard,project_file_io,agent_tool_executor}.dart"
  - "lib/core/services/{bookkeeping_io,posix_fd,ollama_service}.dart"
  - "lib/features/ai_assistant/{vault,research}/**"
  - "lib/features/ai_assistant/mcp/**"
  - "lib/**/{mcp_scrub_level,mcp_binary_stamp}*.dart"
---

# Segreti e testo in uscita

Come l'app evita che un segreto arrivi al modello, a un file o a un programma
esterno, e come scrive in `.brainiac/` senza farsi ingannare da un link. Per i
comandi c'è `run-sandbox.md`.

## Da non rompere

- **Ogni testo che esce dal cuore passa da un filtro** di
  `outgoing_scrub.dart`. Un'uscita nuova ne chiama uno: scegli dalla tabella
  sotto.
- **Ogni scrittura in `<progetto>/.brainiac/`** passa da
  `writeBookkeepingFile` o ha un controllo dei link proprio (identità, kit del
  brand). Un test segnala i file nuovi che scrivono e nominano `.brainiac`.
- Gli strumenti dei file rifiutano le cartelle segrete anche attraverso i link e
  non scrivono mai nel `~/.brainiac` fisico.
- Le forme note si cercano in **tempo lineare**: niente regex che torna indietro
  (`known_forms_linear_test.dart`, 1 MiB per forma).

## Quale filtro

| Filtro | Nasconde | Si usa per |
|---|---|---|
| `scrubSecretValues` | i segreti veri: token del gateway, chiave age, forme note (`sk-…`, `AIza…`, `ghp_…`, `glpat-…`, `sbp_…`, `EAA…` di Meta, JWT, chiave privata PEM) e, con un progetto, i valori del suo `.env` che sembrano una chiave | testo della persona, prompt di sistema, regole e contesto del progetto, contesto della run, nota di ripresa, coda |
| `scrubOutgoing` | lo stesso, più le righe `NOME=valore` e i valori del `.env` da 8 caratteri | risultati degli strumenti, allegati, risposte e risorse MCP (titoli delle chat compresi), ciò che una run registra o esporta, ricerca (anche la query di riserva), NotebookLM, export Obsidian |

- `OllamaService` ne esegue uno ultimo su ogni messaggio prima dell'invio, ponte
  cloud compreso.
- Il fronte Go oscura `bpgw_`, i token di GitHub e GitLab, `AGE-SECRET-KEY` e
  le chiavi PEM in risultati, risorse ed errori.

## Cartelle segrete di `~/.brainiac`

| Controllo | Cartelle |
|---|---|
| `isGatewaySecretPath` | `gateway`, `social`, `github`, `git_hosts`, `mcp_oauth`, `whatsapp`, `n8n`, `google`, `echo`, `expenses` |
| `isEnvVaultPath` | `env_vault` |
| `isDeviceLinkPath` | `device_link` |

- L'ingresso è uno, `appSecretRefusal`, sul percorso fisico: vale anche con un
  `~/.brainiac` spostato.
- **Una cartella nuova** va in uno di questi controlli, in
  `RunSandbox.tokenFolderNames` e, se ha un valore da nascondere, fra quelli
  noti degli scrubber.
- I lettori del progetto e gli allegati (regole, descrizione, memoria, piano,
  skill, immagini, `project_context` e `read_memory`) rifiutano **qualunque**
  percorso dentro `~/.brainiac` (`isOffLimitsToReaders`), e così le scritture di
  servizio.

## Scrivere in `.brainiac/` (`core/services/bookkeeping_io.dart`)

- Mai attraverso un link: né il file, né la sua cartella, né quelle sopra fino a
  `.brainiac` compreso (`agents/`, `skills/`, `proposals/`), rifiutate prima di
  creare cartelle.
- Poi il realpath dev'essere quello del progetto seguito da `.brainiac/…`, con
  un descrittore solo per file (`posix_fd.dart`).

## Export Obsidian

- Gira in un isolate che parte con `$HOME` di default: `exportVault` gli passa
  la home dell'app (`appHomeDir`) e la imposta **per prima cosa**. Il `.env`
  si legge da `<progetto>/.env`, senza la home.
- Gli estratti nascondono i token portati dalla richiesta
  (`VaultInput.knownSecrets`), senza rileggere i file.

## Il binario `build/brainiac-mcp`

- È una fotografia: può avere filtri vecchi. Porta nei suoi byte `brainiac-mcp
  scrub=N` (`mcp_scrub_level.dart`); «Connessioni» lo cerca **senza
  eseguirlo** e, se manca o è più basso, chiede di ricostruirlo e non lo mette
  in nessun comando (`--fallback`, Codex, Cursor).
- Una modifica ai filtri che il binario deve avere alza `kMcpScrubLevel`.

## Da sapere

- Un grep attraverso un link mostra il percorso del link, che `read_file` e
  `edit_file` aprono.

## Sistemi

- I filtri sono Dart puro: uguali ovunque.
- Le scritture in `.brainiac/` usano i descrittori solo su Linux e Android
  (`posixFdSupported`). Su macOS e Windows passano da un file temporaneo
  semplice: i controlli dei link restano, la corsa fra controllo e scrittura
  resta aperta. Su macOS i descrittori valgono già per SafeGit e il `.env`
  (`posixFdCalls`).
- Su Windows i percorsi arrivano con `/`, con `\` o con tutte e due: i
  controlli di `bookkeeping_io.dart` li leggono con `/` (`_slashes`), sennò
  rifiutano ogni scrittura (prova: `test/windows/bookkeeping_on_windows_test.dart`).

## Prove

- I test di `outgoing_scrub`, `bookkeeping` e `known_forms_linear` in `test/`;
  su un Mac vero `bookkeeping_writers` gira nel workflow `macos-build`.
