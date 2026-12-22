import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'app_update.dart';
import 'io/app_updater.dart';
import 'main_news.dart';

/// Quello che [AppUpdateController] usa dell'[AppUpdater]: i test ne danno
/// uno finto.
abstract interface class UpdateBackend {
  Future<AppRelease?> latest(UpdateChannel channel);

  /// Cosa ha il main in più della prima di [bases] che GitHub conosce; null
  /// se non risponde.
  Future<MainNews?> mainNews(List<String> bases);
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
  Future<AppRelease?> latest(UpdateChannel channel) => updater.latest(channel);

  @override
  Future<MainNews?> mainNews(List<String> bases) => updater.mainNews(bases);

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
/// Controlla da sola: una volta poco dopo l'avvio ([firstCheck]) e poi quando
/// l'ultima risposta ha più di [every]. L'età si legge sull'orologio ogni
/// [tick], perché i timer si fermano mentre il computer dorme. Chi mostra lo
/// stato chiede [checkIfOlderThan]: il dialogo di chiusura lo fa ogni volta
/// che si apre. Un controllo sono richieste anonime a GitHub, senza dati
/// della macchina, sul canale scelto ([channel]) e sul main ([MainNews]). Non scarica niente da
/// sola: il pacchetto si scarica solo col clic su «Aggiorna e riavvia».
class AppUpdateController extends ValueNotifier<AppUpdateState> {
  AppUpdateController({
    required UpdateBackend backend,
    required this.currentVersion,
    required InstallKind kind,
    this.firstCheck = const Duration(seconds: 20),
    this.every = const Duration(hours: 1),
    this.tick = const Duration(minutes: 10),
    this.currentCommit = '',
    DateTime Function()? now,
  }) : _backend = backend,
       _now = now ?? DateTime.now,
       super(AppUpdateState(kind: kind));

  final UpdateBackend _backend;

  /// La versione che gira («2.1.0»).
  final String currentVersion;

  /// Il commit da cui è costruita, se la build lo dice; vuoto altrimenti.
  final String currentCommit;

  final Duration firstCheck;
  final Duration every;
  final Duration tick;

  final DateTime Function() _now;

  /// Quando GitHub ha risposto l'ultima volta per questo canale.
  DateTime? _answeredAt;

  Timer? _first;
  Timer? _periodic;
  bool _cancel = false;
  bool _disposed = false;

  /// Conta i controlli: la risposta di uno superato (canale cambiato, un
  /// altro partito dopo) si butta.
  int _checkId = 0;

  UpdateChannel _channel = UpdateChannel.stable;

  /// Il canale che i controlli guardano.
  UpdateChannel get channel => _channel;

  /// Cambia canale. L'offerta dell'altro canale non vale più; il controllo
  /// nuovo lo chiede chi chiama ([check]). Un aggiornamento già partito
  /// finisce.
  void setChannel(UpdateChannel channel) {
    if (channel == _channel) return;
    _channel = channel;
    _checkId++;
    _answeredAt = null;
    if (value.phase.busy || value.phase == UpdatePhase.installed) return;
    _set(AppUpdateState(kind: value.kind));
  }

  /// Accende i controlli periodici. Idempotente.
  void start() {
    if (_first != null || _periodic != null) return;
    _first = Timer(firstCheck, () {
      _first = null;
      unawaited(check());
      _periodic = Timer.periodic(
        tick,
        (_) => unawaited(checkIfOlderThan(every)),
      );
    });
  }

  void _set(AppUpdateState s) {
    if (!_disposed) value = s;
  }

  /// Controlla solo se l'ultima risposta ha più di [age] (o non c'è), e se
  /// un controllo non è già in corso.
  Future<void> checkIfOlderThan(Duration age) async {
    if (value.lastCheck == UpdateCheck.checking) return;
    final at = _answeredAt;
    if (at != null) {
      final passed = _now().difference(at);
      // Un orologio spostato indietro non blocca i controlli.
      if (!passed.isNegative && passed < age) return;
    }
    await check();
  }

  /// Chiede l'ultima release del canale e poi, saputa quella, il main. Mentre un aggiornamento lavora, o è
  /// già installato, non cambia niente.
  Future<void> check() async {
    if (value.phase.busy || value.phase == UpdatePhase.installed) return;
    final id = ++_checkId;
    _set(value.copyWith(lastCheck: UpdateCheck.checking));
    final latest = await _backend.latest(_channel);
    if (_disposed || id != _checkId) return;
    if (value.phase.busy || value.phase == UpdatePhase.installed) {
      _set(value.copyWith(lastCheck: UpdateCheck.done));
      return;
    }
    if (latest == null) {
      // Offline: resta quello che si sapeva.
      _set(value.copyWith(lastCheck: UpdateCheck.unreachable));
      return;
    }
    _answeredAt = _now();
    final known = value.offered ? value.release : null;
    final offer = isNewerVersion(latest.version, currentVersion)
        ? latest
        : null;
    if (offer == known) {
      // Resta anche il confronto col main, finché non arriva quello nuovo.
      _set(value.copyWith(lastCheck: UpdateCheck.done));
    } else {
      _set(
        AppUpdateState(
          phase: offer == null ? UpdatePhase.none : UpdatePhase.available,
          release: offer,
          kind: value.kind,
          lastCheck: UpdateCheck.done,
        ),
      );
    }
    final news = await _backend.mainNews([
      if (offer != null)
        offer.tag
      else ...[
        if (currentCommit.isNotEmpty) currentCommit,
        'v$currentVersion',
      ],
    ]);
    if (_disposed || id != _checkId) return;
    _set(value.copyWith(main: news, mainUnreachable: news == null));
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
