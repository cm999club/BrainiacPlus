import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/features/dashboard/machine/machine_format.dart';
import 'package:brainiac_plus/features/dashboard/machine/machine_part.dart';
import 'package:brainiac_plus/features/dashboard/widgets/machine/machine_l10n.dart';
import 'package:brainiac_plus/features/dashboard/widgets/machine/machine_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final en = lookupAppLocalizations(const Locale('en'));

  test('in Italian the words are those of the pure-Dart bands', () {
    for (final p in [0.0, 49.9, 50.0, 84.9, 85.0, 100.0]) {
      expect(loadWordIn(italianL10n, p), loadWord(p));
    }
    for (final p in [0.0, 69.9, 70.0, 89.9, 90.0, 100.0]) {
      expect(fillWordIn(italianL10n, p), fillWord(p));
    }
  });

  test('the bands stay the same in another language', () {
    expect(loadWordIn(en, 10), 'calm');
    expect(loadWordIn(en, 50), 'busy');
    expect(loadWordIn(en, 85), 'at the limit');
    expect(fillWordIn(en, 70), 'filling up');
    expect(fillWordIn(en, 90), 'almost full');
    expect(threadsIn(en, 160), '1,6 threads');
  });

  testWidgets('a part is named in the language of the app', (tester) async {
    late String title;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        home: Builder(
          builder: (context) {
            title = MachinePart.gpu.titleIn(context);
            return const Scaffold(body: MachineLiveBadge(lastUpdate: null));
          },
        ),
      ),
    );
    expect(title, 'Graphics card');
    expect(find.text('waiting'), findsOneWidget);
  });

  testWidgets('without delegates it stays Italian', (tester) async {
    late String title;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            title = MachinePart.disk.titleIn(context);
            return const SizedBox();
          },
        ),
      ),
    );
    expect(title, MachinePart.disk.title);
  });
}
