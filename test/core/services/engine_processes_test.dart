import 'dart:io';

import 'package:brainiac_plus/core/services/engine_processes.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('EngineProcesses', () {
    EngineProcesses of(List<String> targets) =>
        EngineProcesses(home: '/home/t', exeTargets: () async => targets);
    test(
      'DS4 is alive while a ds4-server runs, wherever its build lives, also when replaced on disk',
      () async {
        expect(
          await of([
            '/usr/bin/bash',
            '/home/t/ai/ds4/ds4-server (deleted)',
          ]).alive(),
          {LocalAiBackend.ds4},
        );
        expect(await of(['/home/t/ai/ds4-next/ds4-server']).alive(), {
          LocalAiBackend.ds4,
        });
      },
    );
    test(
      'Qwen is alive while a llama-server of a ROCm runtime of Rizzo Flow runs, whatever its version',
      () async {
        expect(
          await of([
            '/home/t/ai/rizzo-flow/runtimes/llama-b11081-linux-x64-rocm/build/bin/llama-server',
          ]).alive(),
          {LocalAiBackend.llamacpp},
        );
        expect(
          await of([
            '/home/t/ai/rizzo-flow/runtimes/llama-b11500-linux-x64-rocm/bin/llama-server',
          ]).alive(),
          {LocalAiBackend.llamacpp},
        );
      },
    );
    test('Qwen is alive while an official llama.cpp release runs', () async {
      expect(await of(['/home/t/ai/llama.cpp/b13046/llama-server']).alive(), {
        LocalAiBackend.llamacpp,
      });
      expect(await of(['/opt/llama.cpp/b13046/llama-server']).alive(), isEmpty);
    });
    test('a scan that fails says nothing is alive', () async {
      final failing = EngineProcesses(
        home: '/home/t',
        exeTargets: () async => throw const FileSystemException('/proc'),
      );
      expect(await failing.alive(), isEmpty);
    });
    test('without a home given, Qwen is looked for under \$HOME', () async {
      final home = Platform.environment['HOME'] ?? '';
      final processes = EngineProcesses(
        exeTargets: () async => [
          '$home/ai/rizzo-flow/runtimes/llama-b11081-linux-x64-rocm/build/bin/llama-server',
        ],
      );
      expect(await processes.alive(), {LocalAiBackend.llamacpp});
    });
    test(
      'Rizzo Flow\'s own server, Ollama and Personalizzato are never ours',
      () async {
        expect(
          await of([
            '/home/t/ai/rizzo-flow/runtimes/llama-b11081-linux-x64-vulkan/build/bin/llama-server',
            '/usr/local/bin/ollama',
          ]).alive(),
          isEmpty,
        );
      },
    );
  });
}
