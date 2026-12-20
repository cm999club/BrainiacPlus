import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/gateway/gateway_rpc_channel.dart';
import 'package:flutter_test/flutter_test.dart';

String _fixture(String name) =>
    File('gateway/contract/$name').readAsStringSync().trim();

/// Un canale collegato a due controller: [fromGateway] è lo stdout del
/// gateway, [toGateway] raccoglie ciò che il cuore scrive sul suo stdin.
class _Rig {
  final fromGateway = StreamController<List<int>>();
  final toGateway = StreamController<List<int>>();
  final lines = <String>[];
  late final GatewayRpcChannel channel;
  final _wake = StreamController<void>.broadcast();

  _Rig() {
    final buf = StringBuffer();
    toGateway.stream.transform(utf8.decoder).listen((s) {
      buf.write(s);
      final text = buf.toString();
      final parts = text.split('\n');
      buf
        ..clear()
        ..write(parts.removeLast());
      lines.addAll(parts);
      _wake.add(null);
    });
    channel = GatewayRpcChannel(fromGateway.stream, toGateway.sink);
  }

  void send(String line) => fromGateway.add(utf8.encode('$line\n'));

  Future<Map<String, Object?>> nextLine([int index = 0]) async {
    while (lines.length <= index) {
      await _wake.stream.first.timeout(const Duration(seconds: 5));
    }
    return jsonDecode(lines[index]) as Map<String, Object?>;
  }
}

class _RecordingSink implements StreamSink<List<int>> {
  _RecordingSink(this.chunks);
  final List<List<int>> chunks;
  final _done = Completer<void>();

  @override
  void add(List<int> data) => chunks.add(data);

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) => stream.forEach(add);

  @override
  Future<void> close() {
    if (!_done.isCompleted) _done.complete();
    return _done.future;
  }

  @override
  Future<void> get done => _done.future;
}

void main() {
  test('answers hello as in the contract fixtures', () async {
    final rig = _Rig();
    rig.channel.handle('hello', (params) async {
      expect(params['protocol'], kGatewayProtocol);
      return {'protocol': kGatewayProtocol, 'core': '0.0.0-test'};
    });
    rig.send(_fixture('hello.request.json'));
    final got = await rig.nextLine();
    expect(got, jsonDecode(_fixture('hello.response.json')));
  });

  test(
    'unknown method answers -32601 like error.unknown_method.json',
    () async {
      final rig = _Rig();
      rig.send('{"jsonrpc":"2.0","id":1,"method":"nope"}');
      expect(
        await rig.nextLine(),
        jsonDecode(_fixture('error.unknown_method.json')),
      );
    },
  );

  test('maps a handler exception to -32000 with data.code', () async {
    final rig = _Rig();
    rig.channel.handle('domain', (_) async {
      throw const GatewayRpcError(code: 'busy', message: 'Occupato.');
    });
    rig.channel.handle(
      'boom',
      (_) async => throw StateError('segreto /home/x'),
    );
    rig.send('{"jsonrpc":"2.0","id":1,"method":"domain"}');
    rig.send('{"jsonrpc":"2.0","id":2,"method":"boom"}');
    final a = await rig.nextLine(0);
    final b = await rig.nextLine(1);
    expect(a['error'], {
      'code': -32000,
      'message': 'Occupato.',
      'data': {'code': 'busy'},
    });
    expect(b['error'], {
      'code': -32000,
      'message': 'Errore interno di BrainiacPlus.',
      'data': {'code': 'internal'},
    });
    expect(rig.lines[1], isNot(contains('segreto')));
  });

  test('call resolves, and a remote error becomes GatewayRpcError', () async {
    final rig = _Rig();
    final ok = rig.channel.call('ping', {'a': 1});
    final req = await rig.nextLine(0);
    expect(req['method'], 'ping');
    expect(req['params'], {'a': 1});
    rig.send('{"jsonrpc":"2.0","id":${req['id']},"result":{"x":2}}');
    expect(await ok, {'x': 2});

    final bad = rig.channel.call('ping');
    final req2 = await rig.nextLine(1);
    rig.send(
      '{"jsonrpc":"2.0","id":${req2['id']},"error":'
      '{"code":-32000,"message":"No.","data":{"code":"denied"}}}',
    );
    await expectLater(
      bad,
      throwsA(
        isA<GatewayRpcError>()
            .having((e) => e.code, 'code', 'denied')
            .having((e) => e.message, 'message', 'No.'),
      ),
    );
  });

  test('notify writes a message without id', () async {
    final rig = _Rig();
    rig.channel.notify('event', {'k': 'v'});
    final m = await rig.nextLine();
    expect(m.containsKey('id'), isFalse);
    expect(m['method'], 'event');
  });

  test('handlers start in arrival order', () async {
    final rig = _Rig();
    final started = <int>[];
    rig.channel.handle('m', (p) async {
      started.add(p['n']! as int);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      return null;
    });
    for (var i = 0; i < 5; i++) {
      rig.send('{"jsonrpc":"2.0","id":$i,"method":"m","params":{"n":$i}}');
    }
    await rig.nextLine(4);
    expect(started, [0, 1, 2, 3, 4]);
  });

  test(
    'each message reaches the sink as one Uint8List ending in a newline',
    () async {
      final chunks = <List<int>>[];
      final sink = _RecordingSink(chunks);
      final fromGateway = StreamController<List<int>>();
      final channel = GatewayRpcChannel(fromGateway.stream, sink);
      final call = channel.call('ping', {'s': 'x' * 1000});
      unawaited(call.catchError((_) => <String, Object?>{}));
      await Future<void>.delayed(Duration.zero);
      expect(chunks, hasLength(1));
      expect(chunks.single, isA<Uint8List>());
      expect(chunks.single.last, 0x0A);
      expect(chunks.single.where((b) => b == 0x0A), hasLength(1));
      expect(jsonDecode(utf8.decode(chunks.single))['method'], 'ping');
      await channel.close();
    },
  );

  test('carries a 5 MiB message in both directions', () async {
    final rig = _Rig();
    final big = 'x' * (5 << 20);
    rig.channel.handle('echo', (p) async => {'s': p['s']});
    rig.send(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'echo',
        'params': {'s': big},
      }),
    );
    final got = await rig.nextLine(0);
    expect((got['result']! as Map)['s'], big);

    final call = rig.channel.call('sink', {'s': big});
    final req = await rig.nextLine(1);
    expect((req['params']! as Map)['s'], big);
    rig.send('{"jsonrpc":"2.0","id":${req['id']},"result":{}}');
    await call;
  });

  test('skips an oversized line and keeps the stream alive', () async {
    final rig = _Rig();
    rig.channel.handle('ok', (_) async => {'fine': true});
    rig.fromGateway.add(utf8.encode('{"pad":"'));
    for (var i = 0; i < 17; i++) {
      rig.fromGateway.add(List.filled(1 << 20, 0x78));
    }
    rig.fromGateway.add(utf8.encode('"}\n'));
    rig.send('{"jsonrpc":"2.0","id":9,"method":"ok"}');
    final got = await rig.nextLine();
    expect(got['id'], 9);
  });

  test('an oversized outgoing message throws before writing', () async {
    final rig = _Rig();
    final big = 'x' * kGatewayMaxMessageBytes;
    expect(
      () => rig.channel.notify('n', {'s': big}),
      throwsA(isA<GatewayRpcError>()),
    );
    await expectLater(
      rig.channel.call('n', {'s': big}),
      throwsA(isA<GatewayRpcError>()),
    );
    await Future<void>.delayed(Duration.zero);
    expect(rig.lines, isEmpty);
  });

  test('done completes when input closes and pending calls fail', () async {
    final rig = _Rig();
    final pending = rig.channel.call('slow');
    final expectation = expectLater(pending, throwsStateError);
    await rig.nextLine();
    await rig.fromGateway.close();
    await rig.channel.done;
    await expectation;
    await expectLater(rig.channel.call('late'), throwsStateError);
  });
}
