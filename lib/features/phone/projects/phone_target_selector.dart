import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_icons.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import 'phone_session_providers.dart';
import '../../dashboard/widgets/hud/hud_contrast.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Dove lavora l'agente: il computer o questo telefono. È lo stesso
/// bersaglio che il PC mostra nella dashboard: se lo cambia uno, lo vede
/// l'altro. Il modello gira sempre sul computer; cambia dove si eseguono
/// gli strumenti.
class PhoneTargetSelector extends ConsumerStatefulWidget {
  const PhoneTargetSelector({super.key});

  @override
  ConsumerState<PhoneTargetSelector> createState() =>
      _PhoneTargetSelectorState();
}

class _PhoneTargetSelectorState extends ConsumerState<PhoneTargetSelector> {
  String? _error;
  var _busy = false;

  Future<void> _choose(String target) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await ref.read(phoneTargetProvider.notifier).select(target);
    if (mounted) {
      setState(() {
        _busy = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final link = ref.watch(phoneLinkProvider);
    final target = ref.watch(phoneTargetProvider);
    final myId = link.pairing?.deviceId;
    // Senza il computer non si sceglie dove lavora: niente selettore.
    if (!link.connected || target == null || myId == null) {
      return const SizedBox.shrink();
    }
    final elsewhere = target != 'pc' && target != myId;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 6),
            child: Text(
              context.l10n.ldvWhereAgent,
              style: TextStyle(fontSize: 13, color: hudMuted(context, 0.7)),
            ),
          ),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<String>(
              key: const ValueKey('phone.target'),
              emptySelectionAllowed: true,
              showSelectedIcon: false,
              segments:
                  [
                    ButtonSegment(
                      value: 'pc',
                      icon: Icon(AppIcons.cpu, size: 18),
                      label: Text(context.l10n.ptsComputer),
                    ),
                    ButtonSegment(
                      value: 'self',
                      icon: Icon(AppIcons.smartphone, size: 18),
                      label: Text(context.l10n.ptsThisPhone),
                    ),
                  ].map((s) {
                    // Il valore del segmento «questo telefono» è l'id vero.
                    return s.value == 'self'
                        ? ButtonSegment(
                            value: myId,
                            icon: s.icon,
                            label: s.label,
                          )
                        : s;
                  }).toList(),
              selected: elsewhere ? <String>{} : {target},
              onSelectionChanged: _busy
                  ? null
                  : (picked) {
                      if (picked.isNotEmpty) _choose(picked.first);
                    },
              style: SegmentedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
                foregroundColor: Colors.white70,
                selectedForegroundColor: Colors.white,
                selectedBackgroundColor: HudTheme.accent.withValues(alpha: 0.4),
                backgroundColor: HudTheme.panel.withValues(alpha: 0.6),
              ),
            ),
          ),
          if (elsewhere)
            Padding(
              padding: const EdgeInsets.only(left: 4, top: 6),
              child: Text(
                context.l10n.ptsElsewhere,
                style: TextStyle(fontSize: 13, color: hudMuted(context, 0.7)),
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(left: 4, top: 6),
              child: Text(
                _error!,
                style: const TextStyle(fontSize: 13, color: HudTheme.amber),
              ),
            ),
        ],
      ),
    );
  }
}
