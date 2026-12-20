import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/cloud/cloud_engine_store.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:flutter_test/flutter_test.dart';

String _mode(String path) =>
    (Process.runSync('stat', ['-c', '%a', path]).stdout as String).trim();

void main() {
  late Directory home;
  late CloudEngineStore store;

  final accepted = DateTime(2026, 11, 21, 10, 30);
  final full = ProjectCloudEngine(
    provider: CloudProviderId.anthropic,
    model: 'claude-sonnet-5-5',
    capUsd: 30,
    contextChars: 200000,
    refusalFallback: false,
    acceptedAt: accepted,
    localUntil: DateTime(2026, 12, 1),
    warnedMonth: '2026-11',
  );

  setUp(() {
    home = Directory.systemTemp.createTempSync('cloud_store');
    store = CloudEngineStore(home: home.path);
  });
  tearDown(() => home.deleteSync(recursive: true));

  test('il file sta in ~/.brainiac', () {
    expect(store.file.path, '${home.path}/.brainiac/cloud_engines.json');
  });

  test('andata e ritorno con tutti i campi', () {
    expect(store.write('/p/alfa', full), isTrue);
    final back = store.read('/p/alfa')!;
    expect(back.provider, CloudProviderId.anthropic);
    expect(back.model, 'claude-sonnet-5-5');
    expect(back.capUsd, 30);
    expect(back.contextChars, 200000);
    expect(back.refusalFallback, isFalse);
    expect(back.acceptedAt, accepted);
    expect(back.localUntil, DateTime(2026, 12, 1));
    expect(back.warnedMonth, '2026-11');
  });

  test('i predefiniti della spec', () {
    final e = ProjectCloudEngine(
      provider: CloudProviderId.anthropic,
      model: 'claude-opus-5-5',
      acceptedAt: accepted,
    );
    expect(e.capUsd, 20.0);
    expect(e.contextChars, 120000);
    expect(e.refusalFallback, isTrue);
    expect(e.localUntil, isNull);
    expect(e.warnedMonth, isNull);
  });

  test('lo stesso progetto scritto in tre modi è una voce sola', () {
    store.write('/a/b/', full);
    expect(store.read('/a/b'), isNotNull);
    expect(store.read('/a/x/../b'), isNotNull);
    expect(store.readAll().keys, ['/a/b']);
    expect(CloudEngineStore.keyFor('/a/b/'), '/a/b');
  });

  test('write con null toglie la voce', () {
    store.write('/p/alfa', full);
    store.write('/p/beta', full);
    expect(store.write('/p/alfa', null), isTrue);
    expect(store.read('/p/alfa'), isNull);
    expect(store.read('/p/beta'), isNotNull);
  });

  test('il file è solo del suo proprietario, senza resti temporanei', () {
    store.write('/p/alfa', full);
    expect(_mode(store.file.path), '600');
    expect(File('${store.file.path}.tmp').existsSync(), isFalse);
  });

  group('un file che non vale', () {
    void raw(Object json) => (store.file..createSync(recursive: true))
        .writeAsStringSync(json is String ? json : jsonEncode(json));

    test('rotto o di un altro schema: vuoto', () {
      raw('{non è json');
      expect(store.readAll(), isEmpty);
      raw({'schema': 2, 'projects': {}});
      expect(store.readAll(), isEmpty);
    });

    test('una voce con un servizio sconosciuto si salta', () {
      raw({
        'schema': 1,
        'projects': {
          '/p/alfa': {...full.toJson(), 'provider': 'sconosciuto'},
          '/p/beta': full.toJson(),
        },
      });
      expect(store.readAll().keys, ['/p/beta']);
    });

    test('i valori fuori misura tornano nell\'intervallo', () {
      raw({
        'schema': 1,
        'projects': {
          '/p/alfa': {...full.toJson(), 'contextChars': 999999, 'capUsd': 0},
        },
      });
      final e = store.read('/p/alfa')!;
      expect(e.contextChars, 400000);
      expect(e.capUsd, 20.0);
    });
  });

  test('localNow: falso senza data, vero prima, falso da quel momento', () {
    final e = ProjectCloudEngine(
      provider: CloudProviderId.anthropic,
      model: 'claude-opus-5-5',
      acceptedAt: accepted,
      localUntil: DateTime(2026, 12, 1),
    );
    expect(
      full.copyWith(clearLocalUntil: true).localNow(DateTime(2026)),
      false,
    );
    expect(e.localNow(DateTime(2026, 11, 30, 23, 59)), isTrue);
    expect(e.localNow(DateTime(2026, 12, 1)), isFalse);
    expect(e.localNow(DateTime(2026, 12, 2)), isFalse);
  });

  test('copyWith tiene ciò che non cambia', () {
    final next = full.copyWith(capUsd: 50);
    expect(next.capUsd, 50);
    expect(next.model, full.model);
    expect(next.acceptedAt, full.acceptedAt);
    expect(next.localUntil, full.localUntil);
  });

  test('un file di una versione più nuova non si sovrascrive', () {
    final newer = jsonEncode({
      'schema': CloudEngineStore.schemaVersion + 1,
      'projects': {'/p/beta': <String, Object?>{}},
    });
    (store.file..createSync(recursive: true)).writeAsStringSync(newer);
    expect(store.write('/p/alfa', full), isFalse);
    expect(store.file.readAsStringSync(), newer);
  });

  test('lo stesso progetto attraverso un link è uno solo', () {
    final real = Directory('${home.path}/vero')..createSync();
    final link = Link('${home.path}/collegamento')..createSync(real.path);
    expect(
      CloudEngineStore.keyFor(link.path),
      CloudEngineStore.keyFor(real.path),
    );
    store.write(link.path, full);
    expect(store.read(real.path), isNotNull);
  });
}
