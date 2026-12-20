# Progetti poliglotti — design (v1 shipped)

Data: 2026-08-26 · Stato: shipped (automode; richiesta utente: "permetti lo
sviluppo in linguaggi diversi: Java, Python, C++, assembly x86, Node.js,
server") · Branch: `feat/polyglot-projects`

## Tesi

BrainiacPlus riconosceva solo progetti con `pubspec.yaml`: un assistente AGI
deve lavorare in qualunque stack. La convenzione giusta esiste già — ogni
toolchain ha il suo marker file — quindi la detection è per marker, mai per
euristica sui contenuti.

## Il modulo condiviso: `lib/core/services/project_kind.dart`

- `ProjectKind`: flutter · dart · node · python · java · cpp · **asm** · go ·
  rust · unknown. Marker in ordine di priorità (pubspec batte package.json:
  i progetti Flutter web li hanno entrambi; sorgenti `.asm/.s` battono un
  Makefile nudo, che di solito guida solo nasm).
- `detectKindFromListing` (pura, testabile) + `detectProjectKind(path)`.
- `commandsForKind` → run/build/test per toolchain (null = azione che non
  esiste: la UI nasconde il bottone, niente finti successi):
  gradle-o-maven per Java, entrypoint reale (`main.py`/`app.py`) per Python,
  CMake-o-make per C++, **NASM elf64 + ld** per l'assembly (per il vero
  8086 real-mode serve un emulatore: documentato, non finto), npm/go/cargo.
- `verifyCommandForKind` → il gate QA per toolchain (flutter analyze+test,
  go vet+test, pytest, ctest, cargo test…). ASM: il gate onesto è
  **l'assemblaggio stesso**; unknown: nessun gate, detto esplicitamente.

## Integrazioni

- **Scanner** (`WorkspaceScanner`): multi-marker, `WorkspaceProject.kind`;
  descrizione da pubspec o da `package.json.description`.
- **ProjectRunner**: `commandFor` resta target-aware per Flutter/Dart e
  delega a `commandsForKind` per il resto; nuovi `buildCommandFor` /
  `testCommandFor`.
- **Verify dell'agente** (`AgentToolExecutor`): risolve il progetto con
  QUALSIASI marker; Dart/Flutter tengono il percorso storico (pub get →
  analyze → test); gli altri kind passano da `_verifyPolyglot` col marcatore
  `VERIFY_OK` in coda al comando — il successo attraversa qualunque runner
  anche senza exit code. Messaggi PLAN e "nessun progetto" kind-aware.
- **Brief dell'agente**: Toolchain nel header + sorgenti da `lib/`, `src/` e
  root (estensioni .py .js .ts .java .c/.cpp/.h .asm .s .go .rs, cap 60).
- **UI**: badge toolchain (mono, comprimibile) sulle card dei progetti;
  sottotitolo onesto ("PYTHON project", non più "Flutter app" per tutto);
  menu ⋯ della vista progetto con **Build project** / **Run tests** mostrati
  solo se il kind ha quel comando.

## Testing

30+ casi: detection pura (priorità, asm-vs-Makefile, flutter-vs-dart),
directory reali, comandi per kind (entrypoint Python, gradle-vs-maven,
nasm+ld), verify end-to-end con runner finto (go → `go vet && go test` +
marcatore; pytest che fallisce senza marcatore; asm → nasm come gate),
scanner con 7 toolchain + cartella non-progetto ignorata. Fix di regressione
colto dai test: il badge overflowava di 7.6px in colonne strette → Flexible.

## Fuori scope

Target run per-kind multipli (es. Java su device), debugger integrati,
dotnet/php/ruby (si aggiungono con UNA riga in `kindMarkers` + comandi),
emulatore 8086 integrato.
