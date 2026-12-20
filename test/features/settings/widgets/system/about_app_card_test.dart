import 'package:brainiac_plus/core/config/app_version.dart';
import 'package:brainiac_plus/features/settings/widgets/system/about_app_card.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  group('shortOsVersion', () {
    test('drops the kernel build line and the repeated OS name', () {
      expect(
        shortOsVersion(
          'linux',
          'Linux 6.18.44-fc-v1157 #1 SMP PREEMPT_DYNAMIC',
        ),
        'Linux 6.18.44-fc-v1157',
      );
    });

    test('keeps a version that does not repeat the name', () {
      expect(shortOsVersion('android', '15 (AP3A.241105)'), 'Android 15');
    });

    test('an empty version leaves only the name', () {
      expect(shortOsVersion('linux', '  '), 'Linux');
    });
  });

  test('shortDartVersion keeps the number only', () {
    expect(
      shortDartVersion('3.14.0 (stable) (Wed Nov 4 2026) on "linux_x64"'),
      '3.14.0',
    );
  });

  test('the clipboard text has no paths or machine names', () {
    final text = aboutClipboardText(os: 'Linux 6.18', dart: '3.14.0');
    expect(
      text,
      'BrainiacPlus $kAppVersion ($kAppBuildNumber) · Linux 6.18 · Dart 3.14.0',
    );
  });

  testWidgets('shows version, build, system and runtime', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      _host(const AboutAppCard(os: 'Linux 6.18', dart: '3.14.0')),
    );

    expect(find.text('v$kAppVersion · beta'), findsOneWidget);
    expect(find.text(kAppVersion), findsOneWidget);
    expect(find.text(kAppBuildNumber), findsOneWidget);
    expect(find.text('Linux 6.18'), findsOneWidget);
    expect(find.text('Flutter · Dart 3.14.0'), findsOneWidget);
    expect(find.text('5'), findsOneWidget);
  });

  testWidgets('the links open the site pages', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final opened = <Uri>[];
    await tester.pumpWidget(
      _host(
        AboutAppCard(
          os: 'Linux',
          dart: '3.14.0',
          openLink: (uri) async {
            opened.add(uri);
            return true;
          },
        ),
      ),
    );

    for (final id in ['site', 'privacy', 'terms']) {
      await tester.tap(find.byKey(ValueKey('settings.about.$id')));
    }
    expect(opened.map((u) => u.toString()), [
      'https://cm999club.vercel.app',
      'https://cm999club.vercel.app/privacy',
      'https://cm999club.vercel.app/terms',
    ]);
  });

  testWidgets('copy puts the details on the clipboard', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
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
    await tester.pumpWidget(
      _host(const AboutAppCard(os: 'Linux 6.18', dart: '3.14.0')),
    );

    await tester.tap(find.byKey(const ValueKey('settings.about.copy')));
    await tester.pump();
    expect(copied, aboutClipboardText(os: 'Linux 6.18', dart: '3.14.0'));
    expect(find.text('Dettagli copiati negli appunti.'), findsOneWidget);
  });

  testWidgets('licenses open the license page', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(_host(const AboutAppCard(os: 'L', dart: '3')));
    await tester.tap(find.byKey(const ValueKey('settings.about.licenses')));
    await tester.pumpAndSettle();
    expect(find.byType(LicensePage), findsOneWidget);
  });
}
