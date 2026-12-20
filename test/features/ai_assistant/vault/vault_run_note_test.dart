import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/gateway/gateway_client.dart'
    show newGatewayToken;
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/run_touches.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_names.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_privacy.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_run_note.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_text.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_yaml_reader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

// F6 spec §4.1 and §16 commit 4: a run's note from the memory — the tone,
// the numbers, the files, the team, the plan — with nothing private in it
// unless an opt-in says so. The memory is the invented fixture
// test/fixtures/vault/memory.json, never a copy of a real one.

/// Europe/Rome in October 2026, before the 25th: two hours ahead of UTC.
final rome = fixedOffsetWallClock(const Duration(hours: 2));

const rete7 = '/home/utente/agent_workspace/rete7';

late KnowledgeGraph graph;
late RunTouches touches;
late Map<String, RunFacts> runs;
late Map<String, String> runNotes;

/// The links the plan (commit 8) will hand over, worked out the same way:
/// rete7's runs on its note, the others on the sandbox's; files relative
/// to rete7, legacy ones under `_senza-cartella`.
RunNoteLinks linksFor(String id) {
  final project = runs[id]!.info.project == rete7
      ? VaultRef(projectNotePath('rete7'), 'rete7')
      : VaultRef(projectNotePath(sandboxNoteName), sandboxNoteName);
  final files = <String, VaultRef>{};
  for (final t in [...touches.ofRun(id), ...touches.proposedOf(id)]) {
    final abs = t.absolutePath;
    if (abs == null) {
      files[fileSource(t)] = VaultRef(
        unrootedFileNotePath(t.recordedPath),
        t.recordedPath,
      );
    } else {
      final rel = p.posix.relative(abs, from: rete7);
      files[fileSource(t)] = VaultRef(fileNotePath('rete7', rel), rel);
    }
  }
  return RunNoteLinks(project: project, files: files, runs: runNotes);
}

String note(String id, {VaultNoteOptions options = const VaultNoteOptions()}) =>
    renderRunNote(
      runs[id]!,
      touches: touches,
      links: linksFor(id),
      options: options,
      wallClock: rome,
    );

const allOptIns = VaultNoteOptions(
  requests: true,
  commands: true,
  errors: true,
);

String frontmatterOf(String text) =>
    text.substring(0, text.indexOf('\n---\n', 4) + 5);
String bodyOf(String text) => text.substring(frontmatterOf(text).length);

void main() {
  setUpAll(() {
    final json = jsonDecode(
      File('test/fixtures/vault/memory.json').readAsStringSync(),
    );
    graph = KnowledgeGraph.fromJson(json as Map<String, dynamic>);
    touches = RunTouches.of(graph);
    runs = runFactsOf(graph);
    runNotes = runNotePaths([
      for (final f in runs.values)
        RunNaming(
          id: f.info.nodeId,
          startedAt: f.info.startedAt,
          project: f.info.project == rete7 ? 'rete7' : sandboxRunProject,
        ),
    ], wallClock: rome);
  });

  group('the frontmatter of §4.1, exactly', () {
    test('a failed run stopped from outside, with files', () {
      expect(frontmatterOf(note('task:1791735173214')), '''
---
tipo: esecuzione
progetto: "[[progetti/rete7.md|rete7]]"
inizio: 2026-10-11T18:12:53
fine: 2026-10-11T18:31:04
durata_s: 1091
esito: fallita
motivo: errore di comunicazione
tono: esterno
file_scritti: 3
token_out: 9120
energia_gpu_wh: 88.9
tags:
  - brainiac/esecuzione
  - brainiac/tono/esterno
---
''');
    });

    test('a passed run: no reason', () {
      expect(frontmatterOf(note('task:1791819010000')), '''
---
tipo: esecuzione
progetto: "[[progetti/rete7.md|rete7]]"
inizio: 2026-10-12T09:30:10
fine: 2026-10-12T09:40:00
durata_s: 590
esito: passata
tono: passata
file_scritti: 1
token_out: 3400
energia_gpu_wh: 12.5
tags:
  - brainiac/esecuzione
  - brainiac/tono/passata
---
''');
    });

    test('a run passed with conditions', () {
      expect(frontmatterOf(note('task:1791904860000')), '''
---
tipo: esecuzione
progetto: "[[progetti/rete7.md|rete7]]"
inizio: 2026-10-13T11:01:00
fine: 2026-10-13T11:02:00
durata_s: 60
esito: passata con riserva
motivo: limite di iterazioni raggiunto
tono: attenzione
file_scritti: 1
tags:
  - brainiac/esecuzione
  - brainiac/tono/attenzione
---
''');
    });

    test('a blocked run', () {
      expect(frontmatterOf(note('task:1791905400000')), '''
---
tipo: esecuzione
progetto: "[[progetti/rete7.md|rete7]]"
inizio: 2026-10-13T11:10:00
fine: 2026-10-13T11:10:05
durata_s: 5
esito: bloccata
motivo: annullata
tono: attenzione
file_scritti: 0
tags:
  - brainiac/esecuzione
  - brainiac/tono/attenzione
---
''');
    });

    test('a legacy run: no start, no end, no numbers', () {
      expect(frontmatterOf(note('task:1791000000000')), '''
---
tipo: esecuzione
progetto: "[[progetti/Sandbox degli agenti.md|Sandbox degli agenti]]"
esito: senza esito
tono: senza-verdetto
file_scritti: 1
tags:
  - brainiac/esecuzione
  - brainiac/tono/senza-verdetto
---
''');
    });

    test('only the twelve keys, none a Bases namespace, all read back', () {
      const allowed = {
        'tipo',
        'progetto',
        'inizio',
        'fine',
        'durata_s',
        'esito',
        'motivo',
        'tono',
        'file_scritti',
        'token_out',
        'energia_gpu_wh',
        'tags',
      };
      for (final id in runs.keys) {
        for (final options in const [VaultNoteOptions(), allOptIns]) {
          final props = readFrontmatter(note(id, options: options))!;
          expect(allowed.containsAll(props.keys), isTrue, reason: id);
          for (final reserved in ['file', 'note', 'formula', 'this']) {
            expect(props.containsKey(reserved), isFalse, reason: id);
          }
          expect(props['tipo'], 'esecuzione');
          expect(props['tags'], contains('brainiac/esecuzione'));
        }
      }
    });
  });

  group('the body', () {
    test('the 18.12 rete7 note, as §4.1 draws it', () {
      expect(bodyOf(note('task:1791735173214')), '''

**fallita** · errore di comunicazione · 11 ott 2026, 18:12–18:31 · [[progetti/rete7.md|rete7]]

> [!warning] La chiamata al motore AI non è andata a buon fine: il file può essere a metà.

## File scritti
- [[codice/rete7/README.md.md|README.md]]
- [[codice/rete7/lib/game/water_grid.dart.md|lib/game/water_grid.dart]]
- [[codice/rete7/lib/main.dart.md|lib/main.dart]]

## Comandi
- 1 comando: `cat`

## Numeri
- Esecuzione task-1791735173214 · agente · dalla chat
- 18 min 11 s · 25 passi (3 falliti) · 12 iterazioni · 1 comando
- Token: 846.990 in ingresso, 9.120 in uscita
- Energia GPU nella finestra: 88,9 Wh (un massimo: comprende altro lavoro della GPU)
''');
    });

    test('never a level-one heading', () {
      for (final id in runs.keys) {
        final body = bodyOf(note(id, options: allOptIns));
        for (final line in body.split('\n')) {
          expect(line.startsWith('# '), isFalse, reason: '$id: $line');
        }
      }
    });

    test('the first line: word, reason, day with the month in letters, '
        'hours and project', () {
      final first = bodyOf(note('task:1791904860000')).trim().split('\n')[0];
      expect(
        first,
        '**passata con riserva** · limite di iterazioni raggiunto · '
        '13 ott 2026, 11:01–11:02 · [[progetti/rete7.md|rete7]]',
      );
      // Five seconds: one minute, not «11:10–11:10».
      final blocked = bodyOf(note('task:1791905400000')).trim().split('\n')[0];
      expect(
        blocked,
        '**bloccata** · annullata · 13 ott 2026, 11:10 · '
        '[[progetti/rete7.md|rete7]]',
      );
      final legacy = bodyOf(note('task:1791000000000')).trim().split('\n')[0];
      expect(
        legacy,
        '**senza esito** (prima dei verdetti) · '
        '[[progetti/Sandbox degli agenti.md|Sandbox degli agenti]]',
      );
    });

    test('a callout only where a cause outside may have left a file half '
        'written', () {
      expect(
        note('task:1792300000000'),
        contains(
          "> [!warning] L'app si è chiusa durante l'esecuzione: il file può "
          'essere a metà.',
        ),
      );
      // Stopped from outside, but nothing written: nothing to warn about.
      expect(note('task:1792100000000'), isNot(contains('[!warning]')));
      expect(note('task:1791819010000'), isNot(contains('[!warning]')));
    });

    test('the summary only for a run passed, with or without conditions, at '
        'most 600, scrubbed and neutralised', () {
      final passed = note('task:1791819010000');
      expect(passed, contains('## Riassunto\n'));
      final summary = passed
          .split('## Riassunto\n')[1]
          .split('\n\n')
          .skip(1)
          .first;
      expect(summary, endsWith('…'));
      expect(summary, contains(escapedPlaceholder));
      expect(summary, contains(r'\`WaterGrid.flow()\` con \#test e \[\[link'));
      expect(passed, isNot(contains('sk-FAKE')));
      final raw = runs['task:1791819010000']!.info.summary!;
      expect(raw.runes.length, greaterThan(600));

      final conditions = note('task:1791904860000');
      expect(
        conditions,
        contains(
          r'Parziale: &lt;b&gt;html&lt;/b&gt; &amp; \`\$\= dv.x\` '
          r'\{\{data\}\} \%\%nota\%\%',
        ),
      );
      for (final id in [
        'task:1791735173214',
        'task:1791905400000',
        'task:1792200000000',
        team1,
        'task:1791000000000',
      ]) {
        expect(note(id), isNot(contains('## Riassunto')), reason: id);
      }
    });

    test('the rationale with the summary, at most 300, only when it says '
        'more than the word and the reason', () {
      final conditions = note('task:1791904860000');
      expect(
        conditions,
        contains(
          '## Riassunto\nHa esaurito i 12 passi disponibili senza '
          'dichiararsi finita: quello che ha prodotto potrebbe essere '
          'incompleto.\n',
        ),
      );
      // A blocked run's rationale is not a summary: only behind «errori».
      expect(
        note('task:1791905400000'),
        isNot(contains('Fermata da te prima della fine.')),
      );
    });

    test('the summary only where it is the run\'s own account: never a team '
        'with a part that did not finish, never the autopilot\'s question '
        'after a stuck verify', () {
      // Both come out «passata con riserva», with every opt-in off, and both
      // summaries are text the app copied: a failed part's exception, a
      // toolchain's message (§11: never the output of a tool).
      String render(
        Map<String, String> props, {
        List<Map<String, String>> parts = const [],
        VaultNoteOptions options = const VaultNoteOptions(),
      }) {
        final g = KnowledgeGraph.fromJson({
          'nodes': [
            {
              'id': 'bgtask:1',
              'type': 'task',
              'label': 'x',
              'props': {
                'outcome': 'completed',
                'source': 'background',
                'project': rete7,
                'root': rete7,
                'startedAt': '2026-10-14T08:00:00.000Z',
                'durationMs': '600000',
                'verdict': 'passedWithConditions',
                ...props,
              },
            },
            for (var i = 0; i < parts.length; i++)
              {
                'id': 'bgtask:1/sub-$i',
                'type': 'task',
                'label': 'parte $i',
                'props': {
                  'outcome': 'completed',
                  'source': 'team',
                  'project': rete7,
                  'root': rete7,
                  'startedAt': '2026-10-14T08:0$i:00.000Z',
                  'durationMs': '60000',
                  'verdict': 'passed',
                  'stopCode': 'done',
                  ...parts[i],
                },
              },
          ],
          'edges': [
            for (var i = 0; i < parts.length; i++)
              {
                'from': 'bgtask:1/sub-$i',
                'to': 'bgtask:1',
                'relation': 'partOf',
              },
          ],
        });
        return renderRunNote(
          runFactsOf(g)['bgtask:1']!,
          touches: RunTouches.of(g),
          links: RunNoteLinks(
            project: VaultRef(projectNotePath('rete7'), 'rete7'),
          ),
          options: options,
          wallClock: rome,
        );
      }

      // A team whose synthesis failed: the parts' raw lines.
      final team = render({
        'subtasks': '2',
        'stopCode': 'unknown',
        'rationale':
            'Si è fermata senza dichiararsi finita e senza un errore: '
            'controlla i passi.',
        'summary':
            '- Prepara il client: fatto\n'
            '- Chiama le API: ERRORE: Exception: HTTP 403 from '
            'api.acme.internal: {"detail":"user mario.rossi@acme.it not in '
            'group finance-prod"}',
      });
      expect(team, contains('## Riassunto\nSi è fermata senza dichiararsi'));
      expect(team, isNot(contains('ERRORE')));
      expect(team, isNot(contains('acme')));
      expect(team, isNot(contains('Prepara il client')));

      // The autopilot's ask, quoting the red verify's first message.
      final stuck = render({
        'stopCode': 'noProgress',
        'rationale':
            'Due segmenti di fila senza progressi, anche dopo le correzioni: '
            'si è fermata a chiedere.',
        'summary':
            'Due segmenti di fila senza progressi (la verifica fallisce '
            'sempre su `lib/db.dart:12` («Connection refused: '
            'db.acme.internal:5432 user mario»)).',
      });
      expect(stuck, contains('## Riassunto\nDue segmenti di fila'));
      expect(stuck, isNot(contains('acme')));
      expect(stuck, isNot(contains('lib/db.dart')));

      // A team whose every part finished: its synthesis is a summary.
      final finished = render(
        {
          'subtasks': '2',
          'verdict': 'passed',
          'stopCode': 'done',
          'summary': 'La squadra ha rifatto la plancia e i suoi test.',
        },
        parts: [{}, {}],
      );
      expect(
        finished,
        contains('## Riassunto\nLa squadra ha rifatto la plancia'),
      );
    });

    test('a read-only team whose every part finished shows its synthesis: '
        'its parts decide, not its stop code', () {
      // Changed nothing, so `noOp` and «con riserva», like each of its parts.
      const readOnly = {'verdict': 'passedWithConditions', 'stopCode': 'noOp'};
      String render(List<Map<String, String>> parts, {String subtasks = '2'}) {
        final g = KnowledgeGraph.fromJson({
          'nodes': [
            {
              'id': 'bgtask:1',
              'type': 'task',
              'label': 'Analizza la plancia',
              'props': {
                'outcome': 'completed',
                'source': 'background',
                'project': rete7,
                'root': rete7,
                'startedAt': '2026-10-14T08:00:00.000Z',
                'durationMs': '600000',
                'subtasks': subtasks,
                ...readOnly,
                'rationale':
                    'Si è conclusa senza toccare niente. Se c\'era qualcosa '
                    'da fare, non è stato fatto.',
                'summary':
                    'La plancia ricalcola il flusso a ogni tocco: il collo '
                    'di bottiglia è WaterGrid.flow().',
              },
            },
            for (var i = 0; i < parts.length; i++)
              {
                'id': 'bgtask:1/sub-$i',
                'type': 'task',
                'label': 'parte $i',
                'props': {
                  'outcome': 'completed',
                  'source': 'team',
                  'project': rete7,
                  'root': rete7,
                  'startedAt': '2026-10-14T08:0$i:00.000Z',
                  'durationMs': '60000',
                  ...readOnly,
                  ...parts[i],
                },
              },
          ],
          'edges': [
            for (var i = 0; i < parts.length; i++)
              {
                'from': 'bgtask:1/sub-$i',
                'to': 'bgtask:1',
                'relation': 'partOf',
              },
          ],
        });
        return renderRunNote(
          runFactsOf(g)['bgtask:1']!,
          touches: RunTouches.of(g),
          links: RunNoteLinks(
            project: VaultRef(projectNotePath('rete7'), 'rete7'),
          ),
          wallClock: rome,
        );
      }

      const synthesis = 'La plancia ricalcola il flusso a ogni tocco';
      final allDone = render([
        {},
        {'verdict': 'passed', 'stopCode': 'answered'},
      ]);
      expect(allDone, contains('## Riassunto\nSi è conclusa senza toccare'));
      expect(allDone, contains('\n\n$synthesis'));

      // A part that failed or was blocked: its line was an exception.
      for (final bad in [
        {
          'outcome': 'failed',
          'verdict': 'failed',
          'stopCode': 'transportError',
        },
        {
          'outcome': 'completed',
          'verdict': 'blocked',
          'stopCode': 'toolDenied',
        },
        {'outcome': 'stopped', 'stopCode': 'iterationLimit'},
        {'outcome': 'completed', 'stopCode': 'noProgress'},
      ]) {
        expect(render([{}, bad]), isNot(contains(synthesis)), reason: '$bad');
      }
      // A part no longer in memory: nobody can say how it ended.
      expect(render([{}]), isNot(contains(synthesis)));
      expect(render([{}, {}], subtasks: '3'), isNot(contains(synthesis)));
    });

    test('the opt-in texts are read as command lines: a password given as an '
        'option or a short form is hidden there too', () {
      final g = KnowledgeGraph.fromJson({
        'nodes': [
          {
            'id': 'task:1',
            'type': 'task',
            'label': 'Entra con mysql -u root -pS3cretRoot2026 e svuota shop',
            'props': {
              'outcome': 'failed',
              'source': 'inline',
              'project': rete7,
              'root': rete7,
              'startedAt': '2026-10-14T08:00:00.000Z',
              'durationMs': '600000',
              'verdict': 'failed',
              'stopCode': 'unknown',
              'rationale':
                  'Exception: comando fallito: sshpass -p S3cretSsh2026 ssh h',
            },
          },
        ],
        'edges': [],
      });
      final text = renderRunNote(
        runFactsOf(g)['task:1']!,
        touches: RunTouches.of(g),
        links: RunNoteLinks(
          project: VaultRef(projectNotePath('rete7'), 'rete7'),
        ),
        options: allOptIns,
        wallClock: rome,
      );
      expect(text, contains('> Entra con mysql -u root $escapedPlaceholder'));
      expect(text, isNot(contains('S3cretRoot2026')));
      expect(text, contains('fallito: sshpass $escapedPlaceholder ssh h'));
      expect(text, isNot(contains('S3cretSsh2026')));
    });

    test('a gateway token in a recorded request is hidden in the note, '
        'whatever its random characters look like', () {
      // The vault's own scrubber misses about 1 token in 77 (its «looks
      // random» test); the note goes through scrubOutgoing too, so none
      // lands in the exported vault.
      final missed = <String>[];
      for (var i = 0; i < 6000 && missed.length < 5; i++) {
        final t = newGatewayToken();
        if (scrubSecrets(
          'collega Claude con $t',
          commandShapes: true,
        ).contains(t)) {
          missed.add(t);
        }
      }
      expect(
        missed,
        isNotEmpty,
        reason: 'the vault scrubber alone must miss some token',
      );
      for (final t in missed) {
        final g = KnowledgeGraph.fromJson({
          'nodes': [
            {
              'id': 'task:1',
              'type': 'task',
              'label': 'collega Claude con $t',
              'props': {
                'outcome': 'completed',
                'source': 'inline',
                'project': rete7,
                'root': rete7,
                'startedAt': '2026-10-14T08:00:00.000Z',
                'durationMs': '600000',
              },
            },
          ],
          'edges': [],
        });
        final text = renderRunNote(
          runFactsOf(g)['task:1']!,
          touches: RunTouches.of(g),
          links: RunNoteLinks(
            project: VaultRef(projectNotePath('rete7'), 'rete7'),
          ),
          options: allOptIns,
          wallClock: rome,
        );
        expect(text, contains('collega Claude con'));
        // The note escapes Markdown characters: look for the token as the
        // note would write it, and for its body.
        expect(text, isNot(contains(t)));
        expect(text, isNot(contains(mdText(t))));
        expect(text, isNot(contains(mdText(t.substring(5)))));
      }
    });

    test('a Plan run lists its proposals, never among the written files', () {
      final plan = note('task:1792000000000');
      expect(
        plan,
        contains(
          '## File proposti (modalità Piano)\n'
          '- [[codice/rete7/lib/plan.dart.md|lib/plan.dart]]\n'
          '- [[codice/rete7/lib/plan_old.dart.md|lib/plan_old.dart]]\n',
        ),
      );
      expect(plan, isNot(contains('## File scritti')));
      expect(plan, contains('file_scritti: 0\n'));
      expect(plan, contains('- Esecuzione task-1792000000000 · piano · '));
    });

    test('a team container lists its parts, and has no files, tokens in the '
        'frontmatter or energy', () {
      final container = note(team);
      expect(container, contains('file_scritti: 0\n'));
      expect(container, isNot(contains('token_out')));
      expect(container, isNot(contains('energia')));
      expect(container, isNot(contains('## File scritti')));
      expect(
        container,
        contains(
          '## Parti\n'
          '- [[esecuzioni/2026-10/2026-10-14 10.00 rete7 (2).md|14 ott 10:00]]'
          ' · agente: Plancia · passata\n'
          '- [[esecuzioni/2026-10/2026-10-14 10.03 rete7.md|14 ott 10:03]]'
          ' · agente: Test · fallita · errore di comunicazione\n',
        ),
      );
      expect(
        container,
        contains('- Token delle parti: 90.000 in ingresso, 5.000 in uscita'),
      );
      expect(
        container,
        contains(
          '- Esecuzione bgtask-1791990000000000 · agente · in background',
        ),
      );
    });

    test('a team subtask says whose part it is, and its agent', () {
      final child = note(team1);
      expect(
        child,
        contains(
          'Parte di [[esecuzioni/2026-10/2026-10-14 10.00 rete7.md|'
          '14 ott 10:00]] · agente: Test\n',
        ),
      );
      expect(child, contains('- Esecuzione bgtask-1791990000000000-sub-1 · '));
      expect(child, contains('energia_gpu_wh: 30\n'));
      expect(child, contains('- [[codice/rete7/test/hud_test.dart.md|'));
    });

    test('commands: only their programs, counted', () {
      expect(
        note('task:1791819010000'),
        contains('## Comandi\n- 2 comandi: `flutter` ×2\n'),
      );
      expect(
        note('task:1792200000000'),
        contains('## Comandi\n- 2 comandi: `npm`, `make`\n'),
      );
    });
  });

  group('the opt-ins', () {
    test('off: no request, no command line, no error text', () {
      for (final id in runs.keys) {
        final text = note(id);
        expect(text, isNot(contains('brainiac:')), reason: id);
        expect(text, isNot(contains('acqua')), reason: id);
        expect(text, isNot(contains('ClientException')), reason: id);
        expect(text, isNot(contains('StateError')), reason: id);
        expect(text, isNot(contains('<<')), reason: id);
        expect(text, isNot(contains('&lt;&lt;')), reason: id);
      }
    });

    test(
      'the fixture\'s HTTP body and fake keys never pass, whatever is on',
      () {
        for (final id in runs.keys) {
          for (final options in const [VaultNoteOptions(), allOptIns]) {
            final text = note(id, options: options);
            expect(text, isNot(contains('sk-FAKE')), reason: id);
            expect(text, isNot(contains('hunter2')), reason: id);
            expect(text, isNot(contains('upstream failed')), reason: id);
            expect(text, isNot(contains('html&gt;')), reason: id);
            expect(text, isNot(contains('postgres://')), reason: id);
            expect(text, isNot(contains('pw@')), reason: id);
            expect(text, isNot(contains('#0')), reason: id);
          }
        }
      },
    );

    test('«Testo delle richieste»: the first 80, scrubbed and neutralised, '
        'in its block', () {
      expect(
        note('task:1791735173214', options: allOptIns),
        contains(
          '%% brainiac:richiesta %%\n'
          '> [!quote] Richiesta\n'
          r'> Sistema \#griglia \[\[acqua\]\] a\|b &lt;%\* tR %&gt; \`\$\= dv\` '
          r'obsidian\://open?vault\=x'
          '\n%% brainiac:fine %%\n',
        ),
      );
    });

    test('«Comandi»: the first line of each, at most 120, in its block', () {
      expect(
        note('task:1791735173214', options: allOptIns),
        contains(
          '## Comandi\n'
          '- 1 comando: `cat`\n'
          '%% brainiac:comandi %%\n'
          r"- cat &gt; lib/game/water\_grid.dart &lt;&lt;'EOF'"
          '\n%% brainiac:fine %%\n',
        ),
      );
      expect(
        note('task:1792200000000', options: allOptIns),
        contains(
          '%% brainiac:comandi %%\n'
          '- $escapedPlaceholder npm run migrate\n'
          r'- sudo env A\=1 /usr/bin/make db'
          '\n%% brainiac:fine %%\n',
        ),
      );
    });

    test('«Testo degli errori»: the first line, at most 200, scrubbed, only '
        'for a failed or blocked run', () {
      final scrubbed = escapedPlaceholder;
      expect(
        note('task:1791735173214', options: allOptIns),
        contains(
          '%% brainiac:errore %%\n'
          '## Errore\n'
          'ClientException: HTTP 401, $scrubbed, '
          r'uri\=http://127.0.0.1:8081/v1/chat/completions'
          '\n%% brainiac:fine %%\n',
        ),
      );
      expect(
        note('task:1792200000000', options: allOptIns),
        contains('## Errore\nStateError: bad state, $scrubbed\n'),
      );
      expect(
        note('task:1791905400000', options: allOptIns),
        contains('## Errore\nFermata da te prima della fine.\n'),
      );
      expect(
        note('task:1791819010000', options: allOptIns),
        isNot(contains('brainiac:errore')),
      );
    });

    test('every block is closed, in order', () {
      for (final id in runs.keys) {
        final lines = note(id, options: allOptIns).split('\n');
        var open = false;
        for (final line in lines) {
          if (RegExp(
            r'^%% brainiac:(richiesta|comandi|errore) %%$',
          ).hasMatch(line)) {
            expect(open, isFalse, reason: id);
            open = true;
          } else if (line == '%% brainiac:fine %%') {
            expect(open, isTrue, reason: id);
            open = false;
          }
        }
        expect(open, isFalse, reason: id);
      }
    });
  });

  test('two renders of one run are byte for byte the same', () {
    for (final id in runs.keys) {
      expect(note(id, options: allOptIns), note(id, options: allOptIns));
    }
  });

  test('a project whose note the plan does not write is named, never '
      'linked: bare in the frontmatter, Markdown in the body', () {
    final text = renderRunNote(
      runs['task:1791735173214']!,
      touches: touches,
      links: const RunNoteLinks(
        project: VaultRef.unlinked('water_7'),
        files: {
          'file:$rete7/lib/game/water_grid.dart': VaultRef.unlinked(
            'lib/game/water_grid.dart',
          ),
        },
      ),
      wallClock: rome,
    );
    expect(text, contains('\nprogetto: water_7\n'));
    expect(bodyOf(text), contains(r'· water\_7'));
    expect(text, isNot(contains('[[')));
    // A file without a note either: its text, as Markdown.
    expect(bodyOf(text), contains('\n- lib/game/water\\_grid.dart\n'));
  });

  test('runFactsOf: the team from partOf, the commands from ran', () {
    final container = runs[team]!;
    expect(container.parts.map((r) => r.nodeId), [team0, team1]);
    expect(runs[team1]!.parent?.nodeId, team);
    expect(runs['task:1792000000000']!.planMode, isTrue);
    expect(runs['task:1791819010000']!.commands, [
      'flutter test',
      'cd $rete7 && flutter analyze',
    ]);
  });
}

/// The placeholder as `mdText` writes it: its brackets escaped.
final escapedPlaceholder = secretPlaceholder
    .replaceAll('[', r'\[')
    .replaceAll(']', r'\]');

const team = 'bgtask:1791990000000000';
const team0 = '$team/sub-0';
const team1 = '$team/sub-1';
