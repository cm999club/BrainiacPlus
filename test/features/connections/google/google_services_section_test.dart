import 'package:brainiac_plus/core/google/google_remote_mcp.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_oauth.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_registry.dart';
import 'package:brainiac_plus/features/connections/github_app_login.dart';
import 'package:brainiac_plus/features/connections/google/google_services_section.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/mcp_login_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Logins implements McpLogins {
  final urls = <String>{};
  bool refuse = false;

  @override
  bool isLoggedIn(String url) => urls.contains(url);

  @override
  Future<void> login(String url) async {
    if (refuse) throw const McpOAuthFailure('Accesso rifiutato');
    urls.add(url);
  }

  @override
  void logout(String url) => urls.remove(url);
}

void main() {
  late _Logins logins;
  final opened = <Uri>[];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    logins = _Logins();
    opened.clear();
  });

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    bool hasClient = true,
  }) async {
    tester.view.physicalSize = const Size(700, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        mcpLoginsProvider.overrideWithValue(logins),
        mcpConnectionProvider.overrideWith((ref) async => McpRegistry()),
        githubOpenUrlProvider.overrideWithValue((uri) async {
          opened.add(uri);
          return true;
        }),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: GoogleServicesSection(hasClient: hasClient),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  Finder key(String k) => find.byKey(ValueKey('google.svc.$k'));

  testWidgets('without a client only the open documentation connects', (
    tester,
  ) async {
    final container = await pump(tester, hasClient: false);
    expect(
      tester.widget<OutlinedButton>(key('colab.connect')).onPressed,
      isNull,
    );
    await tester.tap(key('developerDocs.connect'));
    await tester.pumpAndSettle();
    expect(key('developerDocs.on'), findsOne);
    expect(logins.urls, isEmpty);
    expect(
      container.read(extendedSettingsProvider).mcpServers.single.url,
      GoogleRemoteService.developerDocs.url,
    );
  });

  testWidgets('Colab: enable the API, connect, disconnect', (tester) async {
    final container = await pump(tester);
    await tester.tap(key('colab.api'));
    expect(
      opened.single.queryParameters['apiid'],
      'colaboratory.googleapis.com',
    );
    await tester.tap(key('colab.connect'));
    await tester.pumpAndSettle();
    expect(key('colab.on'), findsOne);
    final server = container.read(extendedSettingsProvider).mcpServers.single;
    expect(server.name, 'google-colab');
    expect(server.trusted, isFalse);

    await tester.tap(key('colab.remove'));
    await tester.pumpAndSettle();
    expect(container.read(extendedSettingsProvider).mcpServers, isEmpty);
    expect(logins.urls, isEmpty);
    expect(key('colab.connect'), findsOne);
  });

  testWidgets('a refused login says why and adds no server', (tester) async {
    logins.refuse = true;
    final container = await pump(tester);
    await tester.tap(key('maps.connect'));
    await tester.pumpAndSettle();
    expect(find.text('Accesso rifiutato'), findsOne);
    expect(container.read(extendedSettingsProvider).mcpServers, isEmpty);
  });
}
