import 'dart:io';

import 'package:brainiac_plus/core/instagram/instagram_post.dart';
import 'package:brainiac_plus/core/instagram/instagram_store.dart';
import 'package:brainiac_plus/core/instagram/video_facts.dart';
import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart'
    show runSandboxProvider;
import 'package:brainiac_plus/features/ai_assistant/services/run_sandbox.dart';
import 'package:brainiac_plus/features/connections/instagram/instagram_card.dart';
import 'package:brainiac_plus/features/connections/instagram/instagram_providers.dart';
import 'package:brainiac_plus/features/connections/instagram/instagram_setup.dart'
    show instagramCommandsClosedProvider;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/fake_instagram.dart';
import 'instagram_page_harness.dart';

class _Sandbox extends Fake implements RunSandbox {
  _Sandbox(this.starts);

  final bool starts;

  @override
  Future<bool> available() async => starts;
}

void main() {
  late InstagramPageHarness page;

  setUp(() {
    // The dialogs read there whether the person wants no animations.
    SharedPreferences.setMockInitialValues({});
    page = InstagramPageHarness();
  });
  tearDown(() => page.dispose());

  Finder key(String k) => page.key(k);
  Future<void> tap(WidgetTester tester, Finder what) => page.tap(tester, what);
  Future<void> choose(WidgetTester tester) => page.choose(tester);
  Future<void> until(WidgetTester tester, bool Function() done) =>
      page.until(tester, done);

  Future<void> pump(
    WidgetTester tester, {
    double width = 920,
    bool connected = true,
  }) async {
    tester.view.physicalSize = Size(width, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final container = page.container = ProviderContainer(
      overrides: page.overrides,
    );
    addTearDown(container.dispose);
    if (connected) await page.connect(tester);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: InstagramCard())),
        ),
      ),
    );
    await tester.pump();
    if (connected) {
      await until(tester, () => page.link.checkedAt != null);
    } else {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  group('the way in', () {
    tearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );

    testWidgets('from nothing to two profiles, with the limits read first', (
      tester,
    ) async {
      await pump(tester, connected: false);
      expect(find.text('da collegare'), findsOneWidget);
      expect(key('check'), findsNothing);
      await tap(tester, key('step.1'));
      await tap(tester, key('step.2'));
      expect(page.opened.map((u) => u.host), [
        'developers.facebook.com',
        'www.instagram.com',
      ]);
      expect(key('limits.closed'), findsOneWidget);
      // Nothing is taken before «Ho capito».
      page.copied(kFakeInstagramKey);
      await tap(tester, key('paste'));
      expect(page.meta.calls, isEmpty);
      await tap(tester, key('understood'));
      await tap(tester, key('paste'));
      await until(tester, () => page.link.connected);
      await until(tester, () => key('drop').evaluate().isNotEmpty);
      expect(find.text('@casa.di.prova'), findsOneWidget);
      expect(find.text('2 profili'), findsOneWidget);
      expect(find.text('oggi 2 su 50'), findsNWidgets(2));
      expect(find.textContaining('EAA'), findsNothing);
      expect(
        InstagramStore(page.home.path).readKey(),
        kFakeInstagramKey,
        reason: 'kept for the next time',
      );
    });

    testWidgets('each wrong text says what it is, and is never drawn', (
      tester,
    ) async {
      await pump(tester, connected: false);
      await tap(tester, key('understood'));
      for (final (text, words) in [
        (null, 'Negli appunti non c\'è testo'),
        ('IGAAexample${'x1' * 60}', 'Questa chiave non può mandare un file'),
        (
          '0123456789abcdef0123456789abcdef',
          'Questo è il segreto dell\'app, non la chiave',
        ),
        ('17841400000000001', 'Questo è un numero, non la chiave'),
        ('lista della spesa', 'Questa non sembra una chiave di Meta'),
      ]) {
        page.copied(text);
        await tap(tester, key('paste'));
        expect(find.text(words), findsOneWidget, reason: '$text');
        if (text != null) expect(find.textContaining(text), findsNothing);
      }
      expect(page.meta.calls, isEmpty);
      // The right shape, but Meta does not know it.
      page.copied('EAA${'zZ9' * 50}');
      await tap(tester, key('paste'));
      await until(tester, () => key('wrong').evaluate().isNotEmpty);
      expect(find.text('La chiave di Instagram non vale più'), findsOneWidget);
      expect(page.link.connected, isFalse);
    });

    testWidgets('a key that opens no profile is not kept', (tester) async {
      page.meta.accounts = [];
      await pump(tester, connected: false);
      await tap(tester, key('understood'));
      page.copied(kFakeInstagramKey);
      await tap(tester, key('paste'));
      await until(tester, () => key('wrong').evaluate().isNotEmpty);
      expect(
        find.text('La chiave è buona, ma non apre nessun profilo'),
        findsOneWidget,
      );
      expect(InstagramStore(page.home.path).readKey(), isNull);
    });

    testWidgets('a key that cannot be saved says why, and can be tried again', (
      tester,
    ) async {
      final folder = InstagramStore(page.home.path).dir;
      folder.parent.createSync(recursive: true);
      final inTheWay = File(folder.path)..writeAsStringSync('');
      await pump(tester, connected: false);
      await tap(tester, key('understood'));
      page.copied(kFakeInstagramKey);
      await tap(tester, key('paste'));
      await until(tester, () => key('wrong').evaluate().isNotEmpty);
      expect(find.textContaining('non è una cartella vera'), findsOneWidget);
      expect(page.link.connected, isFalse);
      inTheWay.deleteSync();
      await tap(tester, key('paste'));
      await until(tester, () => page.link.connected);
    });

    testWidgets('the key of another program is offered, never taken by '
        'itself', (tester) async {
      Directory(
        '${page.home.path}/.config/instagram-mcp',
      ).createSync(recursive: true);
      File(
        '${page.home.path}/.config/instagram-mcp/ig_token',
      ).writeAsStringSync('$kFakeInstagramKey\n');
      await pump(tester, connected: false);
      expect(key('found'), findsOneWidget);
      // The three steps stay folded: there is nothing to do on Meta.
      expect(key('step.1'), findsNothing);
      expect(page.meta.calls, isEmpty);
      await tap(tester, key('understood'));
      await tap(tester, key('found.use'));
      await until(tester, () => key('drop').evaluate().isNotEmpty);
      expect(key('account.bottega_di_prova'), findsOneWidget);
    });

    testWidgets('where the commands are not closed, it says so', (
      tester,
    ) async {
      page.closed = false;
      await pump(tester, connected: false);
      expect(key('limits.open'), findsOneWidget);
      expect(key('limits.closed'), findsNothing);
    });

    test('closed is only Linux, with a sandbox that starts', () async {
      Future<bool> closed(HostOs os, {bool? starts}) async {
        final container = ProviderContainer(
          overrides: [
            hostOsProvider.overrideWithValue(os),
            runSandboxProvider.overrideWithValue(
              starts == null ? null : _Sandbox(starts),
            ),
          ],
        );
        addTearDown(container.dispose);
        return container.read(instagramCommandsClosedProvider.future);
      }

      expect(await closed(HostOs.linux, starts: true), isTrue);
      expect(await closed(HostOs.linux, starts: false), isFalse);
      expect(await closed(HostOs.linux), isFalse);
      expect(await closed(HostOs.macos, starts: true), isFalse);
      expect(await closed(HostOs.windows, starts: true), isFalse);
    });
  });

  group('a post', () {
    testWidgets('goes out only after a yes that shows it whole', (
      tester,
    ) async {
      await pump(tester);
      final publish = find.descendant(
        of: key('publish'),
        matching: find.byType(Text),
        matchRoot: true,
      );
      expect(tester.widget<ButtonStyleButton>(key('publish')).enabled, isFalse);
      await choose(tester);
      expect(find.textContaining('1080×1920'), findsOneWidget);
      final text = 'Prima riga\n${'parole ' * 80}\n#uno #due @amico';
      await tester.enterText(key('caption'), text);
      await tester.pump();
      expect(find.text('2 hashtag su 30'), findsOneWidget);
      expect(find.text('1 menzioni su 20'), findsOneWidget);
      await tap(tester, key('invite.bottega_di_prova'));
      expect(key('invite.bottega_di_prova'), findsNothing);
      await tap(tester, key('ai'));
      expect(publish, findsWidgets);
      await tap(tester, key('publish'));
      // The dialog: the whole text, with whom, the label.
      final dialog = key('confirm');
      expect(dialog, findsOneWidget);
      Finder inside(Finder f) => find.descendant(of: dialog, matching: f);
      expect(
        inside(find.text('Pubblicare il reel su @casa.di.prova?')),
        findsOneWidget,
      );
      expect(
        tester.widget<Text>(inside(find.text(text.trim()))).maxLines,
        isNull,
      );
      expect(inside(find.text('con @bottega_di_prova')), findsOneWidget);
      expect(inside(find.text("Fatto con l'AI")), findsOneWidget);
      await tap(tester, key('confirm.no'));
      expect(page.job, isNull);
      expect(page.meta.calls.where((c) => c.startsWith('POST')), isEmpty);

      await tap(tester, key('publish'));
      await tap(tester, key('confirm.yes'));
      await until(tester, () => page.job?.result != null);
      expect(page.meta.public, hasLength(1));
      expect(page.meta.public.single.body['caption'], text.trim());
      expect(page.meta.public.single.body['is_ai_generated'], isTrue);
      expect(page.meta.public.single.body['collaborators'], [
        'bottega_di_prova',
      ]);
      expect(key('done'), findsOneWidget);
      await tap(tester, key('open'));
      expect(page.opened.single.path, startsWith('/reel/'));
      // The line in the log, and the day's count asked again.
      expect(key('log'), findsOneWidget);
      expect(find.text('Prima riga'), findsOneWidget);
      await until(tester, () => page.link.quotas[kHomeProfile.id]?.used == 3);

      await tap(tester, key('new'));
      expect(key('drop'), findsOneWidget);
      expect(
        tester.widget<TextField>(key('caption')).controller!.text,
        isEmpty,
      );
      // Habits stay.
      expect(tester.widget<Switch>(key('ai')).value, isTrue);
    });

    testWidgets('a trial is seen by nobody, and then asks', (tester) async {
      await pump(tester);
      await choose(tester);
      page.meanwhile = () =>
          Future<void>.delayed(const Duration(milliseconds: 300));
      page.meta.rounds = 4;
      await tap(tester, key('try'));
      await until(tester, () => key('wait').evaluate().isNotEmpty);
      // Nothing is being published, and nothing says it is.
      expect(find.text('prova in corso'), findsOneWidget);
      expect(find.text('sto pubblicando'), findsNothing);
      await until(tester, () => page.job?.waiting ?? false);
      expect(key('wait'), findsNothing);
      expect(find.text('prova in corso'), findsNothing);
      expect(key('ready'), findsOneWidget);
      expect(page.meta.public, isEmpty);
      await tap(tester, key('ready.publish'));
      expect(key('confirm'), findsOneWidget);
      expect(page.meta.public, isEmpty);
      final sent = page.meta.calls.where((c) => c.startsWith('SEND')).length;
      await tap(tester, key('confirm.yes'));
      await until(tester, () => page.job?.result != null);
      expect(page.meta.public, hasLength(1));
      expect(
        page.meta.calls.where((c) => c.startsWith('SEND')),
        hasLength(sent),
      );
    });

    testWidgets('the same video twice is said before the yes', (tester) async {
      await pump(tester);
      await tester.runAsync(
        () => page.container
            .read(instagramStoreProvider)
            .record(
              InstagramRecord(
                at: DateTime(2026, 12, 24, 19),
                username: kHomeProfile.username,
                kind: InstagramPostKind.reel,
                fileName: 'vecchio.mp4',
                caption: '',
                sha256: readVideoFileSync(page.file.path).sha256,
              ),
            ),
      );
      page.container.invalidate(instagramLogProvider);
      await tester.pump();
      await choose(tester);
      await tap(tester, key('publish'));
      expect(key('confirm.twice'), findsOneWidget);
      expect(find.textContaining('19:00'), findsWidgets);
      await tap(tester, key('confirm.no'));
      // On the other profile it is new.
      await tap(tester, key('account.bottega_di_prova'));
      await tap(tester, key('publish'));
      expect(key('confirm'), findsOneWidget);
      expect(key('confirm.twice'), findsNothing);
      await tap(tester, key('confirm.no'));
    });

    testWidgets('a story has no text, no collaborators and no cover', (
      tester,
    ) async {
      await pump(tester);
      await choose(tester);
      await tester.enterText(key('caption'), 'Solo per il reel');
      expect(key('cover'), findsOneWidget);
      await tap(tester, key('kind.story'));
      for (final gone in ['caption', 'collaborators', 'cover']) {
        expect(key(gone), findsNothing, reason: gone);
      }
      await tap(tester, key('publish'));
      expect(
        find.text('Pubblicare la storia su @casa.di.prova?'),
        findsOneWidget,
      );
      expect(find.text('Solo per il reel'), findsNothing);
      await tap(tester, key('confirm.yes'));
      await until(tester, () => page.job?.result != null);
      expect(page.meta.public.single.body['media_type'], 'STORIES');
      expect(page.meta.public.single.body.containsKey('caption'), isFalse);
      await tap(tester, key('new'));
      await tap(tester, key('kind.reel'));
      expect(
        tester.widget<TextField>(key('caption')).controller!.text,
        isEmpty,
        reason: 'the text went with the post it was for',
      );
    });

    testWidgets('a video Instagram would refuse stops here', (tester) async {
      page.picked = writeFakeVideo(
        page.home,
        'corto.mp4',
        bytes: fakeVideo(seconds: 1.5),
      ).path;
      await pump(tester);
      await choose(tester);
      expect(key('issue.tooShort'), findsOneWidget);
      expect(key('fix'), findsOneWidget);
      for (final button in ['publish', 'try']) {
        expect(
          tester.widget<ButtonStyleButton>(key(button)).enabled,
          isFalse,
          reason: button,
        );
      }
      // Another file, and it goes.
      page.picked = page.file.path;
      await tap(tester, key('pick'));
      expect(key('issue.tooShort'), findsNothing);
      expect(tester.widget<ButtonStyleButton>(key('publish')).enabled, isTrue);
    });

    testWidgets('a text file is named, not swallowed', (tester) async {
      page.picked = '${page.home.path}/non-c-e.mp4';
      await pump(tester);
      await tap(tester, key('pick'));
      expect(key('unreadable'), findsOneWidget);
      expect(find.textContaining('non-c-e.mp4'), findsOneWidget);
    });

    testWidgets('can be watched and stopped, and the draft is still there', (
      tester,
    ) async {
      await pump(tester);
      await choose(tester);
      await tester.enterText(key('caption'), 'Da rifare');
      await tap(tester, key('watch'));
      expect(page.watched, [page.file.path]);
      page.meanwhile = () =>
          Future<void>.delayed(const Duration(milliseconds: 40));
      page.meta.rounds = 1000;
      await tap(tester, key('publish'));
      await tap(tester, key('confirm.yes'));
      await until(tester, () => key('wait').evaluate().isNotEmpty);
      expect(find.text('sto pubblicando'), findsOneWidget);
      // The key and the profiles cannot be taken away under it.
      await tap(tester, key('menu'));
      expect(
        tester.widget<PopupMenuItem<void Function()>>(key('menu.off')).enabled,
        isFalse,
      );
      await tester.tapAt(const Offset(5, 5));
      await tester.pump(const Duration(milliseconds: 400));
      await tap(tester, key('stop'));
      await until(tester, () => page.job == null);
      expect(page.meta.public, isEmpty);
      expect(
        tester.widget<TextField>(key('caption')).controller!.text,
        'Da rifare',
      );
    });

    testWidgets('a problem says what to do, and trying again goes on', (
      tester,
    ) async {
      await pump(tester);
      await choose(tester);
      page.meta.refuse(
        'POST ${kHomeProfile.id}/media_publish',
        code: 9,
        subcode: 2207042,
      );
      await tap(tester, key('publish'));
      await tap(tester, key('confirm.yes'));
      await until(tester, () => page.job?.problem != null);
      expect(
        find.text('Per oggi le pubblicazioni sono finite'),
        findsOneWidget,
      );
      await tap(tester, key('again'));
      await until(tester, () => page.job?.result != null);
      expect(page.meta.posts, hasLength(1));
      expect(page.meta.public, hasLength(1));
    });
  });

  testWidgets('a key that is over is said first, and changing it can be '
      'called off', (tester) async {
    await pump(tester);
    page.meta.refuse('GET me/assigned', code: 190, times: 1);
    await tap(tester, key('check'));
    await until(tester, () => page.link.keyIsOver);
    expect(find.text('chiave da rifare'), findsOneWidget);
    await choose(tester);
    expect(tester.widget<ButtonStyleButton>(key('publish')).enabled, isFalse);
    await tap(tester, key('notice.key'));
    expect(key('paste'), findsOneWidget);
    // Its limits were read when the first one was taken.
    expect(key('understood'), findsNothing);
    await tap(tester, key('setup.cancel'));
    expect(key('file'), findsOneWidget, reason: 'the draft is where it was');
  });

  testWidgets('disconnecting asks, and takes the key away', (tester) async {
    await pump(tester);
    Future<void> off() async {
      await tap(tester, key('menu'));
      await tap(tester, key('menu.off'));
      expect(key('off'), findsOneWidget);
    }

    await off();
    await tap(tester, find.text('Annulla'));
    expect(InstagramStore(page.home.path).readKey(), isNotNull);
    await off();
    await tap(tester, key('off.yes'));
    expect(InstagramStore(page.home.path).readKey(), isNull);
    expect(find.text('da collegare'), findsOneWidget);
    expect(key('paste'), findsOneWidget);
  });

  testWidgets('everything fits in a narrow window', (tester) async {
    await pump(tester, width: 400);
    await choose(tester);
    await tester.enterText(key('caption'), 'Una riga lunga ' * 20);
    await tester.pump();
    expect(key('preview'), findsOneWidget);
    await tap(tester, key('publish'));
    expect(key('confirm'), findsOneWidget);
    await tap(tester, key('confirm.yes'));
    await until(tester, () => page.job?.result != null);
    expect(tester.takeException(), isNull);
  });
}
