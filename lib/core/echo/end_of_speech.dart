import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import '../services/ambient_listening.dart' show pcm16From, rmsOf;

/// What the audio of a request says so far.
enum SpeechVerdict {
  /// Keep listening.
  going,

  /// The person spoke and then stopped.
  ended,

  /// Nobody spoke.
  silent,
}

/// Decides when the person has finished speaking to an Echo.
///
/// The Echo sends its microphone after its wake word and waits to be told
/// that the request ended. Unlike the computer's own ear
/// (`SpeechSegmenter`, one fixed threshold for a headset) it hears a voice
/// across a room, over a fan or a television, so the threshold follows the
/// background: three times the quietest moment of the last two seconds. A
/// voice always has gaps that short, a fan has none.
class EndOfSpeech {
  EndOfSpeech({
    this.pause = const Duration(milliseconds: 900),
    this.patience = const Duration(seconds: 6),
    this.longest = const Duration(seconds: 20),
  });

  /// The silence that ends a request.
  final Duration pause;

  /// How long to wait for the first word.
  final Duration patience;

  /// A request is never longer: a television must not hold the Echo open.
  final Duration longest;

  static const _frame = Duration(milliseconds: 20);

  /// 20 ms of 16 kHz mono, 16 bits.
  static const frameBytes = 640;

  /// Three loud frames are a syllable; one is a click.
  static const _syllable = 3;

  static const _window = 100; // frames: two seconds

  /// Below this a frame is silence made by software, not a room: hassmic
  /// opens a request with 800 ms of it.
  static const _digital = 0.0002;

  final _rest = BytesBuilder();
  final _recent = ListQueue<double>();
  int _frames = 0, _loud = 0, _quiet = 0;
  bool _spoke = false;

  bool get spoke => _spoke;

  SpeechVerdict add(Uint8List pcm) {
    _rest.add(pcm);
    final all = _rest.takeBytes();
    var at = 0;
    for (; at + frameBytes <= all.length; at += frameBytes) {
      final verdict = _add(
        rmsOf(pcm16From(Uint8List.sublistView(all, at, at + frameBytes))),
      );
      if (verdict != SpeechVerdict.going) return verdict;
    }
    _rest.add(Uint8List.sublistView(all, at));
    return SpeechVerdict.going;
  }

  SpeechVerdict _add(double rms) {
    _frames++;
    if (rms > _digital) {
      _recent.add(rms);
      if (_recent.length > _window) _recent.removeFirst();
    }
    final background = _recent.isEmpty ? 0.0 : _recent.reduce(math.min);
    final loud = rms > math.max(0.006, background * 3);
    _loud = loud ? _loud + 1 : 0;
    _quiet = loud ? 0 : _quiet + 1;
    if (_loud >= _syllable) _spoke = true;
    if (_spoke && _quiet >= pause.inMilliseconds ~/ _frame.inMilliseconds) {
      return SpeechVerdict.ended;
    }
    final limit = _spoke ? longest : patience;
    if (_frames >= limit.inMilliseconds ~/ _frame.inMilliseconds) {
      return _spoke ? SpeechVerdict.ended : SpeechVerdict.silent;
    }
    return SpeechVerdict.going;
  }
}
