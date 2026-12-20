/// How long the office keeps a phase word on screen at least (piano «giro
/// dei concorrenti», task 8): a «legge» that lasts 40 ms is not lost, and
/// the tag does not flicker. Pixel Agents keeps a tool's state 300 ms for
/// the same reason.
///
/// Only the phase word waits: when an agent stops working, its tag says so
/// at once (the phase is not shown outside «Al lavoro»). Derived from the
/// clock, never saved. Pure Dart.
library;

/// The least time a phase word stays shown.
const kPhaseDwell = Duration(milliseconds: 300);

/// Holds the shown phase word for at least [dwell]. A new word that comes
/// earlier waits; when its time comes the **last** word that came is shown,
/// so a burst of short phases shows its end, not each step.
class PhaseDwell {
  final Duration dwell;

  PhaseDwell({this.dwell = kPhaseDwell});

  String? _shown;
  Duration? _shownAt;

  /// The word that is showing and since when it shows.
  String? get shown => _shown;

  /// The phase is now [phase] (null: no call open), at [now] on a clock
  /// that only goes forward. Returns the word to show and, when a newer
  /// word waits for its turn, how soon to offer again.
  ({String? shown, Duration? recheckIn}) offer(String? phase, Duration now) {
    // The same word: nothing waits any more.
    if (phase == _shown && _shownAt != null) {
      return (shown: _shown, recheckIn: null);
    }
    final at = _shownAt;
    // Nothing shown yet, or nothing to hold: the word shows at once.
    final left = at == null || _shown == null
        ? Duration.zero
        : at + dwell - now;
    if (left <= Duration.zero) {
      _shown = phase;
      _shownAt = now;
      return (shown: _shown, recheckIn: null);
    }
    return (shown: _shown, recheckIn: left);
  }
}
