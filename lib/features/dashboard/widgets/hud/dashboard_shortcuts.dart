import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../../../core/config/feature_flags.dart';
import '../../../../core/navigation/navigation_service.dart';
import '../../../../core/theme/app_theme.dart';
import 'hud_theme.dart';
import '../../../../core/platform/primary_shortcut.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// One keyboard shortcut of the dashboard, described for the help sheet.
typedef ShortcutEntry = ({String keys, String action});

/// Ctrl+J, «Automazioni»: nel foglio d'aiuto solo con l'area accesa. Un
/// tasto promesso che porta a una schermata messa da parte sarebbe una
/// promessa a vuoto.
const ShortcutEntry automationsShortcut = (
  keys: 'Ctrl+J',
  action: 'Automazioni',
);

/// What the shell answers to, on every tab. Kept next to
/// [dashboardShortcuts] so the help sheet can never list a shortcut that
/// does not exist.
///
/// Ctrl+B only joined the list once the bindings were hoisted out of the
/// dashboard: while they lived inside it, a shortcut promised here was
/// dead the moment you opened Settings.
List<ShortcutEntry> get dashboardShortcutList => dashboardShortcutEntries(
  automations: isTabEnabled(NavigationService.tabAutomation),
);

/// [dashboardShortcutList] con l'area automazioni accesa o spenta: l'elenco
/// cambia con l'area, e i test chiedono tutti e due, qualunque cosa dica il
/// flag.
List<ShortcutEntry> dashboardShortcutEntries({required bool automations}) => [
  (keys: 'Ctrl+K', action: 'Scrivi al Core'),
  (keys: 'Ctrl+L', action: 'Apri o chiudi la conversazione'),
  (keys: 'Ctrl+B', action: 'Apri il menu'),
  (
    keys: 'Esc',
    action: 'Esci dalla modifica della plancia o dalla conversazione',
  ),
  (keys: 'Ctrl+Shift+A', action: 'Agenti in background'),
  (keys: 'Ctrl+,', action: 'Impostazioni'),
  if (automations) automationsShortcut,
  (keys: 'Ctrl+Shift+P', action: 'Personalizza plancia'),
  (keys: 'Ctrl+Z', action: 'Annulla una modifica della plancia'),
  (keys: 'Ctrl+M', action: 'Detta a voce (nella chat)'),
  (keys: 'Ctrl+N', action: 'Nuovo progetto'),
  (keys: 'Ctrl+/', action: 'Queste scorciatoie'),
];

/// Il testo di [entry] nella lingua dell'interfaccia: `action` resta
/// italiano perché fa da chiave (vedi `shortcutFor`).
String shortcutActionText(ShortcutEntry entry, AppLocalizations t) {
  final id = switch (entry.keys) {
    'Ctrl+K' => 'k',
    'Ctrl+L' => 'l',
    'Ctrl+B' => 'b',
    'Esc' => 'esc',
    'Ctrl+Shift+A' => 'a',
    'Ctrl+,' => 'comma',
    'Ctrl+J' => 'j',
    'Ctrl+Shift+P' => 'p',
    'Ctrl+Z' => 'z',
    'Ctrl+M' => 'm',
    'Ctrl+N' => 'n',
    'Ctrl+/' => 'slash',
    _ => null,
  };
  return id == null ? entry.action : t.scAction(id);
}

/// I tasti della shell. [openAutomations] è Ctrl+J, legato solo se c'è: la
/// shell lo passa finché l'area automazioni è accesa.
Map<ShortcutActivator, VoidCallback> dashboardShortcuts({
  required VoidCallback focusComposer,
  required VoidCallback openChats,
  required VoidCallback openSidebar,
  required VoidCallback closeChat,
  required VoidCallback openAgents,
  required VoidCallback openSettings,
  required VoidCallback customize,
  required VoidCallback showHelp,
  required VoidCallback newProject,
  VoidCallback? openAutomations,
}) => {
  primaryActivator(LogicalKeyboardKey.keyK): focusComposer,
  primaryActivator(LogicalKeyboardKey.keyL): openChats,
  primaryActivator(LogicalKeyboardKey.keyB): openSidebar,
  const SingleActivator(LogicalKeyboardKey.escape): closeChat,
  primaryActivator(LogicalKeyboardKey.keyA, shift: true): openAgents,
  primaryActivator(LogicalKeyboardKey.comma): openSettings,
  primaryActivator(LogicalKeyboardKey.keyP, shift: true): customize,
  primaryActivator(LogicalKeyboardKey.slash): showHelp,
  primaryActivator(LogicalKeyboardKey.keyN): newProject,
  primaryActivator(LogicalKeyboardKey.keyJ): ?openAutomations,
};

/// I tasti della chat e dei suoi campi, per la seconda parte del foglio:
/// li tengono il composer (`chat_input_bar.dart`), la chat
/// (`ai_chat_panel.dart`) e l'editor dei file, non la shell.
List<(String, String)> chatShortcutRows(AppLocalizations t) => [
  ('Enter', t.scChatSend),
  ('Shift+Enter', t.scChatNewline),
  ('Ctrl+Z', t.scChatUndo),
  ('Ctrl+Shift+Z', t.scChatRedo.withKeys),
  ('↑', t.scChatRecall),
  ('@  /', t.scChatMention),
  ('Ctrl+F', t.scChatSearch),
  ('Ctrl+S', t.scChatSave),
];

Widget _shortcutRow(String keys, String action) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 5),
  child: Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Container(
        width: 120,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          keys.withKeys,
          style: const TextStyle(
            fontFamily: 'monospace',
            fontSize: 12,
            color: HudTheme.accent,
          ),
        ),
      ),
      const SizedBox(width: 12),
      Expanded(child: Text(action)),
    ],
  ),
);

/// The list of shortcuts, in a dialog: quelli di ogni scheda, poi quelli
/// della chat.
Future<void> showShortcutsHelp(BuildContext context) => showDialog<void>(
  context: context,
  // Lo sfondo è scuro qualunque sia il tema del sistema: le parole pure.
  builder: (context) => Theme(
    data: AppTheme.darkTheme,
    child: AlertDialog(
      backgroundColor: HudTheme.background,
      title: Text(context.l10n.scTitle),
      content: SizedBox(
        width: 380,
        // Scrolls on a short window instead of overflowing.
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final entry in dashboardShortcutList)
                _shortcutRow(
                  entry.keys,
                  shortcutActionText(entry, context.l10n),
                ),
              Padding(
                padding: const EdgeInsets.only(top: 14, bottom: 4),
                child: Text(
                  context.l10n.scChatCaps,
                  style: TextStyle(
                    color: HudTheme.violetSoft,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.4,
                  ),
                ),
              ),
              for (final (keys, action) in chatShortcutRows(context.l10n))
                _shortcutRow(keys, action),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.commonClose),
        ),
      ],
    ),
  ),
);
