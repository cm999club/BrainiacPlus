import 'dart:io';

import 'package:brainiac_plus/core/services/nullmotion/nullmotion_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_model.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_store.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_identity_panel.dart';
import 'package:brainiac_plus/features/dashboard/models/workspace_layout.dart';
import 'package:brainiac_plus/features/dashboard/widgets/brand/brand_hub_panel.dart';
import 'package:brainiac_plus/features/dashboard/widgets/brand/project_brand_panel.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

// «Brand e identità» (2026-12-19): the Identità editor and the brand's files
// in one panel, where they were two panels that each showed the identity and
// each offered «Applica». One editor, one «Applica», one place for fonts.

void main() {
  late Directory project;

  setUp(() => project = Directory.systemTemp.createTempSync('brand_panel'));
  tearDown(() => project.deleteSync(recursive: true));

  void saveIdentity() => expect(
    const ProjectIdentityStore().save(
      project.path,
      ProjectIdentity.defaults(
        name: 'Palestra Pro',
        primary: BrandColor('#6366F1'),
      ),
    ),
    isTrue,
  );

  Future<void> pump(
    WidgetTester tester, {
    ValueNotifier<BrandTab>? tab,
    VoidCallback? onApply,
  }) async {
    tester.view.physicalSize = const Size(700, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 500,
              height: 900,
              child: ProjectBrandPanel(
                projectPath: project.path,
                tab: tab,
                onApply: onApply ?? () {},
                nullMotion: NullMotionService(
                  repoPath: '${project.path}/no-repo',
                  probe: (exe, args) async => null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Future<void> showFiles(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('brand.tab.files')));
    await tester.pump();
    await tester.pump();
  }

  testWidgets('opens on Identità: the editor, and the files not read yet', (
    tester,
  ) async {
    saveIdentity();
    await pump(tester);
    expect(find.byType(ProjectIdentityPanel), findsOneWidget);
    expect(find.byType(BrandHubPanel), findsNothing);
  });

  testWidgets('«File» shows the brand\'s files, with no identity of its own '
      'and no second «Applica»', (tester) async {
    saveIdentity();
    await pump(tester);
    await showFiles(tester);
    expect(find.byType(BrandHubPanel), findsOneWidget);
    expect(find.text('LOGHI'), findsOneWidget);
    // The hub used to show the name and the colours, and its own «Applica».
    expect(find.text('IDENTITÀ'), findsNothing);
    expect(find.text('Applica al progetto'), findsNothing);
    expect(find.byKey(const ValueKey('brand.apply')), findsNothing);
    // One «Applica» in the whole panel: the Identità footer's.
    expect(
      find.byKey(const Key('identity-apply'), skipOffstage: false),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('brand.site')), findsOneWidget);
  });

  testWidgets('the fonts are one card: the roles, then the uploaded files', (
    tester,
  ) async {
    saveIdentity();
    File('${project.path}/.brainiac/identity/fonts/Inter.woff2')
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(const [0]);
    await pump(tester);
    await showFiles(tester);
    expect(find.text('FONT PER RUOLO'), findsNothing);
    expect(find.byKey(const ValueKey('role.row.display')), findsOneWidget);
    expect(find.text('FILE CARICATI'), findsOneWidget);
    final card = find.byKey(const ValueKey('brand.add.font'));
    expect(
      find.descendant(
        of: card,
        matching: find.byKey(const ValueKey('role.row.mono')),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a draft in Identità survives a look at the files', (
    tester,
  ) async {
    saveIdentity();
    await pump(tester);
    await tester.enterText(
      find.byKey(const Key('identity-name')),
      'Palestra Max',
    );
    await tester.pump();
    await showFiles(tester);
    await tester.tap(find.byKey(const ValueKey('brand.tab.identity')));
    await tester.pump();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('identity-name')))
          .controller!
          .text,
      'Palestra Max',
    );
  });

  testWidgets('the page turns the tab: the old «Hub del brand» is «File»', (
    tester,
  ) async {
    saveIdentity();
    final tab = ValueNotifier(BrandTab.identity);
    addTearDown(tab.dispose);
    await pump(tester, tab: tab);
    expect(find.byType(BrandHubPanel), findsNothing);
    tab.value = BrandTab.files;
    await tester.pump();
    await tester.pump();
    expect(find.byType(BrandHubPanel), findsOneWidget);
  });

  testWidgets('without an identity the site says why and leads to Identità', (
    tester,
  ) async {
    await pump(tester);
    await showFiles(tester);
    final line = tester
        .widget<Text>(find.byKey(const ValueKey('brand.identity.state')))
        .data!;
    expect(line, contains('Nessuna identità salvata'));
    expect(line, contains('scheda Identità'));
    expect(
      tester
          .widget<ButtonStyleButton>(find.byKey(const ValueKey('brand.site')))
          .onPressed,
      isNull,
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('brand.identity.show')),
    );
    await tester.tap(find.byKey(const ValueKey('brand.identity.show')));
    await tester.pump();
    await tester.pump();
    expect(
      find.byKey(const Key('identity-name')),
      findsOneWidget,
      reason: 'the Identità tab is the one shown again',
    );
  });

  testWidgets('an identity file that does not read says why, and where to '
      'save it', (tester) async {
    File('${project.path}/.brainiac/identity.json')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('{ non è json');
    await pump(tester);
    await showFiles(tester);
    final line = tester
        .widget<Text>(find.byKey(const ValueKey('brand.identity.state')))
        .data!;
    expect(line, contains('identity.json non si legge'));
    expect(line, contains('scheda Identità'));
  });

  group('a saved layout with the old «Hub del brand»', () {
    test('its window is the Brand panel\'s, where it was', () {
      final layout = WorkspaceLayout.fromJson({
        'floating': {
          'brand': {'x': 10, 'y': 20, 'w': 300, 'h': 400},
        },
        'closed': ['brand'],
      });
      expect(layout.floating.keys, ['identity']);
      expect(layout.floating['identity']?.toJson(), {
        'x': 10.0,
        'y': 20.0,
        'w': 300.0,
        'h': 400.0,
      });
      expect(layout.closed, isEmpty);
    });

    test('a Brand window already there keeps its place', () {
      final layout = WorkspaceLayout.fromJson({
        'floating': {
          'identity': {'x': 1, 'y': 2, 'w': 300, 'h': 400},
          'brand': {'x': 10, 'y': 20, 'w': 300, 'h': 400},
        },
      });
      expect(layout.floating.keys, ['identity']);
      expect(layout.floating['identity']?.toJson()['x'], 1.0);
    });
  });
}
