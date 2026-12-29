// The first run's services on a real Windows machine (the windows-build workflow):
// what it finds there, and the voice kit really installed, speaking and
// understanding, in a throwaway home. Skipped elsewhere.
import 'dart:io';

import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/setup/io/setup_machine.dart';
import 'package:brainiac_plus/core/setup/setup_plan.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/voice_kit_check.dart';

void main() {
  late Directory home;

  setUp(() => home = Directory.systemTemp.createTempSync('setup_windows'));
  tearDown(() {
    try {
      home.deleteSync(recursive: true);
    } on FileSystemException {
      // Still held for a moment.
    }
  });

  group('on a real Windows machine', () {
    test('the plans follow what is there', () async {
      final machine = SetupMachine(home: home.path, asset: (_) async => '');
      final facts = machine.facts(ramBytes: 16 << 30);
      expect(facts.os, HostOs.windows);
      expect(facts.hasApt, isFalse);
      expect(setupPlanFor(SetupService.voice, facts).admin, isFalse);
      expect(
        setupPlanFor(SetupService.ds4, facts).possible,
        isFalse,
        reason: '16 GB are too few, and Windows has no DS4',
      );
      for (final s in SetupService.values) {
        if (s == SetupService.voice) continue;
        // Whatever the answer, asking never fails.
        await machine.presence(s);
      }
    });

    test('the voice kit installs, speaks and understands', () async {
      final machine = SetupMachine(home: home.path, asset: (_) async => '');
      final plan = setupPlanFor(SetupService.voice, machine.facts());
      if (!plan.possible) {
        markTestSkipped('no kit for this processor');
        return;
      }
      await checkVoiceKit(home);
    }, timeout: const Timeout(Duration(minutes: 15)));
  }, skip: Platform.isWindows ? false : 'only on Windows');
}
