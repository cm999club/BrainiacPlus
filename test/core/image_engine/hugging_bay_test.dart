import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/image_engine/hf_hub.dart';
import 'package:brainiac_plus/core/image_engine/hugging_bay.dart';
import 'package:flutter_test/flutter_test.dart';

/// A real reply of huggingbay.xyz (2026-11-24), trimmed to the fields the
/// client reads.
String _fixture() =>
    File('test/fixtures/image_engine/hb_search_t2i.json').readAsStringSync();

HubReply _ok(String body) => (status: 200, body: body, location: null);

String _rows(List<Map<String, Object?>> rows) => jsonEncode({'rows': rows});

void main() {
  group('parseSearch', () {
    test('reads the real reply', () {
      final rows = HuggingBayClient.parseSearch(_fixture());
      expect(rows, isNotEmpty);
      final first = rows.first;
      expect(first.repo, 'Tongyi-MAI/Z-Image-Turbo');
      expect(first.downloads, 887412);
      expect(first.license, 'apache-2.0');
      expect(first.task, 'text-to-image');
      expect(first.gated, isFalse);
      expect(first.stars, 0);
      expect(first.repoBytes, isNull);
    });

    test('gated, stars and bytes', () {
      final rows = HuggingBayClient.parseSearch(
        _rows([
          {
            'repo': 'a/b',
            'upstreamAccess': 'gated',
            'stars': 7,
            'repoBytes': 123,
          },
          {'repo': 'c/d', 'upstreamAccess': 'open'},
        ]),
      );
      expect(rows[0].gated, isTrue);
      expect(rows[0].stars, 7);
      expect(rows[0].repoBytes, 123);
      expect(rows[1].gated, isFalse);
      expect(rows[1].stars, 0);
      expect(rows[1].downloads, 0);
    });

    test('skips a row without repo or with a repo that is no owner/name', () {
      final rows = HuggingBayClient.parseSearch(
        _rows([
          {'name': 'x'},
          {'repo': 'noslash'},
          {'repo': 'a/b/c'},
          {'repo': '../x'},
          {'repo': 5},
          {'repo': 'ok/model'},
        ]),
      );
      expect([for (final r in rows) r.repo], ['ok/model']);
    });

    test('a body that is no reply gives an empty list', () {
      expect(HuggingBayClient.parseSearch('nope'), isEmpty);
      expect(HuggingBayClient.parseSearch('[]'), isEmpty);
      expect(HuggingBayClient.parseSearch('{"rows": 3}'), isEmpty);
    });
  });

  group('search', () {
    test('asks exactly the URL, once', () async {
      final asked = <Uri>[];
      final client = HuggingBayClient(
        get: (url, timeout) async {
          asked.add(url);
          return _ok(_fixture());
        },
      );
      final rows = await client.search(task: 'text-to-image');
      expect(rows!.first.repo, 'Tongyi-MAI/Z-Image-Turbo');
      expect(
        asked.single.toString(),
        [
          'https://huggingbay.xyz/api/v1/search',
          '?q=text-to-image&task=text-to-image&sort=downloads&limit=20',
        ].join(),
      );
    });

    test('limit goes on the wire', () async {
      Uri? asked;
      final client = HuggingBayClient(
        get: (url, timeout) async {
          asked = url;
          return _ok(_rows([]));
        },
      );
      expect(await client.search(task: 'image-to-3d', limit: 5), isEmpty);
      expect(asked!.queryParameters['limit'], '5');
      expect(asked!.queryParameters['task'], 'image-to-3d');
    });

    test('never follows a redirect', () async {
      var calls = 0;
      final client = HuggingBayClient(
        get: (url, timeout) async {
          calls++;
          return (status: 302, body: '', location: 'https://evil.example/');
        },
      );
      expect(await client.search(task: 'text-to-image'), isNull);
      expect(calls, 1);
    });

    test('a non-200, a non-JSON body and a throw give null', () async {
      for (final reply in <HubReply>[
        (status: 500, body: '', location: null),
        _ok('<html>'),
        _ok('[1]'),
      ]) {
        final client = HuggingBayClient(get: (_, _) async => reply);
        expect(await client.search(task: 'text-to-image'), isNull);
      }
      final throws = HuggingBayClient(
        get: (_, _) async => throw const HubBodyTooLarge(),
      );
      expect(await throws.search(task: 'text-to-image'), isNull);
    });

    test('a body over 4 MB gives null', () async {
      final big = _rows([
        {'repo': 'a/b', 'pad': 'x' * (HfHubClient.maxBodyBytes + 1)},
      ]);
      final client = HuggingBayClient(get: (_, _) async => _ok(big));
      expect(await client.search(task: 'text-to-image'), isNull);
    });
  });

  test('hbTasks', () {
    expect(hbTasks, [
      'text-to-image',
      'image-to-image',
      'text-to-video',
      'image-to-video',
      'text-to-audio',
      'image-to-3d',
    ]);
  });
}
