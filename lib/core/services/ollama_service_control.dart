import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../platform/package_service.dart' show PackageActionResult;
import 'process_runner.dart';

/// What `systemctl` says of `ollama.service` on this machine.
enum OllamaUnit {
  /// The unit is there (`LoadState=loaded`): the app may start, stop and
  /// restart it, through the password dialog.
  present,

  /// No such unit (another machine, Ollama run by hand), no systemd, or
  /// not Linux: the app does not start or stop Ollama.
  missing,

  /// The unit is there but masked: nothing starts it until it is unmasked.
  masked,
}

/// What `journalctl -u ollama.service` gave: the log's [text], or the
/// reason it could not be read ([refusal]). An empty [text] with no
/// [refusal] is an empty journal.
class OllamaJournal {
  const OllamaJournal({required this.text, this.refusal});

  final String text;
  final String? refusal;
}

/// Starts, stops and restarts Ollama as the system service it is here, and
/// reads its journal.
///
/// On this machine Ollama is `/etc/systemd/system/ollama.service`
/// (`User=ollama`, `Restart=always`): the user can neither stop it nor kill
/// it, systemd starts it again, and «ollama serve» would start a second
/// Ollama, as the user, with other models, on the same port. So the three
/// verbs go through pkexec with a fixed argument list, like
/// `PackageService`: the system's password dialog, two minutes to answer,
/// exit 126 = the person closed it. Never a shell, never
/// `local_ai_installer.dart` (it runs in a shell).
class OllamaServiceControl {
  OllamaServiceControl({
    ProcessRunner? runner,
    bool? isLinux,
    bool Function(String path)? pathExists,
    this.dialogTimeout = const Duration(minutes: 2),
  }) : _runner = runner ?? const KillOnTimeoutProcessRunner(),
       _isLinux = isLinux ?? Platform.isLinux,
       _pathExists = pathExists ?? _fileExists;

  /// The unit the app drives, and the only one.
  static const unit = 'ollama.service';
  static const systemctlPath = '/usr/bin/systemctl';
  static const pkexecPath = '/usr/bin/pkexec';
  static const journalctlPath = '/usr/bin/journalctl';

  /// What to run in a terminal when the journal does not read from here.
  static const journalCommand =
      'sudo journalctl -u ollama.service --no-pager -n 2000';

  /// Why there is no Avvia / Ferma for Ollama on a machine without the
  /// unit: every page that says it reads it from here.
  static const missingNote =
      'Su questa macchina Ollama non è un servizio di sistema '
      '(ollama.service): l\'app non lo avvia né lo ferma.';

  /// Why there is no Ferma or Riavvia while Ollama answers: the service is
  /// stopped, so the Ollama on 127.0.0.1:11434 is another one (a container,
  /// an `ollama serve`). Stopping the service would say «fermato» over it,
  /// and restarting it would fight it for the port.
  static const notTheServiceNote =
      'Risponde un Ollama che non è il servizio di sistema: ollama.service è '
      'fermo. L\'app non ferma né riavvia quell\'Ollama: chiudilo da dove '
      'l\'hai avviato.';

  /// Why Ollama does not start while its unit is masked, and the way out.
  static const maskedNote =
      'Il servizio ollama.service è disattivato (masked): l\'app non lo '
      'avvia. Da un terminale: sudo systemctl unmask ollama.service';

  static const _noPkexec =
      'pkexec non è installato: senza, l\'app non può chiedere i permessi di '
      'amministratore. Installa policykit-1.';

  static const _cancelled = 'Autenticazione annullata: non ho fatto niente.';

  static const _journalRefused = 'Il journal di Ollama non si legge da qui';

  final ProcessRunner _runner;
  final bool _isLinux;
  final bool Function(String path) _pathExists;

  /// How long the password dialog waits for an answer. The default runner
  /// kills pkexec when it runs out, so an authentication typed later cannot
  /// run systemctl after the app said it gave up. Typed just before, pkexec
  /// is root and the kill is refused: then the runner waits for systemctl's
  /// real end, or says it still runs ([ProcessOutlivedKillException]).
  final Duration dialogTimeout;

  @visibleForTesting
  ProcessRunner get runner => _runner;

  static bool _fileExists(String path) => File(path).existsSync();

  /// Reads `LoadState` of the unit, without root: `loaded` is
  /// [OllamaUnit.present], `masked` is [OllamaUnit.masked], anything else
  /// (`not-found`, no systemctl, not Linux, an error) [OllamaUnit.missing].
  Future<OllamaUnit> unitState() async {
    if (!_isLinux || !_pathExists(systemctlPath)) return OllamaUnit.missing;
    try {
      final result = await _runner.run(systemctlPath, [
        'show',
        '-p',
        'LoadState',
        unit,
      ], timeout: const Duration(seconds: 5));
      for (final line in result.stdout.split('\n')) {
        final l = line.trim();
        if (!l.startsWith('LoadState=')) continue;
        return switch (l.substring('LoadState='.length)) {
          'loaded' => OllamaUnit.present,
          'masked' => OllamaUnit.masked,
          _ => OllamaUnit.missing,
        };
      }
    } catch (_) {
      // A systemctl that does not answer says nothing about the unit.
    }
    return OllamaUnit.missing;
  }

  /// What systemd says the unit is doing, read without root: `ActiveState`
  /// (active, inactive, failed, activating…) and `Result` (success,
  /// exit-code…). Null when it cannot be read (no systemctl, not Linux, an
  /// error).
  Future<({String active, String result})?> serviceState() async {
    if (!_isLinux || !_pathExists(systemctlPath)) return null;
    try {
      final result = await _runner.run(systemctlPath, [
        'show',
        '-p',
        'ActiveState',
        '-p',
        'Result',
        unit,
      ], timeout: const Duration(seconds: 5));
      String? active;
      var outcome = '';
      for (final line in result.stdout.split('\n')) {
        final l = line.trim();
        if (l.startsWith('ActiveState=')) {
          active = l.substring('ActiveState='.length);
        } else if (l.startsWith('Result=')) {
          outcome = l.substring('Result='.length);
        }
      }
      if (active == null || active.isEmpty) return null;
      return (active: active, result: outcome);
    } catch (_) {
      return null;
    }
  }

  /// The states of a unit that is not running: then whatever answers on its
  /// port is not it.
  static bool isDown(String activeState) =>
      activeState == 'inactive' || activeState == 'failed';

  Future<PackageActionResult> start() => _act(
    'start',
    done: 'Ollama avviato.',
    failed: 'Non sono riuscito ad avviare Ollama',
  );

  Future<PackageActionResult> stop() => _act(
    'stop',
    done: 'Ollama fermato.',
    failed: 'Non sono riuscito a fermare Ollama',
  );

  Future<PackageActionResult> restart() => _act(
    'restart',
    done: 'Ollama riavviato.',
    failed: 'Non sono riuscito a riavviare Ollama',
  );

  /// `pkexec systemctl <verb> ollama.service`, judged on its real exit. The
  /// unit is read first: without it, or masked, no password dialog opens.
  Future<PackageActionResult> _act(
    String verb, {
    required String done,
    required String failed,
  }) async {
    switch (await unitState()) {
      case OllamaUnit.missing:
        return const PackageActionResult(ok: false, message: missingNote);
      case OllamaUnit.masked:
        return const PackageActionResult(ok: false, message: maskedNote);
      case OllamaUnit.present:
        break;
    }
    if (!_pathExists(pkexecPath)) {
      return const PackageActionResult(ok: false, message: _noPkexec);
    }
    try {
      final result = await _runner.run(pkexecPath, [
        systemctlPath,
        verb,
        unit,
      ], timeout: dialogTimeout);
      if (result.exitCode == 0) {
        return PackageActionResult(ok: true, message: done);
      }
      // 126: the person closed the dialog. An answer, not an error.
      if (result.exitCode == 126) {
        return const PackageActionResult(
          ok: false,
          cancelled: true,
          message: _cancelled,
        );
      }
      final detail = result.combined.trim();
      return PackageActionResult(
        ok: false,
        message: detail.isEmpty
            ? '$failed (codice ${result.exitCode}).'
            : '$failed: $detail',
      );
    } on ProcessOutlivedKillException {
      // The password came as the time ran out: pkexec is root, its kill was
      // refused, and systemctl goes on. Nothing was cancelled.
      return PackageActionResult(
        ok: false,
        message:
            'La password è arrivata allo scadere dei '
            '${dialogTimeout.inMinutes} minuti: systemctl sta ancora '
            'lavorando su $unit e non si può più fermare. Guarda fra poco se '
            'Ollama risponde.',
      );
    } on TimeoutException {
      // Not a refusal and not a failure of the service: a dialog left
      // without an answer. pkexec is gone with it: the runner killed it
      // before it became root (once root, see above).
      return PackageActionResult(
        ok: false,
        message:
            'Nessuna risposta al dialogo di autenticazione entro '
            '${dialogTimeout.inMinutes} minuti: ho annullato. Riprova '
            'quando sei davanti allo schermo.',
      );
    } catch (e) {
      return PackageActionResult(ok: false, message: '$failed: $e');
    }
  }

  /// The last 2000 lines of the unit's journal. Without the groups `adm`
  /// or `systemd-journal`, journalctl shows nothing of a system unit and
  /// says why in a hint: that is a refusal, not an empty journal.
  Future<OllamaJournal> journal() async {
    try {
      final result = await _runner.run(journalctlPath, [
        '-u',
        unit,
        '--no-pager',
        '-n',
        '2000',
      ], timeout: const Duration(seconds: 15));
      final text = _journalText(result.stdout);
      final said = result.combined;
      final notAllowed =
          said.contains('not seeing messages from other users') ||
          said.contains('insufficient permissions');
      // A warning beside real entries (one file of many unreadable) still
      // shows the entries: only a journal that gave nothing is refused.
      if (notAllowed && text.isEmpty) {
        return const OllamaJournal(
          text: '',
          refusal: '$_journalRefused: serve il gruppo adm o systemd-journal.',
        );
      }
      if (result.exitCode != 0) {
        final why =
            _firstLine(result.stderr) ??
            _firstLine(result.stdout) ??
            'codice ${result.exitCode}';
        return OllamaJournal(text: '', refusal: '$_journalRefused: $why.');
      }
      return OllamaJournal(text: text);
    } catch (e) {
      final why = _firstLine('$e') ?? 'errore';
      return OllamaJournal(text: '', refusal: '$_journalRefused: $why.');
    }
  }

  /// The journal without `-- No entries --` and without a `Hint:` and the
  /// lines indented under it, trimmed.
  static String _journalText(String raw) {
    final kept = <String>[];
    var inHint = false;
    for (final line in raw.split('\n')) {
      if (line.trim() == '-- No entries --') {
        inHint = false;
        continue;
      }
      if (line.startsWith('Hint:')) {
        inHint = true;
        continue;
      }
      if (inHint && (line.startsWith(' ') || line.startsWith('\t'))) continue;
      inHint = false;
      kept.add(line);
    }
    return kept.join('\n').trim();
  }

  /// The first line that says something, without a final full stop (the
  /// sentence around it puts its own); null when there is none.
  static String? _firstLine(String text) {
    for (final line in text.split('\n')) {
      final l = line.trim();
      if (l.isEmpty || l == '-- No entries --' || l.startsWith('Hint:')) {
        continue;
      }
      return l.endsWith('.') ? l.substring(0, l.length - 1) : l;
    }
    return null;
  }
}
