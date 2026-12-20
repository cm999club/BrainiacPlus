# Ufficio V.3D — O1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans. Steps use `- [ ]`.

**Goal:** i sottoagenti dei progetti siedono nell'ufficio 3D con un corpo
scelto dalla persona, mostrano uno stato vivo e onesto letto dalla coda, e
dalla loro Scheda si affida un compito che gira col loro mandato.

**Architecture:** salvato = solo la persona (`Workstation` nella scena,
via `applyUser`); vivo = derivato puro dalla coda e dal misuratore, mai
salvato; il compito passa dall'unica coda seriale con un `AgentRef`, e
l'esecuzione rilegge l'agente e si chiude in sicurezza (anche in ripresa e
nell'autopilota).

**Tech Stack:** Flutter 3.44, Riverpod, Dart puro. Nessuna dipendenza nuova.

**Spec:** `docs/superpowers/specs/2026-11-12-workspace-office-design.md`
(leggerla tutta prima di ogni task: fatti verificati con file e righe).

## Global Constraints
- Nessuna dipendenza nuova; `lib/main.dart`, `pubspec.yaml`, `android/` non
  si toccano.
- Testi UI in italiano; ogni stato ha parole + segno (mai solo colore);
  Orca: `Semantics` con etichette, annunci con `SemanticsService.sendAnnouncement`.
- Colori solo `HudToken`/`HudTheme` (guardia `hud_palette_guard_test.dart`
  copre `lib/features/workspace3d`).
- Nessun file sotto `lib/features/workspace3d/` importa `agentic_runner.dart`,
  `ExecutionPolicy`, o chiama `ProjectAgentsService.save/delete`.
- Un compito con `agent` non gira MAI col perimetro intero: agente mancante,
  illeggibile, symlink o `buildProjectRunner` null → fallisce chiuso con
  «Il sottoagente "<id>" non c'è o non si legge: nessun lavoro fatto».
- Gate: `dart format lib test && flutter analyze && flutter test` (le aree
  toccate durante i task, tutto alla fine).
- Commit semantici in inglese, uno per task, con la riga
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Niente push.

## Interfaces (decise qui, valgono per tutti i task)
- `lib/features/ai_assistant/models/agent_ref.dart` (Dart puro: l'agente è
  dell'area AI, la stanza lo importa, non il contrario):
  `enum AgentRefKind { project, generalist }`;
  `class AgentRef { final AgentRefKind kind; final String projectPath; final String? agentId; }`
  con `==`/`hashCode`, `Map<String,Object?> toJson()`,
  `static AgentRef fromJson(Object? json)` (FormatException in italiano;
  `kind: registry` rifiutato), `String get recordId` (`project:<id>` |
  `project`), `static AgentRef? fromRecordId(String recordId, {required String projectPath})`,
  `bool get isValid` (path assoluto, niente `..`, ≤ 512; id `[a-z0-9._-]`,
  presente sse kind = project).
- `lib/features/workspace3d/office/body_spec.dart`:
  `enum BodyArchetype { humanoid, robot, drone, abstract }`,
  `enum BodyHead { sphere, cube, visor }`,
  `enum BodyAccessory { headphones, antenna, glasses, scarf }`,
  `enum DeskStyle { classic, console, floating }`,
  `class BodySpec { archetype, head, primary, secondary, accent (HudToken), Set<BodyAccessory> accessories (≤2), double stature (0.8–1.0) }`
  con JSON, `==`, `static BodySpec forAgent(AgentRef ref)` deterministico
  (FNV-1a di `recordId|projectPath`, mai `hashCode` di Dart).
- `lib/features/workspace3d/office/workstation_parts.dart`:
  `const kWorkstationSize = Vec3(1.4, 1.8, 1.2)`;
  `class WorkstationPart { ShapeKind shape; Vec3 size; Vec3 offset; HudToken token; double emissive; String role; }`;
  `List<WorkstationPart> workstationParts(BodySpec body, DeskStyle desk)`:
  centro dell'ingombro in (0,0,0), y da −0,9 a +0,9, tutte dentro con 2 cm
  di margine, nessuna coppia compenetrata (si possono toccare).
- `lib/features/workspace3d/office/presence.dart`:
  `enum PresenceKind { free, queued, working, waitingForChat, needsYou, done, failed, unreadable, orphan }`;
  `class AgentPresence { kind; int? queuePosition; int? step; String? phase; String? line; String? taskId; }`;
  `String presenceWords(AgentPresence p)` (unica tabella stato → parole);
  `class OfficeTask { id; AgentRef? agent; String? projectPath; OfficeTaskStatus status; bool waitingForChat; int stepCount; String? autopilotLine; String? askText; String? error; List<({String agentId, String status})> subtasks; }`
  (`enum OfficeTaskStatus { queued, running, needsInput, done, failed, cancelled }`);
  `Map<AgentRef, AgentPresence> derivePresence({required List<OfficeTask> tasks, String? activeId, String? phase})`
  — invariante: al massimo una presenza `working`.
- `Workstation` (in `scene/components.dart`, kind `workstation`):
  `const Workstation({required AgentRef agent, required BodySpec body, DeskStyle desk = DeskStyle.classic})`.
- Coda (O1.3): `BackgroundTask.agent` (`AgentRef?`, JSON `agent`);
  `enqueue(..., {AgentRef? agent})`; `retry` lo conserva;
  `resume(String id, {String? answer})`.

---

### Task O1.1: nucleo puro
`agent_ref.dart`, `body_spec.dart`, `workstation_parts.dart`, `presence.dart`
con i test (`test/features/ai_assistant/models/agent_ref_test.dart`,
`test/features/workspace3d/office/*_test.dart`). Test di proprietà su
**ogni** combinazione archetipo × testa × accessori (0–2) × statura
{0,8; 0,9; 1,0} × scrivania: parti dentro l'ingombro, nessuna
compenetrazione. `derivePresence`: fixture per ogni stato, squadre
(`project:<id>` → agente giusto), mai due `working`, posizione in coda 1-based.

### Task O1.2: componente `Workstation`
Codec in `SceneComponent.fromJson`; validatore (forma di `AgentRef`, enum,
accessori ≤ 2, statura, una postazione per agente,
`SceneBudgets.workstations = 12` col suo `SceneBudget`, `validateOps(fromAgent: true)`
rifiuta ogni op che tocca una `Workstation`); `aabbOf` = `kWorkstationSize × scale`
ruotato; `r1Support` → drawn; `ScenePainter` disegna le parti (offset
ruotato e scalato da `Placement`, cache per istanza). Round-trip JSON;
build vecchia → `UnknownComponent` conservato. Foto PNG nel test
`WORKSPACE3D_PNG` con 3 postazioni diverse.

### Task O1.3: coda e esecuzione con l'agente
Come la spec, sezione 4 punti 3–7 e «Fatti» (righe citate):
`BackgroundTask.agent` (JSON, vecchio = null), `enqueue/retry/resume(answer:)`;
in `TeamOrchestrator.execute` ramo agente **prima** del pianificatore e
**anche con `resume != null`** e per ogni segmento dell'autopilota; fallisce
chiuso; `answer` → nota «Risposta della persona: …» sul primo segmento
ripreso (`AutopilotDriver.drive(initialNote:)`); `RunMeta.agent` anche per
run singole; owner per compito in `InferenceScope` (background). Test
headless di non-allargamento (agente mancante, illeggibile, symlink; ripresa
e riprova conservano l'agente; scrittura fuori cartella rifiutata).

### Task O1.4: roster
`projectAgentsProvider` (`FutureProvider.family<ProjectAgentListing, String>`
su `list` + `ignoredFiles`), invalidato dal pannello «Sottoagenti» dopo
save/delete; `officeRoster(ResolvedScene, Map<String, ProjectAgentListing>)`
→ `List<OfficeSeat{entityId, AgentRef ref, SeatState state (seated|unreadable|orphan), ProjectAgent? agent, List<String> problems}>`.
Il generalista è sempre `seated` se il progetto esiste.

### Task O1.5: arredare l'ufficio
Catalogo: sezione «Postazioni» (progetti di `workspaceProjectsProvider`, i
loro agenti + generalista; illeggibili in grigio col perché; già seduti
segnati); posa con `addEntity` (corpo `BodySpec.forAgent`). Editor «Corpo…»
a scelte chiuse con anteprima e «Casuale» (op della persona). Orfane:
«Ricollega a…» / «Togli». Elenco: gli agenti col loro stato.

### Task O1.6: Scheda, affidare, rispondere
Tocco su una postazione (fuori dal trascinamento) apre la Scheda (pannello
laterale): dati in sola lettura, «Modifica nei Sottoagenti», presenza,
«Cosa deve fare?» con «Indaga e proponi» (predefinito) / «Esegui», «Affida»
→ `enqueue(..., agent:)`; seguire (passi, fase, riga, Annulla, Riprova,
Annulla le modifiche, ultime 5 run); `needsInput` → «Rispondi e riprendi»
(clic). `officePresenceProvider` (adatta `BackgroundTask` → `OfficeTask`);
targhette proiettate sopra ogni postazione (nome + stato, pulsante con
Semantics); striscia «Ufficio» accessibile; annunci sui passaggi (partito,
serve te, finito, fermo). Guardia degli import
(`test/features/workspace3d/office_guards_test.dart`).

### Task O1.7: stanza viva
Tinte per stato sui corpi (mappa immutabile nel painter, `mapEquals` in
`shouldRepaint`); overlay animato (anello, filo di luce dal Core) con
Ticker solo mentre qualcuno lavora o serve te, fermo con risparmio
energetico o `disableAnimations`. Misura del costo (test che conta i
ridisegni a riposo = 0).
