import 'package:brainiac_plus/features/settings/models/autonomy_level.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/ambient_ear_toggle.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../onboarding/wizard_test_utils.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('earToggleTarget', () {
    test('on is always proactive', () {
      for (final level in AutonomyLevel.values) {
        expect(
          earToggleTarget(on: true, current: level),
          AutonomyLevel.proactive,
        );
      }
    });

    test('off returns to the level before the ear, else assisted', () {
      expect(
        earToggleTarget(
          on: false,
          current: AutonomyLevel.proactive,
          before: AutonomyLevel.onDemand,
        ),
        AutonomyLevel.onDemand,
      );
      expect(
        earToggleTarget(on: false, current: AutonomyLevel.proactive),
        AutonomyLevel.assisted,
      );
      // Already closed: nothing moves.
      expect(
        earToggleTarget(on: false, current: AutonomyLevel.onDemand),
        AutonomyLevel.onDemand,
      );
    });
  });

  test('«solo su richiesta» → ear on → ear off lands back on «solo su '
      'richiesta», not on scheduled automations', () {
    final container = ProviderContainer(
      overrides: [
        extendedSettingsProvider.overrideWith(
          (ref) => FixedSettings(
            const ExtendedAppSettings(autonomyLevel: AutonomyLevel.onDemand),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    setAmbientEar(container.read, on: true);
    expect(
      container.read(extendedSettingsProvider).autonomyLevel,
      AutonomyLevel.proactive,
    );
    setAmbientEar(container.read, on: false);
    expect(
      container.read(extendedSettingsProvider).autonomyLevel,
      AutonomyLevel.onDemand,
    );
  });
}
