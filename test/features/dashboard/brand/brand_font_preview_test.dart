import 'dart:io';

import 'package:brainiac_plus/core/brand_hub/brand_assets.dart';
import 'package:brainiac_plus/features/dashboard/widgets/brand/brand_font_preview.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pump(WidgetTester tester, Widget child) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Padding(padding: const EdgeInsets.all(16), child: child),
      ),
    ),
  );

  testWidgets('a system font shows the family and a sample in it', (
    tester,
  ) async {
    await pump(
      tester,
      const BrandFontPreview(family: 'DejaVu Sans', source: FontSource.system),
    );
    expect(find.text('DejaVu Sans'), findsOneWidget);
    expect(find.text(BrandFontPreview.letters), findsOneWidget);
    final sample = tester.widget<Text>(find.text(BrandFontPreview.letters));
    expect(sample.style?.fontFamily, 'DejaVu Sans');
  });

  testWidgets(
    'a Google font says that it shows the default when not installed',
    (tester) async {
      await pump(
        tester,
        const BrandFontPreview(family: 'Inter', source: FontSource.google),
      );
      expect(
        find.textContaining('Se «Inter» non è installato'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'an uploaded font whose file is gone says so, and draws nothing',
    (tester) async {
      await pump(
        tester,
        const BrandFontPreview(
          family: 'Brand Sans',
          source: FontSource.uploaded,
          file: '/nonexistent/identity/fonts/BrandSans.woff2',
        ),
      );
      expect(find.textContaining('File mancante'), findsOneWidget);
      expect(find.text(BrandFontPreview.letters), findsNothing);
    },
  );

  testWidgets('an unset role has no preview, only the hint to set one', (
    tester,
  ) async {
    await pump(tester, const BrandFontPreview.unset());
    expect(find.textContaining('Nessun font'), findsOneWidget);
    expect(find.text(BrandFontPreview.letters), findsNothing);
  });

  test('the key an uploaded font is loaded under is stable per path', () {
    expect(
      BrandFontPreview.keyFor('/p/identity/fonts/A.woff2'),
      BrandFontPreview.keyFor('/p/identity/fonts/A.woff2'),
    );
    expect(
      BrandFontPreview.keyFor('/p/identity/fonts/A.woff2'),
      isNot(BrandFontPreview.keyFor('/p/identity/fonts/B.woff2')),
    );
  });

  test(
    'a font file rewritten at the same path loads again: its key changes',
    () {
      final dir = Directory.systemTemp.createTempSync('font_key');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/Brand.woff2')..writeAsBytesSync(const [1]);
      final before = BrandFontPreview.keyFor(file.path);
      file.writeAsBytesSync(const [1, 2, 3, 4]);
      expect(BrandFontPreview.keyFor(file.path), isNot(before));
    },
  );
}
