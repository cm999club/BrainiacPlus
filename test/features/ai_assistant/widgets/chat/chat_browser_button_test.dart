import 'dart:io';

import 'package:brainiac_plus/core/browser/browser_choice.dart';
import 'package:brainiac_plus/core/browser/chrome_profiles.dart';
import 'package:brainiac_plus/core/browser/dedicated_chrome.dart';
import 'package:brainiac_plus/core/browser/everyday_link.dart';
import 'package:brainiac_plus/core/network/internet_status.dart';
import 'package:brainiac_plus/core/providers/chrome_link_provider.dart';
import 'package:brainiac_plus/core/widgets/internet_globe.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/interaction_broker_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_browser_button.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../support/find_tooltip.dart';

/// La rete che il test decide.
class _Internet extends InternetStatusNotifier {
  _Internet(this.first);
  final InternetStatus first;

  @override
  InternetStatus build() => first;

  void now(InternetStatus status) => state = status;
}

class _Profiles extends ChromeProfiles {
  const _Profiles();

  @override
  List<ChromeProfile> list() => const [
    ChromeProfile(
      flavor: ChromeFlavor.chrome,
      directory: 'Default',
      name: 'Mario',
      email: 'mario@example.com',
    ),
    ChromeProfile(
      flavor: ChromeFlavor.chrome,
      directory: 'Profile 1',
      name: 'Studio',
      email: 'studio@example.com',
    ),
  ];
}

class _Link extends EverydayLink {
  const _Link();

  @override
  Future<ChromeLinkState> state(ChromeFlavor flavor) async =>
      ChromeLinkState.ready;
}

const _mario = EverydayChrome(
  flavor: ChromeFlavor.chrome,
  directory: 'Default',
);
const _studio = EverydayChrome(
  flavor: ChromeFlavor.chrome,
  directory: 'Profile 1',
);

void main() {
  Widget host(Widget child, {InternetStatus internet = .unknown}) =>
      ProviderScope(
        overrides: [
          internetStatusProvider.overrideWith(() => _Internet(internet)),
          everydayLinkProvider.overrideWithValue(const _Link()),
        ],
        child: MaterialApp(
          home: Scaffold(body: Center(child: child)),
        ),
      );

  late Directory home;
  late BrowserChoiceStore store;
  final opened = <EverydayChrome>[];
  setUp(() {
    home = Directory.systemTemp.createTempSync('browser_button');
    store = BrowserChoiceStore(home: home.path);
    opened.clear();
  });
  tearDown(() => home.deleteSync(recursive: true));

  ChatBrowserButton button({
    Future<EverydayChrome?> Function(BuildContext, BrowserChoice?)? pick,
    Future<void> Function(EverydayChrome)? open,
  }) => ChatBrowserButton(
    supported: true,
    store: store,
    projectPath: '/progetti/demo',
    profiles: const _Profiles(),
    pick: pick,
    open: open ?? (choice) async => opened.add(choice),
  );

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
  }

  testWidgets('dove non si apre un browser non disegna niente', (tester) async {
    await tester.pumpWidget(host(const ChatBrowserButton(supported: false)));
    expect(find.byKey(const ValueKey('chat.browser')), findsNothing);
  });

  testWidgets('un clic chiede il profilo, lo salva e lo apre; il clic dopo '
      'chiede ancora, con quello segnato', (tester) async {
    final seen = <BrowserChoice?>[];
    await tester.pumpWidget(
      host(
        button(
          pick: (_, current) async {
            seen.add(current);
            return _studio;
          },
        ),
      ),
    );
    await tap(tester, 'chat.browser');
    await tap(tester, 'chat.browser');
    expect(seen, [null, _studio]);
    expect(opened, [_studio, _studio]);
    expect(store.read('/progetti/demo'), _studio);
  });

  testWidgets('il dialogo vero: la tessera apre quel profilo', (tester) async {
    await tester.pumpWidget(host(button()));
    await tap(tester, 'chat.browser');
    expect(find.text('Quale Chrome apro?'), findsOneWidget);
    await tester.tap(find.text('Studio'));
    await tester.pumpAndSettle();
    expect(opened, [_studio]);
  });

  testWidgets('rinunciare non apre niente e non salva', (tester) async {
    await tester.pumpWidget(host(button(pick: (_, _) async => null)));
    await tap(tester, 'chat.browser');
    expect(opened, isEmpty);
    expect(store.read('/progetti/demo'), isNull);
  });

  testWidgets('se Chrome non si apre lo dice', (tester) async {
    await tester.pumpWidget(
      host(
        button(
          pick: (_, _) async => _mario,
          open: (_) async => throw const DedicatedChromeException(
            'Chrome non è installato su questo computer.',
          ),
        ),
      ),
    );
    await tap(tester, 'chat.browser');
    expect(
      find.text(
        'Chrome non si è aperto: Chrome non è installato su questo computer.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('dal menu: apre l\'ultimo profilo senza chiedere, poi dimentica '
      'la scelta', (tester) async {
    store.write('/progetti/demo', _mario);
    await tester.pumpWidget(host(button(pick: (_, _) => fail('non chiede'))));
    await tap(tester, 'chat.browser.menu');
    expect(find.text('Apri Mario'), findsOneWidget);
    expect(find.text('mario@example.com'), findsOneWidget);
    await tap(tester, 'chat.browser.open');
    expect(opened, [_mario]);

    await tap(tester, 'chat.browser.menu');
    await tap(tester, 'chat.browser.forget');
    expect(store.read('/progetti/demo'), isNull);
    await tap(tester, 'chat.browser.menu');
    expect(find.byKey(const ValueKey('chat.browser.open')), findsNothing);
    expect(find.byKey(const ValueKey('chat.browser.forget')), findsNothing);
  });

  testWidgets('una scelta di BrainiacPlus salvata prima non si offre', (
    tester,
  ) async {
    store.write('/progetti/demo', const AppWebviewChoice());
    await tester.pumpWidget(host(button()));
    await tap(tester, 'chat.browser.menu');
    expect(find.byKey(const ValueKey('chat.browser.open')), findsNothing);
    expect(find.byKey(const ValueKey('chat.browser.choose')), findsOneWidget);
  });

  testWidgets('dal menu si apre la guida per collegare l\'agente', (
    tester,
  ) async {
    await tester.pumpWidget(host(button()));
    await tap(tester, 'chat.browser.menu');
    await tap(tester, 'chat.browser.link');
    expect(find.text('Collega il tuo Chrome'), findsOneWidget);
    expect(find.byKey(const ValueKey('chrome.link.done')), findsOneWidget);
  });

  testWidgets('mentre Chrome aspetta il permesso il globo lo dice', (
    tester,
  ) async {
    await tester.pumpWidget(host(button()));
    expect(find.text('Premi «Consenti» in Chrome'), findsNothing);
    ProviderScope.containerOf(
      tester.element(find.byType(ChatBrowserButton)),
    ).read(chromePermissionProvider.notifier).state = true;
    await tester.pump();
    expect(find.text('Premi «Consenti» in Chrome'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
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
        findTooltip('Apri il tuo Chrome\nInternet funziona'),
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
      expect(findTooltip('Apri il tuo Chrome\nSenza rete'), findsOneWidget);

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

    testWidgets('dove la chat non apre il browser resta il '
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
}
