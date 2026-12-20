# La chiave API nel pannello «Motore AI» — piano

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** incollare la chiave del servizio cloud nel pannello «Motore AI» e salvarla nel `.env` del progetto con «Salva».

**Architecture:** un campo nel `ProjectEnginePanel`; il salvataggio riusa `writeProjectEnv` e `EnvGitOps` del pannello «Variabili d'ambiente»; la regola dei caratteri ammessi diventa una funzione sola, usata dal ponte e dal pannello.

**Tech Stack:** Flutter (material_ui), Riverpod, flutter_test.

**Spec:** `docs/superpowers/specs/2026-11-23-engine-panel-api-key-design.md`

## Global Constraints

- La chiave non si mostra mai salvata, non si logga, non va fuori dal `.env`.
- Widget da `package:material_ui/material_ui.dart`; dialoghi dal guscio `RoomDialog`/`roomConfirm`.
- Gate: `dart format lib test && flutter analyze && flutter test`.

## Review Focus

1. Una chiave scritta e il servizio cambiato prima di «Salva»: non deve finire sotto il nome della variabile dell'altro servizio.
2. «Salva» quando il consenso «Ho capito» manca: la chiave non si scrive a metà (prima tutti i controlli, poi le scritture).
3. Un `.env` tracciato da git: la chiave non si salva finché non smette di esserlo.

---

### Task 1: Il campo della chiave

**Files:**
- Modify: `lib/core/services/cloud/cloud_provider.dart` (`isSendableKey`), `lib/core/services/cloud/cloud_bridge_adapter.dart` (la usa)
- Create: `lib/features/ai_assistant/widgets/project/env_untrack_prompt.dart` (`confirmUntrackEnv`)
- Modify: `lib/features/ai_assistant/widgets/project/project_env_panel.dart` (la usa), `lib/features/ai_assistant/widgets/project/project_engine_panel.dart`
- Test: `test/features/ai_assistant/widgets/project_engine_panel_test.dart`, `test/core/services/cloud/cloud_provider_test.dart`

**Interfaces:**
- `bool isSendableKey(String key)` — ASCII stampabile, senza spazi.
- `Future<bool> confirmUntrackEnv(BuildContext context)`.
- `ProjectEnginePanel({..., EnvGitOps gitOps = const ProcessEnvGitOps(), Future<void> Function(Uri)? openUrl})`.
- Chiavi: `engine-key`, `engine-key-show`, `engine-key-link`, `engine-untrack`.

- [ ] **Step 1: Test.** Salvare scrive `NOME=chiave` nel `.env` e lo mette nel `.gitignore`; caratteri invisibili rifiutati; `.env` tracciato blocca e «Smetti di tracciarlo» sblocca; «Verifica» prova la chiave scritta; cambiare servizio svuota il campo; la chiave salvata non compare; «Crea una chiave» apre `keysUrl`; nessun suggerimento né correzione; senza «Ho capito» non si scrive niente.
- [ ] **Step 2:** `flutter test test/features/ai_assistant/widgets/project_engine_panel_test.dart`. Atteso: FAIL.
- [ ] **Step 3: Implementa.**
- [ ] **Step 4:** gate completi. Atteso: PASS.
- [ ] **Step 5: Commit** `feat(cloud): paste a service's API key in the engine panel`.
