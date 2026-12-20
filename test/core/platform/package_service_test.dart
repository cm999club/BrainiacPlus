import 'dart:async';

import 'package:brainiac_plus/core/platform/package_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:flutter_test/flutter_test.dart';

/// Registra cosa è stato eseguito e risponde con l'esito che il test vuole.
class FakeRunner implements ProcessRunner {
  FakeRunner(this.result);

  ProcessRunResult result;
  String? executable;
  List<String>? args;
  int calls = 0;

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    calls++;
    this.executable = executable;
    this.args = args;
    return result;
  }
}

ProcessRunResult exit(int code, {String stdout = '', String stderr = ''}) =>
    ProcessRunResult(exitCode: code, stdout: stdout, stderr: stderr);

void main() {
  group('unavailableReason', () {
    test('fuori da Linux dice che non è il posto giusto', () {
      final service = PackageService(
        runner: FakeRunner(exit(0)),
        isLinux: false,
      );

      expect(service.unavailableReason, contains('Linux'));
    });

    test('senza pkexec nomina il pacchetto che manca', () {
      final service = PackageService(
        runner: FakeRunner(exit(0)),
        isLinux: true,
        pkexecPath: '/non/esiste/pkexec',
      );

      expect(service.unavailableReason, contains('policykit'));
    });

    test('con pkexec presente non c\'è niente da dire', () {
      final service = PackageService(
        runner: FakeRunner(exit(0)),
        isLinux: true,
        pkexecPath: '/bin/sh',
      );

      expect(service.unavailableReason, isNull);
    });
  });

  group('esito di un\'azione privilegiata', () {
    late FakeRunner runner;
    late PackageService service;

    setUp(() {
      runner = FakeRunner(exit(0));
      service = PackageService(
        runner: runner,
        isLinux: true,
        pkexecPath: '/bin/sh',
      );
    });

    test('exit 0 è riuscito, e passa da pkexec', () async {
      final result = await service.installPackage('htop', 'apt');

      expect(result.ok, isTrue);
      expect(result.cancelled, isFalse);
      expect(result.message, contains('htop'));
      expect(runner.executable, '/bin/sh');
      expect(runner.args, ['apt', 'install', '-y', 'htop']);
    });

    test('exit 126 è un annullamento, non un errore', () async {
      runner.result = exit(
        126,
        stderr: 'Error executing command as another user',
      );

      final result = await service.installPackage('htop', 'apt');

      expect(result.ok, isFalse);
      expect(result.cancelled, isTrue);
      expect(result.message, contains('annullata'));
    });

    test('un altro exit code è un fallimento, con la ragione di apt', () async {
      runner.result = exit(100, stderr: 'E: Unable to locate package ghost');

      final result = await service.removePackage('ghost', 'apt');

      expect(result.ok, isFalse);
      expect(result.cancelled, isFalse);
      // La stringa «Unable to locate» non contiene «fail»: prima passava per
      // riuscita perché il verdetto veniva cercato nel testo.
      expect(result.message, contains('Unable to locate package ghost'));
    });

    test('senza output il codice numerico è comunque detto', () async {
      runner.result = exit(1);

      final result = await service.upgradePackages();

      expect(result.ok, isFalse);
      expect(result.message, contains('codice 1'));
    });

    test('se pkexec non c\'è non si prova nemmeno a eseguire', () async {
      final blocked = PackageService(
        runner: runner,
        isLinux: true,
        pkexecPath: '/non/esiste/pkexec',
      );

      final result = await blocked.updatePackageLists();

      expect(result.ok, isFalse);
      expect(result.message, contains('policykit'));
      expect(runner.calls, 0);
    });

    test('una sorgente sconosciuta non arriva a pkexec', () async {
      final result = await service.installPackage('htop', 'flatpak');

      expect(result.ok, isFalse);
      expect(result.message, contains('flatpak'));
      expect(runner.calls, 0);
    });
  });

  group('installPackages', () {
    late FakeRunner runner;
    late PackageService service;

    setUp(() {
      runner = FakeRunner(exit(0));
      service = PackageService(
        runner: runner,
        isLinux: true,
        pkexecPath: '/bin/sh',
      );
    });

    test('several packages go through one pkexec call', () async {
      final result = await service.installPackages(['cargo', 'rustc']);

      expect(result.ok, isTrue);
      expect(runner.calls, 1);
      expect(runner.executable, '/bin/sh');
      expect(runner.args, ['apt', 'install', '-y', 'cargo', 'rustc']);
      expect(result.message, contains('cargo'));
      expect(result.message, contains('rustc'));
    });

    test('names with a plus, a dot or a dash are real apt names', () async {
      final result = await service.installPackages([
        'g++',
        'libstdc++-12-dev',
        'python3.12',
      ]);

      expect(result.ok, isTrue);
      expect(runner.args, [
        'apt',
        'install',
        '-y',
        'g++',
        'libstdc++-12-dev',
        'python3.12',
      ]);
    });

    test('an empty list is refused, nothing runs', () async {
      final result = await service.installPackages(const []);

      expect(result.ok, isFalse);
      expect(result.cancelled, isFalse);
      expect(runner.calls, 0);
    });

    test(
      'a name that is a shell fragment or an option refuses it all',
      () async {
        for (final bad in [
          'cargo; rm',
          '-y',
          '--allow-unauthenticated',
          'a b',
          r'$(id)',
          'Cargo',
          '',
          '.hidden',
          'cargo\\nrustc',
          'cargo\n',
          'cargo-',
        ]) {
          final result = await service.installPackages(['git', bad]);

          expect(result.ok, isFalse, reason: bad);
          expect(result.cancelled, isFalse, reason: bad);
          expect(result.message, contains('non valido'), reason: bad);
        }
        expect(runner.calls, 0);
      },
    );

    test(
      'install and remove refuse an option or a fragment as a name, as root',
      () async {
        // Il nome di installPackage/removePackage arriva anche dal modello
        // (strumento packages): `-oDPkg::Pre-Invoke::=…` sarebbe un'opzione
        // di apt eseguita come root.
        for (final source in ['apt', 'snap']) {
          for (final bad in [
            '-oDPkg::Pre-Invoke::=id',
            '-y',
            '--classic',
            'a b',
            'htop;id',
            r'$(id)',
            '',
            'Htop',
            'htop\n',
            'htop-',
            'libc6:amd64-',
          ]) {
            final installed = await service.installPackage(bad, source);
            final removed = await service.removePackage(bad, source);

            for (final result in [installed, removed]) {
              expect(result.ok, isFalse, reason: '$source «$bad»');
              expect(result.cancelled, isFalse, reason: '$source «$bad»');
              expect(
                result.message,
                contains('non valido'),
                reason: '$source «$bad»',
              );
            }
          }
        }
        expect(runner.calls, 0);
      },
    );

    test('real names still go through, an apt arch suffix included', () async {
      for (final (name, source) in [
        ('htop', 'apt'),
        ('libc6:amd64', 'apt'),
        ('g++-13', 'apt'),
        ('libstdc++6:i386', 'apt'),
        ('code', 'snap'),
        ('gnome-42-2204', 'snap'),
      ]) {
        final removed = await service.removePackage(name, source);
        expect(removed.ok, isTrue, reason: '$source «$name»');
        expect(runner.args, contains(name));
        final installed = await service.installPackage(name, source);
        expect(installed.ok, isTrue, reason: '$source «$name»');
        expect(runner.args, contains(name));
      }
      expect(runner.calls, 12);
    });

    test('a snap name may not end with a hyphen nor carry an arch', () async {
      for (final bad in ['code-', 'code:amd64', 'a.b']) {
        final result = await service.installPackage(bad, 'snap');
        expect(result.ok, isFalse, reason: bad);
      }
      expect(runner.calls, 0);
    });

    test('exit 126 is the usual cancellation', () async {
      runner.result = exit(126);

      final result = await service.installPackages(['cargo', 'rustc']);

      expect(result.ok, isFalse);
      expect(result.cancelled, isTrue);
      expect(result.message, contains('annullata'));
    });

    test('a failure carries the reason apt gave', () async {
      runner.result = exit(100, stderr: 'E: Unable to locate package ghost');

      final result = await service.installPackages(['ghost']);

      expect(result.ok, isFalse);
      expect(result.cancelled, isFalse);
      expect(result.message, contains('Unable to locate package ghost'));
    });

    test('without pkexec nothing is tried', () async {
      final blocked = PackageService(
        runner: runner,
        isLinux: true,
        pkexecPath: '/non/esiste/pkexec',
      );

      final result = await blocked.installPackages(['cargo']);

      expect(result.ok, isFalse);
      expect(result.message, contains('policykit'));
      expect(runner.calls, 0);
    });
  });

  test('un dialogo senza risposta non appende la chiamata', () async {
    // Prima: await senza scadenza — schermo bloccato = run appesa per
    // sempre, e nessun messaggio a nessuno.
    final hanging = _HangingRunner();
    final service = PackageService(
      runner: hanging,
      isLinux: true,
      pkexecPath: '/bin/sh',
      dialogTimeout: const Duration(milliseconds: 50),
    );

    final result = await service.installPackage('htop', 'apt');

    expect(result.ok, isFalse);
    expect(result.cancelled, isFalse);
    expect(result.message, contains('Nessuna risposta'));
  });
}

/// Un runner il cui processo non risponde mai: il dialogo ignorato.
class _HangingRunner implements ProcessRunner {
  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) => Completer<ProcessRunResult>().future;
}
