import 'dart:io';

import 'package:flutter/services.dart';

import '../app_update.dart';
import '../app_update_controller.dart';
import '../main_news.dart';
import 'app_updater.dart';

/// Quello che solo Android sa fare per un aggiornamento: il permesso
/// d'installare, il controllo della firma e l'installazione. Un'interfaccia,
/// così i test girano senza telefono.
abstract interface class ApkInstaller {
  /// La persona ha autorizzato BrainiacPlus a installare app.
  Future<bool> canInstall();

  /// Apre la pagina del sistema dove si dà quel permesso.
  Future<void> openInstallSettings();

  /// Rifiuta un APK che non è BrainiacPlus, che è più vecchio, o che è
  /// firmato con un'altra chiave.
  Future<void> check(String path);

  /// Passa l'APK al sistema. Se va, Android chiude l'app: la risposta arriva
  /// solo quando non è andata.
  Future<void> install(String path);
}

/// [ApkInstaller] sul canale di `AppUpdateInstaller.kt`.
class PlatformApkInstaller implements ApkInstaller {
  const PlatformApkInstaller({required this.doneTitle, required this.doneBody});

  /// La notifica che resta dopo l'aggiornamento, nella lingua dell'app: chi la
  /// mostra è il sistema, quando Dart non gira.
  final String Function() doneTitle;
  final String Function() doneBody;

  static const _channel = MethodChannel('brainiac/app_update');

  @override
  Future<bool> canInstall() async =>
      await _channel.invokeMethod<bool>('canInstall') ?? false;

  @override
  Future<void> openInstallSettings() =>
      _channel.invokeMethod<void>('openInstallSettings');

  @override
  Future<void> check(String path) =>
      _channel.invokeMethod<void>('check', {'path': path});

  @override
  Future<void> install(String path) => _channel.invokeMethod<void>('install', {
    'path': path,
    'doneTitle': doneTitle(),
    'doneBody': doneBody(),
  });
}

/// [UpdateBackend] dell'APK dei tester: le beta di GitHub, scaricate e
/// controllate come su Linux da [AppUpdater], e installate da Android.
class AndroidUpdateBackend implements UpdateBackend {
  AndroidUpdateBackend({
    required this.installer,
    required this.cacheDir,
    required AppUpdater Function(String cache) updater,
  }) : _build = updater;

  final ApkInstaller installer;

  /// La cartella della cache dell'app: il sistema la svuota se serve spazio.
  final Future<Directory> Function() cacheDir;

  final AppUpdater Function(String cache) _build;
  Future<AppUpdater>? _updater;

  Future<AppUpdater> _ready() => _updater ??= () async {
    final cache = await cacheDir();
    // Un aggiornamento riuscito chiude l'app prima che possa pulire: l'APK di
    // allora si toglie qui.
    final old = Directory('${cache.path}/.brainiac/updates');
    try {
      if (old.existsSync()) await old.delete(recursive: true);
    } on FileSystemException {
      // Resta un file nella cache: ci pensa il sistema.
    }
    return _build(cache.path);
  }();

  /// Sempre il canale beta: è lì che si pubblica l'APK. Una stabile più nuova
  /// che lo porta vince lo stesso.
  @override
  Future<AppRelease?> latest(UpdateChannel channel) async =>
      (await _ready()).latest(UpdateChannel.beta);

  /// Il telefono offre solo pacchetti pronti: il confronto col main non serve.
  @override
  Future<MainNews?> mainNews(List<String> bases) async => null;

  @override
  Future<File> download(
    AppRelease release, {
    void Function(double? progress)? onProgress,
    bool Function()? isCancelled,
  }) async => (await _ready()).download(
    release,
    onProgress: onProgress,
    isCancelled: isCancelled,
  );

  @override
  Future<void> verify(AppRelease release, File file) async {
    await (await _ready()).verify(release, file);
    await _onAndroid(() => installer.check(file.path));
  }

  @override
  Future<void> install(AppRelease release, File file) =>
      _onAndroid(() => installer.install(file.path));

  /// Android riapre l'app dalla notifica, non da qui.
  @override
  Future<void> relaunchAfterExit() async {}

  Future<void> _onAndroid(Future<void> Function() ask) async {
    try {
      await ask();
    } on PlatformException catch (e) {
      throw apkFailure(e.code);
    }
  }
}

/// Perché Android non ha installato ([code] di `AppUpdateInstaller.kt`), in
/// parole per la persona.
UpdateFailure apkFailure(String code) => switch (code) {
  'aborted' => const UpdateFailure(
    'Installazione annullata: niente è cambiato.',
    cancelled: true,
  ),
  'signature' => const UpdateFailure(
    'Questa copia è firmata con un\'altra chiave e Android non la lascia '
    'aggiornare. Disinstallala, installa l\'APK dalla pagina della release e '
    'ricollega il telefono al computer: succede una volta sola.',
  ),
  'older' => const UpdateFailure(
    'Il pacchetto non è più nuovo di quello installato: non lo installo.',
  ),
  'package' => const UpdateFailure(
    'Il pacchetto non è BrainiacPlus: non lo installo.',
  ),
  'storage' => const UpdateFailure(
    'Non c\'è abbastanza spazio sul telefono: liberane un po\' e riprova.',
  ),
  'blocked' => const UpdateFailure(
    'Il telefono ha bloccato l\'installazione: guarda le impostazioni di '
    'sicurezza, poi riprova.',
  ),
  'permission' => const UpdateFailure(
    'Manca il permesso d\'installare: autorizza BrainiacPlus e riprova.',
  ),
  _ => const UpdateFailure('Android non ha installato il pacchetto: riprova.'),
};
