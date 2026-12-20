import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/providers/ai_settings_providers.dart';
import '../../../../core/services/model_suggestions_service.dart';
import '../settings_text.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// «Il tuo sistema»: l'hardware su cui girano i modelli locali.
///
/// Estratto da ai_services_tab, dove stava in mezzo a 1500 righe pur non
/// avendo niente a che fare con lo stato della schermata: legge un solo
/// provider e non tocca nessun campo mutabile. Fuori si legge, si prova
/// e si cambia senza rileggere il resto della scheda.
class HardwareDiagnosticsSection extends StatelessWidget {
  const HardwareDiagnosticsSection({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer(
      builder: (context, ref, child) {
        final hardwareAsync = ref.watch(hardwareInfoProvider);

        return hardwareAsync.when(
          data: (hardware) {
            final rows = <Widget>[
              _hardwareRow(
                icon: AppIcons.ram,
                label: context.l10n.hdTotalMemory,
                value: '${hardware.totalMemoryMB ~/ 1024} GB',
                detail: context.l10n.hdUsable(
                  hardware.availableForModel ~/ 1024,
                ),
              ),
              // cpuCores conta le CPU logiche: «Core della CPU 32» stava
              // proprio sopra «16-Core Processor», e la scheda si
              // contraddiceva.
              _hardwareRow(
                icon: AppIcons.cpu,
                label: context.l10n.hdThreads,
                value: '${hardware.cpuCores}',
                detail: hardware.cpuModel,
              ),
              // Lo schermo, non l'ingranaggio delle impostazioni: in una
              // pagina di impostazioni diceva altro. Diceva anche «linux»
              // e sotto «Linux 7.0…»: la versione basta, una volta, senza
              // la firma della build (vedi osVersionLabel).
              _hardwareRow(
                icon: AppIcons.os,
                label: context.l10n.settingsTabSystem,
                value: osVersionLabel(hardware.osVersion),
              ),
              // La VRAM è il valore, il nome il dettaglio: è il numero su
              // cui si calcola ogni giudizio dei consigliati, e stava
              // nella riga più tenue della scheda.
              if (hardware.hasGpu)
                _hardwareRow(
                  icon: AppIcons.gpu,
                  label: 'GPU',
                  value: gpuMemoryLabel(hardware.gpuMemoryMB, context.l10n),
                  detail: hardware.gpuName ?? context.l10n.hdDetected,
                ),
            ];
            // Due per riga quando la card è larga: quattro righe in colonna
            // lasciavano vuota la metà destra, e la scheda era la più alta
            // della pagina senza niente da premere.
            return LayoutBuilder(
              builder: (context, c) {
                final two = c.maxWidth >= 440;
                final width = two ? (c.maxWidth - 16) / 2 : c.maxWidth;
                return Wrap(
                  spacing: 16,
                  children: [
                    for (final row in rows) SizedBox(width: width, child: row),
                  ],
                );
              },
            );
          },
          loading: () => Padding(
            padding: const EdgeInsets.all(4),
            child: Row(
              children: [
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                SizedBox(width: 8),
                Text(
                  context.l10n.hdDetecting,
                  style: TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ],
            ),
          ),
          error: (err, stack) => Text(
            context.l10n.hdCannotDetect('$err'),
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
        );
      },
    );
  }

  /// Build single hardware row
  static Widget _hardwareRow({
    required IconData icon,
    required String label,
    required String value,
    String? detail,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Icon(icon, size: 16, color: Colors.white.withValues(alpha: 0.7)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(color: Colors.white60, fontSize: 11),
                ),
                Text(
                  value,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (detail != null) Text(detail, style: SettingsText.detail),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// VRAM in GB for the hardware card, or a plain «not read» — it used to
/// print «0 MB VRAM (if available)» whenever the size was unknown.
///
/// Col formattatore dei consigli: prima i GB sotto i 10 uscivano col punto
/// («2.0»), accanto ai «4,9 GB» dei modelli.
String gpuMemoryLabel(int? memoryMB, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  if (memoryMB == null || memoryMB <= 0) return t.hdVramNotRead;
  return t.hdVram(ModelSuggestionsService.formatGb(memoryMB));
}

/// La versione del sistema per la riga «Sistema», senza la firma della
/// build del kernel.
///
/// Su Linux Platform.operatingSystemVersion è tutta la riga di uname:
/// «Linux 7.0.0-34-generic #34-Ubuntu SMP PREEMPT_DYNAMIC Wed Sep  2
/// 14:29:37 UTC 2026». Da quando è il valore in grassetto era la riga più
/// lunga e più pesante della scheda, e andava a capo per dire la data in
/// cui è stato compilato il kernel. Si taglia dal «#»; gli altri sistemi
/// non lo hanno e restano come sono.
String osVersionLabel(String version) {
  final build = version.indexOf(' #');
  return build < 0 ? version : version.substring(0, build).trimRight();
}
