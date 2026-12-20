import 'package:flutter/widgets.dart';

import '../theme/app_icons.dart';
import '../widgets/dialogs/room_dialog.dart';
import 'phone_destructive.dart';

/// The confirm step of a phone action: the title, the phone it goes to, what
/// happens and what cannot be undone. Cancel, Esc and the close button answer
/// false; only the go button answers true. Cancel has the focus when it opens,
/// so Enter does not confirm by mistake.
Future<bool> confirmPhoneAction(BuildContext context, PhoneActionSpec spec) =>
    roomConfirm(
      context,
      title: spec.title,
      body: '${spec.target}\n${spec.body}\n${spec.irreversible}',
      keepKey: const ValueKey('phone.action.cancel'),
      dialogKey: const ValueKey('phone.action.dialog'),
      go: RoomAction(
        key: const ValueKey('phone.action.go'),
        label: spec.goLabel,
        icon: AppIcons.delete,
        tone: RoomActionTone.danger,
        onPressed: () {},
      ),
    );
