/// The system `age` and `age-keygen` (spec 2026-11-23-env-github, §6.5–§6.6),
/// driven with bytes on stdin and stdout: a secret key never goes in an
/// argument, which every process of the user could read; the key file goes
/// to `age -d` as a path (`-i`), and the plaintext and the ciphertext pass
/// through pipes, never through a file `age` writes.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import '../trusted_tools.dart';

/// What a run of `age` or `age-keygen` gave back.
class AgeResult {
  const AgeResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
  });

  final int exitCode;

  /// Bytes: a decrypted `.env` is not necessarily UTF-8.
  final List<int> stdout;

  final String stderr;

  bool get ok => exitCode == 0;
}

/// How [AgeCli] runs a program: an argument list and bytes on stdin.
typedef AgeRunner =
    Future<AgeResult> Function(
      String executable,
      List<String> args, {
      List<int>? input,
    });

/// Runs [executable] with [args] (no shell), writes [input] to stdin and
/// closes it (at once without), and collects stdout as bytes. Killed at
/// [timeout] → exit 124; a missing executable → exit 127.
Future<AgeResult> runAgeProcess(
  String executable,
  List<String> args, {
  List<int>? input,
  Duration timeout = const Duration(seconds: 30),
}) async {
  final Process process;
  try {
    process = await Process.start(executable, args, runInShell: false);
  } on ProcessException catch (e) {
    return AgeResult(exitCode: 127, stdout: const [], stderr: e.message);
  }
  if (input != null) {
    // A process that died before reading makes the write fail: its exit
    // code says what happened.
    try {
      process.stdin.add(input);
    } catch (_) {}
  }
  unawaited(process.stdin.close().catchError((_) {}));
  final out = process.stdout
      .fold<BytesBuilder>(
        BytesBuilder(copy: false),
        (b, chunk) => b..add(chunk),
      )
      .then((b) => b.takeBytes());
  final err = process.stderr
      .transform(const Utf8Decoder(allowMalformed: true))
      .join();
  final int code;
  try {
    code = await process.exitCode.timeout(timeout);
  } on TimeoutException {
    process.kill(ProcessSignal.sigkill);
    unawaited(out.then((_) {}, onError: (_) {}));
    unawaited(err.then((_) {}, onError: (_) {}));
    return const AgeResult(exitCode: 124, stdout: [], stderr: 'timeout');
  }
  return AgeResult(exitCode: code, stdout: await out, stderr: await err);
}

/// [runAgeProcess] with `age` and `age-keygen` taken from [dirs] only
/// (post-merge review vault-6): the secret key goes on their stdin, so a
/// program of the same name earlier on PATH must never be the one that
/// runs. Missing there: exit 127, read as «age is not installed».
AgeRunner trustedAgeRunner({List<String>? dirs}) =>
    (String program, List<String> args, {List<int>? input}) async {
      final path = trustedTool(program, dirs: dirs);
      if (path == null) {
        final searched = dirs ?? debugTrustedBinDirs ?? kTrustedBinDirs;
        return AgeResult(
          exitCode: 127,
          stdout: const [],
          stderr: '$program non è in ${searched.join(', ')}',
        );
      }
      return runAgeProcess(path, args, input: input);
    };

/// The real programs ([trustedAgeRunner]), except under `flutter test`,
/// where `age` reads as not installed: no test reaches `age` unless it
/// hands a runner of its own, or sets [debugTrustedBinDirs] to try this
/// wiring with programs of its own (review of 7a8aa9c6, merge-4).
Future<AgeResult> appAge(
  String program,
  List<String> args, {
  List<int>? input,
}) async {
  if (Platform.environment['FLUTTER_TEST'] == 'true' &&
      debugTrustedBinDirs == null) {
    return const AgeResult(
      exitCode: 127,
      stdout: [],
      stderr: 'age disabilitato nei test',
    );
  }
  return trustedAgeRunner()(program, args, input: input);
}

/// The Bech32 alphabet of age keys.
const String _bech32 = 'qpzry9x8gf2tvdw0s3jn54khce6mua7l';

final RegExp _secretKey = RegExp(
  '^AGE-SECRET-KEY-1[${_bech32.toUpperCase()}]{58}\$',
);
final RegExp _recipient = RegExp('^age1[$_bech32]{58}\$');

/// A secret key as `age-keygen` writes it: `AGE-SECRET-KEY-1` and 58
/// characters of the alphabet, upper-case.
bool isAgeSecretKey(String line) => _secretKey.hasMatch(line);

/// A public key (recipient): `age1` and 58 characters, lower-case.
bool isAgeRecipient(String s) => _recipient.hasMatch(s);

/// The first line of [text] that is a secret key, trimmed and upper-cased
/// (Bech32 does not tell cases apart, age wants upper); null when none.
String? secretKeyLineIn(String text) {
  for (final line in const LineSplitter().convert(text)) {
    final t = line.trim().toUpperCase();
    if (isAgeSecretKey(t)) return t;
  }
  return null;
}

final RegExp _anySecretKey = RegExp(
  'AGE-SECRET-KEY-1[$_bech32]{58}',
  caseSensitive: false,
);

/// What the model and every error line read in place of a secret key.
const String kAgeKeyHidden = '[valore nascosto: chiave age]';

/// [text] with every age secret key, in any case, replaced by
/// [kAgeKeyHidden]. Public keys stay.
String hideAgeSecretKeys(String text) =>
    text.contains(RegExp('age-secret-key-1', caseSensitive: false))
    ? text.replaceAll(_anySecretKey, kAgeKeyHidden)
    : text;

const List<String> _ageHeaders = [
  'age-encryption.org/v1\n',
  '-----BEGIN AGE ENCRYPTED FILE-----',
];

/// Whether [head] (the first bytes of a file) starts like an age file,
/// binary or armored.
bool looksLikeAgeFile(List<int> head) {
  for (final h in _ageHeaders) {
    final bytes = ascii.encode(h);
    if (head.length < bytes.length) continue;
    var same = true;
    for (var i = 0; i < bytes.length && same; i++) {
      same = head[i] == bytes[i];
    }
    if (same) return true;
  }
  return false;
}

const String _armorBegin = '-----BEGIN AGE ENCRYPTED FILE-----';
const String _armorEnd = '-----END AGE ENCRYPTED FILE-----';
final RegExp _base64Line = RegExp(r'^[A-Za-z0-9+/]*$');

/// Whether [bytes] have the whole shape of an age file, not only its first
/// line (review of 7a8aa9c6, P4): the version line, one or more recipient
/// stanzas with a base64 body in lines of 64 columns, the MAC line, then a
/// payload long enough for a nonce and a tag that is not text (ciphertext is
/// random bytes; a .env behind a copied header is text). The armored form
/// must hold such a file in base64. No key is used, so a copy for another
/// person's key passes too; [looksLikeAgeFile] stays the vault's quick test.
bool isAgeFile(List<int> bytes) {
  final begin = ascii.encode(_armorBegin);
  if (!_startsWith(bytes, begin)) return _isBinaryAge(bytes);
  final inner = _unarmor(bytes);
  return inner != null && !_startsWith(inner, begin) && _isBinaryAge(inner);
}

bool _startsWith(List<int> bytes, List<int> prefix) {
  if (bytes.length < prefix.length) return false;
  for (var i = 0; i < prefix.length; i++) {
    if (bytes[i] != prefix[i]) return false;
  }
  return true;
}

/// The bytes inside age's armor: base64 in lines of 64 columns, only the
/// last one shorter; null when the armor is not that.
List<int>? _unarmor(List<int> bytes) {
  final String text;
  try {
    text = ascii.decode(bytes);
  } on FormatException {
    return null;
  }
  final lines = const LineSplitter()
      .convert(text.trimRight())
      .map((l) => l.trimRight())
      .toList();
  if (lines.length < 3 ||
      lines.first != _armorBegin ||
      lines.last != _armorEnd) {
    return null;
  }
  final body = lines.sublist(1, lines.length - 1);
  for (var i = 0; i < body.length; i++) {
    if (body[i].length > 64 || (i < body.length - 1 && body[i].length < 64)) {
      return null;
    }
  }
  try {
    return base64.decode(body.join());
  } on FormatException {
    return null;
  }
}

bool _isBinaryAge(List<int> bytes) {
  var at = 0;
  // A header line: printable ASCII up to a newline.
  String? line() {
    final end = bytes.indexOf(0x0a, at);
    if (end < 0) return null;
    final raw = bytes.sublist(at, end);
    if (raw.any((b) => b < 0x20 || b > 0x7e)) return null;
    at = end + 1;
    return String.fromCharCodes(raw);
  }

  if (line() != 'age-encryption.org/v1') return false;
  var stanzas = 0;
  var next = line();
  while (next != null && next.startsWith('-> ')) {
    if (next.substring(3).split(' ').any((arg) => arg.isEmpty)) return false;
    // The body ends with its first line shorter than 64 columns.
    while (true) {
      final body = line();
      if (body == null || body.length > 64 || !_base64Line.hasMatch(body)) {
        return false;
      }
      if (body.length < 64) break;
    }
    stanzas++;
    next = line();
  }
  if (stanzas == 0 || next == null || !next.startsWith('--- ')) return false;
  final mac = next.substring(4);
  if (mac.length != 43 || !_base64Line.hasMatch(mac)) return false;
  // A nonce of 16 bytes and at least one chunk's tag of 16 bytes.
  final payload = bytes.length - at;
  if (payload < 32) return false;
  var text = 0;
  var run = 0;
  for (var i = at; i < bytes.length; i++) {
    final b = bytes[i];
    if ((b >= 0x20 && b < 0x7f) || b == 0x09 || b == 0x0a || b == 0x0d) {
      text++;
      // Review of 90b28ea0, publish-p4-padding: random bytes next to the
      // .env lowered the share of text. Ciphertext holds 24 printable bytes
      // in a row about once in 10^10 bytes; a line of a .env always does.
      if (++run >= _maxPrintableRun) return false;
    } else {
      run = 0;
    }
  }
  return text < payload * 0.8;
}

/// The longest run of printable bytes a payload may hold.
const int _maxPrintableRun = 24;

/// The words for an `age` the copy does not use because [trustedTool] did
/// not take it ([untrustedCopyOf]: on PATH, in ~/go/bin, nix, linuxbrew, or
/// in a system folder root does not hold); null when a trusted one is there
/// or none is anywhere.
String? untrustedAgeNote({String? path, Map<String, String>? env}) {
  if (trustedTool('age') != null && trustedTool('age-keygen') != null) {
    return null;
  }
  final found =
      untrustedCopyOf('age', path: path, env: env) ??
      untrustedCopyOf('age-keygen', path: path, env: env);
  if (found == null) return null;
  return "C'è $found, ma la copia cifrata usa solo l'age di sistema "
      '(${kTrustedBinDirs.join(', ')}): quello fuori potrebbe averlo messo '
      'chiunque scriva in quella cartella. Installa age con apt.';
}

/// A new key: the identity file as `age-keygen` wrote it, its secret line,
/// its public key.
class AgeIdentity {
  const AgeIdentity({
    required this.fileText,
    required this.secretKey,
    required this.recipient,
  });

  final String fileText;
  final String secretKey;
  final String recipient;
}

/// `age` is not installed (or not found on the PATH).
class AgeMissing implements Exception {
  const AgeMissing();
}

/// The key does not open this file: it was made for someone else.
class AgeNoMatch implements Exception {
  const AgeNoMatch();
}

/// Any other failure of `age`: the first line it wrote, without a key.
class AgeFailed implements Exception {
  const AgeFailed(this.line);

  final String line;

  @override
  String toString() => 'AgeFailed: $line';
}

final RegExp _publicKeyComment = RegExp(r'^#\s*public key:\s*(\S+)$');

class AgeCli {
  AgeCli(this._run, {String? Function()? elsewhere}) : _elsewhere = elsewhere;

  final AgeRunner _run;
  final String? Function()? _elsewhere;

  /// Why `age` reads as missing although one is on PATH outside the system
  /// folders (review of 7a8aa9c6, vault-6-missing-and-link-trust): words
  /// for the person, or null. Only the app's runner asks PATH.
  String? missingNote() => _elsewhere?.call();

  /// Whether `age` answers (`age --version`).
  Future<bool> installed() async => (await _run('age', const ['--version'])).ok;

  /// `age-keygen`: a new key, held in memory only.
  Future<AgeIdentity> keygen() async {
    final r = await _run('age-keygen', const []);
    _check(r);
    final text = utf8.decode(r.stdout, allowMalformed: true);
    final secret = secretKeyLineIn(text);
    if (secret == null) {
      throw const AgeFailed('age-keygen non ha dato una chiave');
    }
    String? recipient;
    for (final line in const LineSplitter().convert(text)) {
      final m = _publicKeyComment.firstMatch(line.trim());
      if (m != null && isAgeRecipient(m.group(1)!)) recipient = m.group(1);
    }
    return AgeIdentity(
      fileText: text,
      secretKey: secret,
      recipient: recipient ?? await recipientOf(text),
    );
  }

  /// `age-keygen -y` with [identityText] on stdin: the public key.
  Future<String> recipientOf(String identityText) async {
    final r = await _run('age-keygen', const [
      '-y',
    ], input: utf8.encode(identityText));
    _check(r);
    final out = utf8.decode(r.stdout, allowMalformed: true);
    for (final line in const LineSplitter().convert(out)) {
      if (isAgeRecipient(line.trim())) return line.trim();
    }
    throw const AgeFailed('chiave non valida');
  }

  /// `age -e -a -r RECIPIENT` with [plaintext] on stdin: the armored text.
  Future<String> encrypt(String recipient, List<int> plaintext) async {
    if (!isAgeRecipient(recipient)) {
      throw ArgumentError.value(recipient, 'recipient', 'not an age key');
    }
    final r = await _run('age', [
      '-e',
      '-a',
      '-r',
      recipient,
    ], input: plaintext);
    _check(r);
    return utf8.decode(r.stdout, allowMalformed: true);
  }

  /// `age -d -i IDENTITY_FILE` with [ciphertext] on stdin: the plaintext.
  Future<List<int>> decrypt(String identityPath, List<int> ciphertext) async {
    final r = await _run('age', ['-d', '-i', identityPath], input: ciphertext);
    _check(r);
    return r.stdout;
  }

  void _check(AgeResult r) {
    if (r.ok) return;
    if (r.exitCode == 127) throw const AgeMissing();
    if (r.stderr.contains('no identity matched')) throw const AgeNoMatch();
    // The key is hidden before the line is cut: a cut could leave a piece.
    final first = hideAgeSecretKeys(
      const LineSplitter()
          .convert(r.stderr)
          .map((l) => l.trim())
          .firstWhere(
            (l) => l.isNotEmpty,
            orElse: () => 'age: exit ${r.exitCode}',
          ),
    );
    throw AgeFailed(first.length > 160 ? first.substring(0, 160) : first);
  }
}
