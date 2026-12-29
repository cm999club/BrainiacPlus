import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/config/feature_flags.dart';
import '../../../../core/emulator/emulator_widgets.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/bar/app_rail.dart' show BarInk;
import '../../../../core/widgets/bar/bar_agents.dart';
import '../../../../core/widgets/bar/island_bar.dart';
import '../../../../routes/app_routes.dart';
import '../../../ai_assistant/usage/widgets/today_savings_chip.dart';
import '../../../devices/widgets/device_target_selector.dart';
import '../../../workspace3d/widgets/office_presence_chip.dart';

/// The Isola of the dashboard and of its chat: where you are, whether an
/// agent waits for you, and beside it only what has something to say right
/// now (the phone the agent works on, a running emulator, the office, a
/// cloud cap about to be reached). The rest of the old top row is in the
/// Binario.
class DashboardIsland extends ConsumerWidget {
  /// The conversation is in the middle of the window, in place of the board.
  final bool chatOpen;

  const DashboardIsland({super.key, this.chatOpen = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final agents = ref.watch(barAgentsProvider);
    final narrow = MediaQuery.sizeOf(context).width < 1100;
    return IslandBar(
      title: chatOpen ? t.barChat : t.barBoard,
      leading: Icon(chatOpen ? AppIcons.chat : AppIcons.layoutGrid),
      status: agents.waiting > 0
          ? AgentsStatus(
              words: t.barAgentsWaiting(agents.waiting),
              tone: BarInk.orange,
            )
          : agents.working > 0
          ? AgentsStatus(
              words: t.tbAgentsBusy(agents.working),
              tone: BarInk.lilac,
            )
          : null,
      // Each one is there only when it has something to say; with none, the
      // piece of glass is not there either.
      actions: [
        DeviceTargetSelector(compact: narrow),
        const EmulatorChip(),
        if (kWorkspace3dEnabled)
          OfficePresenceChip(
            compact: narrow,
            narrow: MediaQuery.sizeOf(context).width < 900,
          ),
        TodaySavingsChip(
          alertOnly: true,
          onTap: () => Navigator.of(context).pushNamed(AppRoutes.usage),
        ),
      ],
    );
  }
}

/// «1 agente aspetta te», with its light in front.
class AgentsStatus extends StatelessWidget {
  final String words;
  final Color tone;

  const AgentsStatus({super.key, required this.words, required this.tone});

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(
          color: tone,
          shape: BoxShape.circle,
          boxShadow: [BoxShadow(color: tone, blurRadius: 6)],
        ),
      ),
      const SizedBox(width: 8),
      Flexible(
        child: Text(
          words,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: BarInk.quiet,
            fontSize: 13,
            height: 1.3,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    ],
  );
}
