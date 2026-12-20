import 'package:brainiac_plus/features/ai_assistant/models/agent_task.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/suggested_actions_bar.dart';
import 'package:brainiac_plus/core/config/feature_flags.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget host(
    List<AgentAction> actions, {
    required List<String> pushedLog,
    void Function(AgentAction)? onStateAction,
  }) {
    return MaterialApp(
      onGenerateRoute: (settings) {
        pushedLog.add(settings.name ?? '');
        return MaterialPageRoute(
          settings: settings,
          builder: (_) => const Scaffold(body: Text('target')),
        );
      },
      home: Scaffold(
        body: SuggestedActionsBar(
          actions: actions,
          onStateAction: onStateAction,
        ),
      ),
    );
  }

  testWidgets('renders one chip per navigable action', (tester) async {
    final log = <String>[];
    await tester.pumpWidget(
      host(const [
        AgentAction(id: 'show_cpu', label: 'Show CPU', domain: 'metrics'),
        AgentAction(
          id: 'open_packages',
          label: 'Open Package Manager',
          domain: 'packages',
        ),
      ], pushedLog: log),
    );

    expect(find.text('Show CPU'), findsOneWidget);
    expect(find.text('Open Package Manager'), findsOneWidget);
  });

  testWidgets('hides unsupported actions and renders nothing when empty', (
    tester,
  ) async {
    final log = <String>[];
    await tester.pumpWidget(
      host(const [
        AgentAction(
          id: 'not_a_real_action',
          label: 'Mystery Action',
          domain: 'dashboard',
        ),
      ], pushedLog: log),
    );

    expect(find.text('Mystery Action'), findsNothing);
    expect(find.byType(ActionChip), findsNothing);
  });

  testWidgets('state actions render a chip and invoke the callback on tap', (
    tester,
  ) async {
    final log = <String>[];
    final executed = <String>[];
    await tester.pumpWidget(
      host(
        const [
          AgentAction(
            id: 'refresh_metrics',
            label: 'Refresh System Metrics',
            domain: 'dashboard',
          ),
        ],
        pushedLog: log,
        onStateAction: (a) => executed.add(a.id),
      ),
    );

    await tester.tap(find.text('Refresh System Metrics'));
    await tester.pumpAndSettle();

    expect(executed, ['refresh_metrics']);
    expect(log, isEmpty); // no navigation happened
  });

  testWidgets('state actions are hidden when no callback is provided', (
    tester,
  ) async {
    final log = <String>[];
    await tester.pumpWidget(
      host(const [
        AgentAction(
          id: 'refresh_metrics',
          label: 'Refresh System Metrics',
          domain: 'dashboard',
        ),
      ], pushedLog: log),
    );

    expect(find.text('Refresh System Metrics'), findsNothing);
  });

  testWidgets('navigation passes action params as route arguments', (
    tester,
  ) async {
    final log = <String>[];
    Object? receivedArguments;
    await tester.pumpWidget(
      MaterialApp(
        onGenerateRoute: (settings) {
          log.add(settings.name ?? '');
          receivedArguments = settings.arguments;
          return MaterialPageRoute(
            settings: settings,
            builder: (_) => const Scaffold(body: Text('target')),
          );
        },
        home: Scaffold(
          body: SuggestedActionsBar(
            actions: const [
              AgentAction(
                id: 'open_ai_settings',
                label: 'Open AI Settings',
                domain: 'settings',
                params: {'cron': '0 9 * * *'},
              ),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open AI Settings'));
    await tester.pumpAndSettle();

    expect(log, contains('/settings/ai'));
    expect(receivedArguments, {'cron': '0 9 * * *'});
  });

  testWidgets('tapping a chip navigates to the mapped route', (tester) async {
    final log = <String>[];
    await tester.pumpWidget(
      host(const [
        AgentAction(
          id: 'open_packages',
          label: 'Open Package Manager',
          domain: 'packages',
        ),
      ], pushedLog: log),
    );

    await tester.tap(find.text('Open Package Manager'));
    await tester.pumpAndSettle();

    expect(log, contains('/packages'));
    expect(find.text('target'), findsOneWidget);
  });

  testWidgets('un\'azione verso una schermata messa da parte non produce '
      'nessun chip — meglio niente che un chip che porta nel vuoto', (
    tester,
  ) async {
    final log = <String>[];
    await tester.pumpWidget(
      host(const [
        AgentAction(
          id: 'open_terminal',
          label: 'Open Terminal',
          domain: 'terminal',
        ),
      ], pushedLog: log),
    );
    await tester.pump();

    expect(
      find.text('Open Terminal'),
      kTerminalEnabled ? findsOneWidget : findsNothing,
    );
  });

  testWidgets('i glifi dei chip sono quelli Lucide dell\'app, non Material', (
    tester,
  ) async {
    final log = <String>[];
    await tester.pumpWidget(
      host(
        const [
          AgentAction(id: 'show_cpu', label: 'Show CPU', domain: 'metrics'),
          AgentAction(
            id: 'refresh_metrics',
            label: 'Refresh System Metrics',
            domain: 'dashboard',
          ),
        ],
        pushedLog: log,
        onStateAction: (_) {},
      ),
    );

    expect(find.byIcon(AppIcons.play), findsOneWidget);
    expect(find.byIcon(AppIcons.refresh), findsOneWidget);
    expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
    expect(find.byIcon(Icons.refresh_rounded), findsNothing);
  });
}
