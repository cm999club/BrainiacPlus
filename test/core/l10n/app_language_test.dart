import 'dart:ui' show Locale;

import 'package:brainiac_plus/core/l10n/app_language.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('resolveSystemLocale', () {
    test('picks the first system language the app speaks', () {
      expect(
        resolveSystemLocale(const [Locale('de'), Locale('es', 'MX')]),
        const Locale('es'),
      );
    });

    test('pt_PT and pt_BR both land on Brazilian Portuguese', () {
      expect(
        resolveSystemLocale(const [Locale('pt', 'PT')]),
        const Locale('pt'),
      );
      expect(
        resolveSystemLocale(const [Locale('pt', 'BR')]),
        const Locale('pt'),
      );
    });

    test('Chinese of any region lands on zh', () {
      expect(
        resolveSystemLocale(const [Locale('zh', 'TW')]),
        const Locale('zh'),
      );
    });

    test('a language the app does not speak falls back to English', () {
      expect(
        resolveSystemLocale(const [Locale('de', 'DE')]),
        const Locale('en'),
      );
      expect(resolveSystemLocale(null), const Locale('en'));
    });
  });

  test('supported locales: Italian first, then en es pt zh', () {
    expect(AppLanguage.supportedLocales, const [
      Locale('it'),
      Locale('en'),
      Locale('es'),
      Locale('pt'),
      Locale('zh'),
    ]);
  });

  test(
    'the system language is the default now that every screen is extracted',
    () {
      expect(kDefaultAppLanguage, AppLanguage.system);
      expect(AppLanguage.fromCode(null), AppLanguage.system);
      expect(AppLanguage.fromCode('xx'), AppLanguage.system);
      expect(AppLanguage.fromCode('system'), AppLanguage.system);
    },
  );

  group('AppLanguageNotifier', () {
    test('loads the saved language', () async {
      SharedPreferences.setMockInitialValues({kAppLanguagePrefKey: 'zh'});
      final notifier = AppLanguageNotifier();
      await pumpEventQueue();
      expect(notifier.state, AppLanguage.zh);
    });

    test('saves a choice, system included', () async {
      SharedPreferences.setMockInitialValues({});
      final notifier = AppLanguageNotifier();
      await notifier.select(AppLanguage.system);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(kAppLanguagePrefKey), 'system');
      expect(notifier.state.locale, isNull);
    });

    test('a choice made while loading wins over the saved value', () async {
      SharedPreferences.setMockInitialValues({kAppLanguagePrefKey: 'en'});
      final notifier = AppLanguageNotifier();
      await notifier.select(AppLanguage.es);
      await pumpEventQueue();
      expect(notifier.state, AppLanguage.es);
    });
  });
}
