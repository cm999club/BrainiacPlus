# Contribuire a BrainiacPlus

Grazie per il tuo interesse! Questa è una guida rapida per orientarti. Le **regole
operative canoniche** — sicurezza e file locked, gate di qualità, convenzioni —
vivono in un unico contratto:

➡️ **[`.claude/CLAUDE.md`](.claude/CLAUDE.md)** — leggilo prima di aprire una PR.

Questo file è solo un punto d'ingresso; in caso di conflitto, `.claude/CLAUDE.md`
vince sempre.

BrainiacPlus è sotto [Apache License 2.0](LICENSE): un contributo inviato con una
PR è concesso con la stessa licenza (sezione 5).

---

## Quickstart

### Prerequisiti

- Flutter 3.10+ / Dart 3.x
- Go ≥ 1.27 (per il gateway in `gateway/`; serve alla build release, in debug la build parte anche senza e l'app gira senza gateway)
- Linux (piattaforma primaria) o Android (secondaria)

### Comandi di sviluppo

I comandi sono in [`.claude/CLAUDE.md`, sezione «Comandi»](.claude/CLAUDE.md#comandi).
In sintesi:

```bash
# Frontend (Flutter)
flutter pub get
flutter run -d linux           # dev loop con hot-reload (preferito)
flutter test
flutter analyze

# Gateway (Go): nessun server da avviare a mano, lo lancia l'app
gateway/gate.sh                # gofmt, vet, test -race, govulncheck
```

---

## Gate di qualità (QA) — obbligatorio prima di "fatto"

Nessuna PR è pronta senza i **tre gate verdi**. Dettaglio in
[`.claude/CLAUDE.md`, sezione «Gate di qualità»](.claude/CLAUDE.md#gate-di-qualità):

| Gate | Obiettivo | Comandi |
|---|---|---|
| **Format** | Stile uniforme | `dart format .` · `gofmt` (nel gate Go) |
| **Static analysis** | Zero warning critici | `flutter analyze` · `gateway/gate.sh` |
| **Test + coverage** | Verde, copertura adeguata | `flutter test --coverage` · `gateway/gate.sh` |

**Soglie di copertura**: ≥ 90% per codice critico (auth, JWT, OAuth
Instagram/Facebook, sicurezza), ≥ 80% per modifiche ordinarie.

---

## Workflow di una PR

1. Scegli il **domain agent** ([`.github/agents/`](.github/agents/README.md)) e
   rispetta [«Sicurezza e file locked»](.claude/CLAUDE.md#sicurezza-e-file-locked).
2. Una responsabilità per PR (**micro-change**); niente refactor opportunistici.
3. Commit semantici in inglese: `feat:`, `fix:`, `refactor:`, `test:`, `docs:`,
   `chore:`, `perf:` — messaggio = *cosa + perché*.
4. Passa i tre gate QA sopra.
5. Se tocchi file **locked**
   ([«Sicurezza e file locked»](.claude/CLAUDE.md#sicurezza-e-file-locked))
   o serve una decisione umana: fermati e chiedi.

---

## Dev-loop autonomo

Alcune attività vettate sono eseguite dal loop autonomo di sviluppo
("Loop Engineering"): vedi [`docs/dev-loop/LOOP_ENGINEERING.md`](docs/dev-loop/LOOP_ENGINEERING.md)
e la coda in [`TASKS.md`](TASKS.md).

---

## Documentazione

- Indice docs: [`docs/README.md`](docs/README.md)
- README di progetto: [`README.md`](README.md)
