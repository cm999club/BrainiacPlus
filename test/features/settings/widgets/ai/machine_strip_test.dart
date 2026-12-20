// The machine strip under IMMAGINI (spec 2026-11-20-images-settings,
// «Layout»): what this machine is and what its GPU holds now, the facts the
// image rows are rated on, and «Dettagli» to Sistema → «Il tuo sistema».
import 'package:brainiac_plus/core/model_catalog/figures.dart';
import 'package:brainiac_plus/core/model_catalog/machine_profile.dart';
import 'package:brainiac_plus/core/services/device_link/link_identity.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/settings/screens/modern_settings_screen.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/machine_strip.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/model_catalog/machine_fixtures.dart';
import '../../../../core/services/device_link/tls_support.dart';
import '../../images_fakes.dart';
import '../../settings_screen_fakes.dart';

late LinkIdentity _tls;

/// The strip alone, on a page, with this machine as [overrides] say.
Future<void> _pump(WidgetTester t, List<Override> overrides) async {
  await t.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: MachineStrip())),
      ),
    ),
  );
  await t.pump();
  await t.pump();
}

/// A rich text whose words, without its icons, are [plain].
Finder _richText(String plain) => find.byWidgetPredicate(
  (w) =>
      w is Text &&
      w.textSpan != null &&
      w.textSpan!.toPlainText(includePlaceholders: false) == plain,
);

void main() {
  setUpAll(() async => _tls = await testLinkIdentity());
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('the line says this machine and who holds its GPU', (t) async {
    final semantics = t.ensureSemantics();
    await _pump(t, imagesFakes(now: nowDs4At22));

    final line = machineLine(r9700, nowDs4At22, 1870 * gib);
    expect(
      line,
      'Questa macchina: Ubuntu 26.04 · Radeon AI PRO R9700, 31,9 GB, '
      'ROCm 7.2 · libera adesso 8,9 GB (DS4 ne tiene 22,2) · RAM 121 GB · '
      'disco 1,8 TB liberi',
    );
    expect(_richText(line), findsOneWidget);
    // The three icons sit inside the line, before the GPU, RAM and disk.
    for (final icon in [AppIcons.gpu, AppIcons.memory, AppIcons.disk]) {
      expect(
        find.descendant(of: _richText(line), matching: find.byIcon(icon)),
        findsOneWidget,
      );
    }
    // A screen reader hears the line, not three icons in it.
    expect(find.bySemanticsLabel(line), findsOneWidget);
    semantics.dispose();
    expect(find.textContaining('Nessuna scheda video'), findsNothing);
  });

  testWidgets('no video card: the line says so, and what it means', (t) async {
    await _pump(t, imagesFakes(profile: noGpu, now: null));

    expect(
      _richText(
        'Questa macchina: Debian 13 · nessuna scheda video · RAM 32 GB · '
        'disco 1,8 TB liberi',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'Nessuna scheda video: i lettori girano sulla CPU, lenti; per creare '
        'immagini serve una GPU.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('«Dettagli» opens Sistema on «Il tuo sistema»', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      t.view.physicalSize = const Size(1280, 3400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        ProviderScope(
          overrides: settingsScreenOverrides(tls: _tls),
          child: const MaterialApp(
            home: ModernSettingsScreen(initialTabIndex: 0),
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));

      final details = find.byKey(const ValueKey('images.machine.details'));
      await t.ensureVisible(details);
      await t.pump();
      expect(find.text('Dettagli'), findsOneWidget);
      await t.tap(details);
      await t.pumpAndSettle();

      expect(find.byKey(const ValueKey('Il tuo sistema')), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
