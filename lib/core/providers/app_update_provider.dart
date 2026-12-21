import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app_update/app_update.dart';
import '../app_update/app_update_controller.dart';
import '../app_update/io/app_updater.dart';
import '../config/app_version.dart';
import '../platform/user_home.dart';

/// Gli aggiornamenti dell'app. Controlla da solo solo su Linux, l'unico
/// sistema col dialogo di chiusura che li offre e con pacchetti che l'app sa
/// installare (`.deb`, `.tar.gz`); su macOS e Windows, e nei test, non
/// chiede niente alla rete. Lo legge [linuxWindowLifecycleServiceProvider],
/// tenuto vivo dalla shell: lì parte il primo controllo.
final appUpdateControllerProvider = Provider<AppUpdateController>((ref) {
  final home = userHomeDir() ?? '';
  final executable = Platform.resolvedExecutable;
  final kind = installKindOf(
    executable: executable,
    home: home,
    linux: Platform.isLinux,
  );
  final controller = AppUpdateController(
    backend: AppUpdaterBackend(
      AppUpdater(kind: kind, home: home, executable: executable),
    ),
    currentVersion: kAppVersion,
    kind: kind,
  );
  if (Platform.isLinux && Platform.environment['FLUTTER_TEST'] != 'true') {
    controller.start();
  }
  ref.onDispose(controller.dispose);
  return controller;
});
