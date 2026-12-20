import 'package:brainiac_plus/core/services/hardware_detection_service.dart';
import 'package:brainiac_plus/core/services/model_suggestions_service.dart';
import 'package:brainiac_plus/features/dashboard/controllers/process_controller.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/mac_engine_section.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('macModelBudget: a 16 GB M1', () {
    final b = macModelBudget(16384);
    expect(b.gpuGB, closeTo(10.67, 0.01));
    expect(b.modelGB, closeTo(8.0, 0.01));
  });

  test('firstModelId reads /v1/models', () {
    expect(
      firstModelId('{"object":"list","data":[{"id":"gemma-3-4b-it"}]}'),
      'gemma-3-4b-it',
    );
    expect(firstModelId('{"data":[]}'), isNull);
    expect(firstModelId('not json'), isNull);
  });

  test('rateFit speaks of unified memory, not VRAM, on a Mac', () {
    final hw = HardwareInfo(
      totalMemoryMB: 16384,
      cpuCores: 8,
      cpuModel: 'Apple M1',
      osName: 'macos',
      osVersion: '15',
      hasGpu: true,
      gpuMemoryMB: 10922,
      unifiedMemory: true,
    );
    final (_, fits) = ModelSuggestionsService.rateFit(5120, hw);
    expect(fits, contains('memoria unificata'));
    expect(fits, isNot(contains('VRAM')));
    final (_, over) = ModelSuggestionsService.rateFit(10500, hw);
    expect(over, contains('memoria unificata'));
  });

  test('the process list uses BSD ps flags on a Mac', () {
    expect(ProcessSort.cpu.commandFor(isMac: true), 'ps aux -r | head -21');
    expect(ProcessSort.memory.commandFor(isMac: true), 'ps aux -m | head -21');
    expect(
      ProcessSort.cpu.commandFor(isMac: false),
      'ps aux --sort=-%cpu | head -21',
    );
  });

  test('llama.cpp is installed with Homebrew on a Mac, winget on Windows', () {
    expect(
      llamaServerCommand(windows: false),
      startsWith('brew install llama.cpp\n'),
    );
    final win = llamaServerCommand(windows: true);
    expect(win, startsWith('winget install llama.cpp\n'));
    expect(win, isNot(contains('brew')));
    expect(win, contains('--port 8080'));
  });

  test('ds4MacPlan: nothing under 64 GB, Qwen Flash Next at 64, DeepSeek '
      'from 96', () {
    expect(ds4MacPlan(16384), isNull);
    expect(ds4MacPlan(32768), isNull);
    expect(ds4MacPlan(65536)!.target, 'qwen38-q2');
    final big = ds4MacPlan(98304)!;
    expect(big.target, 'ds4f-q2');
    expect(big.command, contains('git clone https://github.com/antirez/ds4'));
    expect(big.command, contains('./ds4-server --ctx 32768'));
  });
}
