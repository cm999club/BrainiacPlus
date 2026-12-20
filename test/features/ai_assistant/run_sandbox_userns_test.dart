// Review of 6476c16e, userns-off-refuses-forever: with
// user.max_user_namespaces=0 bwrap fails with ENOSPC, a refusal for good,
// not a passing error. The sysctl is handed in: nothing of the machine is
// read.
import 'package:brainiac_plus/features/ai_assistant/services/run_sandbox.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('6 · user namespaces switched off', () {
    const enospc =
        'bwrap: Creating new namespace failed: nesting depth or '
        '/proc/sys/user/max_*_namespaces exceeded (ENOSPC)';

    test('ENOSPC with max_user_namespaces at 0 is a refusal for good', () {
      expect(
        RunSandbox.namespaceRefused(enospc, maxUserNamespaces: () => '0\n'),
        isTrue,
      );
    });

    test('the same ENOSPC with namespaces allowed is not (a full table is '
        'not a switch)', () {
      expect(
        RunSandbox.namespaceRefused(enospc, maxUserNamespaces: () => '63000'),
        isFalse,
      );
      expect(
        RunSandbox.namespaceRefused(enospc, maxUserNamespaces: () => null),
        isFalse,
      );
    });
  });
}
