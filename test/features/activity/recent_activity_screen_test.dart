import 'package:brainiac_plus/features/activity/controllers/activity_log_controller.dart';
import 'package:brainiac_plus/features/activity/models/activity_entry.dart';
import 'package:brainiac_plus/features/activity/recent_activity_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class SeededActivityLog extends ActivityLogController {
  SeededActivityLog(List<ActivityEntry> entries) {
    for (final e in entries.reversed) {
      log(e);
    }
  }
}

Widget host(List<ActivityEntry> entries) {
  return ProviderScope(
    overrides: [
      activityLogProvider.overrideWith((ref) => SeededActivityLog(entries)),
    ],
    child: const MaterialApp(home: RecentActivityScreen()),
  );
}

void main() {
  testWidgets('renders real log entries', (tester) async {
    await tester.pumpWidget(
      host([
        ActivityEntry(
          type: ActivityType.terminal,
          title: 'Command executed',
          description: 'ls -la',
          timestamp: DateTime.now(),
        ),
        ActivityEntry(
          type: ActivityType.packages,
          title: 'Package installed',
          description: 'htop',
          timestamp: DateTime.now(),
        ),
      ]),
    );

    expect(find.text('Command executed'), findsOneWidget);
    expect(find.text('ls -la'), findsOneWidget);
    expect(find.text('Package installed'), findsOneWidget);
  });

  testWidgets('shows an empty state when nothing was logged', (tester) async {
    await tester.pumpWidget(host(const []));

    expect(find.textContaining('Ancora nessuna attività'), findsOneWidget);
    // One type or none: no filter row to choose from.
    expect(find.byType(ChoiceChip), findsNothing);
  });

  testWidgets('the type chips filter the list', (tester) async {
    await tester.pumpWidget(
      host([
        ActivityEntry(
          type: ActivityType.terminal,
          title: 'Command executed',
          description: 'ls -la',
          timestamp: DateTime.now(),
        ),
        ActivityEntry(
          type: ActivityType.packages,
          title: 'Package installed',
          description: 'htop',
          timestamp: DateTime.now(),
        ),
      ]),
    );

    // Only the types actually present get a chip.
    expect(find.widgetWithText(ChoiceChip, 'Automazioni'), findsNothing);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Pacchetti'));
    await tester.pump();
    expect(find.text('Package installed'), findsOneWidget);
    expect(find.text('Command executed'), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Tutte'));
    await tester.pump();
    expect(find.text('Command executed'), findsOneWidget);
    expect(find.text('ora'), findsNWidgets(2));
  });
}
