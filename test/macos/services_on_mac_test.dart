// Services on a real Mac (the macos-build workflow): the system voice and
// the kit of the local services. Skipped elsewhere.
import 'dart:io';

import 'package:brainiac_plus/core/local_services/io/service_kit_machine.dart';
import 'package:brainiac_plus/core/local_services/service_kit.dart';
import 'package:brainiac_plus/core/platform/homebrew_packages.dart';
import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/services/voice_output_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('services_mac'));
  tearDown(() => dir.deleteSync(recursive: true));

  group('on a real Mac', () {
    test('say is found and writes a spoken AIFF file', () async {
      final voice = VoiceOutputService(home: dir.path, tmpDir: dir.path);
      final tooling = voice.detect();
      expect(tooling.engine, TtsEngine.macSay);
      expect(tooling.ready, isTrue, reason: tooling.missingHint);
      final out = '${dir.path}/frase.aiff';
      expect(await voice.synthesizeTo('Ciao, sono BrainiacPlus.', out), isTrue);
      expect(File(out).lengthSync(), greaterThan(1000));
    });

    test('say writes the WAV a linked Echo can play', () async {
      final voice = VoiceOutputService(home: dir.path, tmpDir: dir.path);
      final wav = await voice.synthesizeWav('Ciao, sono BrainiacPlus.');
      expect(wav, isNotNull);
      expect(String.fromCharCodes(wav!.take(4)), 'RIFF');
      expect(String.fromCharCodes(wav.skip(8).take(4)), 'WAVE');
      expect(wav.length, greaterThan(10000));
    });

    test('the kit writes the SearXNG files, its secret private', () async {
      final kit = ServiceKitMachine(
        home: dir.path,
        os: HostOs.macos,
        runner: const KillOnTimeoutProcessRunner(),
      );
      final r = await kit.prepare(KitService.searxng);
      expect(r.ok, isTrue, reason: r.message);
      expect(kit.state(KitService.searxng), KitState.ours);
      final secret = File(
        '${dir.path}/ai/compose/${kitSecretName(KitService.searxng)}',
      );
      expect(secret.statSync().mode & 0x1ff, 0x180);
    });

    test('Homebrew lists what it installed', () async {
      final brew = HomebrewPackages();
      expect(brew.unavailableReason, isNull);
      final all = await brew.listInstalled();
      final tools = all.where((p) => p.source == kBrewFormulaSource);
      expect(tools, isNotEmpty);
      expect(tools.every((p) => p.version.isNotEmpty), isTrue);
    });
  }, skip: !Platform.isMacOS ? 'only on macOS' : false);
}
