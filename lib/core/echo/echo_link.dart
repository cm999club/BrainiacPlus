import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'echo_noise.dart';
import 'echo_wire.dart';
import 'end_of_speech.dart';

/// Where hassmic's ESPHome API listens, unless its settings say otherwise.
const kEchoApiPort = 26053;

/// hassmic's own settings page.
const kEchoWebPort = 28931;

/// The key an Echo accepts before it has one of its own.
final Uint8List kEchoPairingKey = Uint8List(32);

/// Whether the app may open a connection to [host] as an Echo: an address
/// of the home network, or a `.local` name. The microphone of a room and
/// its key never go to a machine on the internet.
bool isEchoHost(String host) {
  final h = host.trim().toLowerCase();
  if (RegExp(r'^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.local$').hasMatch(h)) {
    return true;
  }
  final address = InternetAddress.tryParse(h);
  return address != null && isHomeAddress(address);
}

/// A private, link-local or loopback IPv4 address.
bool isHomeAddress(InternetAddress address) {
  if (address.type != InternetAddressType.IPv4) return false;
  final b = address.rawAddress;
  return b[0] == 10 ||
      b[0] == 127 ||
      (b[0] == 172 && b[1] >= 16 && b[1] < 32) ||
      (b[0] == 192 && b[1] == 168) ||
      (b[0] == 169 && b[1] == 254);
}

/// The address of [host] on the home network. A `.local` name is asked to
/// [lookup] (the system's resolver), and its answer is judged again.
Future<InternetAddress> resolveEchoHost(
  String host, {
  Future<List<InternetAddress>> Function(String host)? lookup,
}) async {
  final h = host.trim();
  if (!isEchoHost(h)) {
    throw SocketException('$h is not an address of the home network');
  }
  final literal = InternetAddress.tryParse(h);
  if (literal != null) return literal;
  final found =
      await (lookup ??
          (n) => InternetAddress.lookup(n, type: InternetAddressType.IPv4))(h);
  for (final address in found) {
    if (isHomeAddress(address)) return address;
  }
  throw SocketException('$h has no address on the home network');
}

/// An open, encrypted connection to an Echo: messages in and out.
class EchoChannel {
  EchoChannel._(this._socket, this.nodeName);

  final Socket _socket;

  /// The name the Echo gave before the handshake.
  final String nodeName;

  late final EchoCipher _send;
  late final EchoCipher _receive;
  late final StreamSubscription<Uint8List> _sub;
  final _messages = StreamController<(int, Uint8List)>();

  /// What the Echo sends, in order. Ends with the connection.
  Stream<(int, Uint8List)> get messages => _messages.stream;

  InternetAddress get localAddress => _socket.address;
  InternetAddress get remoteAddress => _socket.remoteAddress;

  static Future<EchoChannel> open(
    InternetAddress address, {
    required Uint8List key,
    int port = kEchoApiPort,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final socket = await Socket.connect(address, port, timeout: timeout);
    socket.setOption(SocketOption.tcpNoDelay, true);
    final noise = EchoNoiseInitiator(key);
    final frames = EchoFrames();
    final ready = Completer<EchoChannel>();
    EchoChannel? channel;
    var node = '';
    var step = 0;

    void fail(Object error) {
      if (!ready.isCompleted) ready.completeError(error);
      socket.destroy();
      channel?._ended();
    }

    void frame(Uint8List data) {
      if (channel case final open?) return open._read(data);
      if (step++ == 0) {
        // Its hello: the protocol, its name, its address.
        if (data.isEmpty || data[0] != 1) {
          throw const EchoHandshakeException('unknown encryption');
        }
        final end = data.indexOf(0, 1);
        node = utf8.decode(
          Uint8List.sublistView(data, 1, end < 0 ? data.length : end),
          allowMalformed: true,
        );
        return;
      }
      if (data.isEmpty) throw const EchoHandshakeException('empty handshake');
      if (data[0] != 0) {
        final why = utf8.decode(data.sublist(1), allowMalformed: true);
        throw EchoHandshakeException(why, wrongKey: why.contains('MAC'));
      }
      final keys = noise.finish(Uint8List.sublistView(data, 1));
      channel = EchoChannel._(socket, node)
        .._send = keys.send
        .._receive = keys.receive;
      ready.complete(channel);
    }

    final sub = socket.listen(
      (chunk) {
        try {
          frames.add(chunk).forEach(frame);
        } on Object catch (e) {
          fail(e);
        }
      },
      onError: fail,
      onDone: () => fail(const SocketException('the Echo closed the link')),
    );
    socket.add(EchoFrames.wrap(const []));
    socket.add(EchoFrames.wrap([0, ...noise.start()]));
    // A write to a socket the other side has closed must not reach the zone.
    unawaited(socket.done.then((_) {}, onError: (Object _) {}));
    try {
      return (await ready.future.timeout(timeout)).._sub = sub;
    } on Object {
      socket.destroy();
      unawaited(sub.cancel());
      rethrow;
    }
  }

  void _read(Uint8List sealed) {
    final plain = _receive.open(sealed);
    if (plain == null || plain.length < 4) {
      throw const EchoFrameException('a message is not authentic');
    }
    final n = plain[2] << 8 | plain[3];
    if (n > plain.length - 4) throw const EchoFrameException('short message');
    if (_messages.isClosed) return;
    _messages.add((
      plain[0] << 8 | plain[1],
      Uint8List.sublistView(plain, 4, 4 + n),
    ));
  }

  void send(int type, [Uint8List? body]) {
    if (_messages.isClosed) return;
    final data = body ?? Uint8List(0);
    try {
      _socket.add(
        EchoFrames.wrap(
          _send.seal(
            Uint8List.fromList([
              type >> 8,
              type & 0xff,
              data.length >> 8,
              data.length & 0xff,
              ...data,
            ]),
          ),
        ),
      );
    } on Object {
      close();
    }
  }

  void _ended() {
    if (!_messages.isClosed) unawaited(_messages.close());
  }

  void close() {
    _socket.destroy();
    unawaited(_sub.cancel());
    _ended();
  }
}

/// A wake word the Echo has.
typedef EchoWakeWord = ({String id, String name});

/// What the Echo is doing with a request.
enum EchoPhase { idle, listening, thinking }

/// What an open link knows about its Echo.
class EchoStatus {
  const EchoStatus({
    this.name = '',
    this.model = '',
    this.version = '',
    this.webPort = kEchoWebPort,
    this.volume,
    this.muted,
    this.wakeWords = const [],
    this.activeWakeWords = const [],
    this.maxWakeWords = 1,
    this.phase = EchoPhase.idle,
  });

  final String name;
  final String model;

  /// hassmic's version.
  final String version;
  final int webPort;

  /// 0..1; null until the Echo says it.
  final double? volume;

  /// Whether the microphone is off; null until the Echo says it.
  final bool? muted;
  final List<EchoWakeWord> wakeWords;
  final List<String> activeWakeWords;
  final int maxWakeWords;
  final EchoPhase phase;

  EchoStatus copyWith({
    String? name,
    String? model,
    String? version,
    int? webPort,
    double? volume,
    bool? muted,
    List<EchoWakeWord>? wakeWords,
    List<String>? activeWakeWords,
    int? maxWakeWords,
    EchoPhase? phase,
  }) => EchoStatus(
    name: name ?? this.name,
    model: model ?? this.model,
    version: version ?? this.version,
    webPort: webPort ?? this.webPort,
    volume: volume ?? this.volume,
    muted: muted ?? this.muted,
    wakeWords: wakeWords ?? this.wakeWords,
    activeWakeWords: activeWakeWords ?? this.activeWakeWords,
    maxWakeWords: maxWakeWords ?? this.maxWakeWords,
    phase: phase ?? this.phase,
  );
}

/// What the app does with a request spoken to an Echo.
abstract interface class EchoBrain {
  /// The words in [pcm] (16 kHz mono, signed 16 bits), or null when there
  /// are none. Throws when it cannot listen.
  Future<String?> transcribe(Uint8List pcm);

  /// The answer to [request], or null when there is nothing to say.
  Future<String?> answer(String request);

  /// [text] as a WAV, or null when the computer has no voice.
  Future<Uint8List?> speak(String text);

  /// Said when the answer takes longer than the Echo waits.
  String get stillThinking;

  /// Said when the request was not understood by the app (an engine that
  /// does not start, a chat that fails).
  String get failed;
}

/// Puts a WAV where the Echo behind [link] can fetch it.
typedef EchoPublish = Future<Uri> Function(Uint8List wav, EchoChannel link);

/// The app's side of one Echo: asks what it is, follows its volume and its
/// microphone, and answers the requests spoken to it. The same place Home
/// Assistant takes: the Echo serves one assistant at a time.
class EchoLink {
  EchoLink(
    this._channel, {
    required this.brain,
    required this.publish,
    this.slowAnswer = const Duration(seconds: 20),
    this.pingEvery = const Duration(seconds: 20),
    EndOfSpeech Function()? endOfSpeech,
  }) : _endOfSpeech = endOfSpeech ?? EndOfSpeech.new {
    _sub = _channel.messages.listen(_read, onDone: _end);
    final hello = PbWriter()
      ..text(1, 'BrainiacPlus')
      ..number(2, 1)
      ..number(3, 10);
    _channel
      ..send(EchoMsg.helloRequest, hello.done())
      ..send(EchoMsg.deviceInfoRequest)
      ..send(EchoMsg.listEntitiesRequest);
    _heardFrom = DateTime.now();
    _ping = Timer.periodic(pingEvery, (_) {
      // The Echo answers a ping at once: three without a word is a link
      // that is gone without saying so (Wi-Fi off, plug pulled).
      if (DateTime.now().difference(_heardFrom) > pingEvery * 3) {
        return close();
      }
      _channel.send(EchoMsg.pingRequest);
    });
  }

  final EchoChannel _channel;
  final EchoBrain brain;
  final EchoPublish publish;

  /// After this the Echo is told that the answer comes later: it gives up
  /// on a request by itself after 30 seconds.
  final Duration slowAnswer;
  final Duration pingEvery;
  final EndOfSpeech Function() _endOfSpeech;

  late final StreamSubscription<(int, Uint8List)> _sub;
  late final Timer _ping;
  late DateTime _heardFrom;
  final _closed = Completer<void>();
  final _changes = StreamController<EchoStatus>.broadcast(sync: true);
  EchoStatus _status = const EchoStatus();

  int? _playerKey, _muteKey, _identifyKey;

  EchoStatus get status => _status;
  Stream<EchoStatus> get changes => _changes.stream;

  /// Completes when the link ends, whoever ended it.
  Future<void> get closed => _closed.future;

  void _set(EchoStatus next) {
    _status = next;
    if (!_changes.isClosed) _changes.add(next);
  }

  // ── What the person asks from the card ─────────────────────────────────

  void setVolume(double volume) {
    final key = _playerKey;
    if (key == null) return;
    final m = PbWriter()
      ..fixed32(1, key)
      ..flag(4, true)
      ..float(5, volume.clamp(0, 1).toDouble());
    _channel.send(EchoMsg.mediaPlayerCommand, m.done());
  }

  void setMuted(bool muted) {
    final key = _muteKey;
    if (key == null) return;
    final m = PbWriter()
      ..fixed32(1, key)
      ..flag(2, muted);
    _channel.send(EchoMsg.switchCommand, m.done());
  }

  /// Makes the Echo show which one it is.
  void identify() {
    final key = _identifyKey;
    if (key == null) return;
    _channel.send(EchoMsg.buttonCommand, (PbWriter()..fixed32(1, key)).done());
  }

  void setWakeWords(List<String> ids) {
    if (ids.isEmpty) return;
    final m = PbWriter();
    for (final id in ids.take(_status.maxWakeWords)) {
      m.text(1, id);
    }
    _channel
      ..send(EchoMsg.voiceSetConfig, m.done())
      ..send(EchoMsg.voiceConfigRequest);
  }

  Completer<bool>? _announcing;

  /// Says [text] in the room. True when the Echo played it to the end;
  /// false when it did not (do not disturb, something else playing, no
  /// voice on this computer).
  Future<bool> announce(String text) async {
    while (_announcing != null) {
      await _announcing!.future;
    }
    if (_closed.isCompleted) return false;
    final done = _announcing = Completer<bool>();
    try {
      final wav = await brain.speak(text);
      if (wav == null || _closed.isCompleted) return false;
      final m = PbWriter()
        ..text(1, '${await publish(wav, _channel)}')
        ..text(2, text);
      _channel.send(EchoMsg.voiceAnnounce, m.done());
      final played = done.future.timeout(
        const Duration(minutes: 3),
        onTimeout: () => false,
      );
      return await played;
    } on Object {
      return false;
    } finally {
      _announcing = null;
      if (!done.isCompleted) done.complete(false);
    }
  }

  void _announced(bool played) {
    final waiting = _announcing;
    if (waiting != null && !waiting.isCompleted) waiting.complete(played);
  }

  // ── Messages ───────────────────────────────────────────────────────────

  void _read((int, Uint8List) message) {
    _heardFrom = DateTime.now();
    final (type, body) = message;
    if (type == EchoMsg.voiceAudio) return _audio(readPb(body));
    final fields = readPb(body);
    switch (type) {
      case EchoMsg.pingRequest:
        _channel.send(EchoMsg.pingResponse);
      case EchoMsg.disconnectRequest:
        _channel.send(EchoMsg.disconnectResponse);
        close();
      case EchoMsg.getTimeRequest:
        final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        _channel.send(
          EchoMsg.getTimeResponse,
          (PbWriter()..fixed32(1, now)).done(),
        );
      case EchoMsg.deviceInfoResponse:
        final web = fields.numberOf(10);
        final friendly = fields.textOf(13);
        _set(
          _status.copyWith(
            name: friendly.isEmpty ? fields.textOf(2) : friendly,
            model: fields.textOf(6),
            version: fields.textOf(9),
            webPort: web > 0 && web < 65536 ? web : null,
          ),
        );
      case EchoMsg.listEntitiesMediaPlayer:
        _playerKey ??= fields.numberOf(2);
      case EchoMsg.listEntitiesSwitch when fields.textOf(1) == 'mute':
        _muteKey = fields.numberOf(2);
      case EchoMsg.listEntitiesButton when fields.textOf(1) == 'identify':
        _identifyKey = fields.numberOf(2);
      case EchoMsg.listEntitiesDone:
        final voice = PbWriter()
          ..flag(1, true)
          ..number(2, 4); // the audio over this same link
        _channel
          ..send(EchoMsg.subscribeStates)
          ..send(EchoMsg.subscribeVoiceAssistant, voice.done())
          ..send(EchoMsg.voiceConfigRequest);
      case EchoMsg.mediaPlayerState when fields.numberOf(1) == _playerKey:
        _set(_status.copyWith(volume: fields.field(3)?.float ?? 0));
      case EchoMsg.switchState when fields.numberOf(1) == _muteKey:
        _set(_status.copyWith(muted: fields.flagOf(2)));
      case EchoMsg.voiceConfigResponse:
        _set(
          _status.copyWith(
            wakeWords: [
              for (final w in fields.all(1))
                if (readPb(w.data ?? Uint8List(0)) case final f)
                  (id: f.textOf(1), name: f.textOf(2)),
            ],
            activeWakeWords: [for (final w in fields.all(2)) w.text],
            maxWakeWords: max(1, fields.numberOf(3)),
          ),
        );
      case EchoMsg.voiceAnnounceFinished:
        _announced(fields.flagOf(1));
      case EchoMsg.voiceRequest:
        fields.flagOf(1) ? _startRun() : _stopRun();
    }
  }

  // ── A spoken request ───────────────────────────────────────────────────

  /// The request in progress: what comes back late from an older one is
  /// dropped.
  int _run = 0;
  BytesBuilder? _recording;
  EndOfSpeech? _ear;

  void _event(int step, [Map<String, String> data = const {}]) {
    final m = PbWriter()..number(1, step);
    data.forEach((name, value) {
      m.bytes(
        2,
        (PbWriter()
              ..text(1, name)
              ..text(2, value))
            .done(),
      );
    });
    _channel.send(EchoMsg.voiceEvent, m.done());
  }

  void _phase(EchoPhase phase) => _set(_status.copyWith(phase: phase));

  void _startRun() {
    _run++;
    _recording = BytesBuilder();
    _ear = _endOfSpeech();
    _channel.send(EchoMsg.voiceResponse); // audio on this link, no error
    _event(EchoVoiceStep.runStart);
    _event(EchoVoiceStep.sttStart);
    _phase(EchoPhase.listening);
  }

  /// The person cancelled (the button, «stop»).
  void _stopRun() {
    _run++;
    _recording = null;
    _ear = null;
    _phase(EchoPhase.idle);
  }

  void _audio(List<PbField> fields) {
    final recording = _recording, ear = _ear;
    if (recording == null || ear == null) return;
    final pcm = fields.field(1)?.data;
    var verdict = SpeechVerdict.going;
    if (pcm != null && pcm.isNotEmpty) {
      recording.add(pcm);
      verdict = ear.add(pcm);
    }
    // The Echo can hear the end by itself.
    if (fields.flagOf(2)) {
      verdict = ear.spoke ? SpeechVerdict.ended : SpeechVerdict.silent;
    }
    if (verdict == SpeechVerdict.going) return;
    _recording = null;
    _ear = null;
    final run = _run;
    if (verdict == SpeechVerdict.silent) {
      _nothingSaid();
    } else {
      _event(EchoVoiceStep.vadEnd);
      _phase(EchoPhase.thinking);
      unawaited(_answer(run, recording.takeBytes()));
    }
  }

  void _nothingSaid() {
    _event(EchoVoiceStep.error, {
      'code': 'stt-no-text-recognized',
      'message': 'No text recognized',
    });
    _event(EchoVoiceStep.runEnd);
    _phase(EchoPhase.idle);
  }

  bool _current(int run) => run == _run && !_closed.isCompleted;

  Future<void> _answer(int run, Uint8List pcm) async {
    final deadline = Stopwatch()..start();
    String? heard;
    try {
      heard = await brain.transcribe(pcm).timeout(slowAnswer);
    } on Object {
      if (_current(run)) await _say(run, brain.failed);
      return;
    }
    if (!_current(run)) return;
    if (heard == null || heard.trim().isEmpty) return _nothingSaid();
    _event(EchoVoiceStep.sttEnd, {'text': heard});
    _event(EchoVoiceStep.intentStart);

    final reply = brain
        .answer(heard)
        .then<String?>((t) => t, onError: (Object _) => brain.failed);
    final left = slowAnswer - deadline.elapsed;
    const late = (text: null, late: true);
    final first = await Future.any([
      reply.then((t) => (text: t, late: false)),
      Future<({String? text, bool late})>.delayed(
        left.isNegative ? Duration.zero : left,
        () => late,
      ),
    ]);
    if (!first.late) {
      if (_current(run)) await _say(run, first.text);
      return;
    }
    if (!_current(run)) return;
    await _say(run, brain.stillThinking);
    final text = await reply;
    // Cancelled or asked something else meanwhile: that answer is not
    // wanted any more.
    if (text != null && text.trim().isNotEmpty && _current(run)) {
      await announce(text);
    }
  }

  /// Ends [run] with [text] said in the room, or in silence.
  Future<void> _say(int run, String? text) async {
    final said = text?.trim() ?? '';
    Uri? url;
    if (said.isNotEmpty) {
      try {
        final wav = await brain.speak(said);
        if (wav != null) url = await publish(wav, _channel);
      } on Object {
        url = null;
      }
    }
    if (!_current(run)) return;
    // A question of the assistant's keeps the microphone open for the
    // answer, without the wake word.
    _event(EchoVoiceStep.intentEnd, {
      'conversation_id': 'brainiacplus',
      'continue_conversation': url != null && said.endsWith('?') ? '1' : '0',
    });
    if (url != null) {
      _event(EchoVoiceStep.ttsStart, {'text': said});
      _event(EchoVoiceStep.ttsEnd, {'url': '$url'});
    } else if (said.isNotEmpty) {
      _event(EchoVoiceStep.error, {
        'code': 'tts-failed',
        'message': 'No voice on this computer',
      });
    }
    _event(EchoVoiceStep.runEnd);
    _phase(EchoPhase.idle);
  }

  // ── The end ────────────────────────────────────────────────────────────

  void _end() {
    if (_closed.isCompleted) return;
    _run++;
    _recording = null;
    _ping.cancel();
    _announced(false);
    unawaited(_sub.cancel());
    _closed.complete();
    unawaited(_changes.close());
  }

  void close() {
    _channel.close();
    _end();
  }
}

/// The Echo already has a key that is not ours (Home Assistant's, or an
/// older pairing).
class EchoAlreadyPairedException implements Exception {
  const EchoAlreadyPairedException();
}

/// Gives the Echo at [address] a new key, and returns it with its name.
///
/// The Echo takes a key only over an encrypted link, which before the first
/// key is the one with [kEchoPairingKey]: nobody listening reads it, but
/// somebody who stood in the middle at that very moment could, exactly as
/// with Home Assistant. Afterwards both sides ask for the key.
Future<({Uint8List key, String name, String node, String model})> pairEcho(
  InternetAddress address, {
  int port = kEchoApiPort,
  Uint8List? key,
  Duration timeout = const Duration(seconds: 8),
}) async {
  final random = Random.secure();
  final wanted =
      key ?? Uint8List.fromList(List.generate(32, (_) => random.nextInt(256)));
  EchoChannel channel;
  try {
    // A key typed by the person is one the Echo has already.
    channel = await EchoChannel.open(
      address,
      port: port,
      key: key ?? kEchoPairingKey,
      timeout: timeout,
    );
  } on EchoHandshakeException catch (e) {
    if (e.wrongKey) throw const EchoAlreadyPairedException();
    rethrow;
  }
  try {
    final info = Completer<List<PbField>>(), set = Completer<bool>();
    final sub = channel.messages.listen(
      (m) {
        if (m.$1 == EchoMsg.deviceInfoResponse && !info.isCompleted) {
          info.complete(readPb(m.$2));
        } else if (m.$1 == EchoMsg.setKeyResponse && !set.isCompleted) {
          set.complete(readPb(m.$2).flagOf(1));
        }
      },
      onDone: () {
        const gone = SocketException('the Echo closed the link');
        if (!info.isCompleted) info.completeError(gone);
        if (!set.isCompleted) set.completeError(gone);
      },
    );
    // Awaited one after the other: the second must not fail unheard.
    set.future.ignore();
    channel
      ..send(
        EchoMsg.helloRequest,
        (PbWriter()
              ..text(1, 'BrainiacPlus')
              ..number(2, 1)
              ..number(3, 10))
            .done(),
      )
      ..send(EchoMsg.deviceInfoRequest);
    final fields = await info.future.timeout(timeout);
    if (key == null) {
      channel.send(
        EchoMsg.setKeyRequest,
        (PbWriter()..text(1, base64.encode(wanted))).done(),
      );
      if (!await set.future.timeout(timeout)) {
        throw const EchoHandshakeException('the Echo refused the key');
      }
    }
    unawaited(sub.cancel());
    final friendly = fields.textOf(13);
    return (
      key: wanted,
      name: friendly.isEmpty ? channel.nodeName : friendly,
      node: channel.nodeName,
      model: fields.textOf(6),
    );
  } finally {
    channel.close();
  }
}

/// Takes the app's key off the Echo, so that something else can be paired
/// with it. False when it did not answer.
Future<bool> unpairEcho(
  InternetAddress address, {
  required Uint8List key,
  int port = kEchoApiPort,
  Duration timeout = const Duration(seconds: 5),
}) async {
  EchoChannel? channel;
  try {
    channel = await EchoChannel.open(
      address,
      port: port,
      key: key,
      timeout: timeout,
    );
    channel.send(EchoMsg.setKeyRequest);
    final answer = await channel.messages
        .firstWhere((m) => m.$1 == EchoMsg.setKeyResponse)
        .timeout(timeout);
    return readPb(answer.$2).flagOf(1);
  } on Object {
    return false;
  } finally {
    channel?.close();
  }
}
