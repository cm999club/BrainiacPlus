import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/l10n/l10n.dart';
import '../../../../core/widgets/cosmic/cosmic_backdrop.dart' show Neon;
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../devices/widgets/device_target_selector.dart';
import '../../controllers/ai_chat_controller.dart';
import '../../controllers/chat_scope.dart';
import '../../controllers/chat_sessions_controller.dart'
    show activeChatModeProvider, chatSessionsProvider;
import '../../models/agent_mode.dart';

/// Un compito lavora in questa chat: cambiare modalità ricostruiva il
/// runner e la chat, e lo staccava a metà. Vale anche per una risposta
/// in arrivo, che faceva la stessa fine.
bool taskHoldsChat(WidgetRef ref) =>
    ref.watch(chatTaskRunningProvider) ||
    ref.watch(aiChatControllerProvider.select((s) => s.isLoading));

/// What the next message does, under the field it is written in: the mode,
/// and with a linked phone the device the agent works on. The mode used to
/// sit in the header, far from the message it decides about (the person,
/// 2026-12-26).
class ChatComposerTools extends StatelessWidget {
  const ChatComposerTools({super.key});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final room = constraints.maxWidth;
      return Align(
        alignment: AlignmentDirectional.centerStart,
        widthFactor: 1,
        // On a very narrow panel it shrinks a little instead of spilling
        // out over «Invia».
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ChatModeSelector(
                labels: room >= 330
                    ? ModeLabels.all
                    : room >= 150
                    ? ModeLabels.selected
                    : ModeLabels.none,
              ),
              const SizedBox(width: 8),
              DeviceTargetSelector(compact: room < 480),
            ],
          ),
        ),
      );
    },
  );
}

/// Which modes say their name beside the icon.
enum ModeLabels { all, selected, none }

/// Chat · Piano · Agente. Backed by [agentModeProvider], so it gates real
/// execution and not just the look; the conversation remembers it.
class ChatModeSelector extends ConsumerWidget {
  const ChatModeSelector({super.key, this.labels = ModeLabels.all});

  final ModeLabels labels;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(agentModeProvider);
    final locked = taskHoldsChat(ref);
    return Semantics(
      container: true,
      label: context.l10n.chatModeTitle,
      explicitChildNodes: true,
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: Neon.lilac.withValues(alpha: 0.18)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final m in AgentMode.values)
              _chip(context, ref, m, selected: m == mode, locked: locked),
          ],
        ),
      ),
    );
  }

  /// The person picked [m]: it applies now and is remembered by the
  /// conversation, which comes back to it.
  void _choose(WidgetRef ref, AgentMode m) {
    ref.read(agentModeProvider.notifier).state = m;
    final chat = ref.read(activeChatModeProvider);
    unawaited(
      ref
          .read(chatSessionsProvider(ref.read(activeProjectProvider)).notifier)
          .setMode(chat.id, m),
    );
  }

  Widget _chip(
    BuildContext context,
    WidgetRef ref,
    AgentMode m, {
    required bool selected,
    required bool locked,
  }) {
    final l10n = context.l10n;
    final (icon, color, label, tip) = switch (m) {
      AgentMode.chat => (
        Icons.chat_bubble_outline,
        Colors.white,
        l10n.chatModeChat,
        l10n.chatModeChatTip,
      ),
      AgentMode.plan => (
        Icons.map_outlined,
        HudTheme.amber,
        l10n.chatModePlan,
        l10n.chatModePlanTip,
      ),
      AgentMode.agent => (
        Icons.bolt,
        HudTheme.accent,
        l10n.chatModeAgent,
        l10n.chatModeAgentTip,
      ),
    };
    final ink = selected
        ? color
        : Colors.white.withValues(alpha: locked ? 0.35 : 0.65);
    final named = switch (labels) {
      ModeLabels.all => true,
      ModeLabels.selected => selected,
      ModeLabels.none => false,
    };
    return Tooltip(
      message: locked && !selected ? l10n.chatHeldTip : tip,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        selected: selected,
        enabled: !locked,
        label: tip,
        excludeSemantics: true,
        onTap: locked ? null : () => _choose(ref, m),
        child: InkWell(
          key: ValueKey('chat.mode.${m.name}'),
          borderRadius: BorderRadius.circular(999),
          onTap: locked ? null : () => _choose(ref, m),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            constraints: const BoxConstraints(minHeight: 32, minWidth: 34),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: selected
                  ? color.withValues(alpha: 0.18)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: selected
                    ? color.withValues(alpha: 0.5)
                    : Colors.transparent,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 15, color: ink),
                if (named) ...[
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: TextStyle(
                      color: ink,
                      fontSize: 12.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
