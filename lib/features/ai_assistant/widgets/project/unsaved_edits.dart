import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/colors.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../settings/providers/extended_settings_provider.dart';

/// What the panels with an editor (Identità, Descrizione, Regole, Memoria,
/// Skill, Sottoagenti, Impostazioni) tell the screen that holds them: whether
/// the user has typed something the files do not have yet. The screen hands
/// each panel a `ValueNotifier<bool>` (its `dirty` parameter) and asks it
/// before it closes the panel's window or leaves the page; see
/// [confirmDiscardEdits].
///
/// A panel mixes this in, names its notifier and has a `hasUnsavedEdits`
/// (draft ≠ saved — the answer «Salva» and the bar under the fields use).
///
/// The notifier moves **with the edit**: every `setState` of the panel tells
/// it, in the same call, so a close that comes before the next frame — a key
/// event, a click, a script — still finds the answer. A panel whose text
/// changes without a `setState` (the skills editor, which only listens to its
/// controllers) calls [reportUnsavedEdits] from that listener. Every build
/// calls it too, as a net for a change that came by neither path; there the
/// write has to wait for the end of the frame.
mixin ReportsUnsavedEdits<T extends StatefulWidget> on State<T> {
  /// Where the screen wants to hear it; null when nobody asked.
  ValueNotifier<bool>? get unsavedEditsNotifier;

  /// Whether the panel holds something the files do not.
  bool get hasUnsavedEdits;

  bool _latest = false;
  bool _scheduled = false;

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    reportUnsavedEdits(hasUnsavedEdits);
  }

  /// Tells the notifier [unsaved], when that is not what it already says.
  ///
  /// At once, unless a build is under way (the notifier's listeners may be
  /// widgets, and a build must not mark another widget dirty): then at the
  /// end of the frame, and only the last answer of the frame.
  void reportUnsavedEdits(bool unsaved) {
    final notifier = unsavedEditsNotifier;
    if (notifier == null) return;
    _latest = unsaved;
    final building =
        SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks;
    if (!building) {
      notifier.value = unsaved;
      return;
    }
    if (_scheduled || notifier.value == unsaved) return;
    _scheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted) return;
      // The notifier may have been swapped, or already be right: setting an
      // equal value tells nobody.
      unsavedEditsNotifier?.value = _latest;
    });
  }
}

/// «Il pannello Regole ha modifiche non salvate.», or the plural for
/// several: «I pannelli Regole e Memoria hanno modifiche non salvate.»
String unsavedPanelsMessage(List<String> panels, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  if (panels.length == 1) return t.unsavedOne(panels.single);
  final head = panels.sublist(0, panels.length - 1).join(', ');
  return t.unsavedMany(head, panels.last);
}

/// The question before something with unsaved edits goes — a panel's window,
/// or the whole page with several panels open: «Scartare le modifiche?»,
/// naming the [panels] (Regole, Skill…). True when the user chose «Scarta»;
/// «Annulla», a tap outside and Esc all keep what is there.
///
/// [message], when given, says what would be lost in place of the panels'
/// sentence: an editor that is not a panel (the automations' one) would
/// otherwise read «Il pannello dell'automazione».
///
/// Dressed like the other dialogs of the Kit (the review, the wizard): the
/// HUD's background and frame, a Lucide icon, the error colour on the button
/// that destroys. It appears at once, without the fade, when the system asks
/// for reduced motion or the app's power save is on, like every other
/// animation of the app.
Future<bool> confirmDiscardEdits(
  BuildContext context, {
  List<String> panels = const [],
  String? message,
}) async {
  assert(
    message != null || panels.isNotEmpty,
    'Say what would be lost: name the panels, or pass a message.',
  );
  final still =
      MediaQuery.disableAnimationsOf(context) || _powerSaveOn(context);
  final discard = await showDialog<bool>(
    context: context,
    animationStyle: still ? AnimationStyle.noAnimation : null,
    builder: (dialogContext) => Dialog(
      backgroundColor: HudTheme.background,
      insetPadding: const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: HudTheme.accent.withValues(alpha: 0.35)),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(AppIcons.warning, size: 18, color: HudTheme.amber),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      context.l10n.unsavedTitle,
                      style: TextStyle(
                        color: AppColors.textPrimaryDark,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                message ?? unsavedPanelsMessage(panels, context.l10n),
                style: const TextStyle(
                  color: AppColors.textSecondaryDark,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    key: const Key('discard-cancel'),
                    onPressed: () => Navigator.of(dialogContext).pop(false),
                    child: Text(context.l10n.commonCancel),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const Key('discard-confirm'),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.systemRed,
                    ),
                    onPressed: () => Navigator.of(dialogContext).pop(true),
                    child: Text(context.l10n.unsavedDiscard),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
  return discard ?? false;
}

/// Whether the app's power save is on. Asked of the nearest ProviderScope,
/// when there is one: the question also opens from places that have none
/// (a bare `MaterialApp` in a test), and there it only follows the system.
bool _powerSaveOn(BuildContext context) {
  final scope = context
      .getElementForInheritedWidgetOfExactType<UncontrolledProviderScope>()
      ?.widget;
  if (scope is! UncontrolledProviderScope) return false;
  return scope.container.read(extendedSettingsProvider).powerSaveEnabled;
}
