import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_icons.dart';
import '../../widgets/hud/autonomy_dial.dart';
import '../tile_frame.dart';

/// «Autonomia»: quanto BrainiacPlus può fare da solo, e il risparmio
/// energia. Il selettore di sempre, senza la sua cornice: il vetro e il
/// titolo sono del widget.
class AutonomyTile extends ConsumerWidget {
  const AutonomyTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return TileFrame(
      title: context.l10n.boardTileLabel('autonomy', 'Autonomia'),
      icon: AppIcons.slidersHorizontal,
      child: const SingleChildScrollView(child: AutonomyDial(framed: false)),
    );
  }
}
