# Loop Engineering — loop autonomo di sviluppo per BrainiacPlus

> Applica il metodo **Loop Engineering** (Discover → Plan → Execute → Verify →
> Iterate) al progetto: un **sistema ripetibile che va da tentativo a risultato
> verificato**, invece del prompting singolo. La coda `TASKS.md` fa da throttle;
> il gate QA fa da verifica; le PR draft tengono l'umano nel loop al merge.

## Il ciclo

```
        ┌───────────────────────────────────────────────┐
        ▼                                                │
  DISCOVER ─► PLAN ─► EXECUTE ─► VERIFY ──(pass)──► SHIP ─┤ (draft PR)
  (TASKS.md) (DIM123)(worktree) (gate QA)                 │
        ▲                          │                      │
        │                        (fail)                   ▼
        └──────── mark [!] blocked ◄──────────────    STOP dopo 1 task
```

## Building block → dove vivono

| Loop Engineering | In BrainiacPlus |
|---|---|
| Trigger di automazione | systemd user timer (`scripts/install_dev_loop_timer.sh`), default `OnCalendar=hourly` |
| Contesto riutilizzabile | `.claude/CLAUDE.md`, `.github/agents/`, `memory/`, knowledge graph graphify |
| Capacità d'azione | `claude -p` headless → worktree, commit, **draft PR** |
| **Gate di verifica** | `dart format` → `flutter analyze` (0) → `flutter test` → `flutter build linux` |
| Persistenza dello stato | `TASKS.md` (coda + stati), git history, log in `~/.local/state/brainiac-dev-loop/` |
| Condizioni di stop | 1 task/ciclo · QA rossa → blocked · path vietati/locked/HID → blocked · coda vuota → no-op |

## Come funziona un ciclo

1. **Discover** — il driver `scripts/dev_loop.sh` legge la sezione
   `## Dev-loop queue` di `TASKS.md` e prende il primo `- [ ]`. Se non c'è,
   **esce senza chiamare `claude`** (zero token). La coda è la valvola.
2. **Plan/Execute/Verify/Ship** — `claude -p` esegue
   `scripts/dev_loop_prompt.md` per quel task: DIM1/2/3, branch da
   `gpu-detection-and-doc-checkup`, micro-change, gate QA, commit, **push del
   branch + PR draft**. Marca il task `- [~]` (in review).
3. **Iterate** — l'umano rivede/mergia le PR draft e aggiunge/promuove task nella
   coda. Il timer al giro dopo pesca il prossimo `- [ ]`.

## Guardrail (non negoziabili)

- **Mai** merge/push su `main`/`master`, **mai** `--force`, **mai** rm distruttivi.
- Solo **PR draft** contro `gpu-detection-and-doc-checkup`; il merge è umano.
- Path vietati/locked (`.claude/CLAUDE.md`, «Sicurezza e file locked») o decisioni umane →
  in headless non c'è HID: il task va marcato `- [!] blocked` e stop.
- **1 task per ciclo**, poi stop. Gate QA verde è precondizione allo ship.
- **Max una PR loop aperta alla volta**: se esiste una PR da branch `loop/*`
  ancora aperta, il ciclo è un no-op. Finché non la mergi (o la chiudi) il loop
  non avanza → niente PR duplicate, e **il ritmo lo detti tu** col merge.
- Coda vuota o solo `[!]` → no-op (nessun costo).

## Abilitare / disabilitare / osservare

```bash
# abilita (default: ogni ora; personalizza la cadenza)
scripts/install_dev_loop_timer.sh enable
DEV_LOOP_ON_CALENDAR='*-*-* 09,13,17:00:00' scripts/install_dev_loop_timer.sh enable

# stato e prossimo run
scripts/install_dev_loop_timer.sh status
systemctl --user list-timers brainiac-dev-loop.timer

# STOP immediato
scripts/install_dev_loop_timer.sh disable

# log
tail -f ~/.local/state/brainiac-dev-loop/loop.log
```

## Costi & rischi

- **Token**: un ciclo con task attivo consuma come una sessione di sviluppo
  normale. Con coda vuota, **zero** (il driver esce prima di chiamare `claude`).
- **Qualità**: la difesa è il gate QA + la review umana al merge delle PR draft.
  Tieni la coda **piccola e vettata**; i task grossi/rischiosi restano `[!]`
  finché non li scomponi tu.
- **Sicurezza**: il loop eredita tutte le regole di `.claude/CLAUDE.md`
  (sezione «Sicurezza e file locked»). Non installa dipendenze senza
  giustificazione; in dubbio marca blocked e si ferma.
