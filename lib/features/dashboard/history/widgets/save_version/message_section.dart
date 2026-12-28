/// The name and the details of a version, proposed by the local model and
/// always the person's to change (spec 2026-12-27-save-version §1).
library;

import 'package:material_ui/material_ui.dart';

import '../../../../../core/l10n/l10n.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../widgets/hud/hud_theme.dart';
import '../history_style.dart';

class MessageSection extends StatelessWidget {
  const MessageSection({
    super.key,
    required this.title,
    required this.details,
    required this.writing,
    required this.silent,
    required this.onTyped,
    required this.onRewrite,
    required this.onStop,
    required this.onRestore,
    required this.onSubmit,
    this.enabled = true,
  });

  final TextEditingController title;
  final TextEditingController details;

  /// The model is writing.
  final bool writing;

  /// The model did not answer: the person writes.
  final bool silent;
  final VoidCallback onTyped;

  /// Null when there is nothing to describe.
  final void Function({bool shorter, bool italian})? onRewrite;
  final VoidCallback onStop;

  /// Puts back the text the model replaced; null when there is none.
  final VoidCallback? onRestore;
  final VoidCallback onSubmit;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    InputDecoration look(String label, String hint) => InputDecoration(
      isDense: true,
      labelText: label,
      hintText: hint,
      hintStyle: TextStyle(color: kTextDim),
      alignLabelWithHint: true,
      filled: true,
      fillColor: Colors.white.withValues(alpha: 0.05),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: kLine),
      ),
    );
    Widget chip(String key, String label, VoidCallback? onPressed) =>
        ActionChip(
          key: ValueKey(key),
          label: Text(label),
          labelStyle: const TextStyle(color: kText, fontSize: 12.5),
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          onPressed: enabled && !writing ? onPressed : null,
        );
    final ask = onRewrite;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const ValueKey('hist.save.message'),
          controller: title,
          enabled: enabled,
          onChanged: (_) => onTyped(),
          onSubmitted: (_) => onSubmit(),
          style: const TextStyle(
            color: kText,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
          decoration: look(
            writing ? l10n.historyWritingMessage : l10n.saveVName,
            l10n.saveVNameHint,
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          key: const ValueKey('hist.save.details'),
          controller: details,
          enabled: enabled,
          minLines: 2,
          maxLines: 6,
          onChanged: (_) => onTyped(),
          style: const TextStyle(color: kText, fontSize: 13.5, height: 1.4),
          decoration: look(l10n.saveVDetails, l10n.saveVDetailsHint),
        ),
        const SizedBox(height: 8),
        if (silent)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              key: const ValueKey('hist.save.silent'),
              children: [
                const Icon(AppIcons.info, size: 14, color: HudTheme.amber),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l10n.saveVModelSilent,
                    style: const TextStyle(color: kText, fontSize: 12.5),
                  ),
                ),
              ],
            ),
          ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            chip(
              'hist.save.rewrite',
              l10n.historyRewrite,
              ask == null ? null : () => ask(),
            ),
            chip(
              'hist.save.shorter',
              l10n.historyShorter,
              ask == null ? null : () => ask(shorter: true),
            ),
            chip(
              'hist.save.italian',
              l10n.historyInItalian,
              ask == null ? null : () => ask(italian: true),
            ),
            if (writing)
              TextButton(
                key: const ValueKey('hist.save.stop'),
                onPressed: onStop,
                child: Text(l10n.commonStop),
              )
            else if (onRestore != null)
              TextButton.icon(
                key: const ValueKey('hist.save.restore'),
                onPressed: enabled ? onRestore : null,
                icon: const Icon(AppIcons.undo, size: 14),
                label: Text(l10n.saveVRestoreText),
              ),
          ],
        ),
      ],
    );
  }
}
