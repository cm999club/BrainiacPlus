import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/theme/colors.dart';
import 'package:brainiac_plus/core/google/google_workspace.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_registry.dart';
import 'package:brainiac_plus/features/connections/github_app_login.dart';
import 'package:brainiac_plus/features/connections/google/google_card.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _id = '123456789012-abcdefghijklmnop.apps.googleusercontent.com';

/// A registry with the Google server connected that records each call.
class _Registry implements McpRegistry {
  final calls = <(String, Map<String, dynamic>)>[];

  @override
  Map<String, int> get toolCountByServer => {kGoogleMcpServerName: 42};

  @override
  Map<String, ({int shown, int total})> get toolStatsByServer => {
    kGoogleMcpServerName: (shown: 42, total: 42),
  };

  @override
  Map<String, String> get failures => const {};

  @override
  Future<({String output, bool ok})> call(
    String namespacedName,
    String rawArguments, {
    int? maxChars,
  }) async {
    calls.add((
      namespacedName,
      jsonDecode(rawArguments) as Map<String, dynamic>,
    ));
    return (
      output: 'Authorization URL: https://accounts.google.com/x',
      ok: true,
    );
  }

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory home;
  late _Registry registry;
  final opened = <Uri>[];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    home = Directory.systemTemp.createTempSync('ggl_card');
    registry = _Registry();
    opened.clear();
  });
  tearDown(() => home.deleteSync(recursive: true));

  Future<ProviderContainer> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        googleHomeProvider.overrideWithValue(home.path),
        mcpConnectionProvider.overrideWith((ref) async => registry),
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
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: GoogleCard())),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('reads on a dark panel when the system is in the light theme', (
    tester,
  ) async {
    await pump(tester);
    final panel = tester.widget<Material>(
      find.byKey(const ValueKey('google.panel')),
    );
    expect(panel.color, AppColors.gradientDarkStart);
    // The Material widgets inside take the dark theme with it.
    final field = tester.element(
      find.byKey(const ValueKey('google.service.gmail')),
    );
    expect(Theme.of(field).brightness, Brightness.dark);
  });

  testWidgets('from nothing to a signed-in Google server', (tester) async {
    final container = await pump(tester);
    expect(container.read(googleStepProvider), GoogleStep.noClient);
    expect(find.byKey(const ValueKey('google.needclient')), findsOne);

    // Il link delle API nomina quelle dei servizi scelti.
    await tester.tap(find.byKey(const ValueKey('google.open.apis')));
    expect(opened.single.queryParameters['apiid'], contains('gmail'));

    // Un account sbagliato non salva niente.
    await tester.enterText(
      find.byKey(const ValueKey('google.client.field')),
      jsonEncode({
        'installed': {'client_id': _id, 'client_secret': 'GOCSPX-test-0000'},
      }),
    );
    await tester.tap(find.byKey(const ValueKey('google.client.save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('google.note')), findsOne);
    expect(GoogleStore(home.path).hasClient, isFalse);

    await tester.enterText(
      find.byKey(const ValueKey('google.account.field')),
      'person@example.com',
    );
    // Il salvataggio scrive file veri: il tocco gira fuori dall'orologio
    // finto, così la scrittura finisce.
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('google.client.save')));
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('google.client.saved')), findsOne);
    expect(container.read(googleStepProvider), GoogleStep.signIn);

    // Solo lettura, poi «Aggiungi all'agente».
    await tester.tap(find.byKey(const ValueKey('google.readonly')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('google.connect')));
    await tester.pumpAndSettle();
    final server = container
        .read(extendedSettingsProvider)
        .mcpServers
        .singleWhere((s) => s.name == kGoogleMcpServerName);
    expect(server.args, contains('--read-only'));
    expect(server.env['USER_GOOGLE_EMAIL'], 'person@example.com');
    expect(find.byKey(const ValueKey('google.connect')), findsNothing);
    expect(find.byKey(const ValueKey('google.server.state')), findsOne);

    // «Accedi con Google» chiama start_google_auth sul server.
    await tester.tap(find.byKey(const ValueKey('google.signin')));
    await tester.pumpAndSettle();
    expect(registry.calls.single.$1, 'mcp__google__start_google_auth');
    expect(registry.calls.single.$2['user_google_email'], 'person@example.com');

    // Il ritorno da Google scrive i token: la card se ne accorge.
    final creds = GoogleStore(home.path).credentialsDir
      ..createSync(recursive: true);
    File('${creds.path}/person@example.com.json').writeAsStringSync('{}');
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(container.read(googleStepProvider), GoogleStep.ready);
    expect(find.byKey(const ValueKey('google.ready')), findsOne);

    await tester.tap(find.byKey(const ValueKey('google.signout')));
    await tester.pumpAndSettle();
    expect(GoogleStore(home.path).signedIn, isFalse);
    expect(container.read(googleStepProvider), GoogleStep.signIn);
  });

  testWidgets('no service chosen, no server', (tester) async {
    // Il client già salvato, scritto qui senza IO asincrono.
    final store = GoogleStore(home.path);
    store.dir.createSync(recursive: true);
    store.clientFile.writeAsStringSync(
      '${const GoogleOAuthClient(_id, 'GOCSPX-test-0000').toFileJson()}\n',
    );
    await pump(tester);
    for (final s in GoogleService.defaults) {
      await tester.tap(find.byKey(ValueKey('google.service.${s.cli}')));
      await tester.pumpAndSettle();
    }
    final connect = tester.widget<FilledButton>(
      find.byKey(const ValueKey('google.connect')),
    );
    expect(connect.onPressed, isNull);
  });
}
