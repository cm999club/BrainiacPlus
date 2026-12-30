// Le schermate del browser (spec 2026-12-30-browser-own-chrome), su richiesta:
//   mkdir -p /abs/cartella && BROWSER_PNG=/abs/cartella \
//     flutter test test/features/ai_assistant/browser_own_chrome_png_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/browser/browser_choice.dart';
import 'package:brainiac_plus/core/browser/chrome_profiles.dart';
import 'package:brainiac_plus/core/browser/everyday_link.dart';
import 'package:brainiac_plus/core/network/internet_status.dart';
import 'package:brainiac_plus/core/providers/chrome_link_provider.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/widgets/cosmic/cosmic_backdrop.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/interaction_broker_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/services/browser_choice_card.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/browser_pick_dialog.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_browser_button.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chrome_link_guide.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/interaction_card.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/browser_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/collapsible_section.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/png_fonts.dart';

const _people = [
  ChromeProfile(
    flavor: ChromeFlavor.chrome,
    directory: 'Default',
    name: 'Mario',
    email: 'mario.rossi@example.com',
    color: 0xFF1A73E8,
  ),
  ChromeProfile(
    flavor: ChromeFlavor.chrome,
    directory: 'Profile 1',
    name: 'Studio',
    email: 'mario@studio.example',
    color: 0xFF0B8043,
  ),
  ChromeProfile(
    flavor: ChromeFlavor.chrome,
    directory: 'Profile 3',
    name: 'Blog',
    email: 'blogdimario@example.com',
    color: 0xFFD93025,
  ),
];

class _Profiles extends ChromeProfiles {
  final List<ChromeProfile> items;
  const _Profiles(this.items);

  @override
  List<ChromeProfile> list() => items;
}

class _Link extends EverydayLink {
  final ChromeLinkState now;
  const _Link(this.now);

  @override
  Future<ChromeLinkState> state(ChromeFlavor flavor) async => now;

  @override
  Set<ChromeFlavor> installed() => const {};

  @override
  Future<void> open(EverydayChrome choice) async {}
}

class _Internet extends InternetStatusNotifier {
  @override
  InternetStatus build() => InternetStatus.online;
}

void main() {
  final out = Platform.environment['BROWSER_PNG'];
  setUpAll(() async {
    if (out != null) await loadPngFonts();
  });

  const mine = EverydayChrome(
    flavor: ChromeFlavor.chrome,
    directory: 'Default',
  );

  Future<void> shoot(
    WidgetTester tester,
    String name,
    Widget child, {
    ChromeLinkState link = ChromeLinkState.off,
    Size size = const Size(1100, 720),
    bool asking = false,
    Future<void> Function()? act,
  }) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: ProviderScope(
          overrides: [
            everydayLinkProvider.overrideWithValue(_Link(link)),
            chromeProfilesProvider.overrideWithValue(const _Profiles(_people)),
            internetStatusProvider.overrideWith(_Internet.new),
            chromePermissionProvider.overrideWith((_) => asking),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.darkTheme,
            home: Scaffold(
              body: CosmicBackdrop(child: SizedBox.expand(child: child)),
            ),
          ),
        ),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 80));
      }
    }

    await settle();
    await act?.call();
    await settle();
    expect(tester.takeException(), isNull);
    if (out == null) return;
    await tester.runAsync(() async {
      final box =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await box.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$out/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  Widget opener(Future<void> Function(BuildContext) open) => Center(
    child: Builder(
      builder: (context) => TextButton(
        key: const ValueKey('go'),
        onPressed: () => open(context),
        child: const Text(''),
      ),
    ),
  );

  Future<void> pick(
    WidgetTester tester,
    String name,
    ChromeLinkState link, {
    BrowserChoice? current,
    List<ChromeProfile> people = _people,
    Size size = const Size(1100, 720),
  }) => shoot(
    tester,
    name,
    opener(
      (c) => showBrowserPickDialog(
        c,
        current: current,
        inProject: true,
        profiles: _Profiles(people),
      ),
    ),
    link: link,
    size: size,
    act: () => tester.tap(find.byKey(const ValueKey('go'))),
  );

  Widget inChat(InteractionRequest request) => Center(
    child: SizedBox(
      width: 820,
      child: SingleChildScrollView(child: InteractionCard(request: request)),
    ),
  );

  testWidgets('01 scelta, prima volta', (t) async {
    await pick(t, '01-scelta-da-collegare', ChromeLinkState.off);
  });
  testWidgets('02 scelta, collegato', (t) async {
    await pick(t, '02-scelta-collegato', ChromeLinkState.ready, current: mine);
  });
  testWidgets('03 scelta, senza Chrome', (t) async {
    await pick(
      t,
      '03-scelta-senza-chrome',
      ChromeLinkState.missing,
      people: const [],
    );
  });
  testWidgets('04 scelta, finestra stretta', (t) async {
    await pick(
      t,
      '04-scelta-stretta',
      ChromeLinkState.off,
      size: const Size(800, 600),
    );
  });
  testWidgets('05 card «Dove lavoro?»', (t) async {
    final rows = browserChoiceOptions(_people);
    await shoot(
      t,
      '05-card-dove-lavoro',
      inChat(
        InteractionRequest(
          id: 'a',
          kind: InteractionKind.question,
          title: kBrowserChoiceQuestion,
          detail: 'Vale per questo progetto; la cambi dal globo in alto.',
          questions: [browserChoiceQuestion(rows)],
        ),
      ),
      size: const Size(960, 420),
    );
  });
  const linkRequest = InteractionRequest(
    id: 'b',
    kind: InteractionKind.question,
    title: 'Collega il tuo Chrome',
    questions: [
      InteractionQuestion(
        header: 'Browser',
        question: 'Collega il tuo Chrome',
        options: [
          InteractionOption(label: kChromeLinkDone),
          InteractionOption(label: kChromeLinkDecline),
        ],
        allowText: false,
      ),
    ],
    chromeLink: InteractionChromeLink(flavor: 'chrome', directory: 'Default'),
  );
  testWidgets('06 card «Collega il tuo Chrome»', (t) async {
    await shoot(
      t,
      '06-card-collega',
      inChat(linkRequest),
      size: const Size(960, 660),
      act: () => t.tap(find.byKey(const ValueKey('chrome.link.copy'))),
    );
  });
  testWidgets('07 dialogo «Collega il tuo Chrome»', (t) async {
    await shoot(
      t,
      '07-dialogo-collega',
      opener((c) => showChromeLinkDialog(c, mine)),
      act: () => t.tap(find.byKey(const ValueKey('go'))),
    );
  });
  testWidgets('08 dialogo, collegato', (t) async {
    await shoot(
      t,
      '08-dialogo-collegato',
      opener((c) => showChromeLinkDialog(c, mine)),
      link: ChromeLinkState.ready,
      act: () => t.tap(find.byKey(const ValueKey('go'))),
    );
  });
  Widget globe(Directory home) {
    final store = BrowserChoiceStore(home: home.path)..write(null, mine);
    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: const EdgeInsets.only(top: 24),
        child: ChatBrowserButton(
          supported: true,
          store: store,
          profiles: const _Profiles(_people),
        ),
      ),
    );
  }

  testWidgets('09 menu del globo', (t) async {
    final home = Directory.systemTemp.createTempSync('globe');
    addTearDown(() => home.deleteSync(recursive: true));
    await shoot(
      t,
      '09-menu-globo',
      globe(home),
      size: const Size(620, 460),
      act: () => t.tap(find.byKey(const ValueKey('chat.browser.menu'))),
    );
  });
  testWidgets('10 Chrome chiede il permesso', (t) async {
    final home = Directory.systemTemp.createTempSync('globe');
    addTearDown(() => home.deleteSync(recursive: true));
    await shoot(
      t,
      '10-globo-permesso',
      globe(home),
      size: const Size(620, 110),
      asking: true,
    );
  });
  testWidgets('11 impostazioni', (t) async {
    await shoot(
      t,
      '11-impostazioni',
      const Center(
        child: SizedBox(
          width: 720,
          child: SingleChildScrollView(
            child: CollapsibleSection(
              icon: AppIcons.globe,
              title: 'Browser',
              collapsible: false,
              child: BrowserSection(),
            ),
          ),
        ),
      ),
      size: const Size(860, 560),
    );
  });
}
