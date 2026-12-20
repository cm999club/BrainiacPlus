import 'dart:async';

import 'package:brainiac_plus/core/services/ollama_service_control.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/settings/providers/ollama_service_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Records (exe, args, timeout) and answers through [answer], which may throw.
class _Runner implements ProcessRunner {
  _Runner(this.answer);
  final ProcessRunResult Function(String exe, List<String> args) answer;
  final calls = <({String exe, List<String> args, Duration? timeout})>[];
  @override
  Future<ProcessRunResult> run(
    String exe,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    calls.add((exe: exe, args: args, timeout: timeout));
    return answer(exe, args);
  }
}

void main() {
  // Inside main, not at the top: a public function may not hand out the
  // private _Runner (library_private_types_in_public_api).

  /// `systemctl show` says LoadState=[unit]; pkexec and journalctl answer [then], or throw [thrown].
  _Runner on({
    String unit = 'loaded',
    ProcessRunResult then = const ProcessRunResult.ok(''),
    Object? thrown,
  }) => _Runner((exe, args) {
    if (exe == OllamaServiceControl.systemctlPath) {
      return ProcessRunResult.ok('LoadState=$unit\n');
    }
    if (thrown != null) throw thrown;
    return then;
  });

  OllamaServiceControl control(_Runner r) =>
      OllamaServiceControl(runner: r, isLinux: true, pathExists: (_) => true);

  group('OllamaServiceControl', () {
    test(
      'Avvia, Ferma, Riavvia: pkexec with a fixed argv, 2 minutes',
      () async {
        final r = on();
        final c = control(r);
        expect((await c.start()).message, 'Ollama avviato.');
        expect((await c.stop()).message, 'Ollama fermato.');
        expect((await c.restart()).message, 'Ollama riavviato.');
        final asked = r.calls.where((x) => x.exe == '/usr/bin/pkexec').toList();
        expect(
          [for (final x in asked) x.args],
          [
            ['/usr/bin/systemctl', 'start', 'ollama.service'],
            ['/usr/bin/systemctl', 'stop', 'ollama.service'],
            ['/usr/bin/systemctl', 'restart', 'ollama.service'],
          ],
        );
        expect(
          asked.every((x) => x.timeout == const Duration(minutes: 2)),
          isTrue,
        );
      },
    );
    test(
      'exit 126 is «annullato», not a failure; another code says why',
      () async {
        final no = await control(
          on(then: const ProcessRunResult.failed('', exitCode: 126)),
        ).stop();
        expect(
          (no.ok, no.cancelled, no.message),
          (false, true, 'Autenticazione annullata: non ho fatto niente.'),
        );
        expect(
          (await control(
            on(
              then: const ProcessRunResult.failed(
                'Job for ollama.service failed.',
              ),
            ),
          ).restart()).message,
          'Non sono riuscito a riavviare Ollama: Job for ollama.service failed.',
        );
        expect(
          (await control(
            on(then: const ProcessRunResult.failed('')),
          ).start()).message,
          'Non sono riuscito ad avviare Ollama (codice 1).',
        );
      },
    );
    // Review focus 4.
    test(
      'a dialog nobody answers: said after 2 minutes, and pkexec is killed',
      () async {
        final unanswered = await control(
          on(thrown: TimeoutException('pkexec')),
        ).start();
        expect(unanswered.cancelled, isFalse);
        expect(
          unanswered.message,
          'Nessuna risposta al dialogo di autenticazione entro 2 minuti: ho '
          'annullato. Riprova quando sei davanti allo schermo.',
        );
        expect(
          OllamaServiceControl().runner,
          isA<KillOnTimeoutProcessRunner>(),
        );
      },
    );
    // Review: pkexec authorised near the end of the two minutes is root,
    // and cannot be killed: systemctl goes on.
    test('a password typed too late to cancel: said as such, never «ho '
        'annullato»', () async {
      final late = await control(
        on(
          thrown: ProcessOutlivedKillException(
            '/usr/bin/pkexec',
            const Duration(minutes: 2),
          ),
        ),
      ).stop();
      expect(late.ok, isFalse);
      expect(late.cancelled, isFalse);
      expect(late.message, isNot(contains('annullato')));
      expect(
        late.message,
        'La password è arrivata allo scadere dei 2 minuti: systemctl sta '
        'ancora lavorando su ollama.service e non si può più fermare. '
        'Guarda fra poco se Ollama risponde.',
      );
    });
    test('what the unit is doing, read without root', () async {
      final r = _Runner(
        (exe, args) =>
            const ProcessRunResult.ok('ActiveState=inactive\nResult=success\n'),
      );
      expect(await control(r).serviceState(), (
        active: 'inactive',
        result: 'success',
      ));
      expect(r.calls.single.exe, '/usr/bin/systemctl');
      expect(r.calls.single.args, [
        'show',
        '-p',
        'ActiveState',
        '-p',
        'Result',
        'ollama.service',
      ]);
      expect(
        await control(
          _Runner((_, _) => throw StateError('systemctl sparito')),
        ).serviceState(),
        isNull,
      );
      expect(
        await OllamaServiceControl(runner: r, isLinux: false).serviceState(),
        isNull,
      );
    });
    test('the unit, read without root', () async {
      for (final (answer, unit) in [
        ('loaded', OllamaUnit.present),
        ('not-found', OllamaUnit.missing),
        ('masked', OllamaUnit.masked),
      ]) {
        final r = on(unit: answer);
        expect(await control(r).unitState(), unit, reason: answer);
        // Two expects, not one record: a record compares a List by
        // identity, so (exe, args) never equals a fresh literal.
        expect(r.calls.single.exe, '/usr/bin/systemctl');
        expect(r.calls.single.args, [
          'show',
          '-p',
          'LoadState',
          'ollama.service',
        ]);
      }
      expect(
        await OllamaServiceControl(runner: on(), isLinux: false).unitState(),
        OllamaUnit.missing,
      );
    });
    test(
      'no unit, or a masked one: no password dialog, and the sentence that says why',
      () async {
        expect(
          OllamaServiceControl.missingNote,
          'Su questa macchina Ollama non è un servizio di sistema '
          '(ollama.service): l\'app non lo avvia né lo ferma.',
        );
        expect(
          OllamaServiceControl.maskedNote,
          'Il servizio ollama.service è disattivato (masked): l\'app non lo '
          'avvia. Da un terminale: sudo systemctl unmask ollama.service',
        );
        final missing = on(unit: 'not-found');
        final masked = on(unit: 'masked');
        expect(
          (await control(missing).start()).message,
          OllamaServiceControl.missingNote,
        );
        expect(
          (await control(masked).restart()).message,
          OllamaServiceControl.maskedNote,
        );
        expect(
          [
            ...missing.calls,
            ...masked.calls,
          ].where((x) => x.exe == '/usr/bin/pkexec'),
          isEmpty,
        );
      },
    );
    test('the journal, a refusal, and an empty journal', () async {
      final r = on(
        then: const ProcessRunResult.ok(
          'nov 21 10:00 ollama[812]: msg="starting runner"\n',
        ),
      );
      final j = await control(r).journal();
      expect(r.calls.last.args, [
        '-u',
        'ollama.service',
        '--no-pager',
        '-n',
        '2000',
      ]);
      expect(
        (j.text, j.refusal),
        ('nov 21 10:00 ollama[812]: msg="starting runner"', null),
      );
      final hint = on(
        then: const ProcessRunResult.ok(
          'Hint: You are currently not seeing messages from other users and the system.\n'
          '      Users in groups \'adm\', \'systemd-journal\' can see all messages.\n'
          '-- No entries --\n',
        ),
      );
      expect(
        (await control(hint).journal()).refusal,
        'Il journal di Ollama non si legge da qui: serve il gruppo adm o '
        'systemd-journal.',
      );
      final empty = await control(
        on(then: const ProcessRunResult.ok('-- No entries --\n')),
      ).journal();
      expect((empty.text, empty.refusal), ('', null));
    });
  });

  // Not in the plan's list, but cheap: the two providers reach the
  // overridable door, so later tasks can fake the unit through them.
  group('the Ollama service providers', () {
    test('ollamaUnitProvider asks the overridable control', () async {
      final r = on(unit: 'masked');
      final container = ProviderContainer(
        overrides: [ollamaServiceControlProvider.overrideWithValue(control(r))],
      );
      addTearDown(container.dispose);
      container.listen(ollamaUnitProvider, (_, _) {});
      expect(
        await container.read(ollamaUnitProvider.future),
        OllamaUnit.masked,
      );
      expect(r.calls.single.exe, OllamaServiceControl.systemctlPath);
    });
    test('the default control runs no shell and kills pkexec on timeout', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(
        container.read(ollamaServiceControlProvider).runner,
        isA<KillOnTimeoutProcessRunner>(),
      );
    });
  });

  // The ways out the plan's cases do not take (coverage ≥ 90 %).
  group('OllamaServiceControl, the other ways out', () {
    test('no pkexec: no dialog, and how to get it', () async {
      final r = on();
      final c = OllamaServiceControl(
        runner: r,
        isLinux: true,
        pathExists: (path) => path != OllamaServiceControl.pkexecPath,
      );
      expect(
        (await c.stop()).message,
        'pkexec non è installato: senza, l\'app non può chiedere i permessi '
        'di amministratore. Installa policykit-1.',
      );
      expect(r.calls.where((x) => x.exe == '/usr/bin/pkexec'), isEmpty);
    });
    test('an error that is not the dialog\'s: the failure, then why', () async {
      final failed = await control(
        on(thrown: const FormatException('argomento strano')),
      ).restart();
      expect(failed.ok, isFalse);
      expect(failed.cancelled, isFalse);
      expect(
        failed.message,
        startsWith('Non sono riuscito a riavviare Ollama: '),
      );
      expect(failed.message, contains('argomento strano'));
    });
    test('no systemctl, or one that fails: the unit is missing', () async {
      final none = on();
      expect(
        await OllamaServiceControl(
          runner: none,
          isLinux: true,
          pathExists: (_) => false,
        ).unitState(),
        OllamaUnit.missing,
      );
      expect(none.calls, isEmpty);
      final broken = _Runner((_, _) => throw const FormatException('rotto'));
      expect(await control(broken).unitState(), OllamaUnit.missing);
    });
    test('a journalctl that fails: its first line, or its code', () async {
      final said = await control(
        on(
          then: const ProcessRunResult.failed(
            '\nFailed to add filter for units: No data available.\n',
          ),
        ),
      ).journal();
      expect(
        (said.text, said.refusal),
        (
          '',
          'Il journal di Ollama non si legge da qui: Failed to add filter for '
              'units: No data available.',
        ),
      );
      final silent = await control(
        on(then: const ProcessRunResult.failed('', exitCode: 4)),
      ).journal();
      expect(
        silent.refusal,
        'Il journal di Ollama non si legge da qui: codice 4.',
      );
    });
    test('a journalctl that cannot run: a refusal, never a throw', () async {
      final j = await control(
        on(thrown: const FormatException('journalctl assente')),
      ).journal();
      expect(j.text, '');
      expect(
        j.refusal,
        startsWith('Il journal di Ollama non si legge da qui: '),
      );
      expect(j.refusal, contains('journalctl assente'));
    });
    test(
      'a permission warning beside real entries: the entries, not a refusal',
      () async {
        final j = await control(
          on(
            then: const ProcessRunResult(
              exitCode: 0,
              stdout: 'nov 21 10:00 ollama[812]: msg="starting runner"\n',
              stderr:
                  'Warning: some journal files were not opened due to '
                  'insufficient permissions.\n',
            ),
          ),
        ).journal();
        expect(
          (j.text, j.refusal),
          ('nov 21 10:00 ollama[812]: msg="starting runner"', null),
        );
      },
    );
  });
}
