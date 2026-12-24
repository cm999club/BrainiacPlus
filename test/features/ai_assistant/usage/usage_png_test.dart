// «Consumi e risparmio» drawn to PNG, for a reviewer to look at.
//
//   mkdir -p /abs/folder && USAGE_PNG=/abs/folder \
//     flutter test test/features/ai_assistant/usage/usage_png_test.dart
//
// Without USAGE_PNG the group is skipped. Names and figures are made up.
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/l10n/app_language.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_engine_store.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_prices.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_spend_ledger.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_ledger.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_screen.dart';
import 'package:brainiac_plus/features/dashboard/board/tiles/usage_tile.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/providers/cloud_engine_providers.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../dashboard/dashboard_png.dart' show loadDashboardPngFonts;
import 'usage_fakes.dart';

/// The dashboard's widget, one lane by four rows.
const _tile = Size(320, 330);

final _now = DateTime(2026, 12, 23, 18);

/// Sixty days of made-up work, the same at every run.
List<UsageRecord> _history({bool measured = true}) {
  final rnd = Random(7);
  const models = ['qwen3.8-27b', 'deepseek-v4-flash', 'gemma4:12b'];
  const sources = ['chat', 'inline', 'background', 'team'];
  const projects = ['/p/orto-smart', '/p/fatture', '/p/diario', null];
  return [
    for (var d = 60; d >= 0; d--)
      for (var i = 0; i < (d % 7 == 2 ? 1 : 4 + rnd.nextInt(9)); i++)
        () {
          final m = min(rnd.nextInt(5) ~/ 2, 2);
          final out = 900 + rnd.nextInt(14000);
          return UsageRecord(
            at: DateTime(2026, 12, 23 - d, 7 + rnd.nextInt(11), 5 * i),
            source: sources[min(rnd.nextInt(6), 3)],
            project: projects[min(rnd.nextInt(6), 3)],
            model: models[m],
            promptTokens: out * (6 + rnd.nextInt(20)),
            completionTokens: out,
            durationMs: out * (m == 1 ? 90 : 25),
            energyWh: measured ? out * (m == 1 ? 0.0052 : 0.0019) : null,
          );
        }(),
  ];
}

CloudSpendRecord _spend(String project, int day, double usd) =>
    CloudSpendRecord(
      at: DateTime(2026, 12, day, 11),
      project: project,
      provider: project == '/p/fatture'
          ? CloudProviderId.openai
          : CloudProviderId.anthropic,
      model: project == '/p/fatture' ? 'gpt-6.2-sol' : 'claude-opus-5-5',
      usage: const CloudUsage(inputTokens: 1000, outputTokens: 100),
      usd: usd,
    );

ProjectCloudEngine _engine(CloudProviderId id, String model, double cap) =>
    ProjectCloudEngine(
      provider: id,
      model: model,
      capUsd: cap,
      acceptedAt: DateTime(2026, 11),
    );

void main() {
  final dir = Platform.environment['USAGE_PNG'];
  final scenarios =
      <(String, List<UsageRecord>, List<CloudSpendRecord>, bool cloud)>[
        (
          'pieno',
          _history(),
          [
            _spend('/p/orto-smart', 4, 6.2),
            _spend('/p/orto-smart', 15, 7.9),
            _spend('/p/orto-smart', 22, 3.1),
            _spend('/p/fatture', 9, 2.4),
          ],
          true,
        ),
        ('senza-watt', _history(measured: false), const [], false),
        ('vuoto', const [], const [], false),
      ];
  group('png', skip: dir == null ? 'USAGE_PNG non impostata' : null, () {
    for (final (name, rows, spend, cloud) in scenarios) {
      for (final size in const [
        Size(1440, 1500),
        Size(1100, 1900),
        Size(420, 3000),
        _tile,
      ]) {
        testWidgets('$name ${size.width}', (t) async {
          await t.runAsync(loadDashboardPngFonts);
          SharedPreferences.setMockInitialValues({});
          t.view.physicalSize = size;
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.reset);
          await t.pumpWidget(
            ProviderScope(
              overrides: [
                usageLedgerProvider.overrideWithValue(MemoryLedger(rows)),
                cloudSpendLedgerProvider.overrideWithValue(MemorySpend(spend)),
                cloudEnginesProvider.overrideWith(
                  (ref) => FakeEngines({
                    if (cloud) ...{
                      '/p/orto-smart': _engine(
                        CloudProviderId.anthropic,
                        'claude-opus-5-5',
                        20,
                      ),
                      '/p/fatture': _engine(
                        CloudProviderId.openai,
                        'gpt-6.2-sol',
                        10,
                      ),
                    },
                  }),
                ),
                cloudClockProvider.overrideWithValue(() => _now),
              ],
              child: RepaintBoundary(
                key: const ValueKey('png'),
                child: MaterialApp(
                  debugShowCheckedModeBanner: false,
                  theme: AppTheme.darkTheme,
                  locale: const Locale('it'),
                  supportedLocales: AppLanguage.supportedLocales,
                  localizationsDelegates: const [
                    AppLocalizations.delegate,
                    ...GlobalMaterialLocalizations.delegates,
                  ],
                  home: size == _tile
                      ? const Scaffold(
                          backgroundColor: HudTheme.background,
                          body: Padding(
                            padding: EdgeInsets.all(12),
                            child: UsageTile(),
                          ),
                        )
                      : UsageScreen(now: () => _now),
                ),
              ),
            ),
          );
          await t.pumpAndSettle();
          await t.runAsync(() async {
            for (final e in find.byType(Image).evaluate()) {
              await precacheImage((e.widget as Image).image, e);
            }
          });
          await t.pumpAndSettle();
          final b = t.renderObject<RenderRepaintBoundary>(
            find.byKey(const ValueKey('png')),
          );
          await t.runAsync(() async {
            final img = await b.toImage();
            final png = await img.toByteData(format: ui.ImageByteFormat.png);
            await File(
              '$dir/usage-$name-${size.width.round()}.png',
            ).writeAsBytes(png!.buffer.asUint8List());
          });
        });
      }
    }
  });
}
