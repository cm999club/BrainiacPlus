import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'brand_voice_lines.dart';
import 'voice_input_service.dart' show ProcessSpawner;
import 'voice_output_service.dart';

/// Reads an asset's bytes. In the app it is `rootBundle.load`; injected so
/// this file stays free of Flutter and the tests need no bundle.
typedef BrandAssetLoader = Future<Uint8List> Function(String assetPath);

/// Plays Bram's recorded phrases ([BrandVoiceLine]) with the same player the
/// Core's voice uses (`pw-play`, `paplay` or `aplay`): no new dependency, and
/// nothing leaves the computer. One phrase at a time — a new one cuts the
/// previous — and silence while the Core is speaking: two voices at once
/// would be noise.
class BrandVoicePlayer {
  final ProcessSpawner _spawn;
  final BrandAssetLoader _load;
  final bool Function() _coreSpeaking;
  final String tmpDir;
  final List<String> players;

  BrandVoicePlayer({
    required BrandAssetLoader load,
    ProcessSpawner? spawn,
    bool Function()? coreSpeaking,
    String? tmpDir,
    List<String>? players,
  }) : _load = load,
       _spawn = spawn ?? Process.start,
       _coreSpeaking = coreSpeaking ?? (() => false),
       tmpDir = tmpDir ?? Directory.systemTemp.path,
       players = players ?? VoiceOutputService.playerCandidates;

  Process? _player;

  /// Bumped by every [play] and [stop]: a phrase whose generation is stale
  /// never reaches the speakers (same rule as the Core's voice).
  int _generation = 0;

  bool get isPlaying => _player != null;

  String? _findPlayer() {
    for (final p in players) {
      if (File(p).existsSync()) return p;
    }
    return null;
  }

  /// Plays [line] in [language]. False when there is no recording for that
  /// language, no player, the Core is talking, or a newer call won. Never
  /// throws.
  Future<bool> play(BrandVoiceLine line, {required String language}) async {
    final mine = ++_generation;
    _kill();
    if (!BrandVoiceLine.languages.contains(language)) return false;
    if (_coreSpeaking()) return false;
    final player = _findPlayer();
    if (player == null) return false;
    try {
      final file = await _materialize(line, language);
      if (mine != _generation || _coreSpeaking()) return false;
      final proc = await _spawn(player, [file.path]);
      if (mine != _generation) {
        proc.kill(ProcessSignal.sigterm);
        unawaited(proc.exitCode.catchError((_) => -1));
        return false;
      }
      _player = proc;
      unawaited(
        proc.exitCode.catchError((_) => -1).whenComplete(() {
          if (_player == proc) _player = null;
        }),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  /// The players read files, not bundles: each phrase is copied once into a
  /// private temp folder and reused.
  Future<File> _materialize(BrandVoiceLine line, String language) async {
    final dir = Directory('$tmpDir/brainiac_brand_voice/$language');
    final file = File('${dir.path}/${line.key}.wav');
    if (file.existsSync() && file.lengthSync() > 0) return file;
    final bytes = await _load(line.assetPath(language));
    dir.createSync(recursive: true);
    final part = File('${file.path}.part-$pid');
    await part.writeAsBytes(bytes, flush: true);
    await part.rename(file.path);
    return file;
  }

  /// Silences the phrase now playing, if any.
  void stop() {
    _generation++;
    _kill();
  }

  void _kill() {
    final p = _player;
    _player = null;
    if (p != null) {
      p.kill(ProcessSignal.sigterm);
      unawaited(p.exitCode.catchError((_) => -1));
    }
  }
}
