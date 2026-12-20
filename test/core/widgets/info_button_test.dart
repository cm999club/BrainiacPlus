import 'package:brainiac_plus/core/services/service_logo.dart';
import 'package:brainiac_plus/core/widgets/info_button.dart';
import 'package:brainiac_plus/core/widgets/service_mark.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('the (i) opens its sections, logos and links, and closes', (
    tester,
  ) async {
    final opened = <Uri>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InfoButton(
            title: 'Titolo',
            logos: const [ServiceLogo.git],
            sections: const [
              InfoSection(heading: 'Prima', body: 'Corpo uno'),
              InfoSection(body: 'Corpo due'),
            ],
            links: [
              InfoLink(label: 'Leggi', url: Uri.parse('https://git-scm.com')),
            ],
            openUrl: (u) async {
              opened.add(u);
              return true;
            },
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('info.dialog')), findsNothing);
    await tester.tap(find.byType(InfoButton));
    await tester.pumpAndSettle();

    expect(find.text('Titolo'), findsOneWidget);
    expect(find.text('Prima'), findsOneWidget);
    expect(find.text('Corpo uno'), findsOneWidget);
    expect(find.text('Corpo due'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w is ServiceMark && w.logos.contains(ServiceLogo.git),
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Leggi'));
    expect(opened, [Uri.parse('https://git-scm.com')]);

    await tester.tap(find.byKey(const ValueKey('info.close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('info.dialog')), findsNothing);
  });
}
