/// The public half of an SSH key, as `.pub` files and `known_hosts` write
/// it. Pure Dart: nothing here reads a private key.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

class SshPublicKey {
  const SshPublicKey._(this.type, this.blob, this.comment);

  /// `ssh-ed25519`, `ecdsa-sha2-nistp256`, `ssh-rsa`…
  final String type;
  final Uint8List blob;

  /// What follows the key on its line, for the person's eyes only.
  final String comment;

  /// Reads `type base64 [comment]`; null for anything else, a key whose
  /// inside says another type included.
  static SshPublicKey? tryParse(String line) {
    final m = _line.firstMatch(line.trim());
    if (m == null) return null;
    final Uint8List blob;
    try {
      blob = base64Decode(m.group(2)!);
    } on FormatException {
      return null;
    }
    final type = m.group(1)!;
    final fields = _fields(blob);
    if (fields == null || fields.length < 2) return null;
    if (latin1.decode(fields.first) != type) return null;
    return SshPublicKey._(type, blob, (m.group(3) ?? '').trim());
  }

  static final _line = RegExp(
    r'^([a-z][A-Za-z0-9@.-]*)[ \t]+([A-Za-z0-9+/]+={0,2})(?:[ \t]+(.*))?$',
  );

  /// The length-prefixed fields a key is made of; null when they do not add
  /// up.
  static List<Uint8List>? _fields(Uint8List blob) {
    final data = ByteData.sublistView(blob);
    final out = <Uint8List>[];
    var at = 0;
    while (at < blob.length) {
      if (at + 4 > blob.length) return null;
      final size = data.getUint32(at);
      at += 4;
      if (at + size > blob.length) return null;
      out.add(Uint8List.sublistView(blob, at, at + size));
      at += size;
    }
    return out;
  }

  /// `SHA256:…`, the way ssh and every server's page write it.
  String get fingerprint =>
      'SHA256:${base64Encode(sha256.convert(blob).bytes).replaceAll('=', '')}';

  /// The line without the comment.
  String get line => '$type ${base64Encode(blob)}';

  /// The bits of an RSA key; null for the others, whose size is their name.
  int? get rsaBits {
    if (type != 'ssh-rsa') return null;
    final n = _fields(blob)?.lastOrNull;
    if (n == null) return null;
    final first = n.indexWhere((b) => b != 0);
    return first < 0 ? 0 : (n.length - first - 1) * 8 + n[first].bitLength;
  }

  /// The name people know it by.
  String get family => switch (type) {
    'ssh-ed25519' => 'Ed25519',
    'ssh-rsa' => 'RSA ${rsaBits ?? ''}'.trim(),
    'ssh-dss' => 'DSA',
    'ssh-mldsa44-ed25519' => 'ML-DSA-44',
    'sk-ssh-ed25519@openssh.com' => 'Ed25519-SK',
    'sk-ecdsa-sha2-nistp256@openssh.com' => 'ECDSA-SK',
    _ when type.startsWith('ecdsa-sha2-') => 'ECDSA',
    _ => type,
  };

  /// Whether servers of today still take it: DSA is gone everywhere, RSA
  /// under 2048 bits is refused by GitHub and GitLab.
  bool get isTooOld => type == 'ssh-dss' || (rsaBits ?? 4096) < 2048;

  @override
  bool operator ==(Object other) => other is SshPublicKey && other.line == line;
  @override
  int get hashCode => line.hashCode;
  @override
  String toString() => '$type $fingerprint';
}
