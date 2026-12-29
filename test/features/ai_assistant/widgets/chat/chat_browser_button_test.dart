import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/browser/browser_choice.dart';

import 'package:brainiac_plus/core/browser/chrome_profiles.dart';
import 'package:brainiac_plus/core/network/internet_status.dart';
import 'package:brainiac_plus/core/webview/app_webview.dart';
import 'package:brainiac_plus/core/webview/chrome_logins.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chrome_logins_dialog.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_browser_button.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:brainiac_plus/core/widgets/dialogs/room_dialog.dart';
import 'package:brainiac_plus/core/widgets/internet_globe.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../support/find_tooltip.dart';

class _Page implements WebviewPage {
  WebviewPageState current = const WebviewPageState();
  final launched = <String>[];
  final _changes = StreamController<WebviewPageState>.broadcast();

  @override
  bool closed = false;

  @override
  WebviewPageState get state => current;

  @override
  Stream<WebviewPageState> get changes => _changes.stream;

  @override
  Stream<({String url, String reason})> get loadErrors => const Stream.empty();

  @override
  int get nativeHandle => 7;

  void go(WebviewPageState next) {
    current = next;
    _changes.add(next);
  }

  Future<void> closeByPerson() async {
    closed = true;
    await _changes.close();
  }

  @override
  Future<void> launch(String url, {bool bypassDecision = false}) async {
    launched.add(url);
    go(WebviewPageState(url: url));
  }

  @override
  Future<void> back() async {}

  @override
  Future<Object?> evaluate(String script) async => null;

  @override
  Future<void> close() => closeByPerson();
}

/// La rete che il test decide.
class _Internet extends InternetStatusNotifier {
  _Internet(this.first);
  final InternetStatus first;

  @override
  InternetStatus build() => first;

  void now(InternetStatus status) => state = status;
}

void main() {
  Widget host(Widget child, {InternetStatus internet = .unknown}) =>
      ProviderScope(
        overrides: [
          internetStatusProvider.overrideWith(() => _Internet(internet)),
        ],
        child: MaterialApp(
          home: Scaffold(body: Center(child: child)),
        ),
      );

  late Directory home;
  late BrowserChoiceStore store;
  setUp(() {
    home = Directory.systemTemp.createTempSync('browser_button');
    store = BrowserChoiceStore(home: home.path);
  });
  tearDown(() => home.deleteSync(recursive: true));

  Future<BrowserChoice?> pickWindow(BuildContext _, BrowserChoice? _) async =>
      const AppWebviewChoice();

  testWidgets('dove non c\'è la finestra web non disegna niente', (
    tester,
  ) async {
    await tester.pumpWidget(host(const ChatBrowserButton(supported: false)));
    expect(find.byKey(const ValueKey('chat.browser')), findsNothing);
  });

  testWidgets('un clic chiede il browser; scelta la finestra la apre accanto '
      'alla chat, mostra il sito e si chiude con la finestra', (tester) async {
    final page = _Page();
    var arranged = 0;
    final windows = AppWebviewWindows(
      create: (_) async => page,
      arrange: (_) async {
        arranged++;
        return true;
      },
    );
    await tester.pumpWidget(
      host(
        ChatBrowserButton(
          windows: windows,
          supported: true,
          store: store,
          projectPath: '/progetti/demo',
          pick: pickWindow,
        ),
      ),
    );
    expect(findTooltip('Scegli un browser e aprilo'), findsOneWidget);
    expect(find.byKey(const ValueKey('chat.browser.host')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('chat.browser')));
    await tester.pumpAndSettle();
    expect(arranged, 1);
    expect(page.launched, [kWebviewStartPage]);
    expect(store.read('/progetti/demo'), const AppWebviewChoice());
    expect(find.text('duckduckgo.com'), findsOneWidget);

    page.go(const WebviewPageState(url: 'https://www.sito.test/x'));
    await tester.pumpAndSettle();
    expect(find.text('sito.test'), findsOneWidget);
    expect(
      findTooltip('sito.test: rimetti il browser accanto alla chat'),
      findsOneWidget,
    );

    await page.closeByPerson();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chat.browser.host')), findsNothing);
  });

  testWidgets('se la finestra non si apre lo dice', (tester) async {
    final windows = AppWebviewWindows(
      create: (_) async => throw UnsupportedError('manca WebKitGTK'),
      arrange: (_) async => true,
    );
    await tester.pumpWidget(
      host(
        ChatBrowserButton(
          windows: windows,
          supported: true,
          store: store,
          pick: pickWindow,
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('chat.browser')));
    await tester.pumpAndSettle();
    expect(
      find.text('Il browser non si è aperto: manca WebKitGTK'),
      findsOneWidget,
    );
  });

  testWidgets('la scelta salvata è segnata ma il clic chiede sempre; un '
      'Chrome scelto si apre e la scelta si salva', (tester) async {
    store.write(null, const AppWebviewChoice());
    final seen = <BrowserChoice?>[];
    final opened = <BrowserChoice>[];
    await tester.pumpWidget(
      host(
        ChatBrowserButton(
          supported: true,
          store: store,
          pick: (_, current) async {
            seen.add(current);
            return const BrainiacChrome(profileId: 'profilo');
          },
          open: (choice) async => opened.add(choice),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('chat.browser')));
    await tester.pumpAndSettle();
    expect(seen, [const AppWebviewChoice()]);
    expect(opened, [const BrainiacChrome(profileId: 'profilo')]);
    expect(store.read(null), const BrainiacChrome(profileId: 'profilo'));
  });

  testWidgets('rinunciare alla scelta non apre niente e non salva', (
    tester,
  ) async {
    final opened = <BrowserChoice>[];
    await tester.pumpWidget(
      host(
        ChatBrowserButton(
          supported: true,
          store: store,
          pick: (_, _) async => null,
          open: (choice) async => opened.add(choice),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('chat.browser')));
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
    expect(store.read(null), isNull);
  });

  testWidgets('«Scegli il browser…» nel menu chiede anche con la finestra '
      'aperta', (tester) async {
    final page = _Page();
    final windows = AppWebviewWindows(
      create: (_) async => page,
      arrange: (_) async => true,
    );
    var asked = 0;
    await tester.pumpWidget(
      host(
        ChatBrowserButton(
          windows: windows,
          supported: true,
          store: store,
          pick: (_, _) async {
            asked++;
            return const AppWebviewChoice();
          },
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('chat.browser')));
    await tester.pumpAndSettle();
    expect(asked, 1);
    // Aperta: il clic la rimette accanto senza chiedere.
    await tester.tap(find.byKey(const ValueKey('chat.browser')));
    await tester.pumpAndSettle();
    expect(asked, 1);
    await tester.tap(find.byKey(const ValueKey('chat.browser.menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('chat.browser.choose')));
    await tester.pumpAndSettle();
    expect(asked, 2);
  });

  group('internet', () {
    final on = find.byKey(const ValueKey('internet.dot.on'));
    final off = find.byKey(const ValueKey('internet.dot.off'));
    _Internet net(WidgetTester tester) =>
        ProviderScope.containerOf(
              tester.element(find.byType(ChatBrowserButton)),
            ).read(internetStatusProvider.notifier)
            as _Internet;

    testWidgets('verde se funziona; quando cade si apre «Senza rete», poi '
        'resta il pallino rosso, e chi non vede lo sente', (tester) async {
      final said = <String>[];
      tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler(
        SystemChannels.accessibility,
        (message) async {
          if (message case {
            'type': 'announce',
            'data': {'message': final String text},
          }) {
            said.add(text);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler(SystemChannels.accessibility, null),
      );
      await tester.pumpWidget(
        host(
          ChatBrowserButton(supported: true, store: store),
          internet: InternetStatus.online,
        ),
      );
      expect(on, findsOneWidget);
      expect(
        findTooltip('Scegli un browser e aprilo\nInternet funziona'),
        findsOneWidget,
      );
      expect(find.text('Senza rete'), findsNothing);

      net(tester).now(InternetStatus.offline);
      await tester.pump();
      await tester.pump();
      expect(off, findsOneWidget);
      expect(find.text('Senza rete'), findsOneWidget);
      expect(said, ['Senza rete']);

      await tester.pump(InternetDropState.shownFor);
      await tester.pump();
      expect(find.text('Senza rete'), findsNothing);
      expect(off, findsOneWidget);
      expect(
        findTooltip('Scegli un browser e aprilo\nSenza rete'),
        findsOneWidget,
      );

      net(tester).now(InternetStatus.online);
      await tester.pumpAndSettle();
      expect(on, findsOneWidget);
      expect(said, ['Senza rete', 'Internet funziona']);
    });

    testWidgets('se torna mentre la scritta è aperta, si chiude subito', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(
          ChatBrowserButton(supported: true, store: store),
          internet: InternetStatus.online,
        ),
      );
      net(tester).now(InternetStatus.limited);
      await tester.pump();
      await tester.pump();
      expect(find.text('Senza rete'), findsOneWidget);
      net(tester).now(InternetStatus.online);
      await tester.pumpAndSettle();
      expect(find.text('Senza rete'), findsNothing);
    });

    testWidgets('aperta già senza rete: solo il pallino rosso', (tester) async {
      await tester.pumpWidget(
        host(ChatBrowserButton(supported: true, store: store)),
      );
      net(tester).now(InternetStatus.offline);
      await tester.pumpAndSettle();
      expect(off, findsOneWidget);
      expect(find.text('Senza rete'), findsNothing);
    });

    testWidgets('dove la chat non apre il browser (macOS, Windows) resta il '
        'globo col pallino, che non si preme', (tester) async {
      await tester.pumpWidget(
        host(
          const ChatBrowserButton(supported: false),
          internet: InternetStatus.connected,
        ),
      );
      expect(on, findsOneWidget);
      expect(findTooltip('Collegato alla rete'), findsOneWidget);
      expect(find.byKey(const ValueKey('chat.browser')), findsNothing);
      net(tester).now(InternetStatus.offline);
      await tester.pump();
      await tester.pump();
      expect(find.text('Senza rete'), findsOneWidget);
      await tester.pump(InternetDropState.shownFor);
    });
  });

  test('il sito di un indirizzo', () {
    expect(ChatBrowserButton.hostOf('https://www.a.test/x'), 'a.test');
    expect(ChatBrowserButton.hostOf('about:blank'), '');
  });

  testWidgets('fuori da Linux il menu non offre di importare i login', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        ChatBrowserButton(
          windows: AppWebviewWindows(
            create: (_) async => _Page(),
            arrange: (_) async => true,
          ),
          supported: true,
          canImportLogins: false,
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('chat.browser.menu')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chat.browser.choose')), findsOneWidget);
    expect(find.byKey(const ValueKey('chat.browser.logins')), findsNothing);
  });

  testWidgets('dal menu del globo si importano i login, e si dice quanti', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        ChatBrowserButton(
          windows: AppWebviewWindows(
            create: (_) async => _Page(),
            arrange: (_) async => true,
          ),
          supported: true,
          importLogins: (_) async =>
              const ChromeLoginsImport(imported: 12, failed: 0),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('chat.browser.menu')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chat.browser.close')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('chat.browser.logins')));
    await tester.pumpAndSettle();
    expect(find.text('Importati 12 cookie nella finestra.'), findsOneWidget);
  });

  testWidgets(
    'la scheda parte senza siti scelti e importa solo quelli spuntati',
    (tester) async {
      const profile = ChromeProfile(
        flavor: ChromeFlavor.chrome,
        directory: 'Default',
        name: 'Persona',
      );
      final channel = _Channel();
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      ChromeLoginsImport? result;
      await tester.pumpWidget(
        host(
          Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showRoomDialog<ChromeLoginsImport>(
                  context,
                  builder: (_) => ChromeLoginsDialog(
                    profiles: const [profile],
                    reader: _Reader(profile),
                    channel: channel,
                  ),
                );
              },
              child: const Text('apri'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('apri'));
      await tester.pumpAndSettle();
      expect(find.text('github.com'), findsOneWidget);
      expect(find.text('google.com'), findsOneWidget);
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('logins.site.github.com')),
            )
            .value,
        isFalse,
      );
      await tester.tap(find.byKey(const ValueKey('logins.site.github.com')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('logins.import')));
      await tester.pumpAndSettle();
      expect(channel.sites, {'github.com'});
      expect(result?.imported, 1);
    },
  );
}

class _Reader extends ChromeCookieReader {
  final ChromeProfile profile;
  const _Reader(this.profile);

  @override
  Future<ChromeCookieJar> read(ChromeProfile p) async => ChromeCookieJar(
    profile: profile,
    metaVersion: 24,
    rows: [
      for (final h in ['.github.com', '.google.com'])
        ChromeCookieRow(
          host: h,
          name: 'sid',
          path: '/',
          expires: 0,
          secure: true,
          httpOnly: true,
          sameSite: 1,
          encrypted: Uint8List(0),
        ),
    ],
  );
}

class _Channel extends BrowserLoginsChannel {
  Set<String>? sites;

  @override
  Future<ChromeLoginsImport> import(
    ChromeCookieJar jar,
    Set<String> sites, {
    DateTime? now,
  }) async {
    this.sites = sites;
    return ChromeLoginsImport(imported: sites.length, failed: 0);
  }
}
