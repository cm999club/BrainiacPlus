// What the vault may say about a run (F6 spec §11, D7). Pure Dart (D20).
//
// Structure goes in; free text goes in only filtered: every secret-looking
// segment becomes [secretPlaceholder] before the text is neutralised for
// Markdown (`mdText`) and cut to its length. A command shows only its
// program by default; its first line only behind the «Comandi» opt-in,
// because a heredoc carries the content of a file.

import '../services/outgoing_scrub.dart' show scrubOutgoing;

/// What every secret-looking segment becomes.
const String secretPlaceholder = '[nascosto: sembra un segreto]';

/// [text] with every secret-looking segment replaced by
/// [secretPlaceholder] (§11):
/// - a keyword (`api_key`, `token`, `secret`, `password`, `bearer`,
///   `authorization`, `private_key`, inside a longer name too:
///   `access_token`, `x-api-key`) followed by `=` or `:` and a value,
///   quoted or not; `Bearer` and a value;
/// - `NOME=valore` with a name in capitals that contains `URL`, `DSN`,
///   `KEY`, `TOKEN`, `SECRET`, `PASS` or `PWD`; in any case, a name with
///   `pass` or `pwd` as one of its parts (`db_pass=…`), not compared
///   (`pass == 3`);
/// - an option whose name ends in a secret's, with its value after `=`:
///   `--password=X`, `--token=X`, a one-time code's `--otp=X`;
/// - a password literal of SQL: `PASSWORD 'x'`, `IDENTIFIED BY 'x'`;
/// - in a sentence, `password`, `token`, `secret`… then `è`/`is` and a
///   value that is not a plain word (`la password è S3cret`), nor a number
///   (`12ms`, `4.096`), nor a variable's name (`GITHUB_TOKEN`);
/// - the credentials in a URL (`scheme://user:password@…`), the whole URL;
/// - known forms: `sk-…`, `ghp_`/`gho_`/`ghs_`/`github_pat_…`, `xox[abp]-…`,
///   `AKIA…`, `AIza…`, a JWT, a PEM private key ([_pemPrivateKeys]), a
///   Slack webhook (`hooks.slack.com/services/…`);
/// - hexadecimal with a digit, or base64 that mixes capitals, small
///   letters and digits the way random text does, of 32 characters or
///   more. A path is judged one component at a time, so a long path is not
///   a secret.
///
/// With [commandShapes], [text] is also read as a command line: the shapes
/// only a command line has, which in a sentence would hide a plain word
/// (`con --token il client…`). An option named for a secret with its value
/// after a blank (`--password X`, `--token X`, `-storepass X`, `--otp X`);
/// openssl's `pass:X`; an HTTP header that carries a credential
/// (`Cookie: …`, `X-Auth: …`, `AccessKey: …`), given with `-H` or
/// `--header` to a program that takes one (`curl`, `wget`, `gh api`…; not
/// `grep -rnH`), its value whole, in `"`, `'` or bash's `$'…'`; the
/// short forms of a few programs: `mysql -pX` (and `mysqldump`,
/// `mariadb`…), `curl -u user:pass` (`-su`, `-fsSLu`…), `sshpass -p X`,
/// `redis-cli -a X`, `mongosh -p X` (and `mongo`, `mongodump`…),
/// `zip -P X`, `7z -pX`, `openssl -k X`, the `-p X` of any `login`
/// (`docker login`, `az login`), and the `--body X` (`-b X`) of
/// `gh secret set` (`gh secret -R owner/repo set` too), not of
/// `gh pr create`. The «Comandi» line asks for
/// them, and so does every text behind an opt-in: §11 promises no secret
/// even there, and a request or an error can quote a command.
///
/// Segments that overlap become one placeholder, and a segment grows to
/// the whole word it is in. What is not hidden is kept as it was: the
/// result, placeholders aside, is never longer than [text]. The passes
/// repeat until nothing changes (a hidden word can leave its neighbour a
/// shorter run that now looks random), so scrubbing the result again
/// changes nothing.
String scrubSecrets(String text, {bool commandShapes = false}) {
  var s = text;
  for (var pass = 0; pass < _maxPasses && s.isNotEmpty; pass++) {
    final named = _replace(s, _namedSecrets(s, commandShapes));
    final next = _replace(named, _randomLooking(named));
    if (next == s) break;
    s = next;
  }
  return s;
}

/// [scrubSecrets] for a line of code or text that grep shows from a file
/// (review of 31e8935a, cks-5): the known forms and the random-looking runs
/// as there, but a named rule (`token: …`, `api_key = …`, `PASSWORD=…`)
/// hides its range only when it holds a value that may be a secret: a word
/// after the name, quotes taken off, with a letter and a digit and six
/// characters or more, not a reference (`$…`). So a type
/// (`token: string`), an empty value (`password: ""`), a name
/// (`api_key=OPENAI_API_KEY`), a call (`os.getenv("OPENAI_API_KEY")`), a
/// template (`Bearer ${token}`) and prose stay as written, and grep's lines
/// can be copied into an edit; `password = "hunter2"` is still hidden. A
/// literal of letters only (`changeme`) shows here; read_file still hides
/// it with [scrubSecrets].
String scrubSecretsInCode(String text) {
  var s = text;
  for (var pass = 0; pass < _maxPasses && s.isNotEmpty; pass++) {
    final known = _knownFormRanges(s).toSet();
    final named = [
      for (final r in _namedSecrets(s, false))
        if (known.contains(r) || _holdsLiteral(s.substring(r.$1, r.$2))) r,
    ];
    final once = _replace(s, named);
    final next = _replace(once, _randomLooking(once));
    if (next == s) break;
    s = next;
  }
  return s;
}

final RegExp _codeWordBreak = RegExp(r'[\s=:,;(){}\[\]<>]+');
final RegExp _outerQuotes = RegExp('^["\'`]+|["\'`]+\$');
final RegExp _aLetter = RegExp('[A-Za-z]');
final RegExp _aDigit = RegExp('[0-9]');

/// Whether [segment], the range of a named rule, holds a word after its
/// first that may be a secret ([scrubSecretsInCode]).
bool _holdsLiteral(String segment) {
  final words = segment.split(_codeWordBreak).where((w) => w.isNotEmpty);
  for (final raw in words.skip(1)) {
    final w = raw.replaceAll(_outerQuotes, '');
    if (w.length < 6 || w.startsWith(r'$') || w.contains(r'${')) continue;
    if (_aLetter.hasMatch(w) && _aDigit.hasMatch(w)) return true;
  }
  return false;
}

/// [text] with only the known secret shapes ([_knownForms]: `sk-…`, `AIza…`,
/// `ghp_…`, JWT, PEM private keys, age keys, Slack hooks…) replaced by
/// [secretPlaceholder]. Never the «looks random» pass: commit shas and
/// hashes stay. [scrubSecrets] uses the same list, so each form has one
/// rule.
String hideKnownSecretForms(String text) {
  if (text.isEmpty) return text;
  return _replace(text, _knownFormRanges(text));
}

List<(int, int)> _knownFormRanges(String s) => [
  for (final form in _knownForms)
    for (final m in form.allMatches(s))
      if (m.end > m.start) (m.start, m.end),
  ..._pemPrivateKeys(s),
];

/// Two passes settle every text seen so far; the rest is a safety net.
const int _maxPasses = 8;

// ── Named and known shapes ─────────────────────────────────────────────

final RegExp _keyword = RegExp(
  r'api[_-]?key|token|secret|passw(?:or)?d|bearer|authorization|'
  r'private[_-]?key',
  caseSensitive: false,
);

final RegExp _schemeWord = RegExp(
  r'(?:bearer|basic|token|digest)[ \t]+',
  caseSensitive: false,
);

final RegExp _bearerValue = RegExp(
  r'[ \t]+[A-Za-z0-9._~+/=-]{8,}',
  caseSensitive: false,
);

// Only the name and its `=`: the value is measured apart, so a value that
// runs into the next name (`KR=…XE_URL=…`) does not hide that name from
// this pass and leave it to the next.
final RegExp _capitalsName = RegExp(r'(?<![A-Za-z0-9_])([A-Z_][A-Z0-9_]*)=');
final RegExp _secretName = RegExp(r'URL|DSN|KEY|TOKEN|SECRET|PASS|PWD');

// Any name assigned with `=`: one whose parts include `pass` or `pwd` is a
// password (`db_pass=…`, `mysql_pwd=…`), in capitals or not.
final RegExp _assignedName = RegExp(
  r'(?<![A-Za-z0-9_.\-])([A-Za-z_][A-Za-z0-9_.\-]*)[ \t]*=',
);
final RegExp _namePart = RegExp(r'[_.\-]');

// An option whose name ends in a secret's (`--password`, `--api-key`,
// `-storepass`, a one-time code's `--otp`), not one that only mentions it
// (`--max-tokens`, `--token-file`, `--password-stdin`). Its value after a
// blank only on a command line.
final RegExp _secretOption = RegExp(
  r'(?<![A-Za-z0-9_\-])--?(?:[A-Za-z][A-Za-z0-9_-]*?)?'
  r'(?:passw(?:or)?d|passphrase|pass|pwd|token|secret|api[_-]?key|otp)'
  r'(?=[ \t=])',
  caseSensitive: false,
);

// An HTTP header given on a command line: curl's `-H` (last in a group too,
// `-sH`, or glued, `-HCookie:…`, `-H$'…'`), `--header` and
// `--proxy-header`, wget's `--header=`. What follows is the header, when
// its command takes one ([_headerRegions]).
final RegExp _headerOption = RegExp(
  r'''(?<![A-Za-z0-9_\-])(?:--(?:proxy-)?header(?:=|[ \t]+)|'''
  r'''-[A-Za-z]*H[ \t]+|-H(?=["'A-Za-z]|\$'))''',
);
final RegExp _headerName = RegExp(r'([A-Za-z0-9_-]+)[ \t]*:');
// A part of a header's name that says it carries a credential, a compound
// one too by the word it ends with: `Cookie`, `X-Auth`, `X-Session-Id`,
// `Ocp-Apim-Subscription-Key`, `AccessKey`, `X-AccessToken`; not
// `Content-Type`, `Accept`, `User-Agent`, `Cache-Control`.
final RegExp _credentialHeaderPart = RegExp(
  r'(?:cookie2?|auth\w*|key|token|secret|session(?:id)?|credentials?|'
  r'passw(?:or)?d|pwd)$',
  caseSensitive: false,
);
// The programs that take an HTTP header with `-H` or `--header`, and
// `gh api` ([_headerRegions]). On any other command `-H` is something
// else: `grep -rnH` names the files, `rsync -aH` keeps hard links,
// `ls -lH` follows links, `gh pr create -H` names the head branch.
const Set<String> _headerPrograms = {
  'curl', 'curlie', 'wget', 'wget2', 'aria2c', 'ab', 'hey', 'oha', 'wrk', //
  'siege', 'bombardier', 'grpcurl', 'websocat', 'wscat', 'ffuf', 'sqlmap',
};

// A secret in a sentence: the word, `è` or `is`, and its value.
final RegExp _saidSecret = RegExp(
  r'(?<![A-Za-z0-9_])(?:passw(?:or)?d|passphrase|pwd|token|secret)'
  r'''[ \t]+(?:è|é|e'|is|was|era)[ \t]+([^\s"',;]+)''',
  caseSensitive: false,
);
final RegExp _trailingPunctuation = RegExp(r'[.:!?)»]+$');
final RegExp _notALetter = RegExp(r'[^\p{L}]', unicode: true);
// What a sentence says a token or a secret «is» without giving one: a
// number with its unit (`12ms`, `4.096`, `100%`), a variable's name.
final RegExp _measure = RegExp(r'^\d+(?:[.,]\d+)*[A-Za-z%]{0,3}$');
final RegExp _variableName = RegExp(r'^\$?[A-Z][A-Z0-9]*(?:_[A-Z0-9]+)+$');

// A password literal of SQL, as a role or a user is made with one
// (`CREATE ROLE app LOGIN PASSWORD 'x'`, `IDENTIFIED [WITH plugin] BY 'x'`).
final RegExp _sqlPassword = RegExp(
  r'(?:passw(?:or)?d|identified[ \t]+(?:with[ \t]+[A-Za-z0-9_]+[ \t]+)?by)'
  r'''(?:[ \t]+|[ \t]*\([ \t]*)(?:'[^'\n]*'|"[^"\n]*")''',
  caseSensitive: false,
);

// openssl's passphrase given in the clear (`-passin pass:X`); `env:`,
// `file:` and `fd:` only say where it is.
final RegExp _passArgument = RegExp(r'''(?<![A-Za-z0-9_\-])pass:[^\s"',;]+''');

final RegExp _urlCredentials = RegExp(
  r'(?<![A-Za-z0-9+.\-])[A-Za-z][A-Za-z0-9+.\-]*://[^\s/?#@:]*:[^\s/?#@]*@\S*',
);

final List<RegExp> _knownForms = [
  RegExp(r'(?<![A-Za-z0-9])sk-[A-Za-z0-9_-]{20,}'),
  RegExp(r'(?<![A-Za-z0-9])gh[pousr]_[A-Za-z0-9]{20,}'),
  RegExp(r'(?<![A-Za-z0-9])github_pat_[A-Za-z0-9_]{20,}'),
  RegExp(
    r'(?<![A-Za-z0-9])gl(?:pat|oas|dt|rtr?|cbt|ptt|ft|imt|agent|wt|soat|'
    r'ffct|hcat|jsrt)-[A-Za-z0-9_-]{20,}(?:\.[A-Za-z0-9_-]+)*',
  ),
  RegExp(r'(?<![A-Za-z0-9])xox[abposr]-[A-Za-z0-9-]{10,}'),
  RegExp(r'(?<![A-Za-z0-9])(?:AKIA|ASIA)[0-9A-Z]{16}'),
  RegExp(r'(?<![A-Za-z0-9])AIza[0-9A-Za-z_-]{35}'),
  // Supabase: the account's access token and a project's secret key.
  RegExp(r'(?<![A-Za-z0-9])sbp_[A-Za-z0-9_]{40,}'),
  RegExp(r'(?<![A-Za-z0-9])sb_secret_[A-Za-z0-9_-]{20,}'),
  // Meta: a key of the Graph API (`EAA…`) and one of Instagram (`IG…`). Not
  // `EAAAAA…`, which is how a binary file written in base64 can begin.
  RegExp(r'(?<![A-Za-z0-9])(?:EAA(?!AAA)|IGAA|IGQ)[A-Za-z0-9_-]{60,}'),
  // The age secret key of the .env vault (the vault is pure Dart: the shape
  // is spelled out here, as in env_vault/age_cli.dart).
  RegExp(
    r'AGE-SECRET-KEY-1[qpzry9x8gf2tvdw0s3jn54khce6mua7l]{58}',
    caseSensitive: false,
  ),
  // A JWT starts only where a base64url run starts (after a blank, a quote,
  // `=`, `:`, `.`…): an `eyJ` inside a run (`_eyJ_eyJ…`) would start a
  // match that reads the rest of the run, at every one of them.
  RegExp(
    r'(?<![A-Za-z0-9_-])eyJ[A-Za-z0-9_-]{5,}\.[A-Za-z0-9_-]{5,}\.'
    r'[A-Za-z0-9_-]*',
  ),
  // PEM private keys are read by hand, in linear time: [_pemPrivateKeys].
  RegExp(
    r'(?<![A-Za-z0-9])(?:https?://)?hooks\.slack\.com/services/'
    r'[A-Za-z0-9_/-]+',
    caseSensitive: false,
  ),
];

/// Every known form, for the tests: [hideKnownSecretForms] runs on every
/// message to a model, so each form must take linear time on any text, and
/// a test times each one on its own hostile text.
List<RegExp> get debugKnownSecretForms => List.unmodifiable(_knownForms);

// ── PEM private keys ───────────────────────────────────────────────────
//
// One rule for the vault and both filters, written by hand and written the
// same in the Go gateway (`redactPEM` in gateway/internal/mcpfront/front.go):
// the cases both read are in gateway/contract/pem_cases.json.

const String _pemBegin = '-----BEGIN ';
const String _pemEnd = '-----END ';
const String _pemDashes = '-----';

/// At most this many RFC 1421 header lines (`Proc-Type: 4,ENCRYPTED`) after
/// a BEGIN line, each with a name of at most [_pemMaxHeaderName] characters
/// and a value of at most [_pemMaxHeaderValue] bytes of UTF-8, as the
/// gateway counts them.
const int _pemMaxHeaders = 8;
const int _pemMaxHeaderName = 64;
const int _pemMaxHeaderValue = 256;

/// The base64 characters a line of a key has, at least.
const int _pemMinRun = 12;

/// The most a whole block holds between its header lines and its END.
const int _pemMaxBody = 64 * 1024;

/// The PEM private keys of [s] (RSA, EC, OPENSSH, ENCRYPTED, PGP…), in
/// order, none overlapping:
/// - the header is `-----BEGIN <label>-----` with `PRIVATE KEY` at the end
///   of its label: a public key or a certificate stays;
/// - a line ends with a real line break (`\n`, `\r\n`) or one written as
///   text, as in the JSON of a service account ([_pemLineBreak]), and may
///   have spaces and tabs before and after;
/// - a whole block: after the BEGIN line, its RFC 1421 header lines, then
///   only base64, spaces, tabs and line breaks (at most [_pemMaxBody], with
///   a run of at least [_pemMinRun] base64 characters) up to
///   `-----END <same label>-----`: hidden from BEGIN to END, indented, with
///   blanks at the ends of its lines or all on one line. A HEADER and a
///   FOOTER in code stay (there is code between them), and so do a sentence
///   that names the BEGIN and the END and an empty BEGIN/END pair;
/// - a truncated key, without that END: the BEGIN line, its header lines and
///   the base64 lines of at least [_pemMinRun] characters that follow; the
///   short last line and the END line too, when they come right after.
///
/// Linear time: what one BEGIN reads stops at the next BEGIN, which starts
/// with `-` (never key material, never inside a valid header line), but for
/// a bounded stretch (a header line it turns down): each character is read
/// a constant number of times.
List<(int, int)> _pemPrivateKeys(String s) {
  final keys = <(int, int)>[];
  var from = 0;
  while (true) {
    final begin = s.indexOf(_pemBegin, from);
    if (begin < 0) return keys;
    final labelStart = begin + _pemBegin.length;
    final labelEnd = _pemLabelEnd(s, labelStart);
    var end = -1;
    if (labelEnd >= 0) {
      final label = s.substring(labelStart, labelEnd);
      final after = labelEnd + _pemDashes.length;
      end = _pemWholeEnd(s, after, label);
      if (end < 0) end = _pemTruncatedEnd(s, after, label);
    }
    if (end < 0) {
      // A BEGIN that starts in this one's closing dashes is still seen.
      from = labelStart;
      continue;
    }
    keys.add((begin, end));
    from = end;
  }
}

/// The length of the line break at [i]: `\n`, `\r\n`, or one written as
/// text (a backslash and `n`, or a backslash, `r`, a backslash and `n`);
/// 0 when there is none.
int _pemLineBreak(String s, int i) {
  if (i >= s.length) return 0;
  switch (s.codeUnitAt(i)) {
    case 0x0A:
      return 1;
    case 0x0D:
      return i + 1 < s.length && s.codeUnitAt(i + 1) == 0x0A ? 2 : 0;
    case 0x5C: // a backslash
      var j = i + 1;
      if (j < s.length && s.codeUnitAt(j) == 0x72) {
        j++;
        if (j >= s.length || s.codeUnitAt(j) != 0x5C) return 0;
        j++;
      }
      return j < s.length && s.codeUnitAt(j) == 0x6E ? j + 1 - i : 0;
  }
  return 0;
}

bool _isBase64(int c) =>
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A) ||
    (c >= 0x30 && c <= 0x39) ||
    c == 0x2B || // +
    c == 0x2F || // /
    c == 0x3D; // =

bool _isAsciiLetter(int c) =>
    (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);

/// How many base64 characters follow one another from [i].
int _base64Run(String s, int i) {
  var j = i;
  while (j < s.length && _isBase64(s.codeUnitAt(j))) {
    j++;
  }
  return j - i;
}

/// Where the next line's content starts: past the blanks at [i], a line
/// break and the next line's own blanks; -1 when no line break is there.
int _pemNextLine(String s, int i) {
  final j = _skipBlanks(s, i);
  final n = _pemLineBreak(s, j);
  return n == 0 ? -1 : _skipBlanks(s, j + n);
}

/// Where the label that starts at [i], right after `-----BEGIN `, ends when
/// it is a private key's (`(?:[A-Z0-9]+ )*PRIVATE KEY(?: BLOCK)?`) and
/// `-----` follows it; -1 otherwise.
int _pemLabelEnd(String s, int i) {
  var j = i;
  while (j < s.length) {
    final c = s.codeUnitAt(j);
    if (!(c >= 0x41 && c <= 0x5A) && !(c >= 0x30 && c <= 0x39) && c != 0x20) {
      break;
    }
    j++;
  }
  if (!s.startsWith(_pemDashes, j)) return -1;
  var label = s.substring(i, j);
  if (label.endsWith(' BLOCK')) {
    label = label.substring(0, label.length - ' BLOCK'.length);
  }
  if (!label.endsWith('PRIVATE KEY')) return -1;
  // Before it, words of capitals and digits, each followed by one space.
  final words = label.substring(0, label.length - 'PRIVATE KEY'.length);
  if (words.isNotEmpty &&
      (words.startsWith(' ') || !words.endsWith(' ') || words.contains('  '))) {
    return -1;
  }
  return j;
}

/// The length of `-----END <label>-----` at [i]; 0 when it is not there.
int _pemEndLine(String s, int i, String label) {
  if (!s.startsWith(_pemEnd, i)) return 0;
  final j = i + _pemEnd.length;
  if (!s.startsWith(label, j) || !s.startsWith(_pemDashes, j + label.length)) {
    return 0;
  }
  return _pemEnd.length + label.length + _pemDashes.length;
}

/// Where the RFC 1421 header line at [i] (`Proc-Type: 4,ENCRYPTED`) ends,
/// past its line break: a name of letters and `-`, `: `, and a value
/// without `-----` ([_pemMaxHeaders]); -1 when there is none.
int _pemHeaderLineEnd(String s, int i) {
  if (i >= s.length || !_isAsciiLetter(s.codeUnitAt(i))) return -1;
  var j = i;
  while (j < s.length &&
      j - i <= _pemMaxHeaderName &&
      (_isAsciiLetter(s.codeUnitAt(j)) || s.codeUnitAt(j) == 0x2D)) {
    j++;
  }
  if (j - i > _pemMaxHeaderName ||
      j + 1 >= s.length ||
      s.codeUnitAt(j) != 0x3A ||
      s.codeUnitAt(j + 1) != 0x20) {
    return -1;
  }
  final start = j + 2;
  var bytes = 0;
  var k = start;
  while (k < s.length) {
    final n = _pemLineBreak(s, k);
    if (n > 0) return s.substring(start, k).contains(_pemDashes) ? -1 : k + n;
    // The value's length in bytes of UTF-8, as the gateway reads it.
    final c = s.codeUnitAt(k);
    if (c < 0x80) {
      bytes += 1;
    } else if (c < 0x800) {
      bytes += 2;
    } else if (c >= 0xD800 &&
        c < 0xDC00 &&
        k + 1 < s.length &&
        s.codeUnitAt(k + 1) >= 0xDC00 &&
        s.codeUnitAt(k + 1) < 0xE000) {
      bytes += 4;
      k++;
    } else {
      bytes += 3;
    }
    if (bytes > _pemMaxHeaderValue) return -1;
    k++;
  }
  return -1;
}

/// Past the BEGIN line whose dashes end at [i]: its line break and the RFC
/// 1421 header lines that follow, blanks before them allowed; [i] itself
/// when no line break ends the BEGIN line (a key all on one line).
int _pemAfterHeaders(String s, int i) {
  final j = _skipBlanks(s, i);
  final n = _pemLineBreak(s, j);
  if (n == 0) return i;
  var k = j + n;
  for (var h = 0; h < _pemMaxHeaders; h++) {
    final next = _pemHeaderLineEnd(s, _skipBlanks(s, k));
    if (next < 0) break;
    k = next;
  }
  return k;
}

/// Where the whole block whose BEGIN line's dashes end at [i] ends, its END
/// line included; -1 when there is none ([_pemPrivateKeys]).
int _pemWholeEnd(String s, int i, String label) {
  final start = _pemAfterHeaders(s, i);
  var j = start, run = 0, longest = 0;
  while (j < s.length && j - start < _pemMaxBody) {
    final c = s.codeUnitAt(j);
    if (_isBase64(c)) {
      run++;
      if (run > longest) longest = run;
      j++;
      continue;
    }
    run = 0;
    final n = c == 0x20 || c == 0x09 ? 1 : _pemLineBreak(s, j);
    if (n == 0) break;
    j += n;
  }
  if (longest < _pemMinRun || j - start > _pemMaxBody) return -1;
  final n = _pemEndLine(s, j, label);
  return n == 0 ? -1 : j + n;
}

/// Where a key with no whole block, whose BEGIN line's dashes end at [i],
/// ends; -1 when no base64 line follows its BEGIN line ([_pemPrivateKeys]).
int _pemTruncatedEnd(String s, int i, String label) {
  if (_pemLineBreak(s, _skipBlanks(s, i)) == 0) return -1;
  var j = _pemAfterHeaders(s, i);
  // An empty line may close the header lines.
  final blank = _skipBlanks(s, j);
  final n = _pemLineBreak(s, blank);
  if (n > 0) j = blank + n;
  j = _skipBlanks(s, j);
  final first = _base64Run(s, j);
  if (first < _pemMinRun) return -1;
  var end = j + first;
  while (true) {
    final next = _pemNextLine(s, end);
    if (next < 0) break;
    final run = _base64Run(s, next);
    if (run < _pemMinRun) break;
    end = next + run;
  }
  // The short last line of a key, when an END line follows it.
  final last = _pemNextLine(s, end);
  if (last >= 0) {
    final run = _base64Run(s, last);
    if (run >= 1 && run < _pemMinRun) {
      final after = _pemNextLine(s, last + run);
      if (after >= 0 && s.startsWith(_pemEnd, after)) end = last + run;
    }
  }
  final endLine = _pemNextLine(s, end);
  if (endLine >= 0) {
    final length = _pemEndLine(s, endLine, label);
    if (length > 0) end = endLine + length;
  }
  return end;
}

bool _isNameChar(int c) =>
    (c >= 0x30 && c <= 0x39) ||
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A) ||
    c == 0x5F || // _
    c == 0x2D || // -
    c == 0x2E; // .

/// Linear in [s] (the gateway's third round, open item 1): the keyword
/// rule grows a keyword to its word once for all the keywords in that word,
/// and each rule reads its values with its own [_RunEnds], so a value that
/// runs over thousands of names (`password=password=…`) is read once.
List<(int, int)> _namedSecrets(String s, bool commandShapes) {
  final ranges = <(int, int)>[];
  ranges.addAll(_keywordAssignments(s, _RunEnds(s, _endsPlainValue)));
  final nonBlank = _RunEnds(s, _isJsSpace);
  for (final m in _capitalsName.allMatches(s)) {
    if (!_secretName.hasMatch(m[1]!)) continue;
    final valueEnd = _anyValueEnd(s, m.end, nonBlank);
    if (valueEnd != null) ranges.add((m.start, valueEnd));
  }
  final assigned = _RunEnds(s, _endsPlainValue);
  for (final m in _assignedName.allMatches(s)) {
    // `pass == 3` compares, it does not assign.
    if (m.end < s.length && s[m.end] == '=') continue;
    final parts = m[1]!.toLowerCase().split(_namePart);
    if (!parts.any((p) => p == 'pass' || p == 'pwd')) continue;
    final valueEnd = _value(s, _skipBlanks(s, m.end), assigned);
    if (valueEnd != null) ranges.add((m.start, valueEnd));
  }
  final options = _RunEnds(s, _endsPlainValue);
  for (final m in _secretOption.allMatches(s)) {
    final valueEnd = _optionValue(s, m.end, commandShapes, options);
    if (valueEnd != null) ranges.add((m.start, valueEnd));
  }
  if (commandShapes) {
    ranges.addAll(_programSecrets(s));
    ranges.addAll(_credentialHeaders(s));
    for (final m in _passArgument.allMatches(s)) {
      ranges.add((m.start, m.end));
    }
  }
  for (final m in _sqlPassword.allMatches(s)) {
    ranges.add((m.start, m.end));
  }
  for (final m in _saidSecret.allMatches(s)) {
    final value = m[1]!.replaceFirst(_trailingPunctuation, '');
    if (!_notALetter.hasMatch(value) ||
        _measure.hasMatch(value) ||
        _variableName.hasMatch(value)) {
      continue;
    }
    ranges.add((m.start, m.end));
  }
  for (final m in _urlCredentials.allMatches(s)) {
    ranges.add((m.start, m.end));
  }
  ranges.addAll(_knownFormRanges(s));
  return ranges;
}

/// Each keyword as the name of an assignment: the whole name around it,
/// its quotes when it is quoted (`"client_secret"`), `=` or `:`, and the
/// value; or `Bearer` and its value. A word holds its keywords' range once:
/// every keyword in it grows to the same name, so the name is grown, and
/// its value read, once for the word, not once for each keyword in it.
Iterable<(int, int)> _keywordAssignments(String s, _RunEnds plain) sync* {
  var wordEnd = -1;
  var start = 0, end = 0;
  var assigned = false, bearer = false;
  for (final m in _keyword.allMatches(s)) {
    if (m.start >= wordEnd) {
      start = m.start;
      end = m.end;
      while (start > 0 && _isNameChar(s.codeUnitAt(start - 1))) {
        start--;
      }
      while (end < s.length && _isNameChar(s.codeUnitAt(end))) {
        end++;
      }
      wordEnd = end;
      if (start > 0 && end < s.length) {
        final before = s[start - 1];
        if ((before == '"' || before == "'") && s[end] == before) {
          start--;
          end++;
        }
      }
      assigned = false;
      bearer = false;
      var i = _skipBlanks(s, end);
      if (i < s.length && (s[i] == '=' || s[i] == ':')) {
        i = _skipBlanks(s, i + 1);
        final valueEnd = _value(s, i, plain);
        if (valueEnd != null) {
          assigned = true;
          yield (start, valueEnd);
        }
      }
    }
    if (!assigned && !bearer && m[0]!.toLowerCase() == 'bearer') {
      bearer = true;
      final v = _bearerValue.matchAsPrefix(s, end);
      if (v != null) yield (start, v.end);
    }
  }
}

/// The HTTP headers given on a command line ([_headerOption]) to a program
/// that takes one ([_headerRegions]) whose name says they carry a
/// credential ([_credentialHeaderPart]): each from its name to the end of
/// its value ([_headerValueEnd]), the quotes around it kept (`-H "<…>"`,
/// `-H $'<…>'`). An empty header (`-H "Cookie:"`, which drops it) has
/// nothing to hide.
Iterable<(int, int)> _credentialHeaders(String s) sync* {
  final regions = _headerRegions(s);
  var r = 0;
  // Per kind of value (plain, `"`, `'`, `$'`), the last stretch read: a
  // value of that kind starting inside it ends where it did, so headers
  // glued one to the next (`-HCookie:-HCookie:…`) are read once, not once a
  // header. One that starts inside the quotes of an earlier plain value is
  // part of that value (a shell reads no option there) and ends with it.
  final reached = <String, (int, int)>{};
  for (final m in _headerOption.allMatches(s)) {
    while (r < regions.length && regions[r].$2 <= m.start) {
      r++;
    }
    if (r == regions.length) return;
    if (m.start < regions[r].$1) continue;
    var i = m.end;
    if (i >= s.length) continue;
    final String? quote;
    if (s[i] == '"' || s[i] == "'") {
      quote = s[i++];
    } else if (s.startsWith(r"$'", i)) {
      quote = r"$'";
      i += 2;
    } else {
      quote = null;
    }
    final name = _headerName.matchAsPrefix(s, i);
    if (name == null) continue;
    // Unquoted, a blank before the `:` ends the word.
    if (quote == null && s[i + name[1]!.length] != ':') continue;
    if (!name[1]!.split(_namePart).any(_credentialHeaderPart.hasMatch)) {
      continue;
    }
    final kind = quote ?? '';
    final last = reached[kind];
    final int end;
    if (last != null && name.end >= last.$1 && name.end < last.$2) {
      end = last.$2;
    } else {
      end = _headerValueEnd(s, name.end, quote);
      reached[kind] = (name.end, end);
    }
    if (_skipBlanks(s, name.end) >= end) continue;
    // Glued to a bare `-H`, the option goes with it: one word.
    final start = quote == null && s[m.end - 1] == 'H' ? m.start : name.start;
    yield (start, end);
  }
}

/// Where a header can stand on a command line: from each word that is one
/// of [_headerPrograms] (wherever it stands, `sudo curl` too), or from the
/// `api` of `gh api`, to the end of its simple command, as [_spans] reads
/// it; in order, none overlapping.
List<(int, int)> _headerRegions(String s) {
  final regions = <(int, int)>[];
  final words = _spans(s);
  String bare(int k) =>
      s.substring(words[k].start, words[k].end).replaceAll(_quotes, '');
  for (var i = 0; i < words.length; i++) {
    if (words[i].op) continue;
    final raw = bare(i);
    final program = raw.substring(raw.lastIndexOf('/') + 1);
    var from = i;
    if (program == 'gh') {
      if (i + 1 >= words.length || words[i + 1].op || bare(i + 1) != 'api') {
        continue;
      }
      from = i + 1;
    } else if (!_headerPrograms.contains(program)) {
      continue;
    }
    var j = from + 1;
    while (j < words.length && !words[j].op) {
      j++;
    }
    regions.add((
      words[from].end,
      j < words.length ? words[j].start : s.length,
    ));
    i = j;
  }
  return regions;
}

/// Where a header's value starting at [i] ends: in [quote] (`"`, `'` or
/// bash's `$'`), at its closing one ([_quoteEnd]), so its blanks never
/// leave a tail in clear; plain, at a blank or an operator outside quotes,
/// as a shell splits it: a quote that opens inside the word
/// (`Cookie:"a=1; b=2"`) runs to its closing one, its blanks and `;` with
/// it. The value right after a `:` is read the same from any earlier start
/// that reaches it outside quotes.
int _headerValueEnd(String s, int i, String? quote) {
  if (quote != null) return _quoteEnd(s, i, quote);
  var end = i;
  while (end < s.length && !' \t;|&()<>\n\r'.contains(s[end])) {
    final c = s[end];
    if (c == '"' || c == "'") {
      final kind = c == "'" && end > i && s[end - 1] == r'$' ? r"$'" : c;
      end = _quoteEnd(s, end + 1, kind);
      if (end < s.length && s[end] == c) end++;
    } else {
      end++;
    }
  }
  return end;
}

/// Where the inside of a [quote] (`"`, `'`, or bash's `$'`) starting at [i]
/// ends: at its closing quote, which a `\"` inside `"` and a `\'` inside
/// `$'` are not, or at the end of its line.
int _quoteEnd(String s, int i, String quote) {
  final close = quote == '"' ? '"' : "'";
  final escapes = quote != "'";
  var end = i;
  while (end < s.length && s[end] != '\n' && s[end] != '\r') {
    final c = s[end];
    if (c == close) break;
    if (escapes &&
        c == r'\' &&
        end + 1 < s.length &&
        !'\n\r'.contains(s[end + 1])) {
      end++;
    }
    end++;
  }
  return end;
}

/// Where the value of an option that ends at [i] ends: after `=`, or, on a
/// command line ([commandShapes]), after blanks when what follows is not
/// another option or a redirection. Null when it takes none.
int? _optionValue(String s, int i, bool commandShapes, _RunEnds plain) {
  if (i < s.length && s[i] == '=') {
    return _value(s, _skipBlanks(s, i + 1), plain);
  }
  if (!commandShapes) return null;
  final j = _skipBlanks(s, i);
  if (j == i || j >= s.length || '-<>|&;\n\r'.contains(s[j])) return null;
  return _value(s, j, plain);
}

// ── Programs with a short form for a secret ────────────────────────────

final RegExp _mysqlLike = RegExp(r'^(?:mysql|mariadb)[A-Za-z0-9_-]*$');
final RegExp _mongoLike = RegExp(r'^mongo[a-z]*$');
final RegExp _quotes = RegExp('["\']');
const Set<String> _curlLongUser = {'--user', '--proxy-user'};
// curl's short flags go in a group: `-su`, `-fsSLu` end with the user's,
// whose value is the next word; `-suadmin:pw` has it glued.
final RegExp _curlUserFlag = RegExp(r'^-[A-Za-z]*[uU]$');
final RegExp _curlGluedUser = RegExp(r'^-[A-Za-z]*[uU].*:');
// zip's `-P`, alone or last in a group (`-rP X`), or with its value glued.
final RegExp _zipPasswordFlag = RegExp(r'^-[A-Za-z]*P$');
final RegExp _zipGluedPassword = RegExp(r'^-[A-Za-z]*P.');

/// Where the secrets are among a program's arguments (the rest of its
/// simple command): each a range of argument indexes, inclusive.
typedef _ShortForm = Iterable<(int, int)> Function(List<String> args);

/// The secrets a few programs take in a short option, each hidden with its
/// option: `mysql -pX` (`mysqldump`, `mariadb`…), `curl -u user:pass`,
/// `sshpass -p X`, `redis-cli -a X`, `mongosh -p X`, `zip -P X`, `7z -pX`,
/// `openssl -k X`, the `-p X` after any `login` (`docker login`,
/// `az login`), and the `--body X` of `gh secret set`. A word is a program
/// wherever it stands in its simple command, so `sudo mysql -pX`,
/// `docker exec db mysql -pX` and `docker exec dind docker login -p X`
/// count too.
List<(int, int)> _programSecrets(String s) {
  final ranges = <(int, int)>[];
  final words = _spans(s);
  String text(int k) => s.substring(words[k].start, words[k].end);
  var commandEnd = 0;
  final read = <_ShortForm>{};
  for (var i = 0; i < words.length; i++) {
    if (words[i].op) continue;
    if (i >= commandEnd) {
      commandEnd = i;
      while (commandEnd < words.length && !words[commandEnd].op) {
        commandEnd++;
      }
      read.clear();
    }
    String bare(int k) => text(k).replaceAll(_quotes, '');
    final raw = bare(i);
    final program = raw.substring(raw.lastIndexOf('/') + 1);
    // `login` is a subcommand, never a path's last part (`https://x/login`).
    // `gh` counts only as `gh secret set`, so a `gh` before it in the same
    // command (`sudo -u gh gh secret set`) does not take its reading; its
    // form reads what follows `set`.
    var first = i + 1;
    final _ShortForm? form;
    if (raw == 'login') {
      form = _loginSecrets;
    } else if (program == 'gh') {
      final set = _ghSecretSet(i + 1, commandEnd, bare);
      form = set == null ? null : _ghSecretSecrets;
      if (set != null) first = set + 1;
    } else {
      form = _shortFormOf(program);
    }
    // A form reads its arguments up to the end of the command: once a
    // command is enough, and keeps a long text with the same word again
    // and again linear.
    if (form == null || !read.add(form)) continue;
    final args = [for (var k = first; k < commandEnd; k++) text(k)];
    for (final (from, to) in form(args)) {
      ranges.add((words[first + from].start, words[first + to].end));
    }
  }
  return ranges;
}

_ShortForm? _shortFormOf(String program) {
  if (_mysqlLike.hasMatch(program)) return _gluedPSecrets;
  if (_mongoLike.hasMatch(program)) return _mongoSecrets;
  return switch (program) {
    'curl' => _curlSecrets,
    'sshpass' => _sshpassSecrets,
    'redis-cli' => _redisSecrets,
    'zip' || 'unzip' => _zipSecrets,
    '7z' || '7za' || '7zr' => _gluedPSecrets,
    'openssl' => _opensslSecrets,
    _ => null,
  };
}

/// `mysql -pX`, `7z a -pX`: the password glued to `-p`; `-p` alone asks
/// for it.
Iterable<(int, int)> _gluedPSecrets(List<String> args) sync* {
  for (var k = 0; k < args.length; k++) {
    if (args[k].length > 2 && args[k].startsWith('-p')) yield (k, k);
  }
}

/// Each option [isOption] says takes a secret, with the word after it.
Iterable<(int, int)> _withNextWord(
  List<String> args,
  bool Function(String option) isOption,
) sync* {
  for (var k = 0; k + 1 < args.length; k++) {
    if (isOption(args[k])) {
      yield (k, k + 1);
      k++;
    }
  }
}

/// `curl -u user:pass`, `-su user:pass`, `-uuser:pass`, `--user user:pass`,
/// `--user=…`, and the proxy's `-U`, `--proxy-user`; a user alone asks for
/// the password.
Iterable<(int, int)> _curlSecrets(List<String> args) sync* {
  for (var k = 0; k < args.length; k++) {
    final w = args[k];
    if (_curlLongUser.contains(w) || _curlUserFlag.hasMatch(w)) {
      if (k + 1 < args.length && args[k + 1].contains(':')) {
        yield (k, k + 1);
        k++;
      }
    } else if (w.contains(':') &&
        (_curlLongUser.contains(w.split('=').first) ||
            _curlGluedUser.hasMatch(w))) {
      yield (k, k);
    }
  }
}

/// `redis-cli -a X`.
Iterable<(int, int)> _redisSecrets(List<String> args) =>
    _withNextWord(args, (w) => w == '-a');

/// `openssl enc -k X`: the password of `enc`.
Iterable<(int, int)> _opensslSecrets(List<String> args) =>
    _withNextWord(args, (w) => w == '-k');

/// `mongosh -p X` (`mongo`, `mongodump`…); `-p` before another option, or
/// last, asks for it.
Iterable<(int, int)> _mongoSecrets(List<String> args) sync* {
  for (var k = 0; k + 1 < args.length; k++) {
    if (args[k] == '-p' && !args[k + 1].startsWith('-')) {
      yield (k, k + 1);
      k++;
    }
  }
}

/// `zip -P X`, `zip -rP X`, `unzip -P X`, or the value glued (`-PX`).
Iterable<(int, int)> _zipSecrets(List<String> args) sync* {
  for (var k = 0; k < args.length; k++) {
    final w = args[k];
    if (_zipPasswordFlag.hasMatch(w)) {
      if (k + 1 < args.length) {
        yield (k, k + 1);
        k++;
      }
    } else if (_zipGluedPassword.hasMatch(w)) {
      yield (k, k);
    }
  }
}

/// `sshpass -p X` or `-pX`: only among its own options, before the command
/// it runs, which can have a `-p` of its own (`ssh -p 2222`).
Iterable<(int, int)> _sshpassSecrets(List<String> args) sync* {
  for (var k = 0; k < args.length && args[k].startsWith('-'); k++) {
    final w = args[k];
    if (w == '--') return;
    if (w == '-p') {
      if (k + 1 < args.length) yield (k, k + 1);
      return;
    }
    if (w.startsWith('-p')) {
      yield (k, k);
      return;
    }
    // Options that take an argument of their own.
    if (w == '-f' || w == '-d' || w == '-P') k++;
  }
}

/// The index of the `set` of `gh secret set` when the words from [k] (the
/// one after `gh`, [word] without its quotes) are `secret`, gh's
/// repository if given (`-R X`, `--repo X`, `--repo=X`, `-RX`, which
/// `gh secret` takes before its subcommand too), then `set`, all before
/// [commandEnd]; else null.
int? _ghSecretSet(int k, int commandEnd, String Function(int k) word) {
  bool at(int k, String w) => k < commandEnd && word(k) == w;
  if (!at(k, 'secret')) return null;
  k++;
  while (k < commandEnd) {
    final w = word(k);
    if (w == '-R' || w == '--repo') {
      k += 2;
    } else if (_ghRepoGlued.hasMatch(w)) {
      k++;
    } else {
      break;
    }
  }
  return at(k, 'set') ? k : null;
}

final RegExp _ghRepoGlued = RegExp(r'^(?:--repo=|-R).');

/// `gh secret set NAME --body X`, `-b X`, `--body=X`, `-bX`: the secret's
/// value ([args] are what follows `set`). Only there: the `--body` of
/// `gh pr create` is prose.
Iterable<(int, int)> _ghSecretSecrets(List<String> args) sync* {
  for (var k = 0; k < args.length; k++) {
    final w = args[k];
    if (w == '--body' || w == '-b') {
      if (k + 1 < args.length) {
        yield (k, k + 1);
        k++;
      }
    } else if (w.startsWith('--body=') ||
        (w.length > 2 && w.startsWith('-b'))) {
      yield (k, k);
    }
  }
}

/// The `-p X` or `-pX` after a `login` (`docker login`, `podman login`,
/// `az login`, `oc login`): its password.
Iterable<(int, int)> _loginSecrets(List<String> args) sync* {
  for (var k = 0; k < args.length; k++) {
    final w = args[k];
    if (w == '-p') {
      if (k + 1 < args.length) {
        yield (k, k + 1);
        k++;
      }
    } else if (w.length > 2 && w.startsWith('-p')) {
      yield (k, k);
    }
  }
}

/// The words of [s] where they stand, quotes kept inside a word, and the
/// operators that end a simple command (`;`, `|`, `&`, a line break, a
/// parenthesis) as words of their own. A placeholder is one word: a value
/// hidden in an earlier pass (`curl -u <key>`) goes with its option whole,
/// never cut at its blanks.
List<({int start, int end, bool op})> _spans(String s) {
  final out = <({int start, int end, bool op})>[];
  var i = 0;
  while (i < s.length) {
    final c = s[i];
    if (c == ' ' || c == '\t') {
      i++;
    } else if (s.startsWith(secretPlaceholder, i)) {
      out.add((start: i, end: i + secretPlaceholder.length, op: false));
      i += secretPlaceholder.length;
    } else if (';|&()\n\r'.contains(c)) {
      out.add((start: i, end: i + 1, op: true));
      i++;
    } else {
      final start = i;
      while (i < s.length && !' \t;|&()\n\r'.contains(s[i])) {
        final q = s[i++];
        if (q != '"' && q != "'") continue;
        // A quote runs to its closing one, or to the end of its line.
        while (i < s.length && s[i] != q && s[i] != '\n') {
          i++;
        }
        if (i < s.length && s[i] == q) i++;
      }
      out.add((start: start, end: i, op: false));
    }
  }
  return out;
}

int _skipBlanks(String s, int i) {
  while (i < s.length && (s[i] == ' ' || s[i] == '\t')) {
    i++;
  }
  return i;
}

/// Where the value starting at [i] ends: a quoted value at its closing
/// quote (at the end of the line when it has none); a plain one, after an
/// optional `Bearer`/`Basic`, at a space, a quote, a comma or a semicolon
/// (`[^\s"',;]+`, read with [plain]).
int? _value(String s, int i, _RunEnds plain) {
  if (i >= s.length) return null;
  final quote = s[i];
  if (quote == '"' || quote == "'") {
    var j = i + 1;
    while (j < s.length && s[j] != quote && s[j] != '\n') {
      j++;
    }
    return j < s.length && s[j] == quote ? j + 1 : j;
  }
  var j = i;
  final scheme = _schemeWord.matchAsPrefix(s, j);
  if (scheme != null) j = scheme.end;
  final end = plain.from(j);
  if (end > j) return end;
  return scheme?.end;
}

/// Where the value after a name in capitals (`"[^"\n]*"?|'[^'\n]*'?|\S+`)
/// at [i] ends, its last branch read with [nonBlank]; null when it takes
/// nothing.
int? _anyValueEnd(String s, int i, _RunEnds nonBlank) {
  if (i >= s.length) return null;
  final quote = s.codeUnitAt(i);
  if (quote == 0x22 || quote == 0x27) {
    var j = i + 1;
    while (j < s.length &&
        s.codeUnitAt(j) != quote &&
        s.codeUnitAt(j) != 0x0A) {
      j++;
    }
    return j < s.length && s.codeUnitAt(j) == quote ? j + 1 : j;
  }
  final end = nonBlank.from(i);
  return end > i ? end : null;
}

/// JavaScript's and Dart's `\s`.
bool _isJsSpace(int c) =>
    c == 0x20 ||
    (c >= 0x09 && c <= 0x0D) ||
    c == 0xA0 ||
    c == 0x1680 ||
    (c >= 0x2000 && c <= 0x200A) ||
    c == 0x2028 ||
    c == 0x2029 ||
    c == 0x202F ||
    c == 0x205F ||
    c == 0x3000 ||
    c == 0xFEFF;

/// Where a plain value (`[^\s"',;]+`) stops.
bool _endsPlainValue(int c) =>
    _isJsSpace(c) || c == 0x22 || c == 0x27 || c == 0x2C || c == 0x3B;

/// The end of a run of characters that are not [_stops], from a place, in
/// one text: the run read last is remembered, so places asked in order
/// share it, and a value that holds thousands of names is read once, not
/// once for each name.
class _RunEnds {
  _RunEnds(this._s, this._stops);

  final String _s;
  final bool Function(int c) _stops;
  int _from = 0, _to = -1;

  /// The first place at or after [j] that [_stops], or the end of the text.
  int from(int j) {
    if (j >= _from && j <= _to) return _to;
    var k = j;
    while (k < _s.length && !_stops(_s.codeUnitAt(k))) {
      k++;
    }
    _from = j;
    _to = k;
    return k;
  }
}

// ── Random-looking runs ────────────────────────────────────────────────

bool _isRunChar(int c) =>
    (c >= 0x30 && c <= 0x39) ||
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A) ||
    c == 0x2B || // +
    c == 0x2F || // /
    c == 0x5F || // _
    c == 0x2D; // -

const int _minRandomLength = 32;

/// Every piece of base64 or hexadecimal of [_minRandomLength] characters
/// or more that looks random, with its `=` padding.
List<(int, int)> _randomLooking(String s) {
  final ranges = <(int, int)>[];
  var i = 0;
  while (i < s.length) {
    if (!_isRunChar(s.codeUnitAt(i))) {
      i++;
      continue;
    }
    final start = i;
    while (i < s.length && _isRunChar(s.codeUnitAt(i))) {
      i++;
    }
    final run = s.substring(start, i);
    // A run with a slash and no plus is judged one component at a time:
    // `/home/…/BrainiacPlus/lib` is a path, not a key.
    final pieces = run.contains('/') && !run.contains('+')
        ? _split(run, '/')
        : [(0, run.length)];
    for (final (from, to) in pieces) {
      if (to - from < _minRandomLength) continue;
      if (!_looksRandom(run.substring(from, to))) continue;
      var end = start + to;
      for (var pad = 0; pad < 2 && end < s.length && s[end] == '='; pad++) {
        end++;
      }
      ranges.add((start + from, end));
    }
  }
  return ranges;
}

List<(int, int)> _split(String run, String by) {
  final out = <(int, int)>[];
  var from = 0;
  for (var j = 0; j <= run.length; j++) {
    if (j == run.length || run[j] == by) {
      out.add((from, j));
      from = j + 1;
    }
  }
  return out;
}

final RegExp _hex = RegExp(r'^[0-9a-fA-F]+$');
final RegExp _digit = RegExp(r'[0-9]');

/// Hexadecimal with a digit; or capitals, small letters and digits that
/// change kind at least 45 times in 100, as random text does (about 64 in
/// 100) and words and identifiers do not (`WaterGridController2`: 15).
bool _looksRandom(String piece) {
  if (_hex.hasMatch(piece)) return _digit.hasMatch(piece);
  var upper = 0, lower = 0, digits = 0, switches = 0;
  int? last;
  for (final c in piece.codeUnits) {
    final kind = c >= 0x41 && c <= 0x5A
        ? 0
        : c >= 0x61 && c <= 0x7A
        ? 1
        : c >= 0x30 && c <= 0x39
        ? 2
        : 3;
    switch (kind) {
      case 0:
        upper++;
      case 1:
        lower++;
      case 2:
        digits++;
    }
    if (last != null && kind != last) switches++;
    last = kind;
  }
  if (upper == 0 || lower == 0 || digits == 0) return false;
  return switches * 100 >= 45 * (piece.length - 1);
}

bool _isWordChar(int c) =>
    (c >= 0x30 && c <= 0x39) ||
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A) ||
    c == 0x5F;

/// [s] with every range in [found] (overlapping ones merged) replaced by
/// one [secretPlaceholder]. A range grows to the whole word it is in: the
/// tail of a key (`…3710DATABASE_URL`) never stays beside a placeholder,
/// where it could start a new match the next time.
///
/// Linear after the sort: the ranges are taken in order, and one that
/// starts inside the range being grown (or right after a word it would grow
/// back into) joins it, so a word that holds thousands of matches is walked
/// once, not once for each match. The result is what growing each range on
/// its own and merging the overlaps gives.
String _replace(String s, List<(int, int)> found) {
  if (found.isEmpty) return s;
  final ranges = [...found]..sort((a, b) => a.$1.compareTo(b.$1));
  final out = StringBuffer();
  var at = 0;
  var i = 0;
  while (i < ranges.length) {
    var (start, end) = ranges[i];
    i++;
    if (start < at) start = at;
    while (start > at && _isWordChar(s.codeUnitAt(start - 1))) {
      start--;
    }
    while (true) {
      while (end < s.length && _isWordChar(s.codeUnitAt(end))) {
        end++;
      }
      var longer = false;
      while (i < ranges.length &&
          (ranges[i].$1 < end ||
              (ranges[i].$1 == end &&
                  end > 0 &&
                  _isWordChar(s.codeUnitAt(end - 1))))) {
        if (ranges[i].$2 > end) {
          end = ranges[i].$2;
          longer = true;
        }
        i++;
      }
      if (!longer) break;
    }
    out.write(s.substring(at, start));
    out.write(secretPlaceholder);
    at = end;
  }
  out.write(s.substring(at));
  return out.toString();
}

// ── Excerpts ───────────────────────────────────────────────────────────

/// [text] scrubbed, then cut to at most [max] characters (code points) with
/// `…`: scrubbing first, so a key the cut would halve is hidden whole, and a
/// cut never splits a placeholder of [scrubSecrets] or a character. Lines
/// are kept: `mdText` flattens them where the note needs one line.
///
/// Two filters, in this order: [scrubSecrets], read as a command line with
/// [commandShapes] (it takes `Authorization: Bearer X` whole, which it could
/// not once [scrubOutgoing]'s placeholder sat in the middle), then
/// [scrubOutgoing] (the gateway tokens, the age key, the known key forms,
/// the cloud keys: what every text that leaves the core goes through, so a
/// token the vault's own «looks random» test misses is hidden too).
///
/// [known] are the gateway token values to hide, read once by the caller
/// (`VaultInput.knownSecrets`): never read from disk here, so an export of
/// thousands of excerpts reads the token files once. [projectPath] adds the
/// `.env` rule of that project.
String scrubbedExcerpt(
  String text,
  int max, {
  bool commandShapes = false,
  List<String> known = const [],
  String? projectPath,
}) {
  final s = scrubOutgoing(
    scrubSecrets(text, commandShapes: commandShapes),
    known: known,
    projectPath: projectPath,
  );
  final runes = s.runes.toList();
  if (runes.length <= max) return s;
  var cut = max - 1;
  final ph = secretPlaceholder.runes.toList();
  for (var i = 0; i + ph.length <= runes.length && i < cut; i++) {
    if (_startsWithAt(runes, ph, i) && i + ph.length > cut) {
      cut = i;
      break;
    }
  }
  return '${String.fromCharCodes(runes.take(cut)).trimRight()}…';
}

bool _startsWithAt(List<int> runes, List<int> what, int at) {
  for (var j = 0; j < what.length; j++) {
    if (runes[at + j] != what[j]) return false;
  }
  return true;
}

/// The first line of [text] that is not blank, without the blanks around
/// it; empty when there is none.
String firstLine(String text) {
  for (final line in text.split(RegExp(r'\r\n|\n|\r'))) {
    final t = line.trim();
    if (t.isNotEmpty) return t;
  }
  return '';
}

/// A command as the «Comandi» opt-in shows it: its first line, at most 120
/// characters, scrubbed as a command line. Never the rest: a heredoc
/// carries a file.
String commandFirstLine(
  String command, {
  List<String> known = const [],
  String? projectPath,
}) => scrubbedExcerpt(
  firstLine(command),
  120,
  commandShapes: true,
  known: known,
  projectPath: projectPath,
);

/// An error as the «Testo degli errori» opt-in shows it: its first line,
/// at most 200 characters, scrubbed as a command line (an error can quote
/// the command that failed). An exception's HTTP body, on the lines after,
/// never.
String errorFirstLine(
  String error, {
  List<String> known = const [],
  String? projectPath,
}) => scrubbedExcerpt(
  firstLine(error),
  200,
  commandShapes: true,
  known: known,
  projectPath: projectPath,
);

// ── Programs ───────────────────────────────────────────────────────────

/// The program of a command that is no program the vault can name.
const String otherProgram = 'altro';

final RegExp _programName = RegExp(r'^[A-Za-z0-9._+-]{1,40}$');
final RegExp _assignment = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*=');

/// The wrappers a command's program is behind, and their options that take
/// an argument.
const Map<String, Set<String>> _wrappers = {
  'sudo': {'-u', '-g', '-h', '-p', '-C', '-D', '-r', '-t', '-T', '-U', '-R'},
  'env': {'-u', '-C', '-S'},
  'nohup': {},
  'time': {'-f', '-o'},
  'command': {},
  'exec': {'-a'},
};

/// The program [command] runs, the only thing the vault says of a command
/// by default (§11): a leading `cd … &&` (or `;`), `NOME=valore`
/// assignments and the wrappers `sudo`, `env`, `nohup`, `time`, `command`,
/// `exec` are skipped; of the first word what is left is its base name
/// (`/usr/bin/make` → `make`). Anything but `^[A-Za-z0-9._+-]{1,40}$`, or
/// a name that looks like a secret, is [otherProgram].
String commandProgram(String command) {
  final words = _shellWords(command);
  var i = 0;
  while (i < words.length && !words[i].op && words[i].text == 'cd') {
    var j = i + 1;
    while (j < words.length && !words[j].op) {
      j++;
    }
    if (j < words.length && (words[j].text == '&&' || words[j].text == ';')) {
      i = j + 1;
    } else {
      break;
    }
  }
  while (i < words.length && !words[i].op) {
    final w = words[i].text;
    if (_assignment.hasMatch(w)) {
      i++;
      continue;
    }
    final withArgument = _wrappers[w];
    if (withArgument == null) break;
    i++;
    while (i < words.length && !words[i].op && words[i].text.startsWith('-')) {
      final option = words[i].text;
      i++;
      if (option == '--') break;
      if (withArgument.contains(option)) i++;
    }
  }
  if (i >= words.length || words[i].op) return otherProgram;
  final word = words[i].text;
  final name = word.substring(word.lastIndexOf('/') + 1);
  if (!_programName.hasMatch(name)) return otherProgram;
  if (scrubSecrets(name) != name) return otherProgram;
  return name;
}

/// A program and how many of the commands ran it.
typedef ProgramCount = ({String program, int count});

/// The programs of [commands] ([commandProgram]), counted: the most
/// frequent first, then in the order they first appear (`flutter ×2, cat`).
List<ProgramCount> commandPrograms(Iterable<String> commands) {
  final counts = <String, int>{};
  for (final c in commands) {
    final program = commandProgram(c);
    counts[program] = (counts[program] ?? 0) + 1;
  }
  final order = counts.keys.toList();
  final entries = counts.entries.toList()
    ..sort((a, b) {
      final byCount = b.value.compareTo(a.value);
      return byCount != 0
          ? byCount
          : order.indexOf(a.key).compareTo(order.indexOf(b.key));
    });
  return [for (final e in entries) (program: e.key, count: e.value)];
}

class _Word {
  final String text;

  /// `&&`, `||`, `;`, `|`, `&`, `(`, `)` or a line break: what ends a
  /// simple command.
  final bool op;
  const _Word(this.text, {this.op = false});
}

/// The words of [command] as a shell would split them, quotes removed, and
/// the operators between them. Enough to find a program, not a parser:
/// no expansions, nothing is ever run.
List<_Word> _shellWords(String command) {
  final out = <_Word>[];
  final buf = StringBuffer();
  var inWord = false;
  void endWord() {
    if (inWord) out.add(_Word(buf.toString()));
    buf.clear();
    inWord = false;
  }

  var i = 0;
  final s = command;
  while (i < s.length) {
    final c = s[i];
    if (c == ' ' || c == '\t') {
      endWord();
      i++;
    } else if (c == '\n' || c == '\r' || c == ';' || c == '(' || c == ')') {
      endWord();
      out.add(_Word(c == '\r' ? '\n' : c, op: true));
      i++;
    } else if (c == '&' || c == '|') {
      endWord();
      final twice = i + 1 < s.length && s[i + 1] == c;
      out.add(_Word(twice ? '$c$c' : c, op: true));
      i += twice ? 2 : 1;
    } else if (c == "'") {
      inWord = true;
      final close = s.indexOf("'", i + 1);
      final end = close < 0 ? s.length : close;
      buf.write(s.substring(i + 1, end));
      i = end + 1;
    } else if (c == '"') {
      inWord = true;
      i++;
      while (i < s.length && s[i] != '"') {
        if (s[i] == r'\' && i + 1 < s.length) i++;
        buf.write(s[i]);
        i++;
      }
      i++;
    } else if (c == r'\' && i + 1 < s.length) {
      inWord = true;
      buf.write(s[i + 1]);
      i += 2;
    } else {
      inWord = true;
      buf.write(c);
      i++;
    }
  }
  endWord();
  return out;
}
