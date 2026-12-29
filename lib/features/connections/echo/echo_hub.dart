import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/echo/echo_link.dart';
import '../../../core/echo/echo_noise.dart';
import '../../../core/echo/echo_store.dart';
import '../../../core/echo/io/echo_discovery.dart';
import '../../../core/echo/io/echo_reply_server.dart';
import '../../../core/platform/user_home.dart';
import '../../../core/services/ambient_listening.dart' show wavFromPcm16;
import '../../ai_assistant/controllers/ambient_listening_provider.dart';
import '../../ai_assistant/controllers/voice_capture_controller.dart'
    show voiceInputServiceProvider;
import '../../ai_assistant/widgets/chat/ai_chat_panel.dart'
    show voiceOutputServiceProvider;
import '../../settings/providers/extended_settings_provider.dart';

/// How the link with an Echo is going.
enum EchoLinkState { connecting, online, offline, wrongKey }

/// A linked Echo as the card shows it.
class EchoEntry {
  const EchoEntry(
    this.device, {
    this.link = EchoLinkState.connecting,
    this.status = const EchoStatus(),
  });

  final EchoDevice device;
  final EchoLinkState link;
  final EchoStatus status;

  bool get online => link == EchoLinkState.online;
}

/// The home where the linked Echos are kept. A seam for the tests.
final echoHomeProvider = Provider<String>((ref) => userHomeDir() ?? '');

/// How the Echos of the network are looked for. A seam for the tests.
final echoFinderProvider = Provider<Future<List<FoundEcho>> Function()>(
  (ref) => findEchos,
);

/// What the app does with a request spoken to an Echo.
final echoBrainProvider = Provider<EchoBrain>(EchoVoiceBrain.new);

/// The linked Echos, each with its own connection for as long as the app is
/// open. Without any, nothing is opened.
final echoHubProvider = StateNotifierProvider<EchoHub, List<EchoEntry>>((ref) {
  final home = ref.watch(echoHomeProvider);
  return EchoHub(
    store: home.isEmpty ? null : EchoStore(home),
    brain: ref.watch(echoBrainProvider),
    find: ref.watch(echoFinderProvider),
  );
});

/// Keeps the hub alive without rebuilding who watches it (the dashboard).
final echoHubSyncProvider = Provider<void>((ref) {
  ref.listen(echoHubProvider, (_, _) {});
});

/// The voice path of the computer, for a request that comes from an Echo:
/// the same local transcription, chat and voice.
class EchoVoiceBrain implements EchoBrain {
  EchoVoiceBrain(this._ref);

  final Ref _ref;

  @override
  Future<String?> transcribe(Uint8List pcm) async {
    final voice = _ref.read(voiceInputServiceProvider);
    if (voice.detect().engine.isEmpty) {
      throw StateError('no speech recognition on this computer');
    }
    final dir = await Directory.systemTemp.createTemp('brainiac_echo_');
    try {
      final wav = File('${dir.path}${Platform.pathSeparator}request.wav');
      await wav.writeAsBytes(wavFromPcm16(pcm), flush: true);
      final text = await voice.transcribeFile(
        wav.path,
        language: _ref.read(extendedSettingsProvider).voiceInputLanguage,
      );
      if (text == null && voice.lastFailure != null) {
        throw StateError(voice.lastFailure!);
      }
      return text;
    } finally {
      try {
        await dir.delete(recursive: true);
      } on FileSystemException {
        // Still held for a moment (Windows): the system clears its folder.
      }
    }
  }

  @override
  Future<String?> answer(String request) =>
      _ref.read(ambientListeningProvider.notifier).answerFromRoom(request);

  @override
  Future<Uint8List?> speak(String text) =>
      _ref.read(voiceOutputServiceProvider).synthesizeWav(text);

  @override
  String get stillThinking => 'Ci sto pensando: te lo dico tra poco.';

  @override
  String get failed => 'Non ci riesco: guarda BrainiacPlus sul computer.';
}

class EchoHub extends StateNotifier<List<EchoEntry>> {
  EchoHub({
    required EchoStore? store,
    required EchoBrain brain,
    required Future<List<FoundEcho>> Function() find,
    EchoReplyServer? replies,
    this.firstRetry = const Duration(seconds: 2),
  }) : _store = store,
       _brain = brain,
       _find = find,
       _replies = replies ?? EchoReplyServer(),
       super([
         for (final d in store?.read() ?? const <EchoDevice>[]) EchoEntry(d),
       ]) {
    for (final e in state) {
      unawaited(_keep(e.device.id));
    }
  }

  final EchoStore? _store;
  final EchoBrain _brain;
  final Future<List<FoundEcho>> Function() _find;
  final EchoReplyServer _replies;

  /// Doubled at every attempt that fails, up to a minute.
  final Duration firstRetry;

  final _links = <String, EchoLink>{};
  final _waits = <String, ({Timer timer, Completer<void> done})>{};

  EchoEntry? _entry(String id) =>
      mounted ? state.where((e) => e.device.id == id).firstOrNull : null;

  void _update(String id, EchoEntry Function(EchoEntry e) change) {
    if (!mounted) return;
    state = [for (final e in state) e.device.id == id ? change(e) : e];
  }

  void _show(String id, EchoLinkState link, [EchoStatus? status]) => _update(
    id,
    (e) =>
        EchoEntry(e.device, link: link, status: status ?? const EchoStatus()),
  );

  Future<void> _save() async =>
      _store?.write([for (final e in state) e.device]);

  // ── The connection ─────────────────────────────────────────────────────

  /// Holds the link of the Echo [id] until it is forgotten.
  Future<void> _keep(String id) async {
    var failures = 0;
    while (true) {
      final device = _entry(id)?.device;
      if (device == null) return;
      try {
        final channel = await EchoChannel.open(
          await resolveEchoHost(device.host),
          port: device.port,
          key: device.key,
        );
        if (_entry(id) == null) return channel.close();
        final link = _links[id] = EchoLink(
          channel,
          brain: _brain,
          publish: (wav, c) => _replies.publish(
            wav,
            local: c.localAddress,
            reader: c.remoteAddress,
          ),
        );
        failures = 0;
        _show(id, EchoLinkState.online, link.status);
        final sub = link.changes.listen(
          (s) => _show(id, EchoLinkState.online, s),
        );
        await link.closed;
        await sub.cancel();
        _links.remove(id);
        _show(id, EchoLinkState.offline);
      } on Object catch (e) {
        failures++;
        _show(
          id,
          e is EchoHandshakeException && e.wrongKey
              ? EchoLinkState.wrongKey
              : EchoLinkState.offline,
        );
        // The router may have given it another address. Every few attempts
        // it is asked for by name; the key says whether it is really it.
        if (failures % 4 == 3) await _findAgain(id);
      }
      if (_entry(id) == null) return;
      final wait = firstRetry * (1 << failures.clamp(0, 5));
      await _wait(id, wait > _longest ? _longest : wait);
    }
  }

  static const _longest = Duration(minutes: 1);

  Future<void> _wait(String id, Duration time) {
    final done = Completer<void>();
    final timer = Timer(time, () {
      _waits.remove(id);
      done.complete();
    });
    _waits[id] = (timer: timer, done: done);
    return done.future;
  }

  /// Tries now instead of waiting.
  void retry(String id) {
    final wait = _waits.remove(id);
    if (wait == null) return;
    wait.timer.cancel();
    _show(id, EchoLinkState.connecting);
    wait.done.complete();
  }

  Future<void> _findAgain(String id) async {
    final device = _entry(id)?.device;
    if (device == null || device.node.isEmpty) return;
    final List<FoundEcho> found;
    try {
      found = await _find();
    } on Object {
      return;
    }
    for (final f in found) {
      if (f.node != device.node) continue;
      if (f.host == device.host && f.port == device.port) return;
      _update(
        id,
        (e) => EchoEntry(
          e.device.copyWith(host: f.host, port: f.port),
          link: e.link,
          status: e.status,
        ),
      );
      try {
        await _save();
      } on Object {
        // Found again at the next start, then.
      }
      return;
    }
  }

  // ── What the card asks ─────────────────────────────────────────────────

  /// Links the Echo at [host]. [key] only for one that has a key already.
  /// Throws what [pairEcho] and [resolveEchoHost] throw.
  Future<void> add(
    String host, {
    int port = kEchoApiPort,
    Uint8List? key,
  }) async {
    final paired = await pairEcho(
      await resolveEchoHost(host),
      port: port,
      key: key,
    );
    final device = EchoDevice(
      name: paired.name,
      host: host.trim(),
      port: port,
      key: paired.key,
      model: paired.model,
      node: paired.node,
    );
    if (!mounted || _entry(device.id) != null) return;
    // Saved before anything else: an Echo with a key nobody kept can only
    // be reset.
    state = [...state, EchoEntry(device)];
    try {
      await _save();
    } on Object {
      state = [
        for (final e in state)
          if (e.device.id != device.id) e,
      ];
      if (key == null) {
        await unpairEcho(
          await resolveEchoHost(host),
          port: port,
          key: paired.key,
        );
      }
      rethrow;
    }
    unawaited(_keep(device.id));
  }

  Future<void> rename(String id, String name) async {
    if (name.trim().isEmpty) return;
    _update(
      id,
      (e) => EchoEntry(
        e.device.copyWith(name: name.trim()),
        link: e.link,
        status: e.status,
      ),
    );
    await _save();
  }

  /// Takes the key off the Echo and forgets it. False when the Echo did not
  /// answer: it still has the key, and only its own reset takes it off.
  Future<bool> forget(String id) async {
    final device = _entry(id)?.device;
    if (device == null) return true;
    state = [
      for (final e in state)
        if (e.device.id != id) e,
    ];
    _links.remove(id)?.close();
    _endWait(id);
    await _save();
    try {
      return await unpairEcho(
        await resolveEchoHost(device.host),
        port: device.port,
        key: device.key,
      );
    } on Object {
      return false;
    }
  }

  void setVolume(String id, double volume) => _links[id]?.setVolume(volume);
  void setMuted(String id, bool muted) => _links[id]?.setMuted(muted);
  void identify(String id) => _links[id]?.identify();
  void setWakeWords(String id, List<String> words) =>
      _links[id]?.setWakeWords(words);

  /// Says [text] on every Echo in reach, or only on [to]; how many said it.
  Future<int> announce(String text, {String? to}) async {
    final said = await Future.wait([
      for (final MapEntry(key: id, value: link) in _links.entries.toList())
        if (to == null || to == id) link.announce(text),
    ]);
    return said.where((ok) => ok).length;
  }

  void _endWait(String id) {
    final wait = _waits.remove(id);
    wait?.timer.cancel();
    wait?.done.complete();
  }

  @override
  void dispose() {
    for (final link in _links.values.toList()) {
      link.close();
    }
    final waiting = _waits.keys.toList();
    super.dispose();
    waiting.forEach(_endWait);
    _replies.close();
  }
}
