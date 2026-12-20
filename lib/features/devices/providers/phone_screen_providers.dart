import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/device_link/device_link_server.dart';
import 'device_link_providers.dart';

/// Una domanda al telefono sulla sua sessione dati.
typedef PhoneAsk =
    Future<Map<String, Object?>> Function(
      String method,
      Map<String, Object?> params,
    );

/// Ogni quanto si chiede lo schermo mentre «Dal vivo» è acceso: il
/// telefono lo fotografa e lo manda in qualche centinaio di KB, più spesso
/// pesa sulla batteria e sulla rete senza far vedere di più.
const kPhoneScreenLiveEvery = Duration(seconds: 3);

/// Quanto aspettare una fotografia prima di dire che il telefono non
/// risponde.
const kPhoneScreenTimeout = Duration(seconds: 10);

/// Larghezza chiesta al telefono, in pixel: abbastanza per leggere la
/// cornice di 240 punti anche su uno schermo HiDPI.
const kPhoneScreenWidth = 480;

/// Perché lo schermo non c'è, detto da chi lo mostra.
enum PhoneScreenProblem {
  /// Il telefono non ha la sessione aperta (app chiusa, rete diversa).
  offline,

  /// Ha la sessione ma non ha risposto in tempo.
  timeout,

  /// Non sa mostrare lo schermo (app vecchia, iPhone).
  unsupported,

  /// Ci ha provato e non c'è riuscito.
  failed,
}

PhoneScreenProblem problemOf(Object error) {
  if (error is SessionRequestError) {
    return switch (error.code) {
      'offline' => PhoneScreenProblem.offline,
      'timeout' => PhoneScreenProblem.timeout,
      'unknownMethod' || 'noScreen' => PhoneScreenProblem.unsupported,
      _ => PhoneScreenProblem.failed,
    };
  }
  return PhoneScreenProblem.failed;
}

/// Quello che si vede dello schermo del telefono.
class PhoneScreenState {
  /// L'ultima fotografia (PNG); resta anche se la seguente fallisce.
  final Uint8List? png;
  final int width;
  final int height;

  /// Quando è arrivata [png].
  final DateTime? at;
  final bool loading;
  final bool live;
  final PhoneScreenProblem? problem;

  const PhoneScreenState({
    this.png,
    this.width = 0,
    this.height = 0,
    this.at,
    this.loading = false,
    this.live = false,
    this.problem,
  });

  PhoneScreenState copyWith({
    Uint8List? png,
    int? width,
    int? height,
    DateTime? at,
    bool? loading,
    bool? live,
    PhoneScreenProblem? problem,
    bool clearProblem = false,
  }) => PhoneScreenState(
    png: png ?? this.png,
    width: width ?? this.width,
    height: height ?? this.height,
    at: at ?? this.at,
    loading: loading ?? this.loading,
    live: live ?? this.live,
    problem: clearProblem ? null : problem ?? this.problem,
  );
}

/// Lo schermo di un telefono collegato: una fotografia a richiesta, o una
/// ogni [kPhoneScreenLiveEvery] con [setLive]. Mai in background: il
/// provider si chiude quando la pagina che lo guarda si chiude, e il timer
/// con lui. Le fotografie stanno solo in memoria.
class PhoneScreenController extends StateNotifier<PhoneScreenState> {
  PhoneScreenController(
    this._ask, {
    DateTime Function()? clock,
    Timer Function(Duration, void Function())? every,
  }) : _clock = clock ?? DateTime.now,
       _every = every ?? _periodic,
       super(const PhoneScreenState());

  final PhoneAsk _ask;
  final DateTime Function() _clock;
  final Timer Function(Duration, void Function()) _every;
  Timer? _timer;

  static Timer _periodic(Duration d, void Function() tick) =>
      Timer.periodic(d, (_) => tick());

  /// Chiede una fotografia adesso. Una alla volta: se un'altra è in volo,
  /// non fa niente.
  Future<void> refresh() async {
    if (!mounted || state.loading) return;
    state = state.copyWith(loading: true);
    try {
      final r = await _ask('phone.screen', const {
        'width': kPhoneScreenWidth,
      }).timeout(kPhoneScreenTimeout);
      final raw = r['png'];
      if (raw is! String) throw const FormatException('png');
      final png = base64Decode(raw);
      if (!mounted) return;
      state = state.copyWith(
        png: png,
        width: (r['width'] as num?)?.toInt() ?? 0,
        height: (r['height'] as num?)?.toInt() ?? 0,
        at: _clock(),
        loading: false,
        clearProblem: true,
      );
    } on TimeoutException {
      _fail(PhoneScreenProblem.timeout);
    } catch (e) {
      _fail(problemOf(e));
    }
  }

  void _fail(PhoneScreenProblem problem) {
    if (!mounted) return;
    // Un telefono che non sa mostrare lo schermo non lo saprà fra 3 s.
    final stop = problem == PhoneScreenProblem.unsupported;
    if (stop) _timer?.cancel();
    state = state.copyWith(
      loading: false,
      problem: problem,
      live: stop ? false : null,
    );
  }

  /// Accende o spegne le fotografie periodiche.
  void setLive(bool on) {
    if (!mounted) return;
    _timer?.cancel();
    _timer = null;
    state = state.copyWith(live: on);
    if (!on) return;
    unawaited(refresh());
    _timer = _every(kPhoneScreenLiveEvery, () => unawaited(refresh()));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

/// La domanda a un telefono per id, sulla porta dei telefoni. Sostituibile
/// nei test.
final phoneAskProvider = Provider<PhoneAsk Function(String deviceId)>((ref) {
  final server = ref.watch(deviceLinkServerProvider);
  return (id) =>
      (method, params) => server.request(id, method, params);
});

final phoneScreenProvider = StateNotifierProvider.autoDispose
    .family<PhoneScreenController, PhoneScreenState, String>(
      (ref, id) => PhoneScreenController(
        ref.watch(phoneAskProvider)(id),
        clock: ref.watch(linkClockProvider),
      ),
    );

/// Chi è il telefono, detto da lui (`phone.info`): sistema, versione,
/// modello, schermo, quanti file ha la cartella dell'app.
class PhoneFacts {
  final String? platform;
  final String? osVersion;
  final int? files;
  final Map<String, String> details;

  const PhoneFacts({
    this.platform,
    this.osVersion,
    this.files,
    this.details = const {},
  });

  factory PhoneFacts.fromJson(Map<String, Object?> j) {
    final raw = j['details'];
    return PhoneFacts(
      platform: j['platform'] as String?,
      osVersion: j['osVersion'] as String?,
      files: (j['files'] as num?)?.toInt(),
      details: raw is Map
          ? {
              for (final e in raw.entries)
                if (e.value != null && '${e.value}'.trim().isNotEmpty)
                  '${e.key}': '${e.value}',
            }
          : const {},
    );
  }

  /// «Google Pixel 8» o il solo modello, se il produttore è già dentro.
  String? get model {
    final m = details['model'];
    if (m == null) return null;
    final maker = details['manufacturer'];
    if (maker == null || m.toLowerCase().startsWith(maker.toLowerCase())) {
      return m;
    }
    return '${maker[0].toUpperCase()}${maker.substring(1)} $m';
  }
}

/// I fatti di un telefono online; si rileggono quando la sessione si apre.
final phoneFactsProvider = FutureProvider.autoDispose
    .family<PhoneFacts, String>((ref, id) async {
      final online =
          ref.watch(onlinePhonesProvider).valueOrNull?.contains(id) ?? false;
      if (!online) {
        throw const SessionRequestError('offline', 'offline');
      }
      final r = await ref.watch(phoneAskProvider)(id)('phone.info', const {});
      return PhoneFacts.fromJson(r);
    });
