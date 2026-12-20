# Sottoagenti del progetto — design

Data: 2026-10-20 · Stato: approvato (automode, richiesta dell'utente) ·
Branch: `claude/development-status-99cbce`

## Problema

Il pianificatore di squadra (`team_orchestrator.dart`) conosce solo gli
agenti di dominio dell'app (`agent_registry.dart`: dashboard, terminal,
packages, core…), con prompt e cartelle di BrainiacPlus («Stay within:
lib/features/dashboard/»). In un progetto dell'utente — rete7, un gioco di
calcetto — quei nomi non significano niente: un compito «fisica della palla
e poi HUD del punteggio» finisce diviso fra «Dashboard Agent» e «Core Agent»,
con cartelle che nel gioco non esistono.

## Obiettivo

Un progetto definisce la propria squadra in `.brainiac/agents/<id>.md`; il
pianificatore usa quella per i compiti del progetto. Senza file, tutto resta
com'è oggi.

## Il file

```markdown
---
name: "Gameplay"
role: "Regole della partita, fisica dell'acqua e della palla"
folders: ["lib/game", "test/game"]
tools: ["read_file", "grep", "list_dir", "write_file", "edit_file", "verify"]
model: "qwen3.8-27b"
---
Sei il responsabile del gameplay di rete7. …
```

- `id` = nome del file (slug `[a-z0-9._-]`, come le skill): mai testo libero
  nei percorsi. `name` (≤ 60 caratteri, una riga), `role` (≤ 200, una riga).
- `folders` (facoltativo): cartelle del progetto in cui scrive, relative.
  Assente o vuoto = tutto il progetto (il perimetro della run). Un percorso
  assoluto o che esce dal progetto (`..`) è scartato e segnalato.
- `tools` (facoltativo): i nomi che vede il modello (`read_file`,
  `write_file`, `edit_file`, `grep`, `list_dir`, `code_map`, `run`,
  `verify`, `fetch`, `search`, `status`, `remember`, `propose_update`, …;
  `mcp` = gli strumenti dei server MCP). Assente = quelli della run. `done`
  c'è sempre. Un nome sconosciuto è scartato e segnalato: una lista che non
  ne contiene nessuno valido lascia solo `done` (si chiude, non si apre).
- `model` (facoltativo): un id di modello sul **motore della run**. Mai un
  indirizzo: l'URL resta quello delle impostazioni (loopback per scelta).
  Un modello che il motore non ha fa fallire il sottocompito con il suo nome
  (`modelMissing`), non cade in silenzio su un altro.
- Corpo: il prompt del sottoagente (≤ 4000 caratteri nel prompt).
- Intestazione illeggibile: il sottoagente si vede nel pannello con l'errore
  ed è escluso dalla squadra.

Lettura col parser YAML del vault (`vault_yaml_reader.dart`, Dart puro,
nessuna dipendenza nuova); scrittura in forma canonica (valori fra
virgolette doppie).

## Decisioni

1. **Restringe, non allarga mai.** Il sottoagente parte dal perimetro della
   run (`ExecutionPolicy.forProject`, presidiata o no) e lo stringe con
   `ExecutionPolicy.narrowedTo(writePaths, tools)`: le cartelle sono quelle
   dentro i `allowedPaths` della run, gli strumenti l'intersezione con quelli
   della run, le capacità e i `forbiddenPaths` restano identici. Due serrature:
   il catalogo degli strumenti mandato al modello è filtrato, e l'esecutore
   (l'imbuto unico di ogni chiamata) rifiuta uno strumento fuori lista anche
   se il modello lo scrive in un blocco ```tool.
2. **Plan mode** è della run: il sottoagente riceve `planMode` del compito e
   non ha modo di cambiarlo; in Plan scritture e comandi restano simulati.
3. **I file dei sottoagenti sono della persona.** `.brainiac/agents` entra
   nei sottoalberi vietati in scrittura (`ExecutionPolicy.alwaysForbidden`):
   un agente non può riscrivere il proprio perimetro per la run dopo. Rifiuto
   con un messaggio suo, non «proponi con propose_update» (non c'è un campo
   per gli agenti). Effetto collaterale voluto: il server MCP e le app
   creative non ricevono quei file, come regole e skill.
4. **Il pianificatore.** Con almeno un sottoagente valido, il roster è quello
   del progetto più `generalist` (il generalista: nessuna persona, tutto il
   perimetro della run), e solo quelli; un id sconosciuto va al generalista,
   non a «AI Assistant Agent». Senza sottoagenti: il registro di oggi, byte
   per byte. Le righe del roster sono dati dell'utente su una riga sola, con i
   tetti sopra.
5. **Gli id registrati** sono `project:<id>` (e `project` il generalista):
   un sottoagente chiamato `test` non si confonde con il Test Agent dell'app
   nelle metriche (etichetta `other`, insieme chiuso), nella pagina delle run
   e nel modello per persona delle Impostazioni. `AgentRegistry.displayName`
   li mostra come «<id> (progetto)» e «Generalista del progetto».
6. **Modello.** Senza `model` il sottoagente usa il client globale (come la
   run singola), non l'assegnazione per persona di un id del registro. Con
   `model`, lo stesso client con quel modello (riserva compresa).
7. **Fallisce chiuso.** Un sottocompito di un sottoagente senza un esecutore
   apposito (`buildProjectRunner` assente) fallisce con l'errore detto, non
   gira col perimetro intero.
8. **Letto a ogni compito**, come le altre impostazioni della coda: una
   modifica nel pannello vale dal compito dopo. Un compito ripreso resta una
   run singola.

## Limite dichiarato

`folders` lega `write_file`/`edit_file`. Un sottoagente con `run` può
scrivere dalla shell dove la run lo consente (CommandGuard e il perimetro
della run restano, le cartelle del sottoagente no): `run` va dato solo a chi
si darebbe tutto il progetto. Il pannello lo dice accanto allo strumento.

`requiredQa` del compito (la verifica di un compito di build) vale anche per
i sottoagenti: un sottoagente senza `verify` in un compito che la chiede
finisce «incompleto». Restringere non toglie gli obblighi della run.

## Componenti

- `models/project_agent.dart`: `ProjectAgent` (parse, `toMarkdown`,
  `problems`, `persona`), puro.
- `services/project_agents_service.dart`: `list/read/save/delete` in
  `.brainiac/agents/`, IO sincrono difensivo come le skill.
- `models/execution_policy.dart`: `allowedTools`, `narrowedTo`,
  `.brainiac/agents` vietato in scrittura.
- `services/team_orchestrator.dart`: roster del progetto, `TeamSubtask.
  projectAgent`, `buildProjectRunner`.
- `controllers/ai_chat_controller.dart`: `buildAgenticRunner(subagent:)`
  stringe policy e catalogo.
- `controllers/background_agents_provider.dart`: carica i sottoagenti del
  progetto del compito e costruisce i loro esecutori.
- `widgets/project/project_agents_panel.dart` + voce ⋯ «Sottoagenti del
  progetto» in `project_detail_screen.dart`, accanto a Memoria e Skill, con
  la stessa guardia delle modifiche non salvate.

## Test

Parse e round-trip del file (campi, default, scarti segnalati, cartelle fuori
dal progetto, strumenti sconosciuti, intestazione rotta); `narrowedTo` non
allarga mai (cartelle fuori, strumenti in più, capacità); l'esecutore rifiuta
uno strumento fuori lista e la scrittura fuori dalle cartelle; il planner usa
il roster del progetto e ricade sul registro senza; id sconosciuto → 
generalista; il sottocompito riceve persona, perimetro e modello; senza
`buildProjectRunner` fallisce; Plan mode passa; pannello: lista, nuovo,
modifica, elimina, guardia; voce del menu apre il pannello.
