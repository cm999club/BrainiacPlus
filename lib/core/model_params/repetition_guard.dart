/// «Fermati se si ripete»: notices a model that writes the same stretch of
/// text over and over (spec 2026-10-20-model-params, «Il trasporto»).
///
/// With «Nessun limite» a loop would run until the context is full: on
/// Ollama, whose context shift never ends it, until someone presses Stop.
/// A loop of identical text is caught early here; one that rephrases itself
/// is the job of the reply time limit. Pure Dart: the transport feeds it
/// every delta, reasoning and answer alike, in the order they arrive.
library;

/// How much of what arrived is kept: the last 12 000 characters. A loop
/// longer than a third of it is never seen three times, and is not this
/// guard's to catch.
const int kRepetitionWindow = 12000;

/// The stretch looked for: the last 512 characters.
const int kRepetitionStretch = 512;

/// The window is looked at every this many new characters.
const int kRepetitionEvery = 256;

/// The stretch must be in the window this many times, one after the other
/// without overlapping.
const int kRepetitionCopies = 3;

/// Punctuation, symbols and whitespace: a stretch of mostly these (a
/// markdown rule, a table border, a long run of blank lines) repeats
/// innocently and does not count.
final RegExp _blank = RegExp(r'[\s\p{P}\p{S}]', unicode: true);

/// Watches one reply. Once it trips it stays tripped: the stream is
/// cancelled and the text that arrived is kept.
class RepetitionGuard {
  String _window = '';
  int _sinceCheck = 0;
  bool _tripped = false;

  /// Takes the next delta; true means the model is repeating itself and the
  /// reply should stop.
  bool add(String chunk) {
    if (_tripped) return true;
    if (chunk.isEmpty) return false;
    _window += chunk;
    if (_window.length > kRepetitionWindow) {
      _window = _window.substring(_window.length - kRepetitionWindow);
    }
    _sinceCheck += chunk.length;
    if (_sinceCheck < kRepetitionEvery) return false;
    // The remainder carries over: a cadence of 256 characters, not of
    // 256-or-more depending on how big the deltas happen to be.
    _sinceCheck %= kRepetitionEvery;
    return _tripped = _repeats();
  }

  bool _repeats() {
    if (_window.length < kRepetitionStretch * kRepetitionCopies) return false;
    final tail = _window.substring(_window.length - kRepetitionStretch);
    // «More than half» blank does not count: exactly half still does.
    final blank = _blank.allMatches(tail).length;
    if (blank * 2 > tail.runes.length) return false;
    var copies = 0;
    var from = 0;
    while (true) {
      final at = _window.indexOf(tail, from);
      if (at < 0) return false;
      if (++copies >= kRepetitionCopies) return true;
      from = at + tail.length;
    }
  }
}
