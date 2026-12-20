import 'package:material_ui/material_ui.dart';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import '../../../../core/services/project_kind.dart';
import '../../../../core/services/project_manifest.dart';
import '../../../../core/theme/app_icons.dart';
import 'identity_section.dart';
import 'settings_fields.dart';
import 'settings_form.dart';

/// The sections of the Impostazioni form, under the Stack card: commands,
/// port, address, devices, «Primi passi» and the project's PostgreSQL. All
/// the state is the panel's; this only shows it.
class SettingsFormBody extends StatelessWidget {
  /// The Stack card, which the panel builds (it knows the probe's answers).
  final Widget stackCard;
  final ProjectManifest manifest;
  final SettingsControllers fields;
  final SettingsEval eval;
  final Set<String> targets;
  final bool onboarded;

  /// Any field was typed in, or «Ripristina» filled them.
  final VoidCallback onEdited;
  final VoidCallback onPortEdited;
  final void Function(String id, bool on) onTarget;
  final ValueChanged<bool> onOnboarded;

  const SettingsFormBody({
    super.key,
    required this.stackCard,
    required this.manifest,
    required this.fields,
    required this.eval,
    required this.targets,
    required this.onboarded,
    required this.onEdited,
    required this.onPortEdited,
    required this.onTarget,
    required this.onOnboarded,
  });

  static String _label(String name, AppLocalizations t) => switch (name) {
    'run' => t.cmdRun,
    'build' => t.cmdBuild,
    'test' => t.cmdTest,
    'verify' => t.cmdVerify,
    'clean' => t.cmdClean,
    _ => name,
  };

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        stackCard,
        IdentitySection(
          title: t.setCommands,
          icon: AppIcons.terminal,
          hint: t.setCommandsHint('{port}'),
          child: Column(
            children: [
              for (final name in SettingsControllers.commandNames)
                SettingsCommandField(
                  name: name,
                  label: _label(name, t),
                  hint: t.setNotAvailable,
                  controller: fields.commands[name]!,
                  error: eval.commandErrors[name],
                  warning: eval.warnings[name],
                  blocked: eval.blocked[name],
                  onChanged: (_) => onEdited(),
                ),
            ],
          ),
        ),
        IdentitySection(
          title: t.setPort,
          icon: AppIcons.plug,
          hint: t.setPortHint,
          child: TextField(
            key: const Key('settings-port'),
            controller: fields.port,
            keyboardType: TextInputType.number,
            onChanged: (_) => onPortEdited(),
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
            decoration: identityInputDecoration(
              hint: t.setNone,
              error: eval.portError,
            ),
          ),
        ),
        IdentitySection(
          title: t.setOpen,
          icon: AppIcons.globe,
          hint: t.setOpenHint,
          child: SettingsCommandField(
            name: 'open',
            label: t.setAddress,
            hint: t.setOpensNothing,
            controller: fields.open,
            error: eval.openError,
            keyboardType: TextInputType.url,
            onChanged: (_) => onEdited(),
          ),
        ),
        if (manifest.kind == ProjectKind.flutter)
          IdentitySection(
            title: t.setTarget,
            icon: AppIcons.smartphone,
            hint: t.setTargetHint,
            child: Wrap(
              spacing: 8,
              children: [
                for (final id in settingsTargetIds)
                  FilterChip(
                    key: Key('target-$id'),
                    label: Text(id),
                    selected: targets.contains(id),
                    onSelected: (on) => onTarget(id, on),
                  ),
              ],
            ),
          ),
        IdentitySection(
          title: t.setFirstSteps,
          icon: AppIcons.sprout,
          hint: t.setFirstStepsHint,
          child: SettingsSwitchRow(
            switchKey: const Key('settings-onboarded'),
            title: t.setFirstStepsDone,
            hint: t.setFirstStepsDoneHint,
            value: onboarded,
            onChanged: onOnboarded,
          ),
        ),
        if (manifest.postgresPort != null)
          IdentitySection(
            title: 'PostgreSQL',
            icon: AppIcons.disk,
            hint: t.setPostgresHint,
            child: SelectableText(
              '127.0.0.1:${manifest.postgresPort}',
              key: const Key('settings-postgres'),
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
            ),
          ),
      ],
    );
  }
}
