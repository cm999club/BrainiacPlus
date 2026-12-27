// Pure Dart: what the project console remembers of a command's output.
//
// A chunk of a process is not a line: it can stop in the middle of a word,
// of a colour code or of a `\r\n`. Here chunks become lines, once, as they
// arrive, so the view never reads the whole log again.

import 'console_service.dart';

/// How a line reads. Said by a mark next to it too, never by colour alone.
enum LineTone { plain, dim, command, good, warning, error }

/// One line of the console.
class ConsoleLine {
  /// Grows across every source, so lines of different commands can be put
  /// back in the order they came.
  final int seq;
  final DateTime at;
  final String text;
  final LineTone tone;

  const ConsoleLine({
    required this.seq,
    required this.at,
    required this.text,
    required this.tone,
  });
}

int _lastSeq = 0;

/// Terminal codes: colours and cursor moves (CSI), titles and links (OSC),
/// and the two-character ones.
final _escape = RegExp(
  '\u001b(?:'
  r'\[[0-?]*[ -/]*[@-~]'
  '|\\][^\u0007\u001b]*(?:\u0007|\u001b\\\\)'
  r'|[@-Z\\^_=>()#][0-9A-B]?'
  ')',
);

/// A code cut in half at the end of a chunk: it waits for the next one.
final _cutEscape = RegExp('\u001b(?:\\[[0-?]*[ -/]*|\\][^\u0007\u001b]*)?\$');

/// Red and yellow, in the 16 colours every tool uses for its verdicts.
final _red = RegExp('\u001b\\[(?:[0-9]+;)*(?:31|91)m');
final _yellow = RegExp('\u001b\\[(?:[0-9]+;)*(?:33|93)m');

/// [raw] without the terminal codes, for whoever reads the text (the log,
/// the assistant).
String stripTerminalCodes(String raw) =>
    raw.contains('\u001b') ? raw.replaceAll(_escape, '') : raw;

final _notAProblem = RegExp(
  r"\b(?:0|no|zero|without)\s+(?:known\s+)?"
  r"(?:errors?|failures?|failed|warnings?|issues?|vulnerabilities)\b",
  caseSensitive: false,
);
final _errorWord = RegExp(
  r'\b(?:errors?|err!|fatal|failed|failure|failures|traceback|panicked|panic'
  r'|no module named|eaddrinuse|enoent|eacces|command not found|exited with code -?[1-9])\b',
  caseSensitive: false,
);

/// «TypeError», «FormatException»: with its capital, or «terror» is one.
final _errorName = RegExp(r'\w(?:Exception|Error)\b');
final _warningWord = RegExp(
  r'\b(?:warnings?|warn|deprecated|you should)\b',
  caseSensitive: false,
);
final _goodWord = RegExp(
  r'\bready in\b|\bready\b.*\bms\b|✓|✔|\bcompiled successfully\b'
  r'|\bbuilt in\b|\ball tests passed\b|\bup to date\b|\blistening on\b'
  r'|\brunning on\b|\bserving\b|\bno issues found\b',
  caseSensitive: false,
);
final _cross = RegExp(r'^\s*[✕✖✗✘×❌]\s');
final _stackFrame = RegExp(r'^\s+at\s|^#\d+\s|^\s+File ".+", line \d+');
final _commandLine = RegExp(r'^(?:>|\$|\+)\s\S');

/// How [text] reads. [raw] is the same line with its colours, when it had
/// some: what the tool painted red is an error whatever it says.
LineTone toneOf(String text, {String? raw}) {
  if (text.trim().isEmpty) return LineTone.plain;
  if (_stackFrame.hasMatch(text)) return LineTone.dim;
  // How test runners tick what failed.
  if (_cross.hasMatch(text)) return LineTone.error;
  if (raw != null && _red.hasMatch(raw)) return LineTone.error;
  final judged = text.replaceAll(_notAProblem, '');
  if (_commandLine.hasMatch(text)) return LineTone.command;
  if (_warningWord.hasMatch(judged)) return LineTone.warning;
  if (_errorWord.hasMatch(judged) || _errorName.hasMatch(judged)) {
    return LineTone.error;
  }
  if (raw != null && _yellow.hasMatch(raw)) return LineTone.warning;
  if (_goodWord.hasMatch(text)) return LineTone.good;
  return LineTone.plain;
}

/// The memory of one command: its last [maxLines] lines and what they say
/// about the service.
class ConsoleLogBuffer {
  ConsoleLogBuffer({this.maxLines = 5000, DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final int maxLines;
  final DateTime Function() _now;

  final List<ConsoleLine> _lines = [];

  /// The line still being written, with its codes.
  String _open = '';

  /// A `\r` or a cut code that waits for the next chunk.
  String _held = '';

  /// Where the open line sits among those of the other sources: the moment
  /// it began, not the one it ends.
  int? _openSeq;
  DateTime? _openAt;

  ServiceFacts facts = const ServiceFacts();

  /// Lines let go because the log was longer than [maxLines].
  int dropped = 0;

  void append(String chunk) {
    if (chunk.isEmpty) return;
    var text = _held + chunk;
    _held = '';
    final cut = _cutEscape.firstMatch(text);
    // A code is a few characters: a longer tail is not one, and holding it
    // would hide the output.
    if (cut != null && text.length - cut.start <= 256) {
      _held = text.substring(cut.start);
      text = text.substring(0, cut.start);
    }
    if (text.endsWith('\r')) {
      _held = '\r$_held';
      text = text.substring(0, text.length - 1);
    }
    final pieces = text.replaceAll('\r\n', '\n').split('\n');
    for (var i = 0; i < pieces.length; i++) {
      final piece = pieces[i];
      if (piece.isNotEmpty) {
        // A lone `\r` writes the line again from its start (a progress bar).
        final back = piece.lastIndexOf('\r');
        _open = back < 0 ? _open + piece : piece.substring(back + 1);
        _openSeq ??= ++_lastSeq;
        _openAt ??= _now();
      }
      if (i < pieces.length - 1) _close();
    }
  }

  void _close() {
    final line = _line();
    _lines.add(line);
    facts = facts.after(line.text);
    _open = '';
    _openSeq = null;
    _openAt = null;
    // In one go every few hundred, not one removal per line: removing the
    // first of 5000 moves all the others.
    if (_lines.length > maxLines + 256) {
      final extra = _lines.length - maxLines;
      _lines.removeRange(0, extra);
      dropped += extra;
    }
  }

  ConsoleLine _line() {
    final text = stripTerminalCodes(_open).trimRight();
    return ConsoleLine(
      seq: _openSeq ?? ++_lastSeq,
      at: _openAt ?? _now(),
      text: text,
      tone: toneOf(text, raw: identical(text, _open) ? null : _open),
    );
  }

  /// The lines so far, the open one included.
  List<ConsoleLine> snapshot() => List.unmodifiable([
    ..._lines,
    if (stripTerminalCodes(_open).trim().isNotEmpty) _line(),
  ]);
}

/// The lines of a text that is already whole (a log handed over at once).
List<ConsoleLine> linesOf(String output, {DateTime Function()? now}) {
  final buffer = ConsoleLogBuffer(now: now)..append(output);
  return buffer.snapshot();
}

/// The lines of several sources in the order they came, each with the
/// source it is from.
List<(int, ConsoleLine)> mergeLines(List<List<ConsoleLine>> sources) {
  final at = List.filled(sources.length, 0);
  final total = sources.fold(0, (n, s) => n + s.length);
  final merged = <(int, ConsoleLine)>[];
  while (merged.length < total) {
    var pick = -1;
    for (var i = 0; i < sources.length; i++) {
      if (at[i] >= sources[i].length) continue;
      if (pick < 0 || sources[i][at[i]].seq < sources[pick][at[pick]].seq) {
        pick = i;
      }
    }
    merged.add((pick, sources[pick][at[pick]++]));
  }
  return merged;
}
