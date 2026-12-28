import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../core/instagram/instagram_api_test.dart' as api;
import '../core/instagram/instagram_line_test.dart' as line;
import '../core/instagram/instagram_post_test.dart' as post;
import '../core/instagram/instagram_publication_test.dart' as publication;
import '../core/instagram/instagram_store_test.dart' as store;
import '../core/instagram/video_facts_test.dart' as video;
import '../features/ai_assistant/credential_file_guard_gateway_test.dart'
    as guard;
import '../features/connections/instagram/instagram_card_test.dart' as page;
import '../features/connections/instagram/instagram_chat_test.dart' as chat;
import '../features/connections/instagram/instagram_publisher_test.dart'
    as publisher;

/// Every test of Instagram that depends on the system: files, sockets,
/// paths and the commands refused to the agent. The wrappers of `test/macos`
/// and `test/windows` run it on those machines.
void instagramSuite() {
  group('key', store.main);
  group('commands', guard.main);
  group('video', video.main);
  group('post', post.main);
  group('api', api.main);
  group('line', () {
    // With widget tests in the same run no real connection goes through.
    HttpOverrides? before;
    setUp(() {
      before = HttpOverrides.current;
      HttpOverrides.global = null;
    });
    tearDown(() => HttpOverrides.global = before);
    line.main();
  });
  group('publication', publication.main);
  group('publisher', publisher.main);
  group('page', page.main);
  group('chat', chat.main);
}
