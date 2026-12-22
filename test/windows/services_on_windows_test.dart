// Services on a real Windows machine (the windows-build workflow): the
// system voice (SAPI through PowerShell), the kit of the local services and
// the SEO paths. Skipped elsewhere.
import 'dart:io';

import 'package:brainiac_plus/core/local_services/io/service_kit_machine.dart';
import 'package:brainiac_plus/core/local_services/service_kit.dart';
import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/seo/io/seo_machine.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/services/voice_output_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('services_win'));
  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // Still held for a moment.
    }
  });

  group('on a real Windows machine', () {
    test('the system voice writes a spoken WAV file', () async {
      final voice = VoiceOutputService(home: dir.path, tmpDir: dir.path);
      final tooling = voice.detect();
      expect(tooling.engine, TtsEngine.windowsSapi);
      expect(tooling.ready, isTrue, reason: tooling.missingHint);
      final out = '${dir.path}\\frase.wav';
      expect(await voice.synthesizeTo('Ciao, sono BrainiacPlus.', out), isTrue);
      expect(File(out).lengthSync(), greaterThan(1000));
      expect(File('$out.txt').existsSync(), isFalse);
    });

    test('the system voice gives the WAV a linked Echo can play', () async {
      final voice = VoiceOutputService(home: dir.path, tmpDir: dir.path);
      final wav = await voice.synthesizeWav('Ciao, sono BrainiacPlus.');
      expect(wav, isNotNull);
      expect(String.fromCharCodes(wav!.take(4)), 'RIFF');
      expect(wav.length, greaterThan(10000));
    });

    test('the kit writes the n8n files without chmod', () async {
      final kit = ServiceKitMachine(
        home: dir.path,
        os: HostOs.windows,
        runner: const KillOnTimeoutProcessRunner(),
      );
      final r = await kit.prepare(KitService.n8n);
      expect(r.ok, isTrue, reason: r.message);
      expect(kit.state(KitService.n8n), KitState.ours);
      expect(
        File(kit.composeFile(KitService.n8n)).readAsStringSync(),
        startsWith(kServiceKitHeader),
      );
    });

    test('npx runs through node.exe when Node is installed', () {
      final seo = SeoMachine(
        home: dir.path,
        os: HostOs.windows,
        runner: const KillOnTimeoutProcessRunner(),
      );
      final npx = seo.npxLaunch;
      if (npx == null) return; // No Node on this runner: nothing to check.
      expect(npx.executable.toLowerCase(), endsWith('node.exe'));
      expect(File(npx.prefix.single).existsSync(), isTrue);
    });
  }, skip: !Platform.isWindows ? 'only on Windows' : false);
}
