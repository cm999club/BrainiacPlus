import 'package:material_ui/material_ui.dart';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import '../../../../core/services/project_kind.dart';
import '../../../../core/services/stack_detector.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/glass/glass_kit.dart';
import 'panel_chrome.dart';

/// What the Impostazioni panel shows for a project that has no
/// `project.json`: what was recognised and, when there is something to
/// adopt, «Usa questi comandi» — the same adoption the dashboard offers.
class SettingsWithoutManifest extends StatelessWidget {
  /// The stack the folder says it is, if any.
  final DetectedStack? detected;

  /// The Stack card for [detected], which the panel builds (it knows the
  /// probe's answers); null when nothing was recognised.
  final Widget? stackCard;

  /// The stack «Usa questi comandi» would adopt; null when there is none
  /// (nothing recognised, or Flutter, which keeps its own commands).
  final DetectedStack? offer;
  final bool busy;
  final bool failed;
  final VoidCallback onAdopt;

  const SettingsWithoutManifest({
    super.key,
    required this.detected,
    required this.stackCard,
    required this.offer,
    required this.busy,
    required this.failed,
    required this.onAdopt,
  });

  @override
  Widget build(BuildContext context) {
    final stack = offer;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ?stackCard,
        if (stack != null)
          ..._offerBlock(stack, context.l10n)
        else
          _nothingToAdopt(context.l10n),
      ],
    );
  }

  List<Widget> _offerBlock(DetectedStack stack, AppLocalizations t) => [
    GlassSection(
      title: t.setNoManifest,
      icon: AppIcons.terminal,
      hint: t.setNoManifestHint,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (label, cmd) in [
            (t.cmdRun, stack.run),
            (t.cmdBuild, stack.build),
            (t.cmdTest, stack.test),
            (t.cmdVerify, stack.verify),
          ])
            if (cmd != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  '$label: $cmd',
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                ),
              ),
        ],
      ),
    ),
    ProjectPanelSaveStatus(
      justSaved: false,
      failedFile: failed ? 'project.json' : null,
    ),
    Align(
      alignment: Alignment.centerRight,
      child: FilledButton.icon(
        key: const Key('settings-adopt'),
        onPressed: busy ? null : onAdopt,
        icon: Icon(AppIcons.check, size: 16),
        label: Text(busy ? t.setSaving : t.setAdopt),
      ),
    ),
  ];

  Widget _nothingToAdopt(AppLocalizations t) {
    final flutter = detected?.kind == ProjectKind.flutter;
    return GlassNotice(
      key: const Key('settings-no-manifest'),
      text: flutter ? t.setFlutterNoManifest : t.setNoStackLanguage,
      icon: AppIcons.info,
      color: GlassInk.going,
      margin: EdgeInsets.zero,
    );
  }
}
