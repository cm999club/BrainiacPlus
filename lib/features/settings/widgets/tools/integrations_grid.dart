import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../connections/connection_parts.dart';
import '../../../connections/connections_screen.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../settings_grid.dart';

/// Le parti di «Connessioni» che si leggono da sole, in Impostazioni →
/// Strumenti → INTEGRAZIONI: logo, nome e stato di adesso, e un clic apre
/// la loro pagina. Prima il gruppo aveva solo la riga dei server MCP, e chi
/// cercava GitHub o WhatsApp nelle impostazioni non li trovava (richiesta
/// dell'utente, 2026-12-18). Stato e aspetto sono quelli del pannello di
/// Connessioni (`connection_parts.dart`).
/// Vero se le tessere leggono lo stato vivo. Leggerlo sonda le porte dei
/// servizi locali, OpenWA e `gh`: come `CosmicMotion.enabled`, spento sotto
/// `flutter test`, così ogni prova che monta la scheda Strumenti non apre
/// socket veri; chi prova la griglia lo riaccende.
final integrationsLiveStatusProvider = Provider<bool>(
  (ref) => !Platform.environment.containsKey('FLUTTER_TEST'),
);

class IntegrationsGrid extends StatelessWidget {
  const IntegrationsGrid({super.key});

  /// Le parti in griglia, nell'ordine del pannello. Server MCP resta la
  /// riga sotto; gli assistenti stanno in Connessioni.
  static const parts = [
    ConnectionsSection.github,
    ConnectionsSection.whatsapp,
    ConnectionsSection.instagram,
    ConnectionsSection.google,
    ConnectionsSection.echo,
    ConnectionsSection.seo,
    ConnectionsSection.localServices,
  ];

  @override
  Widget build(BuildContext context) {
    return SettingsGrid(
      key: const ValueKey('tools.integrations'),
      minTileWidth: 220,
      maxColumns: 2,
      gap: 10,
      children: [for (final s in parts) _IntegrationTile(section: s)],
    );
  }
}

class _IntegrationTile extends ConsumerWidget {
  const _IntegrationTile({required this.section});

  final ConnectionsSection section;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final face = connectionPartFace(context, section, scale: 0.85);
    // Senza stato vivo, la frase della parte al posto dello stato.
    final (status, tone) = ref.watch(integrationsLiveStatusProvider)
        ? connectionPartStatus(ref, section)!
        : (face.subtitle, Colors.white.withValues(alpha: 0.5));
    final strong = tone == HudTheme.ok || tone == HudTheme.amber;
    return Semantics(
      button: true,
      label: '${face.title}. $status',
      excludeSemantics: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey('tools.integration.${section.name}'),
          borderRadius: BorderRadius.circular(14),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => ConnectionsScreen(section: section),
            ),
          ),
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.045),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
            ),
            child: Row(
              children: [
                SizedBox(width: 40, child: Center(child: face.mark)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        face.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: tone,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              status,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: strong
                                    ? tone
                                    : Colors.white.withValues(alpha: 0.65),
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Icon(
                  AppIcons.chevronRight,
                  size: 16,
                  color: Colors.white.withValues(alpha: 0.5),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
