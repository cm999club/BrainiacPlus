import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/theme/colors.dart';
import 'package:brainiac_plus/core/google/google_workspace.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_client.dart'
    show McpProgress;
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_registry.dart';
import 'package:brainiac_plus/features/connections/github_app_login.dart';
import 'package:brainiac_plus/core/google/google_health.dart';
import 'package:brainiac_plus/features/connections/google/google_card.dart';
import 'package:brainiac_plus/features/connections/google/google_providers.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/mcp_servers_controller.dart';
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
  Map<String, String> failures = const {};

  @override
  Future<({String output, bool ok})> call(
    String namespacedName,
    String rawArguments, {
    int? maxChars,
    McpProgress? onProgress,
    void Function(Uint8List)? onImage,
  }) async {
    calls.add((
      namespacedName,
      jsonDecode(rawArguments) as Map<String, dynamic>,
    ));
    return (
      output: 'Authorization URL: https://accounts.google.com/x?a=1',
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
  String? picked;
  var uv = true;
  late GoogleHealth health;
  var checks = 0;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    home = Directory.systemTemp.createTempSync('ggl_card');
    registry = _Registry();
    opened.clear();
    picked = null;
    uv = true;
    checks = 0;
    health = GoogleHealth(
      GoogleAccess.ok,
      services: {
        for (final s in GoogleService.defaults) s: GoogleServiceHealth.ok,
      },
      checkedAt: DateTime.now(),
    );
  });
  tearDown(() => home.deleteSync(recursive: true));

  final store = _LateStore(() => home.path);

  void saveClient() {
    store().dir.createSync(recursive: true);
    store().clientFile.writeAsStringSync(
      '${const GoogleOAuthClient(_id, 'GOCSPX-test-0000').toFileJson()}\n',
    );
    File(
      '${store().dir.path}/account',
    ).writeAsStringSync('person@example.com\n');
  }

  void signedIn([String token = 'first-token']) {
    store().credentialsDir.createSync(recursive: true);
    File(
      '${store().credentialsDir.path}/person@example.com.json',
    ).writeAsStringSync(jsonEncode({'refresh_token': token}));
  }

  String file(Object json) => (File(
    '${home.path}/picked.json',
  )..writeAsStringSync(jsonEncode(json))).path;

  Finder key(String k) => find.byKey(ValueKey('google.$k'));

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    double width = 900,
    bool server = false,
  }) async {
    tester.view.physicalSize = Size(width, 3200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        googleHomeProvider.overrideWithValue(home.path),
        mcpConnectionProvider.overrideWith((ref) async => registry),
        googlePickClientFileProvider.overrideWithValue((_) async => picked),
        googleUvReadyProvider.overrideWith((_) => uv),
        googleHealthRunnerProvider.overrideWithValue((_) async {
          checks++;
          return health;
        }),
        githubOpenUrlProvider.overrideWithValue((uri) async {
          opened.add(uri);
          return true;
        }),
      ],
    );
    addTearDown(container.dispose);
    if (server) {
      McpServersEditor(
        container.read,
      ).add([googleWorkspaceServer(home.path, const GoogleWorkspaceChoice())]);
    }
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
    saveClient();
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

  testWidgets('from nothing to a signed-in account', (tester) async {
    final container = await pump(tester);
    expect(container.read(googleStepProvider), GoogleStep.noClient);
    // Step one: the link names the APIs of the chosen services.
    await tester.tap(key('open.apis'));
    expect(opened.single.queryParameters['apiid'], contains('gmail'));
    // One thing at a time: no services and no sign-in yet.
    expect(key('service.gmail'), findsNothing);
    expect(key('signin'), findsNothing);

    await tester.tap(key('setup.next'));
    await tester.pumpAndSettle();
    picked = file({
      'installed': {'client_id': _id, 'client_secret': 'GOCSPX-test-0000'},
    });
    await tester.tap(key('client.pick'));
    await tester.pumpAndSettle();
    expect(key('client.accepted'), findsOne);

    // Without an account nothing is saved.
    await tester.tap(key('client.save'));
    await tester.pumpAndSettle();
    expect(store().hasClient, isFalse);

    await tester.enterText(key('account.field'), 'person@example.com');
    // Il salvataggio scrive file veri: il tocco gira fuori dall'orologio
    // finto, così la scrittura finisce.
    await tester.runAsync(() async {
      await tester.tap(key('client.save'));
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await tester.pumpAndSettle();
    expect(container.read(googleStepProvider), GoogleStep.signIn);

    // Read only, then one press: the server is added and Google opens.
    await tester.tap(key('advanced'));
    await tester.pumpAndSettle();
    await tester.tap(key('readonly'));
    await tester.pumpAndSettle();
    await tester.tap(key('signin'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final server = container
        .read(extendedSettingsProvider)
        .mcpServers
        .singleWhere((s) => s.name == kGoogleMcpServerName);
    expect(server.args, contains('--read-only'));
    expect(server.env['USER_GOOGLE_EMAIL'], 'person@example.com');
    expect(registry.calls.single.$1, 'mcp__google__start_google_auth');
    expect(registry.calls.single.$2['user_google_email'], 'person@example.com');
    await tester.tap(key('reopen'));
    expect(opened.last, Uri.parse('https://accounts.google.com/x?a=1'));

    // Il ritorno da Google scrive i token: la card se ne accorge.
    signedIn();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(container.read(googleStepProvider), GoogleStep.ready);
    expect(find.text('person@example.com'), findsOne);
    expect(checks, 1);
    expect(find.text('Funziona'), findsNWidgets(9));

    await tester.tap(key('menu'));
    await tester.pumpAndSettle();
    await tester.tap(key('signout'));
    await tester.pumpAndSettle();
    expect(store().signedIn, isFalse);
    expect(container.read(googleStepProvider), GoogleStep.signIn);
  });

  testWidgets('a wrong file says which one it is', (tester) async {
    await pump(tester);
    await tester.tap(key('step.1'));
    await tester.pumpAndSettle();
    picked = file({'type': 'service_account'});
    await tester.tap(key('client.pick'));
    await tester.pumpAndSettle();
    expect(find.textContaining('account di servizio'), findsOne);
    expect(key('client.save'), findsNothing);
  });

  testWidgets('ID and secret by hand', (tester) async {
    await pump(tester);
    await tester.tap(key('setup.next'));
    await tester.pumpAndSettle();
    await tester.tap(key('byhand'));
    await tester.pumpAndSettle();
    await tester.enterText(key('client.field'), _id);
    await tester.tap(key('hand.use'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Manca il segreto'), findsOne);
    await tester.enterText(key('secret.field'), 'GOCSPX-test-0000');
    await tester.tap(key('hand.use'));
    await tester.pumpAndSettle();
    expect(key('client.accepted'), findsOne);
  });

  testWidgets('no service chosen, no sign-in', (tester) async {
    saveClient();
    await pump(tester);
    for (final s in GoogleService.defaults) {
      await tester.tap(key('service.${s.cli}'));
      await tester.pumpAndSettle();
    }
    await tester.tap(key('signin'));
    await tester.pumpAndSettle();
    expect(registry.calls, isEmpty);
  });

  testWidgets('an ended access is seen, and signing in again waits for a new '
      'token', (tester) async {
    saveClient();
    signedIn();
    health = GoogleHealth(GoogleAccess.expired, checkedAt: DateTime.now());
    final container = await pump(tester, server: true);
    expect(checks, 1);
    expect(key('expired'), findsOne);
    expect(find.text('accesso scaduto'), findsOne);

    await tester.tap(key('again'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    // The old file is still there: not a new sign-in.
    expect(key('going'), findsOne);
    health = GoogleHealth(GoogleAccess.ok, checkedAt: DateTime.now());
    signedIn('second-token');
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(key('going'), findsNothing);
    expect(key('expired'), findsNothing);
    expect(
      container.read(googleHealthProvider).health?.access,
      GoogleAccess.ok,
    );
  });

  testWidgets('an answer that never comes is said, not left waiting', (
    tester,
  ) async {
    saveClient();
    await pump(tester);
    await tester.tap(key('signin'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(key('going'), findsOne);
    await tester.pump(const Duration(minutes: 4));
    await tester.pump();
    expect(key('unseen'), findsOne);
  });

  testWidgets('an API that is off opens the page that enables only it', (
    tester,
  ) async {
    saveClient();
    signedIn();
    health = GoogleHealth(
      GoogleAccess.ok,
      services: {GoogleService.forms: GoogleServiceHealth.apiOff},
      checkedAt: DateTime.now(),
    );
    await pump(tester, server: true);
    await tester.tap(key('apioff.open'));
    expect(opened.single.queryParameters['apiid'], GoogleService.forms.api);
    expect(find.text('da sistemare'), findsOne);
  });

  testWidgets('fewer services apply at once, more ask Google again', (
    tester,
  ) async {
    saveClient();
    signedIn();
    final container = await pump(tester, server: true);
    List<String> args() =>
        container.read(extendedSettingsProvider).mcpServers.single.args;
    await tester.tap(key('service.forms'));
    await tester.pumpAndSettle();
    await tester.tap(key('apply'));
    await tester.pumpAndSettle();
    expect(args(), isNot(contains('forms')));
    expect(registry.calls, isEmpty);

    await tester.tap(key('service.forms'));
    await tester.pumpAndSettle();
    await tester.tap(key('apply'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(args(), contains('forms'));
    expect(registry.calls, hasLength(1));
    await tester.tap(key('stop'));
    await tester.pumpAndSettle();
    expect(key('going'), findsNothing);
  });

  testWidgets('without uv the page offers it', (tester) async {
    uv = false;
    saveClient();
    await pump(tester);
    expect(key('uv'), findsOne);
  });

  testWidgets('a server that does not start says why', (tester) async {
    registry.failures = {kGoogleMcpServerName: 'il motivo'};
    saveClient();
    await pump(tester, server: true);
    expect(find.text('il motivo'), findsOne);
  });

  testWidgets('says it is not Google, and holds at phone width', (
    tester,
  ) async {
    saveClient();
    signedIn();
    await pump(tester, width: 360, server: true);
    expect(tester.takeException(), isNull);
    expect(find.textContaining('non affiliato a Google'), findsOne);
  });

  testWidgets('the way in holds at phone width too', (tester) async {
    await pump(tester, width: 360);
    expect(tester.takeException(), isNull);
    await tester.tap(key('setup.next'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  test('only a page of accounts.google.com is opened again', () {
    expect(
      googleSignInUrlIn('go to [here](https://accounts.google.com/o?x=1)'),
      Uri.parse('https://accounts.google.com/o?x=1'),
    );
    expect(googleSignInUrlIn('https://accounts.google.com.evil.io/x'), isNull);
  });
}

class _LateStore {
  _LateStore(this._home);
  final String Function() _home;
  GoogleStore call() => GoogleStore(_home());
}
