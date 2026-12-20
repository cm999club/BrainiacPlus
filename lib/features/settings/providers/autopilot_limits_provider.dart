import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ai_assistant/services/autopilot_policy.dart';
import 'extended_settings_provider.dart';

/// I tetti dell'autopilota, dalle impostazioni. Guarda solo i suoi quattro
/// campi: cambiare la voce o un percorso non deve toccare chi lo legge.
final autopilotLimitsProvider = Provider<AutopilotLimits>((ref) {
  final (enabled, minutes, segments, tokensK) = ref.watch(
    extendedSettingsProvider.select(
      (s) => (
        s.autopilotEnabled,
        s.autopilotMaxMinutes,
        s.autopilotMaxSegments,
        s.autopilotMaxGeneratedK,
      ),
    ),
  );
  return AutopilotLimits(
    enabled: enabled,
    maxMinutes: minutes,
    maxSegments: segments,
    maxGeneratedTokens: tokensK * 1000,
  );
});
