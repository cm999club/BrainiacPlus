/// «Smettere di tracciare .env?», asked by «Variabili d'ambiente» and by
/// «Motore AI» before git stops following the project's `.env` (the key
/// would end up in the commits).
library;

import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

import '../../../../core/widgets/dialogs/room_dialog.dart';

/// True when the person confirms that git stops following [name].
Future<bool> confirmUntrackEnv(BuildContext context, {String name = '.env'}) =>
    roomConfirm(
      context,
      title: context.l10n.untrackTitle(name),
      body: context.l10n.untrackBody,
      go: RoomAction(
        key: const ValueKey('env-untrack-confirm'),
        label: context.l10n.engineStopTracking,
        tone: RoomActionTone.primary,
        onPressed: () {},
      ),
    );
