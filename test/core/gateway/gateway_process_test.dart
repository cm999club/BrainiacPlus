import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:brainiac_plus/core/gateway/gateway_process.dart';
import 'package:brainiac_plus/core/gateway/gateway_rpc_channel.dart';
import 'package:brainiac_plus/core/services/linux_window_lifecycle_service.dart';
import 'package:brainiac_plus/core/services/port_allocator.dart';

import 'fake_gateway_process.dart';

void main() {
  late Directory tmp;
  late String bin;
  late File log;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gwproc_test_');
    bin = '${tmp.path}/brainiac-gateway';
    File(bin).writeAsStringSync('#!/bin/sh\n');
    log = File('${tmp.path}/logs/gateway.log');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  GatewayProcess make(
    List<FakeGatewayProcess> spawned, {
    DateTime Function()? clock,
    Future<bool> Function()? healthIsOurs,
    Future<int?> Function()? listenerUid,
    int? Function()? ownUid,
    String? binary,
    List<GatewayRpcChannel>? channels,
  }) => GatewayProcess(
    start: (exe, args) async {
      final p = FakeGatewayProcess();
      spawned.add(p);
      return p;
    },
    binaryPath: binary ?? bin,
    attach: (c) => channels?.add(c),
    log: log,
    clock: clock,
    healthIsOurs: healthIsOurs ?? () async => false,
    listenerUid: listenerUid ?? () async => 1000,
    ownUid: ownUid ?? () => 1000,
  );

  test('missing binary is GatewayMissing with the path', () async {
    final spawned = <FakeGatewayProcess>[];
    final g = make(spawned, binary: '${tmp.path}/nope');
    await g.ensureRunning();
    final s = g.state;
    expect(s, isA<GatewayMissing>());
    expect((s as GatewayMissing).path, '${tmp.path}/nope');
    expect(spawned, isEmpty);
  });

  test('starts with --port and reports running', () async {
    final args = <List<String>>[];
    final g = GatewayProcess(
      start: (exe, a) async {
        args.add(a);
        return FakeGatewayProcess();
      },
      binaryPath: bin,
      attach: (_) {},
      log: log,
    );
    await g.ensureRunning();
    expect(g.state, isA<GatewayStarting>(), reason: 'running only after hello');
    g.markHello();
    expect(g.state, isA<GatewayRunning>());
    expect(args.single, ['--port', '$kGatewayPort']);
    expect(g.channel, isNotNull);
    g.dispose();
  });

  testWidgets('restarts after 1, 2, 4, 8, 16 s and gives up at the 6th crash', (
    tester,
  ) async {
    var elapsed = Duration.zero;
    Future<void> elapse(Duration d) async {
      elapsed += d;
      await tester.pump(d);
    }

    final base = DateTime(2026, 11, 23, 10);
    final spawned = <FakeGatewayProcess>[];
    final g = make(spawned, clock: () => base.add(elapsed));
    unawaited(g.ensureRunning());
    await tester.pump();
    expect(g.state, isA<GatewayStarting>());
    g.markHello();
    expect(g.state, isA<GatewayRunning>());

    for (final (i, wait) in [1, 2, 4, 8, 16].indexed) {
      spawned.last.exit(1);
      await tester.pump();
      final s = g.state as GatewayCrashed;
      expect(s.attempt, i + 1);
      await elapse(Duration(seconds: wait) - const Duration(milliseconds: 1));
      expect(spawned, hasLength(i + 1), reason: 'not before $wait s');
      await elapse(const Duration(milliseconds: 1));
      await tester.pump();
      expect(spawned, hasLength(i + 2), reason: 'restart after $wait s');
      expect(g.state, isA<GatewayStarting>());
      g.markHello();
      expect(g.state, isA<GatewayRunning>());
    }
    spawned.last.exit(1);
    await tester.pump();
    expect(g.state, isA<GatewayGivenUp>());
    await elapse(const Duration(minutes: 1));
    expect(spawned, hasLength(6), reason: 'no restart after giving up');
    g.dispose();
  });

  testWidgets('a manual retry after giving up starts the crash table over', (
    tester,
  ) async {
    var elapsed = Duration.zero;
    final base = DateTime(2026, 11, 23, 10);
    final spawned = <FakeGatewayProcess>[];
    final g = make(spawned, clock: () => base.add(elapsed));
    unawaited(g.ensureRunning());
    await tester.pump();
    g.markHello();
    for (final wait in [1, 2, 4, 8, 16]) {
      spawned.last.exit(1);
      await tester.pump();
      elapsed += Duration(seconds: wait);
      await tester.pump(Duration(seconds: wait));
      await tester.pump();
      g.markHello();
    }
    spawned.last.exit(1);
    await tester.pump();
    expect(g.state, isA<GatewayGivenUp>());

    unawaited(g.ensureRunning());
    await tester.pump();
    expect(spawned, hasLength(7));
    g.markHello();
    spawned.last.exit(1);
    await tester.pump();
    expect(g.state, isA<GatewayCrashed>(), reason: 'one crash, not a 7th');
    expect((g.state as GatewayCrashed).attempt, 1);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(spawned, hasLength(8));
    g.dispose();
  });

  testWidgets('ensureRunning during a stop waits for it and relaunches', (
    tester,
  ) async {
    final spawned = <FakeGatewayProcess>[];
    final g = make(spawned);
    unawaited(g.ensureRunning());
    await tester.pump();
    g.markHello();
    expect(g.state, isA<GatewayRunning>());

    unawaited(g.stop());
    await tester.pump();
    expect(spawned.single.written.single['method'], 'shutdown');
    expect(g.state, isA<GatewayRunning>(), reason: 'still running mid-stop');
    var relaunched = false;
    unawaited(g.ensureRunning().then((_) => relaunched = true));
    await tester.pump();
    expect(spawned, hasLength(1), reason: 'not before the old one is gone');

    final id = spawned.single.written.single['id'];
    spawned.single.say({
      'jsonrpc': '2.0',
      'id': id,
      'result': <String, Object?>{},
    });
    await tester.pump();
    spawned.single.exit(0);
    await tester.pump();
    await tester.pump();
    expect(relaunched, isTrue);
    expect(spawned, hasLength(2));
    g.markHello();
    expect(g.state, isA<GatewayRunning>());
    g.dispose();
  });

  testWidgets('a gateway that exits 3 or 4 never shows Running', (
    tester,
  ) async {
    for (final code in [3, 4]) {
      final spawned = <FakeGatewayProcess>[];
      final seen = <GatewayState>[];
      final g = make(spawned, healthIsOurs: () async => true);
      g.states.listen(seen.add);
      unawaited(g.ensureRunning());
      await tester.pump();
      spawned.single.exit(code);
      await tester.pump();
      await tester.pump();
      expect(seen.whereType<GatewayRunning>(), isEmpty, reason: 'code $code');
      expect(g.state, isNot(isA<GatewayRunning>()));
      g.dispose();
    }
  });

  testWidgets('the last stderr lines survive an exit in the same tick', (
    tester,
  ) async {
    final spawned = <FakeGatewayProcess>[];
    final g = make(spawned);
    unawaited(g.ensureRunning());
    await tester.pump();
    spawned.single
      ..logLine('listen: boom')
      ..exit(1);
    await tester.pump();
    await tester.pump();
    // Prima la riga di stderr, poi (dopo l'uscita) quella dell'app.
    expect(log.readAsStringSync(), startsWith('listen: boom\n'));
    expect((g.state as GatewayCrashed).reason, contains('listen: boom'));
    g.dispose();
  });

  testWidgets('crashes older than 10 minutes do not count', (tester) async {
    var elapsed = Duration.zero;
    Future<void> elapse(Duration d) async {
      elapsed += d;
      await tester.pump(d);
    }

    final base = DateTime(2026, 11, 23, 10);
    final spawned = <FakeGatewayProcess>[];
    final g = make(spawned, clock: () => base.add(elapsed));
    unawaited(g.ensureRunning());
    await tester.pump();
    for (final wait in [1, 2, 4]) {
      spawned.last.exit(1);
      await tester.pump();
      await elapse(Duration(seconds: wait));
      await tester.pump();
    }
    await elapse(const Duration(minutes: 11));
    spawned.last.exit(1);
    await tester.pump();
    expect((g.state as GatewayCrashed).attempt, 1);
    g.dispose();
  });

  testWidgets('stop sends shutdown and kills after 7 s', (tester) async {
    Future<void> elapse(Duration d) async {
      await tester.pump(d);
    }

    final spawned = <FakeGatewayProcess>[];
    final g = make(spawned);
    unawaited(g.ensureRunning());
    await tester.pump();
    final p = spawned.single;
    var stopped = false;
    unawaited(g.stop().then((_) => stopped = true));
    await tester.pump();
    expect(p.written.single['method'], 'shutdown');
    await elapse(const Duration(seconds: 6, milliseconds: 900));
    expect(p.signals, isEmpty);
    await elapse(const Duration(milliseconds: 100));
    await tester.pump();
    expect(p.signals, [ProcessSignal.sigkill]);
    expect(stopped, isTrue);
    expect(g.state, isA<GatewayStopped>());
  });

  testWidgets('stop waits up to 7 s after the shutdown reply before killing', (
    tester,
  ) async {
    final spawned = <FakeGatewayProcess>[];
    final g = make(spawned);
    unawaited(g.ensureRunning());
    await tester.pump();
    final p = spawned.single;
    var stopped = false;
    unawaited(g.stop().then((_) => stopped = true));
    await tester.pump();
    p.say({
      'jsonrpc': '2.0',
      'id': p.written.single['id'],
      'result': <String, Object?>{},
    });
    await tester.pump();
    await tester.pump(const Duration(seconds: 6, milliseconds: 900));
    expect(p.signals, isEmpty, reason: 'the 7 s are not over yet');
    expect(stopped, isFalse);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(p.signals, [ProcessSignal.sigkill]);
    expect(stopped, isTrue);
  });

  testWidgets('stop does not kill a gateway that answers and exits', (
    tester,
  ) async {
    Future<void> elapse(Duration d) async {
      await tester.pump(d);
    }

    final spawned = <FakeGatewayProcess>[];
    final g = make(spawned);
    unawaited(g.ensureRunning());
    await tester.pump();
    final p = spawned.single;
    unawaited(g.stop());
    await tester.pump();
    final id = p.written.single['id'];
    p.say({'jsonrpc': '2.0', 'id': id, 'result': <String, Object?>{}});
    await tester.pump();
    p.exit(0);
    await tester.pump();
    expect(p.signals, isEmpty);
    expect(g.state, isA<GatewayStopped>());
    await elapse(const Duration(seconds: 30));
    expect(spawned, hasLength(1), reason: 'a stop is not a crash');
  });

  test(
    'exit code 4 with our gateway on /health is GatewayPortBusy(ours)',
    () async {
      final spawned = <FakeGatewayProcess>[];
      final g = make(spawned, healthIsOurs: () async => true);
      await g.ensureRunning();
      spawned.single.exit(4);
      await g.states.firstWhere((s) => s is GatewayPortBusy);
      expect((g.state as GatewayPortBusy).ours, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(spawned, hasLength(1), reason: 'no automatic restart');
      g.dispose();
    },
  );

  test('exit code 4 with somebody else on the port is not ours', () async {
    final spawned = <FakeGatewayProcess>[];
    final g = make(spawned, healthIsOurs: () async => false);
    await g.ensureRunning();
    spawned.single.exit(4);
    await g.states.firstWhere((s) => s is GatewayPortBusy);
    expect((g.state as GatewayPortBusy).ours, isFalse);
    g.dispose();
  });

  test('the /health shape alone is not ours: another uid listening is a '
      'foreign port, with that uid', () async {
    final spawned = <FakeGatewayProcess>[];
    final g = make(
      spawned,
      healthIsOurs: () async => true,
      listenerUid: () async => 472,
    );
    await g.ensureRunning();
    spawned.single.exit(4);
    await g.states.firstWhere((s) => s is GatewayPortBusy);
    final s = g.state as GatewayPortBusy;
    expect(s.ours, isFalse);
    expect(s.foreignUid, 472);
    g.dispose();
  });

  test('an unknown listener uid is never ours (fail safe)', () async {
    final spawned = <FakeGatewayProcess>[];
    final g = make(
      spawned,
      healthIsOurs: () async => true,
      listenerUid: () async => null,
    );
    await g.ensureRunning();
    spawned.single.exit(4);
    await g.states.firstWhere((s) => s is GatewayPortBusy);
    final s = g.state as GatewayPortBusy;
    expect(s.ours, isFalse);
    expect(s.foreignUid, isNull);
    g.dispose();
  });

  test('our own uid with our /health shape is ours', () async {
    final spawned = <FakeGatewayProcess>[];
    final g = make(
      spawned,
      healthIsOurs: () async => true,
      listenerUid: () async => 1000,
      ownUid: () => 1000,
    );
    await g.ensureRunning();
    spawned.single.exit(4);
    await g.states.firstWhere((s) => s is GatewayPortBusy);
    expect((g.state as GatewayPortBusy).ours, isTrue);
    expect((g.state as GatewayPortBusy).foreignUid, isNull);
    g.dispose();
  });

  test('the raw crash reason goes to the log file', () async {
    final spawned = <FakeGatewayProcess>[];
    final g = make(spawned);
    await g.ensureRunning();
    spawned.single.exit(2);
    await g.states.firstWhere((s) => s is GatewayCrashed);
    expect(log.readAsStringSync(), contains('Il gateway è uscito (codice 2)'));
    g.dispose();
  });

  group('loopbackListenerUid', () {
    String row(String local, String state, int uid, {int inode = 4242}) =>
        '   0: $local 00000000:0000 $state 00000000:00000000 00:00000000 '
        '00000000  $uid        0 $inode 1 0000000000000000 100 0 0 10 0';

    late File table;
    setUp(() => table = File('${tmp.path}/tcp'));

    test('reads the uid of the LISTEN row on 127.0.0.1:port', () async {
      table.writeAsStringSync(
        'sl local_address rem_address st tx_queue rx_queue tr tm->when '
        'retrnsmt uid timeout inode\n'
        '${row('0100007F:1F90', '0A', 5)}\n'
        '${row('0100007F:24FA', '01', 7)}\n'
        '${row('0100007F:24FA', '0A', 997)}\n',
      );
      expect(await loopbackListenerUid(9466, procNetTcp: table.path), 997);
    });

    test('null when nobody listens or the table is unreadable', () async {
      table.writeAsStringSync('header\n${row('0100007F:1F90', '0A', 5)}\n');
      expect(await loopbackListenerUid(9466, procNetTcp: table.path), isNull);
      expect(
        await loopbackListenerUid(9466, procNetTcp: '${tmp.path}/nope'),
        isNull,
      );
    });

    test('currentUid reads the first Uid field', () {
      final status = File(
        '${tmp.path}/status',
      )..writeAsStringSync('Name:\tx\nUid:\t1234\t1234\t1234\t1234\nGid:\t1\n');
      expect(currentUid(procStatus: status.path), 1234);
      expect(currentUid(procStatus: '${tmp.path}/nope'), isNull);
    });
  });

  testWidgets('exit code 3 gives up with the version reason, no restart loop', (
    tester,
  ) async {
    Future<void> elapse(Duration d) async {
      await tester.pump(d);
    }

    final spawned = <FakeGatewayProcess>[];
    final g = make(spawned);
    unawaited(g.ensureRunning());
    await tester.pump();
    spawned.single.exit(3);
    await tester.pump();
    final s = g.state as GatewayGivenUp;
    expect(s.reason, 'Il gateway non è della stessa versione dell\'app');
    expect(s.canRetry, isFalse, reason: 'a retry cannot fix a version gap');
    await elapse(const Duration(minutes: 1));
    expect(spawned, hasLength(1));
    g.dispose();
  });

  test('stderr lines go to the log file, never to stdout of the app', () async {
    final spawned = <FakeGatewayProcess>[];
    final printed = <String>[];
    final g = make(spawned);
    await runZoned(
      () async {
        await g.ensureRunning();
        spawned.single.logLine('listen: boom');
        spawned.single.logLine('seconda riga');
        await Future<void>.delayed(const Duration(milliseconds: 50));
      },
      zoneSpecification: ZoneSpecification(
        print: (self, parent, zone, line) => printed.add(line),
      ),
    );
    expect(log.readAsStringSync(), 'listen: boom\nseconda riga\n');
    expect(printed, isEmpty);
    g.dispose();
  });

  test('the log is emptied when it grows past 1 MiB', () async {
    log.parent.createSync(recursive: true);
    log.writeAsStringSync('x' * (kGatewayLogMaxBytes + 1));
    final spawned = <FakeGatewayProcess>[];
    final g = make(spawned);
    await g.ensureRunning();
    spawned.single.logLine('nuova');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(log.readAsStringSync(), 'nuova\n');
    g.dispose();
  });

  test(
    'a write error after the child died is not an unhandled error',
    () async {
      final errors = <Object>[];
      await runZonedGuarded(() async {
        final g = GatewayProcess(
          start: (exe, args) async => FakeGatewayProcess(brokenStdin: true),
          binaryPath: bin,
          attach: (_) {},
          log: log,
        );
        await g.ensureRunning();
        unawaited(
          g.channel!.call('x').then<void>((_) {}, onError: (Object _) {}),
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));
        g.dispose();
      }, (e, _) => errors.add(e));
      expect(errors, isEmpty);
    },
  );

  group('gatewayBinaryPath', () {
    test('env wins, else libexec next to the executable', () {
      expect(
        gatewayBinaryPath(
          resolvedExecutable: '/opt/app/brainiacplus',
          env: {'BRAINIAC_GATEWAY_BIN': '/x/gw'},
        ),
        '/x/gw',
      );
      expect(
        gatewayBinaryPath(resolvedExecutable: '/opt/app/brainiacplus'),
        '/opt/app/libexec/brainiac-gateway',
      );
    });
  });

  group('closeOrphanGateway', () {
    // Un /proc finto: net/tcp con un socket in ascolto su 127.0.0.1:9466
    // (inode 777) e un processo 4321 che lo tiene aperto.
    Directory fakeProc({required String exe}) {
      final root = Directory('${tmp.path}/proc')..createSync();
      Directory('${root.path}/net').createSync();
      File('${root.path}/net/tcp').writeAsStringSync(
        '  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode\n'
        '   0: 0100007F:1F90 00000000:0000 0A 00000000:00000000 00:00000000 00000000  1000        0 111 1 0 100 0 0 10 0\n'
        '   1: 0100007F:24FA 00000000:0000 0A 00000000:00000000 00:00000000 00000000  1000        0 777 1 0 100 0 0 10 0\n',
      );
      Directory('${root.path}/4321/fd').createSync(recursive: true);
      Link('${root.path}/4321/fd/0').createSync('/dev/null');
      Link('${root.path}/4321/fd/7').createSync('socket:[777]');
      Link('${root.path}/4321/exe').createSync(exe);
      Directory('${root.path}/99/fd').createSync(recursive: true);
      Link('${root.path}/99/fd/3').createSync('socket:[111]');
      Link('${root.path}/99/exe').createSync('/usr/bin/other');
      return root;
    }

    test('only kills our binary', () async {
      final proc = fakeProc(exe: '/opt/app/libexec/brainiac-gateway');
      final killed = <(int, ProcessSignal)>[];
      var freed = false;
      final ok = await closeOrphanGateway(
        procRoot: proc.path,
        kill: (pid, sig) {
          killed.add((pid, sig));
          freed = true;
          return true;
        },
        isPortFree: () async => freed,
      );
      expect(killed, [(4321, ProcessSignal.sigterm)]);
      expect(ok, isTrue);
    });

    test('a deleted (replaced) binary is still ours', () async {
      final proc = fakeProc(exe: '/opt/app/libexec/brainiac-gateway (deleted)');
      final killed = <int>[];
      await closeOrphanGateway(
        procRoot: proc.path,
        kill: (pid, _) {
          killed.add(pid);
          return true;
        },
        isPortFree: () async => true,
      );
      expect(killed, [4321]);
    });

    test(
      'another program on the port gets no signal and the answer is false',
      () async {
        final proc = fakeProc(exe: '/usr/bin/python3');
        final killed = <int>[];
        final ok = await closeOrphanGateway(
          procRoot: proc.path,
          kill: (pid, _) {
            killed.add(pid);
            return true;
          },
          isPortFree: () async => false,
        );
        expect(killed, isEmpty);
        expect(ok, isFalse);
      },
    );

    test('nothing listening: true when the port is free', () async {
      final root = Directory('${tmp.path}/proc2')..createSync();
      Directory('${root.path}/net').createSync();
      File('${root.path}/net/tcp').writeAsStringSync('header\n');
      expect(
        await closeOrphanGateway(
          procRoot: root.path,
          kill: (_, _) => fail('no signal expected'),
          isPortFree: () async => true,
        ),
        isTrue,
      );
    });
  });

  test('the /proc hex of the gateway port is 24FA', () {
    expect(kGatewayPort.toRadixString(16).toUpperCase(), '24FA');
  });

  test('reservedPorts contains 9466', () {
    expect(reservedPorts, contains(9466));
    expect(kGatewayPort, 9466);
  });

  group('connectedClientsTitle', () {
    test('null for nobody', () => expect(connectedClientsTitle([]), isNull));
    test('one name', () {
      expect(connectedClientsTitle(['Claude Code']), 'Claude Code');
    });
    test('two names', () {
      expect(
        connectedClientsTitle(['Claude Code', 'Claude Desktop']),
        'Claude Code e Claude Desktop',
      );
    });
    test('three names', () {
      expect(connectedClientsTitle(['A', 'B', 'C']), 'A e altri 2');
    });
  });
}
