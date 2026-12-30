import 'dart:convert';

import 'package:brainiac_plus/core/browser/chrome_profiles.dart';
import 'package:brainiac_plus/core/browser/everyday_link.dart';
import 'package:brainiac_plus/core/providers/chrome_link_provider.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/browser_section.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Link extends EverydayLink {
  final ChromeLinkState now;
  const _Link(this.now);

  @override
  Future<ChromeLinkState> state(ChromeFlavor flavor) async => now;
}

const _switchKey = Key('browser.allowScripts');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    ChromeLinkState link = ChromeLinkState.ready,
    bool reserve = false,
  }) async {
    final container = ProviderContainer(
      overrides: [everydayLinkProvider.overrideWithValue(_Link(link))],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: BrowserSection())),
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (reserve) {
      final row = find.byKey(const Key('browser.reserve'));
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pumpAndSettle();
    }
    return container;
  }

  /// Il file salvato, come lo rilegge il prossimo avvio.
  Future<Map<String, dynamic>> stored(WidgetTester tester) async {
    final raw = await tester.runAsync(() async {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString('extended_app_settings');
    });
    return jsonDecode(raw!) as Map<String, dynamic>;
  }

  bool switchIsOn(WidgetTester t) => t
      .widget<Switch>(
        find.descendant(
          of: find.byKey(_switchKey),
          matching: find.byType(Switch),
        ),
      )
      .value;

  testWidgets('Playwright is the default, and the scripts switch is hidden', (
    tester,
  ) async {
    final container = await pump(tester);

    expect(
      container.read(extendedSettingsProvider).browserBackend,
      'playwright',
    );
    expect(find.text('Playwright'), findsOneWidget);
    expect(find.text('Chrome DevTools'), findsOneWidget);
    expect(find.byKey(_switchKey), findsNothing);
  });

  testWidgets('choosing Chrome DevTools saves it, and shows the scripts '
      'switch off by default', (tester) async {
    final container = await pump(tester);

    await tester.tap(find.text('Chrome DevTools'));
    await tester.pumpAndSettle();

    expect(
      container.read(extendedSettingsProvider).browserBackend,
      'chromeDevtools',
    );
    expect((await stored(tester))['browserBackend'], 'chromeDevtools');
    expect(find.byKey(_switchKey), findsOneWidget);
    expect(switchIsOn(tester), isFalse);
    expect(find.textContaining('Acceso: le pagine'), findsNothing);
  });

  testWidgets(
    'the scripts switch saves, and its warning shows while it is on',
    (tester) async {
      final container = await pump(tester);
      await tester.tap(find.text('Chrome DevTools'));
      await tester.pumpAndSettle();

      await tester.tap(
        find.descendant(
          of: find.byKey(_switchKey),
          matching: find.byType(Switch),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        container.read(extendedSettingsProvider).browserAllowScripts,
        isTrue,
      );
      expect((await stored(tester))['browserAllowScripts'], isTrue);
      expect(find.textContaining('Acceso: le pagine'), findsOneWidget);
    },
  );

  testWidgets('the choice persists: a new start reads Chrome DevTools back', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.text('Chrome DevTools'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byKey(_switchKey),
        matching: find.byType(Switch),
      ),
    );
    await tester.pumpAndSettle();

    // Un avvio nuovo: il controller rilegge il file salvato.
    final again = ProviderContainer();
    addTearDown(again.dispose);
    again.read(extendedSettingsProvider);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();

    final s = again.read(extendedSettingsProvider);
    expect(s.browserBackend, 'chromeDevtools');
    expect(s.browserAllowScripts, isTrue);
  });

  testWidgets('dice se l\'agente può usare il Chrome della persona, con '
      '«Collega» se manca', (tester) async {
    await pump(tester);
    expect(
      find.byKey(const ValueKey('chrome.link.state.ready')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('chrome.link.start')), findsNothing);
  });

  testWidgets('da collegare: «Collega» apre la guida', (tester) async {
    await pump(tester, link: ChromeLinkState.off);
    await tester.tap(find.byKey(const ValueKey('chrome.link.start')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Collega il tuo Chrome'), findsOneWidget);
    expect(find.text('chrome://inspect/#remote-debugging'), findsOneWidget);
  });

  testWidgets('il Chrome di riserva è chiuso finché non si apre', (
    tester,
  ) async {
    await pump(tester);
    expect(find.byKey(const Key('browser.exe.path')), findsNothing);
    await tester.tap(find.byKey(const Key('browser.reserve')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('browser.exe.path')), findsOneWidget);
  });

  group('Chrome di riserva', () {
    Future<void> enter(WidgetTester tester, Key key, String text) async {
      final field = find.byKey(key);
      await tester.ensureVisible(field);
      await tester.pumpAndSettle();
      await tester.enterText(field, text);
      await tester.pumpAndSettle();
    }

    testWidgets('un percorso che non esiste: errore e niente salvato', (
      tester,
    ) async {
      final container = await pump(tester, reserve: true);
      await enter(tester, const Key('browser.exe.path'), '/non/esiste/chrome');

      expect(find.textContaining('Il file non esiste'), findsOneWidget);
      expect(
        container.read(extendedSettingsProvider).browserExecutablePath,
        '',
        reason: 'un percorso sbagliato non si salva',
      );
    });

    testWidgets('un programma eseguibile si salva', (tester) async {
      final container = await pump(tester, reserve: true);
      await enter(tester, const Key('browser.exe.path'), '/bin/sh');

      expect(find.textContaining('Il file non'), findsNothing);
      expect(
        container.read(extendedSettingsProvider).browserExecutablePath,
        '/bin/sh',
      );
      expect((await stored(tester))['browserExecutablePath'], '/bin/sh');
    });

    testWidgets('Rileva dice il binario trovato o che non c\'è', (
      tester,
    ) async {
      await pump(tester, reserve: true);
      final button = find.byKey(const Key('browser.exe.detect'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();

      final answer = find.byWidgetPredicate(
        (w) =>
            w is Text &&
            ((w.data ?? '').startsWith('Trovato: ') ||
                (w.data ?? '').startsWith('Nessun Chrome')),
      );
      expect(answer, findsOneWidget);
    });

    testWidgets(
      'il profilo: un nome sbagliato dà errore, uno valido si salva',
      (tester) async {
        final container = await pump(tester, reserve: true);
        await enter(tester, const Key('browser.profile'), 'Mario Rossi!');
        expect(find.textContaining('Usa solo minuscole'), findsOneWidget);
        expect(
          container.read(extendedSettingsProvider).browserProfileName,
          'profilo',
        );

        await enter(tester, const Key('browser.profile'), 'mario-gmail-com');
        expect(find.textContaining('Usa solo minuscole'), findsNothing);
        expect(
          container.read(extendedSettingsProvider).browserProfileName,
          'mario-gmail-com',
        );
      },
    );

    testWidgets('senza finestra e telemetria: gli switch salvano', (
      tester,
    ) async {
      final container = await pump(tester, reserve: true);
      final headless = find.descendant(
        of: find.byKey(const Key('browser.headless')),
        matching: find.byType(Switch),
      );
      await tester.ensureVisible(headless);
      await tester.tap(headless);
      await tester.pumpAndSettle();
      expect(container.read(extendedSettingsProvider).browserHeadless, isTrue);
      expect((await stored(tester))['browserHeadless'], isTrue);

      final telemetry = find.descendant(
        of: find.byKey(const Key('browser.telemetry')),
        matching: find.byType(Switch),
      );
      await tester.ensureVisible(telemetry);
      await tester.tap(telemetry);
      await tester.pumpAndSettle();
      expect(
        container.read(extendedSettingsProvider).browserTelemetryOff,
        isFalse,
      );
      expect((await stored(tester))['browserTelemetryOff'], isFalse);
    });
  });
}
