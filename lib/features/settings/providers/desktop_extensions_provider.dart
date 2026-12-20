import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/desktop/gnome_extension.dart';
import '../../dashboard/control_center/control_center_host.dart';

/// The GNOME Shell extension as this app carries and installs it.
final gnomeExtensionProvider = Provider<GnomeExtension>(
  (ref) => GnomeExtension.forThisApp(),
);

/// What the «Estensioni» section shows: what is on disk and in the
/// settings, and whether the shell is drawing the extension right now.
class DesktopExtensionView {
  const DesktopExtensionView({required this.status, required this.live});

  final GnomeExtensionStatus status;

  /// The extension is in the bar and talking to the app.
  final bool live;
}

final gnomeExtensionLiveProvider = Provider<bool>(
  (ref) => ref.read(controlCenterHostProvider).hosted,
);

final desktopExtensionProvider =
    FutureProvider.autoDispose<DesktopExtensionView>((ref) async {
      final status = await ref.watch(gnomeExtensionProvider).read();
      return DesktopExtensionView(
        status: status,
        live: status.present && ref.read(gnomeExtensionLiveProvider),
      );
    });
