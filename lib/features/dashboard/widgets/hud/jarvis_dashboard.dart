import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../board/board_controller.dart';
import '../../board/board_edit.dart';
import '../../board/board_grid.dart';
import '../../controllers/system_health_provider.dart';

/// La plancia: i widget scelti dall'utente, impaccati in una griglia di
/// corsie ([BoardGrid]); in modifica, con la sua barra sopra.
class JarvisDashboard extends ConsumerWidget {
  const JarvisDashboard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Il guardiano gira finché la plancia è aperta: le soglie diventano
    // notifiche senza che nessuno debba guardare i numeri. Sta qui e non in
    // un widget: togliere un widget non spegne le notifiche.
    ref.watch(systemHealthWatchProvider);
    // Il livello del microfono e la presenza si guardano nel Core, non qui:
    // ogni tick del livello ridisegnerebbe tutta la plancia.
    final edit = ref.watch(boardEditModeProvider);
    return Column(
      children: [
        if (edit) const BoardEditBar(),
        const Expanded(child: BoardGrid()),
      ],
    );
  }
}
