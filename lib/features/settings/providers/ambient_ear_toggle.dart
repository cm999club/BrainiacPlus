import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/autonomy_level.dart';
import 'extended_settings_provider.dart';

/// The autonomy level in force before the ear was opened, so closing it
/// goes back there instead of always to «Assistito».
///
/// Opening the ear means «Proattivo». Closing it used to mean «Assistito»
/// unconditionally: someone on «Solo su richiesta» who tried the ear and
/// closed it again found their cron automations silently switched on.
final levelBeforeEarProvider = StateProvider<AutonomyLevel?>((ref) => null);

/// Where the autonomy level lands when the ear is switched [on] or off.
AutonomyLevel earToggleTarget({
  required bool on,
  required AutonomyLevel current,
  AutonomyLevel? before,
}) {
  if (on) return AutonomyLevel.proactive;
  if (!current.allowsAmbientListening) return current;
  if (before != null && !before.allowsAmbientListening) return before;
  return AutonomyLevel.assisted;
}

/// Opens or closes the always-on ear through the one control that governs
/// it: the autonomy level. Takes a `read` so widgets (WidgetRef.read) and
/// controllers (Ref.read) share it.
void setAmbientEar(
  T Function<T>(ProviderListenable<T>) read, {
  required bool on,
}) {
  final current = read(extendedSettingsProvider);
  final level = current.autonomyLevel;
  final before = read(levelBeforeEarProvider);
  if (on && !level.allowsAmbientListening) {
    read(levelBeforeEarProvider.notifier).state = level;
  }
  final target = earToggleTarget(on: on, current: level, before: before);
  if (!on) read(levelBeforeEarProvider.notifier).state = null;
  if (target == level) return;
  read(
    extendedSettingsProvider.notifier,
  ).setSettings(current.copyWith(autonomyLevel: target));
}
