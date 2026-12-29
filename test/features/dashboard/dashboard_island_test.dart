import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/core/widgets/bar/island_bar.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/widgets/today_savings_chip.dart'
    show todaySavingsProvider;
import 'package:brainiac_plus/features/dashboard/widgets/hud/dashboard_island.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/bar_bench.dart';
import '../../support/find_tooltip.dart';

/// The Isola of the dashboard: where you are, who waits for you, and beside
/// it only what has something to say now. The machine and the places are in
/// the Binario (`test/core/widgets/bar/app_rail_test.dart`).
void main() {
  Future<void> pump(
    WidgetTester tester, {
    List<Override> extra = const [],
    ({int waiting, int working}) agents = (waiting: 0, working: 0),
    bool chatOpen = false,
    Size window = const Size(1440, 900),
  }) async {
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...barOverrides(agents: agents),
          ...extra,
        ],
        child: MaterialApp(
          home: Scaffold(body: DashboardIsland(chatOpen: chatOpen)),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('says where you are, the board or its chat', (tester) async {
    await pump(tester);
    expect(find.text('Plancia'), findsOneWidget);
    expect(findTooltip('Apri l\'Isola'), findsOneWidget);

    await pump(tester, chatOpen: true);
    expect(find.text('Chat'), findsOneWidget);
    expect(find.text('Plancia'), findsNothing);
  });

  testWidgets('with nothing to say it is alone: no word about the agents, no '
      'phone, no savings', (tester) async {
    await pump(tester);
    expect(find.byType(AgentsStatus), findsNothing);
    expect(find.byKey(const ValueKey('device.target')), findsNothing);
    expect(find.textContaining('agent'), findsNothing);
  });

  testWidgets('an agent at work is told; one that waits for you comes first', (
    tester,
  ) async {
    await pump(tester, agents: (waiting: 0, working: 2));
    expect(find.byType(AgentsStatus), findsOneWidget);
    expect(find.text('2 agenti al lavoro'), findsOneWidget);

    await pump(tester, agents: (waiting: 1, working: 2));
    expect(find.text('1 agente aspetta te'), findsOneWidget);
    expect(find.text('2 agenti al lavoro'), findsNothing);
  });

  final phone = extendedSettingsProvider.overrideWith(
    (ref) => _Seed(
      ExtendedAppSettings(
        linkedDevices: [
          LinkedDevice(
            id: 'a1',
            name: 'Pixel',
            platform: DevicePlatform.android,
            token: 't',
            pairedAt: DateTime(2026, 11, 5),
          ),
        ],
      ),
    ),
  );

  testWidgets('with a phone linked, the choice of where the agent works is '
      'beside the Isola', (tester) async {
    await pump(tester, extra: [phone]);
    expect(find.byKey(const ValueKey('device.target')), findsOneWidget);
  });

  testWidgets('everything at once fits the smallest window', (tester) async {
    for (final width in [800.0, 900.0, 1100.0]) {
      await pump(
        tester,
        agents: (waiting: 1, working: 2),
        window: Size(width, 600),
        extra: [
          phone,
          todaySavingsProvider.overrideWithValue((
            amount: '1,20 €',
            alert: true,
            month: 9.5,
          )),
        ],
      );
      expect(tester.takeException(), isNull, reason: 'at $width');
      expect(find.byType(IslandBar), findsOneWidget);
      expect(find.byKey(const ValueKey('device.target')), findsOneWidget);
    }
  });
}

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}
