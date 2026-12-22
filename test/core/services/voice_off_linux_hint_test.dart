import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/core/services/voice_input_service.dart';
import 'package:brainiac_plus/core/services/voice_output_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('on Linux the hints keep naming what to install', () {
    expect(
      const VoiceTooling(os: HostOs.linux).missingHint,
      contains('pw-record'),
    );
    expect(const TtsTooling(os: HostOs.linux).missingHint, contains('piper'));
  });

  test('off Linux the hints carry no Linux instructions', () {
    final listening = const VoiceTooling(os: HostOs.windows).missingHint;
    expect(listening, contains('non è ancora disponibile su'));
    // Speaking uses the voices of the system there: a missing piece is a
    // piece of the system, not something to install.
    final mac = const TtsTooling(
      os: HostOs.macos,
      engine: TtsEngine.macSay,
    ).missingHint;
    expect(mac, contains('say'));
    final windows = const TtsTooling(
      os: HostOs.windows,
      engine: TtsEngine.windowsSapi,
    ).missingHint;
    expect(windows, contains('PowerShell'));
    for (final hint in [listening, mac, windows]) {
      for (final word in ['pw-record', 'pw-play', 'PipeWire', 'piper']) {
        expect(hint, isNot(contains(word)));
      }
    }
  });

  test('on a Mac listening says what to install with Homebrew', () {
    final all = const VoiceTooling(os: HostOs.macos).missingHint;
    expect(all, contains('brew install ffmpeg'));
    expect(all, contains('brew install whisper.cpp'));
    expect(all, contains('ggml-small.bin'));
    expect(all, isNot(contains('pw-record')));
    final onlyModel = const VoiceTooling(
      os: HostOs.macos,
      recorder: '/opt/homebrew/bin/ffmpeg',
      whisper: '/opt/homebrew/bin/whisper-cli',
    ).missingHint;
    expect(onlyModel, isNot(contains('brew install')));
    expect(onlyModel, contains('ggml-small.bin'));
  });

  test('a Mac finds Homebrew\'s ffmpeg and whisper-cli, never Handy', () {
    final present = {
      '/opt/homebrew/bin/ffmpeg',
      '/opt/homebrew/bin/whisper-cli',
      '/Users/a/ai/whisper.cpp/models/ggml-small.bin',
      '/usr/local/bin/handy',
      '/usr/bin/pw-record',
    };
    final t = VoiceInputService(
      os: HostOs.macos,
      home: '/Users/a',
      isFile: present.contains,
    ).detect();
    expect(t.recorder, '/opt/homebrew/bin/ffmpeg');
    expect(t.whisper, '/opt/homebrew/bin/whisper-cli');
    expect(t.handy, isNull);
    expect(t.ready, isTrue);
    expect(t.missingHint, isEmpty);
  });

  test(
    'ffmpeg records the default or the chosen microphone as 16 kHz mono',
    () {
      final def = VoiceInputService.recorderArgs(
        '/opt/homebrew/bin/ffmpeg',
        '/t/a.wav',
      );
      expect(def, containsAllInOrder(['-f', 'avfoundation', '-i', ':default']));
      expect(def, containsAllInOrder(['-ar', '16000', '-ac', '1']));
      expect(def.last, '/t/a.wav');
      final one = VoiceInputService.recorderArgs(
        '/opt/homebrew/bin/ffmpeg',
        '/t/a.wav',
        deviceId: '1',
      );
      expect(one, contains(':1'));
    },
  );

  test('the Mac microphone list is read from ffmpeg\'s device listing', () {
    const stderr = '''
[AVFoundation indev @ 0x13b6047e0] AVFoundation video devices:
[AVFoundation indev @ 0x13b6047e0] [0] FaceTime HD Camera
[AVFoundation indev @ 0x13b6047e0] [1] Capture screen 0
[AVFoundation indev @ 0x13b6047e0] AVFoundation audio devices:
[AVFoundation indev @ 0x13b6047e0] [0] MacBook Pro Microphone
[AVFoundation indev @ 0x13b6047e0] [1] AirPods di Anna
: Input/output error
''';
    final list = VoiceInputService.parseAvfoundationAudio(stderr);
    expect(list.map((s) => s.id), ['0', '1']);
    expect(list.first.label, 'MacBook Pro Microphone');
    expect(list.every((s) => !s.isMonitor), isTrue);
  });

  test('a ready tooling has no hint on any system', () {
    expect(
      const VoiceTooling(
        recorder: '/x/rec',
        handy: '/x/handy',
        os: HostOs.macos,
      ).missingHint,
      isEmpty,
    );
  });
}
