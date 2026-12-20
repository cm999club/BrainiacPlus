import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/local_ai_presets.dart';
import '../../../core/widgets/model_logo.dart';
import '../../dashboard/widgets/hud/hud_panel.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../dashboard/widgets/hud/jarvis_presence_provider.dart';
import '../../settings/providers/ds4_providers.dart';
import '../../settings/providers/engine_controller.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../../settings/providers/llm_client_provider.dart';
import 'wizard_step_scaffold.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Colore «risponde» già in uso nel HUD (projects_panel).
const _ok = HudTheme.ok;

/// Seconda tappa: il probe REALE del backend AI configurato, con i rimedi
/// che esistono davvero. Mai un verde ottimista: il pallino riflette
/// backendStatusProvider (self-healing), non una speranza.
class BrainStep extends ConsumerStatefulWidget {
  final VoidCallback onNext;
  final VoidCallback onBack;

  const BrainStep({super.key, required this.onNext, required this.onBack});

  @override
  ConsumerState<BrainStep> createState() => _BrainStepState();
}

class _BrainStepState extends ConsumerState<BrainStep> {
  String? _actionMessage;

  /// Starts DS4 through the app's one engine controller, with its lock and
  /// its GPU lane: a DS4 the Settings are already starting or stopping is
  /// not started twice, and the start reads the model chosen there.
  Future<void> _startDs4() async {
    setState(() => _actionMessage = null);
    final outcome = await ref
        .read(engineControllerProvider.notifier)
        .start(LocalAiBackend.ds4);
    if (!mounted) return;
    setState(() => _actionMessage = outcome.message);
    ref.invalidate(backendStatusProvider);
    ref.invalidate(llmAvailabilityProvider);
  }

  void _recheck() {
    setState(() => _actionMessage = null);
    ref.invalidate(backendStatusProvider);
    ref.invalidate(llmAvailabilityProvider);
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(extendedSettingsProvider);
    final target = settings.aiTarget;
    final probe = ref.watch(backendStatusProvider).valueOrNull;
    final ds4Available = ref.watch(ds4ControlServiceProvider).isAvailable;
    // Whatever started it — this step, the engine card, the reserve — the
    // controller is acting on DS4: no second «Avvia ds4».
    final starting = ref.watch(
      engineControllerProvider.select(
        (s) => s.activityOf(LocalAiBackend.ds4) != null,
      ),
    );
    final showStartDs4 =
        settings.aiBackendPreset == 'ds4' &&
        ds4Available &&
        probe?.primary != true &&
        !starting;
    // PC appena installato: nessun motore risponde e Ollama non c'è.
    final showInstallOllama =
        probe != null &&
        !probe.primary &&
        probe.fallback != true &&
        !ref.read(ollamaInstalledProbeProvider)();

    return WizardStepScaffold(
      eyebrow: context.l10n.wzBrainEyebrow,
      title: context.l10n.wzBrainTitle,
      primaryLabel: context.l10n.commonNext,
      onPrimary: widget.onNext,
      onBack: widget.onBack,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          HudPanel(
            title: context.l10n.wzLocalAi,
            icon: Icons.memory,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _kv(context.l10n.wzBackend, target.baseUrl, ok: probe?.primary),
                if (target.model != null)
                  _kv(
                    context.l10n.wzModel,
                    target.model!,
                    mark: ModelMark(model: target.model, gap: 6),
                  ),
                if (target.fallbackBaseUrl != null)
                  _kv(
                    context.l10n.wzReserve,
                    target.fallbackBaseUrl!,
                    ok: probe?.fallback,
                  ),
                const SizedBox(height: 12),
                Text(
                  _statusLine(probe),
                  style: TextStyle(
                    color: switch (probe) {
                      null => Colors.white.withValues(alpha: 0.6),
                      (primary: true, fallback: _) => _ok,
                      (primary: false, fallback: true) => HudTheme.amber,
                      _ => HudTheme.danger,
                    },
                    fontSize: 13,
                  ),
                ),
                if (showInstallOllama)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: SelectableText(
                      context.l10n.wzInstallOllama,
                      key: const ValueKey('wizard.installOllama'),
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    if (showStartDs4)
                      FilledButton.tonal(
                        onPressed: _startDs4,
                        child: Text(context.l10n.wzStartDs4),
                      ),
                    OutlinedButton(
                      onPressed: starting ? null : _recheck,
                      child: Text(context.l10n.wzRecheck),
                    ),
                  ],
                ),
                if (starting)
                  Padding(
                    padding: EdgeInsets.only(top: 10),
                    child: Text(
                      context.l10n.wzStarting,
                      style: TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  ),
                if (_actionMessage != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: SelectableText(
                      _actionMessage!,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text(
            context.l10n.wzBrainHint(context.l10n.spEngine),
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.6),
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }

  String _statusLine(({bool primary, bool? fallback})? probe) {
    if (probe == null) return context.l10n.wzProbing;
    if (probe.primary) return context.l10n.wzBackendOk;
    if (probe.fallback == true) {
      return context.l10n.wzReserveOk;
    }
    return context.l10n.wzNoBackend;
  }

  Widget _kv(String label, String value, {bool? ok, Widget? mark}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          if (ok != null) ...[
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: ok ? _ok : HudTheme.danger,
              ),
            ),
            const SizedBox(width: 8),
          ] else
            const SizedBox(width: 16),
          SizedBox(
            width: 76,
            child: Text(
              label,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.55),
                fontSize: 12,
              ),
            ),
          ),
          ?mark,
          Expanded(
            child: Text(
              value,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontFamily: 'monospace',
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
