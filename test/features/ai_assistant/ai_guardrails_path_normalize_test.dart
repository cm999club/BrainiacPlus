import 'package:brainiac_plus/features/ai_assistant/models/agent_profile.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_response_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_guardrails_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_orchestrator_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final guardrails = AiGuardrailsService();

  // Same allowlist as the registry's general-purpose agents.
  const libAgent = AgentProfile(
    id: 'lib',
    name: 'Lib',
    description: 'lib writer',
    allowedPaths: ['lib/'],
  );

  // An allowed prefix written without the trailing slash.
  const bareAgent = AgentProfile(
    id: 'bare',
    name: 'Bare',
    description: 'bare prefix',
    allowedPaths: ['lib'],
  );

  List<String>? filter(AgentProfile agent, String path) =>
      guardrails.filterFilePaths(agent, [path]);

  group('paths that dodge the blocklist are rejected', () {
    test('doubled slash before a locked file', () {
      expect(filter(libAgent, 'lib//main.dart'), isNull);
    });

    test('dot segment before a locked file', () {
      expect(filter(libAgent, './lib/main.dart'), isNull);
      expect(filter(libAgent, 'lib/./main.dart'), isNull);
    });

    test('parent segment that lands on a locked file', () {
      expect(filter(libAgent, 'lib/x/../main.dart'), isNull);
    });

    test('parent segments that leave the allowed prefix', () {
      expect(filter(libAgent, 'lib/x/../../main.dart'), isNull);
      expect(filter(libAgent, 'lib/../pubspec.yaml'), isNull);
    });

    test('parent segments that leave the project', () {
      expect(filter(libAgent, 'lib/../../outside.dart'), isNull);
      expect(filter(libAgent, '../lib/foo.dart'), isNull);
    });

    test('blocked prefixes ignore letter case', () {
      expect(filter(libAgent, 'lib/MAIN.dart'), isNull);
      expect(filter(libAgent, 'LIB/Main.dart'), isNull);
    });

    test('backslashes are rejected', () {
      expect(filter(libAgent, r'linux\..\lib/main.dart'), isNull);
      expect(filter(libAgent, r'lib/x\..\main.dart'), isNull);
      expect(filter(libAgent, r'lib\features\x.dart'), isNull);
    });

    test('absolute paths stay rejected', () {
      expect(filter(libAgent, '/lib/foo.dart'), isNull);
      expect(filter(libAgent, '/home/user/project/lib/foo.dart'), isNull);
      expect(filter(libAgent, '//lib/foo.dart'), isNull);
    });

    test('allowed prefix matches whole segments only', () {
      expect(filter(bareAgent, 'libevil/x.dart'), isNull);
      expect(filter(bareAgent, 'lib/x.dart'), ['lib/x.dart']);
    });

    test('empty and current-directory paths are rejected', () {
      expect(filter(libAgent, ''), isNull);
      expect(filter(libAgent, '.'), isNull);
      expect(filter(libAgent, 'lib/..'), isNull);
    });
  });

  group('allowed paths come back normalized', () {
    test('redundant segments are collapsed', () {
      expect(filter(libAgent, './lib/features/x.dart'), [
        'lib/features/x.dart',
      ]);
      expect(filter(libAgent, 'lib//features/./x.dart'), [
        'lib/features/x.dart',
      ]);
      expect(filter(libAgent, 'lib/a/../features/x.dart'), [
        'lib/features/x.dart',
      ]);
    });

    test('mixed list keeps only the safe entries, normalized', () {
      expect(
        guardrails.filterFilePaths(libAgent, [
          'lib//main.dart',
          './lib/ok.dart',
          '../evil.dart',
          'lib/fine.dart',
        ]),
        ['lib/ok.dart', 'lib/fine.dart'],
      );
    });
  });

  group('already-normal paths behave as before', () {
    test('null and empty input pass through', () {
      expect(guardrails.filterFilePaths(libAgent, null), isNull);
      expect(guardrails.filterFilePaths(libAgent, const []), isEmpty);
    });

    test('allowed files are returned unchanged', () {
      expect(filter(libAgent, 'lib/features/dashboard/x.dart'), [
        'lib/features/dashboard/x.dart',
      ]);
    });

    test('locked and blocked files stay rejected', () {
      expect(filter(libAgent, 'lib/main.dart'), isNull);
      expect(filter(libAgent, 'pubspec.yaml'), isNull);
      expect(filter(libAgent, 'android/app/build.gradle.kts'), isNull);
      expect(filter(libAgent, 'ios/Runner/Info.plist'), isNull);
      expect(filter(libAgent, 'build/x.dart'), isNull);
    });

    test('paths outside the allowlist stay rejected', () {
      expect(filter(libAgent, 'test/foo_test.dart'), isNull);
      expect(filter(libAgent, 'docs/a.md'), isNull);
    });

    test('an agent without allowed paths gets nothing', () {
      const none = AgentProfile(id: 'n', name: 'N', description: 'n');
      expect(filter(none, 'lib/x.dart'), isNull);
    });
  });

  test('a parsed reply lists only the normalized, permitted files', () {
    final orchestrator = AiOrchestratorService(
      registry: AgentRegistry(),
      guardrails: guardrails,
    );
    final decision = orchestrator.route('fai una review del codice');
    expect(decision.agent.id, 'code_review');

    final parsed = AgentResponseParser().parse(
      'vedi lib//main.dart e lib/features/dashboard/a.dart',
    );
    expect(parsed.filesPaths, [
      'lib//main.dart',
      'lib/features/dashboard/a.dart',
    ]);

    expect(orchestrator.sanitizePaths(decision, parsed.filesPaths), [
      'lib/features/dashboard/a.dart',
    ]);
  });
}
