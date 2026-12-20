import 'package:brainiac_plus/core/l10n/app_language.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/features/settings/widgets/language_flag.dart';
import 'package:brainiac_plus/features/settings/widgets/language_section.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Un'app come quella vera: la locale viene da [appLanguageProvider].
class _App extends ConsumerWidget {
  const _App();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp(
      locale: ref.watch(appLanguageProvider).locale,
      supportedLocales: AppLanguage.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      localeListResolutionCallback: (system, _) => resolveSystemLocale(system),
      home: const Scaffold(
        body: SingleChildScrollView(child: LanguageSection()),
      ),
    );
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('follows an Italian system and lists every language by its own '
      'name', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('it', 'IT')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await tester.pumpWidget(const ProviderScope(child: _App()));
    await tester.pumpAndSettle();

    expect(find.text('LINGUA'), findsOneWidget);
    for (final name in [
      'Italiano',
      'English',
      'Español',
      'Português (Brasil)',
      '中文（简体）',
      'Lingua del sistema',
    ]) {
      expect(find.text(name), findsOneWidget, reason: name);
    }
    // Il marchio in testa e una bandiera per riga (più la fila piccola
    // del marchio): ogni lingua si riconosce anche senza leggerla.
    expect(find.text('BrainiacPlus parla la tua lingua'), findsOneWidget);
    expect(
      find.text('5 lingue · cambia subito, senza riavviare'),
      findsOneWidget,
    );
    expect(find.text('Inglese'), findsOneWidget);
    expect(find.byType(LanguageFlag), findsNWidgets(6 + 5));
  });

  testWidgets('with nothing chosen, an English system gets English', (
    tester,
  ) async {
    tester.platformDispatcher.localesTestValue = const [Locale('en', 'US')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await tester.pumpWidget(const ProviderScope(child: _App()));
    await tester.pumpAndSettle();
    expect(find.text('LANGUAGE'), findsOneWidget);
  });

  testWidgets('choosing a language switches the interface at once', (
    tester,
  ) async {
    await tester.pumpWidget(const ProviderScope(child: _App()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(find.text('LANGUAGE'), findsOneWidget);
    expect(find.text('System language'), findsOneWidget);

    await tester.tap(find.text('中文（简体）'));
    await tester.pumpAndSettle();
    expect(find.text('语言'), findsOneWidget);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(kAppLanguagePrefKey), 'zh');
  });

  testWidgets('without AppLocalizations in the tree it speaks Italian', (
    tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: Scaffold(body: LanguageSection())),
      ),
    );
    expect(find.text('LINGUA'), findsOneWidget);
  });
}
