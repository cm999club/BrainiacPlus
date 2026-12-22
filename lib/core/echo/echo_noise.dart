import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'echo_crypto.dart';

/// The handshake did not go through. [wrongKey] when the Echo says that the
/// key is not its own.
class EchoHandshakeException implements Exception {
  const EchoHandshakeException(this.message, {this.wrongKey = false});

  final String message;
  final bool wrongKey;

  @override
  String toString() => message;
}

/// One direction of an open connection: a key and its message counter.
class EchoCipher {
  EchoCipher(this._key);

  final Uint8List _key;
  int _counter = 0;

  Uint8List _nonce() {
    final n = ByteData(12)
      ..setUint32(4, _counter & 0xffffffff, Endian.little)
      ..setUint32(8, _counter ~/ 0x100000000, Endian.little);
    _counter++;
    return n.buffer.asUint8List();
  }

  Uint8List seal(Uint8List plain, {Uint8List? ad}) =>
      chachaPolySeal(_key, _nonce(), plain, ad: ad);

  /// Null when the message is not authentic: the connection is to be closed.
  Uint8List? open(Uint8List sealed, {Uint8List? ad}) =>
      chachaPolyOpen(_key, _nonce(), sealed, ad: ad);
}

/// The app's side (initiator) of `Noise_NNpsk0_25519_ChaChaPoly_SHA256`, as
/// ESPHome's native API uses it.
class EchoNoiseInitiator {
  EchoNoiseInitiator(this._psk, {Uint8List? ephemeral})
    : _private = ephemeral ?? _randomKey() {
    if (_psk.length != 32) throw ArgumentError('The key is 32 bytes');
    // The name is longer than a hash, so the hash starts as its SHA-256.
    _hash = echoSha256(ascii.encode(_protocol));
    _chain = _hash;
    _mixHash(_prologue);
  }

  static const _protocol = 'Noise_NNpsk0_25519_ChaChaPoly_SHA256';
  static final Uint8List _prologue = Uint8List.fromList([
    ...ascii.encode('NoiseAPIInit'),
    0,
    0,
  ]);

  final Uint8List _psk;
  final Uint8List _private;
  late Uint8List _hash;
  late Uint8List _chain;
  late EchoCipher _cipher;

  static Uint8List _randomKey() {
    final random = Random.secure();
    return Uint8List.fromList(List.generate(32, (_) => random.nextInt(256)));
  }

  void _mixHash(List<int> data) => _hash = echoSha256([..._hash, ...data]);

  void _mixKey(List<int> input) {
    final out = noiseHkdf(_chain, input, 2);
    _chain = out[0];
    _cipher = EchoCipher(out[1]);
  }

  /// The first message: psk, e, and an empty encrypted payload.
  Uint8List start() {
    final mixed = noiseHkdf(_chain, _psk, 3);
    _chain = mixed[0];
    _mixHash(mixed[1]);
    _cipher = EchoCipher(mixed[2]);
    final public = x25519Public(_private);
    _mixHash(public);
    _mixKey(public);
    final sealed = _cipher.seal(Uint8List(0), ad: _hash);
    _mixHash(sealed);
    return Uint8List.fromList([...public, ...sealed]);
  }

  /// Reads the Echo's answer: the two directions of the connection.
  ({EchoCipher send, EchoCipher receive}) finish(Uint8List message) {
    if (message.length < 32 + kEchoTagLength) {
      throw const EchoHandshakeException('the Echo sent a short handshake');
    }
    final remote = Uint8List.sublistView(message, 0, 32);
    final sealed = Uint8List.sublistView(message, 32);
    _mixHash(remote);
    _mixKey(remote);
    final shared = x25519(_private, remote);
    if (shared.every((b) => b == 0)) {
      throw const EchoHandshakeException('the Echo sent an invalid key');
    }
    _mixKey(shared);
    if (_cipher.open(sealed, ad: _hash) == null) {
      throw const EchoHandshakeException(
        'the Echo does not know the key',
        wrongKey: true,
      );
    }
    final keys = noiseHkdf(_chain, const [], 2);
    return (send: EchoCipher(keys[0]), receive: EchoCipher(keys[1]));
  }
}
