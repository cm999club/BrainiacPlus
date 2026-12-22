import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/echo/echo_link.dart';
import 'package:brainiac_plus/core/echo/echo_store.dart';
import 'package:brainiac_plus/core/echo/echo_wire.dart';
import 'package:brainiac_plus/core/echo/io/echo_discovery.dart';
import 'package:brainiac_plus/features/connections/echo/echo_hub.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/fake_echo.dart';

class _Brain implements EchoBrain {
  @override
  Future<String?> transcribe(Uint8List pcm) async => null;
  @override
  Future<String?> answer(String request) async => null;
  @override
  Future<Uint8List?> speak(String text) async => null;
  @override
  String get stillThinking => '';
  @override
  String get failed => '';
}

void main() {
  late Directory home;
  late FakeEcho echo;
  late List<FoundEcho> network;

  setUp(() async {
    home = await Directory.systemTemp.createTemp('echo_hub');
    echo = await FakeEcho.start();
    network = [];
  });
  tearDown(() async {
    await echo.stop();
    await home.delete(recursive: true);
  });

  EchoHub open() {
    final hub = EchoHub(
      store: EchoStore(home.path),
      brain: _Brain(),
      find: () async => network,
      firstRetry: const Duration(milliseconds: 20),
    );
    addTearDown(hub.dispose);
    return hub;
  }

  Future<void> until(bool Function() met) async {
    final limit = DateTime.now().add(const Duration(seconds: 15));
    while (!met()) {
      if (DateTime.now().isAfter(limit)) fail('it never happened');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  test('linked, dropped, found again, forgotten', () async {
    final hub = open();
    await hub.add('127.0.0.1', port: echo.port);
    expect(echo.paired, isTrue);
    expect(EchoStore(home.path).read().single.key, echo.key);
    await until(() => hub.state.single.online);
    final entry = hub.state.single;
    expect((entry.device.name, entry.device.model), ('Cucina', 'Echo Dot 2'));

    hub.setVolume(entry.device.id, 0.3);
    hub.setMuted(entry.device.id, true);

    echo.got.clear();
    echo.drop();
    await until(() => echo.got.contains(EchoMsg.listEntitiesRequest));
    await until(() => hub.state.single.online);

    expect(await hub.forget(entry.device.id), isTrue);
    expect(echo.paired, isFalse);
    expect(hub.state, isEmpty);
    expect(EchoStore(home.path).read(), isEmpty);
  });

  test('an Echo with the key of another system is said, not taken', () async {
    echo.key = Uint8List.fromList(List.filled(32, 7));
    final hub = open();
    await expectLater(
      hub.add('127.0.0.1', port: echo.port),
      throwsA(isA<EchoAlreadyPairedException>()),
    );
    expect(hub.state, isEmpty);
    // The person has that key: it is used as it is, and the Echo keeps it.
    await hub.add('127.0.0.1', port: echo.port, key: echo.key);
    await until(() => hub.state.single.online);
    expect(echo.key, List.filled(32, 7));
  });

  test('a changed key is told apart from an Echo that is off', () async {
    final first = open();
    await first.add('127.0.0.1', port: echo.port);
    await until(() => first.state.single.online);
    echo
      ..key = Uint8List.fromList(List.filled(32, 9))
      ..drop();
    await until(() => first.state.single.link == EchoLinkState.wrongKey);
  });

  test('a new address is found by name', () async {
    final hub = open();
    await hub.add('127.0.0.1', port: echo.port);
    await until(() => hub.state.single.online);
    final moved = await FakeEcho.start();
    addTearDown(moved.stop);
    moved.key = echo.key;
    network = [
      (
        name: 'Cucina',
        node: 'echo-cucina',
        host: '127.0.0.1',
        port: moved.port,
        hasKey: true,
      ),
    ];
    await echo.stop();
    await until(() => hub.state.single.device.port == moved.port);
    await until(() => hub.state.single.online);
    expect(EchoStore(home.path).read().single.port, moved.port);
  });

  test('forgotten while it is off, it says that the key stays', () async {
    final hub = open();
    await hub.add('127.0.0.1', port: echo.port);
    await until(() => hub.state.single.online);
    await echo.stop();
    expect(await hub.forget(hub.state.single.device.id), isFalse);
    expect(hub.state, isEmpty);
  });
}
