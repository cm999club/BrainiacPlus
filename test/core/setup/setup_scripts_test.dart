import 'dart:io';

import 'package:brainiac_plus/core/setup/setup_plan.dart';
import 'package:brainiac_plus/core/setup/setup_scripts.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every script is one a shell can read', () async {
    final scripts = {
      '/bin/sh': [
        aptInstallScript(const ['make', 'gcc']),
        ollamaRootScript('echo installa'),
        dockerRootScript('ada'),
        kDs4CtlText,
      ],
      '/bin/bash': [kComfyEntrypointText],
    };
    for (final MapEntry(key: shell, value: texts) in scripts.entries) {
      for (final text in texts) {
        final p = await Process.start(shell, const ['-n', '-s']);
        final err = p.stderr.transform(const SystemEncoding().decoder).join();
        p.stdin.write(text);
        await p.stdin.close();
        expect(await p.exitCode, 0, reason: await err);
      }
    }
  }, skip: Platform.isWindows ? 'no /bin/sh' : false);

  test('the files kept on disk start with the shebang and say who wrote '
      'them', () {
    for (final text in [kComfyEntrypointText, kDs4CtlText]) {
      expect(text, startsWith('#!'));
      expect(text.split('\n')[1], kSetupHeader);
    }
  });

  test('ComfyUI: loopback only, never by itself, the card it was made for', () {
    for (final gpu in [SetupGpu.amd, SetupGpu.nvidia]) {
      final text = comfyComposeText(gpu: gpu, uid: 1000, gid: 1001);
      expect(
        RegExp(
          r'^    ports:\n(      - .*\n)+',
          multiLine: true,
        ).firstMatch(text)![0],
        '    ports:\n      - "127.0.0.1:8188:8188"\n',
      );
      expect(text, contains('    restart: "no"\n'));
      expect(text, contains('    container_name: comfyui\n'));
      expect(text, contains('@sha256:'));
      expect(text, contains('      APP_UID: "1000"\n'));
      expect(text, contains('      APP_GID: "1001"\n'));
      expect(text.contains('\n    devices:\n'), gpu == SetupGpu.amd);
      expect(text.contains('\n    deploy:\n'), gpu == SetupGpu.nvidia);
    }
  });
}
