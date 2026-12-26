import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../phone_session_client.dart';
import '../phone_upload_client.dart';
import 'phone_session_providers.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

enum PhoneUploadStatus { waiting, sending, done, failed }

/// Un file che il telefono manda (o ha mandato) a un progetto del computer.
class PhoneUploadItem {
  final int id;
  final String project;
  final String projectName;
  final String name;

  /// Dove il file sta sul telefono.
  final String localPath;
  final int size;

  /// Byte che il computer ha confermato.
  final int confirmed;
  final PhoneUploadStatus status;

  /// Perché non è andato, per la persona.
  final String? error;

  /// Dove è finito nel progetto (`inbox/video.mp4`).
  final String? savedAs;

  const PhoneUploadItem({
    required this.id,
    required this.project,
    required this.projectName,
    required this.name,
    required this.localPath,
    required this.size,
    this.confirmed = 0,
    this.status = PhoneUploadStatus.waiting,
    this.error,
    this.savedAs,
  });

  double get fraction => size == 0 ? 1 : confirmed / size;

  bool get active =>
      status == PhoneUploadStatus.waiting ||
      status == PhoneUploadStatus.sending;

  PhoneUploadItem copyWith({
    int? confirmed,
    PhoneUploadStatus? status,
    String? error,
    bool clearError = false,
    String? savedAs,
  }) => PhoneUploadItem(
    id: id,
    project: project,
    projectName: projectName,
    name: name,
    localPath: localPath,
    size: size,
    confirmed: confirmed ?? this.confirmed,
    status: status ?? this.status,
    error: clearError ? null : (error ?? this.error),
    savedAs: savedAs ?? this.savedAs,
  );
}

/// «12,4 MB», «1,2 GB»: come la persona legge un peso.
String phoneBytesLabel(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1000 && unit < units.length - 1) {
    value /= 1000;
    unit++;
  }
  final digits = unit == 0 || value >= 100 ? 0 : 1;
  return '${value.toStringAsFixed(digits).replaceAll('.', ',')} ${units[unit]}';
}

/// Chi manda davvero un file. Sostituibile nei test.
final phoneUploadClientProvider = Provider<PhoneUploadClient>(
  (ref) => PhoneUploadClient(l10n: () => ref.read(appL10nProvider)),
);

/// Un file scelto sul telefono: dov'è, come si chiama, quanto pesa.
typedef PhonePickedFile = ({String path, String name, int size});

/// Chi sceglie i file sul telefono. Sostituibile nei test.
final phoneFilePickerProvider =
    Provider<Future<List<PhonePickedFile>> Function()>(
      (_) => () async {
        final result = await FilePicker.platform.pickFiles(
          allowMultiple: true,
          withData: false,
        );
        return [
          for (final f in result?.files ?? const <PlatformFile>[])
            if (f.path != null) (path: f.path!, name: f.name, size: f.size),
        ];
      },
    );

/// Gli invii del telefono, in fila: uno alla volta, perché sullo stesso
/// Wi-Fi due video insieme non arrivano prima, e il computer ne accetta uno
/// per telefono. Un invio caduto (rete, computer chiuso) riprova da solo un
/// paio di volte e poi aspetta «Riprova»: il computer tiene il parziale e
/// si riparte da dove si era arrivati.
class PhoneUploadsController extends StateNotifier<List<PhoneUploadItem>> {
  PhoneUploadsController(this._ref) : super(const []);

  final Ref _ref;

  AppLocalizations get _t => _ref.read(appL10nProvider);
  var _nextId = 0;
  var _pumping = false;
  PhoneUploadCancel? _cancel;
  int? _runningId;

  /// Quante volte un invio caduto riprova da solo, e quanto aspetta.
  static const autoRetries = [
    Duration(seconds: 3),
    Duration(seconds: 10),
    Duration(seconds: 30),
  ];

  /// Mette in fila [files] per il progetto [project].
  void add(String project, String projectName, List<PhonePickedFile> files) {
    state = [
      ...state,
      for (final f in files)
        PhoneUploadItem(
          id: _nextId++,
          project: project,
          projectName: projectName,
          name: f.name,
          localPath: f.path,
          size: f.size,
        ),
    ];
    unawaited(_pump());
  }

  /// Rimette in fila un invio fallito.
  void retry(int id) {
    _update(
      id,
      (i) => i.copyWith(status: PhoneUploadStatus.waiting, clearError: true),
    );
    unawaited(_pump());
  }

  /// Ferma l'invio in corso, o toglie dalla fila uno che aspetta.
  void stop(int id) {
    if (_runningId == id) {
      _cancel?.cancel();
      return;
    }
    _update(
      id,
      (i) => i.status == PhoneUploadStatus.waiting
          ? i.copyWith(status: PhoneUploadStatus.failed, error: _t.pupStopped)
          : i,
    );
  }

  /// Toglie dall'elenco quelli finiti (andati o no).
  void clearFinished() {
    state = [
      for (final i in state)
        if (i.active) i,
    ];
    if (state.isEmpty) unawaited(_clearPickerCache());
  }

  Future<void> _pump() async {
    if (_pumping) return;
    _pumping = true;
    try {
      while (mounted) {
        final next = state
            .where((i) => i.status == PhoneUploadStatus.waiting)
            .firstOrNull;
        if (next == null) break;
        await _sendWithRetries(next);
      }
    } finally {
      _pumping = false;
    }
    // Solo se tutto è andato: un invio fallito si riprova dalla stessa copia.
    if (mounted && state.every((i) => i.status == PhoneUploadStatus.done)) {
      unawaited(_clearPickerCache());
    }
  }

  Future<void> _sendWithRetries(PhoneUploadItem item) async {
    for (var attempt = 0; ; attempt++) {
      final error = await _sendOnce(item);
      if (!mounted) return;
      if (error == null) return;
      final transient = error.code == 'offline' || error.code == 'timeout';
      if (!transient || attempt >= autoRetries.length) {
        _update(
          item.id,
          (i) =>
              i.copyWith(status: PhoneUploadStatus.failed, error: error.reason),
        );
        return;
      }
      _update(
        item.id,
        (i) => i.copyWith(
          status: PhoneUploadStatus.waiting,
          error: _t.pupRetrySoon(error.reason),
        ),
      );
      await Future<void>.delayed(autoRetries[attempt]);
      final now = state.where((i) => i.id == item.id).firstOrNull;
      // Fermato o tolto mentre aspettava.
      if (now == null || now.status != PhoneUploadStatus.waiting) return;
    }
  }

  /// Un tentativo: null se è andato, l'errore altrimenti.
  Future<PhoneApiException?> _sendOnce(PhoneUploadItem item) async {
    final link = _ref.read(phoneLinkProvider);
    final pairing = link.pairing;
    final address = _ref.read(phoneSessionClientProvider).connectedAddress;
    if (pairing == null ||
        !pairing.hasToken ||
        pairing.fingerprint == null ||
        address == null) {
      return PhoneApiException('offline', _t.pupUnreachable);
    }
    final file = File(item.localPath);
    if (!file.existsSync()) {
      return PhoneApiException('readError', _t.pupGone);
    }
    final cancel = _cancel = PhoneUploadCancel();
    var shown = -(1 << 30);
    _runningId = item.id;
    _update(
      item.id,
      (i) => i.copyWith(status: PhoneUploadStatus.sending, clearError: true),
    );
    try {
      final saved = await _ref
          .read(phoneUploadClientProvider)
          .send(
            target: (
              host: address.host,
              port: address.port,
              deviceId: pairing.deviceId!,
              token: pairing.token!,
              fingerprint: pairing.fingerprint!,
            ),
            project: item.project,
            name: item.name,
            size: item.size,
            read: (offset) => file.openRead(offset),
            // Una conferma ogni pezzo da 256 KB: l'elenco si ridisegna ogni
            // 2 MB, che a occhio è lo stesso.
            onProgress: (n) {
              if (n - shown < 2 * 1024 * 1024 && n < item.size) return;
              shown = n;
              _update(item.id, (i) => i.copyWith(confirmed: n));
            },
            cancel: cancel,
          );
      _update(
        item.id,
        (i) => i.copyWith(
          status: PhoneUploadStatus.done,
          confirmed: item.size,
          savedAs: saved,
        ),
      );
      return null;
    } on PhoneApiException catch (e) {
      if (e.code == 'cancelled') {
        _update(
          item.id,
          (i) => i.copyWith(
            status: PhoneUploadStatus.failed,
            error: _t.pupStoppedResume,
          ),
        );
        return null;
      }
      return e;
    } catch (_) {
      return PhoneApiException('readError', _t.pupCantRead);
    } finally {
      _runningId = null;
      _cancel = null;
    }
  }

  void _update(int id, PhoneUploadItem Function(PhoneUploadItem) change) {
    if (!mounted) return;
    state = [for (final i in state) i.id == id ? change(i) : i];
  }

  /// Su Android il selettore copia i file scelti nella cache dell'app: un
  /// video da qualche GB resta lì finché non lo si libera.
  Future<void> _clearPickerCache() async {
    if (!Platform.isAndroid) return;
    try {
      await FilePicker.platform.clearTemporaryFiles();
    } catch (_) {
      // Pulizia di cortesia: la cache la libera anche il sistema.
    }
  }
}

final phoneUploadsProvider =
    StateNotifierProvider<PhoneUploadsController, List<PhoneUploadItem>>(
      PhoneUploadsController.new,
    );
