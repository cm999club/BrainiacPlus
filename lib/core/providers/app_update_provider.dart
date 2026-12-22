import 'dart:io';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_update/app_update.dart';
import '../app_update/app_update_controller.dart';
import '../app_update/io/app_updater.dart';
import '../config/app_version.dart';
import '../platform/user_home.dart';

/// Chiave delle preferenze per il canale degli aggiornamenti.
const String kUpdateChannelPrefKey = 'update_channel';

/// Il canale scelto, salvato in `shared_preferences`: parte da «stabile» e si
/// allinea al valore salvato appena letto.
class UpdateChannelNotifier extends StateNotifier<UpdateChannel> {
  UpdateChannelNotifier({Future<SharedPreferences>? prefs})
    : _prefs = prefs ?? SharedPreferences.getInstance(),
      super(UpdateChannel.stable) {
    _load();
  }

  final Future<SharedPreferences> _prefs;
  bool _chosen = false;

  Future<void> _load() async {
    try {
      final saved = (await _prefs).getString(kUpdateChannelPrefKey);
      if (mounted && !_chosen) state = UpdateChannel.fromName(saved);
    } on Object {
      // Preferenze illeggibili: resta «stabile».
    }
  }

  Future<void> select(UpdateChannel channel) async {
    _chosen = true;
    state = channel;
    try {
      await (await _prefs).setString(kUpdateChannelPrefKey, channel.name);
    } on Object {
      // Non salvato: vale fino alla chiusura dell'app.
    }
  }
}

final updateChannelProvider =
    StateNotifierProvider<UpdateChannelNotifier, UpdateChannel>(
      (ref) => UpdateChannelNotifier(),
    );

/// Gli aggiornamenti dell'app. Controlla da solo solo su Linux, l'unico
/// sistema col dialogo di chiusura che li offre e con pacchetti che l'app sa
/// installare (`.deb`, `.tar.gz`); su macOS e Windows chiede solo quando la
/// persona preme «Controlla ora» o cambia canale in Impostazioni → Sistema, e
/// offre la pagina della release. Nei test non chiede niente alla rete. Lo legge [linuxWindowLifecycleServiceProvider],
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
    currentCommit: kAppCommit,
    kind: kind,
  );
  ref.listen(
    updateChannelProvider,
    (_, channel) => controller.setChannel(channel),
    fireImmediately: true,
  );
  if (Platform.isLinux && Platform.environment['FLUTTER_TEST'] != 'true') {
    controller.start();
  }
  ref.onDispose(controller.dispose);
  return controller;
});

/// Lo stato di [appUpdateControllerProvider] per i widget.
final appUpdateStateProvider = Provider<AppUpdateState>((ref) {
  final ValueListenable<AppUpdateState> updates = ref.watch(
    appUpdateControllerProvider,
  );
  void changed() => ref.invalidateSelf();
  updates.addListener(changed);
  ref.onDispose(() => updates.removeListener(changed));
  return updates.value;
});

/// «Passa alla Beta»: sceglie il canale e controlla subito, così la beta
/// compare dove la persona ha premuto. [read] è il `read` di un `Ref` o di un
/// `WidgetRef`.
Future<void> chooseBetaChannel(
  T Function<T>(ProviderListenable<T> provider) read,
) async {
  // Il controller prima: ascolta il canale da quando esiste.
  final updates = read(appUpdateControllerProvider);
  await read(updateChannelProvider.notifier).select(UpdateChannel.beta);
  updates.setChannel(UpdateChannel.beta);
  await updates.check();
}
