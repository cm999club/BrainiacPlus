import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:brainiac_plus/core/l10n/l10n.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../controllers/interaction_broker_provider.dart';
import '../../models/interaction.dart';
import 'card_action_bar.dart';

/// La card del passaggio di controllo del browser (spec
/// 2026-12-27-browser-handoff): su che sito, cosa serve, i tre passi, e i
/// pulsanti «Prendi il controllo» e «Restituisci il controllo».
///
/// «Restituisci» si può premere anche senza aver preso: la finestra è già
/// sullo schermo, e chi è entrato da sé non deve premere un pulsante in più.
class HandoffCardBody extends ConsumerStatefulWidget {
  final InteractionRequest request;
  final ValueChanged<InteractionAnswer> onAnswer;

  const HandoffCardBody({
    super.key,
    required this.request,
    required this.onAnswer,
  });

  @override
  ConsumerState<HandoffCardBody> createState() => _HandoffCardBodyState();
}

class _HandoffCardBodyState extends ConsumerState<HandoffCardBody> {
  var _taken = false;

  InteractionHandoff get _handoff => widget.request.handoff!;

  void _take() {
    final target = ref.read(browserHandoffsProvider)[widget.request.id];
    if (target != null) {
      // La finestra può non venire davanti (Wayland, un motore che non
      // risponde): il controllo è suo lo stesso.
      unawaited(target.bringForward().catchError((Object _) {}));
    }
    setState(() => _taken = true);
  }

  void _choose(String label) => widget.onAnswer(
    InteractionAnswer(
      choices: {
        widget.request.questions.first.question: [label],
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final site = _handoff.site;
    final lead = 'Tocca a te${site.isEmpty ? '' : ' su $site'}: ';
    final title = widget.request.title;
    final reason = title.startsWith(lead)
        ? title.substring(lead.length)
        : title;
    final steps = [
      _handoff.windowless ? l10n.hoStep1Windowless : l10n.hoStep1,
      l10n.hoStep2,
      l10n.hoStep3,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            const Icon(AppIcons.hand, size: 18, color: HudTheme.violetSoft),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                site.isEmpty ? l10n.hoYourTurn : l10n.hoYourTurnOn(site),
                style: const TextStyle(
                  color: HudTheme.violetSoft,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          reason,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.w600,
            height: 1.3,
          ),
        ),
        const SizedBox(height: 12),
        for (var i = 0; i < steps.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 20,
                  child: Text(
                    '${i + 1}.',
                    style: const TextStyle(
                      color: HudTheme.violetSoft,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    steps[i],
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.85),
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (_taken || (_handoff.remote && !_handoff.windowless)) ...[
          const SizedBox(height: 4),
          Text(
            _taken ? l10n.hoInHands : l10n.hoPhoneToo,
            key: ValueKey(_taken ? 'handoff.taken' : 'handoff.phone'),
            style: TextStyle(
              color: _taken
                  ? HudTheme.amber
                  : Colors.white.withValues(alpha: 0.6),
              fontSize: 13,
            ),
          ),
        ],
        const SizedBox(height: 14),
        CardActionBar(
          columnBelow: 640,
          start: BackOffButton(
            key: const ValueKey('handoff.decline'),
            label: l10n.hoNotNow,
            icon: Icons.close_rounded,
            onPressed: () => _choose(kHandoffDecline),
          ),
          center: _taken && !_handoff.windowless
              ? TextButton(
                  key: const ValueKey('handoff.show'),
                  onPressed: _take,
                  child: Text(l10n.hoShowWindow),
                )
              : _handoff.windowless
              ? null
              : TextButton(
                  key: const ValueKey('handoff.return'),
                  onPressed: () => _choose(kHandoffReturn),
                  child: Text(l10n.hoReturn),
                ),
          end: _taken || _handoff.windowless
              ? ForwardButton(
                  key: const ValueKey('handoff.return'),
                  label: l10n.hoReturn,
                  color: HudTheme.violet,
                  onPressed: () => _choose(kHandoffReturn),
                )
              : ForwardButton(
                  key: const ValueKey('handoff.take'),
                  label: l10n.hoTake,
                  arrow: Icons.open_in_browser_rounded,
                  onPressed: _take,
                ),
        ),
      ],
    );
  }
}
