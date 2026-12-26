import 'dart:io';

import 'package:brainiac_plus/core/project_recipes/project_outcome.dart';
import 'package:brainiac_plus/features/dashboard/services/work_files.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/materials_field.dart'
    show materialsPickerProvider;
import 'package:brainiac_plus/features/dashboard/widgets/project_files_panel.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

void main() {
  WidgetController.hitTestWarningShouldBeFatal = true;

  late Directory dir;
  late WorkFiles files;
  late List<String> opened, texts, picked;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('files_panel');
    files = const WorkFiles();
    opened = [];
    texts = [];
    picked = [];
  });
  tearDown(() => dir.deleteSync(recursive: true));

  WorkFile file(String rel, [int day = 1]) =>
      WorkFile(p.join(dir.path, rel), DateTime(2026, 1, day), 10);

  Future<void> pump(WidgetTester tester, {String? outcome}) async {
    tester.view.physicalSize = const Size(520, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          workFilesReaderProvider.overrideWithValue((_) async => files),
          workVideoStillProvider.overrideWithValue((_) async => null),
          workFileOpenerProvider.overrideWithValue((path) async {
            opened.add(path);
            return true;
          }),
          materialsPickerProvider.overrideWithValue(() async => picked),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: ProjectFilesPanel(
              projectPath: dir.path,
              outcome: outcomeById(outcome),
              onOpenText: texts.add,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('an empty project says what will be here', (tester) async {
    await pump(tester, outcome: 'reel');
    expect(find.text('Reel o storia'), findsOneWidget);
    expect(find.text('Un MP4 verticale, 1080×1920.'), findsOneWidget);
    expect(find.byKey(const ValueKey('files.empty')), findsOneWidget);
    expect(find.byKey(const ValueKey('files.brief')), findsNothing);
    expect(find.byKey(const ValueKey('files.section.done')), findsNothing);
  });

  testWidgets('three shelves, only the ones with something', (tester) async {
    files = WorkFiles(
      done: [file('exports/reel.mp4')],
      given: [file('inbox/a.txt'), file('inbox/b.wav')],
      brief: p.join(dir.path, 'brief.md'),
    );
    await pump(tester);
    expect(find.text('Pronti · 1'), findsOneWidget);
    expect(find.text('Il tuo materiale · 2'), findsOneWidget);
    expect(find.byKey(const ValueKey('files.section.work')), findsNothing);
    expect(find.byKey(const ValueKey('files.empty')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('files.brief')));
    expect(texts, [p.join(dir.path, 'brief.md')]);
  });

  testWidgets('a text opens in the page, a video with its player, a picture '
      'here', (tester) async {
    File(p.join(dir.path, 'foto.png')).writeAsBytesSync([0]);
    files = WorkFiles(
      done: [file('exports/reel.mp4'), file('foto.png')],
      given: [file('inbox/appunti.txt')],
    );
    await pump(tester);
    await tester.tap(find.text('appunti.txt'));
    expect(texts, [p.join(dir.path, 'inbox/appunti.txt')]);
    await tester.tap(find.text('reel.mp4'));
    expect(opened, [p.join(dir.path, 'exports/reel.mp4')]);

    await tester.tap(find.text('foto.png'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('files.picture')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('files.picture.open')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('files.picture')), findsNothing);
    expect(opened.last, p.join(dir.path, 'foto.png'));
  });

  testWidgets('a long shelf shows a few, then all of them', (tester) async {
    files = WorkFiles(done: [for (var i = 0; i < 14; i++) file('e/$i.mp4')]);
    await pump(tester);
    expect(find.text('8.mp4'), findsOneWidget);
    expect(find.text('9.mp4'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('files.all.done')));
    await tester.pump();
    expect(find.text('13.mp4'), findsOneWidget);
  });

  testWidgets('a file that appears on the disk appears here', (tester) async {
    await pump(tester);
    files = WorkFiles(done: [file('exports/nuovo.mp4')]);
    await tester.pump(ProjectFilesPanel.refresh);
    await tester.pump();
    expect(find.text('nuovo.mp4'), findsOneWidget);
  });

  testWidgets('«Aggiungi file» copies them in inbox/', (tester) async {
    final outside = Directory.systemTemp.createTempSync('files_src');
    addTearDown(() => outside.deleteSync(recursive: true));
    final photo = File(p.join(outside.path, 'mare.jpg'))
      ..writeAsStringSync('foto');
    picked = [photo.path, p.join(outside.path, 'sparito.jpg')];
    await pump(tester);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('files.add')));
      final copy = File(p.join(dir.path, 'inbox', 'mare.jpg'));
      for (var i = 0; i < 100 && !copy.existsSync(); i++) {
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(copy.readAsStringSync(), 'foto');
    });
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('sparito.jpg'), findsOneWidget);
    expect(photo.existsSync(), isTrue);
  });
}
