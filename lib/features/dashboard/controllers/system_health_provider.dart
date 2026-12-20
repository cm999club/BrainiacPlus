import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/notification_service.dart';
import '../../../core/services/system_health.dart';
import '../../settings/providers/extended_settings_provider.dart';
import 'storage_controller.dart';
import 'system_metrics_provider.dart';

/// Il guardiano della macchina: legge il polling che già gira ogni due
/// secondi e trasforma le soglie in eventi.
///
/// Prima il numero c'era ma non diventava mai niente: l'unico sistema di
/// allarme era l'utente che apriva la schermata e faceva il conto. Qui
/// diventa una notifica di sistema — **una sola** per attraversamento di
/// soglia, grazie all'isteresi di [assessHealth] — e la riga che il Core
/// mostra finché il problema dura.
class SystemHealthNotifier extends StateNotifier<List<HealthVerdict>> {
  final Ref _ref;

  /// Le risorse di cui si è già parlato: sopravvive fra un giro e l'altro,
  /// ed è tutto ciò che rende «una volta sola» diverso da «ogni 2 secondi».
  Set<String> _armed = const {};

  SystemHealthNotifier(this._ref) : super(const []);

  /// Consuma un giro di misure. Ritorna le frasi annunciate, per i test.
  Future<List<String>> observe(
    SystemMetrics metrics,
    List<MountPoint> mounts,
  ) async {
    final step = assessHealth(
      cpuPercent: metrics.cpuUsage.round(),
      memoryPercent: metrics.memoryUsage.round(),
      // Lo swap conta solo se la macchina ne ha: senza, non si inventa un
      // verdetto su una risorsa che non esiste.
      swapPercent: metrics.swapTotalMB > 0
          ? metrics.swapUsagePercent.round()
          : null,
      freeMemoryMB: metrics.freeMemoryMB,
      totalMemoryMB: metrics.totalMemoryMB,
      disks: [
        for (final mount in mounts)
          (
            mount: mount.mountPoint,
            percent: mount.percentage,
            freeGB: mount.availableInGB.round(),
            totalGB: mount.sizeInGB.round(),
          ),
      ],
      armed: _armed,
    );
    _armed = step.armed;
    if (mounted) state = step.critical;

    final announced = <String>[];
    for (final verdict in step.toAnnounce) {
      announced.add(verdict.line);
      // Prima il guardiano era l'unico a mandare avvisi al desktop senza
      // guardare «Notifiche di sistema»: disco, memoria e CPU non si
      // potevano zittire. Il flag si legge qui, al momento dell'avviso;
      // isteresi e verdetto restano com'erano, così il Core li mostra
      // comunque.
      if (!_ref.read(extendedSettingsProvider).notificationsEnabled) continue;
      await _ref
          .read(systemNotifierProvider)
          .show(
            title: 'BrainiacPlus — ${verdict.subject}',
            body: verdict.measure,
          );
    }
    return announced;
  }
}

/// I verdetti sulle risorse sopra soglia, il peggiore per primo.
final systemHealthProvider =
    StateNotifierProvider<SystemHealthNotifier, List<HealthVerdict>>(
      SystemHealthNotifier.new,
    );

/// Tiene il guardiano al passo con le misure che già scorrono.
///
/// Guardato dalla plancia, come il sync dell'ascolto ambientale: finché una
/// finestra dell'app è aperta la macchina ha qualcuno che la guarda.
final systemHealthWatchProvider = Provider<void>((ref) {
  final metrics = ref.watch(systemMetricsProvider);
  final mounts = ref.watch(storageControllerProvider).valueOrNull ?? const [];
  // Fuori dal build: Riverpod vieta a un provider di modificarne un altro
  // mentre si costruisce, e il guardiano cambia lo stato dei verdetti.
  Future.microtask(
    () => ref.read(systemHealthProvider.notifier).observe(metrics, mounts),
  );
});
