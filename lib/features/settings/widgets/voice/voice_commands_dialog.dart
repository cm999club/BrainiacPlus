import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/colors.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart';
import '../../../workspace3d/guide/room_guide.dart' show dialogOpenWords;
import '../settings_text.dart';

/// Il tasto che fa ascoltare il Core, scritto come lo legge
/// `features/voice/voice_key.dart`: lì il gestore guarda il tasto Comando
/// sul Mac e Ctrl altrove, quindi qui ⌘M sul Mac e Ctrl+M su Linux e
/// Windows.
///
/// Non `primaryLabel` di `core/platform/primary_shortcut.dart`: per la M
/// quella dice Ctrl anche sul Mac (⌘M è del menu di sistema), mentre il
/// gestore della voce ascolta ⌘M. Il nome segue chi ascolta il tasto.
String voiceKeyLabel() =>
    defaultTargetPlatform == TargetPlatform.macOS ? '⌘M' : 'Ctrl+M';

/// Una scorciatoia della voce: il gesto (un tasto, una parola, un pulsante
/// della chat) e cosa fa.
@immutable
class VoiceShortcut {
  /// Il segno del gesto: la tastiera per i tasti, l'orecchio per il nome;
  /// per i pulsanti della chat l'icona del pulsante, al posto dell'emoji
  /// che la scheda Voce scriveva («Tieni premuto 🎤», «🔊 sul messaggio»).
  final IconData icon;

  /// Il gesto come si legge accanto all'icona.
  final String keys;

  /// Il gesto come lo sente Orca, quando l'icona dice una parola che
  /// [keys] non scrive. Null: [keys].
  final String? spokenKeys;

  /// Cosa fa.
  final String what;

  const VoiceShortcut({
    required this.icon,
    required this.keys,
    this.spokenKeys,
    required this.what,
  });

  /// La riga intera per Orca: il gesto, poi cosa fa.
  String get spoken => '${spokenKeys ?? keys}: $what';
}

/// Le scorciatoie della voce, nell'ordine e con le frasi che la scheda Voce
/// mostrava in linea fino al 2026-11-19; il tasto della dettatura col nome
/// della piattaforma ([voiceKeyLabel]).
List<VoiceShortcut> voiceShortcuts([AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  return [
    VoiceShortcut(
      icon: AppIcons.keyboard,
      keys: voiceKeyLabel(),
      // Diceva «da qualsiasi punto della chat»: dalla voce ovunque (P5) il
      // tasto ascolta in ogni sezione, e il router manda le parole a una
      // domanda in attesa, a un comando della schermata o alla chat.
      what: t.vcKeyWhat,
    ),
    VoiceShortcut(icon: AppIcons.keyboard, keys: 'Esc', what: t.vcEscWhat),
    VoiceShortcut(
      icon: AppIcons.mic,
      keys: t.vcHold,
      spokenKeys: t.vcHoldSpoken,
      what: t.vcHoldWhat,
    ),
    VoiceShortcut(icon: AppIcons.ear, keys: '«Brainiac …»', what: t.vcWakeWhat),
    VoiceShortcut(
      icon: AppIcons.speaker,
      keys: t.vcOnMessage,
      spokenKeys: t.vcSpeakerSpoken,
      what: t.vcSpeakerWhat,
    ),
  ];
}

/// Quello che Orca sente all'apertura del dialogo: il nome e «Esc chiude.»
/// come ogni dialogo della stanza ([dialogOpenWords]), poi ogni scorciatoia,
/// il gesto e cosa fa ([VoiceShortcut.spoken]).
String voiceCommandsOpenWords([AppLocalizations? l10n]) => [
  dialogOpenWords((l10n ?? italianL10n).vcTitle),
  for (final shortcut in voiceShortcuts(l10n)) shortcut.spoken,
].join(' ');

/// Apre «Come si parla al Core» (Impostazioni → Voce, gruppo COMANDI).
Future<void> showVoiceCommandsDialog(BuildContext context) =>
    showRoomDialog<void>(context, builder: (_) => const VoiceCommandsDialog());

/// Le scorciatoie della voce in un dialogo della stanza, invece di un
/// blocco sempre aperto in fondo alla scheda Voce: servono la prima volta,
/// poi si sanno.
///
/// Sta sul pannello dei dialoghi ([RoomDialog]), lo stesso nei due temi:
/// ogni testo dice il suo colore, perché quello del tema chiaro sarebbe il
/// grigio scuro delle pagine bianche. Esc, il clic fuori, ✕ e «Chiudi» lo
/// chiudono; all'apertura il fuoco va su «Chiudi», e alla chiusura torna a
/// chi l'ha aperto.
class VoiceCommandsDialog extends StatefulWidget {
  /// Il nome del dialogo e della riga che lo apre.
  static const title = 'Come si parla al Core';

  const VoiceCommandsDialog({super.key});

  @override
  State<VoiceCommandsDialog> createState() => _VoiceCommandsDialogState();
}

class _VoiceCommandsDialogState extends State<VoiceCommandsDialog> {
  final _close = FocusNode(debugLabel: 'voiceCommands.close');

  @override
  void initState() {
    super.initState();
    // Le scorciatoie non prendono il fuoco, e su Linux Orca legge solo il
    // nodo a fuoco e gli annunci: col solo «Come si parla al Core. Esc
    // chiude.» il dialogo, fatto per dirle, restava muto (il Tab va fra ✕ e
    // «Chiudi»). Come gli Avvisi della stanza: chi apre annuncia il
    // contenuto, una volta.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) roomSay(context, voiceCommandsOpenWords(context.l10n));
    });
  }

  @override
  void dispose() {
    _close.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RoomDialog(
    key: const ValueKey('settings.voice.commands.dialog'),
    title: context.l10n.vcTitle,
    icon: AppIcons.keyboard,
    // Due colonne, il gesto e cosa fa: nella misura stretta le frasi
    // andavano a capo a ogni parola.
    size: RoomDialogSize.wide,
    closeKey: const ValueKey('settings.voice.commands.close'),
    initialFocus: _close,
    // Lo dice initState, con le scorciatoie dentro.
    announce: false,
    body: [
      for (final shortcut in voiceShortcuts(context.l10n))
        _ShortcutRow(shortcut),
    ],
    cancel: RoomAction(
      key: const ValueKey('settings.voice.commands.dismiss'),
      label: context.l10n.commonClose,
      focusNode: _close,
      onPressed: () => Navigator.of(context).pop(),
    ),
  );
}

/// Una scorciatoia: a sinistra il gesto con la sua icona, a destra cosa fa.
/// Per Orca una riga sola, «‹gesto›: ‹cosa fa›».
class _ShortcutRow extends StatelessWidget {
  final VoiceShortcut shortcut;

  const _ShortcutRow(this.shortcut);

  /// La colonna del gesto: «Tieni premuto» e «sul messaggio» con l'icona
  /// davanti ci stanno su una riga anche col testo ingrandito.
  static const double keysWidth = 168;

  /// Il gesto: il colore che la card della Voce gli dava nel tema scuro,
  /// ora detto, perché il dialogo non è una card.
  static const keysStyle = TextStyle(
    fontSize: 12.5,
    fontWeight: FontWeight.w600,
    color: AppColors.textSecondaryDark,
  );

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    excludeSemantics: true,
    label: shortcut.spoken,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: keysWidth,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(
                    shortcut.icon,
                    size: 16,
                    color: Colors.white.withValues(alpha: 0.75),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(child: Text(shortcut.keys, style: keysStyle)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          // La spiegazione un passo indietro rispetto al gesto, come nella
          // scheda: la voce delle righe d'aiuto.
          Expanded(child: Text(shortcut.what, style: SettingsText.helper)),
        ],
      ),
    ),
  );
}
