import 'dart:convert';
import 'dart:math';

/// Base64 without padding, as age writes stanza bodies and the MAC.
String _b64(List<int> bytes) => base64.encode(bytes).replaceAll('=', '');

/// A file shaped like what age writes for one X25519 recipient: the version
/// line, one stanza, the MAC line, then [payload] random bytes (a nonce and
/// the encrypted chunks). No key opens it: its shape is what the publisher
/// and the GIT card read (review of 7a8aa9c6, P4).
List<int> ageBinaryCopy({int seed = 7, int payload = 96}) {
  final random = Random(seed);
  List<int> bytes(int n) => [for (var i = 0; i < n; i++) random.nextInt(256)];
  return [
    ...ascii.encode(
      'age-encryption.org/v1\n'
      '-> X25519 ${_b64(bytes(32))}\n'
      '${_b64(bytes(32))}\n'
      '--- ${_b64(bytes(32))}\n',
    ),
    ...bytes(payload),
  ];
}

/// [ageBinaryCopy] in age's armor: base64 in lines of 64 columns.
String ageArmoredCopy({int seed = 7}) => armorAge(ageBinaryCopy(seed: seed));

/// [bytes] in age's armor, whatever they are.
String armorAge(List<int> bytes) {
  final text = base64.encode(bytes);
  final lines = [
    for (var i = 0; i < text.length; i += 64)
      text.substring(i, min(i + 64, text.length)),
  ];
  return '-----BEGIN AGE ENCRYPTED FILE-----\n'
      '${lines.join('\n')}\n'
      '-----END AGE ENCRYPTED FILE-----\n';
}

/// The header of a real-looking age file followed by [plain] in clear: what
/// a script that only copies the first line would write.
List<int> ageHeaderThenPlain(String plain, {int seed = 7}) {
  final copy = ageBinaryCopy(seed: seed, payload: 0);
  return [...copy, ...utf8.encode(plain)];
}
