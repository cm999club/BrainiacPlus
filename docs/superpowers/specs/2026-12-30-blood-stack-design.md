# Blood fra i nuovi progetti (sperimentale)

Data: 2026-12-30. Scelta dell'utente: «Sì, come sperimentale», accanto a
Python e Rust per gli strumenti da terminale; e l'aggiornamento gestito dalla
app. La sera dello stesso giorno: «Rendi possibile selezione di questo», anche
per le API e i server MCP, dicendo che è un canale alfa, prima della beta e
della 1.0.

## Cos'è

[Blood](https://github.com/anomalyco/blood) (Anomaly, MIT) è un linguaggio
compilato pensato per gli agenti: il controllo dei tipi risponde in un attimo
e la documentazione è dentro il compilatore. È in pre-alpha: niente
compatibilità prima della 1.0, crittografia e TLS non verificati da terzi.
Per questo non entra nel codice di BrainiacPlus: è solo uno stack in più.

## Cosa fa l'app

- **Ricette**: `cli.blood`, un comando coi suoi test, senza rete; `api.blood`,
  una API solo su `127.0.0.1` con i dati in SQLite; `cli.blood-mcp`, un server
  MCP su stdio con uno strumento. Le ultime due scaricano i pacchetti di Blood
  da GitHub alla creazione (`blood pkg lock`), e in `package.blood` c'è scritto
  cosa può toccare ognuno.
- **Avviso** (`Recipe.alpha`): «Canale alfa» sulla riga della scelta, nel
  riepilogo e in «Strumenti esterni», con cosa non farci.
- **Non ci sono** le app con finestra: l'interfaccia di Blood cambia troppo.
- **Versione ferma nel progetto**: il linguaggio cambia a ogni uscita, quindi
  `package.blood` porta `toolchain:` con la versione che c'è sul computer alla
  creazione (`Recipe.pinsTool`, chiesta a `blood --version`).
- **Guida per gli agenti**: nessun modello conosce il linguaggio, quindi ogni
  progetto riceve `.brainiac/skills/blood.md`, accorciata dalla skill
  ufficiale perché un modello locale la legga intera.
- **Installazione**: l'archivio ufficiale con SHA-256, messo in `~/.blood` come
  fa il suo installer, su Linux e Mac. Serve Clang 16 o più nuovo.
- **Aggiornamento** in Connessioni → «Strumenti esterni»: la versione nuova si
  aggiunge accanto alle altre (`blood toolchain install`, poi `default`) e si
  torna indietro allo stesso modo. I progetti che ci sono restano sulla loro.

## Spostare un progetto a una versione nuova

A mano o chiedendolo all'agente, con git pulito: `blood rewrite --to X.Y.Z`
mostra le modifiche, `--apply` le scrive e cambia `toolchain:`, poi
`blood check && blood lint && blood test`.

## Sistemi

| Sistema | Installazione | Aggiornamento |
|---|---|---|
| Linux x64 e ARM | app | app |
| Mac con chip Apple | app | app |
| Mac Intel | non c'è | non c'è |
| Windows x64 (sperimentale) | a mano, col comando da copiare | uguale |

Prove (le tre ricette, avviate davvero, `test/support/blood_check.dart`): su
Linux dal vivo; su Mac e Windows le eseguono i workflow
(`test/macos/blood_on_mac_test.dart`, `test/windows/blood_on_windows_test.dart`).

## Alzare la versione di BrainiacPlus

Scaricare i quattro archivi e rifare gli SHA-256 in `tool_downloads.dart`
(anche `folder` e `links`), rilanciare `dart run tool/recipe_smoke.dart --only
cli.blood` (e `api.blood`, `cli.blood-mcp`), rileggere la guida contro `blood guide upgrading`, poi
`kTriedVersions`.
