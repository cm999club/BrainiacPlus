import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/theme/brand.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../../core/widgets/cosmic/neon_orbit.dart';
import '../../../core/widgets/cosmic/neon_powers.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Prima tappa: chi sono. Nessun controllo e nessuna richiesta — solo
/// l'identità del Core, tre righe VERE su cosa sa fare e i poteri, ognuno
/// con la sua scena dal vivo. Le promesse vaghe («il tuo assistente
/// definitivo») sono bandite: ogni riga corrisponde a una funzione che
/// esiste davvero nell'app.
class IdentityStep extends StatelessWidget {
  final VoidCallback onNext;
  final VoidCallback onSkip;

  const IdentityStep({super.key, required this.onNext, required this.onSkip});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 880),
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
                child: LayoutBuilder(
                  builder: (context, c) {
                    final wide = c.maxWidth >= 720;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Center(
                          child: NeonOrbit(
                            size: 190,
                            child: BrandMark(size: 64),
                          ),
                        ),
                        const SizedBox(height: 18),
                        const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              'BRAINIAC',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 30,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 4,
                              ),
                            ),
                            SizedBox(width: 6),
                            Text(
                              'PLUS',
                              style: TextStyle(
                                color: Neon.orange,
                                fontSize: 30,
                                fontWeight: FontWeight.w300,
                                letterSpacing: 4,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Center(child: NeonEyebrow(context.l10n.wzBrainIsYours)),
                        const SizedBox(height: 24),
                        _truths(context, wide),
                        const SizedBox(height: 28),
                        Text(
                          context.l10n.wzWhatYouCanDo,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          context.l10n.wzTapCard,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.75),
                            fontSize: 14,
                          ),
                        ),
                        const SizedBox(height: 14),
                        NeonPowersShowcase(
                          keyPrefix: 'wizard.identity',
                          columns: wide ? 3 : 2,
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  TextButton(
                    onPressed: onSkip,
                    style: TextButton.styleFrom(foregroundColor: Neon.lilac),
                    child: Text(context.l10n.wzSkip),
                  ),
                  const SizedBox(width: 16),
                  SizedBox(
                    width: 220,
                    child: NeonButton(
                      label: context.l10n.wzBegin,
                      icon: AppIcons.arrowRight,
                      onPressed: onNext,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static List<(IconData, Color, String)> _truthLines(BuildContext context) => [
    (AppIcons.terminal, Neon.violet, context.l10n.wzTruthChat),
    (AppIcons.folderOpen, Neon.orange, context.l10n.wzTruthProjects),
    (AppIcons.schedule, Neon.magenta, context.l10n.wzTruthAutomations),
  ];

  Widget _truths(BuildContext context, bool wide) {
    final cards = [
      for (final (icon, color, text) in _truthLines(context))
        NeonGlass(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              NeonIconBadge(icon: icon, color: color, size: 34),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  text,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.88),
                    fontSize: 14,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        ),
    ];
    if (!wide) {
      return Column(
        children: [
          for (final c in cards)
            Padding(padding: const EdgeInsets.only(bottom: 10), child: c),
        ],
      );
    }
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, c) in cards.indexed) ...[
            if (i > 0) const SizedBox(width: 10),
            Expanded(child: c),
          ],
        ],
      ),
    );
  }
}
