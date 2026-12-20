import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter/services.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/colors.dart';
import '../../../../core/platform/primary_shortcut.dart';
import '../../../../core/widgets/heading_semantics.dart';

/// The top of a Kit panel (Identità, Descrizione, Regole, Memoria, Skill,
/// Impostazioni): a Lucide icon at 18 px, the title, the one-line hint that
/// says where the panel saves, and [trailing] at the end of the title row
/// (a research button, a «da pubspec.yaml» badge).
class ProjectPanelHeader extends StatelessWidget {
  final IconData icon;
  final String title;

  /// The line under the title: what the panel is for and the file it writes.
  final String? hint;

  /// At the end of the title row, at most [_trailingShare] of its width: a
  /// badge in it should ellipsize (a `Flexible` with a one-line `Text`).
  final Widget? trailing;

  static const double _trailingShare = 0.6;

  const ProjectPanelHeader({
    super.key,
    required this.icon,
    required this.title,
    this.hint,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const ValueKey('panel-header'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(12, 10, 12, hint == null ? 8 : 2),
          // The trailing widget keeps its own width up to this share of the
          // row; the title (cut with an ellipsis) has the rest, so neither a
          // long title nor a long badge pushes the row past the panel.
          child: LayoutBuilder(
            builder: (context, constraints) => Row(
              children: [
                Icon(icon, size: 18),
                const SizedBox(width: 8),
                // The title a screen reader jumps to: level 2, under the
                // page's own.
                Expanded(
                  child: HeadingSemantics(
                    level: 2,
                    child: Text(
                      title,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
                if (trailing != null)
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: constraints.maxWidth * _trailingShare,
                    ),
                    child: trailing,
                  ),
              ],
            ),
          ),
        ),
        if (hint != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Text(
              hint!,
              style: const TextStyle(
                color: AppColors.textTertiary,
                fontSize: 11,
              ),
            ),
          ),
      ],
    );
  }
}

/// The bar under a Kit panel's body: how the last write went, whatever the
/// panel puts beside «Salva» ([leading]: «Applica al progetto ▸», «Ripristina
/// dalla ricetta», «Annulla»; it may be a `Wrap` of its own, so a narrow panel
/// breaks it) and «Salva» itself.
///
/// - [dirty] is «the draft differs from what is saved» — the same notion a
///   panel gives the dirty guard when it closes. It is what hides «Salvato».
/// - «Salva» is on when [dirty], unless [canSave] says otherwise: [canSave]
///   is for a panel that knows more (a form that is not valid is dirty but
///   cannot be saved; a new project's defaults are not dirty but may be
///   saved as they are). Left out, it is [dirty]. A write that failed leaves
///   the draft unsaved, so the panel keeps it dirty; the bar does not turn
///   «Salva» on by itself (that would save a draft the panel's own check
///   refuses).
/// - [justSaved] and not [dirty]: «Salvato», with a check. An edit after the
///   save clears [justSaved] in the panel, and the line goes.
/// - [failedFile]: «Non sono riuscito a scrivere `file`» in the error colour,
///   instead of «Salvato».
///
/// Ctrl+S is [ProjectPanelSaveShortcut]'s, around the panel's body.
class ProjectPanelSaveBar extends StatelessWidget {
  final bool dirty;

  /// Whether «Salva» is on, when that is not simply [dirty].
  final bool? canSave;
  final bool justSaved;

  /// The file the last save could not write, as the panel names it; null when
  /// the last save did not fail.
  final String? failedFile;
  final VoidCallback onSave;

  /// Before «Salva», on the same line.
  final Widget? leading;

  const ProjectPanelSaveBar({
    super.key,
    required this.dirty,
    required this.justSaved,
    required this.failedFile,
    required this.onSave,
    this.canSave,
    this.leading,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ProjectPanelSaveStatus(
            justSaved: justSaved && !dirty,
            failedFile: failedFile,
          ),
          // A Wrap: with a narrow panel or a large text size the buttons go
          // on two lines instead of overflowing.
          Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: [
              ?leading,
              FilledButton.icon(
                key: const ValueKey('panel-save'),
                onPressed: (canSave ?? dirty) ? onSave : null,
                icon: Icon(AppIcons.save, size: 16),
                label: Text(context.l10n.commonSave),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// «Salvato», or the file that could not be written; nothing when neither.
/// [ProjectPanelSaveBar] shows it above the buttons; a panel with no «Salva»
/// of its own (the one that adopts a stack) shows it by itself.
class ProjectPanelSaveStatus extends StatelessWidget {
  final bool justSaved;
  final String? failedFile;

  const ProjectPanelSaveStatus({
    super.key,
    required this.justSaved,
    required this.failedFile,
  });

  @override
  Widget build(BuildContext context) {
    final failed = failedFile != null;
    if (!failed && !justSaved) return const SizedBox.shrink();
    final color = failed ? AppColors.systemRed : AppColors.systemGreen;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Icon(
            failed ? AppIcons.error : AppIcons.checkCircle,
            size: 15,
            color: color,
          ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              failed
                  ? context.l10n.panelWriteFailed(failedFile ?? '')
                  : context.l10n.panelSaved,
              style: TextStyle(color: color, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

/// Ctrl+S saves, from any field of the panel: wrap the panel's body in this.
/// It answers only while [enabled] — the condition that turns «Salva» on —
/// and otherwise lets the key go up to whoever listens above. Holding the
/// keys down saves once.
class ProjectPanelSaveShortcut extends StatelessWidget {
  final bool enabled;
  final VoidCallback onSave;
  final Widget child;

  const ProjectPanelSaveShortcut({
    super.key,
    required this.enabled,
    required this.onSave,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: enabled
          ? {
              primaryActivator(LogicalKeyboardKey.keyS, includeRepeats: false):
                  onSave,
            }
          : const <ShortcutActivator, VoidCallback>{},
      child: child,
    );
  }
}
