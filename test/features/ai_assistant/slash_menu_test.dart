import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_client.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_skills_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/skill_catalog.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/slash_menu.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

SkillEntry _project(String name, [String body = 'x']) => SkillEntry.fromProject(
  ProjectSkill(name: name, path: '/p/$name.md', content: body),
);

final _entries = [
  _project('deploy'),
  _project('poster-bar'),
  for (var i = 0; i < 10; i++) _project('extra-$i'),
  SkillEntry.fromPrompt('vectorcraft', const McpPrompt(name: 'poster')),
];

Future<void> _pump(
  WidgetTester tester,
  String query, {
  ValueChanged<SkillEntry>? onPick,
}) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: SlashMenu(
        entries: _entries,
        query: query,
        onPick: onPick ?? (_) {},
      ),
    ),
  ),
);

void main() {
  test('prefix matches come before substring matches, max 8', () {
    expect(slashMatches(_entries, 'po').map((e) => e.name), [
      'poster-bar',
      'vectorcraft:poster',
    ]);
    expect(slashMatches(_entries, 'POSTER').first.name, 'poster-bar');
    expect(slashMatches(_entries, ''), hasLength(8));
    expect(slashMatches(_entries, 'nulla'), isEmpty);
  });

  testWidgets('/po lists poster-bar and vectorcraft:poster', (tester) async {
    await _pump(tester, 'po');
    expect(find.text('/poster-bar'), findsOneWidget);
    expect(find.text('/vectorcraft:poster'), findsOneWidget);
    expect(find.text('/deploy'), findsNothing);
  });

  testWidgets('an empty query shows at most 8 rows', (tester) async {
    await _pump(tester, '');
    expect(find.textContaining(RegExp(r'^/')), findsNWidgets(8));
  });

  testWidgets('a tap picks the entry', (tester) async {
    SkillEntry? picked;
    await _pump(tester, 'dep', onPick: (e) => picked = e);
    await tester.tap(find.text('/deploy'));
    expect(picked?.name, 'deploy');
  });
}
