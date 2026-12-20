import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/observability/grafana_links.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_ledger.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_ledger.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_recap.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

// F6 spec §16 commit 11, D20: the vault reads the usage ledger with its own
// pure reader, because the app's (`usage_ledger.dart`) reaches Flutter.
// This Flutter test keeps the two in step — the same rows from the same
// lines, the same lines skipped — and the recap's Grafana link equal to the
// app's.

void expectSame(LedgerRow row, UsageRecord record) {
  expect(row.at, record.at);
  expect(row.at.isUtc, record.at.isUtc);
  expect(row.source, record.source);
  expect(row.project, record.project);
  expect(row.model, record.model);
  expect(row.promptTokens, record.promptTokens);
  expect(row.completionTokens, record.completionTokens);
  expect(row.estimated, record.estimated);
  expect(row.durationMs, record.durationMs);
  expect(row.energyWh, record.energyWh);
}

void main() {
  final records = [
    UsageRecord(
      at: DateTime.utc(2026, 10, 12, 9, 30, 1, 250),
      source: 'chat',
      project: '/home/utente/agent_workspace/rete7',
      model: 'qwen3.8-27b',
      promptTokens: 5120,
      completionTokens: 312,
      estimated: true,
      durationMs: 4100,
      energyWh: 0.8,
    ),
    // A local time without an offset, as `DateTime.now()` writes it.
    UsageRecord(
      at: DateTime(2026, 10, 17, 23, 59, 59),
      source: 'chat',
      completionTokens: 40,
      durationMs: 900,
    ),
    UsageRecord(
      at: DateTime.utc(2026, 10, 13, 18, 30),
      source: 'inline',
      promptTokens: 846990,
      completionTokens: 9120,
      durationMs: 1091000,
      energyWh: 88,
    ),
    UsageRecord(
      at: DateTime.utc(2026, 10, 14),
      source: 'background',
      project: 'agent_workspace',
      completionTokens: 1,
      durationMs: 0,
    ),
  ];

  test('the reader agrees with UsageRecord.toJson, field by field', () {
    for (final r in records) {
      final line = jsonEncode(r.toJson());
      final row = parseLedgerLine(line);
      expect(row, isNotNull, reason: line);
      expectSame(row!, r);
      // And the app reads it back the same way.
      expectSame(
        row,
        UsageRecord.fromJson(jsonDecode(line) as Map<String, dynamic>),
      );
    }
  });

  test('it skips exactly the lines the app skips', () async {
    final lines = [
      ...records.map((r) => jsonEncode(r.toJson())),
      '',
      '   ',
      '{"at": "2026-10-12T09:00:00Z", "source": "chat", "completionTok',
      '[]',
      '"una stringa"',
      jsonEncode({'source': 'chat', 'completionTokens': 1, 'durationMs': 1}),
      jsonEncode({
        'at': '2026-10-12T09:00:00Z',
        'source': 'chat',
        'durationMs': 1,
      }),
      jsonEncode({
        'at': '2026-10-12T09:00:00Z',
        'source': 'chat',
        'completionTokens': '12',
        'durationMs': 1,
      }),
      jsonEncode({
        'at': '2026-10-12T09:00:00Z',
        'source': 'chat',
        'completionTokens': 12,
        'durationMs': 1,
        'promptTokens': 1.5,
      }),
      jsonEncode({
        'at': 'ieri',
        'source': 'chat',
        'completionTokens': 12,
        'durationMs': 1,
      }),
      jsonEncode({
        'at': '2026-10-12T09:00:00Z',
        'source': 'chat',
        'completionTokens': 12,
        'durationMs': 1,
        'energyWh': 3,
        'estimated': false,
      }),
    ];
    final dir = Directory.systemTemp.createTempSync('vault_ledger_compat_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File(p.join(dir.path, 'usage_ledger.jsonl'))
      ..writeAsStringSync('${lines.join('\n')}\n');

    final app = await JsonlUsageLedger(() async => file).readAll();
    final ours = readLedgerRows(file.path);
    expect(ours, hasLength(app.length));
    expect(app, hasLength(records.length + 1));
    for (var i = 0; i < app.length; i++) {
      expectSame(ours[i], app[i]);
    }
    expect(ours.last.energyWh, 3.0);
  });

  test('the recap\'s Grafana dashboard is the app\'s', () {
    expect(defaultGrafanaAgentsDashboard, grafanaAgentsDashboard.toString());
  });
}
