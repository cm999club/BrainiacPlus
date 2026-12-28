import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/setup/setup_files.dart';
import 'package:brainiac_plus/core/setup/setup_plan.dart';
import 'package:flutter_test/flutter_test.dart';

const _gib = 1 << 30;

void main() {
  test('a phone is never offered anything', () {
    for (final s in SetupService.values) {
      expect(
        setupPlanFor(s, const SetupFacts(os: HostOs.android)).blocker,
        SetupBlocker.notOnThisSystem,
        reason: s.name,
      );
    }
  });

  test('a brain and the voice can be installed on a bare Linux PC', () {
    const f = SetupFacts(os: HostOs.linux, ramBytes: 8 * _gib, hasApt: true);
    for (final s in kSetupRecommended) {
      final plan = setupPlanFor(s, f);
      expect(plan.possible, isTrue, reason: s.name);
      expect(plan.bytes, greaterThan(0));
      expect(plan.admin, isTrue);
    }
    expect(setupPlanFor(SetupService.voice, f).steps.first, SetupStep.tools);
  });

  test('Ollama\'s first model follows the memory', () {
    String? model(SetupFacts f) => setupPlanFor(SetupService.ollama, f).model;
    expect(
      model(const SetupFacts(os: HostOs.linux, ramBytes: 8 * _gib)),
      'qwen3:4b',
    );
    expect(
      model(
        const SetupFacts(
          os: HostOs.linux,
          ramBytes: 16 * _gib,
          vramBytes: 6 * _gib,
        ),
      ),
      'qwen3.5:4b',
    );
    expect(
      model(
        const SetupFacts(
          os: HostOs.macos,
          arm: true,
          gpu: SetupGpu.apple,
          ramBytes: 16 * _gib,
        ),
      ),
      'qwen3.5:9b',
    );
  });

  test('only Linux with NVIDIA may get the driver from Ollama', () {
    bool driver(HostOs os, SetupGpu gpu) => setupPlanFor(
      SetupService.ollama,
      SetupFacts(os: os, gpu: gpu, hasWinget: true),
    ).nvidiaDriver;
    expect(driver(HostOs.linux, SetupGpu.nvidia), isTrue);
    expect(driver(HostOs.linux, SetupGpu.amd), isFalse);
    expect(driver(HostOs.windows, SetupGpu.nvidia), isFalse);
  });

  test('the voice: Macs with Apple processors, Windows on x86-64', () {
    bool can(HostOs os, bool arm) =>
        setupPlanFor(SetupService.voice, SetupFacts(os: os, arm: arm)).possible;
    expect(can(HostOs.macos, true), isTrue);
    expect(can(HostOs.macos, false), isFalse);
    expect(can(HostOs.windows, false), isTrue);
    expect(can(HostOs.windows, true), isFalse);
    // Every place it is offered has a uv to download.
    expect(uvWheelFor(HostOs.macos, arm: true), isNotNull);
    expect(uvWheelFor(HostOs.windows, arm: false), isNotNull);
    expect(uvWheelFor(HostOs.linux, arm: true), isNotNull);
    expect(uvWheelFor(HostOs.linux, arm: false), isNotNull);
  });

  test('ComfyUI says what is missing instead of failing halfway', () {
    SetupBlocker? why(SetupFacts f) =>
        setupPlanFor(SetupService.comfyui, f).blocker;
    expect(
      why(const SetupFacts(os: HostOs.linux, hasApt: true)),
      SetupBlocker.unsupportedGpu,
    );
    expect(
      why(
        const SetupFacts(os: HostOs.linux, hasApt: true, gpu: SetupGpu.nvidia),
      ),
      SetupBlocker.needsNvidiaDocker,
    );
    expect(
      why(const SetupFacts(os: HostOs.windows)),
      SetupBlocker.needsPackageManager,
    );
    final mac = setupPlanFor(
      SetupService.comfyui,
      const SetupFacts(os: HostOs.macos, arm: true),
    );
    expect(mac.possible, isTrue);
    expect(mac.firstRunByHand, isTrue);
  });

  test('DS4 only where its model fits and its compiler is there', () {
    SetupPlan plan(SetupFacts f) => setupPlanFor(SetupService.ds4, f);
    expect(
      plan(const SetupFacts(os: HostOs.windows)).blocker,
      SetupBlocker.notOnThisSystem,
    );
    expect(
      plan(
        const SetupFacts(os: HostOs.macos, arm: true, ramBytes: 32 * _gib),
      ).blocker,
      SetupBlocker.notEnoughMemory,
    );
    const mac64 = SetupFacts(
      os: HostOs.macos,
      arm: true,
      ramBytes: 64 * _gib,
      hasXcodeTools: true,
    );
    expect(plan(mac64).model, kDs4Qwen4.label);
    expect(plan(mac64).buildTarget, '');
    const strix = SetupFacts(
      os: HostOs.linux,
      gpu: SetupGpu.amd,
      gfx: 'gfx1151',
      ramBytes: 128 * _gib,
      hasMake: true,
    );
    expect(plan(strix).blocker, SetupBlocker.needsGpuToolkit);
  });

  test('Docker is asked for once, and counted once', () {
    const f = SetupFacts(os: HostOs.linux, hasApt: true);
    final both = [
      setupPlanFor(SetupService.searxng, f),
      setupPlanFor(SetupService.n8n, f),
    ];
    for (final p in both) {
      expect(p.steps.first, SetupStep.docker);
      expect(p.admin, isTrue);
    }
    expect(setupTotalBytes(both), 850 * 1000 * 1000);
    final there = setupPlanFor(
      SetupService.n8n,
      const SetupFacts(os: HostOs.linux, hasDocker: true),
    );
    expect(there.admin, isFalse);
    expect(there.steps, isNot(contains(SetupStep.docker)));
  });

  test('every fixed download is https, sized and fingerprinted', () {
    final files = [
      kOllamaLinuxScript,
      kOllamaMacZip,
      kComfyMacZip,
      kWhisperSmall,
      kDs4DeepSeek.file,
      kDs4Qwen4.file,
      for (final l in ['it', 'en', 'es', 'pt', 'zh']) ...[
        piperVoiceFor(l).onnx,
        piperVoiceFor(l).json,
      ],
    ];
    for (final f in files) {
      expect(f.url, startsWith('https://'));
      expect(f.sha256, matches(RegExp(r'^[0-9a-f]{64}$')), reason: f.url);
      expect(f.url, isNot(contains('/main/')), reason: f.url);
    }
  });
}
