import 'dart:io';

import 'package:brainiac_plus/core/instagram/instagram_api.dart';
import 'package:brainiac_plus/core/instagram/instagram_post.dart';
import 'package:brainiac_plus/core/instagram/video_facts.dart';
import 'package:brainiac_plus/features/connections/github_app_login.dart';
import 'package:brainiac_plus/features/connections/instagram/instagram_preview.dart';
import 'package:brainiac_plus/features/connections/instagram/instagram_providers.dart';
import 'package:brainiac_plus/features/connections/instagram/instagram_publisher.dart';
import 'package:brainiac_plus/features/connections/instagram/instagram_setup.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../support/fake_instagram.dart';

const kHomeProfile = InstagramAccount(
  id: '17841400000000001',
  username: 'casa.di.prova',
);
const kShopProfile = InstagramAccount(
  id: '17841400000000002',
  username: 'bottega_di_prova',
);

/// The Instagram section on a made-up Instagram, for its tests and its
/// pictures: a home of its own, a video, and everything it would open.
class InstagramPageHarness {
  InstagramPageHarness()
    : home = Directory.systemTemp.createTempSync('bp-ig-page') {
    file = writeFakeVideo(home, 'reel.mp4', bytes: fakeVideo(weight: 60000));
    picked = file.path;
  }

  final Directory home;
  late final File file;
  final meta = FakeInstagram(key: kFakeInstagramKey);
  late ProviderContainer container;
  final opened = <Uri>[];
  final watched = <String>[];

  /// What «open a file» answers.
  String? picked;

  /// Whether the agent's commands are closed in a sandbox.
  bool closed = true;

  /// The picture every video gives; null as without ffmpeg.
  String? still;

  /// What happens while the app waits for Instagram.
  Future<void> Function()? meanwhile;

  void dispose() => home.deleteSync(recursive: true);

  late final List<Override> overrides = [
    instagramHomeProvider.overrideWithValue(home.path),
    instagramApiProvider.overrideWithValue(
      (key) => InstagramApi(key: key, open: meta.open),
    ),
    instagramWaitProvider.overrideWithValue((_) async => meanwhile?.call()),
    instagramPickVideoProvider.overrideWithValue((_) async => picked),
    // An isolate does not answer inside a widget test.
    instagramVideoReaderProvider.overrideWithValue(
      (path) async => readVideoFileSync(path),
    ),
    instagramFrameProvider.overrideWith((_, _) async => still),
    instagramFfmpegReadyProvider.overrideWithValue(true),
    instagramCommandsClosedProvider.overrideWith((_) async => closed),
    instagramWatchProvider.overrideWithValue((path) async {
      watched.add(path);
      return true;
    }),
    githubOpenUrlProvider.overrideWithValue((url) async {
      opened.add(url);
      return true;
    }),
  ];

  InstagramJob? get job => container.read(instagramPublisherProvider);
  InstagramLink get link => container.read(instagramLinkProvider);

  Finder key(String k) => find.byKey(ValueKey('instagram.$k'));

  /// The key is already there, as after the first time.
  Future<void> connect(WidgetTester tester) => tester.runAsync(
    () => container.read(instagramStoreProvider).connect(
      kFakeInstagramKey,
      const [kHomeProfile, kShopProfile],
    ),
  );

  /// Lets the disk and Instagram answer until [done], or for a while.
  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(done(), isTrue);
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.ensureVisible(what);
    await tester.tap(what);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> choose(WidgetTester tester) async {
    await tap(tester, key('pick'));
    expect(key('file'), findsOneWidget);
  }

  /// What the clipboard holds.
  void copied(String? text) => TestDefaultBinaryMessengerBinding
      .instance
      .defaultBinaryMessenger
      .setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => call.method == 'Clipboard.getData' && text != null
            ? {'text': text}
            : null,
      );
}
