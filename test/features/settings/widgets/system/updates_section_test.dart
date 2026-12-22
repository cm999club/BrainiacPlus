import 'dart:io';

import 'package:brainiac_plus/core/app_update/app_update.dart';
import 'package:brainiac_plus/core/app_update/app_update_controller.dart';
import 'package:brainiac_plus/core/app_update/main_news.dart';
import 'package:brainiac_plus/core/providers/app_update_provider.dart';
import 'package:brainiac_plus/features/settings/widgets/system/updates_section.dart';
import 'package:brainiac_plus/core/widgets/main_news_card.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Backend implements UpdateBackend {
  final asked = <UpdateChannel>[];
  AppRelease? stable = const AppRelease('v2.2.0');
  AppRelease? beta = const AppRelease('v2.2.1-beta.57');
  MainNews? news;

  @override
  Future<MainNews?> mainNews(List<String> bases) async => news;

  @override
  Future<AppRelease?> latest(UpdateChannel channel) async {
    asked.add(channel);
    return channel == UpdateChannel.beta ? beta : stable;
  }

  @override
  Future<File> download(
    AppRelease release, {
    void Function(double? progress)? onProgress,
    bool Function()? isCancelled,
  }) => throw UnimplementedError();

  @override
  Future<void> verify(AppRelease release, File file) async {}

  @override
  Future<void> install(AppRelease release, File file) async {}

  @override
  Future<void> relaunchAfterExit() async {}
}

void main() {
  late _Backend backend;

  Future<void> pump(
    WidgetTester tester, {
    InstallKind kind = InstallKind.deb,
    String version = '2.2.0',
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appUpdateControllerProvider.overrideWith((ref) {
            final c = AppUpdateController(
              backend: backend,
              currentVersion: version,
              kind: kind,
            );
            ref.listen(
              updateChannelProvider,
              (_, channel) => c.setChannel(channel),
              fireImmediately: true,
            );
            ref.onDispose(c.dispose);
            return c;
          }),
        ],
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: UpdatesSection())),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    backend = _Backend();
  });

  testWidgets('starts on stable and asks nothing by itself', (tester) async {
    await pump(tester);
    expect(find.text('Hai la 2.2.0.'), findsOneWidget);
    expect(backend.asked, isEmpty);
  });

  testWidgets('choosing beta saves it, checks, and offers the update', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('settings.updates.beta')));
    await tester.pumpAndSettle();
    expect(backend.asked, [UpdateChannel.beta]);
    expect(
      find.text('BrainiacPlus 2.2.1-beta.57 è disponibile'),
      findsOneWidget,
    );
    expect(find.text('Aggiorna e riavvia'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(kUpdateChannelPrefKey), 'beta');
  });

  testWidgets('macOS and Windows: the button opens the release page', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({kUpdateChannelPrefKey: 'beta'});
    await pump(tester, kind: InstallKind.manual);
    await tester.tap(find.byKey(const ValueKey('settings.updates.check')));
    await tester.pumpAndSettle();
    expect(backend.asked, [UpdateChannel.beta]);
    expect(find.text('Apri la pagina della release'), findsOneWidget);
    expect(find.text('Aggiorna e riavvia'), findsNothing);
  });

  testWidgets('a beta back on stable says it stays, never a downgrade', (
    tester,
  ) async {
    await pump(tester, version: '2.2.1-beta.57');
    await tester.tap(find.byKey(const ValueKey('settings.updates.check')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Hai la beta 2.2.1-beta.57'), findsOneWidget);
    expect(find.byKey(const ValueKey('settings.updates.get')), findsNothing);
  });

  testWidgets('no answer from GitHub is said', (tester) async {
    backend.stable = null;
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('settings.updates.check')));
    await tester.pumpAndSettle();
    expect(find.textContaining('GitHub non risponde'), findsOneWidget);
  });

  testWidgets('merged but not released: «Passa alla Beta» gets it', (
    tester,
  ) async {
    backend.news = const MainNews(
      base: 'v2.2.0',
      commits: 3,
      pulls: [MergedPull(19, 'old Echo speakers')],
    );
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('settings.updates.check')));
    await tester.pumpAndSettle();
    expect(find.textContaining('non ancora nella 2.2.0'), findsOneWidget);
    expect(find.text('#19 · old Echo speakers'), findsOneWidget);
    backend.news = const MainNews(base: 'v2.2.1-beta.57');
    await tester.tap(find.byKey(MainNewsCard.betaKey));
    await tester.pumpAndSettle();
    expect(backend.asked, [UpdateChannel.stable, UpdateChannel.beta]);
    expect(find.text('Aggiorna e riavvia'), findsOneWidget);
    expect(find.byType(MainNewsCard), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(kUpdateChannelPrefKey), 'beta');
  });

  testWidgets('main unreadable is said, the rest stands', (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('settings.updates.check')));
    await tester.pumpAndSettle();
    expect(find.textContaining('è la più nuova'), findsOneWidget);
    expect(find.textContaining('novità del progetto'), findsOneWidget);
  });

  // Su richiesta, con --update-goldens: UPDATES_PNG=<file> scrive com'è la
  // sezione.
  final png = Platform.environment['UPDATES_PNG'];
  testWidgets('png', skip: png == null, (tester) async {
    for (final f in ['Inter', 'Roboto']) {
      final font = File('assets/fonts/inter/Inter-Regular.ttf');
      if (font.existsSync()) {
        final loader = FontLoader(f)
          ..addFont(Future.value(ByteData.sublistView(font.readAsBytesSync())));
        await loader.load();
      }
    }
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('settings.updates.beta')));
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(UpdatesSection),
      matchesGoldenFile(Uri.file(png!)),
    );
  });
}
