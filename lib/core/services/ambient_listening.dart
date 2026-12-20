import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'audio_source.dart';

/// What the segmenter just decided about the audio flowing past it.
enum SpeechEvent {
  /// Voice started: enough consecutive loud frames to not be a click.
  started,

  /// Voice stopped: enough consecutive quiet frames to call it a pause.
  ended,
}

/// Decides where speech starts and stops in a stream of audio frames.
///
/// This is the "VAD" half of always-on listening, and the reason it is
/// affordable: whisper is expensive and silence is most of the day. Running
/// transcription continuously would keep a core busy for nothing; running it
/// only on segments the ear would call speech costs a fraction.
///
/// Pure and frame-by-frame, so the whole behaviour — including the awkward
/// cases, a cough, a pause mid-sentence, someone who never stops talking —
/// is testable without a microphone.
class SpeechSegmenter {
  /// RMS (0..1) above which a frame counts as voice. Tuned low enough for a
  /// headset mic at a normal speaking distance.
  final double threshold;

  /// Consecutive loud frames before a segment opens. A door slam is one
  /// frame; a syllable is several.
  final int minSpeechFrames;

  /// Consecutive quiet frames before a segment closes. Too small and it cuts
  /// between words; too large and every reply waits on it.
  final int silenceFrames;

  /// Hard cap, so a running tap or a television never grows one segment
  /// without end.
  final int maxSegmentFrames;

  SpeechSegmenter({
    this.threshold = 0.02,
    this.minSpeechFrames = 3,
    this.silenceFrames = 25,
    this.maxSegmentFrames = 600,
  });

  bool _inSpeech = false;
  int _loudRun = 0;
  int _quietRun = 0;
  int _segmentFrames = 0;

  bool get inSpeech => _inSpeech;

  /// Feeds one frame's loudness. Returns an event when the state changed.
  SpeechEvent? add(double rms) {
    final loud = rms >= threshold;
    _loudRun = loud ? _loudRun + 1 : 0;
    _quietRun = loud ? 0 : _quietRun + 1;

    if (!_inSpeech) {
      if (_loudRun >= minSpeechFrames) {
        _inSpeech = true;
        _segmentFrames = _loudRun;
        return SpeechEvent.started;
      }
      return null;
    }

    _segmentFrames++;
    if (_quietRun >= silenceFrames || _segmentFrames >= maxSegmentFrames) {
      _reset();
      return SpeechEvent.ended;
    }
    return null;
  }

  void _reset() {
    _inSpeech = false;
    _loudRun = 0;
    _quietRun = 0;
    _segmentFrames = 0;
  }

  /// Forgets any partial segment — used when listening is turned off.
  void reset() => _reset();
}

/// Root-mean-square loudness of a block of signed 16-bit PCM, normalized to
/// 0..1. The one number the segmenter needs.
double rmsOf(Int16List samples) {
  if (samples.isEmpty) return 0;
  var sum = 0.0;
  for (final s in samples) {
    final v = s / 32768.0;
    sum += v * v;
  }
  return math.sqrt(sum / samples.length);
}

/// Reads little-endian signed 16-bit samples out of a raw byte chunk.
Int16List pcm16From(Uint8List bytes) {
  final count = bytes.length ~/ 2;
  final out = Int16List(count);
  final view = ByteData.sublistView(bytes);
  for (var i = 0; i < count; i++) {
    out[i] = view.getInt16(i * 2, Endian.little);
  }
  return out;
}

/// Smooths raw frame loudness into something an eye can follow.
///
/// Raw RMS jitters every 20 ms; a Core wired straight to it would flicker
/// rather than respond. Fast attack, slow release — the shape of a VU meter,
/// and the reason a level feels like a voice instead of like noise: it jumps
/// the instant you speak and settles gently when you stop.
class LevelMeter {
  /// How much of a louder reading is taken immediately. 1 = instant.
  final double attack;

  /// How quickly it falls back when the sound stops.
  final double release;

  /// RMS mapped to 0..1 — normal speech sits well below full scale, so the
  /// raw value alone would barely move the instrument.
  final double gain;

  LevelMeter({this.attack = 0.6, this.release = 0.08, this.gain = 6.0});

  double _value = 0;
  double get value => _value;

  double add(double rms) {
    final target = (rms * gain).clamp(0.0, 1.0);
    final k = target > _value ? attack : release;
    _value += (target - _value) * k;
    if (_value < 0.001) _value = 0;
    return _value;
  }

  void reset() => _value = 0;
}

/// The name the assistant answers to, plus how badly it may be misheard.
///
/// Whisper transcribes a made-up name by ear, so "Brainiac" comes back as
/// "brainiak", "braniac", "brain iac" and worse. Demanding the exact spelling
/// would mean a wake word that mostly does not work, which is the same as no
/// wake word at all.
const wakeWord = 'brainiac';

/// Whether [transcript] is addressed to the assistant.
///
/// Matches the wake word as a whole token within a small edit distance, and
/// also with a space in the middle — the most common way it comes back.
bool hasWakeWord(
  String transcript, {
  String word = wakeWord,
  int tolerance = 2,
}) {
  final normalized = normalizeForWake(transcript);
  if (normalized.isEmpty) return false;
  if (normalized.contains(word)) return true;

  final tokens = normalized.split(' ').where((t) => t.isNotEmpty).toList();
  for (var i = 0; i < tokens.length; i++) {
    if (editDistance(tokens[i], word) <= tolerance) return true;
    // "brain iac", "brainy ac": the name split across two tokens.
    if (i + 1 < tokens.length &&
        editDistance('${tokens[i]}${tokens[i + 1]}', word) <= tolerance) {
      return true;
    }
  }
  return false;
}

/// What is left of [transcript] once the wake word is taken out.
///
/// "Brainiac, che ore sono" is a name plus a request; "Brainiac" on its own
/// is just a name. Sending the bare name to the model would produce an
/// answer to nothing, so the caller needs to tell the two apart.
String stripWakeWord(String transcript, {String word = wakeWord}) {
  final tokens = normalizeForWake(transcript).split(' ')
    ..removeWhere((t) => t.isEmpty);
  final kept = <String>[];
  for (var i = 0; i < tokens.length; i++) {
    if (editDistance(tokens[i], word) <= 2) continue;
    // The two-token spelling — "brain iac" — has to go as a pair.
    if (i + 1 < tokens.length &&
        editDistance('${tokens[i]}${tokens[i + 1]}', word) <= 2) {
      i++;
      continue;
    }
    kept.add(tokens[i]);
  }
  // Filler that is only ever addressed at the assistant: dropping it means
  // "ehi Brainiac" counts as a bare call, not as a request to parse "ehi".
  const vocatives = {'ehi', 'ehy', 'hey', 'ok', 'ciao', 'senti', 'ei'};
  while (kept.isNotEmpty && vocatives.contains(kept.first)) {
    kept.removeAt(0);
  }
  return kept.join(' ').trim();
}

/// Lowercases, strips accents and punctuation, squashes whitespace.
String normalizeForWake(String text) {
  const accents = 'àáâäãèéêëìíîïòóôöõùúûüçñ';
  const plain = 'aaaaaeeeeiiiiooooouuuucn';
  final buffer = StringBuffer();
  for (final rune in text.toLowerCase().runes) {
    final ch = String.fromCharCode(rune);
    final idx = accents.indexOf(ch);
    if (idx >= 0) {
      buffer.write(plain[idx]);
    } else if (RegExp(r'[a-z0-9]').hasMatch(ch)) {
      buffer.write(ch);
    } else {
      buffer.write(' ');
    }
  }
  return buffer.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Levenshtein distance, iterative and allocation-light: it runs on every
/// token of every transcribed segment.
int editDistance(String a, String b) {
  if (a == b) return 0;
  if (a.isEmpty) return b.length;
  if (b.isEmpty) return a.length;
  // Early out: two words of very different length cannot be close.
  if ((a.length - b.length).abs() > 4) return (a.length - b.length).abs();

  var previous = List<int>.generate(b.length + 1, (i) => i);
  final current = List<int>.filled(b.length + 1, 0);

  for (var i = 1; i <= a.length; i++) {
    current[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final substitution =
          previous[j - 1] +
          (a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1);
      final insertion = current[j - 1] + 1;
      final deletion = previous[j] + 1;
      current[j] = math.min(substitution, math.min(insertion, deletion));
    }
    previous = List<int>.of(current);
  }
  return previous[b.length];
}

/// Wraps raw PCM in a minimal WAV container so whisper.cpp can read it.
///
/// Written by hand because the capture is a raw byte stream: pw-record can
/// write a WAV file, but not one that is still being appended to while we
/// decide where the sentence ended.
Uint8List wavFromPcm16(
  Uint8List pcm, {
  int sampleRate = 16000,
  int channels = 1,
}) {
  final header = BytesBuilder();
  final byteRate = sampleRate * channels * 2;

  void ascii(String s) => header.add(s.codeUnits);
  void u32(int v) => header.add(
    Uint8List(4)..buffer.asByteData().setUint32(0, v, Endian.little),
  );
  void u16(int v) => header.add(
    Uint8List(2)..buffer.asByteData().setUint16(0, v, Endian.little),
  );

  ascii('RIFF');
  u32(36 + pcm.length);
  ascii('WAVE');
  ascii('fmt ');
  u32(16);
  u16(1); // PCM
  u16(channels);
  u32(sampleRate);
  u32(byteRate);
  u16(channels * 2); // block align
  u16(16); // bits per sample
  ascii('data');
  u32(pcm.length);

  return Uint8List.fromList([...header.takeBytes(), ...pcm]);
}

/// Turns a captured segment into text. Injected for the same reason.
typedef SegmentTranscriber = Future<String?> Function(String wavPath);

/// What the listener heard.
class AmbientHeard {
  final String transcript;

  /// True when the assistant was addressed by name.
  final bool addressed;

  const AmbientHeard(this.transcript, {required this.addressed});
}

/// Keeps an ear open: records continuously, but only transcribes what sounds
/// like someone talking.
///
/// The microphone really is open the whole time this is running — that is
/// what "sempre in ascolto" means, and it is not something to be coy about.
/// What the VAD buys is that whisper, the expensive part, runs on a few
/// seconds of speech instead of on every hour of silence.
class AmbientListener {
  /// Where the audio comes from. A local microphone today, a phone in
  /// another room tomorrow: everything below this line is the same either
  /// way, which is the point of the seam.
  final AudioSource source;

  final SegmentTranscriber _transcribe;
  final Directory _tmp;

  /// 20 ms at 16 kHz mono, 16-bit: the granularity the segmenter sees.
  static const int frameBytes = 640;

  /// Frames kept before speech is detected, so the first syllable — the one
  /// that triggered the detection — is not the one that gets cut off.
  static const int preRollFrames = 8;

  final SpeechSegmenter segmenter;

  /// Whether to close the microphone when the process is asked to quit.
  ///
  /// A Flutter desktop app killed with SIGTERM never runs a Dart finalizer,
  /// so the recorder outlives it: an orphaned pw-record left holding the
  /// microphone, invisible in the UI because the UI is gone. Observed for
  /// real, not imagined. Off in tests, which must not install process-wide
  /// signal handlers.
  final bool watchExitSignals;

  AmbientListener({
    required this.source,
    required SegmentTranscriber transcribe,
    SpeechSegmenter? segmenter,
    Directory? tmpDir,
    this.watchExitSignals = true,
  }) : _transcribe = transcribe,
       segmenter = segmenter ?? SpeechSegmenter(),
       _tmp = tmpDir ?? Directory.systemTemp;

  final List<StreamSubscription<ProcessSignal>> _signals = [];

  bool _open = false;

  /// True while the app itself is making noise.
  ///
  /// Without this, always-on listening plus a speaking assistant is a loop:
  /// the Core answers out loud, the microphone hears the answer, whisper
  /// transcribes it, and if the answer happens to contain the wake word the
  /// Core wakes itself up. Dropping frames is cheaper and far more reliable
  /// than trying to recognise its own voice afterwards.
  bool _suspended = false;
  StreamSubscription<List<int>>? _sub;
  final _events = StreamController<AmbientHeard>.broadcast();
  final _levels = StreamController<double>.broadcast();
  final LevelMeter _meter = LevelMeter();

  /// How many frames pass between level updates. Every frame would be 50
  /// repaints a second for an instrument the eye reads at a glance.
  static const int levelEveryFrames = 3;
  int _sinceLevel = 0;
  final _pending = BytesBuilder();
  final List<Uint8List> _preRoll = [];
  final BytesBuilder _segment = BytesBuilder();

  final _ended = StreamController<void>.broadcast();

  Stream<AmbientHeard> get heard => _events.stream;

  /// Smoothed loudness, 0..1. What makes the Core visibly answer to a voice
  /// instead of animating on a timer.
  Stream<double> get level => _levels.stream;

  /// Fires when the recorder goes away on its own — killed from outside,
  /// device unplugged, PipeWire restarted. Without this the app would keep
  /// showing "in ascolto" over a microphone that closed minutes ago, which
  /// is the one thing an open-microphone indicator must never do.
  Stream<void> get ended => _ended.stream;

  bool get isListening => _open;
  bool get isSuspended => _suspended;

  /// Stops listening to the room without closing the microphone: the
  /// recorder keeps running so resuming is instant.
  void suspend() {
    if (_suspended) return;
    _suspended = true;
    segmenter.reset();
    _meter.reset();
    // A zero on the way down, or the Core would stay frozen at whatever
    // loudness it happened to be showing when the ear closed.
    if (!_levels.isClosed) _levels.add(0);
    _segment.clear();
    _preRoll.clear();
  }

  void resume() {
    _suspended = false;
    segmenter.reset();
  }

  /// Opens the microphone. Returns false when the recorder could not start —
  /// the caller says so instead of showing a listening indicator that lies.
  Future<bool> start() async {
    if (_open) return true;
    reapOrphanedRecorders();
    if (!await source.open()) return false;
    _open = true;
    _watchSignals();
    _sub = source.frames.listen(
      _onBytes,
      onError: (_) => _sourceDied(),
      onDone: _sourceDied,
    );
    return true;
  }

  /// SIGKILL cannot be caught by anyone, but SIGTERM and SIGINT can: those
  /// cover `kill`, a logout, and a desktop session shutting down.
  void _watchSignals() {
    if (!watchExitSignals || _signals.isNotEmpty) return;
    for (final signal in [ProcessSignal.sigterm, ProcessSignal.sigint]) {
      try {
        _signals.add(
          signal.watch().listen((_) {
            unawaited(source.close());
            exit(0);
          }),
        );
      } catch (_) {
        // Not every platform allows watching every signal.
      }
    }
  }

  /// Kills recorders left over from a previous run of this app.
  ///
  /// Best-effort and silent: /proc is Linux-only, and failing to tidy up is
  /// not a reason to refuse to listen.
  void reapOrphanedRecorders() {
    try {
      final live = <int>{};
      final found = <RecorderProcess>[];

      for (final entry in Directory('/proc').listSync()) {
        final pid = int.tryParse(entry.path.split('/').last);
        if (pid == null) continue;
        final comm = _readOrNull('/proc/$pid/comm')?.trim();
        if (comm == 'brainiac_plus') live.add(pid);
      }

      for (final entry in Directory('/proc').listSync()) {
        final pid = int.tryParse(entry.path.split('/').last);
        if (pid == null) continue;
        if (_readOrNull('/proc/$pid/comm')?.trim() != 'pw-record') continue;
        final cmdline = (_readOrNull('/proc/$pid/cmdline') ?? '').replaceAll(
          '\u0000',
          ' ',
        );
        final ppid = _parentOf(pid);
        found.add((
          pid: pid,
          commandLine: cmdline,
          parentIsApp: ppid != null && live.contains(ppid),
        ));
      }

      for (final pid in orphanedRecorders(found)) {
        Process.killPid(pid, ProcessSignal.sigkill);
      }
    } catch (_) {
      // Not Linux, or /proc unreadable: nothing to tidy, nothing to report.
    }
  }

  static String? _readOrNull(String path) {
    try {
      return File(path).readAsStringSync();
    } catch (_) {
      return null;
    }
  }

  /// PPID out of `/proc/<pid>/stat`, which puts it after the parenthesised
  /// process name — parsed from the last ')' so a name with spaces or
  /// brackets in it cannot shift the field.
  static int? _parentOf(int pid) {
    final stat = _readOrNull('/proc/$pid/stat');
    if (stat == null) return null;
    final close = stat.lastIndexOf(')');
    if (close < 0) return null;
    final fields = stat.substring(close + 1).trim().split(RegExp(r'\s+'));
    return fields.length > 1 ? int.tryParse(fields[1]) : null;
  }

  Future<void> stop() async {
    if (!_open && _sub == null) return;
    _open = false;
    await _sub?.cancel();
    _sub = null;
    await source.close();
    for (final sub in _signals) {
      unawaited(sub.cancel());
    }
    _signals.clear();
    segmenter.reset();
    _meter.reset();
    if (!_levels.isClosed) _levels.add(0);
    _pending.clear();
    _segment.clear();
    _preRoll.clear();
  }

  /// The source ended without being asked to.
  void _sourceDied() {
    if (!_open) return; // a stop() we asked for
    unawaited(stop());
    if (!_ended.isClosed) _ended.add(null);
  }

  Future<void> dispose() async {
    await stop();
    await _events.close();
    await _levels.close();
    await _ended.close();
  }

  void _onBytes(List<int> chunk) {
    _pending.add(chunk);
    while (_pending.length >= frameBytes) {
      final all = _pending.takeBytes();
      var offset = 0;
      while (all.length - offset >= frameBytes) {
        _onFrame(Uint8List.sublistView(all, offset, offset + frameBytes));
        offset += frameBytes;
      }
      if (offset < all.length) _pending.add(all.sublist(offset));
    }
  }

  void _onFrame(Uint8List frame) {
    if (_suspended) return;
    final rms = rmsOf(pcm16From(frame));

    final smoothed = _meter.add(rms);
    if (++_sinceLevel >= levelEveryFrames) {
      _sinceLevel = 0;
      if (!_levels.isClosed) _levels.add(smoothed);
    }

    final event = segmenter.add(rms);

    if (segmenter.inSpeech) {
      if (event == SpeechEvent.started) {
        _segment.clear();
        for (final pre in _preRoll) {
          _segment.add(pre);
        }
      }
      _segment.add(frame);
    } else {
      _preRoll.add(Uint8List.fromList(frame));
      if (_preRoll.length > preRollFrames) _preRoll.removeAt(0);
    }

    if (event == SpeechEvent.ended) {
      final pcm = _segment.takeBytes();
      _preRoll.clear();
      unawaited(_transcribeSegment(pcm));
    }
  }

  Future<void> _transcribeSegment(Uint8List pcm) async {
    // Under a fifth of a second of audio is a noise, not a sentence.
    if (pcm.length < frameBytes * 10) return;
    final file = File(
      '${_tmp.path}/brainiac-ambient-${pcm.length}-${_segmentCounter++}.wav',
    );
    try {
      file.writeAsBytesSync(wavFromPcm16(pcm));
      final text = (await _transcribe(file.path))?.trim();
      if (text == null || text.isEmpty) return;
      if (_events.isClosed) return;
      // Sospeso NEL frattempo: questo segmento è partito prima che il
      // Core cominciasse a parlare, ma consegnarlo ora significa trattare
      // come richiesta qualcosa detto mentre lui rispondeva — o la sua
      // stessa voce. Sordo vuol dire sordo anche per ciò che è in volo.
      if (_suspended) return;
      _events.add(AmbientHeard(text, addressed: hasWakeWord(text)));
    } catch (_) {
      // A failed transcription is a lost sentence, not a reason to stop
      // listening: the next one will very likely work.
    } finally {
      try {
        if (file.existsSync()) file.deleteSync();
      } catch (_) {}
    }
  }

  int _segmentCounter = 0;
}

/// How long the assistant keeps listening after being addressed.
///
/// People say the name, wait to be acknowledged, and only then ask. Without
/// a window the second half — the actual request — arrives as a separate
/// segment with no name in it and gets ignored, which feels exactly like
/// being hung up on. The window is what turns "one command per invocation"
/// into a conversation.
class ConversationWindow {
  final Duration duration;
  final DateTime Function() _now;

  ConversationWindow({
    this.duration = const Duration(seconds: 12),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  DateTime? _openUntil;

  /// True while a follow-up counts as addressed to the assistant.
  bool get isOpen {
    final until = _openUntil;
    if (until == null) return false;
    if (!_now().isBefore(until)) {
      _openUntil = null;
      return false;
    }
    return true;
  }

  /// Starts, or extends, the window. Called after every exchange so a real
  /// back-and-forth does not time out mid-conversation.
  void open() => _openUntil = _now().add(duration);

  /// Ends it now — the user turned listening off, or changed the subject.
  void close() => _openUntil = null;
}
