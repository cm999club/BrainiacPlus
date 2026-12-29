import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/voice_input_service.dart';
import '../../dashboard/widgets/hud/hud_panel.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../../settings/providers/voice_status_provider.dart';
import 'service_setup.dart';
import 'wizard_step_scaffold.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

const _ok = HudTheme.ok;

/// Quarta tappa: gli strumenti della voce, uno per uno, con lo stato vero, e
/// un pulsante che installa quelli che mancano. I missingHint compaiono solo
/// dove l'app non può installarli.
class VoiceStep extends ConsumerWidget {
  final VoidCallback onNext;
  final VoidCallback onBack;

  const VoiceStep({super.key, required this.onNext, required this.onBack});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(voiceStatusProvider).valueOrNull;
    final settings = ref.watch(extendedSettingsProvider);

    return WizardStepScaffold(
      eyebrow: context.l10n.wzVoiceEyebrow,
      title: context.l10n.wzVoiceTitle,
      primaryLabel: context.l10n.commonNext,
      onPrimary: onNext,
      onBack: onBack,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          HudPanel(
            title: context.l10n.wzTools,
            icon: Icons.graphic_eq,
            child: status == null
                ? Padding(
                    padding: EdgeInsets.all(8),
                    child: Text(
                      context.l10n.wzCheckingVoice,
                      style: TextStyle(color: Colors.white70, fontSize: 13),
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _tool(context.l10n.wzListen, status.input.ready),
                      _tool(context.l10n.wzSpeak, status.output.ready),
                      _mic(context, status.mic),
                    ],
                  ),
          ),
          if (status != null &&
              !(status.input.ready && status.output.ready)) ...[
            const SizedBox(height: 14),
            VoiceSetup(
              hint: SelectableText(
                [
                  if (!status.input.ready) status.input.missingHint,
                  if (!status.output.ready) status.output.missingHint,
                ].join('\n\n'),
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 12,
                  height: 1.4,
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              context.l10n.wzCoreSpeaks,
              style: TextStyle(color: Colors.white, fontSize: 14),
            ),
            subtitle: Text(
              context.l10n.wzCoreSpeaksHint,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.55),
                fontSize: 12,
              ),
            ),
            value: settings.voiceRepliesEnabled,
            // Come nelle Impostazioni: senza piper l'interruttore non si
            // accende — acceso, prometterebbe una voce che non arriva.
            onChanged: status?.canSpeak == true
                ? (value) => ref
                      .read(extendedSettingsProvider.notifier)
                      .setSettings(
                        settings.copyWith(voiceRepliesEnabled: value),
                      )
                : null,
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              onPressed: () => ref.invalidate(voiceStatusProvider),
              child: Text(context.l10n.wzRecheck),
            ),
          ),
        ],
      ),
    );
  }

  Widget _tool(String title, bool ready, [String? detail]) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                ready ? Icons.check_circle : Icons.error_outline,
                color: ready ? _ok : HudTheme.amber,
                size: 18,
              ),
              const SizedBox(width: 10),
              Text(
                title,
                style: const TextStyle(color: Colors.white, fontSize: 14),
              ),
            ],
          ),
          if (!ready && detail != null)
            Padding(
              padding: const EdgeInsets.only(left: 28, top: 4),
              child: SelectableText(
                detail,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.65),
                  fontSize: 12,
                  height: 1.4,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _mic(BuildContext context, MicDiagnosis mic) {
    final (ready, detail) = switch (mic.health) {
      MicHealth.ok => (true, context.l10n.wzMicOk),
      MicHealth.onlyMonitors => (false, context.l10n.wzMicMonitors),
      MicHealth.none => (false, context.l10n.wzMicNone),
    };
    return _tool(context.l10n.wzMic, ready, detail);
  }
}
