/// Why an agent of the office stopped, in words a person can act on.
///
/// The queue keeps the raw error (a `SocketException` with its address, a
/// llama-server body…): «Fermo: …» on a tag, in the strip and in the
/// Scheda reads this instead, and the Scheda keeps the raw text behind
/// «Dettagli». Pure Dart.
library;

import '../../../core/model_params/rejection.dart';

/// The local engines by port, as the presets name them.
const _engines = {8081: 'Qwen', 8000: 'DS4', 11434: 'Ollama'};

/// The engine's own address in an error: the `uri=` of the request, never
/// the local port of the socket («port = 52314»).
final _loopbackPort = RegExp(
  r'(?:127\.0\.0\.1|localhost|\[::1\]):(\d+)',
  caseSensitive: false,
);

const _maxChars = 80;

/// [error] in words: an engine that does not answer (which one, from its
/// port), a timeout, a task too long for the model's context (the same
/// rule as `classifyRejection`), a full disk; otherwise its first line,
/// at most 80 characters.
String failureWords(String error) {
  final lower = error.toLowerCase();
  if (classifyRejection(status: 400, body: error, sent: const {})
      is ContextOverflow) {
    return 'Il compito era troppo lungo per il modello';
  }
  if (lower.contains('errno = 28') || lower.contains('no space left')) {
    return 'Disco pieno';
  }
  if (lower.contains('connection refused') ||
      lower.contains('connection closed') ||
      lower.contains('connection reset')) {
    final port = int.tryParse(_loopbackPort.firstMatch(error)?.group(1) ?? '');
    final which = port == null
        ? ''
        : _engines[port] == null
        ? ' (:$port è spento?)'
        : ' (${_engines[port]} su :$port è spento?)';
    return 'Il motore non risponde$which: accendilo e premi Riprova';
  }
  if (lower.contains('timeoutexception') ||
      lower.contains('timed out') ||
      lower.contains('timeout')) {
    return 'Il motore non ha risposto in tempo';
  }
  final line = error
      .split('\n')
      .map((l) => l.trim())
      .firstWhere((l) => l.isNotEmpty, orElse: () => '');
  if (line.isEmpty) return 'errore senza parole';
  return line.length <= _maxChars
      ? line
      : '${line.substring(0, _maxChars - 1)}…';
}
