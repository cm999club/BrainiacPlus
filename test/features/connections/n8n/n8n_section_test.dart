import 'package:brainiac_plus/core/n8n/n8n_client.dart';
import 'package:brainiac_plus/features/connections/n8n/n8n_section.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _pump(WidgetTester tester, N8nState state) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [n8nStateProvider.overrideWith((ref) async => state)],
      child: const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: N8nSection())),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('off: the command to start it', (tester) async {
    await _pump(tester, const N8nState(up: false, hasKey: false));
    expect(find.byKey(const ValueKey('n8n.off')), findsOneWidget);
    expect(find.textContaining('compose/n8n.yml'), findsOneWidget);
  });

  testWidgets('up without a key: the field, never the key shown', (
    tester,
  ) async {
    await _pump(tester, const N8nState(up: true, hasKey: false));
    expect(find.byKey(const ValueKey('n8n.nokey')), findsOneWidget);
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('n8n.key.field')),
    );
    expect(field.obscureText, isTrue);
    expect(find.byKey(const ValueKey('n8n.open')), findsOneWidget);
  });

  testWidgets('workflows with their switch and last run', (tester) async {
    await _pump(
      tester,
      N8nState(
        up: true,
        hasKey: true,
        workflows: const [
          N8nWorkflow(id: 'w1', name: 'Calendar da WhatsApp', active: true),
        ],
        last: {
          'w1': N8nExecution(
            id: '1',
            status: 'error',
            startedAt: DateTime(2026, 12, 13, 9),
          ),
        },
      ),
    );
    expect(find.text('Calendar da WhatsApp'), findsOneWidget);
    expect(
      tester
          .widget<Switch>(find.byKey(const ValueKey('n8n.wf.w1.switch')))
          .value,
      isTrue,
    );
    expect(find.textContaining('errore'), findsOneWidget);
    expect(find.byKey(const ValueKey('n8n.mcp')), findsOneWidget);
  });
}
