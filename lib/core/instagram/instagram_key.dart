/// What a pasted text is, told by its shape alone.
enum InstagramKeyKind {
  /// Nothing, or only blanks.
  empty,

  /// A key of the «Unified Login» (`EAA…`): the one that can send a file.
  unified,

  /// A key of the «Instagram Login» (`IG…`): it reads, but Meta lets it
  /// publish only what is already at a public address.
  instagramLogin,

  /// The app's secret (32 hexadecimal digits), beside the right button on
  /// Meta's page. It must never be saved as a key.
  appSecret,

  /// The number of the app or of an account.
  number,

  /// Anything else.
  other,
}

/// The shortest text taken for a key: Meta's are far longer, and a short one
/// was cut while copying.
const _shortestKey = 60;

final _unified = RegExp(r'^EAA[A-Za-z0-9]+$');
final _instagramLogin = RegExp(r'^IG[A-Za-z0-9_-]+$');
final _secret = RegExp(r'^[0-9a-fA-F]{32}$');
final _number = RegExp(r'^[0-9]{6,20}$');

/// Reads what the person pasted: the key without blanks and quotes around
/// it, and what it is. The value is empty unless it is an
/// [InstagramKeyKind.unified] one, so nothing else can be kept by mistake.
({InstagramKeyKind kind, String key}) readInstagramKey(String? pasted) {
  var text = (pasted ?? '').trim();
  for (final quote in const ['"', "'", '`']) {
    if (text.length > 1 && text.startsWith(quote) && text.endsWith(quote)) {
      text = text.substring(1, text.length - 1).trim();
    }
  }
  if (text.isEmpty) return (kind: InstagramKeyKind.empty, key: '');
  if (_secret.hasMatch(text)) {
    return (kind: InstagramKeyKind.appSecret, key: '');
  }
  if (_number.hasMatch(text)) return (kind: InstagramKeyKind.number, key: '');
  if (text.length >= _shortestKey) {
    if (_unified.hasMatch(text)) {
      return (kind: InstagramKeyKind.unified, key: text);
    }
    if (_instagramLogin.hasMatch(text)) {
      return (kind: InstagramKeyKind.instagramLogin, key: '');
    }
  }
  return (kind: InstagramKeyKind.other, key: '');
}
