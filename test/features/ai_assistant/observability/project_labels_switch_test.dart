import 'package:brainiac_plus/features/ai_assistant/observability/grafana_links.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_label_settings.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/stack_probe.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/observability_section.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Spec F4 commit 8 (§4.6, UX-13): the project-names opt-in sits under
// «Metriche Prometheus», off by default, disabled — with the reason — while
// the metrics are off.

class _SeedSettings extends ExtendedSettingsController {
  _SeedSettings(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

Future<bool> _allDown(StackEndpoint e) async => false;

const _title = 'Nomi dei progetti nelle metriche';

Finder get _switch => find.descendant(
  of: find.byKey(const ValueKey('metrics.projectLabels')),
  matching: find.byType(Switch),
);

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  bool metricsOn = true,
  Map<String, Object> prefs = const {},
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        extendedSettingsProvider.overrideWith(
          (ref) => _SeedSettings(
            ExtendedAppSettings(metricsExporterEnabled: metricsOn),
          ),
        ),
        lastScrapeProvider.overrideWith((ref) => null),
        stackProberProvider.overrideWithValue(_allDown),
        grafanaLauncherProvider.overrideWithValue((_) async {}),
      ],
      child: const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: ObservabilitySection()),
        ),
      ),
    ),
  );
  await tester.pump();
  return ProviderScope.containerOf(
    tester.element(find.byType(ObservabilitySection)),
  );
}

void main() {
  testWidgets('under «Metriche Prometheus», off by default', (tester) async {
    await _pump(tester);
    expect(find.text(_title), findsOneWidget);
    expect(tester.widget<Switch>(_switch).value, isFalse);
    // Right below the metrics switch, before the OTLP one.
    final metricsY = tester.getTopLeft(find.text('Metriche Prometheus')).dy;
    final optInY = tester.getTopLeft(find.text(_title)).dy;
    final otlpY = tester.getTopLeft(find.text('Tracce OTLP (openlit)')).dy;
    expect(optInY, greaterThan(metricsY));
    expect(optInY, lessThan(otlpY));
    // It says what it adds, where it stays, and what switching off cannot
    // take back from Prometheus.
    expect(find.textContaining('al più 20 progetti'), findsOneWidget);
    expect(find.textContaining('15 giorni'), findsOneWidget);
  });

  testWidgets('a tap turns it on and the choice is kept', (tester) async {
    final c = await _pump(tester);
    await tester.tap(find.text(_title));
    await tester.pump();
    expect(c.read(metricsProjectLabelsProvider), isTrue);
    expect(tester.widget<Switch>(_switch).value, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(metricsLabelsPrefsKey), '{"projects":true}');
  });

  testWidgets('disabled while the metrics are off, and it says why', (
    tester,
  ) async {
    final c = await _pump(tester, metricsOn: false);
    expect(tester.widget<Switch>(_switch).onChanged, isNull);
    expect(find.textContaining('Disponibile solo con le metriche'), findsOne);
    await tester.tap(find.text(_title));
    await tester.pump();
    expect(c.read(metricsProjectLabelsProvider), isFalse);
  });

  testWidgets('with the metrics off a stored «on» shows off: no name '
      'leaves, and the switch does not claim otherwise', (tester) async {
    final c = await _pump(
      tester,
      metricsOn: false,
      prefs: {metricsLabelsPrefsKey: '{"projects":true}'},
    );
    await tester.pump();
    expect(c.read(metricsProjectLabelsProvider), isTrue);
    expect(tester.widget<Switch>(_switch).value, isFalse);
    expect(tester.widget<Switch>(_switch).onChanged, isNull);
  });

  testWidgets('it says the names reach the openlit traces too', (tester) async {
    await _pump(tester);
    expect(find.textContaining('tracce per openlit'), findsOneWidget);
  });

  testWidgets('with the metrics on there is no reason line', (tester) async {
    await _pump(tester);
    expect(tester.widget<Switch>(_switch).onChanged, isNotNull);
    expect(
      find.textContaining('Disponibile solo con le metriche'),
      findsNothing,
    );
  });
}
