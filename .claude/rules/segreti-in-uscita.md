---
paths:
  - "lib/features/ai_assistant/services/{outgoing_scrub,gateway_secret_scrubber,cloud_key_scrubber,credential_file_guard,project_file_io,agent_tool_executor}.dart"
  - "lib/core/services/{bookkeeping_io,posix_fd,ollama_service}.dart"
  - "lib/features/ai_assistant/{vault,research}/**"
  - "lib/features/ai_assistant/mcp/**"
  - "lib/**/{mcp_scrub_level,mcp_binary_stamp}*.dart"
---

# Segreti e testo in uscita

- Gli strumenti dei file rifiutano le cartelle segrete (`gateway`, `social`,
  `github`, `env_vault`, `device_link`, `google`) anche attraverso i link, con
  `appSecretRefusal` come ingresso (`isGatewaySecretPath` per gateway, social
  e github, `isEnvVaultPath` e `isDeviceLinkPath` ognuna col suo rifiuto;
  percorso fisico, col realpath delle cartelle: vale anche con un
  `~/.brainiac` spostato); non scrivono mai nel `~/.brainiac` fisico.
- I lettori del progetto e gli allegati (regole, descrizione, memoria, piano,
  skill, immagini della chat, `project_context` e `read_memory` del server
  MCP) rifiutano **qualunque** percorso fisico dentro `~/.brainiac`
  (`isOffLimitsToReaders` in `bookkeeping_io.dart`), e le scritture di
  servizio rifiutano lo stesso insieme.
- **Ogni testo che esce dal cuore** passa da uno dei due filtri di
  `outgoing_scrub.dart`, e `OllamaService` ne esegue uno ultimo su ogni
  messaggio prima dell'invio, ponte cloud compreso.
- `scrubSecretValues` nasconde solo i segreti veri (token del gateway, chiave
  age, forme note `sk-…`/`AIza…`/`ghp_…`/JWT/chiave privata PEM e, con un
  progetto, i valori del suo `.env` che sembrano una chiave): testo della
  persona, prompt di sistema, regole e contesto del progetto, contesto della
  run, nota di ripresa, coda.
- `scrubOutgoing` è quello più la regola delle righe `NOME=valore` e i valori
  del `.env` da 8 caratteri: risultati degli strumenti, allegati, risposte e
  risorse MCP (titoli delle chat compresi), ciò che una run registra o
  esporta, ricerca (la query di riserva compresa, col progetto), nlm, export
  Obsidian.
- Questo gira in un isolate che parte con `$HOME` di default: `exportVault`
  gli passa la home dell'app di chi chiama (`appHomeDir`, impostata per prima
  cosa), quindi le letture di file del progetto e dei token e il controllo dei
  percorsi vietati usano quella; il `.env` del progetto della nota si legge
  dal suo percorso (`<progetto>/.env`), senza la home.
- Gli estratti nascondono i token portati dalla richiesta
  (`VaultInput.knownSecrets`, letti una volta da chi chiama) e non rileggono i
  file dei token.
- Le forme note e la loro sostituzione girano in tempo lineare (JWT solo dove
  comincia una sequenza base64url; test su 1 MiB per forma in
  `known_forms_linear_test.dart`). Un'uscita nuova ne chiama uno.
- Il fronte Go oscura `bpgw_`, i token di GitHub, `AGE-SECRET-KEY` e le chiavi
  PEM in ogni risultato, nelle risorse e negli errori.
- Le scritture in `<progetto>/.brainiac/` passano da `writeBookkeepingFile`
  (`core/services/bookkeeping_io.dart`: mai attraverso un link, né il file né
  la sua cartella né quelle sopra fino a `.brainiac` compreso, come `agents/`,
  `skills/`, `proposals/`, rifiutati prima di creare cartelle; poi il realpath
  della cartella dev'essere quello del progetto seguito da `.brainiac/…`; un
  descrittore solo per file, `posix_fd.dart`; fuori da Linux e Android un
  temporaneo semplice) oppure hanno un controllo dei link proprio (identità,
  kit del brand); un test euristico segnala i file nuovi che scrivono e
  nominano `.brainiac`, con una lista di eccezioni.
- `build/brainiac-mcp` è una fotografia: lo giudica lui stesso, con il
  marcatore `brainiac-mcp scrub=N` nei suoi byte (`mcp_scrub_level.dart`, che
  `--version` stampa solo per le persone): la pagina Connessioni lo cerca nel
  file senza eseguirlo, e se manca o è più basso chiede di ricostruirlo e non
  lo mette in nessun comando (né `--fallback` né Codex e Cursor).
- Un grep attraverso un link mostra il percorso del link, che `read_file` e
  `edit_file` aprono.
