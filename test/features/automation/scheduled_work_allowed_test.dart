import 'package:brainiac_plus/features/automation/controllers/automation_scheduler.dart';
import 'package:brainiac_plus/features/settings/models/autonomy_level.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('scheduledWorkAllowed', () {
    test('serve che entrambi gli interruttori siano su', () {
      expect(
        scheduledWorkAllowed(
          level: AutonomyLevel.assisted,
          automationEnabled: true,
        ),
        isTrue,
      );
    });

    test('l\'interruttore generale spento ferma tutto', () {
      // Prima era cablato a `// TODO: Toggle`: si spegneva e le automazioni
      // pianificate partivano lo stesso.
      for (final level in AutonomyLevel.values) {
        expect(
          scheduledWorkAllowed(level: level, automationEnabled: false),
          isFalse,
          reason: 'con $level',
        );
      }
    });

    test('«a richiesta» ferma tutto anche a interruttore acceso', () {
      expect(
        scheduledWorkAllowed(
          level: AutonomyLevel.onDemand,
          automationEnabled: true,
        ),
        isFalse,
      );
    });
  });
}
