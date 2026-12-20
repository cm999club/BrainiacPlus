# Tool `remember` — design (memory di progetto attiva)

Data: 2026-08-25 · Stato: shipped (automode) · Branch: `feat/remember-tool`

## Obiettivo

Il v2 naturale della memory di progetto: l'agente **salva da solo** i fatti
durevoli che scopre lavorando, invece di affidarsi all'editor manuale o a un
write_file generico. `remember` è un tool di prima classe accanto a
write_file/run/…: schema nativo OpenAI, blocco ```tool di fallback, executor.

## Decisioni

1. `ToolType.remember` + campo `fact` su `AgentToolCall`; nome nel lockstep
   schema⇄`typeFromName` (il test esistente lo copre automaticamente).
2. Executor → `ProjectMemoryService.append(workspaceRoot, fact)`: confinato
   per costruzione (la memory vive sotto il workspace, sandbox inclusa),
   formato `- [YYYY-MM-DD] fatto`, fact vuoto rifiutato.
3. Descrizione prescrittiva nello schema: QUANDO chiamarlo (fatti che contano
   oltre il task: decisioni, gotcha, convenzioni) e quando no (progresso
   step-by-step). `done` resta ultimo nella lista.
4. I quattro switch esaustivi su `ToolType` (activity, summary, graph
   recorder, verify-gate del runner) trattano remember come no-op: non tocca
   codice, non sporca il gate, non entra nel grafo come artefatto (v1).
5. Il blocco PROJECT MEMORY nel prompt ora indica il tool, non più il
   write_file manuale.

## Testing

Lockstep enum/schema/nome; parser a blocchi estrae `fact`; executor appende
con data e rifiuta fact vuoto (niente file creato). Gate: 873/873, analyze 0,
build OK.
