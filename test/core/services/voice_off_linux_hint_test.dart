import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/core/services/voice_input_service.dart';
import 'package:brainiac_plus/core/services/voice_output_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a missing piece is said in plain words, with the way out', () {
    for (final os in [HostOs.linux, HostOs.macos, HostOs.windows]) {
      final listening = VoiceTooling(os: os).missingHint;
      expect(listening, contains('registratore del microfono'));
      expect(listening, contains('whisper'));
      expect(listening, contains('Impostazioni → Voce'));
      // Nothing to type, no path to know.
      for (final word in ['brew', 'cmake', '~/', 'pw-record', 'curl']) {
        expect(listening, isNot(contains(word)));
      }
    }
    final speaking = const TtsTooling(os: HostOs.linux).missingHint;
    expect(speaking, contains('piper'));
    expect(speaking, contains('Impostazioni → Voce'));
  });

  test('off Linux speaking names the missing piece of the system', () {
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
    for (final hint in [mac, windows]) {
      expect(hint, isNot(contains('piper')));
    }
  });

  test('the kit is found where the first run puts it, on every system', () {
    VoiceTooling on(HostOs os, String home, Set<String> files) =>
        VoiceInputService(
          os: os,
          home: home,
          isFile: files.contains,
          handyCandidates: const [],
        ).detect();
    final mac = on(HostOs.macos, '/Users/a', {
      '/Users/a/ai/voice/bin/ffmpeg',
      '/Users/a/ai/voice/venv/bin/python',
      '/Users/a/ai/voice/transcribe.py',
      '/Users/a/ai/whisper.cpp/models/ggml-small.bin',
    });
    expect(mac.ready, isTrue);
    expect(mac.script, '/Users/a/ai/voice/transcribe.py');
  });

  test('the Windows microphones are read from ffmpeg, by their id', () {
    const listing = '''
[in#0 @ 000001] "Integrated Camera" (video)
[in#0 @ 000001]   Alternative name "@device_pnp_cam"
[in#0 @ 000001] "Microphone (Realtek Audio)" (audio)
[in#0 @ 000001]   Alternative name "@device_cm_mic"
''';
    final mics = VoiceInputService.parseDshowAudio(listing);
    expect(mics, hasLength(1));
    expect(mics.single.label, 'Microphone (Realtek Audio)');
    final args = VoiceInputService.recorderArgs(
      r'C:\k\ffmpeg.exe',
      r'C:\t\a.wav',
      deviceId: mics.single.id,
    );
    expect(args, containsAllInOrder(['-f', 'dshow', '-i']));
    expect(args.join(' '), contains(mics.single.id));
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
