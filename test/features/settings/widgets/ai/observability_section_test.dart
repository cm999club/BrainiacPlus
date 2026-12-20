import 'package:brainiac_plus/features/ai_assistant/observability/grafana_links.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/stack_probe.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/observability_section.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_switch_row.dart';
import 'package:brainiac_plus/features/settings/widgets/status_pill.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../support/find_tooltip.dart';

class _SeedSettings extends ExtendedSettingsController {
  _SeedSettings(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

Finder _switchNear(String label) => find.descendant(
  of: find
      .ancestor(of: find.textContaining(label), matching: find.byType(Row))
      .first,
  matching: find.byType(Switch),
);

final _now = DateTime(2026, 10, 10, 18, 30);

/// Lo stack tutto giù, senza rete: nessuna sonda vera da un test.
Future<bool> _allDown(StackEndpoint e) async => false;

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  ExtendedAppSettings settings = const ExtendedAppSettings(),
  DateTime? lastScrape,
  StackProber prober = _allDown,
  GrafanaLauncher? launcher,
}) async {
  SharedPreferences.setMockInitialValues({});
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        extendedSettingsProvider.overrideWith((ref) => _SeedSettings(settings)),
        lastScrapeProvider.overrideWith((ref) => lastScrape),
        metricsClockProvider.overrideWithValue(() => _now),
        stackProberProvider.overrideWithValue(prober),
        grafanaLauncherProvider.overrideWithValue(launcher ?? (_) async {}),
      ],
      child: const MaterialApp(home: Scaffold(body: ObservabilitySection())),
    ),
  );
  await tester.pump();
  return ProviderScope.containerOf(
    tester.element(find.byType(ObservabilitySection)),
  );
}

void main() {
  testWidgets('metrics switch reflects and persists the setting', (
    tester,
  ) async {
    final container = await _pump(tester);
    final s = _switchNear('Metriche Prometheus');
    expect(tester.widget<Switch>(s).value, isTrue);
    await tester.tap(s);
    await tester.pump();
    expect(
      container.read(extendedSettingsProvider).metricsExporterEnabled,
      isFalse,
    );
  });

  testWidgets('otlp switch reflects and persists the setting', (tester) async {
    final container = await _pump(tester);
    final s = _switchNear('Tracce OTLP');
    expect(tester.widget<Switch>(s).value, isTrue);
    await tester.tap(s);
    await tester.pump();
    expect(container.read(extendedSettingsProvider).otlpExportEnabled, isFalse);
  });

  // Erano Row(Text, Switch) nude: lo switch non aveva nome per il lettore
  // di schermo, e toccare il titolo non faceva niente.
  group('le righe sono SettingsSwitchRow', () {
    testWidgets('lo switch si annuncia col suo titolo', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester);

      final node = tester.getSemantics(find.byType(Switch).first);
      expect(node.getSemanticsData().label, contains('Metriche Prometheus'));
      expect(
        node,
        isSemantics(hasToggledState: true, isToggled: true, hasTapAction: true),
      );
      handle.dispose();
    });

    testWidgets('toccare il titolo commuta', (tester) async {
      final container = await _pump(tester);

      await tester.tap(find.text('Metriche Prometheus'));
      await tester.pump();
      expect(
        container.read(extendedSettingsProvider).metricsExporterEnabled,
        isFalse,
      );

      await tester.tap(find.text('Tracce OTLP (openlit)'));
      await tester.pump();
      expect(
        container.read(extendedSettingsProvider).otlpExportEnabled,
        isFalse,
      );
      // Metriche, nomi dei progetti nelle metriche (F4 commit 8), OTLP.
      expect(find.byType(SettingsSwitchRow), findsNWidgets(3));
    });
  });

  // Prometheus era giù da settimane e nessuna superficie lo diceva.
  group('lo stato dello stack locale', () {
    testWidgets('senza scrape dice «mai»', (tester) async {
      await _pump(tester);
      expect(find.textContaining('Ultimo scrape di /metrics: mai'), findsOne);
    });

    testWidgets('con uno scrape dice quanto tempo fa', (tester) async {
      await _pump(
        tester,
        lastScrape: _now.subtract(const Duration(minutes: 5)),
      );
      expect(
        find.textContaining('Ultimo scrape di /metrics: 5 min fa'),
        findsOne,
      );
    });

    testWidgets('«mai» con le metriche spente dice anche perché', (
      tester,
    ) async {
      await _pump(
        tester,
        settings: const ExtendedAppSettings(metricsExporterEnabled: false),
      );
      expect(find.textContaining('mai'), findsOne);
      expect(find.textContaining('metriche sono spente'), findsOne);
    });

    testWidgets('con le metriche accese non parla di spento', (tester) async {
      await _pump(tester);
      expect(find.textContaining('spente'), findsNothing);
    });

    testWidgets('un pallino per servizio, acceso solo se risponde', (
      tester,
    ) async {
      await _pump(
        tester,
        prober: (e) async => e.service != StackService.prometheus,
      );
      await tester.pump();
      StatusTone toneOf(String label) => tester
          .widget<StatusPill>(
            find.ancestor(
              of: find.text(label),
              matching: find.byType(StatusPill),
            ),
          )
          .tone;
      expect(toneOf('Prometheus :9090'), StatusTone.idle);
      expect(toneOf('Grafana :3001'), StatusTone.ok);
      expect(toneOf('openlit :4318'), StatusTone.ok);
    });

    testWidgets('«Riprova» sonda di nuovo', (tester) async {
      var probes = 0;
      await _pump(
        tester,
        prober: (e) async {
          probes++;
          return true;
        },
      );
      await tester.pump();
      expect(probes, 3);
      await tester.tap(findTooltip('Riprova'));
      await tester.pump();
      await tester.pump();
      expect(probes, 6);
    });
  });

  // La riga dello scrape e i pallini, larghi quanto il loro testo, stavano
  // a metà card: la colonna della sezione li centrava, mentre ogni altra
  // riga parte dal bordo sinistro.
  testWidgets('la riga dello scrape e i pallini partono a sinistra, come le '
      'righe sopra', (tester) async {
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pump(tester);

    final left = tester.getTopLeft(find.text('Metriche Prometheus')).dx;
    expect(tester.getTopLeft(find.textContaining('Ultimo scrape')).dx, left);
    expect(tester.getTopLeft(find.byType(StatusPill).first).dx, left);
  });

  testWidgets('«Apri dashboard agenti» apre brainiacplus-agents', (
    tester,
  ) async {
    final opened = <Uri>[];
    await _pump(tester, launcher: (uri) async => opened.add(uri));
    await tester.tap(find.text('Apri dashboard agenti'));
    await tester.pump();
    expect(opened.single, grafanaAgentsDashboard);
  });
}
