import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_exporter.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_ledger.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_manifest.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_names.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_plan.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_recap.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_run_note.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

// F6 spec §4.4, D14 and §16 commit 11: one recap per local day, from the
// memory by `startedAt` (tokens and energy too), the chat answers from the
// ledger, the Grafana link with the day's two midnights, and a recap that
// only grows. Memories and ledgers are invented, with the shapes of the
// real ones (§1.1).

/// The last Sunday of [month] in [year], at 00:00 UTC.
DateTime lastSunday(int year, int month) {
  var d = DateTime.utc(year, month + 1, 0);
  while (d.weekday != DateTime.sunday) {
    d = d.subtract(const Duration(days: 1));
  }
  return d;
}

/// Europe/Rome by the EU rule: +2 from 01:00 UTC on the last Sunday of
/// March to 01:00 UTC on the last Sunday of October, +1 the rest of the
/// year. A Dart test cannot set the process's time zone; this clock is it.
DateTime rome(DateTime instant) {
  final u = instant.toUtc();
  final summer = lastSunday(u.year, 3).add(const Duration(hours: 1));
  final winter = lastSunday(u.year, 10).add(const Duration(hours: 1));
  final hours = !u.isBefore(summer) && u.isBefore(winter) ? 2 : 1;
  final t = u.add(Duration(hours: hours));
  return DateTime.utc(
    t.year,
    t.month,
    t.day,
    t.hour,
    t.minute,
    t.second,
    t.millisecond,
  );
}

const homeDir = '/home/utente';
const workspace = '$homeDir/agent_workspace';
const rete7 = '$workspace/rete7';
const memoryFile = '$homeDir/.brainiac/knowledge_graph.json';

/// A run of the memory's JSON, started at the Rome time given.
Map<String, dynamic> run(
  String id,
  DateTime romeStart, {
  int minutes = 5,
  String verdict = 'passed',
  String stopCode = 'done',
  String? project = rete7,
  int? tokensIn,
  int? tokensOut,
  double? energy,
  int? subtasks,
}) {
  // Rome is +2 in October before the 25th and +1 after; the tests' starts
  // are given in Rome time and kept as instants.
  var start = romeStart.subtract(const Duration(hours: 1));
  if (rome(start).hour != romeStart.hour) {
    start = romeStart.subtract(const Duration(hours: 2));
  }
  return {
    'id': id,
    'type': 'task',
    'label': 'Una richiesta inventata',
    'props': {
      'outcome': verdict == 'passed' ? 'completed' : 'failed',
      'source': 'inline',
      'planMode': 'false',
      'project': ?project,
      'root': project ?? workspace,
      'startedAt': start.toIso8601String(),
      'durationMs': '${minutes * 60000}',
      'verdict': verdict,
      'stopCode': stopCode,
      'promptTokens': ?tokensIn?.toString(),
      'completionTokens': ?tokensOut?.toString(),
      'energyWh': ?energy?.toString(),
      'subtasks': ?subtasks?.toString(),
    },
  };
}

/// Rome wall time, as the DateTime fields `run` reads.
DateTime at(int month, int day, int hour, [int minute = 0]) =>
    DateTime.utc(2026, month, day, hour, minute);

Map<String, dynamic> memoryOf(List<Map<String, dynamic>> runs) => {
  'nodes': runs,
  'edges': <Map<String, dynamic>>[],
};

/// The shape of the installed app's memory (§1.1): 15 runs on 5 local days
/// — 11, 12, 13, 14 and 17 October — 14 on rete7 and 1 in the sandbox; the
/// 14th's starts at 01:55, still the 13th in UTC.
Map<String, dynamic> realShapedMemory() => memoryOf([
  for (var i = 0; i < 5; i++)
    run(
      'task:11-$i',
      at(10, 11, 17 + i, 24),
      verdict: 'failed',
      stopCode: i < 3 ? 'backendUnavailable' : 'transportError',
    ),
  run('task:12-0', at(10, 12, 8, 24)),
  run(
    'task:12-1',
    at(10, 12, 8, 45),
    verdict: 'passedWithConditions',
    stopCode: 'iterationLimit',
  ),
  for (var i = 0; i < 6; i++)
    run(
      'task:13-$i',
      at(10, 13, 20 + i ~/ 2, 22 + i * 5),
      verdict: i == 0
          ? 'passed'
          : i < 3
          ? 'blocked'
          : 'failed',
      stopCode: i == 0
          ? 'done'
          : i < 3
          ? 'cancelled'
          : 'backendUnavailable',
      tokensIn: 200000,
      tokensOut: 3000,
      energy: 23.4,
    ),
  run(
    'task:14-0',
    at(10, 14, 1, 55),
    verdict: 'failed',
    stopCode: 'backendUnavailable',
  ),
  run('task:17-0', at(10, 17, 18, 29), project: null),
]);

LedgerRow ledgerRow(String source, DateTime instant, {int out = 300}) =>
    LedgerRow(
      at: instant,
      source: source,
      completionTokens: out,
      promptTokens: 5000,
      durationMs: 4000,
    );

VaultRef runRef(String id) =>
    VaultRef('esecuzioni/2026-10/$id.md', 'nota di $id');

String frontmatterOf(String text) =>
    text.substring(0, text.indexOf('\n---\n', 4) + 5);

void main() {
  group('days', () {
    test('local midnight to local midnight: 25 hours on 25 October 2026 in '
        'Europe/Rome, 23 on 29 March; a run at 00:30 on the 25th is the '
        '25th\'s', () {
      final october = localMidnight(rome, 2026, 10, 25);
      expect(october, DateTime.utc(2026, 10, 24, 22));
      expect(localMidnight(rome, 2026, 10, 26), DateTime.utc(2026, 10, 25, 23));
      expect(localMidnight(rome, 2026, 3, 29), DateTime.utc(2026, 3, 28, 23));
      expect(localMidnight(rome, 2026, 3, 30), DateTime.utc(2026, 3, 29, 22));
      // Any clock: a fixed offset, the machine's own.
      expect(
        localMidnight(
          fixedOffsetWallClock(const Duration(hours: 2)),
          2026,
          10,
          13,
        ),
        DateTime.utc(2026, 10, 12, 22),
      );
      final local = localMidnight(localWallClock, 2026, 10, 13);
      expect(local, DateTime(2026, 10, 13).toUtc());

      final graph = KnowledgeGraph.fromJson(
        memoryOf([
          run('task:a', at(10, 25, 0, 30)),
          run('task:b', at(10, 24, 23, 50)),
          run('task:c', at(3, 29, 12)),
        ]),
      );
      final days = daysOf(runFactsOf(graph).values, wallClock: rome);
      expect(days.map((d) => isoDateOf(d)), [
        '2026-03-29',
        '2026-10-24',
        '2026-10-25',
      ]);
      expect(days[0].length, const Duration(hours: 23));
      expect(days[1].length, const Duration(hours: 24));
      expect(days[2].length, const Duration(hours: 25));
      expect(days[2].runIds, ['task:a']);
      expect(days[2].from, DateTime.utc(2026, 10, 24, 22));
      expect(days[2].to, DateTime.utc(2026, 10, 25, 23));
    });

    test('5 days from the real dates, the runs counted by startedAt', () {
      final graph = KnowledgeGraph.fromJson(realShapedMemory());
      final days = daysOf(runFactsOf(graph).values, wallClock: rome);
      expect(days.map(isoDateOf), [
        '2026-10-11',
        '2026-10-12',
        '2026-10-13',
        '2026-10-14',
        '2026-10-17',
      ]);
      expect(days.map((d) => d.runs.length), [5, 2, 6, 1, 1]);
      // 01:55 on the 14th is still the 13th in UTC: the local day wins.
      expect(days[3].runIds, ['task:14-0']);
    });
  });

  group('a recap (§4.4)', () {
    test('the exact frontmatter and the first sentence of 13 October', () {
      final graph = KnowledgeGraph.fromJson(realShapedMemory());
      final day = daysOf(runFactsOf(graph).values, wallClock: rome)[2];
      final text = renderRecapNote(
        day,
        run: runRef,
        grafana: defaultGrafanaAgentsDashboard,
      );
      expect(
        frontmatterOf(text),
        '---\n'
        'tipo: riepilogo\n'
        'giorno: 2026-10-13\n'
        'esecuzioni: 6\n'
        'passate: 1\n'
        'da_guardare: 2\n'
        'fallite: 0\n'
        'fermate_da_fuori: 3\n'
        'prima_dei_verdetti: 0\n'
        'motivo_principale: modello non raggiungibile\n'
        'token_in: 1200000\n'
        'token_out: 18000\n'
        'energia_gpu_wh: 140.4\n'
        'risposte_chat: 0\n'
        'tags:\n'
        '  - brainiac/riepilogo\n'
        '---\n',
      );
      expect(
        text,
        contains(
          '\n**martedì 13 ottobre 2026** · 6 esecuzioni: 1 passata, 2 da '
          'guardare, 3 fermate da fuori. Motivo più frequente: modello non '
          'raggiungibile (3 volte).\n',
        ),
      );
      expect(
        text,
        contains(
          '## Esecuzioni\n'
          '- [[esecuzioni/2026-10/task:13-0.md|nota di task:13-0]] · passata\n'
          '- [[esecuzioni/2026-10/task:13-1.md|nota di task:13-1]] · '
          'bloccata · annullata\n',
        ),
      );
      expect(
        text,
        contains(
          '## Consumi\n'
          '- Token delle esecuzioni: 1.200.000 in ingresso, 18.000 in uscita\n'
          '- Energia GPU nelle finestre delle esecuzioni: 140,4 Wh (un '
          'massimo: comprende altro lavoro della GPU)\n',
        ),
      );
    });

    test('the Grafana link spans the two local midnights, in ms; the '
        'Prometheus retention line', () {
      final graph = KnowledgeGraph.fromJson(realShapedMemory());
      final day = daysOf(runFactsOf(graph).values, wallClock: rome)[2];
      final from = DateTime.utc(2026, 10, 12, 22).millisecondsSinceEpoch;
      final to = DateTime.utc(2026, 10, 13, 22).millisecondsSinceEpoch;
      final link = grafanaDayLink(defaultGrafanaAgentsDashboard, day);
      expect(
        link,
        'http://localhost:3001/d/brainiacplus-agents?from=$from&to=$to',
      );
      expect(
        grafanaDayLink('$defaultGrafanaAgentsDashboard?orgId=1', day),
        endsWith('?orgId=1&from=$from&to=$to'),
      );
      expect(grafanaDayLink('file:///etc/passwd', day), isNull);
      expect(grafanaDayLink('javascript:alert(1)', day), isNull);

      final text = renderRecapNote(
        day,
        run: runRef,
        grafana: defaultGrafanaAgentsDashboard,
      );
      expect(
        text,
        endsWith(
          '\n[Apri il dashboard degli agenti su Grafana per questo giorno]'
          '($link)\n'
          'Prometheus tiene 15 giorni: dal 28 ottobre questo dashboard sarà '
          'vuoto.\n',
        ),
      );
      final none = renderRecapNote(day, run: runRef);
      expect(none, isNot(contains('Grafana')));
      expect(none, isNot(contains('Prometheus')));
    });

    test('a team counts its runs once and its tokens and energy once', () {
      final graph = KnowledgeGraph.fromJson({
        'nodes': [
          run('bgtask:1', at(10, 14, 10), subtasks: 2, tokensOut: 5000),
          run('bgtask:1/sub-0', at(10, 14, 10, 1), tokensOut: 2000, energy: 20),
          run(
            'bgtask:1/sub-1',
            at(10, 14, 10, 3),
            tokensOut: 3000,
            energy: 30,
            verdict: 'failed',
            stopCode: 'transportError',
          ),
        ],
        'edges': [
          {'from': 'bgtask:1/sub-0', 'to': 'bgtask:1', 'relation': 'partOf'},
          {'from': 'bgtask:1/sub-1', 'to': 'bgtask:1', 'relation': 'partOf'},
        ],
      });
      final day = daysOf(runFactsOf(graph).values, wallClock: rome).single;
      final head = frontmatterOf(renderRecapNote(day, run: runRef));
      expect(head, contains('\nesecuzioni: 3\n'));
      expect(head, contains('\ntoken_out: 5000\n'));
      expect(head, contains('\nenergia_gpu_wh: 50\n'));
      expect(head, contains('\nmotivo_principale: errore di comunicazione\n'));
    });

    test('from the ledger only the chat answers: inline rows that are not '
        'runs of this memory change nothing; a day with only chat answers '
        'has a recap', () {
      final graph = KnowledgeGraph.fromJson(realShapedMemory());
      final runs = runFactsOf(graph).values;
      final ledger = [
        // The other instance's runs, on the 9th and 10th (§1.1).
        ledgerRow('inline', DateTime.utc(2026, 10, 9, 12), out: 99999),
        ledgerRow('inline', DateTime.utc(2026, 10, 10, 12), out: 99999),
        // And a run of this memory, already counted from the memory.
        ledgerRow('inline', DateTime.utc(2026, 10, 13, 18, 30), out: 99999),
        ledgerRow('chat', DateTime.utc(2026, 10, 12, 9)),
        ledgerRow('chat', DateTime.utc(2026, 10, 12, 21, 30)), // 23:30 Rome
        ledgerRow('chat', DateTime.utc(2026, 10, 15, 9)),
      ];
      final without = daysOf(runs, wallClock: rome);
      final days = daysOf(runs, ledger: ledger, wallClock: rome);
      expect(days.map(isoDateOf), [
        '2026-10-11',
        '2026-10-12',
        '2026-10-13',
        '2026-10-14',
        '2026-10-15',
        '2026-10-17',
      ]);
      final thirteenth = days.firstWhere((d) => isoDateOf(d) == '2026-10-13');
      expect(
        renderRecapNote(thirteenth, run: runRef),
        renderRecapNote(without[2], run: runRef),
      );
      final twelfth = renderRecapNote(days[1], run: runRef);
      expect(frontmatterOf(twelfth), contains('\nrisposte_chat: 2\n'));
      expect(
        twelfth,
        contains(
          '- Risposte in chat su questa macchina: 2 (token: 10.000 in '
          'ingresso, 600 in uscita)\n',
        ),
      );
      final chatOnly = renderRecapNote(days[4], run: runRef);
      expect(frontmatterOf(chatOnly), contains('\nesecuzioni: 0\n'));
      expect(frontmatterOf(chatOnly), contains('\nrisposte_chat: 1\n'));
      expect(chatOnly, contains('** · nessuna esecuzione.\n'));
      expect(chatOnly, isNot(contains('## Esecuzioni')));
    });
  });

  group('in the plan, on the disk', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('vault_recap_'));
    tearDown(() => tmp.deleteSync(recursive: true));

    VaultRequest request(
      String root,
      Map<String, dynamic> graph, {
      String? ledger,
      DateTime? now,
    }) => VaultRequest(
      root: root,
      input: VaultInput(
        graph: graph,
        memory: memoryFile,
        home: homeDir,
        projects: const [VaultProject(rete7)],
        agentWorkspace: workspace,
        wallClock: rome,
        ledger: ledger,
        grafanaDashboard: defaultGrafanaAgentsDashboard,
        now: now,
      ),
      create: true,
      rules: const VaultRootRules(temporary: []),
    );

    String read(String root, String rel) =>
        File(p.join(root, rel)).readAsStringSync();

    test('a run from 23:50 to 00:20, with an export at 00:05 and one after '
        'it ends, lands in its start day\'s recap with its tokens and '
        'energy', () {
      final root = p.join(tmp.path, 'vault');
      final before = run('task:prima', at(10, 15, 21), tokensOut: 1000);
      final late = run(
        'task:tardi',
        at(10, 15, 23, 50),
        minutes: 30,
        tokensIn: 40000,
        tokensOut: 2500,
        energy: 12.5,
      );
      // At 00:05 the memory has only what finished.
      final first = exportVaultNow(request(root, memoryOf([before])));
      expect(first.errors, isEmpty);
      const recap = 'riepiloghi/2026-10-15.md';
      expect(read(root, recap), contains('\nesecuzioni: 1\n'));
      expect(
        File(p.join(root, 'riepiloghi/2026-10-16.md')).existsSync(),
        isFalse,
      );

      final second = exportVaultNow(request(root, memoryOf([before, late])));
      expect(second.written, contains(recap));
      final text = read(root, recap);
      expect(text, contains('\nesecuzioni: 2\n'));
      expect(text, contains('\ntoken_in: 40000\n'));
      expect(text, contains('\ntoken_out: 3500\n'));
      expect(text, contains('\nenergia_gpu_wh: 12.5\n'));
      expect(
        File(p.join(root, 'riepiloghi/2026-10-16.md')).existsSync(),
        isFalse,
      );
      final entry =
          (readVaultManifest(root) as ManifestLoaded).manifest.entries[recap]!;
      expect(entry.kind, 'recap');
      expect(entry.source, 'recap:2026-10-15');
      expect(entry.runs, ['task:prima', 'task:tardi']);
    });

    test('a memory that pruned a day\'s run never rewrites its recap', () {
      final root = p.join(tmp.path, 'vault');
      final a = run('task:a', at(10, 13, 9), tokensOut: 100);
      final b = run('task:b', at(10, 13, 10), tokensOut: 200);
      exportVaultNow(request(root, memoryOf([a, b])));
      const recap = 'riepiloghi/2026-10-13.md';
      final written = read(root, recap);
      expect(written, contains('\nesecuzioni: 2\n'));

      // The memory's cap of 200 dropped task:a; task:c came on the 14th.
      final c = run('task:c', at(10, 14, 9));
      final plan = planVault(
        request(root, memoryOf([b, c])).input,
        (readVaultManifest(root) as ManifestLoaded).manifest,
      );
      expect(plan.files.where((f) => f.path == recap), isEmpty);
      final report = exportVaultNow(request(root, memoryOf([b, c])));
      expect(report.errors, isEmpty);
      expect(report.changed, isEmpty);
      expect(read(root, recap), written);
      expect(read(root, 'riepiloghi/2026-10-14.md'), contains('esecuzioni: 1'));
      expect(
        (readVaultManifest(root) as ManifestLoaded)
            .manifest
            .entries[recap]!
            .runs,
        ['task:a', 'task:b'],
      );
    });

    test('the ledger is read in the export; the index lists the recaps of '
        'the last 7 days', () {
      final root = p.join(tmp.path, 'vault');
      final ledger = File(p.join(tmp.path, 'usage_ledger.jsonl'))
        ..writeAsStringSync(
          [
            jsonEncode({
              'at': '2026-10-12T09:00:00.000Z',
              'source': 'chat',
              'completionTokens': 300,
              'durationMs': 4000,
            }),
            '{"at": "torn',
            jsonEncode({
              'at': '2026-10-09T12:00:00.000Z',
              'source': 'inline',
              'completionTokens': 99999,
              'durationMs': 4000,
            }),
          ].join('\n'),
        );
      final report = exportVaultNow(
        request(
          root,
          realShapedMemory(),
          ledger: ledger.path,
          now: DateTime.utc(2026, 10, 19, 8),
        ),
      );
      expect(report.errors, isEmpty);
      expect(
        Directory(
          p.join(root, 'riepiloghi'),
        ).listSync().map((e) => p.basename(e.path)).toList()..sort(),
        [
          '2026-10-11.md',
          '2026-10-12.md',
          '2026-10-13.md',
          '2026-10-14.md',
          '2026-10-17.md',
        ],
      );
      expect(
        read(root, 'riepiloghi/2026-10-12.md'),
        contains('risposte_chat: 1'),
      );
      expect(read(root, 'riepiloghi/2026-10-13.md'), contains('&to='));
      final home = read(root, 'BrainiacPlus.md');
      // 13 to 19 October: the 11th and 12th are older than 7 days.
      expect(
        home,
        contains(
          '## Ultimi 7 giorni\n'
          '- [[riepiloghi/2026-10-17.md|2026-10-17]]\n'
          '- [[riepiloghi/2026-10-14.md|2026-10-14]]\n'
          '- [[riepiloghi/2026-10-13.md|2026-10-13]]\n',
        ),
      );
      expect(
        exportVaultNow(
          request(
            root,
            realShapedMemory(),
            ledger: ledger.path,
            now: DateTime.utc(2026, 10, 19, 20),
          ),
        ).writes,
        0,
      );
    });
  });

  test('a ledger file that is not there reads as none', () {
    expect(readLedgerRows('/non/esiste/usage_ledger.jsonl'), isEmpty);
  });
}

String isoDateOf(VaultDay d) =>
    '${d.day.year}-${d.day.month.toString().padLeft(2, '0')}-'
    '${d.day.day.toString().padLeft(2, '0')}';
