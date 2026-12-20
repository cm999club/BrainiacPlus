import 'package:brainiac_plus/features/dashboard/services/project_runner.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('offeredRunTargets', () {
    test('no manifest targets offers all three', () {
      expect(offeredRunTargets(const []), RunTarget.values);
    });

    test('only the ids named in the manifest are offered', () {
      expect(offeredRunTargets(const ['web', 'android']), [
        RunTarget.web,
        RunTarget.android,
      ]);
    });

    test('order follows RunTarget.values, not the manifest', () {
      expect(offeredRunTargets(const ['android', 'linux']), [
        RunTarget.linux,
        RunTarget.android,
      ]);
    });

    test('unknown ids are ignored', () {
      expect(offeredRunTargets(const ['windows', 'ios', 'web']), [
        RunTarget.web,
      ]);
    });

    test('only unknown ids falls back to all three', () {
      expect(offeredRunTargets(const ['windows', 'ios']), RunTarget.values);
    });

    test('duplicates collapse', () {
      expect(offeredRunTargets(const ['web', 'web']), [RunTarget.web]);
    });
  });

  group('pickRunTarget', () {
    test('keeps the wanted target when it is offered', () {
      expect(
        pickRunTarget(RunTarget.web, [RunTarget.linux, RunTarget.web]),
        RunTarget.web,
      );
    });

    test('takes the first offered when the wanted one is not', () {
      expect(
        pickRunTarget(RunTarget.linux, [RunTarget.web, RunTarget.android]),
        RunTarget.web,
      );
    });

    test('an empty offer keeps the wanted target', () {
      expect(pickRunTarget(RunTarget.linux, const []), RunTarget.linux);
    });
  });
}
