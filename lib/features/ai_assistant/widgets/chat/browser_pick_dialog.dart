import 'package:brainiac_plus/core/browser/browser_choice.dart';
import 'package:brainiac_plus/core/browser/chrome_profiles.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/providers/chrome_link_provider.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/widgets/dialogs/room_dialog.dart';
import 'package:brainiac_plus/core/widgets/glass/glass_kit.dart';
import 'package:brainiac_plus/features/ai_assistant/services/browser_choice_card.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chrome_link_guide.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/interaction_option_grid.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// Dove si scarica Chrome.
final kChromeDownload = Uri.parse('https://www.google.com/chrome/');

/// «Quale Chrome apro?» (spec 2026-12-30 browser-own-chrome): il globo della
/// chat chiede ogni volta quale profilo, con le stesse tessere della card
/// «Dove lavoro?». La scelta salvata è segnata; i tasti 1-9 scelgono; sotto,
/// se l'agente ci si può già collegare. Senza Chrome dice come averlo.
///
/// Risponde la scelta, o null se la persona ha rinunciato.
Future<EverydayChrome?> showBrowserPickDialog(
  BuildContext context, {
  required BrowserChoice? current,
  required bool inProject,
  ChromeProfiles profiles = const ChromeProfiles(),
}) {
  final found = profiles.list();
  final rows = browserChoiceOptions(
    found,
    installed: found.isEmpty
        ? ProviderScope.containerOf(
            context,
            listen: false,
          ).read(everydayLinkProvider).installed()
        : const {},
  );
  return showRoomDialog<EverydayChrome>(
    context,
    builder: (_) =>
        BrowserPickDialog(rows: rows, current: current, inProject: inProject),
  );
}

class BrowserPickDialog extends StatelessWidget {
  final List<BrowserChoiceRow> rows;

  /// La scelta salvata per questo progetto (o la chat libera), se c'è.
  final BrowserChoice? current;
  final bool inProject;

  const BrowserPickDialog({
    super.key,
    required this.rows,
    required this.current,
    required this.inProject,
  });

  static const _digits = [
    (LogicalKeyboardKey.digit1, LogicalKeyboardKey.numpad1),
    (LogicalKeyboardKey.digit2, LogicalKeyboardKey.numpad2),
    (LogicalKeyboardKey.digit3, LogicalKeyboardKey.numpad3),
    (LogicalKeyboardKey.digit4, LogicalKeyboardKey.numpad4),
    (LogicalKeyboardKey.digit5, LogicalKeyboardKey.numpad5),
    (LogicalKeyboardKey.digit6, LogicalKeyboardKey.numpad6),
    (LogicalKeyboardKey.digit7, LogicalKeyboardKey.numpad7),
    (LogicalKeyboardKey.digit8, LogicalKeyboardKey.numpad8),
    (LogicalKeyboardKey.digit9, LogicalKeyboardKey.numpad9),
  ];

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final mine = rows.where((r) => r.choice == current).firstOrNull;
    return RoomDialog(
      key: const ValueKey('browser.pick'),
      title: l.browserPickTitle,
      subtitle: rows.isEmpty
          ? null
          : inProject
          ? l.browserPickSubtitleProject
          : l.browserPickSubtitleChat,
      icon: AppIcons.globe,
      size: RoomDialogSize.wide,
      maxHeight: 640,
      body: [
        Theme(
          data: glassTheme(Theme.of(context)),
          child: rows.isEmpty
              ? GlassEmpty(
                  key: const ValueKey('browser.pick.none'),
                  icon: AppIcons.globe,
                  title: l.browserPickNoneTitle,
                  text: l.browserPickNoneText,
                  actions: [
                    GlassButton(
                      key: const ValueKey('browser.pick.get'),
                      label: l.browserPickNoneGet,
                      icon: AppIcons.externalLink,
                      primary: true,
                      onPressed: () => launchUrl(
                        kChromeDownload,
                        mode: LaunchMode.externalApplication,
                      ),
                    ),
                  ],
                )
              : CallbackShortcuts(
                  bindings: {
                    for (final (i, r) in rows.take(_digits.length).indexed) ...{
                      SingleActivator(_digits[i].$1): () =>
                          roomClose(context, r.choice),
                      SingleActivator(_digits[i].$2): () =>
                          roomClose(context, r.choice),
                    },
                  },
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(height: 6),
                      InteractionOptionGrid(
                        // Pochi profili: una riga intera ciascuno, con
                        // l'email per esteso.
                        tileWidth: rows.length <= 4
                            ? 400
                            : InteractionOptionGrid.minTileWidth,
                        question: browserChoiceQuestion(rows),
                        picked: [?mine?.option.label],
                        enabled: true,
                        onPick: (label) => roomClose(
                          context,
                          rows
                              .firstWhere((r) => r.option.label == label)
                              .choice,
                        ),
                      ),
                      const SizedBox(height: 6),
                      ChromeLinkStrip(choice: (mine ?? rows.first).choice),
                    ],
                  ),
                ),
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
