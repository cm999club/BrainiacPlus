import 'package:brainiac_plus/core/browser/browser_choice.dart';
import 'package:brainiac_plus/core/browser/chrome_profiles.dart';
import 'package:brainiac_plus/core/browser/everyday_link.dart';
import 'package:brainiac_plus/core/providers/chrome_link_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/browser_pick_dialog.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Profiles extends ChromeProfiles {
  final List<ChromeProfile> items;
  const _Profiles(this.items);

  @override
  List<ChromeProfile> list() => items;
}

class _Link extends EverydayLink {
  final ChromeLinkState now;
  final Set<ChromeFlavor> here;
  final List<EverydayChrome> opened;
  const _Link(this.now, this.here, this.opened);

  @override
  Future<ChromeLinkState> state(ChromeFlavor flavor) async => now;

  @override
  Set<ChromeFlavor> installed() => here;

  @override
  Future<void> open(EverydayChrome choice) async => opened.add(choice);
}

ChromeProfile _person(int i) => ChromeProfile(
  flavor: ChromeFlavor.chrome,
  directory: 'Profile $i',
  name: 'Persona $i',
  email: 'persona$i@example.com',
);

void main() {
  final opened = <EverydayChrome>[];
  setUp(opened.clear);

  Future<EverydayChrome?> openDialog(
    WidgetTester tester, {
    BrowserChoice? current,
    int people = 3,
    ChromeLinkState link = ChromeLinkState.ready,
    Set<ChromeFlavor> here = const {},
    Size size = const Size(1200, 1000),
    required Future<void> Function() act,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    EverydayChrome? result;
    var done = false;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          everydayLinkProvider.overrideWithValue(_Link(link, here, opened)),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showBrowserPickDialog(
                    context,
                    current: current,
                    inProject: true,
                    profiles: _Profiles([
                      for (var i = 1; i <= people; i++) _person(i),
                    ]),
                  );
                  done = true;
                },
                child: const Text('apri'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('apri'));
    await tester.pumpAndSettle();
    await act();
    await tester.pumpAndSettle();
    expect(done, isTrue);
    return result;
  }

  Future<void> cancel(WidgetTester tester) =>
      tester.tap(find.byKey(const ValueKey('browser.pick.cancel')));

  EverydayChrome choice(int i) =>
      EverydayChrome(flavor: ChromeFlavor.chrome, directory: 'Profile $i');

  testWidgets('solo i profili di Chrome; un clic risponde quello', (
    tester,
  ) async {
    final result = await openDialog(
      tester,
      act: () async {
        expect(find.text('Quale Chrome apro?'), findsOneWidget);
        expect(find.text('IL TUO CHROME'), findsOneWidget);
        expect(find.text('persona3@example.com'), findsOneWidget);
        expect(find.textContaining('BRAINIACPLUS'), findsNothing);
        expect(find.text('Nuovo profilo'), findsNothing);
        await tester.tap(find.text('Persona 2'));
      },
    );
    expect(result, choice(2));
  });

  testWidgets('i tasti 1-9 scelgono, come dice il numero sulla tessera', (
    tester,
  ) async {
    final result = await openDialog(
      tester,
      act: () => tester.sendKeyEvent(LogicalKeyboardKey.digit3),
    );
    expect(result, choice(3));
  });

  testWidgets('Annulla ed Esc rispondono null', (tester) async {
    expect(await openDialog(tester, act: () => cancel(tester)), isNull);
    expect(
      await openDialog(
        tester,
        act: () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
      ),
      isNull,
    );
  });

  testWidgets('una scelta di prima che non c\'è più non dà errore', (
    tester,
  ) async {
    await openDialog(
      tester,
      current: const AppWebviewChoice(),
      act: () => cancel(tester),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('un profilo solo, e tanti in una finestra piccola', (
    tester,
  ) async {
    expect(
      await openDialog(
        tester,
        people: 1,
        act: () => tester.tap(find.text('Persona 1')),
      ),
      choice(1),
    );
    await openDialog(
      tester,
      people: 12,
      size: const Size(800, 600),
      act: () => cancel(tester),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('da collegare: «Collega» apre la guida, che copia l\'indirizzo '
      'e apre Chrome in quel profilo', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await openDialog(
      tester,
      current: choice(2),
      link: ChromeLinkState.off,
      act: () async {
        await tester.tap(find.byKey(const ValueKey('chrome.link.start')));
        // L'attesa gira: niente pumpAndSettle.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.byKey(const ValueKey('chrome.link.copy')));
        await tester.pump();
        expect(copied, 'chrome://inspect/#remote-debugging');
        expect(opened, [choice(2)]);
        await tester.tap(find.byKey(const ValueKey('chrome.link.close')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await cancel(tester);
      },
    );
  });

  testWidgets('Chrome installato e mai aperto: si apre lo stesso', (
    tester,
  ) async {
    final result = await openDialog(
      tester,
      people: 0,
      here: const {ChromeFlavor.chrome},
      act: () => tester.tap(find.text('Google Chrome')),
    );
    expect(
      result,
      const EverydayChrome(flavor: ChromeFlavor.chrome, directory: 'Default'),
    );
  });

  testWidgets('senza Chrome dice come averlo', (tester) async {
    await openDialog(
      tester,
      people: 0,
      link: ChromeLinkState.missing,
      act: () async {
        expect(find.byKey(const ValueKey('browser.pick.none')), findsOneWidget);
        expect(find.text('Scarica Chrome'), findsOneWidget);
        await cancel(tester);
      },
    );
  });
}
