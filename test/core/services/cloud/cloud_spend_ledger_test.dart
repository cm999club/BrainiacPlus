import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/cloud/cloud_prices.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_spend_ledger.dart';
import 'package:flutter_test/flutter_test.dart';

String _mode(String path) =>
    (Process.runSync('stat', ['-c', '%a', path]).stdout as String).trim();

CloudSpendRecord _record(DateTime at, double usd, {String project = '/p/a'}) =>
    CloudSpendRecord(
      at: at,
      project: project,
      provider: CloudProviderId.anthropic,
      model: 'claude-opus-5-5',
      usage: const CloudUsage(inputTokens: 10, outputTokens: 2),
      usd: usd,
    );

void main() {
  test('un record fa andata e ritorno, senza contenuto', () {
    final r = CloudSpendRecord(
      at: DateTime(2026, 11, 21, 9),
      project: '/p/a',
      provider: CloudProviderId.anthropic,
      model: 'claude-opus-4-8',
      usage: const CloudUsage(
        inputTokens: 1,
        cacheWriteTokens: 2,
        cacheReadTokens: 3,
        outputTokens: 4,
      ),
      usd: 0.25,
      estimated: true,
    );
    final json = r.toJson();
    expect(json.keys, containsAll(['at', 'project', 'provider', 'model']));
    final back = CloudSpendRecord.fromJson(json);
    expect(back.at, r.at);
    expect(back.project, '/p/a');
    expect(back.provider, CloudProviderId.anthropic);
    expect(back.model, 'claude-opus-4-8');
    expect(back.usage.toJson(), r.usage.toJson());
    expect(back.usd, 0.25);
    expect(back.estimated, isTrue);
  });

  group('JsonlCloudSpendLedger', () {
    late Directory dir;
    late File file;
    late JsonlCloudSpendLedger ledger;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('cloud_spend');
      file = File('${dir.path}/.brainiac/cloud_spend.jsonl');
      ledger = JsonlCloudSpendLedger(() async => file);
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test('una riga per chiamata, file solo del proprietario', () async {
      await ledger.append(_record(DateTime(2026, 11, 1), 1));
      await ledger.append(_record(DateTime(2026, 11, 2), 2));
      expect(file.readAsLinesSync(), hasLength(2));
      expect(_mode(file.path), '600');
      expect((await ledger.readAll()).map((r) => r.usd), [1, 2]);
    });

    test('una riga rotta in mezzo si salta, le altre restano', () async {
      await ledger.append(_record(DateTime(2026, 11, 1), 1));
      file.writeAsStringSync('{rotta\n', mode: FileMode.append);
      await ledger.append(_record(DateTime(2026, 11, 2), 2));
      expect((await ledger.readAll()).map((r) => r.usd), [1, 2]);
    });

    test('senza file non c\'è spesa', () async {
      expect(await ledger.readAll(), isEmpty);
    });
  });

  group('la spesa del mese', () {
    test('il cambio d\'anno: conta solo il mese di adesso', () {
      final records = [
        _record(DateTime(2026, 12, 31, 23, 59, 59), 5),
        _record(DateTime(2027, 1, 1), 3),
      ];
      expect(monthToDateUsd(records, '/p/a', DateTime(2027, 1, 1, 12)), 3);
      expect(
        monthToDateUsd(records, '/p/a', DateTime(2026, 12, 31, 23, 59, 59)),
        5,
      );
    });

    test('lo stesso progetto scritto in due modi è una spesa sola', () {
      final records = [
        _record(DateTime(2026, 11, 3), 1, project: '/p/a/'),
        _record(DateTime(2026, 11, 4), 2, project: '/p/x/../a'),
        _record(DateTime(2026, 11, 5), 4, project: '/p/b'),
      ];
      expect(monthToDateUsd(records, '/p/a', DateTime(2026, 11, 21)), 3);
    });

    test('startOfNextMonth e monthKey', () {
      expect(startOfNextMonth(DateTime(2026, 12, 31, 23)), DateTime(2027));
      expect(startOfNextMonth(DateTime(2026, 11, 21)), DateTime(2026, 12));
      expect(monthKey(DateTime(2026, 11, 21)), '2026-11');
      expect(monthKey(DateTime(2027, 1, 1)), '2027-01');
    });
  });

  group('lo stato del tetto', () {
    test('ok, avviso all\'80 %, tetto raggiunto', () {
      expect(budgetState(spentUsd: 15.99, capUsd: 20), BudgetState.ok);
      expect(budgetState(spentUsd: 16.00, capUsd: 20), BudgetState.warn);
      expect(budgetState(spentUsd: 19.99, capUsd: 20), BudgetState.warn);
      expect(budgetState(spentUsd: 20.00, capUsd: 20), BudgetState.capReached);
      expect(budgetState(spentUsd: 25, capUsd: 20), BudgetState.capReached);
    });
  });

  test('una riga troncata a metà di un carattere non perde le altre', () async {
    final dir = Directory.systemTemp.createTempSync('ledger_torn');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/cloud_spend.jsonl');
    final ledger = JsonlCloudSpendLedger(() async => file);
    await ledger.append(
      CloudSpendRecord(
        at: DateTime(2026, 11, 21),
        project: '/p/città',
        provider: CloudProviderId.anthropic,
        model: 'claude-opus-5-5',
        usage: const CloudUsage(outputTokens: 1),
        usd: 1.5,
      ),
    );
    // A crash mid-write: the next line stops inside «à» (two bytes).
    final torn = utf8.encode('{"project":"/p/citt');
    file.writeAsBytesSync([...torn, 0xC3], mode: FileMode.append);
    final records = await ledger.readAll();
    expect(records, hasLength(1));
    expect(records.single.project, '/p/città');
  });
}
