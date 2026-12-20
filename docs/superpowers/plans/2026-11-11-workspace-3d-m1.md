# Workspace V.3D — M1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** the room becomes data: a versioned scene document with layers, an
op log, one validator and a store under `~/.brainiac/workspace3d/`; the
canvas renderer (R1) draws the resolved scene.

**Architecture:** pure-Dart core in `lib/features/workspace3d/scene/` (no
Flutter, no `dart:io`), one I/O class (`WorkspaceStore`), one Riverpod
notifier, and R1 drawing shapes with `Canvas.drawVertices`, split around the
Core widget by depth.

**Tech Stack:** Dart 3.12, Flutter 3.44 (Skia), flutter_riverpod 2.5
(`StateNotifier`, as `BoardController`), `crypto` (already a dependency) for
the scene hash. No new dependency.

**Spec:** `docs/superpowers/specs/2026-11-11-workspace-3d-design.md`

## Global Constraints

- Pure Dart under `scene/` and `math/`: no `package:flutter`, no `dart:io`.
- No new pubspec dependency; `lib/main.dart` untouched.
- Colours only as HudTheme tokens (palette guard covers `lib/features/workspace3d`).
- User-facing and model-facing text in Italian.
- Coverage of `scene/` ≥ 90 % (safety boundary).
- Budgets (R1): 64 entities, 8 panels, 24 ops per proposal; scale 0.05..4;
  Core keep-out sphere r = 1.2 m; label ≤ 80 chars; AABB overlap refused
  while `caps.depthBuffer == false`.
- `core` and ids starting with `room.` are locked.

## Review Focus

1. Hand-edited or truncated JSON in `~/.brainiac/workspace3d/` → app opens on
   the base room with a visible notice; the bad file is kept as
   `*.bad-<epochMs>`, never deleted or overwritten.
2. A file written by a newer app version (`schemaVersion` > 1) → read as
   base room with a notice, the file left untouched (no rename, no save).
3. NaN / Infinity / huge numbers in a placement → refused by the validator,
   never reach the projector.
4. A symlink planted at `~/.brainiac/workspace3d` or one of its files → the
   store refuses to read or write through it.
5. An agent `write_file` to `~/.brainiac/workspace3d/...` (absolute or via
   `..`) → denied by `ExecutionPolicy.check` with an Italian message.

---

### Task 1: math + scene model

**Files:**
- Create: `lib/features/workspace3d/math/vec3.dart` (move `Vec3` out of
  `render/room_camera.dart`, which re-exports it)
- Create: `lib/features/workspace3d/scene/components.dart`
- Create: `lib/features/workspace3d/scene/entity.dart`
- Test: `test/features/workspace3d/scene/components_test.dart`

**Interfaces — Produces:**
- `sealed class SceneComponent { String get kind; Map<String, Object?> toJson(); static SceneComponent fromJson(Map<String, Object?>) }`
  kinds: `Placement{Vec3 pos, double rotY, double scale}` ('placement'),
  `Shape{ShapeKind kind, Vec3 size}` ('shape'; `ShapeKind` box|cylinder|sphere|torus|plane),
  `Finish{HudToken token, double emissive}` ('finish'; `HudToken` accent|indigo|violet|violetSoft|amber|ok|danger|panel),
  `MeshRef{String assetId}` ('mesh'), `WallPanel{String tileType, Wall wall, double width}` ('panel'; `Wall` back|left|right),
  `Label3d{String text}` ('label'), `DataBinding{BindingSource source, BindingTarget target, double min, double max}` ('binding'),
  `UnknownComponent{String kind, Map raw}` for any other kind (round-trips unchanged).
- Fields equal to their default are omitted from JSON; a value of the wrong
  JSON type throws `FormatException` with an Italian message.
- `class SceneEntity { String id; String name; Map<String, SceneComponent> components; toJson/fromJson }`
- `bool isValidEntityId(String)` = `^[a-z0-9][a-z0-9-]{0,39}$`; `bool isLockedId(String)` = `id == 'core' || id.startsWith('room.')`.

- [ ] Tests: each kind round-trips; defaults omitted (`Placement()` → `{}` besides kind); unknown kind round-trips byte-identical; wrong type → `FormatException`; id rules (`'core'` locked, `'room.floor'` locked, `'Lamp'` invalid, 41 chars invalid).
- [ ] Implement, run, commit `feat: Workspace V.3D scene components as typed data`.

### Task 2: layers, ops, resolve

**Files:**
- Create: `lib/features/workspace3d/scene/scene_ops.dart`, `scene/layers.dart`, `scene/base_room.dart`
- Test: `test/features/workspace3d/scene/layers_test.dart`

**Interfaces — Produces:**
- `sealed class SceneOp` — `AddEntity(SceneEntity)`, `SetComponent(String id, SceneComponent)`, `RemoveComponent(String id, String kind)`, `RemoveEntity(String id)`; JSON `{op: add|set|unset|remove, ...}`.
- `sealed class LayerOrigin` — `UserOrigin`, `AgentOrigin{String runId, String model}`, `BaseOrigin`.
- `class SceneLayer { String id; LayerOrigin origin; String reason; bool enabled; DateTime? acceptedAt; List<SceneOp> ops }`.
- `class WorkspaceState { List<SceneLayer> agentLayers; SceneLayer user; int seq }` with `withUserOp(SceneOp)`, `undoUser()`, `accept(SceneLayer)`, `toggle(String id, bool)`, `drop(String id)` (all return new state).
- `ResolvedScene resolve(WorkspaceState s)` — applies `kBaseRoom`, then enabled agent layers in order, then the user layer. `ResolvedScene{Map<String, SceneEntity> entities; List<String> orphans; String hash}`; an op on a missing id is a no-op recorded in `orphans`; `hash` = sha256 of canonical JSON (sorted keys).
- `kBaseRoom`: one entity `core` with `Placement(pos: Vec3(0, 1.4, 0))`.

- [ ] Tests: base only → just `core`; later layer wins; disabled layer ignored; drop removes; orphan recorded; undo removes last user op; same content → same hash, any change → new hash.
- [ ] Implement, run, commit.

### Task 3: validator

**Files:** Create `lib/features/workspace3d/scene/validator.dart`; Test `test/features/workspace3d/scene/validator_test.dart`

**Interfaces — Produces:**
- `class RendererCaps { bool depthBuffer; bool meshes; }`, `const kCanvasCaps = RendererCaps(depthBuffer: false, meshes: false)`.
- `class SceneBudgets { int entities = 64; int panels = 8; int opsPerProposal = 24; }`.
- `class SceneIssue { String? entityId; String message; }`.
- `List<SceneIssue> validateScene(ResolvedScene s, {required Set<String> tileTypes, RendererCaps caps = kCanvasCaps, SceneBudgets budgets = const SceneBudgets()})`.
- `List<SceneIssue> validateOps(WorkspaceState s, List<SceneOp> ops, {required String author /* 'user'|'agent' */, ...same named})` — locked ids, op count, then `validateScene(resolve(s + ops))` restricted to issues touching the ops' ids or budgets.
- `Aabb aabbOf(SceneEntity)` from `Shape.size * Placement.scale` (rotY bounds the rotated box), `Aabb.overlaps`, `Aabb.distanceTo(Vec3)`.

- [ ] Tests (one per rule, Italian message checked by substring): non-finite number; scale 0.01 and 5; outside room (x = 4.5); under floor; inside keep-out (box at (0.5, 1.4, 0)); overlap of two boxes refused with canvas caps, allowed with `depthBuffer: true`; 65 entities; 9 panels; 25 ops; label 81 chars and with `\n`; unknown tileType; mesh refused while `caps.meshes == false`; any op on `core` or `room.x` by the agent.
- [ ] Implement, run, commit.

### Task 4: store and migrations

**Files:** Create `lib/features/workspace3d/scene/scene_codec.dart` (pure: migrate + encode/decode), `lib/features/workspace3d/data/workspace_store.dart` (dart:io); Tests `test/features/workspace3d/scene/scene_codec_test.dart`, `test/features/workspace3d/data/workspace_store_test.dart`, fixtures in `test/features/workspace3d/fixtures/`.

**Interfaces — Produces:**
- `const kSceneSchemaVersion = 1`; `Map<String, Object?> migrate(Map<String, Object?>)` throws `NewerSchemaException` / `FormatException`.
- `class WorkspaceStore { WorkspaceStore({String? home}); Future<WorkspaceLoad> load(); Future<void> save(WorkspaceState); Future<void> log(String author, String reason, Map event); }`
  root `<home>/.brainiac/workspace3d/`; files `state.json` (`{schemaVersion, seq, layers:[{id, enabled}]}`), `user.json`, `layers/<id>.json`, `oplog.jsonl` (`{seq, at, author, reason, event}`).
- `class WorkspaceLoad { WorkspaceState state; List<String> notices; bool readOnly; }` — `readOnly` true for a newer schema (save refuses).
- Writes: temp file + rename; one writer at a time (calls chained on one `Future`); symlink anywhere on the path → refuse with notice; invalid file → renamed `*.bad-<epochMs>`, its layer skipped, notice added.

- [ ] Tests: missing dir → empty state, no files written; save→load round-trip; truncated `user.json` renamed and notice; newer `schemaVersion` → readOnly, file untouched, save throws `StateError`; symlinked root refused; concurrent saves both land in order; oplog appends one JSON per line.
- [ ] Implement, run, commit.

### Task 5: provider + R1 draws the scene

**Files:** Create `lib/features/workspace3d/providers/workspace_scene_provider.dart`, `render/shape_mesh.dart`, `render/scene_painter.dart`; Modify `screens/workspace3d_screen.dart`; Tests `test/features/workspace3d/render/shape_mesh_test.dart`, `render/scene_painter_test.dart`, update `workspace3d_screen_test.dart`.

**Interfaces:**
- Consumes: `resolve`, `validateScene`, `WorkspaceStore`.
- Produces: `workspaceStoreProvider` (overridable), `workspaceSceneProvider = StateNotifierProvider<WorkspaceSceneController, WorkspaceSceneView>`; `WorkspaceSceneView{ResolvedScene scene; List<String> notices; bool loading}`; on load, entities with validation issues are dropped from what is drawn and listed in `notices`.
- `List<Tri> shapeTris(Shape, Placement)` (`Tri{Vec3 a, b, c, normal}`), outward normals; segments: cylinder 24, sphere 16×10, torus 20×10.
- `R1Support r1Support(SceneComponent c)` — exhaustive switch: placement/shape/finish → drawn, panel/mesh → placeholder (0.5 m box, label), label/binding/unknown → ignored. Contract test enumerates every subclass.
- `ScenePainter{camera, entities, nearerThanCore: bool}`: back-face cull per triangle, skip triangles with a vertex behind the near plane, entities sorted far→near by centre depth, triangles inside an entity sorted far→near; flat Lambert shading `base * (0.35 + 0.65 * max(0, n·l))` + emissive; one `drawVertices` per frame. Two painters: entities farther than the Core under the Core widget, nearer ones above it.

- [ ] Tests: box → 12 tris, normals outward; contract switch covers all kinds; painter splits by Core depth; screen shows a notice line when the store reports one; screen with a fixture scene paints (no exceptions).
- [ ] Implement, run, commit.

### Task 6: write ban + docs

**Files:** Modify `lib/features/ai_assistant/models/execution_policy.dart` (`check`), `test/features/ai_assistant/execution_policy_test.dart` (or the existing policy test file), spec «Tappe» (M1 ✅, snapshots dropped: state files are the snapshot), `.claude/CLAUDE.md` Mappa line for `workspace3d`.

- [ ] Test: `write_file` to `<home>/.brainiac/workspace3d/user.json`, and to `<project>/../../.brainiac/workspace3d/x`, are denied with message containing «stanza 3D»; a project's own `.brainiac/memory.md` rules unchanged.
- [ ] Implement: lexical ban — any resolved path whose segments contain `.brainiac` followed by `workspace3d` is denied before the allowed-paths check.
- [ ] Three gates, commit.
