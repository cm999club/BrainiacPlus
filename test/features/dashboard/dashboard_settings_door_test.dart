// The shell's doors to a settings tab (the sidebar rows, the routes, a link
// from the chat) land on that tab even when it is the one the shell asked
// for last. The shell remembers the tab it asked for, not the one on screen:
// the tab strip and «vedi Telefoni» move only the settings' own controller.
// A door to the remembered tab used to keep the same key, the same state
// and the same strip: after «vedi Telefoni», the sidebar's «Voce» closed the
// sidebar and left the screen on Telefoni.
import 'package:brainiac_plus/core/navigation/navigation_service.dart';
import 'package:brainiac_plus/core/services/device_link/link_identity.dart';
import 'package:brainiac_plus/features/dashboard/dashboard_screen.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/screens/tabs/devices_tab.dart';
import 'package:brainiac_plus/features/settings/screens/tabs/system_tab.dart';
import 'package:brainiac_plus/features/settings/screens/tabs/voice_tab.dart';
import 'package:brainiac_plus/features/settings/settings_tabs.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/services/device_link/tls_support.dart';
import '../settings/settings_screen_fakes.dart';
import 'dashboard_fakes.dart';

late LinkIdentity _tls;

/// The shell open on Impostazioni → [settingsTab], as the sidebar opens it,
/// with every outside reader faked.
Future<ProviderContainer> _pumpShell(
  WidgetTester tester, {
  int settingsTab = SettingsTab.voice,
  ExtendedAppSettings settings = const ExtendedAppSettings(),
}) async {
  tester.view.physicalSize = const Size(1440, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      ...dashboardShellOverrides(),
      ...settingsScreenOverrides(tls: _tls, settings: settings),
    ],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: DashboardScreen(
          initialTabIndex: NavigationService.tabSettings,
          initialSettingsTabIndex: settingsTab,
        ),
      ),
    ),
  );
  await _settle(tester);
  return container;
}

/// Frames enough for the strip to land: a jump of more than one tab warps
/// the pages first, then slides the last one in.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 3; i++) {
    await tester.pump(const Duration(milliseconds: 400));
  }
}

/// The tab the strip shows.
int _strip(WidgetTester tester) =>
    tester.widget<TabBar>(find.byType(TabBar)).controller!.index;

/// A door of the shell to the settings tab [tab], as the sidebar's rows
/// open it.
Future<void> _door(WidgetTester tester, int tab) async {
  await NavigationService().navigateToTab(
    tester.element(find.byType(DashboardScreen)),
    NavigationService.tabSettings,
    settingsTab: tab,
  );
  await _settle(tester);
}

/// Takes the shell down inside the body: the binding checks for pending
/// timers before tearDown callbacks run.
Future<void> _drain(WidgetTester tester, ProviderContainer container) async {
  await tester.pumpWidget(const SizedBox());
  container.dispose();
  await tester.pump(const Duration(minutes: 3));
}

void main() {
  setUpAll(() async => _tls = await testLinkIdentity());
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('la striscia spostata a mano su Sistema: la porta verso la '
      'Voce, la scheda che la shell ricorda, la riporta sulla Voce', (
    tester,
  ) async {
    final container = await _pumpShell(tester);
    expect(_strip(tester), SettingsTab.voice);

    await tester.tap(
      find.descendant(of: find.byType(TabBar), matching: find.text('Sistema')),
    );
    await _settle(tester);
    expect(_strip(tester), SettingsTab.system);
    expect(find.byType(SystemTab), findsOneWidget);

    await _door(tester, SettingsTab.voice);
    expect(_strip(tester), SettingsTab.voice);
    expect(find.byType(VoiceTab), findsOneWidget);
    expect(find.byType(SystemTab), findsNothing);

    await _drain(tester, container);
  });

  testWidgets('dalla Voce «vedi Telefoni» porta ai Telefoni, e la porta verso '
      'la Voce riporta sulla Voce', (tester) async {
    final container = await _pumpShell(tester, settings: earOnPhoneSettings());

    // The row is low in Voce: scrolled into view as a person would.
    final row = find.byKey(const ValueKey('settings.voice.earOnPhone'));
    await tester.scrollUntilVisible(
      row,
      200,
      scrollable: find
          .descendant(
            of: find.byType(VoiceTab),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pump();
    await tester.tap(row);
    await _settle(tester);
    expect(_strip(tester), SettingsTab.devices);
    expect(find.byType(DevicesTab), findsOneWidget);

    await _door(tester, SettingsTab.voice);
    expect(_strip(tester), SettingsTab.voice);
    expect(find.byType(VoiceTab), findsOneWidget);

    await _drain(tester, container);
  });

  // The doors that already worked keep working: another tab than the one
  // remembered, and the same door twice.
  testWidgets('una porta verso un\'altra scheda ci arriva, e la stessa porta '
      'due volte resta lì', (tester) async {
    final container = await _pumpShell(tester);

    await _door(tester, SettingsTab.system);
    expect(_strip(tester), SettingsTab.system);
    expect(find.byType(SystemTab), findsOneWidget);

    await _door(tester, SettingsTab.system);
    expect(_strip(tester), SettingsTab.system);
    expect(find.byType(SystemTab), findsOneWidget);

    await _drain(tester, container);
  });
}
