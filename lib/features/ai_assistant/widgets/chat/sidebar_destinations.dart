import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/navigation/navigation_service.dart';
import '../../../../core/services/local_ai_presets.dart';
import '../../../../core/widgets/model_logo.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../settings/providers/ai_health_provider.dart';
import '../../../settings/providers/extended_settings_provider.dart';
import '../../../settings/settings_tabs.dart';

/// Il piede della sidebar: dove si va quando non si sta conversando.
///
/// Prima la sidebar conosceva solo le conversazioni, e tutto il resto
/// viveva dietro l'ingranaggio in alto: connettori MCP e voce stavano in
/// fondo a una scheda delle impostazioni, raggiungibili solo da chi già
/// sapeva che erano lì.
///
/// Ci sono solo destinazioni reali. Non c'è una voce «lingua» perché
/// l'app non è ancora localizzata — l'unica impostazione di lingua
/// riguarda whisper, e vive nella Voce — né una voce «account», perché
/// un assistente che gira solo su questa macchina non ha un account a
/// cui entrare.
///
/// Una porta per ogni scheda delle impostazioni, nel loro ordine: il
/// motore in una riga sua, col nome e il pallino; le altre cinque (Agente,
/// Strumenti, Voce, Telefoni, Sistema) in una riga di pulsanti con
/// l'etichetta sotto l'icona. Sei righe intere allungavano il piede di
/// cento pixel, e in una finestra da 819 le ultime righe della sidebar
/// tornavano sotto la piega (test/core/widgets/app_sidebar_test.dart).
class SidebarDestinations extends ConsumerWidget {
  const SidebarDestinations({super.key});

  /// Le schede che seguono il motore, nell'ordine della striscia delle
  /// impostazioni.
  static const _others = [
    (icon: Icons.smart_toy_outlined, label: 'Agente', tab: SettingsTab.agent),
    (icon: Icons.handyman_outlined, label: 'Strumenti', tab: SettingsTab.tools),
    (icon: Icons.graphic_eq, label: 'Voce', tab: SettingsTab.voice),
    (
      icon: Icons.smartphone_outlined,
      label: 'Telefoni',
      tab: SettingsTab.devices,
    ),
    (icon: Icons.settings_outlined, label: 'Sistema', tab: SettingsTab.system),
  ];

  /// NavigationService sa già portare a una SOTTO-scheda delle
  /// impostazioni: niente provider di richiesta da inventare.
  ///
  /// Ci va togliendo di colpo ogni pagina aperta, e nessun `PopScope` lo
  /// sente: `navigateToTab` prima chiede alle pagine che hanno qualcosa da
  /// perdere (`LeaveGuards` — la pagina del progetto con un pannello non
  /// salvato), e se una dice di restare la sidebar resta aperta dov'era.
  Future<void> _openSettings(BuildContext context, WidgetRef ref, int tab) =>
      NavigationService().navigateToTab(
        context,
        NavigationService.tabSettings,
        settingsTab: tab,
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(extendedSettingsProvider);
    final target = settings.aiTarget;
    // Il nome del motore scelto; il pallino dice se risponde, lui o la sua
    // riserva.
    final label = LocalAiPresets.labelForUrl(target.baseUrl);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Divider(
          height: 1,
          color: Colors.white.withValues(alpha: 0.07),
          indent: 12,
          endIndent: 12,
        ),
        const SizedBox(height: 6),
        // C'era anche una riga «Connettori MCP», e portava nella scheda
        // AI, dove «Server MCP» era una sezione su sette: una promessa che
        // la riga non manteneva. Ora i server MCP stanno in Strumenti, che
        // ha la sua porta qui sotto.
        //
        // La riga del motore porta il nome di quello scelto, non la
        // parola «Motore»: il pallino dice se risponde, lui o la sua
        // riserva, e il nome dice di chi si parla.
        _Row(
          icon: Icons.bolt_outlined,
          // Il logo del modello che il motore fa girare; il fulmine se il
          // modello non ha un autore noto.
          leading: ModelMark(
            model: target.model,
            fallback: Icon(
              Icons.bolt_outlined,
              size: 17,
              color: Colors.white.withValues(alpha: 0.5),
            ),
          ),
          label: label,
          // Lo stato sta accanto al nome: da qui si vede che il modello
          // non risponde senza entrare a chiederlo.
          trailing: _Dot(ai: ref.watch(aiHealthProvider)),
          onTap: () => _openSettings(context, ref, SettingsTab.engine),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final other in _others)
                Expanded(
                  child: _Tile(
                    icon: other.icon,
                    label: switch (other.tab) {
                      SettingsTab.agent => context.l10n.settingsTabAgent,
                      SettingsTab.tools => context.l10n.settingsTabTools,
                      SettingsTab.voice => context.l10n.settingsTabVoice,
                      SettingsTab.devices => context.l10n.settingsTabDevices,
                      SettingsTab.system => context.l10n.settingsTabSystem,
                      _ => other.label,
                    },
                    onTap: () => _openSettings(context, ref, other.tab),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
      ],
    );
  }
}

/// Una scheda delle impostazioni in poco spazio: l'icona e, sotto, il suo
/// nome. Il nome è scritto, non solo un glifo da indovinare, e chi legge
/// lo schermo sente un pulsante con quel nome.
class _Tile extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _Tile({required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 17, color: Colors.white.withValues(alpha: 0.5)),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.8),
                  fontSize: 11,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  final IconData icon;

  /// Drawn in place of [icon] when given.
  final Widget? leading;
  final String label;
  final Widget? trailing;
  final VoidCallback onTap;

  const _Row({
    required this.icon,
    this.leading,
    required this.label,
    required this.onTap,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            SizedBox(
              width: 17,
              child: Center(
                child:
                    leading ??
                    Icon(
                      icon,
                      size: 17,
                      color: Colors.white.withValues(alpha: 0.5),
                    ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.8),
                  fontSize: 13,
                ),
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }
}

/// La stessa salute del pallino della scheda Motore nelle impostazioni
/// ([aiHealthProvider]). Prima la sidebar aveva una regola sua: verde
/// «risponde» col modello scelto che Ollama non ha, e corallo — il colore
/// di «acceso» — per «non risponde». [AiHealth.unknown] = sonda ancora in
/// corso: grigio, non allarme.
class _Dot extends StatelessWidget {
  final ({AiHealth health, String? reason}) ai;

  const _Dot({required this.ai});

  @override
  Widget build(BuildContext context) {
    final color = switch (ai.health) {
      AiHealth.ok => HudTheme.ok,
      AiHealth.warning => HudTheme.amber,
      AiHealth.down => HudTheme.danger,
      AiHealth.unknown => Colors.white.withValues(alpha: 0.22),
    };
    // Tooltip e non solo Semantics: passandoci sopra si legge lo stato
    // senza doverlo dedurre da un colore.
    return Tooltip(
      message: switch (ai.health) {
        AiHealth.ok => context.l10n.sidebarHealthOk,
        AiHealth.warning => ai.reason ?? context.l10n.sidebarHealthWarning,
        AiHealth.down => context.l10n.sidebarHealthDown,
        AiHealth.unknown => context.l10n.sidebarHealthUnknown,
      },
      child: Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(shape: BoxShape.circle, color: color),
      ),
    );
  }
}
