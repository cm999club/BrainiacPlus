import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/services/ds4_binary_info.dart';
import '../../../core/services/ds4_log_errors.dart';

import '../../../core/services/ds4_control_service.dart';
import '../../../core/services/local_ai_presets.dart';
import '../../../core/services/ollama_service.dart';
import 'extended_settings_provider.dart';

/// Live reachability of a local backend, used for the honest status pill.
enum BackendLiveStatus { online, offline }

/// The DS4 lifecycle controller. Overridable in tests with a fake runner.
final ds4ControlServiceProvider = Provider<Ds4ControlService>((ref) {
  return Ds4ControlService();
});

/// Whether the DS4 control script is usable here (Linux + script present).
/// Drives whether Start/Stop/Log controls are shown.
final ds4ControlAvailableProvider = Provider<bool>((ref) {
  return ref.watch(ds4ControlServiceProvider).isAvailable;
});

/// Live reachability of the *currently selected* local backend.
///
/// Every preset speaks the OpenAI API, so a single `GET /v1/models` probe is a
/// uniform, locale-independent health check — no status-string parsing and no
/// process spawn just to read state. This is what replaces the misleading
/// static "Configured" badge: it reports whether the backend actually answers
/// right now, not merely that an endpoint is set.
///
/// Si ri-sonda da sé ogni [backendLiveRefreshProvider] finché qualcuno lo
/// legge, come [ollamaReachableProvider]. Prima la sonda la ripeteva solo la
/// testata del motore di allora (`RuntimeHeroCard`, poi sostituita dal mazzo
/// dei motori) con un timer suo, e stava solo nella scheda Motore: in
/// Sistema la riga «Registro del motore», e la
/// pillola della pagina del registro aperta da lì, restavano al valore letto
/// all'apertura — «DS4 acceso» sopra un log che diceva il server fermo. Chi
/// legge con `when` tiene il valore di prima durante il rinfresco.
final backendLiveStatusProvider = FutureProvider.autoDispose<BackendLiveStatus>(
  (ref) async {
    final settings = ref.watch(extendedSettingsProvider);
    final target = settings.aiTarget;
    final probe = ref.watch(backendLiveProbeProvider);
    final refresh = ref.watch(backendLiveRefreshProvider);
    var disposed = false;
    Timer? timer;
    ref.onDispose(() {
      disposed = true;
      timer?.cancel();
    });
    try {
      final reachable = await probe(
        target.baseUrl,
      ).timeout(_probeTimeout, onTimeout: () => false);
      return reachable ? BackendLiveStatus.online : BackendLiveStatus.offline;
    } finally {
      // Il rinfresco parte quando la sonda è finita, anche male: una sonda
      // che non torna non ne accumula altre, e una che fallisce non ferma
      // la spia per sempre.
      if (!disposed) timer = Timer(refresh, ref.invalidateSelf);
    }
  },
);

/// La domanda vera al motore scelto, `GET /v1/models` all'indirizzo dato:
/// iniettabile, così nessun test bussa alle porte di questa macchina.
final backendLiveProbeProvider =
    Provider<Future<bool> Function(String baseUrl)>((ref) => _probeServer);

/// Ogni quanto [backendLiveStatusProvider] richiede: la cadenza che aveva il
/// timer della testata. Iniettabile per i test.
final backendLiveRefreshProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 3),
);

/// Quanto aspetta una sonda di raggiungibilità prima di dire «spento».
///
/// Prima non c'era limite (il client aspetta una risposta fino a 20
/// minuti): un server che accetta la connessione e non risponde lasciava la
/// spia su «Controllo…» per sempre, e ogni rinfresco di 3 s lasciava aperta
/// un'altra richiesta. In loopback 2 s sono larghi.
const _probeTimeout = Duration(seconds: 2);

/// `GET /v1/models` con lo stesso limite anche sulla richiesta. Il solo
/// `.timeout` di chi aspetta faceva dire «spento» alla spia, ma la richiesta
/// restava aperta fino ai 20 minuti del client, e ogni rinfresco ne
/// aggiungeva un'altra. Il `.timeout` resta fuori per la connessione, che
/// verso un host che non risponde ha 30 s suoi.
Future<bool> _probeServer(String baseUrl) => OllamaService(
  baseUrl: baseUrl,
  receiveTimeout: _probeTimeout,
).isAvailable();

/// Se Ollama, proprio lui, risponde su questa macchina.
///
/// Non [backendLiveStatusProvider]: quello sonda il motore scelto, e con
/// DS4 o Qwen selezionati non dice niente di Ollama. Serve a «Installazione
/// di Ollama», che offriva di installarlo anche mentre era acceso.
/// autoDispose: una sonda in loopback solo finché la scheda è aperta.
final ollamaReachableProvider = FutureProvider.autoDispose<bool>((ref) async {
  // Prima una sonda sola, all'apertura: avviato Ollama da un terminale, la
  // spia del motore (che si ri-sonda ogni 3 s) diceva «Acceso» e qui si
  // offriva ancora di installarlo; spento, la sezione diceva che
  // «risponde». Stessa cadenza della spia. Chi legge con `when` tiene il
  // valore di prima durante il rinfresco: nessun lampeggio.
  final probe = ref.watch(ollamaProbeProvider);
  final refresh = ref.watch(ollamaReachableRefreshProvider);
  var disposed = false;
  Timer? timer;
  ref.onDispose(() {
    disposed = true;
    timer?.cancel();
  });
  // Il rinfresco parte quando la sonda è finita, non quando comincia: prima
  // una sonda che non tornava veniva rilanciata ogni 3 s, e le richieste si
  // accumulavano.
  final up = await probe().timeout(_probeTimeout, onTimeout: () => false);
  if (!disposed) timer = Timer(refresh, ref.invalidateSelf);
  return up;
});

/// La domanda vera a Ollama: iniettabile, così nessun test bussa a
/// 127.0.0.1:11434 e trova la macchina com'è.
final ollamaProbeProvider = Provider<Future<bool> Function()>(
  (ref) =>
      () => _probeServer(LocalAiPresets.ollamaBaseUrl),
);

/// Ogni quanto [ollamaReachableProvider] richiede. Iniettabile per i test.
final ollamaReachableRefreshProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 3),
);

/// Chi è il binario ds4 sul disco, e se il processo vivo è ancora quello.
final ds4BinaryReaderProvider = Provider<Ds4BinaryReader>(
  (ref) => Ds4BinaryReader(),
);

/// Riletto a ogni invalidazione: il binario cambia sotto i piedi
/// (ricompilazione, ripristino di uno snapshot), quindi non si memorizza.
final ds4BinaryInfoProvider = Provider<Ds4BinaryInfo>(
  (ref) => ref.watch(ds4BinaryReaderProvider).read(),
);

/// Gli ultimi errori nel log di ds4, estratti dalla coda grezza.
/// autoDispose: si rilegge quando il pannello si apre, non in eterno.
final ds4RecentErrorsProvider = FutureProvider.autoDispose<List<String>>((
  ref,
) async {
  final service = ref.watch(ds4ControlServiceProvider);
  if (!service.isAvailable) return const [];
  return ds4ErrorLines(await service.tailLog());
});
