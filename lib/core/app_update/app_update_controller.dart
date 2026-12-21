import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'app_update.dart';
import 'io/app_updater.dart';

/// Quello che [AppUpdateController] usa dell'[AppUpdater]: i test ne danno
/// uno finto.
abstract interface class UpdateBackend {
  Future<AppRelease?> latest();
  Future<File> download(
    AppRelease release, {
    void Function(double? progress)? onProgress,
    bool Function()? isCancelled,
  });
  Future<void> verify(AppRelease release, File file);
  Future<void> install(AppRelease release, File file);
  Future<void> relaunchAfterExit();
}

/// [UpdateBackend] sopra un [AppUpdater] vero.
class AppUpdaterBackend implements UpdateBackend {
  AppUpdaterBackend(this.updater);

  final AppUpdater updater;

  @override
  Future<AppRelease?> latest() => updater.latest();

  @override
  Future<File> download(
    AppRelease release, {
    void Function(double? progress)? onProgress,
    bool Function()? isCancelled,
  }) => updater.download(
    release,
    onProgress: onProgress,
    isCancelled: isCancelled,
  );

  @override
  Future<void> verify(AppRelease release, File file) =>
      updater.verify(release, file);

  @override
  Future<void> install(AppRelease release, File file) =>
      updater.install(release, file);

  @override
  Future<void> relaunchAfterExit() => updater.relaunchAfterExit();
}

/// Cosa sa l'app degli aggiornamenti, e il lavoro di «Aggiorna e riavvia».
///
/// Controlla da sola: una volta poco dopo l'avvio ([firstCheck]) e poi ogni
/// [every]. Un controllo è una richiesta anonima a github.com
/// (`releases/latest`), senza dati della macchina. Non scarica niente da
/// sola: il pacchetto si scarica solo col clic su «Aggiorna e riavvia».
class AppUpdateController extends ValueNotifier<AppUpdateState> {
  AppUpdateController({
    required UpdateBackend backend,
    required this.currentVersion,
    required InstallKind kind,
    this.firstCheck = const Duration(seconds: 20),
    this.every = const Duration(hours: 6),
  }) : _backend = backend,
       super(AppUpdateState(kind: kind));

  final UpdateBackend _backend;

  /// La versione che gira («2.1.0»).
  final String currentVersion;

  final Duration firstCheck;
  final Duration every;

  Timer? _first;
  Timer? _periodic;
  bool _cancel = false;
  bool _disposed = false;

  /// Accende i controlli periodici. Idempotente.
  void start() {
    if (_first != null || _periodic != null) return;
    _first = Timer(firstCheck, () {
      _first = null;
      unawaited(check());
      _periodic = Timer.periodic(every, (_) => unawaited(check()));
    });
  }

  void _set(AppUpdateState s) {
    if (!_disposed) value = s;
  }

  /// Chiede l'ultima release. Mentre un aggiornamento lavora, o è già
  /// installato, non cambia niente.
  Future<void> check() async {
    if (value.phase.busy || value.phase == UpdatePhase.installed) return;
    final latest = await _backend.latest();
    if (_disposed || value.phase.busy) return;
    if (latest == null) return; // offline: resta quello che si sapeva
    if (!isNewerVersion(latest.version, currentVersion)) {
      _set(AppUpdateState(kind: value.kind));
      return;
    }
    if (latest == value.release && value.phase != UpdatePhase.none) return;
    _set(
      AppUpdateState(
        phase: UpdatePhase.available,
        release: latest,
        kind: value.kind,
      ),
    );
  }

  /// Ferma lo scaricamento in corso.
  void cancel() {
    if (value.phase == UpdatePhase.downloading) _cancel = true;
  }

  /// Scarica, verifica e installa. True quando è installata: chi chiama
  /// fa ripartire l'app ([relaunchAfterExit] e poi l'uscita).
  Future<bool> apply() async {
    final release = value.release;
    if (release == null || value.phase.busy || !value.kind.selfUpdating) {
      return value.phase == UpdatePhase.installed;
    }
    if (value.phase == UpdatePhase.installed) return true;
    _cancel = false;
    _set(
      value.copyWith(
        phase: UpdatePhase.downloading,
        clearProgress: true,
        clearError: true,
      ),
    );
    try {
      final file = await _backend.download(
        release,
        onProgress: (p) => _set(value.copyWith(progress: p)),
        isCancelled: () => _cancel,
      );
      _set(value.copyWith(phase: UpdatePhase.verifying, clearProgress: true));
      await _backend.verify(release, file);
      _set(value.copyWith(phase: UpdatePhase.installing));
      await _backend.install(release, file);
      _set(value.copyWith(phase: UpdatePhase.installed));
      return true;
    } on UpdateFailure catch (e) {
      _set(
        value.copyWith(
          phase: e.cancelled ? UpdatePhase.available : UpdatePhase.failed,
          clearProgress: true,
          error: e.cancelled ? null : e.message,
          clearError: e.cancelled,
        ),
      );
      return false;
    } on Object {
      _set(
        value.copyWith(
          phase: UpdatePhase.failed,
          clearProgress: true,
          error: 'L\'aggiornamento non è andato: riprova.',
        ),
      );
      return false;
    }
  }

  /// Fa ripartire l'app quando questo processo è uscito.
  Future<void> relaunchAfterExit() => _backend.relaunchAfterExit();

  @override
  void dispose() {
    _disposed = true;
    _first?.cancel();
    _periodic?.cancel();
    super.dispose();
  }
}
