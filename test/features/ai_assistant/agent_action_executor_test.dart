import 'package:brainiac_plus/core/config/feature_flags.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_task.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_action_executor.dart';
import 'package:flutter_test/flutter_test.dart';

AgentAction action(String id) => AgentAction(id: id, label: id, domain: 'test');

void main() {
  final executor = AgentActionExecutor();

  group('AgentActionExecutor.routeFor', () {
    // Le azioni sempre disponibili: non dipendono da nessun flag.
    const alwaysRoutes = <String, String>{
      'open_dashboard': '/dashboard',
      'show_cpu': '/cpu-detail',
      'show_ram': '/ram-detail',
      'show_disk': '/disk-detail',
      'show_gpu': '/gpu-detail',
      'open_packages': '/packages',
      'open_craft_apps': '/craft-apps',
      'open_settings': '/settings',
      'open_ai_settings': '/settings/ai',
      'open_chat': '/ai-chat',
    };

    for (final entry in alwaysRoutes.entries) {
      test('maps ${entry.key} to ${entry.value}', () {
        expect(executor.routeFor(action(entry.key)), entry.value);
      });
    }

    // Le azioni verso schermate messe da parte: la rotta esiste solo se
    // la schermata è accesa (core/config/feature_flags.dart). Il test
    // segue il flag invece di fissare un esito che cambierà.
    const shelvedRoutes = <String, (String, bool)>{
      'open_terminal': ('/terminal', kTerminalEnabled),
      'open_automation': ('/automation', kAutomationsEnabled),
      'new_task': ('/automation/create', kAutomationsEnabled),
      'new_backup_task': ('/automation/create', kAutomationsEnabled),
      'open_file_manager': ('/file-manager', kFileManagerEnabled),
    };

    for (final entry in shelvedRoutes.entries) {
      final (route, enabled) = entry.value;
      test(
        enabled
            ? 'maps ${entry.key} to $route'
            : '${entry.key} non è navigabile: la schermata è messa da parte',
        () {
          expect(
            executor.routeFor(action(entry.key)),
            enabled ? route : isNull,
          );
        },
      );
    }

    // Portavano alle automazioni, una pagina che non apre né Instagram né
    // Facebook: ora non portano da nessuna parte, area accesa o no.
    for (final id in ['open_instagram', 'open_facebook']) {
      test('$id non porta più alle automazioni', () {
        expect(executor.routeFor(action(id)), isNull);
        expect(executor.kindOf(action(id)), AgentActionKind.unsupported);
      });
    }

    test('returns null for non-navigation actions', () {
      expect(executor.routeFor(action('refresh_metrics')), isNull);
    });

    test('returns null for unknown action ids', () {
      expect(executor.routeFor(action('does_not_exist')), isNull);
    });
  });

  group('AgentActionExecutor.isNavigable', () {
    test('true for a routed action, false otherwise', () {
      expect(executor.isNavigable(action('open_dashboard')), isTrue);
      expect(executor.isNavigable(action('refresh_metrics')), isFalse);
    });

    test('false per un\'azione verso una schermata messa da parte', () {
      expect(executor.isNavigable(action('open_terminal')), kTerminalEnabled);
    });
  });

  group('AgentActionExecutor.kindOf', () {
    test('classifies routed actions as navigation', () {
      expect(
        executor.kindOf(action('open_dashboard')),
        AgentActionKind.navigation,
      );
    });

    test('classifies refresh_metrics as a state action', () {
      expect(executor.kindOf(action('refresh_metrics')), AgentActionKind.state);
    });

    test('classifies unknown ids as unsupported', () {
      expect(
        executor.kindOf(action('does_not_exist')),
        AgentActionKind.unsupported,
      );
    });
  });
}
