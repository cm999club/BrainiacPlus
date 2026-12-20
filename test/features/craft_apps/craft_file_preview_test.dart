import 'dart:io';

import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_provider.dart';
import 'package:brainiac_plus/features/craft_apps/widgets/craft_file_preview.dart';
import 'package:brainiac_plus/features/craft_apps/widgets/craft_file_tile.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'craft_suite_provider_test.dart' show FakeCraftSuiteService;

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('craft_preview_'));
  tearDown(() => dir.deleteSync(recursive: true));

  CraftApp app(String id) => craftSuite.firstWhere((a) => a.id == id);

  test('largePreviewFor picks the right view per extension', () {
    expect(largePreviewFor('a/b.PNG'), CraftLargePreview.image);
    expect(largePreviewFor('logo.svg'), CraftLargePreview.svg);
    expect(largePreviewFor('clip.mp4'), CraftLargePreview.video);
    expect(largePreviewFor('brief.md'), CraftLargePreview.text);
    expect(largePreviewFor('data.csv'), CraftLargePreview.text);
    expect(largePreviewFor('deck.pptx'), CraftLargePreview.none);
  });

  test('readPreviewText reads only the beginning, and says it was cut', () {
    final f = File(p.join(dir.path, 'big.md'))
      ..writeAsStringSync('a' * (kPreviewMaxTextBytes + 10));
    final text = readPreviewText(f.path);
    expect(text.endsWith('\n…'), isTrue);
    expect(text.length, kPreviewMaxTextBytes + 2);
  });

  test('formatPreviewBytes uses the Italian comma', () {
    expect(formatPreviewBytes(812), '812 B');
    expect(formatPreviewBytes(4300), '4,2 KB');
    expect(formatPreviewBytes(3 * 1024 * 1024 + 200000), '3,2 MB');
  });

  Future<void> pumpTile(
    WidgetTester tester,
    String path,
    CraftApp a, {
    VoidCallback? onOpen,
  }) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          craftSuiteServiceProvider.overrideWithValue(FakeCraftSuiteService()),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: CraftFileTile(
              projectPath: dir.path,
              path: path,
              app: a,
              onOpen: onOpen,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('a tap on the thumbnail opens the preview inside the app; '
      'a text file shows its beginning, «Apri in» launches the app', (
    tester,
  ) async {
    final f = File(p.join(dir.path, 'brief.md'))
      ..writeAsStringSync('# Brief\nUna riga');
    var opened = 0;
    await pumpTile(tester, f.path, app('wordcraft'), onOpen: () => opened++);
    await tester.tap(find.byKey(ValueKey('craft.file.preview.${f.path}')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('craft.preview')), findsOneWidget);
    expect(find.text('# Brief\nUna riga'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('craft.preview.open')));
    await tester.pumpAndSettle();
    expect(opened, 1);
    expect(find.byKey(const ValueKey('craft.preview')), findsNothing);
  });

  testWidgets('an app that is not installed: no «Apri in», «Chiudi» closes; '
      'a format with no preview says to open it in the app', (tester) async {
    final f = File(p.join(dir.path, 'deck.pptx'))..writeAsBytesSync([1, 2]);
    await pumpTile(tester, f.path, app('deckcraft'));
    await tester.tap(find.byKey(ValueKey('craft.file.preview.${f.path}')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('craft.preview.open')), findsNothing);
    expect(find.textContaining('aprilo in DeckCraft'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('craft.preview.dismiss')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('craft.preview')), findsNothing);
  });
}
