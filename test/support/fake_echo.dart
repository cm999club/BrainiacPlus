import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/echo/echo_crypto.dart';
import 'package:brainiac_plus/core/echo/echo_noise.dart';
import 'package:brainiac_plus/core/echo/echo_wire.dart';

/// An unlocked Echo made of a socket on this machine: the responder's side
/// of the handshake, the key it is given, its volume and its microphone.
/// The real program is tried by `test/live/echo_live_check_test.dart`.
class FakeEcho {
  FakeEcho._(this._server) {
    _server.listen(_serve);
  }

  static Future<FakeEcho> start() async =>
      FakeEcho._(await ServerSocket.bind(InternetAddress.loopbackIPv4, 0));

  final ServerSocket _server;
  final _open = <Socket>[];

  /// The key it was given; all zeros is «never paired».
  Uint8List key = Uint8List(32);

  /// The types of the messages it received, in order.
  final got = <int>[];

  int get port => _server.port;
  bool get paired => key.any((b) => b != 0);

  /// The plug is pulled for a moment.
  void drop() {
    for (final s in _open.toList()) {
      s.destroy();
    }
  }

  Future<void> stop() async {
    drop();
    await _server.close();
  }

  void _serve(Socket socket) {
    _open.add(socket);
    unawaited(socket.done.then((_) {}, onError: (Object _) {}));
    final frames = EchoFrames();
    var step = 0;
    ({EchoCipher send, EchoCipher receive})? keys;

    void reply(int type, [Uint8List? body]) {
      final data = body ?? Uint8List(0);
      socket.add(
        EchoFrames.wrap(
          keys!.send.seal(
            Uint8List.fromList([
              type >> 8,
              type & 0xff,
              data.length >> 8,
              data.length & 0xff,
              ...data,
            ]),
          ),
        ),
      );
    }

    socket.listen(
      (chunk) {
        for (final frame in frames.add(chunk)) {
          if (step == 0) {
            step = 1;
            socket.add(EchoFrames.wrap([1, ...ascii.encode('echo-cucina'), 0]));
          } else if (step == 1) {
            step = 2;
            final done = _respond(Uint8List.sublistView(frame, 1));
            if (done == null) {
              socket.add(
                EchoFrames.wrap([1, ...ascii.encode('Handshake MAC failure')]),
              );
              return;
            }
            socket.add(EchoFrames.wrap([0, ...done.message]));
            keys = (send: done.send, receive: done.receive);
          } else {
            final plain = keys!.receive.open(frame)!;
            final type = plain[0] << 8 | plain[1];
            got.add(type);
            _answer(type, Uint8List.sublistView(plain, 4), reply);
          }
        }
      },
      onError: (Object _) {},
      onDone: () => _open.remove(socket),
    );
  }

  void _answer(
    int type,
    Uint8List body,
    void Function(int type, [Uint8List? body]) reply,
  ) {
    switch (type) {
      case EchoMsg.pingRequest:
        reply(EchoMsg.pingResponse);
      case EchoMsg.deviceInfoRequest:
        reply(
          EchoMsg.deviceInfoResponse,
          (PbWriter()
                ..text(2, 'echo-cucina')
                ..text(6, 'Echo Dot 2')
                ..text(13, 'Cucina'))
              .done(),
        );
      case EchoMsg.setKeyRequest:
        final text = readPb(body).where((f) => f.number == 1).firstOrNull?.text;
        key = text == null || text.isEmpty
            ? Uint8List(32)
            : base64.decode(text);
        reply(EchoMsg.setKeyResponse, (PbWriter()..flag(1, true)).done());
    }
  }

  /// The responder's half of `Noise_NNpsk0`, written apart from the app's.
  ({Uint8List message, EchoCipher send, EchoCipher receive})? _respond(
    Uint8List first,
  ) {
    var hash = echoSha256(ascii.encode('Noise_NNpsk0_25519_ChaChaPoly_SHA256'));
    var chain = hash;
    late EchoCipher cipher;
    void mixHash(List<int> data) => hash = echoSha256([...hash, ...data]);
    void mixKey(List<int> input) {
      final out = noiseHkdf(chain, input, 2);
      chain = out[0];
      cipher = EchoCipher(out[1]);
    }

    mixHash([...ascii.encode('NoiseAPIInit'), 0, 0]);
    final psk = noiseHkdf(chain, key, 3);
    chain = psk[0];
    mixHash(psk[1]);
    final theirs = Uint8List.sublistView(first, 0, 32);
    final sealed = Uint8List.sublistView(first, 32);
    mixHash(theirs);
    mixKey(theirs);
    if (cipher.open(sealed, ad: hash) == null) return null;
    mixHash(sealed);
    final mine = Uint8List.fromList(List.generate(32, (i) => i + 1));
    final public = x25519Public(mine);
    mixHash(public);
    mixKey(public);
    mixKey(x25519(mine, theirs));
    final payload = cipher.seal(Uint8List(0), ad: hash);
    final keys = noiseHkdf(chain, const [], 2);
    return (
      message: Uint8List.fromList([...public, ...payload]),
      send: EchoCipher(keys[1]),
      receive: EchoCipher(keys[0]),
    );
  }
}
