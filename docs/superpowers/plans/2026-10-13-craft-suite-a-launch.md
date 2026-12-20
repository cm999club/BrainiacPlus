# Crafting Apps — A: catalogue and launch — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** BrainiacPlus knows the 12 Crafting Apps, shows them on a page with «Apri», and the agent can list them and open one (optionally with a file).

**Architecture:** A pure catalogue (`craft_suite.dart`) is the single source of the suite's ids, names, extensions and MCP facts. `CraftSuiteService` reads `flatpak list` and launches detached `flatpak run` processes through injected seams. A `StateNotifier` feeds the `/craft-apps` page; the agent tool `apps` reuses the same service, attended-only.

**Tech Stack:** Flutter (Linux), Riverpod `StateNotifier`, `package:path`, `dart:io` `Process.start(mode: detached)`, flutter_test.

**Spec:** `docs/superpowers/specs/2026-10-13-craft-suite-design.md` (sections «Shared catalogue» and «A — Launch»).

## Global Constraints

- Branch `feat/craft-apps-launch`; at the end `merge --no-ff` into `main` (only when no other BrainiacPlus session is mid-merge — check `git log main` first).
- Gates before "done": `dart format lib test && flutter analyze && flutter test` — all green. `dart format` output is authoritative: commit the formatted file even if it differs from the plan's text.
- Locked, never touched: `lib/main.dart`, `pubspec.yaml`, `go_backend/.env`, `android/app/build.gradle.kts`.
- UI copy is inline Italian; no `print`/`debugPrint`; no shell strings for processes (argv only).
- Text colours: white text alpha ≥ 0.55 (`test/core/theme/text_contrast_guard_test.dart`).
- Commits: semantic English, scope `craft_apps`, what + why, ending with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- The `apps` tool must never run unattended (policy `appStateMutation` + null collaborators in background runs).
- Sidebar: measured during planning — one more row overflows the 722 px / textScale 1.15 test by 22 px, so Task 5 lands its **fallback** (entry from the Packages header).

---

### Task 1: Pure catalogue of the Crafting Apps suite

**Files:**
- Create: `lib/features/craft_apps/craft_suite.dart`. This is pure Dart. It imports only `dart:convert` and `package:path/path.dart`. `path: ^1.9.0` is already a direct dependency at `pubspec.yaml:31`.
- Test: `test/features/craft_apps/craft_suite_test.dart`
- Modify: none. `lib/features/craft_apps/` and `test/features/craft_apps/` do not exist yet. Checked at `fed4df96`.

**Interfaces:**
- Consumes: none. The task has no repo collaborators. The only package is `package:path/path.dart` as `p`, the same alias used in `lib/features/ai_assistant/services/agent_workspace.dart` and others.
- Produces (exactly as in the contract):
  - `enum CraftAppKind { app, launcher }`
  - `class CraftMcpProfile { const CraftMcpProfile({required List<String> allowedTools, List<String> extraArgs = const []}); }`
  - `class CraftApp { const CraftApp({required String id, required String name, required String labelIt, required String repo, Set<String> extensions = const {}, CraftAppKind kind = CraftAppKind.app, CraftMcpProfile? mcp}); String get flatpakId; String get cliName; }`
  - `const List<CraftApp> craftSuite`, `const CraftApp craftLauncher`, `const List<CraftApp> craftCatalogue = [...craftSuite, craftLauncher];`. The const spread compiles on the repo SDK (`sdk: ^3.10.8`, Flutter 3.44.0). I verified it in a scratch package with the repo's `analysis_options.yaml`, so no getter is needed.
  - `CraftApp? craftAppById(String id)`
  - `CraftApp? craftAppForFile(String path)`
  - `sealed class CraftAppMatch` / `CraftAppFound(this.app)` / `CraftAppAmbiguous(this.candidates)` / `CraftAppNotFound()`
  - `CraftAppMatch resolveCraftApp(String query)`
  - `class CraftInstall { const CraftInstall({required String version, required String installation}); }`
  - `Map<String, CraftInstall> parseFlatpakList(String stdout)`

Data note: there is no root flag in the catalogue. `vectorcraft-cli` and `wordcraft-cli` exit with «given twice» when `--automation-read-root` / `--automation-write-root` are repeated, and photocraft keeps only the last one, while BrainiacPlus has two project roots by default. The confinement is the Flatpak sandbox (`--filesystem=<root>` per root). vectorcraft carries `extraArgs: ['--headless']`, because without it the CLI first probes a GUI on `127.0.0.1:7979`; only the automation roots imply `--headless`, and none is passed. A comment on the entry records this. Extensions come from each `.desktop` `MimeType` plus the app's own project formats (`pcraft`, `scraft`, `deckcraft`, `vectorcraft`, `fcproj`, `ecproj`), so `apps open` finds the app for its own files.

- [ ] **Step 1: Write the failing test**

The test mirrors `test/features/ai_assistant/projects_tool_test.dart`: Italian test names, one `group` per function, `flutter_test`, and the same "esatto, poi case-insensitive, poi prefisso" / "l'ambiguità è un errore che nomina i candidati" shape used for `resolveProject`. The `parseFlatpakList` lines are real ones from `/usr/bin/flatpak list --app --columns=application,version,installation` on this workstation (flatpak 1.16.6).

Create `test/features/craft_apps/craft_suite_test.dart`:

```dart
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:flutter_test/flutter_test.dart';

/// Le id che il resto dell'app usa come chiavi (nome del server MCP,
/// chiave dello stato, `ai.storyteller.<id>`): l'ordine è quello delle
/// card e decide chi vince un'estensione contesa.
const _ids = [
  'photocraft',
  'vectorcraft',
  'filmcraft',
  'lightcraft',
  'pdfcraft',
  'effectcraft',
  'designcraft',
  'wordcraft',
  'soundcraft',
  'deckcraft',
  'cadcraft',
  'gridcraft',
];

void main() {
  group('catalogo', () {
    test('12 app, in ordine, con nomi ed etichette', () {
      expect(craftSuite.map((a) => a.id), orderedEquals(_ids));
      expect(
        craftSuite.map((a) => a.name),
        orderedEquals([
          'PhotoCraft',
          'VectorCraft',
          'FilmCraft',
          'LightCraft',
          'PdfCraft',
          'EffectCraft',
          'DesignCraft',
          'WordCraft',
          'SoundCraft',
          'DeckCraft',
          'CADCraft',
          'GridCraft',
        ]),
      );
      expect(craftSuite.first.labelIt, 'Fotoritocco');
      expect(craftSuite.last.labelIt, 'Fogli di calcolo');
      for (final app in craftSuite) {
        expect(app.labelIt.trim(), isNotEmpty, reason: app.id);
        expect(app.repo, 'storytold/${app.id}', reason: app.id);
        expect(app.kind, CraftAppKind.app, reason: app.id);
      }
    });

    test('il catalogo completo è la suite più il launcher, in coda', () {
      expect(craftCatalogue, hasLength(13));
      expect(craftCatalogue.take(12), orderedEquals(craftSuite));
      expect(craftCatalogue.last, same(craftLauncher));
      expect(craftLauncher.kind, CraftAppKind.launcher);
      expect(craftLauncher.repo, 'storytold/craft-launcher');
      expect(craftLauncher.extensions, isEmpty);
    });

    test(
      'id univoche, minuscole, al più 11 caratteri (tranne il launcher)',
      () {
        // 11 caratteri tengono «mcp__<id>__<tool>» entro i 64 dei nomi tool.
        final ids = craftCatalogue.map((a) => a.id).toList();
        expect(ids.toSet(), hasLength(ids.length));
        for (final app in craftSuite) {
          expect(app.id.length, lessThanOrEqualTo(11), reason: app.id);
          expect(app.id, matches(RegExp(r'^[a-z]+$')), reason: app.id);
        }
        expect(craftLauncher.id, 'artcraft-launcher');
      },
    );

    test('flatpakId e cliName derivano dall\'id', () {
      final photo = craftSuite.first;
      expect(photo.flatpakId, 'ai.storyteller.photocraft');
      expect(photo.cliName, 'photocraft-cli');
      expect(craftLauncher.flatpakId, 'ai.storyteller.artcraft-launcher');
    });

    test('estensioni minuscole, senza punto', () {
      for (final app in craftSuite) {
        for (final ext in app.extensions) {
          expect(ext, matches(RegExp(r'^[a-z0-9]+$')), reason: app.id);
        }
      }
    });

    test('ogni app ha un profilo MCP con allowlist, il launcher no', () {
      for (final app in craftSuite) {
        final mcp = app.mcp;
        expect(mcp, isNotNull, reason: app.id);
        expect(mcp!.allowedTools, isNotEmpty, reason: app.id);
        expect(
          mcp.allowedTools.toSet(),
          hasLength(mcp.allowedTools.length),
          reason: app.id,
        );
        for (final tool in mcp.allowedTools) {
          // Il nome che il modello vede deve stare nei 64 caratteri.
          expect(
            'mcp__${app.id}__$tool'.length,
            lessThanOrEqualTo(64),
            reason: '${app.id}/$tool',
          );
        }
      }
      expect(craftLauncher.mcp, isNull);
    });

    test('solo vectorcraft ha argomenti MCP fissi, ed è --headless', () {
      // Senza, la CLI cerca prima la GUI su 127.0.0.1:7979. Nessun flag di
      // root: la CLI ne accetta una sola e BrainiacPlus ne ha due.
      final extra = {for (final a in craftSuite) a.id: a.mcp!.extraArgs};
      expect(extra, {
        'photocraft': <String>[],
        'vectorcraft': ['--headless'],
        'filmcraft': <String>[],
        'lightcraft': <String>[],
        'pdfcraft': <String>[],
        'effectcraft': <String>[],
        'designcraft': <String>[],
        'wordcraft': <String>[],
        'soundcraft': <String>[],
        'deckcraft': <String>[],
        'cadcraft': <String>[],
        'gridcraft': <String>[],
      });
    });
  });

  group('craftAppById', () {
    test('trova per id senza badare alle maiuscole, launcher compreso', () {
      expect(craftAppById('gridcraft')?.name, 'GridCraft');
      expect(craftAppById('PHOTOCRAFT')?.id, 'photocraft');
      expect(craftAppById('CadCraft')?.name, 'CADCraft');
      expect(craftAppById('ArtCraft-Launcher'), same(craftLauncher));
    });

    test('un id che non c\'è è null', () {
      expect(craftAppById('inkscape'), isNull);
      expect(craftAppById(''), isNull);
      // Il nome non è l'id: «ArtCraft Launcher» ha uno spazio.
      expect(craftAppById('ArtCraft Launcher'), isNull);
    });
  });

  group('craftAppForFile', () {
    test('sceglie l\'app dall\'estensione', () {
      expect(craftAppForFile('/home/u/Immagini/foto.png')?.id, 'photocraft');
      expect(craftAppForFile('/home/u/Immagini/scatto.dng')?.id, 'lightcraft');
      expect(
        craftAppForFile('/home/u/Documenti/contratto.pdf')?.id,
        'pdfcraft',
      );
      expect(craftAppForFile('logo.svg')?.id, 'vectorcraft');
      expect(craftAppForFile('bilancio.xlsx')?.id, 'gridcraft');
    });

    test('il formato di progetto di un\'app porta a quell\'app', () {
      // Dichiarati dal MimeType del .desktop (o dall'help della CLI): senza,
      // `apps open` non saprebbe quale app aprire per questi file.
      expect(craftAppForFile('/home/u/copertina.pcraft')?.id, 'photocraft');
      expect(craftAppForFile('/home/u/brano.scraft')?.id, 'soundcraft');
      expect(craftAppForFile('/home/u/relazione.deckcraft')?.id, 'deckcraft');
      expect(craftAppForFile('/home/u/logo.vectorcraft')?.id, 'vectorcraft');
      expect(craftAppForFile('/home/u/montaggio.fcproj')?.id, 'filmcraft');
      expect(craftAppForFile('/home/u/titoli.ecproj')?.id, 'effectcraft');
      expect(craftAppForFile('/home/u/COPERTINA.PCRAFT')?.id, 'photocraft');
    });

    test('l\'estensione in maiuscolo vale come in minuscolo', () {
      expect(craftAppForFile('/home/u/IMG_0001.PNG')?.id, 'photocraft');
      expect(craftAppForFile('/home/u/DSC_0042.NEF')?.id, 'lightcraft');
    });

    test('conta solo l\'ultimo punto del nome del file', () {
      expect(
        craftAppForFile('/home/u/foto.vacanze/v2.1/scatto.finale.PNG')?.id,
        'photocraft',
      );
      // Il punto nella cartella non è un'estensione del file.
      expect(craftAppForFile('/home/u/foto.vacanze/LEGGIMI'), isNull);
    });

    test('senza estensione o con una sconosciuta è null', () {
      expect(craftAppForFile('Makefile'), isNull);
      expect(craftAppForFile('/home/u/.bashrc'), isNull);
      expect(craftAppForFile('archivio.'), isNull);
      expect(craftAppForFile('/home/u/archivio.zip'), isNull);
      expect(craftAppForFile(''), isNull);
    });

    test('ogni estensione porta alla prima app che la dichiara', () {
      // L'ordine del catalogo decide le estensioni contese.
      for (final app in craftSuite) {
        for (final ext in app.extensions) {
          final first = craftSuite.firstWhere(
            (a) => a.extensions.contains(ext),
          );
          expect(craftAppForFile('f.$ext'), same(first), reason: ext);
        }
      }
    });
  });

  group('resolveCraftApp', () {
    CraftApp found(String q) => (resolveCraftApp(q) as CraftAppFound).app;

    test('esatto, poi case-insensitive, poi prefisso', () {
      expect(found('gridcraft').id, 'gridcraft');
      expect(found('GridCraft').id, 'gridcraft');
      expect(found('GRIDCRAFT').id, 'gridcraft');
      expect(found('cadcraft').name, 'CADCraft');
      expect(found('grid').id, 'gridcraft');
      expect(found('  Photo ').id, 'photocraft');
    });

    test('l\'ambiguità è un errore che nomina i candidati', () {
      final match = resolveCraftApp('d');

      expect(match, isA<CraftAppAmbiguous>());
      expect(
        (match as CraftAppAmbiguous).candidates.map((a) => a.id),
        orderedEquals(['designcraft', 'deckcraft']),
      );
    });

    test('vuoto o sconosciuto è non trovato', () {
      expect(resolveCraftApp(''), isA<CraftAppNotFound>());
      expect(resolveCraftApp('   '), isA<CraftAppNotFound>());
      expect(resolveCraftApp('gimp'), isA<CraftAppNotFound>());
    });

    test('il launcher non è un\'app da aprire', () {
      expect(resolveCraftApp('artcraft-launcher'), isA<CraftAppNotFound>());
      expect(resolveCraftApp('ArtCraft Launcher'), isA<CraftAppNotFound>());
      expect(resolveCraftApp('artcraft'), isA<CraftAppNotFound>());
    });
  });

  group('parseFlatpakList', () {
    // Righe vere di `flatpak list --app --columns=application,version,installation`
    // (flatpak 1.16.6): separate da tab, senza intestazione fuori dal tty.
    const sample =
        'ai.storyteller.artcraft-launcher\t0.3.2\tuser\n'
        'ai.storyteller.cadcraft\t0.6.2\tuser\n'
        'ai.storyteller.gridcraft\t0.6.1\tuser\n'
        'ai.storyteller.photocraft\t0.8.2\tuser\n'
        'ai.storyteller.vectorcraft\t0.10.0\tuser\n'
        'io.github.nozwock.Packet.Devel\t0.6.1\tsystem\n';

    test('tiene solo le app della suite, con chiave l\'id', () {
      final installed = parseFlatpakList(sample);

      expect(
        installed.keys,
        unorderedEquals([
          'artcraft-launcher',
          'cadcraft',
          'gridcraft',
          'photocraft',
          'vectorcraft',
        ]),
      );
      expect(installed['vectorcraft']!.version, '0.10.0');
      expect(installed['vectorcraft']!.installation, 'user');
      expect(installed['artcraft-launcher']!.version, '0.3.2');
    });

    test('un ai.storyteller.* che non è nel catalogo resta fuori', () {
      final installed = parseFlatpakList(
        'ai.storyteller.musiccraft\t0.1.0\tuser\n'
        'ai.storyteller\t1.0\tuser\n',
      );

      expect(installed, isEmpty);
    });

    test('se c\'è sia in user sia in system vince user', () {
      // L'ordine di flatpak non è garantito: vale in entrambi i versi.
      final systemFirst = parseFlatpakList(
        'ai.storyteller.photocraft\t0.7.0\tsystem\n'
        'ai.storyteller.photocraft\t0.8.2\tuser\n',
      );
      final userFirst = parseFlatpakList(
        'ai.storyteller.photocraft\t0.8.2\tuser\n'
        'ai.storyteller.photocraft\t0.7.0\tsystem\n',
      );

      for (final installed in [systemFirst, userFirst]) {
        expect(installed['photocraft']!.version, '0.8.2');
        expect(installed['photocraft']!.installation, 'user');
      }
    });

    test('solo system resta system', () {
      final installed = parseFlatpakList(
        'ai.storyteller.pdfcraft\t0.7.1\tsystem\n',
      );

      expect(installed['pdfcraft']!.installation, 'system');
    });

    test('righe vuote, spazi in coda e CRLF non contano', () {
      final installed = parseFlatpakList(
        '\n'
        '   \n'
        'ai.storyteller.gridcraft\t0.6.1\tuser   \r\n'
        '  ai.storyteller.wordcraft\t0.6.1\tuser\t\n'
        '\n',
      );

      expect(installed.keys, unorderedEquals(['gridcraft', 'wordcraft']));
      expect(installed['gridcraft']!.installation, 'user');
      expect(installed['wordcraft']!.version, '0.6.1');
    });

    test('una colonna mancante non rompe il parse', () {
      final installed = parseFlatpakList('ai.storyteller.soundcraft\t0.6.1\n');

      expect(installed['soundcraft']!.version, '0.6.1');
      expect(installed['soundcraft']!.installation, '');
    });

    test('output vuoto è una mappa vuota', () {
      expect(parseFlatpakList(''), isEmpty);
    });
  });
}
```

- [ ] **Step 2: Run it, expect FAIL**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/features/craft_apps/craft_suite_test.dart
```

Expected: a compilation failure, because the library does not exist yet:

```
test/features/craft_apps/craft_suite_test.dart:1:8: Error: Error when reading 'lib/features/craft_apps/craft_suite.dart': No such file or directory
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
```

This is followed by `Undefined name 'craftSuite'` and similar errors, and the run ends with `Some tests failed.`

- [ ] **Step 3: Implementation**

Create `lib/features/craft_apps/craft_suite.dart`. The content below is already `dart format`-clean.

```dart
/// La suite «Crafting Apps» di ArtCraft: 12 app native installate come
/// Flatpak utente, più il launcher che le installa e aggiorna.
///
/// Catalogo puro (niente Flutter, niente I/O): lo leggono la pagina delle
/// app creative, il tool `apps` dell'agente e i preset MCP, così l'elenco
/// vive in un posto solo. Design:
/// `docs/superpowers/specs/2026-10-13-craft-suite-design.md`.
library;

import 'dart:convert';

import 'package:path/path.dart' as p;

enum CraftAppKind { app, launcher }

/// I fatti MCP di un'app: cosa il modello può chiamare e come si avvia.
class CraftMcpProfile {
  const CraftMcpProfile({
    required this.allowedTools,
    this.extraArgs = const [],
  });

  /// Lista + esegui + ispeziona + apri + salva: pochi KB invece delle
  /// centinaia di schemi che ogni server espone (lightcraft da solo 168 KB).
  final List<String> allowedTools;

  /// Argomenti dopo `mcp`. Solo flag documentati dalla CLI: soundcraft
  /// accetta in silenzio quelli sconosciuti. Nessun flag di confinamento
  /// (`--automation-*-root`): vectorcraft e wordcraft rifiutano il flag
  /// ripetuto e photocraft tiene solo l'ultimo, ma le root di progetto sono
  /// due. Il confine è il sandbox Flatpak (`--filesystem` per root).
  final List<String> extraArgs;
}

class CraftApp {
  const CraftApp({
    required this.id,
    required this.name,
    required this.labelIt,
    required this.repo,
    this.extensions = const {},
    this.kind = CraftAppKind.app,
    this.mcp,
  });

  /// 'photocraft': anche nome del server MCP, quindi corto (≤ 11 caratteri
  /// tengono `mcp__<id>__<tool>` entro i 64 dei nomi tool).
  final String id;

  /// 'PhotoCraft'
  final String name;

  /// 'Fotoritocco': lo scopo in una riga, in italiano.
  final String labelIt;

  /// 'storytold/photocraft' su GitHub, da dove arrivano i bundle.
  final String repo;

  /// Minuscole, senza punto.
  final Set<String> extensions;

  final CraftAppKind kind;

  /// Null per il launcher: non ha un server MCP.
  final CraftMcpProfile? mcp;

  String get flatpakId => 'ai.storyteller.$id';

  String get cliName => '$id-cli';
}

/// Le 12 app, nell'ordine delle card. Quando due app dichiarano la stessa
/// estensione vince la prima.
const List<CraftApp> craftSuite = [
  CraftApp(
    id: 'photocraft',
    name: 'PhotoCraft',
    labelIt: 'Fotoritocco',
    repo: 'storytold/photocraft',
    extensions: {
      'psd',
      'psb',
      'png',
      'jpg',
      'jpeg',
      'tif',
      'tiff',
      'webp',
      'gif',
      'bmp',
      'tga',
      'ico',
      'pnm',
      'pbm',
      'pgm',
      'ppm',
      'exr',
      'hdr',
      'avif',
      'qoi',
      'ora',
      'pdn',
      'pcraft',
    },
    mcp: CraftMcpProfile(
      allowedTools: [
        'command_list',
        'command_run',
        'doc_inspect',
        'doc_open',
        'doc_save',
      ],
    ),
  ),
  CraftApp(
    id: 'vectorcraft',
    name: 'VectorCraft',
    labelIt: 'Grafica vettoriale',
    repo: 'storytold/vectorcraft',
    extensions: {'svg', 'vectorcraft'},
    mcp: CraftMcpProfile(
      allowedTools: [
        'command_list',
        'command_run',
        'doc_inspect',
        'open_file',
        'save_file',
      ],
      // Senza `--headless` la CLI prova prima a collegarsi a una GUI già
      // aperta su 127.0.0.1:7979 (vectorcraft-cli --help). Solo le root di
      // automazione lo implicano, e qui non se ne passano.
      extraArgs: ['--headless'],
    ),
  ),
  CraftApp(
    id: 'filmcraft',
    name: 'FilmCraft',
    labelIt: 'Montaggio video',
    repo: 'storytold/filmcraft',
    extensions: {'fcproj', 'mp4', 'mov', 'mkv', 'webm'},
    mcp: CraftMcpProfile(
      allowedTools: [
        'command_list',
        'command_run',
        'doc_inspect',
        'project_inspect',
      ],
    ),
  ),
  CraftApp(
    id: 'lightcraft',
    name: 'LightCraft',
    labelIt: 'Sviluppo foto RAW',
    repo: 'storytold/lightcraft',
    extensions: {'dng', 'arw', 'cr2', 'cr3', 'nef', 'raf', 'orf', 'rw2', 'pef'},
    mcp: CraftMcpProfile(
      allowedTools: [
        'command_list',
        'command_run',
        'doc_inspect',
        'query_photos',
      ],
    ),
  ),
  CraftApp(
    id: 'pdfcraft',
    name: 'PdfCraft',
    labelIt: 'Documenti PDF',
    repo: 'storytold/pdfcraft',
    extensions: {'pdf'},
    mcp: CraftMcpProfile(
      allowedTools: [
        'doc_open',
        'doc_info',
        'text_extract',
        'doc_save',
        'command_list',
        'command_run',
      ],
    ),
  ),
  CraftApp(
    id: 'effectcraft',
    name: 'EffectCraft',
    labelIt: 'Motion graphics e compositing',
    repo: 'storytold/effectcraft',
    extensions: {'ecproj'},
    mcp: CraftMcpProfile(
      allowedTools: [
        'command_list',
        'command_run',
        'doc_inspect',
        'open_project',
        'save_project',
      ],
    ),
  ),
  CraftApp(
    id: 'designcraft',
    name: 'DesignCraft',
    labelIt: 'Impaginazione',
    repo: 'storytold/designcraft',
    mcp: CraftMcpProfile(
      allowedTools: [
        'list_commands',
        'execute',
        'inspect_document',
        'open_document',
        'save_document',
      ],
    ),
  ),
  CraftApp(
    id: 'wordcraft',
    name: 'WordCraft',
    labelIt: 'Videoscrittura',
    repo: 'storytold/wordcraft',
    extensions: {
      'docx',
      'docm',
      'dotx',
      'dotm',
      'doc',
      'dot',
      'odt',
      'rtf',
      'md',
      'tex',
    },
    mcp: CraftMcpProfile(
      allowedTools: [
        'list_commands',
        'execute',
        'inspect_document',
        'open_document',
        'save_document',
      ],
    ),
  ),
  CraftApp(
    id: 'soundcraft',
    name: 'SoundCraft',
    labelIt: 'Audio e mixaggio',
    repo: 'storytold/soundcraft',
    extensions: {'wav', 'aif', 'aiff', 'flac', 'mp3', 'mid', 'midi', 'scraft'},
    mcp: CraftMcpProfile(
      allowedTools: [
        'list_commands',
        'execute',
        'inspect_session',
        'open_session',
        'save_session',
      ],
    ),
  ),
  CraftApp(
    id: 'deckcraft',
    name: 'DeckCraft',
    labelIt: 'Presentazioni',
    repo: 'storytold/deckcraft',
    extensions: {'pptx', 'potx', 'ppsx', 'deckcraft'},
    mcp: CraftMcpProfile(
      allowedTools: [
        'list_commands',
        'run_command',
        'inspect_document',
        'open_presentation',
        'save_presentation',
      ],
    ),
  ),
  CraftApp(
    id: 'cadcraft',
    name: 'CADCraft',
    labelIt: 'Disegno CAD',
    repo: 'storytold/cadcraft',
    extensions: {'dxf', 'dwg'},
    mcp: CraftMcpProfile(
      allowedTools: [
        'list_commands',
        'execute',
        'inspect_drawing',
        'open',
        'save',
      ],
    ),
  ),
  CraftApp(
    id: 'gridcraft',
    name: 'GridCraft',
    labelIt: 'Fogli di calcolo',
    repo: 'storytold/gridcraft',
    extensions: {'xlsx', 'xlsm', 'xlsb', 'ods', 'csv', 'tsv'},
    mcp: CraftMcpProfile(
      allowedTools: [
        'list_commands',
        'execute_command',
        'inspect_workbook',
        'open_workbook',
        'save_workbook',
      ],
    ),
  ),
];

/// Il launcher installa e aggiorna le altre: si apre, ma non apre file e
/// non ha un server MCP.
const CraftApp craftLauncher = CraftApp(
  id: 'artcraft-launcher',
  name: 'ArtCraft Launcher',
  labelIt: 'Installa e aggiorna la suite',
  repo: 'storytold/craft-launcher',
  kind: CraftAppKind.launcher,
);

/// Tutto ciò che può risultare installato: la suite e, in coda, il launcher.
const List<CraftApp> craftCatalogue = [...craftSuite, craftLauncher];

/// L'app con [id] (maiuscole indifferenti), launcher compreso.
CraftApp? craftAppById(String id) {
  final q = id.trim().toLowerCase();
  for (final app in craftCatalogue) {
    if (app.id == q) return app;
  }
  return null;
}

/// L'app che apre [path], dall'estensione del nome del file: la prima
/// nell'ordine della suite. Null senza estensione o se nessuna la dichiara.
CraftApp? craftAppForFile(String path) {
  // p.extension guarda solo il nome del file («foto.vacanze/LEGGIMI» non ha
  // estensione) e non conta il punto iniziale dei file nascosti.
  final ext = p.extension(path).toLowerCase();
  if (ext.length < 2) return null;
  final bare = ext.substring(1);
  for (final app in craftSuite) {
    if (app.extensions.contains(bare)) return app;
  }
  return null;
}

/// L'esito della risoluzione di un nome di app.
///
/// L'ambiguità è un errore, non una scelta: come per i progetti
/// (`resolveProject`), un agente che indovina quale aprire sbaglia finestra.
sealed class CraftAppMatch {
  const CraftAppMatch();
}

class CraftAppFound extends CraftAppMatch {
  const CraftAppFound(this.app);
  final CraftApp app;
}

class CraftAppAmbiguous extends CraftAppMatch {
  const CraftAppAmbiguous(this.candidates);
  final List<CraftApp> candidates;
}

class CraftAppNotFound extends CraftAppMatch {
  const CraftAppNotFound();
}

/// Over craftSuite only (the launcher is not an "app to open with a file").
/// Matches id or name: exact, then case-insensitive, then prefix; two at one
/// level = ambiguous.
CraftAppMatch resolveCraftApp(String query) {
  final q = query.trim();
  if (q.isEmpty) return const CraftAppNotFound();
  final lower = q.toLowerCase();

  CraftAppMatch? level(bool Function(CraftApp app) hit) {
    final found = craftSuite.where(hit).toList();
    if (found.length == 1) return CraftAppFound(found.single);
    if (found.length > 1) return CraftAppAmbiguous(found);
    return null;
  }

  return level((a) => a.id == q || a.name == q) ??
      level((a) => a.id == lower || a.name.toLowerCase() == lower) ??
      level(
        (a) => a.id.startsWith(lower) || a.name.toLowerCase().startsWith(lower),
      ) ??
      const CraftAppNotFound();
}

/// Una riga di `flatpak list`: cosa c'è installato e dove.
class CraftInstall {
  const CraftInstall({required this.version, required this.installation});

  /// '0.8.2'
  final String version;

  /// 'user' | 'system' (whatever flatpak prints)
  final String installation;
}

const _flatpakPrefix = 'ai.storyteller.';

/// Parses `flatpak list --app --columns=application,version,installation`
/// (tab-separated, one app per line). Keeps only `ai.storyteller.*` whose
/// suffix is a catalogue id; key = CraftApp.id. If an app is in both user
/// and system, `user` wins.
Map<String, CraftInstall> parseFlatpakList(String stdout) {
  final out = <String, CraftInstall>{};
  for (final line in const LineSplitter().convert(stdout)) {
    final cols = line.trim().split('\t');
    final appId = cols.first.trim();
    if (!appId.startsWith(_flatpakPrefix)) continue;
    // L'id Flatpak è case-sensitive: niente craftAppById qui.
    final suffix = appId.substring(_flatpakPrefix.length);
    final app = craftCatalogue.where((a) => a.id == suffix).firstOrNull;
    if (app == null) continue;
    // Le app della suite si installano con --user: una copia di sistema
    // più vecchia non deve nascondere quella che il launcher aggiorna.
    if (out[app.id]?.installation == 'user') continue;
    out[app.id] = CraftInstall(
      version: cols.length > 1 ? cols[1].trim() : '',
      installation: cols.length > 2 ? cols[2].trim() : '',
    );
  }
  return out;
}
```

- [ ] **Step 4: Run, expect PASS**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && dart format lib/features/craft_apps test/features/craft_apps && flutter test test/features/craft_apps/craft_suite_test.dart
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter analyze lib/features/craft_apps/craft_suite.dart test/features/craft_apps/craft_suite_test.dart
```

Expected:
- `dart format` reports `Formatted 2 files (0 changed)`.
- The test run ends with `00:00 +26: All tests passed!`.
- `flutter analyze` prints `No issues found!`.

I verified all three against an identical copy built with the repo's `analysis_options.yaml` and `flutter_lints ^6.0.0`.

I also fed the live output of `/usr/bin/flatpak list --app --columns=application,version,installation` from this machine to `parseFlatpakList`. It returns all 13 entries (12 apps plus `artcraft-launcher`) and drops `io.github.nozwock.Packet.Devel`.

- [ ] **Step 5: Commit**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && git add lib/features/craft_apps/craft_suite.dart test/features/craft_apps/craft_suite_test.dart && git commit -m "$(cat <<'EOF'
feat(craft_apps): pure catalogue of the ArtCraft Crafting Apps suite

The launch page, the agent's `apps` tool and the MCP presets all need
the same facts about the 12 Flatpak apps plus their launcher: ids,
Italian labels, file extensions, MCP allowlists and extra argv. They
now live in one pure-Dart file instead of being repeated three times.

- craftSuite (card order, which also settles contested extensions;
  each app's own project format is included, so `apps open` finds the
  app for its own files), craftLauncher and craftCatalogue (const
  spread, Dart 3).
- craftAppById (case-insensitive, launcher included), craftAppForFile
  (extension of the file name only, case-insensitive).
- resolveCraftApp mirrors resolveProject: exact, then case-insensitive,
  then prefix, and ambiguity is an error naming the candidates. The
  launcher is not resolvable because it opens no files.
- parseFlatpakList reads `flatpak list --app --columns=...`, keeps
  only catalogue ids and lets a user install win over a system one
  (the suite is installed --user and the launcher updates that copy).

There is no app-level root flag: the CLIs take one folder per flag and
BrainiacPlus has two project roots, so the Flatpak sandbox is the
confinement. vectorcraft carries --headless, otherwise it probes a GUI
on 127.0.0.1:7979 first.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
EOF
)"
```

---

### Task 2: CraftSuiteService: list installed apps and launch them detached

**Files:**
- Create: `lib/features/craft_apps/craft_suite_service.dart`
- Test: `test/features/craft_apps/craft_suite_service_test.dart`
- Read, not modified:
  - `lib/core/services/process_runner.dart` provides `ProcessRunner`, `SystemProcessRunner`, `ProcessRunResult` (with `.ok`, `.combined`, `ProcessRunResult.ok(...)` and `ProcessRunResult.failed(...)`).
  - `pubspec.yaml:31` lists `path: ^1.9.0` as a direct dependency.
  - `lib/core/emulator/emulator_controller.dart:119-120` already uses the default detached start `Process.start(exe, args, mode: ProcessStartMode.detached)`.
  - `lib/core/services/ds4_control_service.dart` gives the shape for the injected `isLinux`, `pathExists` and `unavailableReason`.

**Interfaces:**
- Consumes (Task 1, `lib/features/craft_apps/craft_suite.dart`): `CraftApp` (`id`, `name`, `kind`, `flatpakId`), `CraftAppKind.launcher`, `craftLauncher`, `craftAppById(String)`, `CraftInstall({required String version, required String installation})`, `parseFlatpakList(String) → Map<String, CraftInstall>`.
- Produces (exact contract shapes):
  - `typedef StartDetached = Future<void> Function(String executable, List<String> args);`
  - `class CraftLaunchResult { const CraftLaunchResult.ok(this.message); const CraftLaunchResult.failed(this.message); final bool ok; final String message; }`
  - `class CraftSuiteService { CraftSuiteService({ProcessRunner? runner, StartDetached? startDetached, this.flatpakPath = '/usr/bin/flatpak', bool? isLinux, bool Function(String path)? pathExists, bool Function(String path)? isRegularFile}); final String flatpakPath; String? get unavailableReason; Future<Map<String, CraftInstall>> installed(); Future<CraftLaunchResult> launch(CraftApp app, {String? file, Map<String, CraftInstall>? installed}); }`
  - `class CraftSuiteException implements Exception { const CraftSuiteException(this.message); final String message; String toString() => message; }`

- [ ] **Step 1: Write the failing test**

The `FakeRunner` is copied from `test/core/platform/package_service_test.dart` (lines 7-26) and also records `timeout`. Test names are in Italian, like that file. `FakeStarter` is the injected `StartDetached`, so no window ever opens. The group «i default veri» runs the real defaults:
- a real temp folder and file for `isRegularFile`;
- a missing executable, for the `ProcessException` path;
- a `sleep 5` script standing in for flatpak, which proves the default start does not wait for the process to exit. It leaves a harmless detached `sleep` running for up to 5 s, the same pattern as `test/core/services/scaffold_runner_test.dart:193`.

Create `test/features/craft_apps/craft_suite_service_test.dart`:

```dart
import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Registra cosa è stato eseguito e risponde con l'esito che il test vuole.
class FakeRunner implements ProcessRunner {
  FakeRunner(this.result);

  ProcessRunResult result;
  String? executable;
  List<String>? args;
  Duration? timeout;
  int calls = 0;

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
  }) async {
    calls++;
    this.executable = executable;
    this.args = args;
    this.timeout = timeout;
    return result;
  }
}

/// Registra cosa sarebbe partito, senza aprire nessuna finestra.
class FakeStarter {
  String? executable;
  List<String>? args;
  int calls = 0;

  /// Se non è null, l'avvio lo lancia come farebbe Process.start.
  Object? error;

  Future<void> start(String executable, List<String> args) async {
    calls++;
    this.executable = executable;
    this.args = args;
    final e = error;
    if (e != null) throw e;
  }
}

/// Un flatpak che non risponde in tempo.
class _TimeoutRunner implements ProcessRunner {
  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
  }) async => throw TimeoutException('flatpak list', timeout);
}

const _listOutput =
    'ai.storyteller.gridcraft\t0.8.2\tuser\n'
    'ai.storyteller.photocraft\t0.9.0\tuser\n'
    'org.mozilla.firefox\t131.0\tsystem\n';

const _gridInstalled = {
  'gridcraft': CraftInstall(version: '0.8.2', installation: 'user'),
};

final gridcraft = craftAppById('gridcraft')!;

void main() {
  group('unavailableReason', () {
    test('fuori da Linux dice che non è il posto giusto', () {
      final service = CraftSuiteService(
        runner: FakeRunner(const ProcessRunResult.ok('')),
        isLinux: false,
        pathExists: (_) => true,
      );

      expect(service.unavailableReason, contains('Linux'));
    });

    test('senza flatpak nomina il percorso che ha cercato', () {
      final asked = <String>[];
      final service = CraftSuiteService(
        runner: FakeRunner(const ProcessRunResult.ok('')),
        isLinux: true,
        flatpakPath: '/opt/flatpak/bin/flatpak',
        pathExists: (path) {
          asked.add(path);
          return false;
        },
      );

      expect(service.unavailableReason, contains('/opt/flatpak/bin/flatpak'));
      expect(asked, ['/opt/flatpak/bin/flatpak']);
    });

    test('con flatpak presente non c\'è niente da dire', () {
      final service = CraftSuiteService(
        runner: FakeRunner(const ProcessRunResult.ok('')),
        isLinux: true,
        pathExists: (_) => true,
      );

      expect(service.unavailableReason, isNull);
    });
  });

  group('installed', () {
    late FakeRunner runner;
    late CraftSuiteService service;

    setUp(() {
      runner = FakeRunner(const ProcessRunResult.ok(_listOutput));
      service = CraftSuiteService(
        runner: runner,
        isLinux: true,
        pathExists: (_) => true,
      );
    });

    test('una sola chiamata a flatpak list, col percorso assoluto', () async {
      final installed = await service.installed();

      expect(runner.calls, 1);
      expect(runner.executable, '/usr/bin/flatpak');
      expect(runner.args, [
        'list',
        '--app',
        '--columns=application,version,installation',
      ]);
      expect(runner.timeout, const Duration(seconds: 20));
      // Firefox non è della suite: resta fuori.
      expect(installed.keys, unorderedEquals(['gridcraft', 'photocraft']));
      expect(installed['gridcraft']!.version, '0.8.2');
      expect(installed['gridcraft']!.installation, 'user');
    });

    test(
      'un exit diverso da 0 è un errore con quello che flatpak ha detto',
      () async {
        runner.result = const ProcessRunResult(
          exitCode: 1,
          stdout: 'Looking for matches…',
          stderr: 'error: No installations found',
        );

        await expectLater(
          service.installed(),
          throwsA(
            isA<CraftSuiteException>().having(
              (e) => e.message,
              'message',
              allOf(
                contains('codice 1'),
                contains('Looking for matches…'),
                contains('No installations found'),
              ),
            ),
          ),
        );
      },
    );

    test('un flatpak che non risponde è lo stesso tipo di errore', () async {
      final slow = CraftSuiteService(
        runner: _TimeoutRunner(),
        isLinux: true,
        pathExists: (_) => true,
      );

      await expectLater(slow.installed(), throwsA(isA<CraftSuiteException>()));
    });

    test('non disponibile: mappa vuota, e flatpak non parte', () async {
      final offLinux = CraftSuiteService(
        runner: runner,
        isLinux: false,
        pathExists: (_) => true,
      );

      expect(await offLinux.installed(), isEmpty);
      expect(runner.calls, 0);
    });
  });

  group('launch', () {
    late FakeRunner runner;
    late FakeStarter starter;
    late List<String> checked;
    late bool regular;
    late CraftSuiteService service;

    setUp(() {
      runner = FakeRunner(const ProcessRunResult.ok(_listOutput));
      starter = FakeStarter();
      checked = [];
      regular = true;
      service = CraftSuiteService(
        runner: runner,
        startDetached: starter.start,
        isLinux: true,
        pathExists: (_) => true,
        isRegularFile: (path) {
          checked.add(path);
          return regular;
        },
      );
    });

    test('senza file: flatpak run <id>, staccato', () async {
      final result = await service.launch(gridcraft, installed: _gridInstalled);

      expect(result.ok, isTrue);
      expect(result.message, 'Aperta GridCraft');
      expect(starter.calls, 1);
      expect(starter.executable, '/usr/bin/flatpak');
      expect(starter.args, ['run', 'ai.storyteller.gridcraft']);
      expect(checked, isEmpty);
    });

    test('con file: --file-forwarding e il percorso tra @@', () async {
      final result = await service.launch(
        gridcraft,
        file: '/abs/x.xlsx',
        installed: _gridInstalled,
      );

      expect(result.ok, isTrue);
      expect(result.message, 'Aperta GridCraft con x.xlsx');
      expect(starter.args, [
        'run',
        '--file-forwarding',
        'ai.storyteller.gridcraft',
        '@@',
        '/abs/x.xlsx',
        '@@',
      ]);
      expect(checked, ['/abs/x.xlsx']);
    });

    test('un percorso relativo diventa assoluto e normalizzato', () async {
      final expected = p.join(p.current, 'conti.xlsx');

      final result = await service.launch(
        gridcraft,
        file: 'fogli/../conti.xlsx',
        installed: _gridInstalled,
      );

      expect(result.ok, isTrue);
      expect(checked, [expected]);
      expect(starter.args, [
        'run',
        '--file-forwarding',
        'ai.storyteller.gridcraft',
        '@@',
        expected,
        '@@',
      ]);
    });

    test('la mappa passata basta: flatpak list non parte', () async {
      // Se il runner venisse chiamato, questo esito farebbe fallire l'avvio.
      runner.result = const ProcessRunResult.failed('non dovevi chiamarmi');

      final result = await service.launch(gridcraft, installed: _gridInstalled);

      expect(result.ok, isTrue);
      expect(runner.calls, 0);
      expect(starter.calls, 1);
    });

    test('senza mappa legge le app installate da sé', () async {
      final result = await service.launch(gridcraft);

      expect(result.ok, isTrue);
      expect(runner.calls, 1);
      expect(starter.args, ['run', 'ai.storyteller.gridcraft']);
    });

    test('il Launcher si apre senza file', () async {
      final result = await service.launch(
        craftLauncher,
        installed: const {
          'artcraft-launcher': CraftInstall(
            version: '0.3.2',
            installation: 'user',
          ),
        },
      );

      expect(result.ok, isTrue);
      expect(starter.args, ['run', 'ai.storyteller.artcraft-launcher']);
    });

    group('rifiuti: niente parte', () {
      test('app non installata', () async {
        final result = await service.launch(
          gridcraft,
          installed: const {
            'photocraft': CraftInstall(version: '0.9.0', installation: 'user'),
          },
        );

        expect(result.ok, isFalse);
        expect(result.message, contains('GridCraft non è installata'));
        expect(starter.calls, 0);
      });

      test('un file che non c\'è, o non è un file normale', () async {
        regular = false;

        final result = await service.launch(
          gridcraft,
          file: '/abs/manca.xlsx',
          installed: _gridInstalled,
        );

        expect(result.ok, isFalse);
        expect(result.message, contains('/abs/manca.xlsx'));
        expect(starter.calls, 0);
      });

      test(
        'il Launcher non apre file, e il file non si guarda nemmeno',
        () async {
          final result = await service.launch(
            craftLauncher,
            file: '/abs/x.xlsx',
            installed: const {
              'artcraft-launcher': CraftInstall(
                version: '0.3.2',
                installation: 'user',
              ),
            },
          );

          expect(result.ok, isFalse);
          expect(result.message, contains('ArtCraft Launcher'));
          expect(checked, isEmpty);
          expect(starter.calls, 0);
        },
      );

      test('servizio non disponibile: né list né avvio', () async {
        final offLinux = CraftSuiteService(
          runner: runner,
          startDetached: starter.start,
          isLinux: false,
          pathExists: (_) => true,
        );

        final result = await offLinux.launch(gridcraft);

        expect(result.ok, isFalse);
        expect(result.message, contains('Linux'));
        expect(runner.calls, 0);
        expect(starter.calls, 0);
      });

      test('se flatpak list fallisce non si avvia niente', () async {
        runner.result = const ProcessRunResult.failed('error: boom');

        final result = await service.launch(gridcraft);

        expect(result.ok, isFalse);
        expect(result.message, contains('error: boom'));
        expect(starter.calls, 0);
      });
    });

    test(
      'un avvio che lancia diventa un messaggio, non un\'eccezione',
      () async {
        starter.error = const ProcessException(
          '/usr/bin/flatpak',
          ['run', 'ai.storyteller.gridcraft'],
          'Permission denied',
          13,
        );

        final result = await service.launch(
          gridcraft,
          installed: _gridInstalled,
        );

        expect(result.ok, isFalse);
        expect(result.message, startsWith('Avvio non riuscito: '));
        expect(result.message, contains('Permission denied'));
      },
    );
  });

  group('i default veri', () {
    late Directory dir;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('craft_suite_service_');
    });

    tearDown(() {
      dir.deleteSync(recursive: true);
    });

    test('una cartella non è un file da aprire, un file sì', () async {
      final starter = FakeStarter();
      final service = CraftSuiteService(
        startDetached: starter.start,
        isLinux: true,
        pathExists: (_) => true,
      );
      final sheet = File(p.join(dir.path, 'conti.xlsx'))..writeAsStringSync('');

      final onDir = await service.launch(
        gridcraft,
        file: dir.path,
        installed: _gridInstalled,
      );
      final onFile = await service.launch(
        gridcraft,
        file: sheet.path,
        installed: _gridInstalled,
      );

      expect(onDir.ok, isFalse);
      expect(onFile.ok, isTrue);
      expect(starter.calls, 1);
    });

    test('un eseguibile che non c\'è è un messaggio', () async {
      final service = CraftSuiteService(
        isLinux: true,
        flatpakPath: p.join(dir.path, 'flatpak'),
        // Il controllo di disponibilità passa: si vuole arrivare all'avvio.
        pathExists: (_) => true,
      );

      final result = await service.launch(gridcraft, installed: _gridInstalled);

      expect(result.ok, isFalse);
      expect(result.message, startsWith('Avvio non riuscito: '));
    });

    test('l\'avvio non aspetta che l\'app si chiuda', () async {
      // Un «flatpak» che resta aperto 5 secondi, come una finestra.
      final fake = File(p.join(dir.path, 'flatpak'))
        ..writeAsStringSync('#!/bin/sh\nexec sleep 5\n');
      Process.runSync('chmod', ['755', fake.path]);
      final service = CraftSuiteService(isLinux: true, flatpakPath: fake.path);
      final clock = Stopwatch()..start();

      final result = await service.launch(gridcraft, installed: _gridInstalled);

      expect(result.ok, isTrue);
      expect(clock.elapsed, lessThan(const Duration(seconds: 4)));
    });
  });
}
```

- [ ] **Step 2: Run it, expect FAIL**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/features/craft_apps/craft_suite_service_test.dart
```

Expected: the test file fails to load with `Error: Error when reading 'lib/features/craft_apps/craft_suite_service.dart': No such file or directory`, followed by `Method not found: 'CraftSuiteService'` and similar errors, then `Some tests failed.` This assumes Task 1's `craft_suite.dart` has already landed.

- [ ] **Step 3: Implementation**

Create `lib/features/craft_apps/craft_suite_service.dart`:

```dart
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/services/process_runner.dart';
import 'craft_suite.dart';

/// Starts a process that outlives the caller. Injectable so tests never open
/// a real window.
typedef StartDetached =
    Future<void> Function(String executable, List<String> args);

/// Outcome of opening a craft app, for the card's SnackBar and the agent.
class CraftLaunchResult {
  const CraftLaunchResult.ok(this.message) : ok = true;
  const CraftLaunchResult.failed(this.message) : ok = false;

  final bool ok;

  /// Italian, shown to the user or returned to the model as is.
  final String message;
}

/// `flatpak list` failed: the message carries what flatpak said.
class CraftSuiteException implements Exception {
  const CraftSuiteException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Lists and opens the ArtCraft suite, installed as user Flatpaks.
///
/// Same posture as [Ds4ControlService]: a fixed absolute executable (the
/// Flatpak exports `bin/` is not on PATH), argv lists and never a shell
/// string, and a refusal with a reason instead of an exception for the UI.
class CraftSuiteService {
  CraftSuiteService({
    ProcessRunner? runner,
    StartDetached? startDetached,
    this.flatpakPath = '/usr/bin/flatpak',
    bool? isLinux,
    bool Function(String path)? pathExists,
    bool Function(String path)? isRegularFile,
  }) : _runner = runner ?? const SystemProcessRunner(),
       _startDetached = startDetached ?? _startDetachedProcess,
       _isLinux = isLinux ?? Platform.isLinux,
       _pathExists = pathExists ?? ((path) => File(path).existsSync()),
       _isRegularFile = isRegularFile ?? _isRegularFileOnDisk;

  final String flatpakPath;

  final ProcessRunner _runner;
  final StartDetached _startDetached;
  final bool _isLinux;
  final bool Function(String path) _pathExists;
  final bool Function(String path) _isRegularFile;

  static const _listArgs = [
    'list',
    '--app',
    '--columns=application,version,installation',
  ];

  /// Only the spawn is awaited, never the exit: the app must outlive
  /// BrainiacPlus and never block a tool call (a detached process has no
  /// exitCode anyway). Awaiting the spawn turns a missing executable into a
  /// ProcessException that [launch] reports.
  static Future<void> _startDetachedProcess(
    String executable,
    List<String> args,
  ) async {
    await Process.start(executable, args, mode: ProcessStartMode.detached);
  }

  static bool _isRegularFileOnDisk(String path) =>
      FileSystemEntity.typeSync(path, followLinks: true) ==
      FileSystemEntityType.file;

  /// Why the suite cannot be listed or opened here, phrased for the user;
  /// null when it can.
  String? get unavailableReason {
    if (!_isLinux) return 'Le app creative funzionano solo su Linux.';
    if (!_pathExists(flatpakPath)) {
      return 'Flatpak non trovato in $flatpakPath: le app creative sono '
          'installate come Flatpak.';
    }
    return null;
  }

  /// The suite apps installed on this machine, keyed by [CraftApp.id].
  ///
  /// One `flatpak list` call. Empty when the service is unavailable; throws
  /// [CraftSuiteException] when flatpak fails or does not answer.
  Future<Map<String, CraftInstall>> installed() async {
    if (unavailableReason != null) return const <String, CraftInstall>{};
    final ProcessRunResult r;
    try {
      r = await _runner.run(
        flatpakPath,
        _listArgs,
        timeout: const Duration(seconds: 20),
      );
    } on Exception catch (e) {
      throw CraftSuiteException('flatpak list non ha risposto: $e');
    }
    if (!r.ok) {
      final said = r.combined;
      throw CraftSuiteException(
        'flatpak list è uscito con codice ${r.exitCode}'
        '${said.isEmpty ? '' : ': $said'}',
      );
    }
    return parseFlatpakList(r.stdout);
  }

  /// Opens [app] detached, optionally with [file].
  ///
  /// With a file it goes through `--file-forwarding … @@ <file> @@`, like the
  /// app's own `.desktop` entry: the document portal grants the sandbox that
  /// one file, so the app can read and save it on the host. [installed] is
  /// the map the caller already holds; when null it is read here.
  Future<CraftLaunchResult> launch(
    CraftApp app, {
    String? file,
    Map<String, CraftInstall>? installed,
  }) async {
    final reason = unavailableReason;
    if (reason != null) return CraftLaunchResult.failed(reason);
    if (file != null && app.kind == CraftAppKind.launcher) {
      return CraftLaunchResult.failed(
        '${app.name} non apre file: serve a installare e aggiornare la suite.',
      );
    }
    // The sandbox resolves paths on its own: hand it an absolute one.
    final target = file == null ? null : p.normalize(p.absolute(file));
    if (target != null && !_isRegularFile(target)) {
      return CraftLaunchResult.failed(
        'Non trovo il file $target (o non è un file normale).',
      );
    }
    final Map<String, CraftInstall> apps;
    try {
      apps = installed ?? await this.installed();
    } on CraftSuiteException catch (e) {
      return CraftLaunchResult.failed(
        'Non so se ${app.name} è installata: ${e.message}',
      );
    }
    if (!apps.containsKey(app.id)) {
      return CraftLaunchResult.failed('${app.name} non è installata.');
    }
    final args = target == null
        ? ['run', app.flatpakId]
        : ['run', '--file-forwarding', app.flatpakId, '@@', target, '@@'];
    try {
      await _startDetached(flatpakPath, args);
    } catch (e) {
      return CraftLaunchResult.failed('Avvio non riuscito: $e');
    }
    return CraftLaunchResult.ok(
      target == null
          ? 'Aperta ${app.name}'
          : 'Aperta ${app.name} con ${p.basename(target)}',
    );
  }
}
```

Two notes on behaviour:
- **Check order:** checks that start no process come first: unavailable, then launcher with a file, then the file itself. Only after those does the service call `installed()`, so a bad file never costs a `flatpak list`.
- **Default start, checked on this machine with Dart:**
  - A missing executable makes `Process.start(..., mode: ProcessStartMode.detached)` throw `ProcessException: No such file or directory`.
  - A running process returns in about 3 ms.
  - On a detached `Process`, `exitCode` throws `StateError`, so the code never awaits it.

- [ ] **Step 4: Run, expect PASS**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/features/craft_apps/craft_suite_service_test.dart
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && dart format --set-exit-if-changed lib/features/craft_apps/craft_suite_service.dart test/features/craft_apps/craft_suite_service_test.dart
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter analyze lib/features/craft_apps/craft_suite_service.dart test/features/craft_apps/craft_suite_service_test.dart
```

Expected:
- `00:0x +22: All tests passed!`
- format: `Formatted 2 files (0 changed)`
- analyze: `No issues found!`

These exact files were checked in a scratch copy of the package, against a stand-in for Task 1 built from the contract: 22 tests passed, the format check was clean, and analyze found no issues.

- [ ] **Step 5: Commit**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && git add lib/features/craft_apps/craft_suite_service.dart test/features/craft_apps/craft_suite_service_test.dart && git commit -m "$(cat <<'EOF'
feat(craft_apps): CraftSuiteService lists and launches the suite Flatpaks

One `flatpak list --app --columns=application,version,installation` call
gives the installed apps (CraftSuiteException with flatpak's own output
when it fails). launch() starts `flatpak run <id>` detached, or
`run --file-forwarding <id> @@ <abs file> @@` like the apps' .desktop
files, so the document portal grants the sandbox that one file: a plain
path outside its XDG folders would save "successfully" and never reach
the host. Argv only, absolute /usr/bin/flatpak (the exports bin/ is not
on PATH), and refusals with an Italian reason instead of exceptions: not
Linux, no flatpak, app not installed, file missing or not regular, a file
for the launcher. Only the spawn is awaited, so an app never blocks a
tool call and outlives BrainiacPlus.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
EOF
)"
```

---

### Task 3: Craft suite state controller and providers

**Files:**
- Create: `lib/features/craft_apps/craft_suite_provider.dart`
- Test: `test/features/craft_apps/craft_suite_provider_test.dart`
- No existing file is modified. The patterns this task copies, with the line anchors I checked:
  - `lib/features/packages/controllers/package_controller.dart:67-77`: fields before the constructor, and `onActivity` as a public final field.
  - `package_controller.dart:79-95`: the `if (!mounted) return;` guard after every await.
  - `package_controller.dart:149-159`: `_logOperation` builds `ActivityEntry(type: ActivityType.packages, title:, description:, timestamp: DateTime.now())`.
  - `package_controller.dart:180-186`: the provider wiring `onActivity: (entry) => ref.read(activityLogProvider.notifier).log(entry)`.
  - `lib/features/activity/models/activity_entry.dart:2`: `enum ActivityType { terminal, file, ai, automation, settings, packages }`.
  - `lib/features/activity/controllers/activity_log_controller.dart:22-25`: `activityLogProvider`.
  - `lib/features/ai_assistant/controllers/voice_capture_controller.dart:9-11`: a plain `Provider<Service>((ref) => Service())`.

**Interfaces:**
- Consumes (Task 1, `craft_suite.dart`): `CraftApp` (`.id`, `.name`), `CraftInstall({required String version, required String installation})`, `CraftApp? craftAppById(String id)` (test only).
- Consumes (Task 2, `craft_suite_service.dart`):
  - `CraftSuiteService({ProcessRunner? runner, StartDetached? startDetached, String flatpakPath = '/usr/bin/flatpak', bool? isLinux, bool Function(String)? pathExists, bool Function(String)? isRegularFile})`
  - `Future<Map<String, CraftInstall>> installed()`
  - `Future<CraftLaunchResult> launch(CraftApp app, {String? file, Map<String, CraftInstall>? installed})`
  - `String flatpakPath`
  - `CraftLaunchResult.ok(String)` / `.failed(String)`, with `.ok` and `.message`
  - `CraftSuiteException(String message)`
- Consumes (activity): `ActivityEntry`, `ActivityType.packages`, `activityLogProvider`.
- Produces:
  - `class CraftSuiteState { const CraftSuiteState({Map<String, CraftInstall> installed = const {}, bool loading = false, bool loaded = false, String? error}); bool isInstalled(CraftApp app); CraftSuiteState copyWith({Map<String, CraftInstall>? installed, bool? loading, bool? loaded, String? error, bool clearError = false}); }`
  - `final craftSuiteServiceProvider = Provider<CraftSuiteService>(...)`
  - `class CraftSuiteController extends StateNotifier<CraftSuiteState> { CraftSuiteController(CraftSuiteService service, {void Function(ActivityEntry)? onActivity}); Future<void> refresh(); Future<CraftLaunchResult> launch(CraftApp app, {String? file}); }`. The constructor does not start a load.
  - `final craftSuiteProvider = StateNotifierProvider<CraftSuiteController, CraftSuiteState>(...)`
- One addition to the contract: `launch` passes `state.installed` only when `loaded && error == null`. After a failed load it passes `null`, so the service checks for itself. Otherwise an old or empty list would refuse an app that is installed as «non installata».

- [ ] **Step 1: Write the failing test**

The fake service subclass, its result fields and the after-dispose test copy `test/features/packages/package_controller_test.dart:6-56` and `:209-220`. The `ProviderContainer` override with `addTearDown(c.dispose)` copies `test/features/ai_assistant/voice_capture_controller_test.dart:45-52`.

Create `test/features/craft_apps/craft_suite_provider_test.dart`:

```dart
import 'dart:async';

import 'package:brainiac_plus/features/activity/controllers/activity_log_controller.dart';
import 'package:brainiac_plus/features/activity/models/activity_entry.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_provider.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// One launch request as the service received it.
class LaunchCall {
  const LaunchCall(this.app, this.file, this.installed);
  final CraftApp app;
  final String? file;
  final Map<String, CraftInstall>? installed;
}

class FakeCraftSuiteService extends CraftSuiteService {
  Map<String, CraftInstall> installs = const {};

  /// When set, installed() throws it instead of answering.
  Object? installedError;

  /// When set, installed() waits on it: lets a test look at the state while
  /// the read is in flight, or dispose in the middle of it.
  Completer<Map<String, CraftInstall>>? installedGate;

  CraftLaunchResult launchResult = const CraftLaunchResult.ok(
    'Aperta PhotoCraft',
  );
  Completer<CraftLaunchResult>? launchGate;

  int installedCalls = 0;
  final launches = <LaunchCall>[];

  @override
  Future<Map<String, CraftInstall>> installed() async {
    installedCalls++;
    final gate = installedGate;
    if (gate != null) return gate.future;
    final error = installedError;
    if (error != null) throw error;
    return installs;
  }

  @override
  Future<CraftLaunchResult> launch(
    CraftApp app, {
    String? file,
    Map<String, CraftInstall>? installed,
  }) async {
    launches.add(LaunchCall(app, file, installed));
    final gate = launchGate;
    if (gate != null) return gate.future;
    return launchResult;
  }
}

const photoInstall = CraftInstall(version: '0.8.2', installation: 'user');
const gridInstall = CraftInstall(version: '0.5.0', installation: 'user');

void main() {
  final photocraft = craftAppById('photocraft')!;
  late FakeCraftSuiteService service;

  setUp(() => service = FakeCraftSuiteService());

  CraftSuiteController controllerWith({List<ActivityEntry>? log}) {
    final c = CraftSuiteController(service, onActivity: log?.add);
    addTearDown(c.dispose);
    return c;
  }

  group('CraftSuiteState', () {
    test('parte vuoto, fermo e mai caricato', () {
      const s = CraftSuiteState();

      expect(s.installed, isEmpty);
      expect(s.loading, isFalse);
      expect(s.loaded, isFalse);
      expect(s.error, isNull);
      expect(s.isInstalled(photocraft), isFalse);
    });

    test('isInstalled guarda l\'id dell\'app', () {
      const s = CraftSuiteState(installed: {'photocraft': photoInstall});

      expect(s.isInstalled(photocraft), isTrue);
    });

    test('copyWith tiene l\'errore finché non lo si pulisce', () {
      const s = CraftSuiteState(error: 'flatpak non risponde');

      expect(s.copyWith(loading: true).error, 'flatpak non risponde');
      expect(s.copyWith(clearError: true).error, isNull);
      expect(s.copyWith(error: 'altro').error, 'altro');
    });
  });

  group('refresh', () {
    test('il costruttore non carica: decide la schermata quando', () async {
      final c = controllerWith();
      await Future<void>.delayed(Duration.zero);

      expect(service.installedCalls, 0);
      expect(c.state.loaded, isFalse);
      expect(c.state.loading, isFalse);
    });

    test('riuscito: installed e loaded, errore pulito', () async {
      final c = controllerWith();
      service.installedError = const CraftSuiteException('flatpak: boom');
      await c.refresh();
      expect(c.state.error, isNotNull);

      service.installedError = null;
      service.installs = {'photocraft': photoInstall, 'gridcraft': gridInstall};
      await c.refresh();

      expect(c.state.installed, {
        'photocraft': photoInstall,
        'gridcraft': gridInstall,
      });
      expect(c.state.loaded, isTrue);
      expect(c.state.loading, isFalse);
      expect(c.state.error, isNull);
    });

    test(
      'fallito: testo dell\'errore, loaded, la lista di prima resta',
      () async {
        final c = controllerWith();
        service.installs = {'photocraft': photoInstall};
        await c.refresh();

        service.installedError = const CraftSuiteException(
          'flatpak list non riuscito: error: permission denied',
        );
        await c.refresh();

        expect(
          c.state.error,
          'flatpak list non riuscito: error: permission denied',
        );
        expect(c.state.loaded, isTrue);
        expect(c.state.loading, isFalse);
        // Un guasto di lettura non disinstalla niente: la lista buona resta.
        expect(c.state.installed, {'photocraft': photoInstall});
      },
    );

    test('un errore inatteso diventa comunque un testo', () async {
      final c = controllerWith();
      service.installedError = StateError('timeout');

      await c.refresh();

      expect(c.state.error, startsWith('Non riesco a leggere'));
      expect(c.state.error, contains('timeout'));
      expect(c.state.loaded, isTrue);
      expect(c.state.loading, isFalse);
    });

    test('loading è vero solo mentre la lettura è in volo', () async {
      final gate = Completer<Map<String, CraftInstall>>();
      service.installedGate = gate;
      final c = controllerWith();
      final seen = <bool>[];
      c.addListener((s) => seen.add(s.loading), fireImmediately: false);

      final pending = c.refresh();
      await Future<void>.delayed(Duration.zero);
      expect(c.state.loading, isTrue);
      expect(c.state.loaded, isFalse);

      gate.complete({'photocraft': photoInstall});
      await pending;

      expect(c.state.loading, isFalse);
      expect(c.state.loaded, isTrue);
      expect(seen, [true, false]);
    });
  });

  group('launch', () {
    test('prima del primo caricamento controlla il servizio', () async {
      final c = controllerWith();

      await c.launch(photocraft);

      expect(service.launches.single.installed, isNull);
    });

    test('dopo un caricamento passa la lista che ha già', () async {
      final c = controllerWith();
      service.installs = {'photocraft': photoInstall};
      await c.refresh();

      await c.launch(photocraft);

      expect(service.launches.single.installed, {'photocraft': photoInstall});
      // Niente seconda lettura di flatpak per un clic su «Apri».
      expect(service.installedCalls, 1);
    });

    test('dopo un caricamento fallito non si fida della lista', () async {
      final c = controllerWith();
      service.installedError = const CraftSuiteException('flatpak: boom');
      await c.refresh();

      await c.launch(photocraft);

      // La lista vuota di un errore direbbe «non installata» a torto:
      // meglio che il servizio guardi da sé.
      expect(service.launches.single.installed, isNull);
    });

    test('riuscito: passa il file e lascia una voce nel registro', () async {
      final logged = <ActivityEntry>[];
      final c = controllerWith(log: logged);
      service.launchResult = const CraftLaunchResult.ok(
        'Aperta PhotoCraft con foto.png',
      );

      final result = await c.launch(
        photocraft,
        file: '/home/u/Immagini/foto.png',
      );

      expect(result.ok, isTrue);
      expect(service.launches.single.app.id, 'photocraft');
      expect(service.launches.single.file, '/home/u/Immagini/foto.png');
      expect(logged, hasLength(1));
      expect(logged.single.type, ActivityType.packages);
      expect(logged.single.title, 'App creativa aperta');
      expect(logged.single.description, 'Aperta PhotoCraft con foto.png');
    });

    test(
      'rifiutato: il motivo torna a chi ha chiesto, niente registro',
      () async {
        final logged = <ActivityEntry>[];
        final c = controllerWith(log: logged);
        service.launchResult = const CraftLaunchResult.failed(
          'PhotoCraft non è installata.',
        );

        final result = await c.launch(photocraft);

        expect(result.ok, isFalse);
        expect(result.message, 'PhotoCraft non è installata.');
        expect(logged, isEmpty);
      },
    );
  });

  group('dopo dispose', () {
    test('una lettura in volo non scrive lo stato', () async {
      final gate = Completer<Map<String, CraftInstall>>();
      service.installedGate = gate;
      final c = CraftSuiteController(service);

      final pending = c.refresh();
      c.dispose();
      gate.complete({'photocraft': photoInstall});

      // Senza la guardia su mounted questo lanciava «Tried to use
      // CraftSuiteController after dispose»: flatpak list può durare più
      // della schermata che l'ha chiesto.
      await expectLater(pending, completes);
    });

    test('un avvio in volo finisce e non tocca il registro', () async {
      final gate = Completer<CraftLaunchResult>();
      service.launchGate = gate;
      final logged = <ActivityEntry>[];
      final c = CraftSuiteController(service, onActivity: logged.add);

      final pending = c.launch(photocraft);
      c.dispose();
      gate.complete(const CraftLaunchResult.ok('Aperta PhotoCraft'));

      final result = await pending;
      expect(result.ok, isTrue);
      expect(logged, isEmpty);
    });
  });

  group('provider', () {
    test(
      'craftSuiteProvider usa il servizio del container e registra',
      () async {
        service.installs = {'photocraft': photoInstall};
        final container = ProviderContainer(
          overrides: [craftSuiteServiceProvider.overrideWithValue(service)],
        );
        addTearDown(container.dispose);

        final controller = container.read(craftSuiteProvider.notifier);
        // Leggere il provider non lancia flatpak: lo fa la schermata.
        expect(service.installedCalls, 0);

        await controller.refresh();
        expect(
          container.read(craftSuiteProvider).isInstalled(photocraft),
          isTrue,
        );

        await controller.launch(photocraft);

        final log = container.read(activityLogProvider);
        expect(log, hasLength(1));
        expect(log.single.type, ActivityType.packages);
        expect(log.single.description, 'Aperta PhotoCraft');
      },
    );

    test('senza override il servizio è quello vero', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(
        container.read(craftSuiteServiceProvider).flatpakPath,
        '/usr/bin/flatpak',
      );
    });
  });
}
```

- [ ] **Step 2: Run it, expect FAIL**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/features/craft_apps/craft_suite_provider_test.dart
```

Expected: the test file fails to load. The compile errors are `Error when reading 'lib/features/craft_apps/craft_suite_provider.dart'` and then `Undefined name 'craftSuiteServiceProvider'`, `'CraftSuiteController' isn't a type`, `Undefined name 'craftSuiteProvider'`, and so on. The run ends with "Some tests failed." Tasks 1 and 2 have already created `craft_suite.dart` and `craft_suite_service.dart`, so only this task's file is missing.

- [ ] **Step 3: Implementation**

Create `lib/features/craft_apps/craft_suite_provider.dart`:

```dart
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../activity/controllers/activity_log_controller.dart';
import '../activity/models/activity_entry.dart';
import 'craft_suite.dart';
import 'craft_suite_service.dart';

/// What BrainiacPlus knows about the Crafting Apps suite on this machine.
class CraftSuiteState {
  const CraftSuiteState({
    this.installed = const {},
    this.loading = false,
    this.loaded = false,
    this.error,
  });

  /// Installed apps by [CraftApp.id], as `flatpak list` reported them.
  final Map<String, CraftInstall> installed;
  final bool loading;

  /// At least one load finished (success or error): before that «non
  /// installata» would be a guess, not a fact.
  final bool loaded;

  /// Why the last load failed. [installed] keeps the last good list.
  final String? error;

  bool isInstalled(CraftApp app) => installed.containsKey(app.id);

  /// Unlike `PackageManagerState`, the error survives a copy: a reload in
  /// flight must not hide why the previous one failed. Only [clearError]
  /// (a successful load) removes it.
  CraftSuiteState copyWith({
    Map<String, CraftInstall>? installed,
    bool? loading,
    bool? loaded,
    String? error,
    bool clearError = false,
  }) {
    return CraftSuiteState(
      installed: installed ?? this.installed,
      loading: loading ?? this.loading,
      loaded: loaded ?? this.loaded,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

final craftSuiteServiceProvider = Provider<CraftSuiteService>(
  (ref) => CraftSuiteService(),
);

/// One snapshot of the installed suite, shared by the Crafting Apps page and
/// the agent's `apps` tool, so a click on «Apri» does not run `flatpak list`
/// again.
class CraftSuiteController extends StateNotifier<CraftSuiteState> {
  final CraftSuiteService _service;

  /// Reports launches to the app-wide activity log.
  final void Function(ActivityEntry entry)? onActivity;

  /// Does not load: the page refreshes when it opens and on resume, and the
  /// agent tool must not spawn flatpak just by being wired.
  CraftSuiteController(this._service, {this.onActivity})
    : super(const CraftSuiteState());

  Future<void> refresh() async {
    if (!mounted) return;
    state = state.copyWith(loading: true);
    try {
      final installed = await _service.installed();
      if (!mounted) return;
      state = state.copyWith(
        installed: installed,
        loading: false,
        loaded: true,
        clearError: true,
      );
    } on CraftSuiteException catch (e) {
      if (!mounted) return;
      state = state.copyWith(loading: false, loaded: true, error: e.message);
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(
        loading: false,
        loaded: true,
        error: 'Non riesco a leggere le app installate: $e',
      );
    }
  }

  /// Hands the service the list already read, but only when the last load
  /// succeeded: after an error the list is stale (or empty) and would refuse
  /// an installed app as «non installata», so the service checks by itself.
  Future<CraftLaunchResult> launch(CraftApp app, {String? file}) async {
    final snapshot = mounted && state.loaded && state.error == null
        ? state.installed
        : null;
    final result = await _service.launch(app, file: file, installed: snapshot);
    // A refusal started nothing (the reason goes back to the caller); after
    // dispose the provider's ref is gone, the app is running anyway.
    if (result.ok && mounted) _logLaunch(result.message);
    return result;
  }

  /// Under «Pacchetti»: the suite is a set of installed Flatpaks, and its
  /// installs and updates land in the same category.
  void _logLaunch(String description) {
    onActivity?.call(
      ActivityEntry(
        type: ActivityType.packages,
        title: 'App creativa aperta',
        description: description,
        timestamp: DateTime.now(),
      ),
    );
  }
}

final craftSuiteProvider =
    StateNotifierProvider<CraftSuiteController, CraftSuiteState>((ref) {
      return CraftSuiteController(
        ref.read(craftSuiteServiceProvider),
        onActivity: (entry) =>
            ref.read(activityLogProvider.notifier).log(entry),
      );
    });
```

- [ ] **Step 4: Run, expect PASS**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && dart format lib/features/craft_apps/craft_suite_provider.dart test/features/craft_apps/craft_suite_provider_test.dart && flutter test test/features/craft_apps/craft_suite_provider_test.dart && flutter analyze lib/features/craft_apps/craft_suite_provider.dart test/features/craft_apps/craft_suite_provider_test.dart
```

Expected:
- `dart format`: 0 files changed (the code above is already in the formatter's output).
- `flutter test`: `+17: All tests passed!`
- `flutter analyze`: `No issues found!`

I checked this before writing the plan, in a scratch package with stubs of Tasks 1 and 2 built from the contract: 17/17 pass, analyze is clean, and the format is stable. I also broke the code on purpose to check that the tests notice:
- Without the `mounted` guards in `refresh`, the "una lettura in volo non scrive lo stato" test fails.
- Without `&& mounted` in `launch`, the "un avvio in volo finisce e non tocca il registro" test fails.

- [ ] **Step 5: Commit**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && git add lib/features/craft_apps/craft_suite_provider.dart test/features/craft_apps/craft_suite_provider_test.dart && git commit -F - <<'EOF'
feat(craft_apps): state controller for the Crafting Apps suite

CraftSuiteController keeps one snapshot of which ArtCraft apps flatpak
reports as installed and launches them through CraftSuiteService, so the
page and the agent's apps tool share it instead of each running
flatpak list. It does not load in its constructor (the page refreshes on
open and on resume), keeps the last good list when a refresh fails, and
hands that list to a launch only after a successful load, so a failed
read never refuses an installed app. Successful launches go to the
activity log under Pacchetti; refusals started nothing and are not
logged. No state write or log after dispose.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
EOF
```

---

### Task 4: The «App creative» page, the card and the `/craft-apps` route

**Files:**
- Create: `lib/features/craft_apps/widgets/craft_app_card.dart`
- Create: `lib/features/craft_apps/craft_apps_screen.dart`
- Modify: `lib/routes/app_routes.dart`. Import at line 11 (`import '../features/connections/connections_screen.dart';`). Constant at lines 69–70 (`/// Come collegare BrainiacPlus…` / `static const String connections = '/connections';`). `getRoutes()` entry at line 188 (`connections: (context) => ConnectionsScreen(),`).
- Test (create): `test/features/craft_apps/craft_apps_screen_test.dart`
- Test (modify): `test/routes/app_routes_test.dart`. Insert before line 18 (`test('le azioni verso schermate messe da parte non sono navigabili — '`). This file does not check a list of routes; it derives them from `AgentActionExecutor.navigableRoutes`. So a small explicit test is added here, and Task 5's `open_craft_apps` chip will also be covered by the existing loop.

**Interfaces:**
- Consumes (Task 1): `CraftApp`, `CraftAppKind`, `CraftInstall`, `craftSuite`, `craftLauncher`, `craftCatalogue`.
- Consumes (Task 2): `CraftSuiteService` (subclassed in the test, overriding `unavailableReason`, `installed()` and `launch(CraftApp app, {String? file, Map<String, CraftInstall>? installed})`), `CraftLaunchResult.ok/.failed`, `CraftSuiteException`.
- Consumes (Task 3): `craftSuiteServiceProvider` (`Provider<CraftSuiteService>`), `craftSuiteProvider` (`StateNotifierProvider<CraftSuiteController, CraftSuiteState>`), `CraftSuiteState.installed/.loading/.loaded/.error/.isInstalled(app)`, `CraftSuiteController.refresh()` and `.launch(CraftApp app, {String? file})`.
- Produces: `AppRoutes.craftApps = '/craft-apps'` plus its `getRoutes()` entry `craftApps: (context) => const CraftAppsScreen()`. `class CraftAppsScreen extends ConsumerStatefulWidget` with `const CraftAppsScreen({super.key})`. `class CraftAppCard extends StatelessWidget` with `{required CraftApp app, CraftInstall? install, String? disabledReason, VoidCallback? onOpen, List<Widget> extra = const []}`. Keys `ValueKey('craft-card-<id>')` on the card's root and `ValueKey('craft-open-<id>')` on «Apri».
- What this assumes from Task 3: `craftSuiteProvider` builds its controller from `ref.read(craftSuiteServiceProvider)`; a `ProviderScope` override reaches it either way. `refresh()` sets `loaded = true` after success and after error, and puts the `CraftSuiteException` message into `error` (the test uses `textContaining`, so a prefix is fine). The controller does not load on its own in its constructor, so `installed()` is called exactly once when the page opens.
- Verification so far: this section was run in a scratch copy of the repo with stubs written to the contract for Tasks 1–3. All 16 tests passed (13 screen/card, 3 routes), `flutter analyze` reported no issues, and `dart format` made no changes.

- [ ] **Step 1: Write the failing test**

This mirrors `test/features/connections/connections_screen_test.dart`: the 900×1400 view, `devicePixelRatio` 1.0, `addTearDown(tester.view.reset)`, and Italian test names that give the reason. The Esc test mirrors `test/core/widgets/page_nav_test.dart` (`pushPage` plus `sendKeyEvent(LogicalKeyboardKey.escape)`). The resume test mirrors `test/features/ai_assistant/observability/prom_history_test.dart:332-338`. The `ProviderScope(overrides: …)` style mirrors `test/features/dashboard/dashboard_panels_test.dart`.

Create `test/features/craft_apps/craft_apps_screen_test.dart`:

```dart
import 'package:brainiac_plus/features/craft_apps/craft_apps_screen.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_provider.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_service.dart';
import 'package:brainiac_plus/features/craft_apps/widgets/craft_app_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Il servizio vero lancia `flatpak list` su questa macchina: qui si
/// decide cosa risulta installato e come va un avvio.
class _FakeCraftService extends CraftSuiteService {
  _FakeCraftService({
    this.installs = const {},
    this.reason,
    this.launchResult = const CraftLaunchResult.ok('Aperta'),
    this.listError,
  });

  final Map<String, CraftInstall> installs;
  final String? reason;
  final CraftLaunchResult launchResult;
  final CraftSuiteException? listError;
  int installedCalls = 0;
  final launched = <CraftApp>[];

  @override
  String? get unavailableReason => reason;

  @override
  Future<Map<String, CraftInstall>> installed() async {
    installedCalls++;
    if (listError != null) throw listError!;
    return installs;
  }

  @override
  Future<CraftLaunchResult> launch(
    CraftApp app, {
    String? file,
    Map<String, CraftInstall>? installed,
  }) async {
    launched.add(app);
    return launchResult;
  }
}

const _photo = {
  'photocraft': CraftInstall(version: '0.8.2', installation: 'user'),
};

void main() {
  group('la pagina', () {
    Future<void> pump(WidgetTester tester, _FakeCraftService service) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [craftSuiteServiceProvider.overrideWithValue(service)],
          child: const MaterialApp(home: CraftAppsScreen()),
        ),
      );
      // Il primo frame chiede l'elenco; il secondo lo mostra.
      await tester.pumpAndSettle();
    }

    Finder card(String id) => find.byKey(ValueKey('craft-card-$id'));

    OutlinedButton openButton(WidgetTester tester, String id) =>
        tester.widget<OutlinedButton>(find.byKey(ValueKey('craft-open-$id')));

    testWidgets('una scheda per ognuna delle dodici app, e il Launcher per '
        'ultimo', (tester) async {
      await pump(tester, _FakeCraftService());

      expect(find.text('APP CREATIVE'), findsOneWidget);
      expect(craftCatalogue, hasLength(13));
      for (final app in craftCatalogue) {
        expect(card(app.id), findsOneWidget, reason: app.id);
        expect(
          find.descendant(of: card(app.id), matching: find.text(app.name)),
          findsOneWidget,
          reason: app.id,
        );
      }
      // Il Launcher non è una delle dodici: chiude la griglia.
      final launcher = tester.getTopLeft(card(craftLauncher.id));
      for (final app in craftSuite) {
        final other = tester.getTopLeft(card(app.id));
        expect(
          launcher.dy > other.dy ||
              (launcher.dy == other.dy && launcher.dx > other.dx),
          isTrue,
          reason: app.id,
        );
      }
    });

    testWidgets('installata: la versione e «Apri» acceso', (tester) async {
      await pump(tester, _FakeCraftService(installs: _photo));

      expect(
        find.descendant(of: card('photocraft'), matching: find.text('v0.8.2')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: card('photocraft'),
          matching: find.text('non installata'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: card('photocraft'), matching: find.text('Apri')),
        findsOneWidget,
      );
      expect(openButton(tester, 'photocraft').onPressed, isNotNull);
    });

    testWidgets('non installata: lo dice, e «Apri» è spento col motivo '
        'scritto sotto, invece di un grigio che sembra un guasto', (
      tester,
    ) async {
      await pump(tester, _FakeCraftService(installs: _photo));

      expect(
        find.descendant(
          of: card('gridcraft'),
          matching: find.text('non installata'),
        ),
        findsOneWidget,
      );
      expect(openButton(tester, 'gridcraft').onPressed, isNull);
      expect(
        find.descendant(
          of: card('gridcraft'),
          matching: find.text('Si installa dall\'ArtCraft Launcher.'),
        ),
        findsOneWidget,
      );
      // Il Launcher non si installa da sé: si scarica.
      expect(
        find.descendant(
          of: card(craftLauncher.id),
          matching: find.text('Si scarica da getartcraft.com/apps.'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('«Apri» avvia quell\'app; un avvio fallito lo dice in una '
        'SnackBar col motivo', (tester) async {
      final service = _FakeCraftService(
        installs: _photo,
        launchResult: const CraftLaunchResult.failed(
          'Avvio non riuscito: flatpak è uscito con 1',
        ),
      );
      await pump(tester, service);

      await tester.tap(find.byKey(const ValueKey('craft-open-photocraft')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 750));

      expect(service.launched.map((a) => a.id), ['photocraft']);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(
        find.text('Avvio non riuscito: flatpak è uscito con 1'),
        findsOneWidget,
      );
    });

    testWidgets('un avvio riuscito non apre una SnackBar: la finestra '
        'dell\'app è già la risposta', (tester) async {
      final service = _FakeCraftService(installs: _photo);
      await pump(tester, service);

      await tester.tap(find.byKey(const ValueKey('craft-open-photocraft')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 750));

      expect(service.launched, hasLength(1));
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('servizio non disponibile: il motivo detto una volta in '
        'alto, e nessuna scheda si può aprire', (tester) async {
      const reason = 'Le app creative sono Flatpak: qui non c\'è flatpak.';
      await pump(tester, _FakeCraftService(installs: _photo, reason: reason));

      expect(find.text(reason), findsOneWidget);
      expect(openButton(tester, 'photocraft').onPressed, isNull);
      expect(
        find.descendant(
          of: card('photocraft'),
          matching: find.text('Non avviabile: vedi l\'avviso in alto.'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('l\'elenco che non si legge è un errore visibile, non '
        'dodici «non installata» muti', (tester) async {
      await pump(
        tester,
        _FakeCraftService(
          listError: const CraftSuiteException('flatpak list non riuscito'),
        ),
      );

      expect(find.textContaining('flatpak list non riuscito'), findsOneWidget);
    });

    testWidgets('legge le app installate all\'apertura, con «Ricontrolla» e '
        'tornando alla finestra', (tester) async {
      final service = _FakeCraftService(installs: _photo);
      await pump(tester, service);
      expect(service.installedCalls, 1);

      await tester.tap(find.byTooltip('Ricontrolla'));
      await tester.pumpAndSettle();
      expect(service.installedCalls, 2);

      // Un'app installata dal Launcher mentre la pagina era aperta.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(service.installedCalls, 3);
    });

    testWidgets('Esc torna indietro', (tester) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            craftSuiteServiceProvider.overrideWithValue(_FakeCraftService()),
          ],
          child: MaterialApp(navigatorKey: navKey, home: const Text('below')),
        ),
      );
      navKey.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const CraftAppsScreen()),
      );
      await tester.pumpAndSettle();
      expect(find.text('APP CREATIVE'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.text('below'), findsOneWidget);
      expect(find.text('APP CREATIVE'), findsNothing);
    });
  });

  group('la scheda', () {
    Future<void> pumpCard(WidgetTester tester, CraftAppCard card) =>
        tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(child: SizedBox(width: 280, child: card)),
            ),
          ),
        );

    testWidgets('lo spazio «extra» mostra i controlli che gli si passano: '
        'è lì che si aggiungono l\'agente e gli aggiornamenti', (tester) async {
      await pumpCard(
        tester,
        CraftAppCard(
          app: craftSuite.first,
          install: _photo['photocraft'],
          onOpen: () {},
          extra: const [Text('Usa con l\'agente'), Text('Aggiorna')],
        ),
      );

      expect(find.text('Usa con l\'agente'), findsOneWidget);
      expect(find.text('Aggiorna'), findsOneWidget);
    });

    testWidgets('«Apri» chiama onOpen', (tester) async {
      var opened = 0;
      await pumpCard(
        tester,
        CraftAppCard(
          app: craftSuite.first,
          install: _photo['photocraft'],
          onOpen: () => opened++,
        ),
      );

      await tester.tap(find.text('Apri'));
      expect(opened, 1);
    });

    testWidgets('il motivo sta sotto il bottone solo quando c\'è', (
      tester,
    ) async {
      await pumpCard(tester, CraftAppCard(app: craftSuite.last));
      expect(find.text('non installata'), findsOneWidget);
      expect(
        tester
            .widget<OutlinedButton>(
              find.byKey(ValueKey('craft-open-${craftSuite.last.id}')),
            )
            .onPressed,
        isNull,
      );

      await pumpCard(
        tester,
        CraftAppCard(app: craftSuite.last, disabledReason: 'Motivo di prova'),
      );
      expect(find.text('Motivo di prova'), findsOneWidget);
    });

    testWidgets('una versione vuota non diventa una «v» da sola', (
      tester,
    ) async {
      await pumpCard(
        tester,
        CraftAppCard(
          app: craftSuite.first,
          install: const CraftInstall(version: '', installation: 'user'),
          onOpen: () {},
        ),
      );

      expect(find.text('installata'), findsOneWidget);
      expect(find.text('v'), findsNothing);
    });
  });
}
```

Add to `test/routes/app_routes_test.dart`. Old:

```dart
  test('le azioni verso schermate messe da parte non sono navigabili — '
```

New:

```dart
  test('le app creative hanno una rotta registrata: la sidebar, il chip '
      'della chat e lo spool ci arrivano per nome', () {
    expect(AppRoutes.craftApps, '/craft-apps');
    expect(AppRoutes.getRoutes().containsKey(AppRoutes.craftApps), isTrue);
  });

  test('le azioni verso schermate messe da parte non sono navigabili — '
```

- [ ] **Step 2: Run it, expect FAIL**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/features/craft_apps/craft_apps_screen_test.dart test/core/theme/text_contrast_guard_test.dart test/routes/app_routes_test.dart
```

Expected: the files fail to load. You should see `Error when reading 'lib/features/craft_apps/craft_apps_screen.dart'` (and the same for `widgets/craft_app_card.dart`), then `Method not found: 'CraftAppCard'` / `'CraftAppsScreen'`, and in the routes test `Member not found: 'craftApps'`.

- [ ] **Step 3: Implementation**

Create `lib/features/craft_apps/widgets/craft_app_card.dart`. The tag and button sit in a `Wrap`, not a `Row`. At a 252 px inner width the test font made the `Row` overflow; the `Wrap` lets the button move to a new line instead.

```dart
import 'package:flutter/material.dart';

import '../../dashboard/widgets/hud/hud_theme.dart';
import '../craft_suite.dart';

/// Una delle app della suite: cosa fa, se è installata qui, e «Apri».
///
/// [extra] è il posto dei controlli che arrivano dopo (l'interruttore per
/// l'agente, il bottone di aggiornamento): si aggiungono alla stessa
/// scheda invece di farne una seconda per la stessa app.
class CraftAppCard extends StatelessWidget {
  final CraftApp app;

  /// Null quando `flatpak list` non la elenca.
  final CraftInstall? install;

  /// Perché «Apri» è spento, scritto sotto il bottone.
  final String? disabledReason;

  /// Null spegne il bottone.
  final VoidCallback? onOpen;

  final List<Widget> extra;

  const CraftAppCard({
    super.key,
    required this.app,
    this.install,
    this.disabledReason,
    this.onOpen,
    this.extra = const [],
  });

  @override
  Widget build(BuildContext context) {
    final installed = install != null;
    return Container(
      // Sulla scheda stessa, non su chi la usa: i test e lo spool dei
      // comandi la trovano allo stesso modo in ogni pagina.
      key: ValueKey('craft-card-${app.id}'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.035),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: Colors.white.withValues(alpha: installed ? 0.14 : 0.07),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: HudTheme.accent.withValues(
                    alpha: installed ? 0.12 : 0.05,
                  ),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(
                  _iconFor(app),
                  size: 19,
                  color: installed
                      ? HudTheme.accentGlow
                      : Colors.white.withValues(alpha: 0.35),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      app.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(
                          alpha: installed ? 1 : 0.75,
                        ),
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      app.labelIt,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.6),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // Wrap, non Row: alla larghezza minima, o col testo ingrandito,
          // il bottone va a capo invece di traboccare dalla scheda.
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                // Detto a parole: un pallino colorato da solo non dice quale
                // dei due stati è.
                _Tag(
                  text: installed ? _versionLabel(install!) : 'non installata',
                  tone: installed
                      ? HudTheme.ok
                      : Colors.white.withValues(alpha: 0.6),
                ),
                OutlinedButton.icon(
                  key: ValueKey('craft-open-${app.id}'),
                  onPressed: onOpen,
                  icon: const Icon(Icons.open_in_new, size: 15),
                  label: const Text('Apri'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: HudTheme.accent,
                    visualDensity: VisualDensity.compact,
                    side: BorderSide(
                      color: HudTheme.accent.withValues(
                        alpha: onOpen == null ? 0.15 : 0.4,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (disabledReason != null) ...[
            const SizedBox(height: 6),
            Text(
              disabledReason!,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.6),
                fontSize: 11.5,
                height: 1.35,
              ),
            ),
          ],
          if (extra.isNotEmpty) ...[const SizedBox(height: 10), ...extra],
        ],
      ),
    );
  }
}

/// Flatpak può elencare un'app senza versione: meglio «installata» che una
/// «v» da sola.
String _versionLabel(CraftInstall install) =>
    install.version.isEmpty ? 'installata' : 'v${install.version}';

/// Un'icona per mestiere: tredici schede con la stessa icona si leggono
/// solo dal nome.
IconData _iconFor(CraftApp app) => switch (app.id) {
  'photocraft' => Icons.photo_outlined,
  'vectorcraft' => Icons.gesture,
  'filmcraft' => Icons.movie_outlined,
  'lightcraft' => Icons.camera_outlined,
  'pdfcraft' => Icons.picture_as_pdf_outlined,
  'effectcraft' => Icons.auto_awesome_outlined,
  'designcraft' => Icons.view_quilt_outlined,
  'wordcraft' => Icons.description_outlined,
  'soundcraft' => Icons.graphic_eq,
  'deckcraft' => Icons.slideshow_outlined,
  'cadcraft' => Icons.architecture,
  'gridcraft' => Icons.grid_on_outlined,
  _ =>
    app.kind == CraftAppKind.launcher
        ? Icons.system_update_alt
        : Icons.palette_outlined,
};

class _Tag extends StatelessWidget {
  final String text;
  final Color tone;

  const _Tag({required this.text, required this.tone});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: tone.withValues(alpha: 0.4)),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: tone,
          fontSize: 10,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
```

Create `lib/features/craft_apps/craft_apps_screen.dart`. It follows `ConnectionsScreen` for the scope, background, header and padding. The grid sizing is the same as `projects_panel.dart:167-188`, and the lifecycle refresh is the same as `projects_panel.dart:38-48`.

```dart
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/page_nav.dart';
import '../dashboard/widgets/hud/hud_theme.dart';
import 'craft_suite.dart';
import 'craft_suite_provider.dart';
import 'widgets/craft_app_card.dart';

/// Le dodici app creative della suite ArtCraft, più il Launcher che le
/// installa e le aggiorna.
///
/// Sono Flatpak `--user`: la pagina dice quali risultano installate **su
/// questa macchina** e le apre. Lo stato vive in [craftSuiteProvider], lo
/// stesso che usa l'agente, così la pagina e la chat non raccontano due
/// elenchi diversi.
class CraftAppsScreen extends ConsumerStatefulWidget {
  const CraftAppsScreen({super.key});

  @override
  ConsumerState<CraftAppsScreen> createState() => _CraftAppsScreenState();
}

class _CraftAppsScreenState extends ConsumerState<CraftAppsScreen> {
  /// Un'app installata o tolta dal Launcher mentre la pagina è aperta:
  /// tornando alla finestra si rilegge l'elenco, invece di mostrare quello
  /// di quando la pagina è nata.
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _refresh);
    // Dopo il primo frame: un provider non si cambia mentre l'albero si
    // sta costruendo.
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) ref.read(craftSuiteProvider.notifier).refresh();
  }

  Future<void> _open(CraftApp app) async {
    // Preso prima dell'attesa: dopo, questo context può non esserci più.
    final messenger = ScaffoldMessenger.of(context);
    final result = await ref.read(craftSuiteProvider.notifier).launch(app);
    // Un avvio riuscito non ha bisogno di parole: la finestra dell'app è
    // la risposta. Uno fallito sì, altrimenti il clic sembra perso.
    if (!mounted || result.ok) return;
    messenger.showSnackBar(SnackBar(content: Text(result.message)));
  }

  /// Perché «Apri» è spento, scritto sulla scheda: un bottone grigio senza
  /// motivo sembra un guasto.
  String? _disabledReason(
    CraftApp app,
    CraftInstall? install,
    String? unavailable,
  ) {
    // Il motivo intero sta una volta sola nell'avviso in alto, non
    // ripetuto su tredici schede.
    if (unavailable != null) return 'Non avviabile: vedi l\'avviso in alto.';
    if (install != null) return null;
    return app.kind == CraftAppKind.launcher
        ? 'Si scarica da getartcraft.com/apps.'
        : 'Si installa dall\'ArtCraft Launcher.';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final suite = ref.watch(craftSuiteProvider);
    final unavailable = ref.watch(craftSuiteServiceProvider).unavailableReason;

    return PageEscapeScope(
      child: Scaffold(
        body: Container(
          decoration: AppTheme.backgroundGradient(isDark),
          child: SafeArea(
            child: Column(
              children: [
                _header(loading: suite.loading),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
                    children: [
                      _intro(),
                      const SizedBox(height: 18),
                      if (unavailable != null) ...[
                        _Notice(
                          text: unavailable,
                          tone: HudTheme.amber,
                          icon: Icons.warning_amber_rounded,
                        ),
                        const SizedBox(height: 14),
                      ],
                      if (suite.error != null) ...[
                        _Notice(
                          text: suite.error!,
                          tone: HudTheme.danger,
                          icon: Icons.error_outline,
                        ),
                        const SizedBox(height: 14),
                      ],
                      // Prima della prima lettura ogni scheda direbbe «non
                      // installata»: falso per il mezzo secondo che serve.
                      if (!suite.loaded)
                        Text(
                          'Controllo le app installate…',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.55),
                            fontSize: 12.5,
                          ),
                        )
                      else
                        _grid(suite, unavailable),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _header({required bool loading}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        children: [
          const PageNavCluster(),
          const SizedBox(width: 4),
          const Expanded(
            child: Text(
              'APP CREATIVE',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w700,
                letterSpacing: 3,
              ),
            ),
          ),
          IconButton(
            onPressed: loading ? null : _refresh,
            icon: const Icon(Icons.refresh, size: 18),
            color: Colors.white.withValues(alpha: 0.6),
            tooltip: 'Ricontrolla',
          ),
        ],
      ),
    );
  }

  Widget _intro() {
    return Text(
      'Le dodici app della suite ArtCraft, installate qui come Flatpak. '
      'Aprile da qui, o chiedi all\'assistente: «apri foto.png in '
      'PhotoCraft». Si installano e si aggiornano con l\'ArtCraft '
      'Launcher, l\'ultima scheda.',
      style: TextStyle(
        color: Colors.white.withValues(alpha: 0.72),
        fontSize: 13.5,
        height: 1.5,
      ),
    );
  }

  Widget _grid(CraftSuiteState suite, String? unavailable) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // Come le schede dei progetti: quante ne stanno a una larghezza
        // leggibile, allargate a dividersi la riga.
        const gap = 12.0;
        const minCard = 240.0;
        final columns = ((constraints.maxWidth + gap) / (minCard + gap))
            .floor()
            .clamp(1, 4);
        final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final app in craftCatalogue)
              SizedBox(
                width: width,
                child: CraftAppCard(
                  app: app,
                  install: suite.installed[app.id],
                  disabledReason: _disabledReason(
                    app,
                    suite.installed[app.id],
                    unavailable,
                  ),
                  onOpen: unavailable == null && suite.isInstalled(app)
                      ? () => _open(app)
                      : null,
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Un avviso sopra le schede: detto una volta, non ripetuto su ognuna.
class _Notice extends StatelessWidget {
  final String text;
  final Color tone;
  final IconData icon;

  const _Notice({required this.text, required this.tone, required this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: tone.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: tone.withValues(alpha: 0.9)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: tone.withValues(alpha: 0.9),
                fontSize: 12,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
```

Modify `lib/routes/app_routes.dart`. There are three edits.

(a) Import, line 11. Old:

```dart
import '../features/connections/connections_screen.dart';
import '../features/terminal/terminal_screen.dart';
```

New:

```dart
import '../features/connections/connections_screen.dart';
import '../features/craft_apps/craft_apps_screen.dart';
import '../features/terminal/terminal_screen.dart';
```

(b) Constant, lines 69–70. Old:

```dart
  /// Come collegare BrainiacPlus a un altro assistente via MCP.
  static const String connections = '/connections';
```

New:

```dart
  /// Come collegare BrainiacPlus a un altro assistente via MCP.
  static const String connections = '/connections';

  /// Le app creative della suite ArtCraft (Flatpak): quali ci sono, e Apri.
  static const String craftApps = '/craft-apps';
```

(c) `getRoutes()`, line 188. Old:

```dart
      connections: (context) => ConnectionsScreen(),
      agentRuns: (context) => const AgentRunsScreen(),
```

New:

```dart
      connections: (context) => ConnectionsScreen(),
      craftApps: (context) => const CraftAppsScreen(),
      agentRuns: (context) => const AgentRunsScreen(),
```

No change is needed in `lib/routes/route_generator.dart`. The page has its own `PageNavCluster` back control, so it must not be added to `_needsBackWrap`, or the header would be drawn twice.

- [ ] **Step 4: Run, expect PASS**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && dart format lib/features/craft_apps lib/routes/app_routes.dart test/features/craft_apps test/routes/app_routes_test.dart
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/features/craft_apps/craft_apps_screen_test.dart test/core/theme/text_contrast_guard_test.dart test/routes/app_routes_test.dart test/routes/route_generator_test.dart
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter analyze lib/features/craft_apps/craft_apps_screen.dart lib/features/craft_apps/widgets/craft_app_card.dart lib/routes/app_routes.dart test/features/craft_apps/craft_apps_screen_test.dart test/routes/app_routes_test.dart
```

Expected: `All tests passed!` (13 screen/card tests, 3 in `app_routes_test.dart`, plus `route_generator_test.dart` unchanged and green) and `No issues found!`.

- [ ] **Step 5: Commit**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && git add lib/features/craft_apps/craft_apps_screen.dart lib/features/craft_apps/widgets/craft_app_card.dart lib/routes/app_routes.dart test/features/craft_apps/craft_apps_screen_test.dart test/routes/app_routes_test.dart && git commit -m "$(cat <<'EOF'
feat(craft_apps): the creative apps page and its /craft-apps route

The twelve ArtCraft apps and their Launcher get one page: a card each
with its Italian purpose, the installed version or «non installata», and
«Apri». A disabled button always says why under it (not installed, or
the reason flatpak is unusable here, stated once in a notice on top),
and a failed launch shows its reason in a SnackBar instead of a lost
click. The list is read on open and again when the window comes back,
so an app installed from the Launcher meanwhile shows up.

CraftAppCard is public with an `extra` slot: the MCP toggle and the
update button of the next two sub-projects join the same card instead
of building a second one.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
EOF
)"
```

---

### Task 5: Entry points (sidebar or Packages header, chat chip, UI spool, CLAUDE.md map)

**Prerequisite:** Task 4 is merged. It provides `AppRoutes.craftApps = '/craft-apps'`, registered in `getRoutes()`.

**Does one more sidebar row fit? No. It fits at text scale 1.0 and not at 1.15.** I measured this with a scratchpad harness. It pumped the real `AppSidebar` at 1000×722 (same `pumpHost` setup as the sidebar test), then a copy with one extra `_Row`. No repo file was touched.

| | scale 1.0 | scale 1.15 |
|---|---|---|
| `_Row` height (`2×9` padding + text line; icon 18) | 37 | 40 |
| `_GroupLabel` (`8+4` + 10 px caps line) | 26 | 28 |
| footer `SidebarDestinations` (divider 1 + 6 + 3×35 + 8) | 120 | 126 |
| list viewport = 722 − footer | 602 | 596 |
| list content = 12 padding + 3 labels + 12 rows + 2 separators | 12+78+444+2 = **536** | 12+84+480+2 = **578** |
| slack today | **66** | **18** |
| with one more row | 66 − 37 = **+29, fits** | 18 − 40 = **−22, overflows** (measured `maxScrollExtent` 22.0) |

The existing 1.15 test only checks `find.text('Scorciatoie da tastiera')`. `find.text` counts a row as on stage while any part of it is visible. With the extra row, that label's bottom is at 605 against a list bottom of 596, so it is clipped and the test still passes (measured). Step 1 therefore makes the 1.15 test also require `maxScrollExtent == 0`. That is the "no scroll, also at 1.15" rule from the contract.

**Expected result:** the primary variant fails the stricter 1.15 test by 22 px, so the fallback lands.

**The rule:** after adding the row, run `test/core/widgets/app_sidebar_test.dart`. If any 722 px test fails, revert the row and apply the fallback in Step 4.

**Files:**
- Modify `lib/core/widgets/app_sidebar.dart:139-145` (primary only: row after «Connessioni»)
- Modify `test/core/widgets/app_sidebar_test.dart:92-95, 135-137, 200, 296-302`
- Modify `lib/features/ai_assistant/services/agent_action_executor.dart:35`
- Modify `lib/features/ai_assistant/services/action_agent.dart:52-54`. This is the only list of action ids: the chat chips come from `ActionAgent._actionMap` keyword matching. No prompt lists the `_routes` keys, so a `_routes` entry alone would never be suggested.
- Modify `test/features/ai_assistant/agent_action_executor_test.dart:19`
- Modify `test/features/ai_assistant/agent_pipeline_test.dart:315` (insert before it)
- Modify `lib/core/platform/ui_command_spool.dart:48-52`
- Modify `lib/core/platform/ui_command_spool_provider.dart:53-56`
- Modify `test/core/platform/ui_command_spool_test.dart:60-62`
- Modify `docs/ui-commands.md:24-25` (the actions table)
- Modify `.claude/CLAUDE.md:140-142` («Mappa»)
- Fallback only: modify `lib/features/packages/packages_screen.dart:8-9` and `:81-92`; create `test/features/packages/packages_screen_test.dart`

**Interfaces:**
- Consumes: `AppRoutes.craftApps` (`static const String craftApps = '/craft-apps';`, Task 4)
- Produces:
  - Sidebar row «App creative» (`Icons.palette_outlined`) → `_push(context, AppRoutes.craftApps)`. Fallback instead: an `IconButton(tooltip: 'App creative')` in the `PackagesScreen` header → `Navigator.of(context).pushNamed(AppRoutes.craftApps)`.
  - `AgentActionExecutor._routes['open_craft_apps'] = AppRoutes.craftApps`
  - `ActionAgent` keywords `'app creativ'` and `'craft'` → `AgentAction(id: 'open_craft_apps', domain: 'craft_apps', label: 'Apri le app creative')`
  - `UiAction.openCraftApps`. The wire format is `action.name`, so the JSON value is `"openCraftApps"`, not `open_craft_apps`. It is handled in `executeUiCommand`.

---

- [ ] **Step 1: Write the failing tests**

The sidebar edits mirror the file's own tests: placeholder routes, `spy.live` stack counting, and the `maxScrollExtent` check from the 722 px test. The executor edit mirrors its `alwaysRoutes` table. The pipeline test mirrors the `ActionAgent` group. The spool test mirrors the `newProject` case.

**1a. `test/core/widgets/app_sidebar_test.dart`, stricter 1.15 test.** This edit stays in both variants. It passes today (18 px of slack).

Old (lines 296-302):
```dart
  testWidgets('regge anche i caratteri ingranditi di sistema (1.15), che '
      'e\u0300 quello che faceva perdere due righe', (tester) async {
    await pumpHost(tester, size: const Size(1000, 722), textScale: 1.15);
    await open(tester);

    expect(find.text('Scorciatoie da tastiera'), findsOneWidget);
  });
```
New:
```dart
  testWidgets('regge anche i caratteri ingranditi di sistema (1.15), che '
      'e\u0300 quello che faceva perdere due righe', (tester) async {
    await pumpHost(tester, size: const Size(1000, 722), textScale: 1.15);
    await open(tester);

    // Trovarla non basta: per find.text una riga tagliata a metà dalla
    // piega è ancora «in scena». Misurato: con una riga in più la lista
    // debordava di 22 px e il solo find passava lo stesso.
    final position = tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byType(AppSidebar),
            matching: find.byType(Scrollable),
          ),
        )
        .position;
    expect(
      position.maxScrollExtent,
      0.0,
      reason: 'a 1.15 la lista deborda di ${position.maxScrollExtent} px',
    );
    expect(find.text('Scorciatoie da tastiera'), findsOneWidget);
  });
```

**1b. Same file, primary variant only.**

Old (lines 92-95):
```dart
          routes: {
            AppRoutes.packages: (_) => const Scaffold(body: Text('pacchetti')),
            AppRoutes.cpuDetail: (_) => const Scaffold(body: Text('cpu')),
          },
```
New:
```dart
          routes: {
            AppRoutes.packages: (_) => const Scaffold(body: Text('pacchetti')),
            AppRoutes.cpuDetail: (_) => const Scaffold(body: Text('cpu')),
            AppRoutes.craftApps: (_) =>
                const Scaffold(body: Text('app creative')),
          },
```

Old (lines 136-137):
```dart
    // Stava sepolta in una scheda delle impostazioni.
    expect(find.text('Connessioni'), findsOneWidget);
```
New:
```dart
    // Stava sepolta in una scheda delle impostazioni.
    expect(find.text('Connessioni'), findsOneWidget);
    // Dodici app installate come Flatpak, e da qui nessuna porta verso
    // di loro.
    expect(find.text('App creative'), findsOneWidget);
```

Old (line 200):
```dart
  testWidgets('Esc chiude il foglio', (tester) async {
```
New:
```dart
  testWidgets('«App creative» apre la pagina della suite, e il foglio '
      'esce dallo stack come per ogni DESTINAZIONE', (tester) async {
    await pumpHost(tester);
    await open(tester);

    final before = spy.live.length;
    await tester.tap(find.text('App creative'));
    await tester.pumpAndSettle();

    expect(find.text('app creative'), findsOneWidget);
    expect(spy.live.length, before);
  });

  testWidgets('Esc chiude il foglio', (tester) async {
```

**1c. `test/features/ai_assistant/agent_action_executor_test.dart`**

Old (line 19):
```dart
      'open_packages': '/packages',
```
New:
```dart
      'open_packages': '/packages',
      'open_craft_apps': '/craft-apps',
```

**1d. `test/features/ai_assistant/agent_pipeline_test.dart`, inside `group('ActionAgent', …)`**

Old (line 315):
```dart
    test('attaches the parsed cron to scheduling actions', () {
```
New:
```dart
    test('suggests the creative apps page, in Italian and in English', () {
      for (final input in ['apri le app creative', 'open the craft apps']) {
        expect(
          agent
              .evaluate(task(userInput: input))
              .suggestedActions
              .any((a) => a.id == 'open_craft_apps'),
          isTrue,
          reason: input,
        );
      }
    });

    test('attaches the parsed cron to scheduling actions', () {
```

**1e. `test/core/platform/ui_command_spool_test.dart`, inside `group('formato del comando', …)`**

Old (lines 60-62):
```dart
    test('il wizard del nuovo progetto si apre da fuori, come con Ctrl+N', () {
      expect(UiAction.byName('newProject'), UiAction.newProject);
    });
```
New:
```dart
    test('il wizard del nuovo progetto si apre da fuori, come con Ctrl+N', () {
      expect(UiAction.byName('newProject'), UiAction.newProject);
    });

    test('la pagina delle app creative si apre da fuori: sul filo viaggia '
        'il nome dell\'enum, come per ogni altra azione', () {
      final parsed = UiCommand.tryParse(
        jsonEncode({
          'action': 'openCraftApps',
          'requestedAt': '2026-10-13T09:00:00',
        }),
      );

      expect(parsed?.action, UiAction.openCraftApps);
      expect(
        UiCommand(
          action: UiAction.openCraftApps,
          requestedAt: DateTime(2026, 10, 13),
        ).toJson()['action'],
        'openCraftApps',
      );
    });
```

- [ ] **Step 2: Run them, expect FAIL**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/core/widgets/app_sidebar_test.dart test/features/ai_assistant/agent_action_executor_test.dart test/features/ai_assistant/agent_pipeline_test.dart test/core/platform/ui_command_spool_test.dart
```

Expected:
- `app_sidebar_test.dart`:
  - «tre gruppi…» fails (`Expected: exactly one matching candidate` for 'App creative').
  - ««App creative» apre la pagina…» fails (`The finder "Found 0 widgets with text "App creative"" … could not find any matching widgets`).
  - The stricter 1.15 test **passes** (`maxScrollExtent` 0.0 today).
- `agent_action_executor_test.dart`: `maps open_craft_apps to /craft-apps` fails with `Expected: '/craft-apps' Actual: <null>`.
- `agent_pipeline_test.dart`: `suggests the creative apps page…` fails with `Expected: true Actual: <false>`, reason `apri le app creative`.
- `ui_command_spool_test.dart`: fails to compile with `Member not found: 'openCraftApps'`.

- [ ] **Step 3: Implementation**

**3a. Sidebar row (primary).** `lib/core/widgets/app_sidebar.dart`

Old (lines 139-145):
```dart
              _Row(
                icon: Icons.cable_outlined,
                label: 'Connessioni',
                onTap: () => _push(context, AppRoutes.connections),
              ),
              const _Separator(),
              const _GroupLabel('MACCHINA'),
```
New:
```dart
              _Row(
                icon: Icons.cable_outlined,
                label: 'Connessioni',
                onTap: () => _push(context, AppRoutes.connections),
              ),
              // La suite ArtCraft: dodici app installate come Flatpak, che
              // prima da qui non avevano nessuna porta.
              _Row(
                icon: Icons.palette_outlined,
                label: 'App creative',
                onTap: () => _push(context, AppRoutes.craftApps),
              ),
              const _Separator(),
              const _GroupLabel('MACCHINA'),
```

**3b. Chat chip.** `lib/features/ai_assistant/services/agent_action_executor.dart`

Old (line 35):
```dart
    'open_packages': AppRoutes.packages,
```
New:
```dart
    'open_packages': AppRoutes.packages,
    'open_craft_apps': AppRoutes.craftApps,
```

`lib/features/ai_assistant/services/action_agent.dart`. This map is what produces chip ids from the user's words.

Old (lines 52-54):
```dart
    'pacchett': [
      ['packages', 'open_packages', 'Open Package Manager'],
    ],
```
New:
```dart
    'pacchett': [
      ['packages', 'open_packages', 'Open Package Manager'],
    ],
    // La suite ArtCraft. Non i nomi delle singole app: aprirne una è un
    // lavoro per l'agente, il chip serve a chi cerca la pagina.
    'app creativ': [
      ['craft_apps', 'open_craft_apps', 'Apri le app creative'],
    ],
    'craft': [
      ['craft_apps', 'open_craft_apps', 'Apri le app creative'],
    ],
```
(Checked against a scratch copy: `\bapp creativ` matches «apri le app creative», `\bcraft` matches «open the craft apps», and neither fires on «apri photocraft».)

**3c. UI spool.** `lib/core/platform/ui_command_spool.dart`

Old (lines 48-52):
```dart
  /// Apre la pagina delle connessioni agli altri assistenti.
  openConnections,

  /// Apre il wizard del nuovo progetto, come Ctrl+N.
  newProject;
```
New:
```dart
  /// Apre la pagina delle connessioni agli altri assistenti.
  openConnections,

  /// Apre la pagina delle app creative (la suite ArtCraft).
  openCraftApps,

  /// Apre il wizard del nuovo progetto, come Ctrl+N.
  newProject;
```

`lib/core/platform/ui_command_spool_provider.dart`

Old (lines 53-56):
```dart
    case UiAction.openConnections:
      Navigator.of(context).pushNamed(AppRoutes.connections);
    case UiAction.newProject:
      NewProjectWizard.show(context);
```
New:
```dart
    case UiAction.openConnections:
      Navigator.of(context).pushNamed(AppRoutes.connections);
    case UiAction.openCraftApps:
      Navigator.of(context).pushNamed(AppRoutes.craftApps);
    case UiAction.newProject:
      NewProjectWizard.show(context);
```

`docs/ui-commands.md`

Old (lines 24-25):
```markdown
| `openConnections` | apre la pagina delle connessioni | `AppRoutes.connections` |
| `newProject` | apre il wizard del nuovo progetto | `NewProjectWizard.show`, come Ctrl+N |
```
New:
```markdown
| `openConnections` | apre la pagina delle connessioni | `AppRoutes.connections` |
| `openCraftApps` | apre la pagina delle app creative | `AppRoutes.craftApps` |
| `newProject` | apre il wizard del nuovo progetto | `NewProjectWizard.show`, come Ctrl+N |
```

**3d. `.claude/CLAUDE.md` «Mappa».** `phone` is also missing from the list (`lib/features/phone/` exists). The line's own rule is to keep the list accurate, so it goes in too.

Old (lines 140-142):
```markdown
- `lib/features/<dominio>/` — activity, ai_assistant, automation, dashboard,
  file_manager, onboarding, packages, settings, terminal (se aggiungi un
  dominio, aggiorna questa riga). `lib/core/` condiviso: servizi, tema, db,
```
New:
```markdown
- `lib/features/<dominio>/` — activity, ai_assistant, automation,
  connections, craft_apps, dashboard, file_manager, onboarding, packages,
  phone, settings, terminal (se aggiungi un dominio, aggiorna questa
  riga). `lib/core/` condiviso: servizi, tema, db,
```

- [ ] **Step 4: Run, expect PASS, and apply the decision rule**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/core/widgets/app_sidebar_test.dart test/features/ai_assistant/agent_action_executor_test.dart test/features/ai_assistant/agent_pipeline_test.dart test/core/platform/ui_command_spool_test.dart test/routes/app_routes_test.dart
```

`app_routes_test.dart` checks that `open_craft_apps`'s route is registered; Task 4 registers it. All tests are green except, as measured, the sidebar 1.15 test:

```
Expected: <0.0>
  Actual: <22.0>
a 1.15 la lista deborda di 22.0 px
```

**If every test in `app_sidebar_test.dart` is green:** the primary variant lands. Go to the format and analyze step at the end of this section.

**If any 722 px test fails (expected): apply the fallback.**

**F1. Revert the row and its test edits, keep the stricter 1.15 test.**
```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && git checkout -- lib/core/widgets/app_sidebar.dart test/core/widgets/app_sidebar_test.dart
```
Then re-apply only edit **1a** (the stricter 1.15 test) to `test/core/widgets/app_sidebar_test.dart`, exactly as written in Step 1.

**F2. Write the failing test.** Create `test/features/packages/packages_screen_test.dart`. The fake mirrors `FakePackageService` in `test/features/packages/package_controller_test.dart`; the placeholder route mirrors `app_sidebar_test.dart`.
```dart
import 'package:brainiac_plus/core/platform/package_service.dart';
import 'package:brainiac_plus/features/packages/controllers/package_controller.dart';
import 'package:brainiac_plus/features/packages/packages_screen.dart';
import 'package:brainiac_plus/routes/app_routes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Né apt né snap: qui conta l'intestazione, non l'elenco.
class _EmptyPackages extends PackageService {
  @override
  String? get unavailableReason => null;

  @override
  Future<List<PackageInfo>> listAptPackages() async => [];

  @override
  Future<List<PackageInfo>> listSnapPackages() async => [];
}

void main() {
  testWidgets('dall\'intestazione dei Pacchetti si arriva alle app creative: '
      'è la loro porta, perché nella sidebar a 722 px con i caratteri a '
      '1.15 una riga in più non entra', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          packageProvider.overrideWith(
            (ref) => PackageController(packageService: _EmptyPackages()),
          ),
        ],
        child: MaterialApp(
          // Segnaposto, come nel test della sidebar: conta che la
          // navigazione parta, non cosa c'è dall'altra parte.
          routes: {
            AppRoutes.craftApps: (_) =>
                const Scaffold(body: Text('pagina app creative')),
          },
          home: const PackagesScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('App creative'));
    await tester.pumpAndSettle();

    expect(find.text('pagina app creative'), findsOneWidget);
  });
}
```

**F3. Run it, expect FAIL.**
```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/features/packages/packages_screen_test.dart
```
Expected: `The finder "Found 0 widgets with tooltip "App creative"" … could not find any matching widgets`.

**F4. Implementation.** `lib/features/packages/packages_screen.dart`

Old (lines 8-9):
```dart
import '../../core/platform/package_service.dart';
import 'controllers/package_controller.dart';
```
New (an import cycle with `app_routes.dart` already exists for `setup_wizard_screen.dart`):
```dart
import '../../core/platform/package_service.dart';
import '../../routes/app_routes.dart';
import 'controllers/package_controller.dart';
```

Old (the end of `_buildAppBar`'s title, lines 81-95):
```dart
            const Expanded(
              child: Text(
                'Package Manager',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            PopupMenuButton<String>(
              icon: const Icon(
                AppIcons.moreVert,
```
New:
```dart
            const Expanded(
              child: Text(
                'Package Manager',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            // La porta per le app creative: nella sidebar una riga in più
            // non entra a 722 px con i caratteri a 1.15 (misurato: 22 px
            // sotto la piega). Qui perché anche la suite si installa e si
            // aggiorna come un pacchetto.
            IconButton(
              tooltip: 'App creative',
              icon: const Icon(
                AppIcons.palette,
                color: Colors.white,
                size: AppIcons.defaultSize,
              ),
              onPressed: () =>
                  Navigator.of(context).pushNamed(AppRoutes.craftApps),
            ),
            PopupMenuButton<String>(
              icon: const Icon(
                AppIcons.moreVert,
```
(`AppIcons.palette` is at `lib/core/theme/app_icons.dart:381` and `AppIcons.defaultSize` at `:414`. Checked on a scratch copy of the screen: the test passes and `dart format` leaves it unchanged.)

**F5. Run, expect PASS.**
```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/features/packages/packages_screen_test.dart test/core/widgets/app_sidebar_test.dart test/features/ai_assistant/agent_action_executor_test.dart test/features/ai_assistant/agent_pipeline_test.dart test/core/platform/ui_command_spool_test.dart test/routes/app_routes_test.dart
```

**Format and analyze (both variants):**
```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && dart format lib test && flutter analyze lib/core/widgets/app_sidebar.dart lib/features/packages/packages_screen.dart lib/features/ai_assistant/services/agent_action_executor.dart lib/features/ai_assistant/services/action_agent.dart lib/core/platform/ui_command_spool.dart lib/core/platform/ui_command_spool_provider.dart test/core/widgets/app_sidebar_test.dart test/features/packages/packages_screen_test.dart test/features/ai_assistant/agent_action_executor_test.dart test/features/ai_assistant/agent_pipeline_test.dart test/core/platform/ui_command_spool_test.dart
```
Expected: `No issues found!` In the primary variant, drop `packages_screen.dart` and `packages_screen_test.dart` from the list; the first is unchanged and the second does not exist.

- [ ] **Step 5: Commit**

**Fallback (expected):**
```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && git add lib/features/packages/packages_screen.dart test/features/packages/packages_screen_test.dart test/core/widgets/app_sidebar_test.dart lib/features/ai_assistant/services/agent_action_executor.dart lib/features/ai_assistant/services/action_agent.dart test/features/ai_assistant/agent_action_executor_test.dart test/features/ai_assistant/agent_pipeline_test.dart lib/core/platform/ui_command_spool.dart lib/core/platform/ui_command_spool_provider.dart test/core/platform/ui_command_spool_test.dart docs/ui-commands.md .claude/CLAUDE.md && git commit -F - <<'EOF'
feat(craft_apps): reach the craft apps page from Packages, chat and spool

The sidebar row does not fit: at 722 px with text scale 1.15 one more
row (40 px) against 18 px of slack leaves the list 22 px under the
fold, so «App creative» is an IconButton in the Packages header
instead, where the suite will also be managed. Also adds the chat chip
action open_craft_apps (plus the ActionAgent keywords that produce it)
and UiAction.openCraftApps so the page can be driven on Wayland. The
1.15 sidebar test now asserts no scroll: finding the last row passed
even with it half clipped. CLAUDE.md «Mappa» now lists connections,
craft_apps and phone.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
EOF
```

**Primary (only if every sidebar test was green):**
```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && git add lib/core/widgets/app_sidebar.dart test/core/widgets/app_sidebar_test.dart lib/features/ai_assistant/services/agent_action_executor.dart lib/features/ai_assistant/services/action_agent.dart test/features/ai_assistant/agent_action_executor_test.dart test/features/ai_assistant/agent_pipeline_test.dart lib/core/platform/ui_command_spool.dart lib/core/platform/ui_command_spool_provider.dart test/core/platform/ui_command_spool_test.dart docs/ui-commands.md .claude/CLAUDE.md && git commit -F - <<'EOF'
feat(craft_apps): reach the craft apps page from the sidebar, chat and spool

Adds «App creative» to DESTINAZIONI after «Connessioni», the chat chip
action open_craft_apps (plus the ActionAgent keywords that produce it),
and UiAction.openCraftApps so the page can be driven on Wayland. The
1.15 sidebar test now asserts no scroll instead of only finding the
last row, which a half-clipped row still satisfies. CLAUDE.md «Mappa»
now lists connections, craft_apps and phone.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
EOF
```

---

Notes for the orchestrator:
- **Spool wire name:** the JSON action is `openCraftApps`, because the format is `action.name`. The contract's `open_craft_apps` would be rejected by the spool.
- **CLAUDE.md:** the «Mappa» edit also adds `phone`, which is missing from the line today. That goes slightly beyond the contract and is stated in the commit message.
- **Scratchpad harnesses** (no repo file changed): `/tmp/claude-1000/-home-utente-BrainiacPlus--claude-worktrees-suite-installation-config-cfed05/3c3ed9d5-d855-4d51-9b92-7ccc1018bc44/scratchpad/task5/`
  - `measure_sidebar_test.dart` and `measure_plus_row_test.dart`: the sidebar measurements
  - `run_primary_test.dart`: primary variant, fails with 22.0 px
  - `run_tight_only_test.dart`: stricter 1.15 test on today's sidebar, green
  - `packages_screen_fallback_test.dart`: fallback, green
  - `action_agent_craft_test.dart`: keyword matching, green

---

### Task 6: Agent tool `apps`

**Files:**
- Create: `lib/features/ai_assistant/services/apps_tool.dart`
- Create (test): `test/features/ai_assistant/apps_tool_test.dart`
- Modify: `lib/features/ai_assistant/models/agent_tool_call.dart`. Field docs are at :53-54 (`path`), :86-88 (`taskName`) and :90-91 (`action`). The enum has `package,` at :37 and `done,` at :39. `typeFromName` has `case 'package'` at :173-174.
- Modify: `lib/features/ai_assistant/services/agent_tool_schemas.dart`. The `package` tool is at :213-226 and the `done` tool at :227-234.
- Modify: `lib/features/ai_assistant/services/agent_tool_executor.dart`:
  - `import 'projects_tool.dart';` at :15
  - `typedef ProjectCreator` at :62-68
  - fields `packageActor`/`confirmPackage` at :197-198
  - constructor at :242-244
  - `_dispatch` `case ToolType.package` at :356-357
  - end of `_projects` at :631-640
- Modify: `lib/features/ai_assistant/models/execution_policy.dart`. `capabilityOfCall` is at :59-64 and `capabilityOf` (`package`/`done`) at :84-85.
- Modify: `lib/features/ai_assistant/services/agentic_runner.dart`. The `_updateGate` no-dirty group is at :1177-1181.
- Modify: `lib/features/ai_assistant/knowledge/graph_recorder.dart`. The `recordRun` no-artifact group is at :299-302.
- Modify: `lib/features/ai_assistant/services/background_agent_queue.dart`. In `isChangingTool`, the `true` group is at :511-513.
- Modify: `lib/features/ai_assistant/services/tool_result_format.dart`. The `_verbs` map is at :17-18.
- Modify: `lib/features/ai_assistant/controllers/ai_chat_controller.dart`:
  - import block at :52
  - end of the `agentRunnerProvider` `createProject` closure at :222-228
  - `buildAgenticRunner` params at :252-255
  - forwarding to `AgentToolExecutor` at :310-311
  - `_applyStep` at :2409-2414
  - `_historyDigest` at :2556-2561
- Modify (test): `test/features/ai_assistant/observability/metrics_labels_test.dart` :267. It hard-codes `hasLength(17)`, which becomes 18.

Every exhaustive switch over `ToolType` was checked with `grep -rn 'case ToolType.unknown\|ToolType.unknown =>' lib`. There are 7: executor `_dispatch`, `_updateGate`, `recordRun`, `_applyStep`, `_historyDigest`, `isChangingTool` and `capabilityOf`. All 7 are updated below. The switches in `_readOnlyKey`, `_clipForContext` and `autopilot_policy` have a default (`_`/`default`) and stay as they are. The parser's `_wireName` turns `apps` into `apps` without any change.

**Interfaces:**
- Consumes (Tasks 1–3, which must be merged first):
  - `CraftApp`, `CraftInstall`, `craftSuite`, `CraftApp? craftAppForFile(String path)`, `CraftAppMatch resolveCraftApp(String query)`
  - `CraftAppFound(app)`, `CraftAppAmbiguous(candidates)`, `CraftAppNotFound()` from `lib/features/craft_apps/craft_suite.dart`
  - `CraftLaunchResult.ok/.failed` and `CraftSuiteException` from `craft_suite_service.dart`
  - `craftSuiteServiceProvider` and `craftSuiteProvider` (`CraftSuiteController.launch(CraftApp app, {String? file})`) from `craft_suite_provider.dart`
- Produces:
  - `ToolType.apps`, placed before `done`
  - `AgentToolCall.typeFromName('apps')`
  - schema `apps(action: list|open, name?, path?)`
  - `typedef CraftAppLister = Future<Map<String, CraftInstall>> Function();`
  - `typedef CraftAppLauncher = Future<CraftLaunchResult> Function(CraftApp app, {String? file});`
  - `AgentToolExecutor.listCraftApps` / `.launchCraftApp` (fields and constructor params)
  - `buildAgenticRunner(..., CraftAppLister? listCraftApps, CraftAppLauncher? launchCraftApp)`
  - `String formatCraftAppList(List<CraftApp> apps, Map<String, CraftInstall> installed)`
  - `String resolveAppFilePath(String path, {required String workspaceRoot, String? home})`. This is extra: it is pure and lets the tool turn `~/` into the home folder.
  - `capabilityOf(apps) = appStateMutation`
  - `capabilityOfCall(apps + list) = retrieval`
  - `_verbs[apps] = 'apre'`
- **Deviation from the spec draft:** the spec says `isChangingTool(apps)` should be **false**. This plan makes it **true**. With `false`, a chat run that really opens the window the user asked for gets the noOp verdict from `run_verdict.dart:286-298`: «Si è conclusa senza toccare niente. Se c'era qualcosa da fare, non è stato fatto.» That is the false report the verdict exists to prevent. `projects` (open) is `true` for the same reason. A test documents this.

- [ ] **Step 1: Write the failing test.** Mirrors `test/features/ai_assistant/projects_tool_test.dart`: an executor factory with an `attended` flag, the real `ExecutionPolicy.forProject` and temp-dir setUp/tearDown, with the alignment test at the bottom. The parser test mirrors `schedule_tool_test.dart` («il parser legge i campi del tool»), but uses `parseNative` like `native_tool_calls_test.dart`. The `buildAgenticRunner` test mirrors `run_root_test.dart:140-150`.

Create `test/features/ai_assistant/apps_tool_test.dart`:

```dart
import 'dart:io';

import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart'
    show buildAgenticRunner;
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_schemas.dart';
import 'package:brainiac_plus/features/ai_assistant/services/apps_tool.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart'
    show isChangingTool;
import 'package:brainiac_plus/features/ai_assistant/services/tool_call_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/tool_result_format.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('formatCraftAppList: una riga per app, mai il catalogo intero', () {
    final text = formatCraftAppList(craftSuite, const {
      'photocraft': CraftInstall(version: '0.8.2', installation: 'user'),
    });

    expect(text, contains('1 di 12 installate'));
    expect(text, contains('photocraft · PhotoCraft · Fotoritocco · 0.8.2'));
    expect(
      text,
      contains('gridcraft · GridCraft · Fogli di calcolo · non installata'),
    );
    // Ogni carattere qui è prefill: niente estensioni, niente launcher (non
    // è un'app da aprire con un file).
    expect(text, isNot(contains('psd')));
    expect(text, isNot(contains('artcraft-launcher')));
  });

  test('resolveAppFilePath: relativo dal lavoro, ~/ dalla home', () {
    expect(
      resolveAppFilePath('foto.png', workspaceRoot: '/ws'),
      '/ws/foto.png',
    );
    expect(
      resolveAppFilePath('a/../b.png', workspaceRoot: '/ws'),
      '/ws/b.png',
    );
    expect(
      resolveAppFilePath('~/Immagini/x.png', workspaceRoot: '/ws', home: '/h'),
      '/h/Immagini/x.png',
    );
    expect(
      resolveAppFilePath('  /tmp/y.pdf ', workspaceRoot: '/ws'),
      '/tmp/y.pdf',
    );
  });

  group('il tool sotto la policy vera', () {
    late Directory ws;
    late List<({String app, String? file})> launched;

    setUp(() {
      ws = Directory.systemTemp.createTempSync('apps_tool');
      launched = [];
    });
    tearDown(() => ws.deleteSync(recursive: true));

    /// Un file vero nella cartella di lavoro: il tool guarda il disco.
    String touch(String rel) =>
        p.normalize((File(p.join(ws.path, rel))..createSync(recursive: true))
            .path);

    AgentToolExecutor executor({
      bool attended = true,
      bool attendedPolicy = true,
      bool readOnly = false,
      Map<String, CraftInstall> installed = const {},
      CraftAppLister? lister,
      CraftLaunchResult? launchResult,
    }) => AgentToolExecutor(
      workspaceRoot: ws.path,
      policy: ExecutionPolicy.forProject(ws.path, attended: attendedPolicy),
      readOnly: readOnly,
      runCommand: (_) async => const ProcessRunResult.ok(''),
      listCraftApps: attended ? (lister ?? () async => installed) : null,
      launchCraftApp: attended
          ? (app, {file}) async {
              launched.add((app: app.id, file: file));
              return launchResult ?? CraftLaunchResult.ok('Aperta ${app.name}');
            }
          : null,
    );

    AgentToolCall open({String? name, String? path, String action = 'open'}) =>
        AgentToolCall(
          tool: ToolType.apps,
          action: action,
          taskName: name,
          path: path,
        );

    test('list: le 12 app con la versione installata', () async {
      final result = await executor(
        installed: const {
          'gridcraft': CraftInstall(version: '0.4.1', installation: 'user'),
        },
      ).execute(const AgentToolCall(tool: ToolType.apps, action: 'list'));

      expect(result.ok, isTrue, reason: result.output);
      expect(
        result.output,
        contains('gridcraft · GridCraft · Fogli di calcolo · 0.4.1'),
      );
      expect(
        result.output,
        contains('photocraft · PhotoCraft · Fotoritocco · non installata'),
      );
      expect(launched, isEmpty);
    });

    test('list: flatpak che fallisce è un passo fallito, non un crash', () async {
      final result = await executor(
        lister: () async =>
            throw const CraftSuiteException('flatpak list: uscita 1'),
      ).execute(const AgentToolCall(tool: ToolType.apps, action: 'list'));

      expect(result.ok, isFalse);
      expect(result.output, contains('flatpak list: uscita 1'));
      expect(result.output, isNot(startsWith('tool crashed')));
    });

    test('open per nome: id, nome, maiuscole, prefisso; non terminale', () async {
      for (final name in ['gridcraft', 'GridCraft', 'GRIDCRAFT', 'grid']) {
        final result = await executor().execute(open(name: name));
        expect(result.ok, isTrue, reason: '$name: ${result.output}');
        expect(result.output, 'Aperta GridCraft', reason: name);
      }
      // «Open» maiuscolo: la stessa azione, come per projects.
      final upper = await executor().execute(
        open(name: 'gridcraft', action: 'Open'),
      );
      expect(upper.ok, isTrue, reason: upper.output);

      expect(launched.map((l) => l.app), List.filled(5, 'gridcraft'));
      expect(launched.every((l) => l.file == null), isTrue);
      // Aprire una finestra non cambia la cartella della run: il modello
      // prosegue, e chiude con done.
      expect(AgentToolExecutor.isTerminal(open(name: 'gridcraft')), isFalse);
    });

    test('open con nome e file apre quell\'app con quel file', () async {
      final csv = touch('conti.csv');

      final result = await executor().execute(
        open(name: 'gridcraft', path: csv),
      );

      expect(result.ok, isTrue, reason: result.output);
      expect(launched, [(app: 'gridcraft', file: csv)]);
    });

    test('open con il solo file sceglie l\'app dal tipo', () async {
      final png = touch('foto.png');
      final raw = touch('scatto.CR3');

      await executor().execute(open(path: png));
      await executor().execute(open(path: raw));

      expect(launched, [
        (app: 'photocraft', file: png),
        (app: 'lightcraft', file: raw),
      ]);
    });

    test('un percorso relativo parte dalla cartella di lavoro', () async {
      final docx = touch('docs/lettera.docx');

      final result = await executor().execute(
        open(path: 'docs/lettera.docx'),
      );

      expect(result.ok, isTrue, reason: result.output);
      expect(launched, [(app: 'wordcraft', file: docx)]);
    });

    test('un file che non c\'è, o una cartella, non apre niente', () async {
      Directory(p.join(ws.path, 'cartella')).createSync();

      for (final path in ['manca.png', 'cartella']) {
        final result = await executor().execute(
          open(name: 'photocraft', path: path),
        );
        expect(result.ok, isFalse, reason: path);
        expect(result.output, contains(path), reason: path);
      }
      expect(launched, isEmpty);
    });

    test('un tipo di file che nessuna app apre chiede il nome', () async {
      touch('note.xyz');

      final result = await executor().execute(open(path: 'note.xyz'));

      expect(result.ok, isFalse);
      expect(result.output, contains('"name"'));
      expect(launched, isEmpty);
    });

    test('senza nome né file non indovina', () async {
      final result = await executor().execute(open());

      expect(result.ok, isFalse);
      expect(result.output, contains('"name"'));
      expect(result.output, contains('"path"'));
      expect(launched, isEmpty);
    });

    test('un nome ambiguo non apre niente e nomina i candidati', () async {
      final result = await executor().execute(open(name: 'de'));

      expect(result.ok, isFalse);
      expect(result.output, contains('DesignCraft'));
      expect(result.output, contains('DeckCraft'));
      expect(launched, isEmpty);
    });

    test('un nome sconosciuto elenca gli id delle app', () async {
      final result = await executor().execute(open(name: 'photoshop'));

      expect(result.ok, isFalse);
      expect(result.output, contains('photoshop'));
      expect(result.output, contains('photocraft'));
      expect(result.output, contains('gridcraft'));
      expect(launched, isEmpty);
    });

    test('un\'azione sconosciuta o assente elenca quelle che ci sono', () async {
      for (final action in ['close', null]) {
        final result = await executor().execute(
          AgentToolCall(
            tool: ToolType.apps,
            action: action,
            taskName: 'gridcraft',
          ),
        );
        expect(result.ok, isFalse, reason: '$action');
        expect(result.output, contains('list, open'), reason: '$action');
      }
      expect(launched, isEmpty);
    });

    test('in plan mode open dice cosa aprirebbe, e non apre', () async {
      final png = touch('foto.png');

      final result = await executor(readOnly: true).execute(open(path: png));

      expect(result.ok, isTrue, reason: result.output);
      expect(result.output, startsWith('PLAN:'));
      expect(result.output, contains('PhotoCraft'));
      expect(launched, isEmpty);
    });

    test('in una run non presidiata si rifiuta, per ogni azione', () async {
      for (final action in ['list', 'open']) {
        final result = await executor(attended: false).execute(
          AgentToolCall(
            tool: ToolType.apps,
            action: action,
            taskName: 'gridcraft',
          ),
        );
        expect(result.ok, isFalse, reason: action);
        expect(result.output, contains('Refused:'), reason: action);
        expect(result.output, contains('unattended'), reason: action);
      }
      expect(launched, isEmpty);
    });

    test('la policy non presidiata è la seconda serratura', () async {
      final e = executor(attendedPolicy: false);

      final opened = await e.execute(open(name: 'gridcraft'));
      expect(opened.ok, isFalse);
      expect(opened.output, startsWith('Rifiutato dal perimetro'));
      expect(launched, isEmpty);

      // list è una lettura (capabilityOfCall): il perimetro la lascia.
      final listed = await e.execute(
        const AgentToolCall(tool: ToolType.apps, action: 'list'),
      );
      expect(listed.ok, isTrue, reason: listed.output);
    });

    test('l\'esito del lancio arriva al modello così com\'è', () async {
      final result = await executor(
        launchResult: const CraftLaunchResult.failed(
          'GridCraft non è installata.',
        ),
      ).execute(open(name: 'gridcraft'));

      expect(result.ok, isFalse);
      expect(result.output, 'GridCraft non è installata.');
      expect(launched, hasLength(1));
    });
  });

  group('buildAgenticRunner', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('apps_runner'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('passa lister e launcher; senza (la coda) il tool rifiuta', () async {
      final opened = <String>[];
      final runner = buildAgenticRunner(
        ollama: OllamaService(),
        projectPath: dir.path,
        planMode: false,
        attended: true,
        listCraftApps: () async => const {},
        launchCraftApp: (app, {file}) async {
          opened.add(app.id);
          return CraftLaunchResult.ok('Aperta ${app.name}');
        },
      );

      final ok = await runner.executor.execute(
        const AgentToolCall(
          tool: ToolType.apps,
          action: 'open',
          taskName: 'gridcraft',
        ),
      );
      expect(ok.ok, isTrue, reason: ok.output);
      expect(opened, ['gridcraft']);

      // Come la coda in background: nessun collaboratore.
      final background = buildAgenticRunner(
        ollama: OllamaService(),
        projectPath: dir.path,
        planMode: false,
        attended: false,
      );
      final refused = await background.executor.execute(
        const AgentToolCall(tool: ToolType.apps, action: 'list'),
      );
      expect(refused.ok, isFalse);
      expect(refused.output, contains('unattended'));
    });
  });

  test('catalogo, typeFromName e capacità restano allineati', () {
    expect(AgentToolSchemas.names, contains('apps'));
    expect(AgentToolSchemas.names.last, 'done');
    expect(AgentToolCall.typeFromName('apps'), ToolType.apps);
    expect(
      const ExecutionPolicy().allowedCapabilities,
      contains(capabilityOf(ToolType.apps)),
    );
    final schema = AgentToolSchemas.all.firstWhere(
      (t) => (t['function'] as Map)['name'] == 'apps',
    );
    final params = (schema['function'] as Map)['parameters'] as Map;
    final props = params['properties'] as Map;
    expect(params['required'], ['action']);
    expect(props.keys, containsAll(['action', 'name', 'path']));
    expect((props['action'] as Map)['enum'], ['list', 'open']);
  });

  test('apps apre finestre (modifica dell\'app); list è una lettura', () {
    expect(capabilityOf(ToolType.apps), CapabilityClass.appStateMutation);
    expect(
      capabilityOfCall(
        const AgentToolCall(tool: ToolType.apps, action: 'open'),
      ),
      CapabilityClass.appStateMutation,
    );
    for (final action in ['list', ' List ']) {
      expect(
        capabilityOfCall(AgentToolCall(tool: ToolType.apps, action: action)),
        CapabilityClass.retrieval,
        reason: action,
      );
    }
  });

  test('il parser legge i campi del tool', () {
    final calls = ToolCallParser().parseNative(const [
      NativeToolCall(
        id: 'c1',
        name: 'apps',
        arguments: '{"action":"open","name":"gridcraft","path":"conti.csv"}',
      ),
    ]);

    expect(calls, hasLength(1));
    expect(calls.single.tool, ToolType.apps);
    expect(calls.single.action, 'open');
    expect(calls.single.taskName, 'gridcraft');
    expect(calls.single.path, 'conti.csv');
  });

  test('un\'app aperta è un cambiamento, e in chat si legge «apre»', () {
    // Come projects: senza, una run che apre davvero la finestra chiesta
    // chiudeva con «Si è conclusa senza toccare niente».
    expect(isChangingTool(ToolType.apps), isTrue);
    final md = toolResultMarkdown(
      const ToolResult(
        call: AgentToolCall(
          tool: ToolType.apps,
          action: 'open',
          path: '/x/foto.png',
        ),
        ok: true,
        output: 'Aperta PhotoCraft con foto.png',
      ),
    );
    expect(md, startsWith('**✓ apre** `/x/foto.png`'));
  });
}
```

- [ ] **Step 2: Run it and expect FAIL.**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/features/ai_assistant/apps_tool_test.dart
```

Expected result: a compilation failure. The errors are `Error when reading 'lib/features/ai_assistant/services/apps_tool.dart'`, `Member not found: 'apps'` on `ToolType`, and `No named parameter with the name 'listCraftApps'`. Craft symbols resolve only if Tasks 1–3 are already in.

- [ ] **Step 3: Implementation**

**3a. Create** `lib/features/ai_assistant/services/apps_tool.dart`:

```dart
import 'package:path/path.dart' as p;

import '../../craft_apps/craft_suite.dart';
import '../models/execution_policy.dart' show resolveWithin;

/// L'elenco delle app creative come lo legge il modello: una riga per app,
/// id · nome · a cosa serve · versione. Mai il catalogo intero (estensioni,
/// strumenti MCP): ogni carattere qui è prefill su ds4.
String formatCraftAppList(
  List<CraftApp> apps,
  Map<String, CraftInstall> installed,
) {
  final count = apps.where((a) => installed.containsKey(a.id)).length;
  final buf = StringBuffer(
    'App creative ($count di ${apps.length} installate):\n',
  );
  for (final a in apps) {
    buf.writeln(
      '${a.id} · ${a.name} · ${a.labelIt} · '
      '${installed[a.id]?.version ?? 'non installata'}',
    );
  }
  return buf.toString().trimRight();
}

/// Il file da aprire, assoluto e normalizzato. Relativo = dalla cartella
/// di lavoro dell'agente, come per read_file; `~/` = la home, perché la
/// persona dice «~/Immagini/foto.png» e il modello lo ripete così com'è.
String resolveAppFilePath(
  String path, {
  required String workspaceRoot,
  String? home,
}) {
  final t = path.trim();
  if (home != null && t.startsWith('~/')) {
    return p.normalize(p.join(home, t.substring(2)));
  }
  return resolveWithin(workspaceRoot, t);
}
```

**3b.** `lib/features/ai_assistant/models/agent_tool_call.dart`

Field docs, old:
```dart
  /// write_file: target path, relative to the workspace root.
  final String? path;
```
new:
```dart
  /// write_file: target path, relative to the workspace root.
  /// apps open: il file da aprire (relativo alla cartella di lavoro, o
  /// assoluto).
  final String? path;
```
old:
```dart
  /// projects: il nome del progetto da aprire o creare.
  final String? taskName;

  /// projects: cosa fare — «list», «open», «create».
  final String? action;
```
new:
```dart
  /// projects: il nome del progetto da aprire o creare.
  /// apps: l'app da aprire, per id o nome («gridcraft»).
  final String? taskName;

  /// projects: cosa fare — «list», «open», «create».
  /// apps: «list» o «open».
  final String? action;
```
Enum, old:
```dart
  /// persona e il dialogo di polkit. Solo nelle conversazioni presidiate.
  package,

  done,
```
new:
```dart
  /// persona e il dialogo di polkit. Solo nelle conversazioni presidiate.
  package,

  /// Elenca o apre le app creative (la suite Craft, Flatpak), con un file
  /// se c'è. Non terminale. Solo nelle conversazioni presidiate: una run
  /// non presidiata non apre finestre sullo schermo di nessuno.
  apps,

  done,
```
`typeFromName`, old:
```dart
      case 'package':
        return ToolType.package;
      case 'done':
```
new:
```dart
      case 'package':
        return ToolType.package;
      case 'apps':
        return ToolType.apps;
      case 'done':
```

**3c.** `lib/features/ai_assistant/services/agent_tool_schemas.dart`. Old:
```dart
        'source': _string('install only: "apt" (default) or "snap".'),
      },
      required: ['action'],
    ),
    _tool(
      'done',
```
new:
```dart
        'source': _string('install only: "apt" (default) or "snap".'),
      },
      required: ['action'],
    ),
    // Breve di proposito: ogni carattere degli schemi è prefill su ds4.
    _tool(
      'apps',
      'Elenca o apri le app creative (PhotoCraft, GridCraft…). open: name = '
          'app; path = file da aprire (facoltativo; senza name sceglie l\'app '
          'dal tipo di file).',
      {
        'action': {
          'type': 'string',
          'enum': ['list', 'open'],
          'description': 'list | open',
        },
        'name': _string('open: l\'app, per id o nome («gridcraft»).'),
        'path': _string(
          'open: il file, assoluto o relativo alla cartella di lavoro.',
        ),
      },
      required: ['action'],
    ),
    _tool(
      'done',
```

**3d.** `lib/features/ai_assistant/services/agent_tool_executor.dart`

Imports, old:
```dart
import '../../dashboard/services/workspace_scanner.dart';
import 'projects_tool.dart';
```
new:
```dart
import '../../dashboard/services/workspace_scanner.dart';
import 'projects_tool.dart';
import '../../craft_apps/craft_suite.dart';
import '../../craft_apps/craft_suite_service.dart' show CraftLaunchResult;
import 'apps_tool.dart';
```
Typedefs, old:
```dart
/// Crea un progetto e restituisce l'esito misurato dello scaffolder.
typedef ProjectCreator =
    Future<ScaffoldResult> Function({
      required String name,
      required Recipe recipe,
      String? root,
    });
```
new:
```dart
/// Crea un progetto e restituisce l'esito misurato dello scaffolder.
typedef ProjectCreator =
    Future<ScaffoldResult> Function({
      required String name,
      required Recipe recipe,
      String? root,
    });

/// Le app creative installate (flatpak list), per id.
typedef CraftAppLister = Future<Map<String, CraftInstall>> Function();

/// Apre [app], con [file] se c'è, staccata: non blocca la run e le
/// sopravvive. Il messaggio dell'esito è quello che il modello rilegge.
typedef CraftAppLauncher =
    Future<CraftLaunchResult> Function(CraftApp app, {String? file});
```
Fields, old:
```dart
  final PackageActor? packageActor;
  final ConfirmPackageAction? confirmPackage;
```
new:
```dart
  final PackageActor? packageActor;
  final ConfirmPackageAction? confirmPackage;

  /// I due collaboratori del tool `apps`. Null = run non presidiata: il
  /// tool rifiuta e lo dice, come per projects e package.
  final CraftAppLister? listCraftApps;
  final CraftAppLauncher? launchCraftApp;
```
Constructor, old:
```dart
    this.packageActor,
    this.confirmPackage,
    this.assessRisk,
```
new:
```dart
    this.packageActor,
    this.confirmPackage,
    this.listCraftApps,
    this.launchCraftApp,
    this.assessRisk,
```
`_dispatch`, old:
```dart
      case ToolType.package:
        return _package(call);
```
new:
```dart
      case ToolType.package:
        return _package(call);
      case ToolType.apps:
        return _apps(call);
```
Method. Old (the end of `_projects`):
```dart
          output:
              'Unknown projects action «$action». Use "list", "open" or '
              '"create".',
        );
    }
  }
```
new:
```dart
          output:
              'Unknown projects action «$action». Use "list", "open" or '
              '"create".',
        );
    }
  }

  /// Gli id delle app, per i messaggi d'errore: il modello rilegge lì come
  /// chiamarle, senza un `list` in più.
  static String get _craftIds => craftSuite.map((a) => a.id).join(', ');

  /// Elenca o apre le app creative (la suite Craft, Flatpak). Non
  /// terminale: aprire una finestra non cambia la cartella della run.
  Future<ToolResult> _apps(AgentToolCall call) async {
    final action = call.action?.trim().toLowerCase() ?? '';
    final name = call.taskName?.trim() ?? '';
    final rawPath = call.path?.trim() ?? '';

    switch (action) {
      case 'list':
        final list = listCraftApps;
        if (list == null) {
          return ToolResult(
            call: call,
            ok: false,
            output:
                'Refused: the creative apps are only available in an '
                'interactive conversation, not in an unattended run.',
          );
        }
        try {
          return ToolResult(
            call: call,
            ok: true,
            output: formatCraftAppList(craftSuite, await list()),
          );
        } catch (e) {
          // flatpak che fallisce è un passo fallito che il modello legge,
          // non un «tool crashed».
          return ToolResult(
            call: call,
            ok: false,
            output: 'Non riesco a leggere le app installate: $e',
          );
        }

      case 'open':
        final launch = launchCraftApp;
        if (launch == null) {
          // Prima serratura; la policy non presidiata è la seconda.
          return ToolResult(
            call: call,
            ok: false,
            output:
                'Refused: opening apps is only available in an interactive '
                'conversation, not in an unattended run.',
          );
        }
        if (name.isEmpty && rawPath.isEmpty) {
          return ToolResult(
            call: call,
            ok: false,
            output:
                'Missing "name" or "path": say which app to open, or which '
                'file. Apps: $_craftIds.',
          );
        }

        // Il file si controlla prima di scegliere l'app: dal suo tipo può
        // dipendere quale, e un percorso sbagliato non deve aprire una
        // finestra vuota.
        String? file;
        if (rawPath.isNotEmpty) {
          file = resolveAppFilePath(
            rawPath,
            workspaceRoot: workspaceRoot,
            home: Platform.environment['HOME'],
          );
          final type = FileSystemEntity.typeSync(file);
          if (type == FileSystemEntityType.notFound) {
            return ToolResult(
              call: call,
              ok: false,
              output: 'Nessun file «$rawPath» ($file).',
            );
          }
          if (type != FileSystemEntityType.file) {
            return ToolResult(
              call: call,
              ok: false,
              output:
                  '«$rawPath» non è un file ($file): indica un file, non una '
                  'cartella.',
            );
          }
        }

        final match = name.isEmpty ? null : resolveCraftApp(name);
        if (match is CraftAppAmbiguous) {
          // Come per i progetti: indovinare quale aprire non è un aiuto.
          return ToolResult(
            call: call,
            ok: false,
            output:
                '«$name» è ambiguo: '
                '${match.candidates.map((a) => a.name).join(', ')}. '
                'Di\' quale.',
          );
        }
        if (match is CraftAppNotFound) {
          return ToolResult(
            call: call,
            ok: false,
            output: 'Nessuna app «$name». Le app: $_craftIds.',
          );
        }
        final app = match is CraftAppFound
            ? match.app
            : (file == null ? null : craftAppForFile(file));
        if (app == null) {
          return ToolResult(
            call: call,
            ok: false,
            output:
                'Nessuna app della suite apre «$rawPath»: indica "name" '
                '($_craftIds).',
          );
        }

        if (readOnly) {
          return ToolResult(
            call: call,
            ok: true,
            output:
                'PLAN: would open ${app.name}'
                '${file == null ? '' : ' with $file'}',
          );
        }
        final result = await launch(app, file: file);
        return ToolResult(call: call, ok: result.ok, output: result.message);

      default:
        return ToolResult(
          call: call,
          ok: false,
          output: 'Unknown apps action «$action». Use one of: list, open.',
        );
    }
  }
```

**3e.** `lib/features/ai_assistant/models/execution_policy.dart`. Old:
```dart
  if (call.tool == ToolType.run && escalatesPrivilege(call.command ?? '')) {
    return CapabilityClass.privilegedAction;
  }
  return capabilityOf(call.tool);
}
```
new:
```dart
  if (call.tool == ToolType.run && escalatesPrivilege(call.command ?? '')) {
    return CapabilityClass.privilegedAction;
  }
  // `apps list` guarda soltanto cosa c'è installato; aprire una finestra
  // resta modifica dell'app.
  if (call.tool == ToolType.apps &&
      call.action?.trim().toLowerCase() == 'list') {
    return CapabilityClass.retrieval;
  }
  return capabilityOf(call.tool);
}
```
old:
```dart
  ToolType.package => CapabilityClass.privilegedAction,
  ToolType.done => CapabilityClass.bookkeeping,
```
new:
```dart
  ToolType.package => CapabilityClass.privilegedAction,
  // Apre finestre sullo schermo: solo con qualcuno davanti. `list` è
  // rifinito in lettura da capabilityOfCall.
  ToolType.apps => CapabilityClass.appStateMutation,
  ToolType.done => CapabilityClass.bookkeeping,
```

**3f.** `lib/features/ai_assistant/services/agentic_runner.dart` (`_updateGate`). Old:
```dart
      case ToolType.schedule:
      case ToolType.projects:
      case ToolType.package:
        // Non sporcano il gate: non toccano il codice del progetto.
        break;
```
new:
```dart
      case ToolType.schedule:
      case ToolType.projects:
      case ToolType.package:
      case ToolType.apps:
        // Non sporcano il gate: non toccano il codice del progetto.
        break;
```

**3g.** `lib/features/ai_assistant/knowledge/graph_recorder.dart`. Old:
```dart
          // Un pacchetto installato vive nel sistema, non nel progetto.
          case ToolType.package:
```
new:
```dart
          // Un pacchetto installato vive nel sistema, non nel progetto.
          case ToolType.package:
          // Un'app aperta è una finestra: il file, se c'è, la run non l'ha
          // scritto.
          case ToolType.apps:
```

**3h.** `lib/features/ai_assistant/services/background_agent_queue.dart` (`isChangingTool`). Old:
```dart
  // Installare un pacchetto è la traccia più concreta di tutte.
  ToolType.package ||
  ToolType.mcp => true,
```
new:
```dart
  // Installare un pacchetto è la traccia più concreta di tutte.
  ToolType.package ||
  // Aprire un'app pure, come aprire un progetto: senza, una run che apre
  // davvero la finestra chiesta chiudeva con «non ha cambiato nulla».
  ToolType.apps ||
  ToolType.mcp => true,
```

**3i.** `lib/features/ai_assistant/services/tool_result_format.dart`. Old:
```dart
  ToolType.projects: 'progetti',
};
```
new:
```dart
  ToolType.projects: 'progetti',
  ToolType.apps: 'apre',
};
```

**3j.** `lib/features/ai_assistant/controllers/ai_chat_controller.dart`

Import, old:
```dart
import '../../dashboard/controllers/projects_provider.dart';
import '../../settings/providers/extended_settings_provider.dart';
```
new:
```dart
import '../../craft_apps/craft_suite_provider.dart';
import '../../craft_apps/craft_suite_service.dart' show CraftSuiteException;
import '../../dashboard/controllers/projects_provider.dart';
import '../../settings/providers/extended_settings_provider.dart';
```
`agentRunnerProvider`, old:
```dart
            '${s.verifyOk == false ? ' Attenzione: la sua verifica iniziale '
                      'non passa.' : ''}',
      );
    },
  );
});
```
new:
```dart
            '${s.verifyOk == false ? ' Attenzione: la sua verifica iniziale '
                      'non passa.' : ''}',
      );
    },
    // Le app creative: stesso servizio e stesso controller della pagina
    // «App creative», così un'apertura chiesta in chat finisce nel registro
    // attività come un clic. La coda in background non le riceve.
    listCraftApps: () async {
        final service = ref.read(craftSuiteServiceProvider);
        // Fuori da Linux o senza flatpak la lista sarebbe {} e il modello
        // direbbe «0 di 12 installate»: meglio il motivo vero.
        final why = service.unavailableReason;
        if (why != null) throw CraftSuiteException(why);
        return service.installed();
      },
    launchCraftApp: (app, {file}) =>
        ref.read(craftSuiteProvider.notifier).launch(app, file: file),
  );
});
```
`buildAgenticRunner` params, old:
```dart
  AgentTaskDispatcher? dispatchBuildAgent,
  ConfirmPackageAction? confirmPackage,
  RiskyCommandCheck? assessRisk,
```
new:
```dart
  AgentTaskDispatcher? dispatchBuildAgent,
  ConfirmPackageAction? confirmPackage,
  // Le app creative: solo la chat le passa, come i progetti.
  CraftAppLister? listCraftApps,
  CraftAppLauncher? launchCraftApp,
  RiskyCommandCheck? assessRisk,
```
Forwarding, old:
```dart
      confirmPackage: confirmPackage,
      assessRisk: assessRisk,
```
new:
```dart
      confirmPackage: confirmPackage,
      listCraftApps: listCraftApps,
      launchCraftApp: launchCraftApp,
      assessRisk: assessRisk,
```
`_applyStep`, old:
```dart
        case ToolType.schedule:
        case ToolType.projects:
        case ToolType.package:
          // Automazioni, progetti e pacchetti non sono scritture di file né
          // comandi del progetto: non muovono la fase né i contatori.
          break;
```
new:
```dart
        case ToolType.schedule:
        case ToolType.projects:
        case ToolType.package:
        case ToolType.apps:
          // Automazioni, progetti, pacchetti e app aperte non sono scritture
          // di file né comandi del progetto: non muovono la fase né i
          // contatori.
          break;
```
`_historyDigest`, old:
```dart
          case ToolType.schedule:
          case ToolType.projects:
          case ToolType.package:
          case ToolType.mcp:
          case ToolType.unknown:
            break;
```
new:
```dart
          case ToolType.schedule:
          case ToolType.projects:
          case ToolType.package:
          case ToolType.apps:
          case ToolType.mcp:
          case ToolType.unknown:
            break;
```
`background_agents_provider.dart:214` gets no change. It calls `buildAgenticRunner` without the two params, so the background queue passes nothing.

**3k.** `test/features/ai_assistant/observability/metrics_labels_test.dart`. Old:
```dart
    expect(toolLabels, hasLength(ToolType.values.length));
    expect(toolLabels, hasLength(17));
```
new:
```dart
    expect(toolLabels, hasLength(ToolType.values.length));
    expect(toolLabels, hasLength(18));
```
The historical Prometheus specs (`docs/superpowers/specs/2026-08-24-prometheus-export-design.md:103,144-145` and `2026-10-12-graph-f4-runs-meet-code-design.md:737`) say "17". They record past decisions, so they are not edited here.

- [ ] **Step 4: Run and expect PASS**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && dart format lib/features/ai_assistant/models/agent_tool_call.dart lib/features/ai_assistant/services/agent_tool_schemas.dart lib/features/ai_assistant/services/apps_tool.dart lib/features/ai_assistant/services/agent_tool_executor.dart lib/features/ai_assistant/models/execution_policy.dart lib/features/ai_assistant/services/agentic_runner.dart lib/features/ai_assistant/knowledge/graph_recorder.dart lib/features/ai_assistant/services/background_agent_queue.dart lib/features/ai_assistant/services/tool_result_format.dart lib/features/ai_assistant/controllers/ai_chat_controller.dart test/features/ai_assistant/apps_tool_test.dart test/features/ai_assistant/observability/metrics_labels_test.dart
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/features/ai_assistant/apps_tool_test.dart
```
Expected result: every test passes.

These existing invariant tests cover the new enum value on their own and must still pass:

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/features/ai_assistant/native_tool_calls_test.dart test/features/ai_assistant/agentic_runner_native_tools_test.dart test/features/ai_assistant/execution_policy_test.dart test/features/ai_assistant/schedule_tool_test.dart test/features/ai_assistant/remember_tool_test.dart test/features/ai_assistant/projects_tool_test.dart test/features/ai_assistant/package_tool_test.dart test/features/ai_assistant/privileged_capability_test.dart test/features/ai_assistant/tool_result_format_test.dart test/features/ai_assistant/team_lean_calls_test.dart test/features/ai_assistant/run_root_test.dart test/features/ai_assistant/graph_recorder_test.dart test/features/ai_assistant/background_agent_queue_test.dart test/features/ai_assistant/observability/metrics_labels_test.dart test/features/ai_assistant/observability/tool_metrics_test.dart
```

What each one checks:
- `native_tool_calls_test`: «every built-in ToolType has a schema» and «done is offered last».
- `agentic_runner_native_tools_test`: «every named tool renders the name the parser knows».
- `execution_policy_test`: «ogni tool ha una classe».
- `schedule_tool_test`: «lo schema e typeFromName restano allineati» and «il permesso c'è per ogni capacità che il catalogo espone», using the default policy and `capabilityOf(apps)`.
- `remember_tool_test`: `done` stays last.
- `metrics_labels_test`: 18 labels, and `toolLabel` for every value.
- `tool_metrics_test`: `ToolType.values.length * 3` series.
- `team_lean_calls_test`: workers get every schema.

Then:

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter analyze lib/features/ai_assistant lib/features/craft_apps test/features/ai_assistant/apps_tool_test.dart test/features/ai_assistant/observability/metrics_labels_test.dart
```
Expected result: `No issues found!`. The full gate before declaring the task done is `dart format lib test && flutter analyze && flutter test`.

- [ ] **Step 5: Commit**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && git add lib/features/ai_assistant/models/agent_tool_call.dart lib/features/ai_assistant/services/agent_tool_schemas.dart lib/features/ai_assistant/services/apps_tool.dart lib/features/ai_assistant/services/agent_tool_executor.dart lib/features/ai_assistant/models/execution_policy.dart lib/features/ai_assistant/services/agentic_runner.dart lib/features/ai_assistant/knowledge/graph_recorder.dart lib/features/ai_assistant/services/background_agent_queue.dart lib/features/ai_assistant/services/tool_result_format.dart lib/features/ai_assistant/controllers/ai_chat_controller.dart test/features/ai_assistant/apps_tool_test.dart test/features/ai_assistant/observability/metrics_labels_test.dart && git commit -F - <<'EOF'
feat(agent): apps tool lists and opens the Craft creative apps

The agent can now act on «apri foto.png in PhotoCraft». apps list shows
the 12 suite apps with their installed version, never the extension
catalogue. apps open launches an app by name, by file type, or both,
through the same CraftSuiteController as the creative-apps page: a
detached flatpak run, logged to the activity log. The file is checked
on disk first (relative = workspace, ~/ = home), so a wrong path never
opens an empty window.

Attended only. The background queue passes no collaborators, and the
unattended policy refuses open as appStateMutation; list is refined to
retrieval. Plan mode says what it would open. Every exhaustive ToolType
switch is updated, and toolLabels grows to 18.

isChangingTool(apps) is true, unlike the spec draft: otherwise a run
that really opened the requested window ended with the noOp verdict
«non ha cambiato nulla», the same reason projects is true.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
EOF
```

---

### Task 7: Gates and merge

- [ ] **Step 1:** `cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && dart format lib test && flutter analyze && flutter test` — expect all green (exit code checked directly, never through a pipe).
- [ ] **Step 2:** Real-app check: build/run the Linux app, open the page through the ui-commands spool (`openCraftApps`), take an `xwd` screenshot, confirm 13 cards with versions; open GridCraft from the page.
- [ ] **Step 3:** If another BrainiacPlus session is active, wait until it is idle and pushed. Then `git checkout main && git merge --no-ff feat/craft-apps-launch`.
