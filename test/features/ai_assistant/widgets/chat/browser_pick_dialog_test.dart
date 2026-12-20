import 'package:brainiac_plus/core/browser/browser_choice.dart';
import 'package:brainiac_plus/core/browser/chrome_profiles.dart';
import 'package:brainiac_plus/features/ai_assistant/services/browser_choice_card.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/browser_pick_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<BrowserChoice?> openDialog(
    WidgetTester tester, {
    BrowserChoice? current,
    required Future<void> Function() act,
  }) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    BrowserChoice? result;
    var done = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showRoomDialogForTest(context, current);
                done = true;
              },
              child: const Text('apri'),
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

  testWidgets('mostra finestra, il tuo Chrome e Chrome di BrainiacPlus; un '
      'clic su una tessera risponde quella scelta', (tester) async {
    final result = await openDialog(
      tester,
      act: () async {
        expect(find.text('Quale browser apro?'), findsOneWidget);
        expect(find.text('FINESTRA DELL\'APP'), findsOneWidget);
        expect(find.text('IL TUO CHROME'), findsOneWidget);
        expect(find.text('CHROME DI BRAINIACPLUS'), findsOneWidget);
        await tester.tap(find.text('Nuovo profilo'));
      },
    );
    expect(result, kBrowserFallbackChoice);
  });

  testWidgets('Annulla risponde null', (tester) async {
    final result = await openDialog(
      tester,
      current: const AppWebviewChoice(),
      act: () => tester.tap(find.byKey(const ValueKey('browser.pick.cancel'))),
    );
    expect(result, isNull);
  });
}

Future<BrowserChoice?> showRoomDialogForTest(
  BuildContext context,
  BrowserChoice? current,
) => showBrowserPickDialog(
  context,
  current: current,
  inProject: true,
  profiles: const _Profiles([
    ChromeProfile(
      flavor: ChromeFlavor.chrome,
      directory: 'Default',
      name: 'Persona',
      email: 'persona@example.com',
    ),
  ]),
);

class _Profiles extends ChromeProfiles {
  final List<ChromeProfile> items;
  const _Profiles(this.items);

  @override
  List<ChromeProfile> list() => items;
}
