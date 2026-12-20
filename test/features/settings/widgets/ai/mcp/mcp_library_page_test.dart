import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_library.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_registry.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/screens/pages/mcp_library_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Registry implements McpRegistry {
  @override
  Map<String, int> get toolCountByServer => const {};

  @override
  Map<String, String> get failures => const {};

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<ProviderContainer> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        mcpConnectionProvider.overrideWith((ref) async => _Registry()),
      ],
    );
    addTearDown(container.dispose);
    await container
        .read(extendedSettingsProvider.notifier)
        .setSettings(const ExtendedAppSettings());
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: McpLibraryPage()),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  Finder entry(String id) => find.byKey(ValueKey('mcp.library.entry.$id'));

  group('mcpLibraryShown', () {
    test('by stars, a category, Glama order', () {
      final all = mcpLibraryShown(query: '');
      expect(all, hasLength(kMcpLibrary.length));
      expect(all.first.stars, greaterThanOrEqualTo(all.last.stars));
      final db = mcpLibraryShown(
        query: '',
        category: McpLibraryCategory.database,
      );
      expect(
        db.every((e) => e.category == McpLibraryCategory.database),
        isTrue,
      );
      final top = mcpLibraryShown(query: '', glamaTop: true);
      expect(top.map((e) => e.id), kMcpGlamaTop);
      expect(
        mcpLibraryShown(query: 'POSTGRES').map((e) => e.id),
        contains('postgres-mcp'),
      );
    });
  });

  testWidgets('search, a category, Glama, and «Aggiungi» with the key empty', (
    tester,
  ) async {
    final c = await pump(tester);
    expect(find.textContaining('${kMcpLibrary.length} server'), findsWidgets);

    await tester.enterText(
      find.byKey(const ValueKey('mcp.library.search')),
      'notion',
    );
    await tester.pumpAndSettle();
    expect(entry('notion'), findsOneWidget);
    expect(entry('tavily'), findsNothing);

    await tester.enterText(
      find.byKey(const ValueKey('mcp.library.search')),
      '',
    );
    await tester.tap(find.byKey(const ValueKey('mcp.library.filter.glama')));
    await tester.pumpAndSettle();
    expect(entry('serena'), findsOneWidget);
    expect(find.textContaining('#1  '), findsOneWidget);
    expect(entry('pinky'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('mcp.library.filter.jobs')));
    await tester.enterText(
      find.byKey(const ValueKey('mcp.library.search')),
      'notion',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mcp.library.add.notion')));
    await tester.pumpAndSettle();
    // La chiave è vuota: il modulo non aggiunge.
    await tester.tap(find.text('Aggiungi').last);
    await tester.pumpAndSettle();
    expect(c.read(extendedSettingsProvider).mcpServers, isEmpty);
    expect(find.textContaining('NOTION_TOKEN'), findsWidgets);
  });

  testWidgets('by job: one recommended server per job, its alternatives on '
      'a click, and the search outside', (tester) async {
    await pump(tester);
    // One card per job, not one per server.
    expect(
      find.byKey(const ValueKey('mcp.library.job.web-search')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('mcp.library.pick.searxng')), findsOne);
    // Duplicates of the same job are not on the page until asked.
    expect(entry('tavily'), findsNothing);
    expect(entry('duckduckgo'), findsNothing);

    final more = find.byKey(
      const ValueKey('mcp.library.alternatives.web-search'),
    );
    await tester.ensureVisible(more);
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(entry('tavily'), findsOneWidget);
    expect(entry('brave-search'), findsOneWidget);
    expect(entry('exa'), findsOneWidget);
    // Beyond the three: only the search finds it.
    expect(entry('duckduckgo'), findsNothing);
    await tester.enterText(
      find.byKey(const ValueKey('mcp.library.search')),
      'duckduckgo',
    );
    await tester.pumpAndSettle();
    expect(entry('duckduckgo'), findsOneWidget);
    expect(find.byKey(const ValueKey('mcp.library.elsewhere')), findsOne);
  });

  test('«Cerca altrove» carries only the typed words', () {
    final l = mcpElsewhereLinks(' figma plugin ');
    expect(l.github.host, 'github.com');
    expect(l.github.queryParameters['q'], 'figma plugin mcp server');
    expect(l.github.queryParameters['s'], 'stars');
    expect(
      l.glama.toString(),
      'https://glama.ai/mcp/servers?query=figma+plugin',
    );
    expect(mcpElsewhereLinks('').glama.hasQuery, isFalse);
  });
}
