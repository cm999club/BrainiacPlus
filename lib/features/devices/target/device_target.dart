import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../settings/providers/extended_settings_provider.dart';

/// Dove lavorano gli strumenti dell'agente: sul PC o su un telefono
/// collegato. Il modello gira sempre sul PC; cambia dove si eseguono i
/// passi. Uno solo per volta, condiviso da PC e telefoni.
class DeviceTarget {
  /// L'id del dispositivo collegato; null = questo PC.
  final String? deviceId;

  const DeviceTarget._(this.deviceId);

  static const pc = DeviceTarget._(null);

  const DeviceTarget.phone(String id) : deviceId = id;

  bool get isPc => deviceId == null;

  /// Sul filo e nelle preferenze: `pc` o l'id del dispositivo.
  String toJson() => deviceId ?? 'pc';

  /// Ciò che non si capisce è il PC: un bersaglio illeggibile non deve
  /// mandare i passi dell'agente su un dispositivo.
  static DeviceTarget fromJson(Object? raw) {
    if (raw is! String) return pc;
    final id = raw.trim();
    if (id.isEmpty || id == 'pc') return pc;
    return DeviceTarget.phone(id);
  }

  @override
  bool operator ==(Object other) =>
      other is DeviceTarget && other.deviceId == deviceId;

  @override
  int get hashCode => deviceId.hashCode;

  @override
  String toString() => 'DeviceTarget(${toJson()})';
}

const _prefsKey = 'device_target_v1';

/// Il bersaglio scelto, ricordato fra un avvio e l'altro. Se il
/// dispositivo non c'è più, torna il PC ([reconcile]).
class DeviceTargetController extends StateNotifier<DeviceTarget> {
  DeviceTargetController() : super(DeviceTarget.pc) {
    loaded = _load();
  }

  /// Completa quando la scelta ricordata è stata letta.
  late final Future<void> loaded;

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = DeviceTarget.fromJson(prefs.getString(_prefsKey));
      if (mounted && state == DeviceTarget.pc) state = saved;
    } catch (_) {
      // Niente preferenze: si resta sul PC.
    }
  }

  Future<void> select(DeviceTarget target) async {
    if (state == target) return;
    state = target;
    await _save();
  }

  /// [linkedIds]: i dispositivi collegati adesso. Un bersaglio che non è
  /// fra loro torna il PC.
  Future<void> reconcile(Set<String> linkedIds) async {
    await loaded;
    final id = state.deviceId;
    if (id == null || linkedIds.contains(id)) return;
    state = DeviceTarget.pc;
    await _save();
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, state.toJson());
    } catch (_) {}
  }
}

final deviceTargetProvider =
    StateNotifierProvider<DeviceTargetController, DeviceTarget>(
      (ref) => DeviceTargetController(),
    );

/// Tiene il bersaglio coerente con i dispositivi collegati: tolto
/// l'ultimo collegamento, si torna al PC.
final deviceTargetSyncProvider = Provider<void>((ref) {
  final controller = ref.read(deviceTargetProvider.notifier);
  void sync(Iterable<String> ids) =>
      unawaited(controller.reconcile(ids.toSet()));

  final ids = ref.read(
    extendedSettingsProvider.select(
      (s) => [for (final d in s.linkedDevices) d.id],
    ),
  );
  sync(ids);
  ref.listen(
    extendedSettingsProvider.select(
      (s) => [for (final d in s.linkedDevices) d.id].join(','),
    ),
    (_, joined) => sync(joined.isEmpty ? const [] : joined.split(',')),
  );
});
