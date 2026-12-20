import 'dart:io';

import 'emulator_controller.dart' show RunProcess;
import 'phone_apps.dart' show isValidPackageName;
import 'phone_device.dart' show isUsableSerial;
import 'phone_process.dart';

/// The namespaces `settings` takes.
enum SettingsNamespace { system, secure, global }

final _settingKey = RegExp(r'^[A-Za-z][A-Za-z0-9_.:-]{0,99}$');
final _settingValue = RegExp(r'^[A-Za-z0-9_.:,+/-]{1,200}$');

/// The words the confirm step shows: what is about to happen, to what, and
/// what cannot be taken back.
class PhoneActionSpec {
  final String title;

  /// The phone the action goes to: its model and serial.
  final String target;
  final String body;

  /// What cannot be undone from the panel, said plainly.
  final String irreversible;

  /// The label of the button that goes ahead.
  final String goLabel;

  const PhoneActionSpec({
    required this.title,
    required this.target,
    required this.body,
    required this.irreversible,
    required this.goLabel,
  });
}

/// One action on a physical phone, as the adb argument list after
/// `-s SERIAL`. Built only through the named constructors, which refuse
/// anything the device shell could read as more than one argument. Nothing
/// here runs: [PhoneDestructive.perform] does, and only after the confirm.
class PhoneCommand {
  /// The adb arguments after `-s SERIAL`.
  final List<String> _args;

  /// The words of the confirm step; null when the action asks nothing.
  final PhoneActionSpec? Function(String target)? _spec;

  /// A word the output must contain for the action to count as done (pm
  /// prints `Failure …` with exit 0 on some builds).
  final String? _successWord;

  /// Whether what adb printed may be shown. Only the shell box turns it off:
  /// a typed command can print file contents, which the panel never shows.
  final bool _keepsOutput;

  const PhoneCommand._(
    this._args,
    this._spec,
    this._successWord, {
    bool keepsOutput = true,
  }) : _keepsOutput = keepsOutput;

  bool get needsConfirm => _spec != null;

  /// Whether this is a line typed in the shell box: its runner is killed at
  /// [kShellTimeout] and its output is capped.
  bool get isShellLine => !_keepsOutput;

  /// The confirm step for the phone [target] (model or serial), or null
  /// when the action needs none.
  PhoneActionSpec? specFor(String target) => _spec?.call(target);

  List<String> argsFor(String serial) => ['-s', serial, ..._args];

  factory PhoneCommand.uninstall(String package) {
    _checkPackage(package);
    return PhoneCommand._(
      ['shell', 'pm', 'uninstall', package],
      (target) => PhoneActionSpec(
        title: 'Disinstallare $package?',
        target: target,
        body: 'L\'app viene rimossa dal telefono insieme ai suoi dati.',
        irreversible:
            'Non si annulla da qui: per averla di nuovo bisogna reinstallarla '
            'e i dati dell\'app vanno persi.',
        goLabel: 'Disinstalla',
      ),
      'Success',
    );
  }

  factory PhoneCommand.clearData(String package) {
    _checkPackage(package);
    return PhoneCommand._(
      ['shell', 'pm', 'clear', package],
      (target) => PhoneActionSpec(
        title: 'Cancellare i dati di $package?',
        target: target,
        body:
            'Account, impostazioni e file dell\'app vengono cancellati; l\'app '
            'resta installata.',
        irreversible: 'Non si annulla: i dati cancellati non tornano indietro.',
        goLabel: 'Cancella i dati',
      ),
      'Success',
    );
  }

  factory PhoneCommand.reboot() => PhoneCommand._(
    ['reboot'],
    (target) => PhoneActionSpec(
      title: 'Riavviare il telefono?',
      target: target,
      body: 'Il telefono si spegne e riparte; le app aperte si chiudono.',
      irreversible:
          'Non si annulla: il lavoro non salvato nelle app va perso. Se il '
          'telefono è collegato via Wi-Fi, il collegamento cade finché non torna '
          'su.',
      goLabel: 'Riavvia',
    ),
    null,
  );

  factory PhoneCommand.rebootRecovery() => PhoneCommand._(
    ['reboot', 'recovery'],
    (target) => PhoneActionSpec(
      title: 'Riavviare in recovery?',
      target: target,
      body: 'Il telefono entra nella modalità recovery, non nel sistema.',
      irreversible:
          'Non si annulla da qui: si esce dalla recovery solo sul telefono, e '
          'un ripristino o una cancellazione fatti lì non si annullano.',
      goLabel: 'Riavvia in recovery',
    ),
    null,
  );

  factory PhoneCommand.settingsPut(
    SettingsNamespace namespace,
    String key,
    String value,
  ) {
    if (!_settingKey.hasMatch(key)) {
      throw ArgumentError.value(key, 'key', 'not a settings key');
    }
    if (!_settingValue.hasMatch(value)) {
      throw ArgumentError.value(value, 'value', 'not a settings value');
    }
    return PhoneCommand._(
      ['shell', 'settings', 'put', namespace.name, key, value],
      (target) => PhoneActionSpec(
        title: 'Cambiare ${namespace.name}/$key?',
        target: target,
        body: 'Il valore diventa «$value».',
        irreversible:
            'Non si annulla da qui: il valore precedente non viene salvato. '
            'Alcune impostazioni cambiano il comportamento del telefono subito.',
        goLabel: 'Cambia',
      ),
      null,
    );
  }

  /// Reads one setting. It changes nothing, so it asks no confirm.
  factory PhoneCommand.settingsGet(SettingsNamespace namespace, String key) {
    if (!_settingKey.hasMatch(key)) {
      throw ArgumentError.value(key, 'key', 'not a settings key');
    }
    return PhoneCommand._(
      ['shell', 'settings', 'get', namespace.name, key],
      null,
      null,
    );
  }

  /// A command typed in the shell box: the words after `shell`, already
  /// split by [splitShellLine]. It always asks the confirm, which shows the
  /// command, and what it prints is never shown, only counted.
  factory PhoneCommand.shell(List<String> words) {
    if (words.isEmpty) {
      throw ArgumentError.value(words, 'words', 'no command');
    }
    return PhoneCommand._(
      ['shell', ...words],
      (target) => PhoneActionSpec(
        title: 'Eseguire questo comando sul telefono?',
        target: target,
        body:
            'Comando: adb shell ${words.join(' ')}\n'
            'Gira sul telefono con i permessi della shell e può cambiare o '
            'cancellare dati.',
        irreversible:
            'Non si annulla da qui: parte subito, e quello che fa non si '
            'annulla dal pannello.',
        goLabel: 'Esegui',
      ),
      null,
      keepsOutput: false,
    );
  }

  factory PhoneCommand.wifi({required bool on}) => PhoneCommand._(
    ['shell', 'svc', 'wifi', on ? 'enable' : 'disable'],
    (target) => on
        ? PhoneActionSpec(
            title: 'Accendere il Wi-Fi?',
            target: target,
            body: 'Il telefono torna sulle reti Wi-Fi salvate.',
            irreversible: 'Si annulla spegnendo di nuovo il Wi-Fi.',
            goLabel: 'Accendi',
          )
        : PhoneActionSpec(
            title: 'Spegnere il Wi-Fi?',
            target: target,
            body: 'Il telefono si disconnette dalle reti Wi-Fi.',
            irreversible:
                'Non si annulla da qui: se il telefono è collegato via Wi-Fi a '
                'questo computer, il collegamento si interrompe e va riacceso dal '
                'telefono.',
            goLabel: 'Spegni',
          ),
    null,
  );

  factory PhoneCommand.mobileData({required bool on}) => PhoneCommand._(
    ['shell', 'svc', 'data', on ? 'enable' : 'disable'],
    (target) => on
        ? PhoneActionSpec(
            title: 'Accendere i dati mobili?',
            target: target,
            body: 'Il telefono torna a usare la rete mobile.',
            irreversible: 'Si annulla spegnendo di nuovo i dati mobili.',
            goLabel: 'Accendi',
          )
        : PhoneActionSpec(
            title: 'Spegnere i dati mobili?',
            target: target,
            body: 'Il telefono smette di usare la rete mobile.',
            irreversible:
                'Non si annulla da qui: finché i dati sono spenti le app online '
                'non si collegano, e se il collegamento al computer passa dalla '
                'rete mobile si interrompe.',
            goLabel: 'Spegni',
          ),
    null,
  );

  factory PhoneCommand.screen({required bool on}) => PhoneCommand._(
    ['shell', 'input', 'keyevent', on ? 'KEYCODE_WAKEUP' : 'KEYCODE_SLEEP'],
    (target) => PhoneActionSpec(
      title: on ? 'Accendere lo schermo?' : 'Spegnere lo schermo?',
      target: target,
      body: on
          ? 'Lo schermo del telefono si accende.'
          : 'Lo schermo del telefono si spegne.',
      irreversible: on
          ? 'Si annulla spegnendo di nuovo lo schermo; nessun dato va perso.'
          : 'Si annulla accendendo di nuovo lo schermo; nessun dato va perso.',
      goLabel: on ? 'Accendi' : 'Spegni',
    ),
    null,
  );

  static void _checkPackage(String package) {
    if (!isValidPackageName(package)) {
      throw ArgumentError.value(package, 'package', 'not a package name');
    }
  }
}

enum PhoneOutcomeKind { done, cancelled, failed }

class PhoneOutcome {
  final PhoneOutcomeKind kind;

  /// For done: what adb printed (a setting value, «Success»). For failed: the
  /// first line of the reason. Empty when cancelled.
  final String text;

  const PhoneOutcome._(this.kind, this.text);

  static const cancelled = PhoneOutcome._(PhoneOutcomeKind.cancelled, '');
}

/// Runs [PhoneCommand]s against one physical phone through the injectable adb
/// runner. Commands that need a confirm run only when the confirm answers
/// true; a confirm that throws counts as no. Nothing is scheduled: a
/// command runs when [perform] is called, from a user action.
class PhoneDestructive {
  final String serial;
  final String label;
  final String adb;
  final RunProcess _run;
  final RunProcess _runShell;

  /// How long a shell line may run before the panel stops waiting for it.
  final Duration shellTimeout;

  /// [runShell] is the runner of the shell box: the panel passes one that
  /// kills the process at [shellTimeout] and caps its output. Without it a
  /// shell line goes through [run], which is only waited for, not killed.
  PhoneDestructive({
    required this.serial,
    String? label,
    this.adb = 'adb',
    RunProcess? run,
    RunProcess? runShell,
    this.shellTimeout = kShellTimeout,
  }) : label = label ?? serial,
       _run = run ?? Process.run,
       _runShell = runShell ?? run ?? Process.run {
    if (!isUsableSerial(serial)) {
      throw ArgumentError.value(serial, 'serial', 'not a usable adb serial');
    }
  }

  /// Asks [confirm] (when the command needs one) and then runs it. Never
  /// throws.
  Future<PhoneOutcome> perform(
    PhoneCommand command, {
    required Future<bool> Function(PhoneActionSpec spec) confirm,
  }) async {
    final spec = command.specFor('$label ($serial)');
    if (spec != null) {
      bool yes;
      try {
        yes = await confirm(spec);
      } catch (_) {
        yes = false;
      }
      if (!yes) return PhoneOutcome.cancelled;
    }
    try {
      final shell = command.isShellLine;
      final r = await withAdbTimeout(
        () => (shell ? _runShell : _run)(adb, command.argsFor(serial)),
        timeout: shell ? shellTimeout : kAdbTimeout,
      );
      final out = '${r.stdout}'.trim();
      final success =
          r.exitCode == 0 &&
          (command._successWord == null || out.contains(command._successWord));
      if (success) {
        return PhoneOutcome._(
          PhoneOutcomeKind.done,
          command._keepsOutput ? out : _lineCount(out),
        );
      }
      if (r.exitCode == kTimeoutExitCode) {
        return PhoneOutcome._(PhoneOutcomeKind.failed, '${r.stderr}'.trim());
      }
      return PhoneOutcome._(
        PhoneOutcomeKind.failed,
        command._keepsOutput
            ? _reason(r)
            : 'adb ha risposto con codice ${r.exitCode}.',
      );
    } catch (_) {
      return const PhoneOutcome._(
        PhoneOutcomeKind.failed,
        'adb non è riuscito a eseguire il comando.',
      );
    }
  }

  static String _lineCount(String out) {
    final n = out.isEmpty ? 0 : out.split('\n').length;
    return '$n righe di output, non mostrate.';
  }

  static String _reason(ProcessResult r) {
    for (final text in ['${r.stderr}', '${r.stdout}']) {
      for (final line in text.split('\n')) {
        final t = line.trim();
        if (t.isNotEmpty) return t;
      }
    }
    return 'adb ha risposto con codice ${r.exitCode}.';
  }
}
