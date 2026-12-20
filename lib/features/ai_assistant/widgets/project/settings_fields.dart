import 'package:material_ui/material_ui.dart';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import '../../../../core/services/manifest_form.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/colors.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import 'identity_section.dart';

/// A text controller that paints every `{port}` in the accent colour, so
/// the user sees which parts of a command follow the project's port.
class PortHighlightController extends TextEditingController {
  PortHighlightController({super.text});

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    // While an input method is composing, its own underline wins.
    if (withComposing && value.composing.isValid) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final spans = <TextSpan>[];
    var from = 0;
    for (final m in RegExp(RegExp.escape(portPlaceholder)).allMatches(text)) {
      if (m.start > from) {
        spans.add(TextSpan(text: text.substring(from, m.start)));
      }
      spans.add(
        TextSpan(
          text: m.group(0),
          style: const TextStyle(
            color: HudTheme.accent,
            fontWeight: FontWeight.w700,
          ),
        ),
      );
      from = m.end;
    }
    if (from < text.length) spans.add(TextSpan(text: text.substring(from)));
    return TextSpan(style: style, children: spans);
  }
}

/// A one-line field of the form: monospace, with the warning or the refusal
/// the panel has for it under it.
class SettingsCommandField extends StatelessWidget {
  /// `run` → key `settings-run`, `settings-run-warning`, `settings-run-blocked`.
  final String name;
  final String label;
  final TextEditingController controller;
  final String? hint;
  final String? error;

  /// Said but not forbidden: the command is still saved.
  final String? warning;

  /// Why the guard will not offer this command.
  final String? blocked;
  final ValueChanged<String> onChanged;
  final TextInputType? keyboardType;

  const SettingsCommandField({
    super.key,
    required this.name,
    required this.label,
    required this.controller,
    required this.onChanged,
    this.hint,
    this.error,
    this.warning,
    this.blocked,
    this.keyboardType,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: Key('settings-$name'),
            controller: controller,
            onChanged: onChanged,
            keyboardType: keyboardType,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
            decoration: identityInputDecoration(
              label: label,
              hint: hint,
              error: error,
            ),
          ),
          if (warning != null)
            SettingsHint(key: Key('settings-$name-warning'), text: warning!),
          if (blocked != null)
            SettingsHint(
              key: Key('settings-$name-blocked'),
              text: context.l10n.setCommandBlocked(blocked!),
            ),
        ],
      ),
    );
  }
}

/// «project.json è cambiato fuori dal pannello», with the way out: «Ricarica
/// dal file» drops the draft and shows the file.
class SettingsFileMovedNotice extends StatelessWidget {
  final VoidCallback onReload;

  const SettingsFileMovedNotice({super.key, required this.onReload});

  @override
  Widget build(BuildContext context) {
    const color = AppColors.systemOrange;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      padding: const EdgeInsets.fromLTRB(8, 4, 4, 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(AppIcons.warning, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              context.l10n.setFileMoved,
              style: TextStyle(fontSize: 12),
            ),
          ),
          TextButton(
            key: const Key('settings-reload'),
            onPressed: onReload,
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              textStyle: const TextStyle(fontSize: 12),
            ),
            child: Text(context.l10n.setReloadFromFile),
          ),
        ],
      ),
    );
  }
}

/// A small amber note under a field.
class SettingsHint extends StatelessWidget {
  final String text;

  const SettingsHint({super.key, required this.text});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 4, left: 2),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(AppIcons.warning, size: 13, color: HudTheme.amber),
        ),
        const SizedBox(width: 5),
        Expanded(
          child: Text(
            text,
            style: TextStyle(color: HudTheme.amber, fontSize: 11),
          ),
        ),
      ],
    ),
  );
}

/// A labelled switch row of the form.
class SettingsSwitchRow extends StatelessWidget {
  final Key switchKey;
  final String title;
  final String hint;
  final bool value;
  final ValueChanged<bool> onChanged;

  const SettingsSwitchRow({
    super.key,
    required this.switchKey,
    required this.title,
    required this.hint,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontSize: 12.5)),
              Text(
                hint,
                style: const TextStyle(
                  color: AppColors.textTertiary,
                  fontSize: 11,
                ),
              ),
            ],
          ),
        ),
        Switch(key: switchKey, value: value, onChanged: onChanged),
      ],
    );
  }
}
