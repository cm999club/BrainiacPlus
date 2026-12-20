import 'dart:io';

import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/theme/text_size.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('AppTextSize', () {
    test('the default is Large, bigger than 1:1', () {
      expect(kDefaultAppTextSize, AppTextSize.large);
      expect(kDefaultAppTextSize.factor, greaterThan(1.0));
    });

    test('sizes grow in order', () {
      final factors = AppTextSize.values.map((s) => s.factor).toList();
      expect(factors, orderedEquals([...factors]..sort()));
      expect(AppTextSize.normal.factor, 1.0);
    });

    test('an unknown stored value falls back to the default', () {
      expect(AppTextSize.fromStorage('huge'), kDefaultAppTextSize);
      expect(AppTextSize.fromStorage(null), kDefaultAppTextSize);
      expect(AppTextSize.fromStorage('larger'), AppTextSize.larger);
    });
  });

  group('composeTextScaler', () {
    test('multiplies the system scale', () {
      final s = composeTextScaler(
        const TextScaler.linear(1.2),
        AppTextSize.larger,
      );
      expect(s.scale(10), closeTo(10 * 1.2 * 1.3, 1e-9));
    });

    test('Normal leaves the system scale as it is', () {
      const system = TextScaler.linear(1.1);
      expect(composeTextScaler(system, AppTextSize.normal), same(system));
    });
  });

  group('AppTextSizeNotifier', () {
    test('loads the saved size and saves a new choice', () async {
      SharedPreferences.setMockInitialValues({kAppTextSizePrefKey: 'normal'});
      final n = AppTextSizeNotifier();
      await Future<void>.delayed(Duration.zero);
      expect(n.state, AppTextSize.normal);

      await n.select(AppTextSize.largest);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(kAppTextSizePrefKey), 'largest');
      n.dispose();
    });
  });

  testWidgets('AppTextScale puts the chosen size under its child', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({kAppTextSizePrefKey: 'larger'});
    late TextScaler seen;
    await tester.pumpWidget(
      ProviderScope(
        child: MediaQuery(
          data: const MediaQueryData(),
          child: AppTextScale(
            child: Builder(
              builder: (context) {
                seen = MediaQuery.textScalerOf(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(seen.scale(10), closeTo(13, 1e-9));
  });

  test('the theme uses the bundled Inter font', () {
    expect(AppTheme.fontFamily, 'Inter');
    expect(AppTheme.darkTheme.textTheme.bodyMedium?.fontFamily, 'Inter');
    expect(AppTheme.lightTheme.textTheme.bodyMedium?.fontFamily, 'Inter');
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('family: Inter'));
    for (final f in [
      'Inter-Regular.ttf',
      'Inter-Medium.ttf',
      'Inter-SemiBold.ttf',
      'Inter-Bold.ttf',
      'OFL.txt',
    ]) {
      expect(File('assets/fonts/inter/$f').existsSync(), isTrue, reason: f);
    }
  });

  test('main.dart wires the text size into the MaterialApp builder', () {
    final source = File('lib/main.dart').readAsStringSync();
    expect(source, contains('AppTextScale(child: child)'));
  });
}
