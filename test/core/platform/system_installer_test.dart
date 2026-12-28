import 'dart:async';

import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/platform/package_service.dart';
import 'package:brainiac_plus/core/platform/system_install.dart';
import 'package:brainiac_plus/core/platform/system_installer.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:flutter_test/flutter_test.dart';

class _Runner implements ProcessRunner {
  _Runner([this.answer]);
  final FutureOr<ProcessRunResult> Function(List<String> argv)? answer;
  final calls = <List<String>>[];
  Map<String, String>? lastEnv;

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    final argv = [executable, ...args];
    calls.add(argv);
    lastEnv = environment;
    return await (answer?.call(argv) ?? const ProcessRunResult.ok('done'));
  }
}

void main() {
  const brew = '/opt/homebrew/bin/brew';
  const winget = r'C:\L\Microsoft\WindowsApps\winget.exe';

  SystemInstaller mac(_Runner r, {bool hasBrew = true}) => SystemInstaller(
    os: HostOs.macos,
    runner: r,
    environment: const {},
    isFile: (p) => hasBrew && p == brew,
    apt: (_) async => fail('apt on a Mac'),
  );

  SystemInstaller win(_Runner r, {bool hasWinget = true}) => SystemInstaller(
    os: HostOs.windows,
    runner: r,
    environment: const {'LOCALAPPDATA': r'C:\L'},
    isFile: (p) => hasWinget && p == winget,
    apt: (_) async => fail('apt on Windows'),
  );

  test('macOS: Ollama goes through brew --cask, as the person', () async {
    final r = _Runner();
    final out = await mac(r).install(['ollama']);
    expect(out.ok, isTrue);
    expect(r.calls, [
      [brew, 'install', '--cask', 'ollama-app'],
    ]);
    expect(r.lastEnv, containsPair('NONINTERACTIVE', '1'));
  });

  test(
    'macOS without Homebrew: nothing runs, the reason names brew.sh',
    () async {
      final r = _Runner();
      final out = await mac(r, hasBrew: false).install(['git']);
      expect(out.ok, isFalse);
      expect(out.message, contains('brew.sh'));
      expect(r.calls, isEmpty);
    },
  );

  test('macOS on Intel: brew in /usr/local/bin is found', () {
    final i = SystemInstaller(
      os: HostOs.macos,
      runner: _Runner(),
      environment: const {},
      isFile: (p) => p == '/usr/local/bin/brew',
      apt: (_) async => fail('apt'),
    );
    expect(i.managerFor(InstallVia.brew), '/usr/local/bin/brew');
  });

  test(
    'Windows: one winget run per id, stopping at the first failure',
    () async {
      final r = _Runner(
        (argv) => argv.contains('Kitware.CMake')
            ? const ProcessRunResult.failed('No package found', exitCode: 20)
            : const ProcessRunResult.ok(''),
      );
      final out = await win(r).install(['cmake']);
      expect(out.ok, isFalse);
      expect(out.message, contains('No package found'));
      expect(r.calls, hasLength(1));
      expect(r.calls.single.first, winget);
    },
  );

  test('Windows: Ollama and llama.cpp', () async {
    final r = _Runner();
    expect((await win(r).install(['ollama'])).ok, isTrue);
    expect((await win(r).install(['llamacpp'])).ok, isTrue);
    expect(r.calls.map((c) => c[3]), ['Ollama.Ollama', 'ggml.llamacpp']);
  });

  test('Windows without winget: the reason, and nothing runs', () async {
    final r = _Runner();
    final out = await win(r, hasWinget: false).install(['git']);
    expect(out.ok, isFalse);
    expect(out.message, contains('winget'));
    expect(r.calls, isEmpty);
  });

  test(
    'Linux: apt names go to the package service, nothing else runs',
    () async {
      final r = _Runner();
      List<String>? asked;
      final i = SystemInstaller(
        os: HostOs.linux,
        runner: r,
        environment: const {},
        isFile: (f) => f == '/usr/bin/apt-get',
        apt: (names) async {
          asked = names;
          return const PackageActionResult(ok: true, message: 'ok');
        },
      );
      expect((await i.install(['gh'])).ok, isTrue);
      expect(asked, ['gh']);
      expect(r.calls, isEmpty);
    },
  );

  test('Linux without apt: said before the click, with the names', () {
    final i = SystemInstaller(
      os: HostOs.linux,
      runner: _Runner(),
      environment: const {},
      isFile: (_) => false,
    );
    expect(
      i.unavailableReason(installRecipeFor('ffmpeg', HostOs.linux)!),
      contains('ffmpeg'),
    );
    // The app's own downloads need no package manager.
    expect(
      i.unavailableReason(installRecipeFor('node', HostOs.linux)!),
      isNull,
    );
  });

  test('Ollama on Linux: its installer, only with systemd', () async {
    var asked = 0;
    SystemInstaller linux({required bool systemd}) => SystemInstaller(
      os: HostOs.linux,
      runner: _Runner(),
      environment: const {},
      isFile: (f) => systemd && f == '/usr/bin/systemctl',
      ollama: () async {
        asked++;
        return const PackageActionResult(ok: true, message: 'ok');
      },
    );
    expect((await linux(systemd: false).install(['ollama'])).ok, isFalse);
    expect(asked, 0);
    final i = linux(systemd: true);
    expect(i.recipeFor(['ollama'])!.command, contains('ollama.com/install.sh'));
    expect((await i.install(['ollama'])).ok, isTrue);
    expect(asked, 1);
  });

  test('a tool that is only a page here is never run', () async {
    final r = _Runner();
    final out = await mac(r).install(['git', 'unknown-tool']);
    expect(out.ok, isFalse);
    expect(r.calls, isEmpty);
    final linux = SystemInstaller(
      os: HostOs.linux,
      runner: r,
      environment: const {},
      isFile: (_) => true,
      apt: (_) async => fail('apt'),
    );
    expect((await linux.install(['docker'])).ok, isFalse);
    expect(
      linux.unavailableReason(installRecipeFor('docker', HostOs.linux)!),
      contains('docs.docker.com'),
    );
  });

  test('Docker on a Linux with apt goes through its own install', () async {
    var asked = 0;
    SystemInstaller linux({required bool apt}) => SystemInstaller(
      os: HostOs.linux,
      runner: _Runner(),
      environment: const {},
      isFile: (f) => apt && f == '/usr/bin/apt-get',
      apt: (_) async => fail('apt'),
      docker: () async {
        asked++;
        return const PackageActionResult(ok: true, message: 'ok');
      },
    );
    final recipe = linux(apt: true).recipeFor(['docker'])!;
    expect(recipe.runnable, isTrue);
    expect(recipe.command, contains('usermod -aG docker'));
    expect((await linux(apt: true).install(['docker'])).ok, isTrue);
    expect(asked, 1);
    // Fedora and the others still get the page.
    expect(linux(apt: false).recipeFor(['docker']), isNull);
  });

  test('a recipe of another system is refused with the reason', () {
    final r = _Runner();
    expect(
      mac(r).unavailableReason(const InstallRecipe.winget(['Git.Git'])),
      contains('Windows'),
    );
    expect(
      win(r).unavailableReason(const InstallRecipe.brew(['git'])),
      contains('Mac'),
    );
  });

  test(
    'an installer that never ends is left, with the command to type',
    () async {
      final r = _Runner((_) => throw TimeoutException('slow'));
      final out = await mac(r).install(['docker']);
      expect(out.ok, isFalse);
      expect(out.message, contains('brew install --cask docker-desktop'));
    },
  );

  test('a long failure shows only its last lines', () async {
    final r = _Runner(
      (_) => ProcessRunResult.failed(
        [for (var i = 0; i < 40; i++) 'line $i'].join('\n'),
      ),
    );
    final out = await mac(r).install(['git']);
    expect(out.message, contains('line 39'));
    expect(out.message, isNot(contains('line 10')));
  });
}
