import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/services/brand_voice_lines.dart';
import 'package:brainiac_plus/core/services/brand_voice_player.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeProcess implements Process {
  final _exit = Completer<int>();
  ProcessSignal? killedWith;

  void finish() {
    if (!_exit.isCompleted) _exit.complete(0);
  }

  @override
  Future<int> get exitCode => _exit.future;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killedWith = signal;
    finish();
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory tmp;
  late File fakePlayer;
  late List<(String, List<String>)> spawned;
  late List<_FakeProcess> procs;
  late List<String> loaded;
  var coreSpeaking = false;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('brand_voice_test');
    fakePlayer = File('${tmp.path}/pw-play')..writeAsStringSync('');
    spawned = [];
    procs = [];
    loaded = [];
    coreSpeaking = false;
  });

  tearDown(() {
    for (final p in procs) {
      p.finish();
    }
    tmp.deleteSync(recursive: true);
  });

  BrandVoicePlayer make({List<String>? players}) => BrandVoicePlayer(
    load: (path) async {
      loaded.add(path);
      return Uint8List.fromList([1, 2, 3]);
    },
    spawn: (exe, args) async {
      spawned.add((exe, args));
      final p = _FakeProcess();
      procs.add(p);
      return p;
    },
    coreSpeaking: () => coreSpeaking,
    tmpDir: tmp.path,
    players: players ?? [fakePlayer.path],
  );

  test('copies the Italian asset to a file and plays it', () async {
    final player = make();
    expect(await player.play(BrandVoiceLine.welcome, language: 'it'), isTrue);
    expect(loaded, ['assets/audio/brand_voice/it/welcome.wav']);
    expect(spawned.single.$1, fakePlayer.path);
    final file = File(spawned.single.$2.single);
    expect(file.path, endsWith('/brainiac_brand_voice/it/welcome.wav'));
    expect(file.readAsBytesSync(), [1, 2, 3]);
    expect(player.isPlaying, isTrue);
  });

  test('reuses the copied file the second time', () async {
    final player = make();
    await player.play(BrandVoiceLine.brain, language: 'it');
    await player.play(BrandVoiceLine.brain, language: 'it');
    expect(loaded, hasLength(1));
    expect(spawned, hasLength(2));
  });

  test('a new phrase cuts the one playing', () async {
    final player = make();
    await player.play(BrandVoiceLine.welcome, language: 'it');
    await player.play(BrandVoiceLine.brain, language: 'it');
    expect(procs.first.killedWith, ProcessSignal.sigterm);
    expect(procs.last.killedWith, isNull);
  });

  test('stop silences the phrase', () async {
    final player = make();
    await player.play(BrandVoiceLine.voice, language: 'it');
    player.stop();
    expect(procs.single.killedWith, ProcessSignal.sigterm);
    expect(player.isPlaying, isFalse);
  });

  test('stays silent in a language without recordings', () async {
    final player = make();
    expect(await player.play(BrandVoiceLine.welcome, language: 'en'), isFalse);
    expect(spawned, isEmpty);
    expect(loaded, isEmpty);
  });

  test('stays silent while the Core is speaking', () async {
    coreSpeaking = true;
    final player = make();
    expect(await player.play(BrandVoiceLine.welcome, language: 'it'), isFalse);
    expect(spawned, isEmpty);
  });

  test('stays silent without a player', () async {
    final player = make(players: const ['/nowhere/pw-play']);
    expect(await player.play(BrandVoiceLine.welcome, language: 'it'), isFalse);
    expect(spawned, isEmpty);
  });

  test('a stop during the copy wins over the phrase', () async {
    final gate = Completer<Uint8List>();
    final player = BrandVoicePlayer(
      load: (_) => gate.future,
      spawn: (exe, args) async {
        spawned.add((exe, args));
        return _FakeProcess();
      },
      tmpDir: tmp.path,
      players: [fakePlayer.path],
    );
    final playing = player.play(BrandVoiceLine.station, language: 'it');
    player.stop();
    gate.complete(Uint8List.fromList([1]));
    expect(await playing, isFalse);
    expect(spawned, isEmpty);
  });

  group('BrandVoiceLine', () {
    test('every phrase has its recording in every language', () {
      for (final language in BrandVoiceLine.languages) {
        for (final line in BrandVoiceLine.values) {
          final f = File(line.assetPath(language));
          expect(f.existsSync(), isTrue, reason: f.path);
          // A RIFF/WAVE header: aplay, the last fallback, reads only WAV.
          final head = f.openSync()..setPositionSync(0);
          final bytes = head.readSync(12);
          head.closeSync();
          expect(String.fromCharCodes(bytes.sublist(0, 4)), 'RIFF');
          expect(String.fromCharCodes(bytes.sublist(8, 12)), 'WAVE');
        }
      }
    });

    test('the recording folders are in the bundle', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      for (final language in BrandVoiceLine.languages) {
        expect(pubspec, contains('- assets/audio/brand_voice/$language/'));
      }
    });

    test('one phrase per wizard step but services and GitHub, then none', () {
      expect(
        [for (var i = 0; i < 8; i++) BrandVoiceLine.forWizardStep(i)],
        [
          BrandVoiceLine.welcome,
          null,
          BrandVoiceLine.brain,
          BrandVoiceLine.voice,
          BrandVoiceLine.phone,
          null,
          BrandVoiceLine.station,
          null,
        ],
      );
    });
  });
}
