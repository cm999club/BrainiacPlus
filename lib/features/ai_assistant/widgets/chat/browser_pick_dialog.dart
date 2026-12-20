import 'package:brainiac_plus/core/browser/browser_choice.dart';
import 'package:brainiac_plus/core/browser/chrome_profiles.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/widgets/dialogs/room_dialog.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/services/browser_choice_card.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/interaction_option_grid.dart';
import 'package:material_ui/material_ui.dart';

/// «Quale browser apro?» (spec 2026-12-20 browser-picker): il globo della
/// chat chiede ogni volta, con le stesse tessere della card «Dove lavoro?»
/// dello strumento `browser` (finestra dell'app, il tuo Chrome, Chrome di
/// BrainiacPlus). La scelta salvata per il progetto è segnata, così si
/// riconosce e si cambia con un clic.
///
/// Risponde la scelta, o null se la persona ha rinunciato.
Future<BrowserChoice?> showBrowserPickDialog(
  BuildContext context, {
  required BrowserChoice? current,
  required bool inProject,
  ChromeProfiles profiles = const ChromeProfiles(),
}) {
  final rows = browserChoiceOptions(profiles.list(), webviewReady: true);
  return showRoomDialog<BrowserChoice>(
    context,
    builder: (_) =>
        BrowserPickDialog(rows: rows, current: current, inProject: inProject),
  );
}

class BrowserPickDialog extends StatelessWidget {
  final List<({InteractionOption option, BrowserChoice choice})> rows;

  /// La scelta salvata per questo progetto (o la chat libera), se c'è.
  final BrowserChoice? current;
  final bool inProject;

  const BrowserPickDialog({
    super.key,
    required this.rows,
    required this.current,
    required this.inProject,
  });

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final question = InteractionQuestion(
      header: kBrowserChoiceHeader,
      question: kBrowserChoiceQuestion,
      options: [for (final r in rows) r.option],
      groups: browserChoiceGroups(rows),
      allowText: false,
    );
    final picked = [
      for (final r in rows)
        if (r.choice == current) r.option.label,
    ];
    return RoomDialog(
      key: const ValueKey('browser.pick'),
      title: l.browserPickTitle,
      subtitle: inProject
          ? l.browserPickSubtitleProject
          : l.browserPickSubtitleChat,
      icon: AppIcons.globe,
      size: RoomDialogSize.wide,
      tight: true,
      maxHeight: 640,
      body: [
        InteractionOptionGrid(
          question: question,
          picked: picked,
          enabled: true,
          onPick: (label) {
            final choice = rows
                .where((r) => r.option.label == label)
                .map((r) => r.choice)
                .firstOrNull;
            if (choice != null) roomClose(context, choice);
          },
        ),
      ],
      cancel: RoomAction(
        key: const ValueKey('browser.pick.cancel'),
        label: l.browserPickCancel,
        tone: RoomActionTone.plain,
        onPressed: () => roomClose(context),
      ),
    );
  }
}
