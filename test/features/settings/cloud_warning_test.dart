import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/services/cloud/cloud_engine_store.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_prices.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_spend_ledger.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/settings/providers/cloud_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/project_llm_client_provider.dart';
import 'package:dio/dio.dart' show Headers, ResponseBody;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/services/cloud/cloud_bridge_support.dart' as cloud;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory home;
  late Directory project;
  late CloudEngineStore store;
  late DateTime now;
  late List<String> said;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    home = Directory.systemTemp.createTempSync('cloud_warning');
    project = Directory.systemTemp.createTempSync('cloud_warning_project');
    File(
      '${project.path}/.env',
    ).writeAsStringSync('ANTHROPIC_API_KEY=${cloud.fakeKey}\n');
    store = CloudEngineStore(home: home.path)
      ..write(
        project.path,
        ProjectCloudEngine(
          provider: CloudProviderId.anthropic,
          model: 'claude-opus-5-5',
          acceptedAt: DateTime(2026, 11, 1),
        ),
      );
    now = DateTime(2026, 11, 21, 12);
    said = [];
  });
  tearDown(() {
    home.deleteSync(recursive: true);
    project.deleteSync(recursive: true);
  });

  ProviderContainer container() {
    final c = ProviderContainer(
      overrides: [
        cloudEngineStoreProvider.overrideWithValue(store),
        cloudSpendLedgerProvider.overrideWithValue(cloud.MemoryLedger()),
        cloudClockProvider.overrideWithValue(() => now),
        cloudWarningSinkProvider.overrideWithValue(said.add),
        cloudInnerAdapterProvider.overrideWithValue(
          cloud.FakeInner((_) => cloud.sseFixture('text')),
        ),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  CloudSpendRecord spend(double usd, DateTime at) => CloudSpendRecord(
    at: at,
    project: project.path,
    provider: CloudProviderId.anthropic,
    model: 'claude-opus-5-5',
    usage: const CloudUsage(outputTokens: 1),
    usd: usd,
  );

  test('l\'avviso all\'80 %: una volta al mese', () async {
    final c = container();
    final spendNotifier = c.read(cloudSpendRecordsProvider.notifier);
    await Future<void>.delayed(Duration.zero);
    spendNotifier.add(spend(10, now));
    expect(said, isEmpty);
    spendNotifier.add(spend(6, now));
    expect(said, [
      'Questo progetto ha usato l\'80 % del tetto mensile (16,00 di 20,00 \$)',
    ]);
    spendNotifier.add(spend(1, now));
    expect(said, hasLength(1), reason: 'una volta sola in un mese');
    expect(store.read(project.path)!.warnedMonth, '2026-11');

    // Il mese dopo l'avviso può tornare.
    now = DateTime(2026, 12, 2, 9);
    spendNotifier.add(spend(17, now));
    expect(said, hasLength(2));
  });

  test('dopo l\'avviso la run continua con lo stesso client', () async {
    final c = container();
    // The client a run captured when it started.
    final client = c.read(
      projectLlmClientProvider(ProjectClientKey(projectPath: project.path)),
    );
    await Future<void>.delayed(Duration.zero);
    // The warning writes `warnedMonth`: the project's engine changes.
    c.read(cloudSpendRecordsProvider.notifier).add(spend(17, now));
    expect(said, hasLength(1));
    final text = await client.chatStream([ChatMessage.user('Ciao')]).join();
    expect(text, isNotEmpty);
    expect(
      c.read(cloudSpendRecordsProvider),
      hasLength(2),
      reason: 'the call after the warning is counted too',
    );
  });

  // Review Focus 5: the month changes while the app stays open.
  test('il primo del mese il tetto riparte, senza riavviare', () async {
    final c = container();
    now = DateTime(2026, 11, 30, 23, 59, 59);
    c.read(cloudSpendRecordsProvider.notifier).add(spend(25, now));
    final client = c.read(
      projectLlmClientProvider(ProjectClientKey(projectPath: project.path)),
    );
    await expectLater(
      client.chatStream([ChatMessage.user('Ciao')]).join(),
      throwsA(isA<CloudCapException>()),
    );
    now = DateTime(2026, 12, 1);
    final text = await client.chatStream([ChatMessage.user('Ciao')]).join();
    expect(text, isNotEmpty);
  });

  test('«in locale questo mese» scade da sola', () async {
    // A real clock. The exemption must outlive the lines up to the first
    // reading: 80 ms were not enough on a busy CI machine.
    final c = ProviderContainer(
      overrides: [
        cloudEngineStoreProvider.overrideWithValue(store),
        cloudSpendLedgerProvider.overrideWithValue(cloud.MemoryLedger()),
        cloudClockProvider.overrideWithValue(DateTime.now),
      ],
    );
    addTearDown(c.dispose);
    final engine = store.read(project.path)!;
    c
        .read(cloudEnginesProvider.notifier)
        .set(
          project.path,
          engine.copyWith(
            localUntil: DateTime.now().add(const Duration(seconds: 2)),
          ),
        );
    final seen = <bool>[];
    c.listen(
      projectCloudEngineProvider(project.path),
      (_, next) => seen.add(next != null),
      fireImmediately: true,
    );
    expect(seen, [false]);
    final waited = Stopwatch()..start();
    while (!seen.last && waited.elapsed < const Duration(seconds: 15)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(seen.last, isTrue, reason: 'the cloud is back without a restart');
  });

  test('al tetto la chiamata alza la card del progetto', () async {
    final c = container();
    c.read(cloudSpendRecordsProvider.notifier).add(spend(25, now));
    final client = c.read(
      projectLlmClientProvider(ProjectClientKey(projectPath: project.path)),
    );
    await expectLater(client.chatStream([]).join(), throwsA(anything));
    final notice = c.read(
      cloudCapNoticesProvider,
    )[CloudEngineStore.keyFor(project.path)]!;
    expect(notice.projectPath, CloudEngineStore.keyFor(project.path));
    expect(notice.capUsd, 20);
    expect(notice.spentUsd, 25);
  });

  group('il controllo prima di ogni chiamata', () {
    ResponseBody localStream(String text) => ResponseBody(
      Stream.value(
        Uint8List.fromList(
          utf8.encode(
            'data: ${jsonEncode({
              'choices': [
                {
                  'delta': {'content': text},
                },
              ],
            })}\n\ndata: [DONE]\n\n',
          ),
        ),
      ),
      200,
      headers: {
        Headers.contentTypeHeader: ['text/event-stream'],
      },
    );

    ProviderContainer withWire(CloudSpendLedger ledger, cloud.FakeInner inner) {
      final c = ProviderContainer(
        overrides: [
          cloudEngineStoreProvider.overrideWithValue(store),
          cloudSpendLedgerProvider.overrideWithValue(ledger),
          cloudClockProvider.overrideWithValue(() => now),
          cloudWarningSinkProvider.overrideWithValue(said.add),
          cloudInnerAdapterProvider.overrideWithValue(inner),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    cloud.FakeInner wire() => cloud.FakeInner(
      (s) => s.options.uri.host == 'api.anthropic.com'
          ? cloud.sseFixture('text')
          : localStream('dal locale'),
    );

    OllamaService clientOf(ProviderContainer c) => c.read(
      projectLlmClientProvider(ProjectClientKey(projectPath: project.path)),
    );

    test('al tetto, la prima chiamata aspetta il registro', () async {
      final ledger = _SlowLedger([spend(25, now)]);
      final inner = wire();
      final client = clientOf(withWire(ledger, inner));
      final call = client.chatStream([ChatMessage.user('Ciao')]).join();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      ledger.loaded.complete();
      await expectLater(call, throwsA(isA<CloudCapException>()));
      expect(inner.seen, isEmpty);
    });

    test('un registro illeggibile ferma il cloud, non lo libera', () async {
      final inner = wire();
      final client = clientOf(withWire(_BrokenLedger(), inner));
      await expectLater(
        client.chatStream([ChatMessage.user('Ciao')]).join(),
        throwsA(
          isA<OllamaException>().having(
            (e) => e.message,
            'message',
            contains('Non riesco a leggere la spesa del mese'),
          ),
        ),
      );
      expect(inner.seen, isEmpty);
    });

    test('spento il cloud, il client di una run passa al locale', () async {
      final inner = wire();
      final c = withWire(cloud.MemoryLedger(), inner);
      final client = clientOf(c);
      c.read(cloudEnginesProvider.notifier).set(project.path, null);
      expect(
        await client.chatStream([ChatMessage.user('Ciao')]).join(),
        'dal locale',
      );
      expect(
        inner.seen.where((s) => s.options.uri.host == 'api.anthropic.com'),
        isEmpty,
      );
    });

    test('«in locale questo mese» sposta anche il client di una run', () async {
      final inner = wire();
      final c = withWire(cloud.MemoryLedger(), inner);
      c.read(cloudSpendRecordsProvider.notifier).add(spend(25, now));
      final client = clientOf(c);
      final engine = store.read(project.path)!;
      c
          .read(cloudEnginesProvider.notifier)
          .set(
            project.path,
            engine.copyWith(localUntil: startOfNextMonth(now)),
          );
      expect(
        await client.chatStream([ChatMessage.user('Ciao')]).join(),
        'dal locale',
      );
      expect(c.read(cloudCapNoticesProvider), isEmpty);
    });
  });
}

/// A ledger whose file is read only when the test says so.
class _SlowLedger implements CloudSpendLedger {
  _SlowLedger(this.records);

  final List<CloudSpendRecord> records;
  final loaded = Completer<void>();

  @override
  Future<void> append(CloudSpendRecord record) async {}

  @override
  Future<List<CloudSpendRecord>> readAll() async {
    await loaded.future;
    return records;
  }
}

/// A ledger that cannot be read.
class _BrokenLedger implements CloudSpendLedger {
  @override
  Future<void> append(CloudSpendRecord record) async {}

  @override
  Future<List<CloudSpendRecord>> readAll() async =>
      throw const FileSystemException('permesso negato');
}
