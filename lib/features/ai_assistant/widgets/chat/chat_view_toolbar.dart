import 'package:brainiac_plus/core/platform/primary_shortcut.dart';
import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/l10n/l10n.dart';
import '../../../../core/widgets/cosmic/cosmic_backdrop.dart' show Neon;
import '../../models/ai_message.dart';
import 'chat_view_prefs.dart';

/// I messaggi che contengono [query] (maiuscole o no), dal primo
/// all'ultimo: testo della risposta e ragionamento.
List<int> chatSearchHits(List<AiMessage> messages, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return const [];
  return [
    for (var i = 0; i < messages.length; i++)
      if (messages[i].content.toLowerCase().contains(q) ||
          (messages[i].reasoning?.toLowerCase().contains(q) ?? false))
        i,
  ];
}

/// Un vetro piccolo che galleggia sopra i messaggi.
class _FloatingGlass extends StatelessWidget {
  final Widget child;
  const _FloatingGlass({required this.child});

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(16),
    child: BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Neon.deep.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Neon.lilac.withValues(alpha: 0.22)),
        ),
        child: Padding(padding: const EdgeInsets.all(3), child: child),
      ),
    ),
  );
}

Widget _toolButton({
  required String key,
  required IconData icon,
  required String tip,
  required VoidCallback? onTap,
  bool active = false,
}) => IconButton(
  key: ValueKey(key),
  tooltip: tip,
  onPressed: onTap,
  icon: Icon(icon, size: 17),
  color: active ? Colors.white : Colors.white70,
  disabledColor: Colors.white24,
  style: IconButton.styleFrom(
    backgroundColor: active ? Neon.violet.withValues(alpha: 0.65) : null,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
  ),
  visualDensity: VisualDensity.compact,
  constraints: const BoxConstraints.tightFor(width: 32, height: 32),
  padding: EdgeInsets.zero,
);

/// Messo dalla chat a tutta pagina: chi c'è sotto può cambiarne la
/// disposizione (la barra della vista mostra allora il suo menu).
class ChatLayoutHost extends InheritedWidget {
  const ChatLayoutHost({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatLayoutHost>() != null;

  @override
  bool updateShouldNotify(ChatLayoutHost oldWidget) => false;
}

/// Il menu «Disposizione»: le conversazioni a lato o no, il pannello dei
/// file a destra o a sinistra, la larghezza del testo, e ripristina.
/// Misure e posizione di ogni scheda si cambiano anche trascinandone il
/// bordo; il pannello si stacca e si riaggancia dalla sua barra.
class ChatLayoutMenu extends ConsumerWidget {
  const ChatLayoutMenu({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(chatLayoutProvider);
    final notifier = ref.read(chatLayoutProvider.notifier);
    final l10n = context.l10n;
    final widths = ChatLayoutPrefs.readingWidths;
    final widthNames = [
      l10n.chatLayoutNarrow,
      l10n.chatLayoutMedium,
      l10n.chatLayoutFull,
    ];
    return PopupMenuButton<void Function()>(
      key: const ValueKey('chat.layout'),
      tooltip: l10n.chatLayoutTip,
      onSelected: (apply) => apply(),
      color: Neon.deep,
      position: PopupMenuPosition.under,
      itemBuilder: (context) => [
        CheckedPopupMenuItem(
          key: const ValueKey('chat.layout.sidebar'),
          checked: prefs.sidebarVisible,
          value: () => notifier.update(
            (p) => p.copyWith(sidebarVisible: !p.sidebarVisible),
          ),
          child: Text(l10n.chatLayoutSidebar),
        ),
        const PopupMenuDivider(),
        for (final side in ChatPanelSide.values)
          CheckedPopupMenuItem(
            key: ValueKey('chat.layout.panel.${side.name}'),
            checked: prefs.panelSide == side,
            value: () => notifier.update((p) => p.copyWith(panelSide: side)),
            child: Text(
              side == ChatPanelSide.left
                  ? l10n.chatLayoutPanelLeft
                  : l10n.chatLayoutPanelRight,
            ),
          ),
        const PopupMenuDivider(),
        PopupMenuItem(
          enabled: false,
          height: 28,
          child: Text(
            l10n.chatLayoutReading,
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
        ),
        for (var i = 0; i < widths.length; i++)
          CheckedPopupMenuItem(
            key: ValueKey('chat.layout.reading.$i'),
            checked: prefs.readingWidth == widths[i],
            value: () =>
                notifier.update((p) => p.copyWith(readingWidth: widths[i])),
            child: Text(widthNames[i]),
          ),
        const PopupMenuDivider(),
        PopupMenuItem(
          key: const ValueKey('chat.layout.reset'),
          value: () => notifier.set(const ChatLayoutPrefs()),
          child: Text(l10n.chatLayoutReset),
        ),
      ],
      child: const SizedBox(
        width: 32,
        height: 32,
        child: Icon(
          Icons.dashboard_customize_outlined,
          size: 17,
          color: Colors.white70,
        ),
      ),
    );
  }
}

/// In alto a destra sui messaggi: la vista (compatta · normale ·
/// ragionamento) e la lente della ricerca.
class ChatViewToolbar extends ConsumerWidget {
  final VoidCallback onSearch;
  const ChatViewToolbar({super.key, required this.onSearch});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(chatViewModeProvider);
    final l10n = context.l10n;
    void pick(ChatViewMode m) => ref.read(chatViewModeProvider.notifier).set(m);
    return _FloatingGlass(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _toolButton(
            key: 'chat.view.compact',
            icon: Icons.view_agenda_outlined,
            tip: l10n.chatViewCompactTip,
            active: mode == ChatViewMode.compact,
            onTap: () => pick(ChatViewMode.compact),
          ),
          _toolButton(
            key: 'chat.view.normal',
            icon: Icons.chat_bubble_outline_rounded,
            tip: l10n.chatViewNormalTip,
            active: mode == ChatViewMode.normal,
            onTap: () => pick(ChatViewMode.normal),
          ),
          _toolButton(
            key: 'chat.view.reasoning',
            icon: Icons.psychology_outlined,
            tip: l10n.chatViewReasoningTip,
            active: mode == ChatViewMode.reasoning,
            onTap: () => pick(ChatViewMode.reasoning),
          ),
          Container(
            width: 1,
            height: 18,
            margin: const EdgeInsets.symmetric(horizontal: 4),
            color: Colors.white.withValues(alpha: 0.15),
          ),
          _toolButton(
            key: 'chat.search.open',
            icon: Icons.search_rounded,
            tip: l10n.chatSearchTip.withKeys,
            onTap: onSearch,
          ),
          if (ChatLayoutHost.of(context)) const ChatLayoutMenu(),
        ],
      ),
    );
  }
}

/// La barra della ricerca nella chat: il campo, «n di m», su, giù, chiudi.
/// Invio va al messaggio prima (si cerca dal fondo, dove si è), Maiusc+Invio
/// a quello dopo; Esc chiude.
class ChatSearchBar extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final int current;
  final int total;
  final ValueChanged<String> onChanged;
  final VoidCallback onOlder;
  final VoidCallback onNewer;
  final VoidCallback onClose;

  const ChatSearchBar({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.current,
    required this.total,
    required this.onChanged,
    required this.onOlder,
    required this.onNewer,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final query = controller.text.trim();
    final count = query.isEmpty
        ? ''
        : total == 0
        ? l10n.chatSearchNone
        : l10n.chatSearchCount(current, total);
    return Focus(
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape) {
          onClose();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: _FloatingGlass(
        child: Row(
          key: const ValueKey('chat.search'),
          children: [
            const SizedBox(width: 8),
            const Icon(Icons.search_rounded, size: 17, color: Colors.white70),
            const SizedBox(width: 6),
            Expanded(
              child: TextField(
                key: const ValueKey('chat.search.field'),
                controller: controller,
                focusNode: focusNode,
                onChanged: onChanged,
                onSubmitted: (_) {
                  HardwareKeyboard.instance.isShiftPressed
                      ? onNewer()
                      : onOlder();
                  focusNode.requestFocus();
                },
                style: const TextStyle(color: Colors.white, fontSize: 13.5),
                cursorColor: Neon.magenta,
                decoration: InputDecoration.collapsed(
                  hintText: l10n.chatSearchHint,
                  hintStyle: TextStyle(
                    color: Colors.white.withValues(alpha: 0.55),
                    fontSize: 13.5,
                  ),
                ),
              ),
            ),
            Text(
              count,
              key: const ValueKey('chat.search.count'),
              style: TextStyle(
                color: total == 0 && query.isNotEmpty
                    ? Neon.peach
                    : Colors.white70,
                fontSize: 12,
              ),
            ),
            const SizedBox(width: 4),
            _toolButton(
              key: 'chat.search.older',
              icon: Icons.keyboard_arrow_up_rounded,
              tip: l10n.chatSearchNext,
              onTap: total == 0 ? null : onOlder,
            ),
            _toolButton(
              key: 'chat.search.newer',
              icon: Icons.keyboard_arrow_down_rounded,
              tip: l10n.chatSearchPrevious,
              onTap: total == 0 ? null : onNewer,
            ),
            _toolButton(
              key: 'chat.search.close',
              icon: Icons.close_rounded,
              tip: l10n.chatSearchClose,
              onTap: onClose,
            ),
          ],
        ),
      ),
    );
  }
}
