import 'package:material_ui/material_ui.dart';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import '../../../../core/services/manifest_form.dart';
import '../../../../core/services/port_allocator.dart';
import '../../../../core/services/project_kind.dart';
import '../../../../core/services/project_manifest.dart';
import '../../../dashboard/services/project_runner.dart';
import 'settings_fields.dart';

/// The `Target` chips: the devices «Avvia» offers in the project bar. For the
/// Kit's «Applica» a non-empty list only marks an adopted project as a Flutter
/// app; the icon platforms come from the android/ and web/ folders, not here.
const settingsTargetIds = ['android', 'linux', 'web'];

/// The text fields of the Impostazioni form. The panel owns them; the form
/// body shows them and [evaluateSettings] reads them.
class SettingsControllers {
  /// The commands, by manifest field: run, build, test, verify, clean.
  static const commandNames = ['run', 'build', 'test', 'verify', 'clean'];

  final Map<String, TextEditingController> commands = {
    for (final n in commandNames) n: PortHighlightController(),
  };
  final TextEditingController port = TextEditingController();
  final TextEditingController open = PortHighlightController();

  /// Puts [m] in the fields: commands and address with the port as `{port}`.
  void seed(ProjectManifest m) {
    final stored = {
      'run': m.run,
      'build': m.build,
      'test': m.test,
      'verify': m.verify,
      'clean': m.clean,
    };
    for (final name in commandNames) {
      commands[name]!.text = commandToTemplate(stored[name], m.port) ?? '';
    }
    port.text = m.port == null ? '' : '${m.port}';
    open.text = commandToTemplate(m.open, m.port) ?? '';
  }

  void dispose() {
    for (final c in commands.values) {
      c.dispose();
    }
    port.dispose();
    open.dispose();
  }
}

/// What the form says right now: the manifest it would write (null while
/// something is wrong with a field) and what is wrong, per field.
class SettingsEval {
  final ProjectManifest? manifest;
  final String? portError;

  /// The port is valid and new, and nobody has said yet whether it is free.
  final bool portPending;
  final String? openError;

  /// Per command name: an error (blocks saving), a warning (does not) and the
  /// guard's reason for refusing the command (does not either).
  final Map<String, String> commandErrors;
  final Map<String, String> warnings;
  final Map<String, String> blocked;

  const SettingsEval({
    required this.manifest,
    required this.portError,
    required this.portPending,
    required this.openError,
    required this.commandErrors,
    required this.warnings,
    required this.blocked,
  });

  /// The form can be written: nothing is wrong and no answer is awaited.
  bool get writable => manifest != null && portError == null && !portPending;
}

/// Evaluates the form. Pure: it reads the controllers and the answers
/// already in ([checkedPort] is the port [checkedFree] answers for; null
/// while the question is open).
SettingsEval evaluateSettings({
  required ProjectManifest base,
  required SettingsControllers fields,
  required Set<String> targets,
  required bool onboarded,
  Set<int> claimedPorts = const {},
  int? checkedPort,
  bool? checkedFree,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final parsed = parsePortField(fields.port.text);
  final port = parsed.port;
  String? portError = parsed.error;
  var pending = false;
  if (portError == null && port != null && port != base.port) {
    if (reservedPorts.contains(port)) {
      portError = t.setPortReserved;
    } else if (claimedPorts.contains(port)) {
      portError = t.setPortClaimed;
    } else if (checkedPort != port || checkedFree == null) {
      pending = true;
    } else if (checkedFree == false) {
      portError = t.setPortBusy;
    }
  }

  final errors = <String, String>{};
  final blocked = <String, String>{};
  final values = <String, String?>{};
  for (final name in SettingsControllers.commandNames) {
    final text = fields.commands[name]!.text;
    if (usesPortPlaceholder(text) && port == null) {
      errors[name] = t.setNeedsPort;
    }
    final value = commandFromTemplate(text, port);
    values[name] = value;
    final reason = ProjectRunner.blockedReason(value);
    if (reason != null) blocked[name] = reason;
  }
  final chain = serverChainWarning(
    fields.commands['run']!.text,
    shape: base.shape,
    port: port,
  );

  String? openError;
  String? open;
  final openText = fields.open.text.trim();
  if (openText.isNotEmpty) {
    if (usesPortPlaceholder(openText) && port == null) {
      openError = t.setNeedsPort;
    } else {
      open = commandFromTemplate(openText, port);
      if (!isLoopbackUrl(open)) openError = t.setLocalOnly;
    }
  }

  ProjectManifest? manifest;
  if (parsed.error == null && openError == null && errors.isEmpty) {
    manifest = base.copyWith(
      port: port,
      clearPort: port == null,
      run: values['run'],
      clearRun: values['run'] == null,
      build: values['build'],
      clearBuild: values['build'] == null,
      test: values['test'],
      clearTest: values['test'] == null,
      verify: values['verify'],
      clearVerify: values['verify'] == null,
      clean: values['clean'],
      clearClean: values['clean'] == null,
      open: open,
      clearOpen: open == null,
      targets: base.kind == ProjectKind.flutter
          ? _targetsOf(base.targets, targets)
          : base.targets,
      onboarded: onboarded,
    );
  }
  return SettingsEval(
    manifest: manifest,
    portError: portError,
    portPending: pending,
    openError: openError,
    commandErrors: errors,
    warnings: {'run': ?chain},
    blocked: blocked,
  );
}

/// The targets to write: [selected] chips over the [stored] list. The chips
/// are a set, so the same set keeps the file's own list (and its order) —
/// a manifest written by hand is not «changed» just by being opened. A
/// different set is written in the chips' order, with the targets the chips
/// do not offer (windows, ios…) after them.
List<String> _targetsOf(List<String> stored, Set<String> selected) {
  final chips = stored.where(settingsTargetIds.contains).toSet();
  if (chips.length == selected.length && chips.containsAll(selected)) {
    return stored;
  }
  return [
    for (final id in settingsTargetIds)
      if (selected.contains(id)) id,
    ...stored.where((t) => !settingsTargetIds.contains(t)),
  ];
}
