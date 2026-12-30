import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter/services.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/colors.dart';
import '../../../../core/platform/primary_shortcut.dart';
import '../../../../core/widgets/glass/glass_kit.dart';
import '../../../../core/widgets/heading_semantics.dart';

/// The top of a Kit panel (Identità, Descrizione, Regole, Memoria, Skill,
/// Impostazioni): a Lucide icon at 18 px, the title, the one-line hint that
/// says where the panel saves, and [trailing] at the end of the title row
/// (a research button, a «da pubspec.yaml» badge).
class ProjectPanelHeader extends StatelessWidget {
  final IconData icon;

  /// Instead of [icon] on the glass: a product's own sign, as it is.
  final Widget? art;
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
    this.art,
    this.hint,
    this.trailing,
  });

  /// Below this width the glass header puts [trailing] on a line of its own.
  static const double _narrow = 460;

  @override
  Widget build(BuildContext context) {
    if (GlassPane.of(context)) return _glass(context);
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

  /// The same words on the Kit's glass: a big sign, the title and what the
  /// panel is for beside it.
  Widget _glass(BuildContext context) => Padding(
    key: const ValueKey('panel-header'),
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < _narrow;
        final trailing = this.trailing;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                art ??
                    KitGlass(
                      radius: 23,
                      lit: true,
                      tone: KitTone.going,
                      child: SizedBox.square(
                        dimension: 46,
                        child: Icon(icon, size: 21, color: Colors.white),
                      ),
                    ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      HeadingSemantics(
                        level: 2,
                        child: Text(
                          title,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (hint != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            hint!,
                            style: TextStyle(
                              color: GlassInk.soft,
                              fontSize: 12,
                              height: 1.4,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (trailing != null && !narrow) ...[
                  const SizedBox(width: 12),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: constraints.maxWidth * 0.45,
                    ),
                    child: trailing,
                  ),
                ],
              ],
            ),
            if (trailing != null && narrow)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: trailing,
                ),
              ),
          ],
        );
      },
    ),
  );
}

/// A glass panel from top to bottom: the header and its notices scroll away
/// with the content, so a small window keeps its room for what is being
/// written, and [footer] (the save bar) stays where it is.
///
/// Either [content], one under the other, or [fill]: one thing as tall as
/// what is left (an editor), and never shorter than a few lines.
class ProjectPanelBody extends StatelessWidget {
  final List<Widget> top;
  final List<Widget> content;
  final Widget? fill;

  /// After [content], for a list that brings its own sliver (one that is
  /// put in order by hand).
  final List<Widget> slivers;
  final Widget? footer;
  final ScrollController? controller;

  const ProjectPanelBody({
    super.key,
    required this.top,
    this.content = const [],
    this.fill,
    this.slivers = const [],
    this.footer,
    this.controller,
  });

  static const _sides = EdgeInsets.fromLTRB(16, 0, 16, 12);

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(
        child: CustomScrollView(
          controller: controller,
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: top,
              ),
            ),
            if (content.isNotEmpty)
              SliverPadding(
                padding: _sides,
                sliver: SliverList.list(children: content),
              ),
            for (final sliver in slivers)
              SliverPadding(padding: _sides, sliver: sliver),
            if (fill case final fill?)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: _sides,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 180),
                    child: fill,
                  ),
                ),
              ),
          ],
        ),
      ),
      ?footer,
    ],
  );
}

/// The field at the foot of a list where the next entry is typed: a rule, a
/// fact, a link. The panel owns [controller], so what is typed and not yet
/// added counts as unsaved.
class PanelAddField extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode? focusNode;
  final String hint, addLabel;
  final VoidCallback? onAdd;

  /// Before the add button: where the entry goes.
  final Widget? choice;
  final Key? fieldKey, addKey;
  final int maxLines;

  const PanelAddField({
    super.key,
    required this.controller,
    required this.hint,
    required this.addLabel,
    required this.onAdd,
    this.focusNode,
    this.choice,
    this.fieldKey,
    this.addKey,
    this.maxLines = 1,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
    child: TextField(
      key: fieldKey,
      controller: controller,
      focusNode: focusNode,
      minLines: 1,
      maxLines: maxLines,
      textInputAction: TextInputAction.done,
      onSubmitted: onAdd == null ? null : (_) => onAdd!(),
      style: const TextStyle(fontSize: 13.5),
      decoration: InputDecoration(
        hintText: hint,
        prefixIcon: const Icon(AppIcons.add, size: 18),
        suffixIcon: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ?choice,
            IconButton(
              key: addKey,
              tooltip: addLabel,
              onPressed: onAdd,
              icon: const Icon(AppIcons.arrowUp, size: 18),
            ),
          ],
        ),
      ),
    ),
  );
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

  /// Back to what is saved: «Annulla modifiche», on while [dirty]. Null for a
  /// panel that has its own way back.
  final VoidCallback? onRevert;

  const ProjectPanelSaveBar({
    super.key,
    required this.dirty,
    required this.justSaved,
    required this.failedFile,
    required this.onSave,
    this.canSave,
    this.leading,
    this.onRevert,
  });

  @override
  Widget build(BuildContext context) {
    final status = ProjectPanelSaveStatus(
      justSaved: justSaved && !dirty,
      failedFile: failedFile,
    );
    final revert = onRevert;
    final buttons = [
      ?leading,
      if (revert != null && dirty)
        TextButton.icon(
          key: const ValueKey('panel-revert'),
          onPressed: revert,
          icon: const Icon(AppIcons.undo, size: 16),
          label: Text(context.l10n.panelRevert),
        ),
      FilledButton.icon(
        key: const ValueKey('panel-save'),
        onPressed: (canSave ?? dirty) ? onSave : null,
        icon: Icon(AppIcons.save, size: 16),
        label: Text(context.l10n.commonSave),
      ),
    ];
    if (GlassPane.of(context)) {
      return GlassBar(
        status: dirty && failedFile == null
            ? _UnsavedLine(text: context.l10n.panelUnsaved)
            : status,
        actions: buttons,
      );
    }
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          status,
          // A Wrap: with a narrow panel or a large text size the buttons go
          // on two lines instead of overflowing.
          Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: buttons,
          ),
        ],
      ),
    );
  }
}

/// «Modifiche non salvate», above the buttons of a glass panel.
class _UnsavedLine extends StatelessWidget {
  final String text;

  const _UnsavedLine({required this.text});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      children: [
        const Icon(AppIcons.edit, size: 14, color: GlassInk.warn),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            text,
            style: const TextStyle(color: GlassInk.warn, fontSize: 12),
          ),
        ),
      ],
    ),
  );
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
    final glass = GlassPane.of(context);
    final color = failed
        ? (glass ? GlassInk.danger : AppColors.systemRed)
        : (glass ? GlassInk.done : AppColors.systemGreen);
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
