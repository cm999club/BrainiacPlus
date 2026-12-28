import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/app_update/app_update.dart';
import '../../../core/app_update/app_update_controller.dart';
import '../../../core/app_update/io/android_update.dart';
import '../../../core/app_update/io/app_updater.dart';
import '../../../core/config/app_version.dart';
import '../../../core/l10n/l10n.dart';

/// Questa app si aggiorna da GitHub: solo l'APK dei tester. Quella di Google
/// Play no, e non mostra niente di questa cartella.
final phoneSelfUpdatesProvider = Provider<bool>((_) => kAndroidTesterBuild);

/// Android: il permesso, il controllo della firma, l'installazione.
final apkInstallerProvider = Provider<ApkInstaller>(
  (ref) => PlatformApkInstaller(
    doneTitle: () => ref.read(appL10nProvider).pupDoneTitle,
    doneBody: () => ref.read(appL10nProvider).pupDoneBody,
  ),
);

/// Gli aggiornamenti dell'APK dei tester. Controlla da solo poco dopo
/// l'apertura e quando l'app torna davanti, se l'ultima risposta ha più di un
/// quarto d'ora; non scarica mai da solo.
final phoneUpdateControllerProvider = Provider<AppUpdateController>((ref) {
  final controller = AppUpdateController(
    backend: AndroidUpdateBackend(
      installer: ref.watch(apkInstallerProvider),
      cacheDir: getApplicationCacheDirectory,
      updater: (cache) => AppUpdater(
        kind: InstallKind.androidApk,
        home: cache,
        executable: '',
        currentVersion: kAppVersion,
      ),
    ),
    currentVersion: kAppVersion,
    kind: InstallKind.androidApk,
    firstCheck: const Duration(seconds: 3),
  )..setChannel(UpdateChannel.beta);
  if (ref.watch(phoneSelfUpdatesProvider)) {
    controller.start();
    final life = AppLifecycleListener(
      onResume: () =>
          unawaited(controller.checkIfOlderThan(const Duration(minutes: 15))),
    );
    ref.onDispose(life.dispose);
  }
  ref.onDispose(controller.dispose);
  return controller;
});

/// Lo stato di [phoneUpdateControllerProvider] per i widget.
final phoneUpdateStateProvider = Provider<AppUpdateState>((ref) {
  final ValueListenable<AppUpdateState> updates = ref.watch(
    phoneUpdateControllerProvider,
  );
  void changed() => ref.invalidateSelf();
  updates.addListener(changed);
  ref.onDispose(() => updates.removeListener(changed));
  return updates.value;
});
