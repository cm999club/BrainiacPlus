import 'dart:io';

import 'package:brainiac_plus/features/dashboard/widgets/hud/project_roots_sheet.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../support/find_tooltip.dart';

/// Storage muto: niente SharedPreferences nei widget test.
class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;

  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

/// Impostazioni fisse, senza SharedPreferences.
class _FixedSettings extends ExtendedSettingsController {
  _FixedSettings(ExtendedAppSettings settings) : super(_NullStorage()) {
    state = settings;
  }

  final saved = <ExtendedAppSettings>[];

  @override
  Future<void> setSettings(ExtendedAppSettings settings) async {
    saved.add(settings);
    state = settings;
  }
}

Future<dynamic> pump(
  WidgetTester tester,
  Widget sheet, {
  List<String> roots = const [],
}) async {
  final controller = _FixedSettings(ExtendedAppSettings(projectRoots: roots));
  tester.view.physicalSize = const Size(1000, 1600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [extendedSettingsProvider.overrideWith((ref) => controller)],
      child: MaterialApp(home: Scaffold(body: sheet)),
    ),
  );
  await tester.pump();
  return controller;
}

void main() {
  testWidgets('the roots sheet has a visible close button', (tester) async {
    await pump(tester, const ProjectRootsSheet());
    expect(findTooltip('Chiudi'), findsOneWidget);
  });

  group('ProjectRootsSheet', () {
    testWidgets('i default si vedono e non si possono togliere', (
      tester,
    ) async {
      await pump(tester, const ProjectRootsSheet());

      expect(find.text('default'), findsNWidgets(2));
      expect(findTooltip('Togli dalla scansione'), findsNothing);
    });

    testWidgets('una cartella inesistente viene rifiutata col motivo', (
      tester,
    ) async {
      final controller = await pump(tester, const ProjectRootsSheet());

      await tester.enterText(find.byType(TextField), '/non/esiste/di/sicuro');
      await tester.tap(find.widgetWithText(FilledButton, 'Aggiungi'));
      await tester.pump();

      expect(find.textContaining('non esiste'), findsOneWidget);
      expect(controller.saved, isEmpty);
    });

    testWidgets('una cartella vera si aggiunge e si toglie', (tester) async {
      final dir = Directory.systemTemp.createTempSync('roots_ui');
      addTearDown(() => dir.deleteSync());
      final controller =
          await pump(tester, const ProjectRootsSheet()) as _FixedSettings;

      await tester.enterText(find.byType(TextField), dir.path);
      await tester.tap(find.widgetWithText(FilledButton, 'Aggiungi'));
      await tester.pump();

      expect(controller.saved.single.projectRoots, [dir.path]);
      expect(find.text(dir.path), findsOneWidget);

      await tester.tap(findTooltip('Togli dalla scansione'));
      await tester.pump();

      expect(controller.saved.last.projectRoots, isEmpty);
    });

    testWidgets('a folder typed relative to home is saved absolute', (
      tester,
    ) async {
      // «progetti» is $HOME/progetti: saved as typed, the scan resolved it
      // against the working folder and the runs on its projects joined
      // nothing. A temp folder, reached from home by a relative path.
      final dir = Directory.systemTemp.createTempSync('roots_rel');
      addTearDown(() => dir.deleteSync());
      final home = Platform.environment['HOME']!;
      final relative = p.relative(dir.path, from: home);
      expect(p.isAbsolute(relative), isFalse);
      final controller =
          await pump(tester, const ProjectRootsSheet()) as _FixedSettings;

      await tester.enterText(find.byType(TextField), '$relative/');
      await tester.tap(find.widgetWithText(FilledButton, 'Aggiungi'));
      await tester.pump();

      expect(controller.saved.single.projectRoots, [dir.path]);

      // The same folder typed again, absolute this time, is a duplicate.
      await tester.enterText(find.byType(TextField), dir.path);
      await tester.tap(find.widgetWithText(FilledButton, 'Aggiungi'));
      await tester.pump();
      expect(find.text('È già fra le cartelle.'), findsOneWidget);
      expect(controller.saved, hasLength(1));
    });
  });
}
