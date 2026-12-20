// The Core is the only tile that listens to the mic: a level tick redraws it,
// not the board around it, and power save stills it.
import 'dart:async';

import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/dashboard/board/tiles/core_tile.dart';
import 'package:brainiac_plus/features/dashboard/controllers/chat_overlay_request_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_core.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_dashboard.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../dashboard_fakes.dart';

void main() {
  late StreamController<double> levels;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    levels = StreamController<double>.broadcast();
  });
  tearDown(() => levels.close());

  /// The board at 1440×900, with the mic level fed by [levels]. Brainiac
  /// off: these tests are about the sphere in its tile.
  Future<ProviderContainer> pumpBoard(
    WidgetTester tester, {
    ExtendedAppSettings settings = const ExtendedAppSettings(
      brainiacGuideEnabled: false,
    ),
  }) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final container = ProviderContainer(
      overrides: [
        ...dashboardShellOverrides(),
        extendedSettingsProvider.overrideWith((ref) => FixedSettings(settings)),
        ambientLevelProvider.overrideWith((ref) => levels.stream),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: JarvisDashboard())),
      ),
    );
    await tester.pump();
    return container;
  }

  /// Drains what the board left running: its timers and tickers.
  Future<void> drain(WidgetTester tester, ProviderContainer container) async {
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await tester.pump(const Duration(minutes: 3));
  }

  testWidgets('a level tick redraws the Core, not the board', (tester) async {
    final container = await pumpBoard(tester);

    final rebuilt = <Type>[];
    debugOnRebuildDirtyWidget = (e, _) => rebuilt.add(e.widget.runtimeType);
    try {
      levels.add(0.4);
      await tester.pump();
      rebuilt.clear();
      levels.add(0.7);
      await tester.pump();
      expect(rebuilt, contains(CoreTile));
      expect(rebuilt, isNot(contains(JarvisDashboard)));
      expect(tester.widget<JarvisCore>(find.byType(JarvisCore)).level, 0.7);
    } finally {
      // Reset inside the body: the binding checks debug vars.
      debugOnRebuildDirtyWidget = null;
    }

    await drain(tester, container);
  });

  testWidgets('with power save on the Core gets level 0 and stops', (
    tester,
  ) async {
    final container = await pumpBoard(
      tester,
      settings: const ExtendedAppSettings(
        powerSaveEnabled: true,
        brainiacGuideEnabled: false,
      ),
    );

    levels.add(0.9);
    await tester.pump();
    final core = tester.widget<JarvisCore>(find.byType(JarvisCore));
    expect(core.level, 0.0);
    expect(core.reduceMotion, isTrue);

    await drain(tester, container);
  });

  testWidgets('a tap on the Core asks for the chat', (tester) async {
    final container = await pumpBoard(tester);
    expect(container.read(chatOverlayRequestProvider), 0);

    await tester.tap(find.byType(JarvisCore));
    await tester.pump();
    expect(container.read(chatOverlayRequestProvider), 1);

    await drain(tester, container);
  });
}
