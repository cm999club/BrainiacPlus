import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/services/project_skills_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/skill_library.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/skill_library_dialog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory project;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    project = Directory.systemTemp.createTempSync('skdlg');
  });
  tearDown(() => project.deleteSync(recursive: true));

  Future<void> open(
    WidgetTester tester,
    Future<List<int>?> Function(Uri) fetch,
  ) async {
    tester.view.physicalSize = const Size(1000, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showSkillLibraryDialog(
                  context,
                  projectPath: project.path,
                  fetch: fetch,
                ),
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

  testWidgets('lists the 25; a skill already there says so', (tester) async {
    const ProjectSkillsService().save(project.path, 'tdd', 'mia');
    await open(tester, (_) async => null);
    expect(find.text('#1'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('skill-library-have-tdd')),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(
      find.byKey(const ValueKey('skill-library-have-tdd')),
      findsOneWidget,
    );
  });

  testWidgets('a file that is not the pinned one is refused', (tester) async {
    final first = kSkillLibrary.first;
    await open(tester, (_) async => [1, 2, 3]);
    await tester.tap(find.byKey(ValueKey('skill-library-install-${first.id}')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(ValueKey('skill-library-problem-${first.id}')),
      findsOneWidget,
    );
    expect(const ProjectSkillsService().list(project.path), isEmpty);
  });
}
