import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/widgets/dialogs/room_dialog.dart';
import 'console_menu.dart';
import 'console_theme.dart';

/// What the mouse can do in the console: a gesture nobody is told about is
/// one nobody uses.
Future<void> showConsoleGestures(BuildContext context) => showRoomDialog<void>(
  context,
  builder: (context) {
    final t = context.l10n;
    final key = Platform.isMacOS ? '⌘' : 'Ctrl';
    return RoomDialog(
      title: t.conGestures,
      icon: Icons.mouse_outlined,
      iconColor: ConsoleInk.orange,
      body: [
        for (final (gesture, does) in [
          (t.conGestureBar, t.conGestureBarDoes),
          (t.conGestureDrag, t.conGestureDragDoes),
          (t.conGestureWheel(key), t.conGestureWheelDoes),
          (t.conGestureTabs, t.conGestureTabsDoes),
          (t.conGestureMiddle, t.conGestureMiddleDoes),
          (t.conGestureRight, t.conGestureRightDoes),
          (t.conGestureDrop, t.conGestureDropDoes),
          (consoleKeys('F'), t.conGestureFind),
          (consoleKeys('L'), t.pdClear),
        ])
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 2,
                  child: Text(
                    gesture,
                    style: const TextStyle(
                      color: ConsoleInk.orange,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  flex: 3,
                  child: Text(
                    does,
                    style: const TextStyle(
                      color: ConsoleInk.text,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  },
);
