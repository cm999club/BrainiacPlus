import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../companion/hands/hands_client.dart';
import '../../craft_apps/craft_suite.dart';
import '../services/outgoing_scrub.dart';
import 'document_marks.dart';

/// The agent's pointer and boxes over the open window of another program.
///
/// ArtCraft lets nobody draw in its windows, so the desktop does it: the
/// BrainiacPlus extension of GNOME (`agent_marks.js`) lays them on the
/// window itself, below whatever covers it, and takes no click. Anywhere
/// else (no extension, another desktop, macOS, Windows) this does nothing
/// and the card in the chat is where the pointer is seen.
abstract final class WindowPointer {
  @visibleForTesting
  static Hands hands = HandsClient();

  static Future<void> show(
    CraftApp app,
    WindowView view,
    List<DocumentItem> changed, {
    required String label,
  }) async {
    final stops = [
      for (final item in changed)
        if (view.place(item.at) case final at?)
          {
            'x': at.left,
            'y': at.top,
            'width': at.width,
            'height': at.height,
            // The text leaves the app: no secret in it.
            'name': scrubSecretValues(item.name),
          },
    ];
    if (stops.isEmpty) return;
    try {
      await hands.call('mark', {
        'classes': [app.flatpakId, app.id],
        'window': [view.window.width, view.window.height],
        'label': scrubSecretValues(label),
        'stops': stops,
      });
    } on Object {
      // Only a sign on the screen: the work goes on without it.
    }
  }
}
