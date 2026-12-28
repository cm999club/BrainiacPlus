// The voice kit of the first run on a real machine: installs it through
// SetupMachine into a throwaway home, says a sentence and hears it back.
// Used by test/macos, test/windows and, on Linux, by test/live.
import 'dart:io';

import 'package:brainiac_plus/core/setup/io/setup_machine.dart';
import 'package:brainiac_plus/core/setup/io/setup_process.dart';
import 'package:brainiac_plus/core/setup/setup_files.dart';
import 'package:brainiac_plus/core/setup/setup_plan.dart';
import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/services/voice_input_service.dart';
import 'package:brainiac_plus/core/services/voice_output_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// The smallest model that still understands Italian: the kit's own is
/// 488 MB, too much for a check that runs at every pull request.
const _tiny = SetupFile(
  'https://huggingface.co/ggerganov/whisper.cpp/resolve/'
  '5359861c739e955e79d9a303bcbc70fb988958b1/ggml-tiny.bin',
  bytes: 77691713,
);

Future<void> checkVoiceKit(Directory home, {bool fullModel = false}) async {
  final os = hostOsFrom(Platform.operatingSystem);
  final machine = SetupMachine(
    home: home.path,
    asset: (name) => File('assets/setup/$name').readAsString(),
    fetch: (file, path, {onProgress, cancel}) => fetchSetupFile(
      file == kWhisperSmall && !fullModel ? _tiny : file,
      path,
      onProgress: onProgress,
      cancel: cancel,
    ),
  );
  final facts = SetupFacts(os: os, arm: machine.arm, hasRecorder: true);
  final plan = setupPlanFor(SetupService.voice, facts);
  expect(plan.possible, isTrue, reason: '${plan.blocker}');
  final steps = <SetupStep>[];
  await machine.install(
    plan,
    facts: facts,
    cancel: SetupCancel(),
    report: (step, [fraction]) {
      if (steps.isEmpty || steps.last != step) steps.add(step);
      if (fraction != null) expect(fraction, inInclusiveRange(0, 1));
    },
  );
  expect(steps, [SetupStep.download, SetupStep.install, SetupStep.model]);

  final ear = VoiceInputService(
    home: home.path,
    tmpDir: home.path,
    handyCandidates: const [],
  );
  final heard = ear.detect();
  expect(heard.whisper, isNotNull);
  expect(heard.model, isNotNull);
  if (os != HostOs.linux) expect(heard.ready, isTrue);

  final voice = VoiceOutputService(home: home.path, tmpDir: home.path);
  final wav = '${home.path}${Platform.pathSeparator}frase.wav';
  // GitHub's Windows machines only have English voices.
  final (words, language, expected) = os == HostOs.windows
      ? ('Good morning, the weather is very nice today.', 'en', 'weather')
      : ('Buongiorno, oggi il tempo è molto bello.', 'it', 'tempo');
  if (os == HostOs.linux) {
    final tooling = voice.detect();
    expect(tooling.piper, startsWith(home.path));
    final p = await Process.start(tooling.piper!, [
      '-m',
      tooling.voice!,
      '-f',
      wav,
    ]);
    p.stdin.writeln(words);
    await p.stdin.close();
    expect(await p.exitCode, 0);
  } else {
    expect(await voice.synthesizeTo(words, wav), isTrue);
  }
  final text = await ear.transcribeFile(wav, language: language);
  expect(
    text?.toLowerCase(),
    contains(expected),
    reason: 'ha capito: $text, errore: ${ear.lastFailure}',
  );

  // Once more with everything in place: nothing is downloaded again.
  await machine.install(
    plan,
    facts: facts,
    cancel: SetupCancel(),
    report: (_, [_]) {},
  );
}
