import 'dart:io';

import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/setup/io/setup_machine.dart';
import 'package:brainiac_plus/core/setup/io/setup_process.dart';
import 'package:brainiac_plus/core/setup/setup_files.dart';
import 'package:brainiac_plus/core/setup/setup_plan.dart';
import 'package:brainiac_plus/core/setup/setup_scripts.dart';
import 'package:flutter_test/flutter_test.dart';

/// SetupMachine on a throwaway home, with every program and address faked:
/// what it runs, with which arguments, and what it leaves on the disk.
class _Bench {
  _Bench({this.os = HostOs.linux, this.arm = false}) {
    home = Directory.systemTemp.createTempSync('setup_machine');
    addTearDown(() => home.deleteSync(recursive: true));
  }

  final HostOs os;
  final bool arm;
  late final Directory home;
  final ran = <String>[];
  final stdins = <String>[];
  final fetched = <String>[];

  /// System files that exist here.
  final files = <String>{'/usr/bin/pkexec'};

  /// What answers on the loopback.
  final answers = <String, String>{};

  /// The exit and the words of a program, by what its line contains.
  ({int exitCode, String tail}) Function(String line)? reply;

  late final machine = SetupMachine(
    home: home.path,
    os: os,
    arm: arm,
    environment: const {'PATH': '/usr/bin'},
    asset: (name) async => 'contenuto di $name',
    pause: Duration.zero,
    isFile: (f) =>
        files.contains(f) || (f.startsWith(home.path) && File(f).existsSync()),
    get: (url) async => answers['$url'],
    fetch: (file, path, {onProgress, cancel}) async {
      fetched.add(file.url);
      File(path)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('scaricato');
      onProgress?.call(file.bytes, file.bytes);
    },
    run:
        (
          executable,
          args, {
          stdin,
          environment,
          workingDirectory,
          onLine,
          cancel,
          timeout,
        }) async {
          cancel?.check();
          final line = [executable, ...args].join(' ');
          ran.add(line);
          if (stdin != null) stdins.add(stdin);
          return reply?.call(line) ?? (exitCode: 0, tail: '');
        },
  );

  final steps = <SetupStep>[];

  Future<SetupNote?> install(SetupService s, SetupFacts facts) =>
      machine.install(
        setupPlanFor(s, facts),
        facts: facts,
        cancel: SetupCancel(),
        report: (step, [_]) {
          if (steps.isEmpty || steps.last != step) steps.add(step);
        },
      );
}

const _ollama = 'http://127.0.0.1:11434/api/version';
const _tags = 'http://127.0.0.1:11434/api/tags';
const _comfy = 'http://127.0.0.1:8188/system_stats';
const _amd = SetupFacts(
  os: HostOs.linux,
  gpu: SetupGpu.amd,
  gfx: 'gfx1201',
  hasApt: true,
  hasDocker: true,
);

Matcher _failsWith(String words) => throwsA(
  isA<SetupFailure>().having((e) => e.message, 'message', contains(words)),
);

void main() {
  group('where a service stands', () {
    test('Ollama without a model is not ready', () async {
      final b = _Bench();
      expect(
        await b.machine.presence(SetupService.ollama),
        SetupPresence.absent,
      );
      b.answers[_ollama] = '{"version":"0.40.26"}';
      b.answers[_tags] = '{"models":[]}';
      expect(await b.machine.presence(SetupService.ollama), SetupPresence.off);
      b.answers[_tags] = '{"models":[{"name":"qwen3:4b"}]}';
      expect(
        await b.machine.presence(SetupService.ollama),
        SetupPresence.ready,
      );
    });

    test('a prepared ComfyUI that does not answer is off', () async {
      final b = _Bench();
      b.files.add(b.machine.comfyComposeFile);
      expect(await b.machine.presence(SetupService.comfyui), SetupPresence.off);
    });
  });

  group('Ollama on Linux', () {
    test('its script goes to root on stdin, never as an argument', () async {
      final b = _Bench();
      b.reply = (line) {
        b.answers[_ollama] = '{}';
        return (exitCode: 0, tail: '');
      };
      await b.install(SetupService.ollama, _amd);
      expect(b.fetched, [kOllamaLinuxScript.url]);
      expect(b.ran, ['/usr/bin/pkexec /bin/sh -s']);
      expect(b.stdins.single, contains('scaricato'));
      expect(b.stdins.single, contains('OLLAMA_VERSION=$kSetupOllamaVersion'));
    });

    test('closing the password dialog is «no», not an error', () async {
      final b = _Bench()..reply = (_) => (exitCode: 126, tail: '');
      await expectLater(
        b.install(SetupService.ollama, _amd),
        throwsA(isA<SetupCancelled>()),
      );
    });

    test('a failure carries the installer\'s last words', () async {
      final b = _Bench()
        ..reply = (_) => (exitCode: 1, tail: 'ERROR: disco pieno');
      await expectLater(
        b.install(SetupService.ollama, _amd),
        _failsWith('ERROR: disco pieno'),
      );
    });

    test('already answering: nothing is run', () async {
      final b = _Bench()..answers[_ollama] = '{}';
      await b.install(SetupService.ollama, _amd);
      expect(b.ran, isEmpty);
    });
  });

  group('ComfyUI on Linux', () {
    ({int exitCode, String tail}) docker(String line) => (
      exitCode: 0,
      tail: line.startsWith('/usr/bin/id') ? '1000' : 'running',
    );

    test('writes its two files, then starts them', () async {
      final b = _Bench()..files.add('/usr/bin/docker');
      b.reply = (line) {
        if (line.contains(' up -d')) b.answers[_comfy] = '{}';
        return docker(line);
      };
      expect(await b.install(SetupService.comfyui, _amd), isNull);
      final compose = File(b.machine.comfyComposeFile).readAsStringSync();
      expect(compose, startsWith(kSetupHeader));
      final script = File('${b.home.path}/ai/scripts/comfyui_entrypoint.sh');
      expect(script.readAsStringSync(), kComfyEntrypointText);
      expect(b.ran.where((l) => l.contains('pkexec')), isEmpty);
    });

    test('a ComfyUI the person prepared is left alone', () async {
      final b = _Bench()..files.add('/usr/bin/docker');
      b.reply = docker;
      final mine = File(b.machine.comfyComposeFile)
        ..createSync(recursive: true)
        ..writeAsStringSync('services: {}\n');
      await expectLater(
        b.install(SetupService.comfyui, _amd),
        _failsWith('preparato da te'),
      );
      expect(mine.readAsStringSync(), 'services: {}\n');
      expect(b.ran.where((l) => l.contains(' up ')), isEmpty);
    });

    test(
      'Docker just installed: the files are ready, the login is left',
      () async {
        final b = _Bench();
        b.reply = (line) {
          if (line.contains('pkexec')) b.files.add('/usr/bin/docker');
          if (line == '/usr/bin/id -un') return (exitCode: 0, tail: 'ada');
          if (line == '/usr/bin/id -nG ada') {
            return (exitCode: 0, tail: 'ada sudo');
          }
          if (line.contains('docker version')) {
            return (exitCode: 1, tail: 'permission denied');
          }
          return docker(line);
        };
        expect(
          await b.install(SetupService.comfyui, _amd),
          SetupNote.dockerLogin,
        );
        expect(b.stdins.single, contains("usermod -aG docker 'ada'"));
        expect(File(b.machine.comfyComposeFile).existsSync(), isTrue);
      },
    );

    test('a user name that is not one never reaches root', () async {
      final b = _Bench()..reply = (_) => (exitCode: 0, tail: "x'; rm -rf / #");
      await expectLater(
        b.install(SetupService.comfyui, _amd),
        _failsWith('nome del tuo utente'),
      );
      expect(b.stdins, isEmpty);
    });

    test('a container that stops says so at once', () async {
      final b = _Bench()..files.add('/usr/bin/docker');
      b.reply = (line) => line.contains('inspect')
          ? (exitCode: 0, tail: 'exited')
          : line.contains('logs')
          ? (exitCode: 0, tail: 'niente rete')
          : docker(line);
      await expectLater(
        b.install(SetupService.comfyui, _amd),
        _failsWith('niente rete'),
      );
    });
  });

  test('a folder that is a link is refused', () async {
    final b = _Bench()..files.add('/usr/bin/docker');
    b.reply = (_) => (exitCode: 0, tail: '1000');
    final elsewhere = Directory('${b.home.path}/altrove')..createSync();
    Link('${b.home.path}/ai').createSync(elsewhere.path);
    await expectLater(
      b.install(SetupService.comfyui, _amd),
      _failsWith('è un link'),
    );
    expect(elsewhere.listSync(), isEmpty);
  }, skip: Platform.isWindows ? 'links need a privilege' : false);

  test('Comfy Desktop on a Mac: opened, and its port is left to say', () async {
    final b = _Bench(os: HostOs.macos, arm: true);
    b.files.add('/Applications/Comfy Desktop.app/Contents/Info.plist');
    expect(
      await b.install(
        SetupService.comfyui,
        const SetupFacts(os: HostOs.macos, arm: true),
      ),
      SetupNote.comfyDesktop,
    );
    expect(b.ran, ['/usr/bin/open /Applications/Comfy Desktop.app']);
  });

  test('DS4 on a Mac: source, build, model, its control script', () async {
    final b = _Bench(os: HostOs.macos, arm: true);
    const facts = SetupFacts(
      os: HostOs.macos,
      arm: true,
      ramBytes: 64 << 30,
      hasXcodeTools: true,
    );
    b.reply = (line) {
      if (line.contains('make -C')) {
        File('${b.machine.ds4Dir}/ds4-server')
          ..createSync(recursive: true)
          ..writeAsStringSync('');
      }
      return (exitCode: 0, tail: '');
    };
    await b.install(SetupService.ds4, facts);
    expect(b.steps, setupPlanFor(SetupService.ds4, facts).steps);
    expect(b.fetched, [kDs4Source.url, kDs4Qwen4.file.url]);
    expect(b.ran.where((l) => l.contains('git ')), isEmpty);
    expect(
      File('${b.home.path}/ai/scripts/ds4ctl').readAsStringSync(),
      kDs4CtlText,
    );
    expect(
      Link('${b.machine.ds4Dir}/ds4flash.gguf').targetSync(),
      'gguf/${kDs4Qwen4.fileName}',
    );
    expect(await b.machine.presence(SetupService.ds4), SetupPresence.off);
  }, skip: Platform.isWindows ? 'links need a privilege' : false);
}
