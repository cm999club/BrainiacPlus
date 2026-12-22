import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// The four primitives of `Noise_NNpsk0_25519_ChaChaPoly_SHA256`, the cipher
/// suite an Echo with hassmic speaks (ESPHome's native API): X25519 (RFC
/// 7748), ChaCha20-Poly1305 (RFC 8439), and HMAC/HKDF over the SHA-256 of
/// `package:crypto`. Pure Dart, so it is the same on every system.
///
/// Not a general crypto library: the scalar multiplication works on
/// [BigInt], whose time depends on its values. Here that is acceptable
/// because every private key is made for one handshake and thrown away;
/// do not reuse it with a long-lived key.
const kEchoTagLength = 16;

// ── X25519 ───────────────────────────────────────────────────────────────

final BigInt _p = (BigInt.one << 255) - BigInt.from(19);
final BigInt _a24 = BigInt.from(121665);
final BigInt _low255 = (BigInt.one << 255) - BigInt.one;

/// The base point u = 9.
final Uint8List _basePoint = Uint8List(32)..[0] = 9;

BigInt _fromLittle(List<int> bytes) {
  var out = BigInt.zero;
  for (var i = bytes.length - 1; i >= 0; i--) {
    out = (out << 8) | BigInt.from(bytes[i]);
  }
  return out;
}

Uint8List _toLittle(BigInt value, int length) {
  final out = Uint8List(length);
  final mask = BigInt.from(0xff);
  var v = value;
  for (var i = 0; i < length; i++) {
    out[i] = (v & mask).toInt();
    v >>= 8;
  }
  return out;
}

/// RFC 7748's X25519: [scalar] times the point [u], both 32 bytes.
Uint8List x25519(Uint8List scalar, Uint8List u) {
  if (scalar.length != 32 || u.length != 32) {
    throw ArgumentError('X25519 takes two 32-byte values');
  }
  final k = Uint8List.fromList(scalar);
  k[0] &= 248;
  k[31] = (k[31] & 127) | 64;
  final x1 = (_fromLittle(u) & _low255) % _p;
  var x2 = BigInt.one, z2 = BigInt.zero, x3 = x1, z3 = BigInt.one;
  var swap = 0;
  for (var t = 254; t >= 0; t--) {
    final bit = (k[t >> 3] >> (t & 7)) & 1;
    if (swap != bit) {
      (x2, x3) = (x3, x2);
      (z2, z3) = (z3, z2);
    }
    swap = bit;
    final a = x2 + z2, b = x2 - z2;
    final aa = a * a % _p, bb = b * b % _p;
    final e = aa - bb;
    final da = (x3 - z3) * a % _p, cb = (x3 + z3) * b % _p;
    final sum = da + cb, diff = da - cb;
    x3 = sum * sum % _p;
    z3 = x1 * (diff * diff % _p) % _p;
    x2 = aa * bb % _p;
    z2 = e * (aa + _a24 * e) % _p;
  }
  if (swap == 1) {
    (x2, x3) = (x3, x2);
    (z2, z3) = (z3, z2);
  }
  return _toLittle(x2 * z2.modPow(_p - BigInt.two, _p) % _p, 32);
}

/// The public key of [scalar].
Uint8List x25519Public(Uint8List scalar) => x25519(scalar, _basePoint);

// ── ChaCha20 ─────────────────────────────────────────────────────────────

int _rotl(int v, int n) => ((v << n) | (v >>> (32 - n))) & 0xffffffff;

void _quarter(Uint32List s, int a, int b, int c, int d) {
  s[a] += s[b];
  s[d] = _rotl(s[d] ^ s[a], 16);
  s[c] += s[d];
  s[b] = _rotl(s[b] ^ s[c], 12);
  s[a] += s[b];
  s[d] = _rotl(s[d] ^ s[a], 8);
  s[c] += s[d];
  s[b] = _rotl(s[b] ^ s[c], 7);
}

Uint32List _chachaState(Uint8List key, Uint8List nonce, int counter) {
  final k = ByteData.sublistView(key), n = ByteData.sublistView(nonce);
  final s = Uint32List(16)
    ..[0] = 0x61707865
    ..[1] = 0x3320646e
    ..[2] = 0x79622d32
    ..[3] = 0x6b206574
    ..[12] = counter;
  for (var i = 0; i < 8; i++) {
    s[4 + i] = k.getUint32(i * 4, Endian.little);
  }
  for (var i = 0; i < 3; i++) {
    s[13 + i] = n.getUint32(i * 4, Endian.little);
  }
  return s;
}

/// One 64-byte block of the key stream.
Uint8List chacha20Block(Uint8List key, Uint8List nonce, int counter) {
  final start = _chachaState(key, nonce, counter);
  final s = Uint32List.fromList(start);
  for (var i = 0; i < 10; i++) {
    _quarter(s, 0, 4, 8, 12);
    _quarter(s, 1, 5, 9, 13);
    _quarter(s, 2, 6, 10, 14);
    _quarter(s, 3, 7, 11, 15);
    _quarter(s, 0, 5, 10, 15);
    _quarter(s, 1, 6, 11, 12);
    _quarter(s, 2, 7, 8, 13);
    _quarter(s, 3, 4, 9, 14);
  }
  final out = ByteData(64);
  for (var i = 0; i < 16; i++) {
    out.setUint32(i * 4, s[i] + start[i], Endian.little);
  }
  return out.buffer.asUint8List();
}

Uint8List _chacha20(Uint8List key, Uint8List nonce, Uint8List data) {
  final out = Uint8List(data.length);
  for (var at = 0, counter = 1; at < data.length; at += 64, counter++) {
    final block = chacha20Block(key, nonce, counter);
    final n = data.length - at < 64 ? data.length - at : 64;
    for (var i = 0; i < n; i++) {
      out[at + i] = data[at + i] ^ block[i];
    }
  }
  return out;
}

// ── Poly1305 ─────────────────────────────────────────────────────────────

final BigInt _p1305 = (BigInt.one << 130) - BigInt.from(5);
final BigInt _rClamp = BigInt.parse(
  '0ffffffc0ffffffc0ffffffc0fffffff',
  radix: 16,
);

/// The Poly1305 tag of [message] under the 32-byte one-time [key].
Uint8List poly1305(Uint8List key, Uint8List message) {
  final r = _fromLittle(Uint8List.sublistView(key, 0, 16)) & _rClamp;
  final s = _fromLittle(Uint8List.sublistView(key, 16, 32));
  var acc = BigInt.zero;
  for (var at = 0; at < message.length; at += 16) {
    final end = at + 16 < message.length ? at + 16 : message.length;
    final block = Uint8List.sublistView(message, at, end);
    acc += _fromLittle(block) + (BigInt.one << (8 * block.length));
    acc = acc * r % _p1305;
  }
  return _toLittle(acc + s, 16);
}

Uint8List _tag(Uint8List key, Uint8List nonce, Uint8List ad, Uint8List cipher) {
  Uint8List pad(int n) => Uint8List((16 - n % 16) % 16);
  final lengths = ByteData(16)
    ..setUint32(0, ad.length, Endian.little)
    ..setUint32(8, cipher.length, Endian.little);
  final message = BytesBuilder(copy: false)
    ..add(ad)
    ..add(pad(ad.length))
    ..add(cipher)
    ..add(pad(cipher.length))
    ..add(lengths.buffer.asUint8List());
  final oneTime = Uint8List.sublistView(chacha20Block(key, nonce, 0), 0, 32);
  return poly1305(oneTime, message.takeBytes());
}

/// RFC 8439 encryption: the ciphertext followed by its 16-byte tag.
Uint8List chachaPolySeal(
  Uint8List key,
  Uint8List nonce,
  Uint8List plain, {
  Uint8List? ad,
}) {
  final cipher = _chacha20(key, nonce, plain);
  return Uint8List(cipher.length + kEchoTagLength)
    ..setAll(0, cipher)
    ..setAll(cipher.length, _tag(key, nonce, ad ?? Uint8List(0), cipher));
}

/// The plaintext of [sealed], or null when the tag is not right.
Uint8List? chachaPolyOpen(
  Uint8List key,
  Uint8List nonce,
  Uint8List sealed, {
  Uint8List? ad,
}) {
  if (sealed.length < kEchoTagLength) return null;
  final cut = sealed.length - kEchoTagLength;
  final cipher = Uint8List.sublistView(sealed, 0, cut);
  final tag = _tag(key, nonce, ad ?? Uint8List(0), cipher);
  var diff = 0;
  for (var i = 0; i < kEchoTagLength; i++) {
    diff |= tag[i] ^ sealed[cut + i];
  }
  return diff == 0 ? _chacha20(key, nonce, cipher) : null;
}

// ── HKDF ─────────────────────────────────────────────────────────────────

Uint8List echoSha256(List<int> data) =>
    Uint8List.fromList(sha256.convert(data).bytes);

/// Noise's HKDF: [count] outputs of 32 bytes from [chainingKey] and [input].
List<Uint8List> noiseHkdf(Uint8List chainingKey, List<int> input, int count) {
  Uint8List mac(List<int> key, List<int> data) =>
      Uint8List.fromList(Hmac(sha256, key).convert(data).bytes);
  final temp = mac(chainingKey, input);
  final out = <Uint8List>[];
  for (var i = 1; i <= count; i++) {
    out.add(mac(temp, [if (out.isNotEmpty) ...out.last, i]));
  }
  return out;
}

/// The 32 bytes of a pre-shared key written in base64, or null.
Uint8List? echoKeyFromText(String text) {
  try {
    final bytes = base64.decode(text.trim());
    return bytes.length == 32 ? bytes : null;
  } on FormatException {
    return null;
  }
}
