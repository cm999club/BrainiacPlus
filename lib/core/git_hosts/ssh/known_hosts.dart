/// `~/.ssh/known_hosts`: which key each server showed the first time. Pure
/// Dart, read the way ssh reads it (sshd(8), «SSH_KNOWN_HOSTS FILE FORMAT»).
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'ssh_public_key.dart';

/// Where a server answers ssh.
class SshPlace {
  const SshPlace(this.host, [this.port = 22, this.user = 'git']);

  final String host;
  final int port;

  /// Whom to knock as: `git` on every service, another name on a few servers
  /// of one's own, which say it in the address of their repositories.
  final String user;

  /// `host`, `host:port`, `git@host:path` or `ssh://git@host:port/path`;
  /// null when it is none of them.
  static SshPlace? tryParse(String typed) {
    var text = typed.trim();
    final url = RegExp(r'^(?:ssh|git)://').hasMatch(text)
        ? Uri.tryParse(text)
        : null;
    if (url != null) {
      return _checked(url.host, url.hasPort ? url.port : 22, url.userInfo);
    }
    if (text.contains('://')) return null;
    final at = text.lastIndexOf('@');
    final user = at < 0 ? '' : text.substring(0, at);
    if (at >= 0) text = text.substring(at + 1);
    final m = RegExp(
      r'^([^:/\s]+)(?::(\d{1,5})(?:/.*)?|:.*)?$',
    ).firstMatch(text);
    if (m == null) return null;
    return _checked(m.group(1)!, int.parse(m.group(2) ?? '22'), user);
  }

  static SshPlace? _checked(String host, int port, String user) =>
      _hostName.hasMatch(host) &&
          port > 0 &&
          port < 65536 &&
          (user.isEmpty || _userName.hasMatch(user))
      ? SshPlace(host.toLowerCase(), port, user.isEmpty ? 'git' : user)
      : null;

  /// A plain name or address: it becomes an argument of ssh, so it never
  /// starts with a dash.
  static final _hostName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9.-]*$');
  static final _userName = RegExp(r'^[A-Za-z0-9_][A-Za-z0-9_.-]*$');

  /// The name `known_hosts` files it under.
  String get filed => port == 22 ? host : '[$host]:$port';

  String get label => port == 22 ? host : '$host:$port';

  @override
  bool operator ==(Object other) =>
      other is SshPlace &&
      other.host == host &&
      other.port == port &&
      other.user == user;
  @override
  int get hashCode => Object.hash(host, port, user);
  @override
  String toString() => label;
}

/// One key `known_hosts` has for a server.
typedef KnownHostKey = ({SshPublicKey key, bool revoked});

/// The keys [text] has for [place], hashed names included. The lines of a
/// certificate authority do not name a server's own key: they are left out.
List<KnownHostKey> knownKeysOf(String text, SshPlace place) {
  final out = <KnownHostKey>[];
  for (final raw in const LineSplitter().convert(text)) {
    var line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    var revoked = false;
    if (line.startsWith('@')) {
      final space = line.indexOf(RegExp(r'\s'));
      if (space < 0) continue;
      final marker = line.substring(0, space);
      if (marker != '@revoked') continue;
      revoked = true;
      line = line.substring(space).trim();
    }
    final space = line.indexOf(RegExp(r'\s'));
    if (space < 0) continue;
    if (!_names(line.substring(0, space), place.filed)) continue;
    final key = SshPublicKey.tryParse(line.substring(space));
    if (key != null) out.add((key: key, revoked: revoked));
  }
  return out;
}

/// Whether the names field [field] covers [name]: a list of patterns, `!`
/// taking away, or one name hashed with its salt.
bool _names(String field, String name) {
  if (field.startsWith('|1|')) {
    final parts = field.split('|');
    if (parts.length != 4) return false;
    try {
      final hash = Hmac(
        sha1,
        base64Decode(parts[2]),
      ).convert(utf8.encode(name));
      return base64Encode(hash.bytes) == parts[3];
    } on FormatException {
      return false;
    }
  }
  var found = false;
  for (final one in field.split(',')) {
    final not = one.startsWith('!');
    final pattern = not ? one.substring(1) : one;
    final match = RegExp(
      '^${RegExp.escape(pattern).replaceAll(r'\*', '.*').replaceAll(r'\?', '.')}\$',
      caseSensitive: false,
    ).hasMatch(name);
    if (!match) continue;
    if (not) return false;
    found = true;
  }
  return found;
}

/// The lines that make ssh know [place] by [keys].
String knownHostsLines(SshPlace place, List<SshPublicKey> keys) =>
    [for (final k in keys) '${place.filed} ${k.line}\n'].join();
