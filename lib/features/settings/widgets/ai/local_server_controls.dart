import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/services/local_server_control.dart';
import '../../../../core/theme/app_icons.dart';
import '../../providers/local_server_providers.dart';
import '../settings_action.dart';
import '../settings_text.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// «Avvia» / «Ferma» for one local server, with what the script answered.
///
/// Today Rizzo Flow's, in the decision engine card: Qwen starts, stops and
/// restarts through the engine controller (`EngineLifecycleActions`),
/// whose lock its GGUF menu shares (spec 2026-11-21-engine-deck, §7).
///
/// [isOnline] comes from the caller's own live probe, so the button always
/// matches the status pill next to it; [onChanged] re-runs that probe once
/// the script returns.
class LocalServerControls extends ConsumerStatefulWidget {
  final LocalServer server;
  final bool isOnline;
  final VoidCallback onChanged;

  /// Where to start Rizzo; ignored for other servers.
  final DecisionEngineDevice? device;

  /// Quanto pesa «Avvia» nella scheda che ospita il controllo: principale
  /// per il motore scelto (senza, la chat non risponde), secondario per
  /// un server facoltativo come il motore decisioni. «Ferma» è sempre
  /// secondario — si annulla riavviando.
  final ActionWeight startWeight;

  const LocalServerControls({
    super.key,
    required this.server,
    required this.isOnline,
    required this.onChanged,
    this.device,
    this.startWeight = ActionWeight.primary,
  });

  @override
  ConsumerState<LocalServerControls> createState() =>
      _LocalServerControlsState();
}

class _LocalServerControlsState extends ConsumerState<LocalServerControls> {
  bool _busy = false;
  String? _message;
  bool _messageOk = true;

  Future<void> _run(bool start) async {
    setState(() {
      _busy = true;
      _message = start ? context.l10n.lsStarting(widget.server.label) : null;
      _messageOk = true;
    });
    final control = ref.read(localServerControlProvider);
    final result = start
        ? await control.start(widget.server, device: widget.device)
        : await control.stop(widget.server);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = result.message;
      _messageOk = result.ok;
    });
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final control = ref.watch(localServerControlProvider);
    if (!control.isAvailable(widget.server)) {
      return Text(
        context.l10n.lsNoScript(widget.server.script),
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.6),
          fontSize: 12,
        ),
      );
    }
    final on = widget.isOnline;
    final label = _busy
        ? (on ? context.l10n.esStoppingPill : context.l10n.esStartingPill)
        : on
        ? context.l10n.elStop(widget.server.label)
        : context.l10n.elStart(widget.server.label);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsAction(
          label: label,
          icon: on ? AppIcons.stop : AppIcons.play,
          weight: on ? ActionWeight.secondary : widget.startWeight,
          busy: _busy,
          onPressed: () => _run(!on),
        ),
        if (_message != null) ...[
          const SizedBox(height: 8),
          SelectableText(
            _message!,
            // Un rifiuto dello script è un guasto: rosso come ogni guasto
            // delle impostazioni. Era ambra, il colore degli avvisi.
            style: TextStyle(
              color: _messageOk
                  ? Colors.white.withValues(alpha: 0.6)
                  : SettingsText.errorColor,
              fontSize: 12,
              height: 1.4,
            ),
          ),
        ],
      ],
    );
  }
}
