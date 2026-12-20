# Project Memory & Skills Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Memory persistente e Skills riusabili per progetto, iniettate nel contesto di chat e agent, con pannelli dal menu ⋯.

**Architecture:** Due servizi specchio di `ProjectRulesService` (file canonici sotto `.brainiac/`, IO sync difensivo, blocchi cappati); iniezione nei due siti esistenti (`_projectContextFor` e callback `rulesBlock`); pannelli FloatingPanel come il rules panel; prefill del composer via `StateProvider` ascoltato dalla `ChatInputBar`.

**Tech Stack:** Dart puro + Riverpod 2.x, zero dipendenze nuove.

**Spec:** `docs/superpowers/specs/2026-08-25-project-memory-skills-design.md`

## Global Constraints

- File canonici: `.brainiac/memory.md`, `.brainiac/skills/<slug>.md`. Slug = lowercase, spazi→`-`, filtro `[a-z0-9._-]`; MAI testo libero nei nomi file.
- Cap iniezione: memory 4000 char, skills index 1500 char. Blocco vuoto (stringa vuota) quando non c'è contenuto.
- Letture difensive → vuoto; salvataggi best-effort (pattern ProjectRulesService, IO sync).
- Gate per task: `dart format` + `flutter analyze` + test mirati verdi.

---

### Task 1: servizi

**Files:**
- Create: `lib/features/ai_assistant/services/project_memory_service.dart`
- Create: `lib/features/ai_assistant/services/project_skills_service.dart`
- Test: `test/features/ai_assistant/project_memory_service_test.dart`, `test/features/ai_assistant/project_skills_service_test.dart`

**Interfaces (Produces):**
```dart
class ProjectMemoryService {
  static const int maxInjectedChars = 4000;
  const ProjectMemoryService();
  File canonicalFile(String projectPath); // <p>/.brainiac/memory.md
  String read(String projectPath);        // '' se assente/errore
  void save(String projectPath, String content);
  void append(String projectPath, String fact, {DateTime? now}); // "- [YYYY-MM-DD] fact\n"
  String projectMemoryBlock(String projectPath); // '' se vuota; header PROJECT MEMORY + nota "update .brainiac/memory.md via write_file"
}

class ProjectSkill { final String name; final String path; final String content; }
class ProjectSkillsService {
  static const int maxIndexChars = 1500;
  const ProjectSkillsService();
  Directory skillsDir(String projectPath); // <p>/.brainiac/skills
  static String slugify(String name);      // 'Fix CI Rossa!' -> 'fix-ci-rossa'
  List<ProjectSkill> list(String projectPath); // *.md ordinati per nome
  String? readSkill(String projectPath, String name);
  bool save(String projectPath, String name, String content); // false se slug vuoto
  void delete(String projectPath, String name);
  String skillsIndexBlock(String projectPath); // '' se nessuna; "PROJECT SKILLS...\n- <name>: <prima riga non vuota>"
}
```

- [ ] Step 1: test memory — read su progetto vuoto = ''; save/read roundtrip; append due fatti → righe `- [2026-08-25] fatto` in coda al contenuto esistente; block vuoto quando file assente/blank; block contiene header e contenuto; cap: contenuto 5000 char → block troncato con `…[memory truncated]`.
- [ ] Step 2: test skills — slugify ('Fix CI Rossa!'→'fix-ci-rossa', '  '→'', 'déjà vu'→'dj-vu' o simile: solo charset ammesso); save crea `.brainiac/skills/fix-ci-rossa.md` e ritorna true; save con nome che slugifica a vuoto → false e nessun file; list ordinata per nome e ignora non-`.md`; readSkill/delete; index block con nome + prima riga, vuoto senza skill, cap.
- [ ] Step 3: FAIL → implementa entrambi (pattern ProjectRulesService, sync IO) → PASS.
- [ ] Step 4: commit `feat(project): memory and skills services under .brainiac/`.

---

### Task 2: iniezione nel contesto

**Files:**
- Modify: `lib/features/ai_assistant/controllers/ai_chat_controller.dart` (`_projectContextFor` riga ~209 e callback `rulesBlock` riga ~320)
- Test: `test/features/ai_assistant/project_context_injection_test.dart`

`_projectContextFor` diventa: parti = [rules, memoryBlock, skillsIndex, brief] filtrate non-vuote, join `\n\n`. Il callback `rulesBlock` del provider: parti = [rules, memoryBlock, skillsIndex]. NB: `_projectContextFor` è top-level e testabile — esportarla? È privata: aggiungere una funzione pubblica `String projectAssistantContext(String path)` in un nuovo `services/project_context.dart` usata da entrambi i siti (rules+memory+skills; il brief resta nel chiamante agent). Testare quella.

- [ ] Step 1: test — dir temp con `.brainiac/rules.md`, `memory.md`, `skills/deploy.md`: `projectAssistantContext` contiene i tre blocchi nell'ordine rules→memory→skills; con la sola memory → solo quel blocco, niente header vuoti.
- [ ] Step 2: FAIL → implementare + cablare i due siti → PASS + `flutter test test/features/ai_assistant/` verde (regressioni chat).
- [ ] Step 3: commit `feat(project): memory + skills index injected into chat and agent context`.

---

### Task 3: UI — pannelli, menu ⋯, prefill composer

**Files:**
- Create: `lib/features/ai_assistant/widgets/project/project_memory_panel.dart` (specchio del rules panel: textarea + Salva + hint percorso)
- Create: `lib/features/ai_assistant/widgets/project/project_skills_panel.dart` (lista ⇄ editor inline; Usa/Modifica/Elimina/Nuova)
- Modify: `lib/features/ai_assistant/controllers/ai_chat_controller.dart` (aggiungi `composerPrefillProvider = StateProvider<String?>((ref) => null);` accanto a `activeProjectProvider`)
- Modify: `lib/features/ai_assistant/widgets/chat/chat_input_bar.dart` (in `build` dello state: `ref.listen(composerPrefillProvider, ...)` → set text+selection a fine testo, azzera provider)
- Modify: `lib/features/dashboard/screens/project_detail_screen.dart` (costanti `_pMemory`/`_pSkills`, case nel PopupMenu, due FloatingPanel come `_pRules` ~riga 509)
- Test: `test/features/ai_assistant/project_memory_panel_test.dart`, `project_skills_panel_test.dart`

«Usa» nel pannello skills: `ref.read(composerPrefillProvider.notifier).state = skill.content;` (il pannello è Consumer). Il FloatingPanel delle skills su project detail convive con la chat embedded nello stesso screen: il prefill arriva alla barra viva.

- [ ] Step 1: test memory panel — pump con dir temp, scrivi testo, tap Salva → `.brainiac/memory.md` contiene il testo.
- [ ] Step 2: test skills panel — «Nuova skill», nome 'Deploy Fly', contenuto, Salva → file `deploy-fly.md`; lista mostra 'deploy-fly'; tap «Usa» → `composerPrefillProvider` = contenuto.
- [ ] Step 3: FAIL → implementa (riusare lo stile del rules panel; HudTheme/AppColors coerenti) → PASS.
- [ ] Step 4: menu ⋯: sostituire le due voci disabled con `value: 'memory'` / `'skills'` + case che aggiunge `_pMemory`/`_pSkills` a `_floating`; due blocchi FloatingPanel con `ProjectMemoryPanel`/`ProjectSkillsPanel`.
- [ ] Step 5: `flutter analyze` + widget test verdi. Commit `feat(project): Memory & Skills panels wired into the ⋯ menu, skill→composer prefill`.

---

### Task 4: QA + merge + push

- [ ] Gate completi (`dart format` invariato, analyze 0, `flutter test` tutti, build linux) → merge `--no-ff` su main → graph → push → memoria sessione.
