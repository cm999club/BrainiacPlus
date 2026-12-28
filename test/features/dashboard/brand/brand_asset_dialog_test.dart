import 'dart:io';

import 'package:brainiac_plus/core/brand_hub/brand_assets.dart';
import 'package:brainiac_plus/core/brand_hub/brand_font_roles.dart';
import 'package:brainiac_plus/features/dashboard/widgets/brand/brand_asset_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory project;

  setUp(() => project = Directory.systemTemp.createTempSync('asset_dialog'));
  tearDown(() => project.deleteSync(recursive: true));

  void touch(String rel, [String text = '']) {
    File('${project.path}/.brainiac/$rel')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(text);
  }

  /// Opens the dialog and keeps what it answers in [answer].
  Future<void> open(
    WidgetTester tester, {
    required String rel,
    required BrandAssetKind kind,
    required void Function(BrandAssetChoice? c) answer,
    bool isPrimary = false,
    String? family,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  answer(
                    await showBrandAssetDialog(
                      context,
                      projectPath: project.path,
                      rel: rel,
                      kind: kind,
                      isPrimary: isPrimary,
                      fontFamily: family,
                    ),
                  );
                },
                child: const Text('apri'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('apri'));
    await tester.pumpAndSettle();
  }

  testWidgets('shows the file: its name, folder, size and the way to make it '
      'primary', (tester) async {
    touch('identity/logos/mono.svg', '<svg/>');
    await open(
      tester,
      rel: 'identity/logos/mono.svg',
      kind: BrandAssetKind.logo,
      answer: (_) {},
    );
    expect(find.text('mono.svg'), findsOneWidget);
    // The facts go on under the preview: the body scrolls to them.
    await tester.dragUntilVisible(
      find.text('identity/logos/mono.svg'),
      find.byType(Scrollable).first,
      const Offset(0, -80),
    );
    expect(find.text('6 B'), findsOneWidget);
    expect(find.text('Imposta come logo principale'), findsOneWidget);
  });

  testWidgets('the primary logo offers no «make primary» action', (
    tester,
  ) async {
    touch('identity/logo.png', 'x');
    await open(
      tester,
      rel: 'identity/logo.png',
      kind: BrandAssetKind.logo,
      isPrimary: true,
      answer: (_) {},
    );
    expect(find.text('Imposta come logo principale'), findsNothing);
    expect(find.text('logo principale'), findsOneWidget);
  });

  testWidgets('«Imposta come logo principale» answers makePrimary', (
    tester,
  ) async {
    touch('identity/logos/mono.png', 'x');
    BrandAssetChoice? got;
    await open(
      tester,
      rel: 'identity/logos/mono.png',
      kind: BrandAssetKind.logo,
      answer: (c) => got = c,
    );
    await tester.tap(find.text('Imposta come logo principale'));
    await tester.pumpAndSettle();
    expect(got?.makePrimary, isTrue);
    expect(got?.delete, isFalse);
  });

  testWidgets('the primary logo cannot be replaced or deleted here: its '
      'copy and its record are the identity editor\'s to change', (
    tester,
  ) async {
    touch('identity/logo.png', 'x');
    await open(
      tester,
      rel: 'identity/logo.png',
      kind: BrandAssetKind.logo,
      isPrimary: true,
      answer: (_) {},
    );
    expect(find.byKey(const ValueKey('brandAsset.replace')), findsNothing);
    expect(find.byKey(const ValueKey('brandAsset.delete')), findsNothing);
    // The note sits under the preview and the facts: the body scrolls to it.
    await tester.dragUntilVisible(
      find.textContaining('rendi principale una variante'),
      find.byType(Scrollable).first,
      const Offset(0, -80),
    );
    expect(
      find.textContaining('rendi principale una variante'),
      findsOneWidget,
    );
  });

  testWidgets('«Sostituisci» answers replace', (tester) async {
    touch('identity/logos/mono.png', 'x');
    BrandAssetChoice? got;
    await open(
      tester,
      rel: 'identity/logos/mono.png',
      kind: BrandAssetKind.logo,
      answer: (c) => got = c,
    );
    await tester.tap(find.byKey(const ValueKey('brandAsset.replace')));
    await tester.pumpAndSettle();
    expect(got?.replace, isTrue);
    expect(got?.delete, isFalse);
  });

  testWidgets('«Elimina» answers delete, and «Chiudi» answers nothing', (
    tester,
  ) async {
    touch('identity/graphics/banner.png', 'x');
    BrandAssetChoice? got = const BrandAssetChoice(makePrimary: true);
    await open(
      tester,
      rel: 'identity/graphics/banner.png',
      kind: BrandAssetKind.graphic,
      answer: (c) => got = c,
    );
    await tester.tap(find.text('Elimina'));
    await tester.pumpAndSettle();
    expect(got?.delete, isTrue);

    got = null;
    await tester.tap(find.text('apri'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('brandAsset.close')));
    await tester.pumpAndSettle();
    expect(got, isNull);
  });

  testWidgets('a font offers the three roles, and picking one answers it', (
    tester,
  ) async {
    // No real font file here: loading one is asynchronous engine work the
    // widget test cannot wait for (the preview's own test covers it).
    BrandAssetChoice? got;
    await open(
      tester,
      rel: 'identity/fonts/Inter.woff2',
      kind: BrandAssetKind.font,
      family: 'Inter',
      answer: (c) => got = c,
    );
    expect(find.text('Usalo per'), findsOneWidget);
    for (final role in FontRole.values) {
      expect(find.text(role.label), findsOneWidget);
    }
    await tester.tap(find.byKey(const ValueKey('brandAsset.role.body')));
    await tester.pumpAndSettle();
    expect(got?.role, FontRole.body);
  });

  testWidgets('a file that is gone says so in its facts', (tester) async {
    await open(
      tester,
      rel: 'identity/graphics/sparito.png',
      kind: BrandAssetKind.graphic,
      answer: (_) {},
    );
    expect(find.text('file mancante'), findsOneWidget);
  });
}
