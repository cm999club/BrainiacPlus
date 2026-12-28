import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/instagram/instagram_post.dart';
import 'package:brainiac_plus/core/instagram/instagram_store.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/whatsapp/io/openwa_container.dart';
import 'package:brainiac_plus/core/whatsapp/openwa_client.dart';
import 'package:brainiac_plus/core/whatsapp/whatsapp_link.dart';
import 'package:brainiac_plus/core/whatsapp/whatsapp_store.dart';
import 'package:brainiac_plus/features/connections/connections_screen.dart';
import 'package:brainiac_plus/features/connections/gateway/gateway_providers.dart';
import 'package:brainiac_plus/features/connections/instagram/instagram_providers.dart';
import 'package:brainiac_plus/features/connections/instagram/instagram_publisher.dart';
import 'package:brainiac_plus/features/connections/local_services/local_services_section.dart';
import 'package:brainiac_plus/features/connections/whatsapp/whatsapp_providers.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/fake_instagram.dart';
import '../../dashboard/dashboard_png.dart' show loadDashboardPngFonts;
import 'instagram_page_harness.dart';

/// The pictures of the Instagram section, for whoever reviews it. Run with
/// `INSTAGRAM_PNG`, the folder they go to; `INSTAGRAM_STILL` is a picture to
/// show as the still of the video.
void main() {
  final out = Platform.environment['INSTAGRAM_PNG'];
  late InstagramPageHarness page;

  setUpAll(() async {
    if (out == null) return;
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadDashboardPngFonts();
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    page = InstagramPageHarness()
      ..still = Platform.environment['INSTAGRAM_STILL'];
  });
  tearDown(() => page.dispose());

  const frame = ValueKey('png');
  Finder key(String k) => page.key(k);

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(980, 1100),
    bool connected = true,
    bool hub = false,
  }) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final nowhere = '${page.home.path}/none';
    page.container = ProviderContainer(
      overrides: [
        ...page.overrides,
        gatewayBinaryPathProvider.overrideWithValue(nowhere),
        localPortProbeProvider.overrideWithValue((_) async => false),
        whatsappLinkProvider.overrideWithValue(
          WhatsappLink(
            container: OpenWaContainerControl(
              runner: const SystemProcessRunner(),
              home: nowhere,
              exists: (_) => false,
            ),
            store: WhatsappStore(nowhere),
            clientFor: (k) => OpenWaClient(apiKey: k),
          ),
        ),
      ],
    );
    addTearDown(page.container.dispose);
    if (connected) await page.connect(tester);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: page.container,
        child: RepaintBoundary(
          key: frame,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.darkTheme,
            locale: const Locale('it'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            home: ConnectionsScreen(
              projectRoot: nowhere,
              home: nowhere,
              section: hub ? null : ConnectionsSection.instagram,
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    if (hub) {
      await page.tap(
        tester,
        find.byKey(const ValueKey('connections.menu.instagram')),
      );
    }
    if (connected) await page.until(tester, () => page.link.checkedAt != null);
  }

  Future<void> draw(WidgetTester tester, String name) async {
    // Pictures decode on a real thread, and arrive at the next frame.
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(tester.takeException(), isNull);
    await tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(frame),
      );
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$out/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  /// A finished reel, as the person would write it.
  Future<void> write(WidgetTester tester) async {
    page.picked = writeFakeVideo(
      page.home,
      'tu-vai-a-dormire.mp4',
      bytes: fakeVideo(seconds: 30, weight: 900000),
    ).path;
    await page.choose(tester);
    await tester.enterText(
      key('caption'),
      'Tu vai a dormire. Lei no.\n\n'
      'Le lasci un compito la sera, lo trovi fatto la mattina: tutto sul tuo '
      'computer, senza che un dato esca di casa.\n\n'
      '#BrainiacPlus #AIlocale',
    );
    await tester.pump();
    await page.tap(tester, key('invite.${kShopProfile.username}'));
    await page.tap(tester, key('ai'));
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> yes(WidgetTester tester) async {
    await page.tap(tester, key('publish'));
    await page.tap(tester, key('confirm.yes'));
  }

  final scenes = <String, Future<void> Function(WidgetTester tester)>{
    '01-in-connessioni': (tester) async {
      await open(tester, size: const Size(1400, 1000), hub: true);
      await write(tester);
    },
    '02-collega': (tester) =>
        open(tester, connected: false, size: const Size(980, 980)),
    '03-collega-mac-windows': (tester) {
      page.closed = false;
      return open(tester, connected: false, size: const Size(980, 980));
    },
    '04-chiave-gia-sul-computer': (tester) async {
      File('${page.home.path}/.config/instagram-mcp/ig_token')
        ..createSync(recursive: true)
        ..writeAsStringSync(kFakeInstagramKey);
      await open(tester, connected: false, size: const Size(980, 700));
      await page.tap(tester, key('understood'));
    },
    '05-chiave-sbagliata': (tester) async {
      await open(tester, connected: false, size: const Size(980, 1080));
      await page.tap(tester, key('understood'));
      page.copied('0123456789abcdef0123456789abcdef');
      await page.tap(tester, key('paste'));
      page.copied(null);
    },
    '06-nuovo-post': (tester) => open(tester),
    '07-reel-pronto': (tester) async {
      await open(tester, size: const Size(980, 1180));
      await write(tester);
    },
    '08-il-tuo-si': (tester) async {
      await open(tester, size: const Size(980, 1180));
      await write(tester);
      await page.tap(tester, key('publish'));
    },
    '09-parte': (tester) async {
      await open(tester, size: const Size(980, 900));
      await write(tester);
      // Held at two thirds: the line is as slow as the picture needs.
      page.meta.holdAt = 0.64;
      await yes(tester);
      await page.until(tester, () => (page.job?.sent ?? 0) > 0.5);
    },
    '10-pubblicato': (tester) async {
      await open(tester, size: const Size(980, 1040));
      await write(tester);
      await yes(tester);
      await page.until(tester, () => page.job?.result != null);
    },
    '11-prova-riuscita': (tester) async {
      await open(tester, size: const Size(980, 900));
      await write(tester);
      await page.tap(tester, key('try'));
      await page.until(tester, () => page.job?.waiting ?? false);
    },
    '12-risposta-persa': (tester) async {
      await open(tester, size: const Size(980, 900));
      await write(tester);
      page.meta.drop('POST ${kHomeProfile.id}/media_publish', after: true);
      page.meanwhile = () async {
        if (page.meta.public.isNotEmpty) page.meta.drop('GET 1788');
      };
      await yes(tester);
      await page.until(tester, () => page.job?.problem != null);
    },
    '13-video-da-rifare': (tester) async {
      page.picked = writeFakeVideo(
        page.home,
        'schermo.mov',
        bytes: fakeVideo(
          brand: 'qt  ',
          seconds: 95,
          width: 1920,
          height: 1080,
          fps: 120,
          video: 'ap4h',
          indexFirst: false,
        ),
      ).path;
      await open(tester, size: const Size(980, 1180));
      await page.tap(tester, key('kind.story'));
      await page.choose(tester);
    },
    '14-chiave-scaduta': (tester) async {
      await open(tester, size: const Size(980, 1180));
      page.meta.refuse('GET me/assigned', code: 190);
      await page.tap(tester, key('check'));
      await page.until(tester, () => page.link.keyIsOver);
    },
    '15-scollega': (tester) async {
      await open(tester, size: const Size(980, 900));
      await page.tap(tester, key('menu'));
      await page.tap(tester, key('menu.off'));
    },
    '16-gia-pubblicati': (tester) async {
      await open(tester, size: const Size(980, 1500));
      final store = page.container.read(instagramStoreProvider);
      await tester.runAsync(() async {
        for (final (day, kind, name, caption, chat) in [
          (22, InstagramPostKind.reel, 'fiocco.mp4', 'Il fiocco', false),
          (24, InstagramPostKind.story, 'vigilia.mp4', '', true),
          (26, InstagramPostKind.reel, 'porta.mp4', 'La porta di casa', true),
        ]) {
          await store.record(
            InstagramRecord(
              at: DateTime(2026, 12, day, 19),
              username: day == 24
                  ? kShopProfile.username
                  : kHomeProfile.username,
              kind: kind,
              fileName: name,
              caption: caption,
              link: Uri.parse('https://www.instagram.com/reel/$day/'),
              fromChat: chat,
            ),
          );
        }
      });
      page.container.invalidate(instagramLogProvider);
      await tester.pump();
    },
    '17-finestra-stretta': (tester) async {
      await open(tester, size: const Size(420, 1900));
      await write(tester);
    },
  };

  for (final MapEntry(key: name, value: scene) in scenes.entries) {
    testWidgets(name, (tester) async {
      await scene(tester);
      await draw(tester, name);
      // The one that was held halfway.
      if (page.job?.running ?? false) {
        page.container.read(instagramPublisherProvider.notifier).stop();
        await page.until(tester, () => page.job == null);
      }
    }, skip: out == null);
  }
}
