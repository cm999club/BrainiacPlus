import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../dashboard/controllers/projects_provider.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../dashboard/widgets/hud/project_roots_sheet.dart';
import '../../providers/extended_settings_provider.dart';
import '../settings_action.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// «Cartelle dei progetti»: dove la plancia cerca i progetti.
///
/// Si cambiavano solo dal foglio della plancia ([ProjectRootsSheet]), e i
/// rimandi dell'app («aggiungi la cartella in Impostazioni → Strumenti →
/// Cartelle dei progetti») portavano a un posto che non c'era. Qui le
/// cartelle si leggono come le usa la scansione: [effectiveProjectRoots] con
/// quelle aggiunte, cioè le due predefinite prima, ogni cartella assoluta e
/// nessun doppione; la casa e le predefinite come le calcola il foglio.
/// «Gestisci» apre lo stesso foglio della plancia: si aggiungono e si
/// tolgono in un posto solo.
///
/// Una cartella che sul disco non c'è lo dice: la scansione la salta in
/// silenzio (`WorkspaceScanner`), e senza la riga sembrerebbe una cartella
/// senza progetti. Il disco si rilegge a ogni disegno, e quindi anche alla
/// chiusura del foglio, quando una cartella può essere nata o sparita.
class ProjectRootsSection extends ConsumerStatefulWidget {
  /// La cartella di casa da cui partono le predefinite. Null: `$HOME`, come
  /// il foglio della plancia. C'è per i test.
  final String? home;

  const ProjectRootsSection({super.key, this.home});

  /// Il colore delle righe quiete: l'etichetta «predefinita», la riga di
  /// una cartella che non c'è, la frase sotto l'elenco. Sulla notte del
  /// tema scuro il bianco al 60 % delle righe d'aiuto; sul vetro della card
  /// nel tema chiaro quel 60 % resta sotto 4,5:1, e serve l'80 %.
  static Color quietInkOf(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? Colors.white.withValues(alpha: 0.6)
      : Colors.white.withValues(alpha: 0.8);

  /// La riga sotto una cartella che sul disco non c'è.
  static const missingText = 'Non esiste: la scansione la salta.';

  @override
  ConsumerState<ProjectRootsSection> createState() =>
      _ProjectRootsSectionState();
}

class _ProjectRootsSectionState extends ConsumerState<ProjectRootsSection> {
  Future<void> _manage() async {
    await ProjectRootsSheet.show(context);
    // Aggiunte e tolte arrivano già dalle impostazioni; il disco no: una
    // cartella creata o sparita mentre il foglio era aperto si rilegge qui.
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final home = widget.home ?? userHomeDir() ?? '';
    final extra = ref.watch(
      extendedSettingsProvider.select((s) => s.projectRoots),
    );
    final fixed = effectiveProjectRoots(home: home).toSet();
    final roots = effectiveProjectRoots(home: home, extra: extra);
    final quiet = ProjectRootsSection.quietInkOf(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, root) in roots.indexed)
          _RootLine(
            key: ValueKey('projectRoots.$i'),
            path: root,
            fixed: fixed.contains(root),
            // La stessa domanda della scansione, che salta le cartelle
            // per cui è falsa.
            missing: !Directory(root).existsSync(),
            quiet: quiet,
          ),
        const SizedBox(height: 8),
        // La frase del foglio, la stessa: vale per ogni cartella qui sopra.
        Text(
          context.l10n.prAnyFolder,
          style: TextStyle(color: quiet, fontSize: 12.5, height: 1.4),
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: SettingsAction(
            key: const ValueKey('projectRoots.manage'),
            label: context.l10n.prManage,
            icon: AppIcons.edit,
            onPressed: _manage,
          ),
        ),
      ],
    );
  }
}

/// Una cartella: il percorso intero, che va a capo invece di uscire dalla
/// card; «predefinita» per le due che non si tolgono; sotto, se sul disco
/// non c'è, che la scansione la salta. Una riga sola per il lettore di
/// schermo.
class _RootLine extends StatelessWidget {
  const _RootLine({
    super.key,
    required this.path,
    required this.fixed,
    required this.missing,
    required this.quiet,
  });

  final String path;
  final bool fixed;
  final bool missing;
  final Color quiet;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              // L'ambra solo sul glifo: è un grafico, e 3:1 basta nei due
              // temi; la frase sotto resta del colore delle righe quiete.
              child: Icon(
                missing ? AppIcons.warning : AppIcons.folder,
                size: 15,
                color: missing ? HudTheme.amber : quiet,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    path,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12.5,
                      height: 1.4,
                      fontFamily: 'monospace',
                    ),
                  ),
                  if (missing)
                    Text(
                      context.l10n.prMissing,
                      style: TextStyle(color: quiet, fontSize: 12, height: 1.4),
                    ),
                ],
              ),
            ),
            if (fixed) ...[
              const SizedBox(width: 10),
              Text(
                'predefinita',
                style: TextStyle(color: quiet, fontSize: 11.5, height: 1.5),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
