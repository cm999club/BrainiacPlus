import 'package:brainiac_plus/core/theme/accessibility_prefs.dart';
import 'package:brainiac_plus/core/theme/text_size.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('applyAccessibilityPrefs', () {
    test('both off leaves the system as it is', () {
      const media = MediaQueryData(disableAnimations: true);
      expect(
        applyAccessibilityPrefs(media, const AccessibilityPrefs()),
        same(media),
      );
    });

    test('turns on, never off', () {
      const prefs = AccessibilityPrefs(reduceMotion: true, boldText: true);
      final on = applyAccessibilityPrefs(const MediaQueryData(), prefs);
      expect(on.disableAnimations, isTrue);
      expect(on.boldText, isTrue);

      // The system's own choice stays when the app's is off.
      final kept = applyAccessibilityPrefs(
        const MediaQueryData(disableAnimations: true),
        const AccessibilityPrefs(boldText: true),
      );
      expect(kept.disableAnimations, isTrue);
    });
  });

  test('the notifier loads the saved choices and saves new ones', () async {
    SharedPreferences.setMockInitialValues({kReduceMotionPrefKey: true});
    final n = AccessibilityPrefsNotifier();
    await Future<void>.delayed(Duration.zero);
    expect(n.state, const AccessibilityPrefs(reduceMotion: true));

    await n.setBoldText(true);
    await n.setReduceMotion(false);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(kBoldTextPrefKey), isTrue);
    expect(prefs.getBool(kReduceMotionPrefKey), isFalse);
    expect(n.state, const AccessibilityPrefs(boldText: true));
    n.dispose();
  });

  testWidgets('AppTextScale carries the choices to the whole app', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      kReduceMotionPrefKey: true,
      kBoldTextPrefKey: true,
    });
    late MediaQueryData seen;
    await tester.pumpWidget(
      ProviderScope(
        child: MediaQuery(
          data: const MediaQueryData(),
          child: AppTextScale(
            child: Builder(
              builder: (context) {
                seen = MediaQuery.of(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(seen.disableAnimations, isTrue);
    expect(seen.boldText, isTrue);
  });
}
