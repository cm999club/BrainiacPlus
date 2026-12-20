import 'dart:io';

import 'package:brainiac_plus/core/seo/io/seo_machine.dart';
import 'package:brainiac_plus/core/seo/seo_catalog.dart';
import 'package:brainiac_plus/core/seo/seo_local.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/connections/seo/seo_providers.dart';
import 'package:brainiac_plus/features/connections/seo/seo_section.dart';
import 'package:brainiac_plus/features/connections/seo/seo_web_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Runner implements ProcessRunner {
  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    if (args.contains('ps')) return const ProcessRunResult.ok('');
    if (executable == '/bin/chmod') return const ProcessRunResult.ok('');
    return ProcessRunResult(
      exitCode: 2,
      stdout: File(
        'test/core/seo/fixtures/lychee_0_24_2.json',
      ).readAsStringSync(),
      stderr: '',
    );
  }
}

void main() {
  late Directory home;
  setUp(() => home = Directory.systemTemp.createTempSync('seo-ui-'));
  tearDown(() => home.deleteSync(recursive: true));

  Future<void> pump(WidgetTester tester) async {
    final machine = SeoMachine(
      home: home.path,
      runner: _Runner(),
      pathEnv: '',
      exists: (f) =>
          f == SeoPaths(home.path).lychee ||
          f == '/usr/bin/docker' ||
          File(f).existsSync(),
    );
    tester.view.physicalSize = const Size(1000, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [seoMachineProvider.overrideWithValue(machine)],
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: SeoSection())),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('one card per tool, in two groups', (tester) async {
    await pump(tester);
    for (final t in kSeoTools) {
      expect(find.byKey(ValueKey('seo.card.${t.id.name}')), findsOne);
    }
    expect(find.byKey(const ValueKey('seo.attribution.crawl4ai')), findsOne);
    expect(find.byKey(const ValueKey('seo.install.crawl4ai')), findsOne);
    expect(find.byKey(const ValueKey('seo.install.umami')), findsOne);
  });

  testWidgets('lychee: an address, «Analizza», the report', (tester) async {
    await pump(tester);
    await tester.enterText(
      find.byKey(const ValueKey('seo.target.lychee')),
      'https://example.com',
    );
    await tester.tap(find.byKey(const ValueKey('seo.run.lychee')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('seo.output.lychee')), findsOne);
    expect(find.textContaining('404 Not Found'), findsOne);
  });

  testWidgets('«Installa» writes the service, then «Avvia» shows', (
    tester,
  ) async {
    await pump(tester);
    // Real files: the writes run outside the test's fake clock.
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('seo.install.serpbear')));
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('seo.start.serpbear')), findsOne);
    expect(find.byKey(const ValueKey('seo.login.serpbear')), findsOne);
  });

  test('the web view opens only the service\'s own loopback address', () {
    final umami = seoTool(SeoToolId.umami);
    expect(seoWebAllows(umami, 'http://127.0.0.1:3011/login'), isTrue);
    expect(seoWebAllows(umami, 'http://127.0.0.1:3010/'), isFalse);
    expect(seoWebAllows(umami, 'http://localhost:3011/'), isFalse);
    expect(seoWebAllows(umami, 'https://umami.is/'), isFalse);
  });
}
