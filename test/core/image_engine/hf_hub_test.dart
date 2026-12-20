import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/image_engine/hf_hub.dart';
import 'package:flutter_test/flutter_test.dart';

/// Real replies of huggingface.co (2026-11-23), trimmed, from
/// `test/fixtures/image_engine/`. The refusals edit copies of them.
String _fixture(String name) =>
    File('test/fixtures/image_engine/$name').readAsStringSync();

Map<String, Object?> _object(String name) =>
    jsonDecode(_fixture(name)) as Map<String, Object?>;

List<Map<String, Object?>> _list(String name) => [
  for (final item in jsonDecode(_fixture(name)) as List<Object?>)
    item as Map<String, Object?>,
];

const _sha = '6fc90a3b1b653e935a0d175e260736de25b84df5';
const _vae = 'split_files/vae/ae.safetensors';
const _vaeSha =
    'afc8e28272cd15db3919bacdb6918ce9c1ed22e96cb12c4d5ed0fba823529e38';

/// The expand set of `list` and `repo`, as it goes on the wire.
const _expand =
    'expand%5B%5D=downloads&expand%5B%5D=likes&expand%5B%5D=trendingScore'
    '&expand%5B%5D=gated&expand%5B%5D=private&expand%5B%5D=lastModified'
    '&expand%5B%5D=tags&expand%5B%5D=pipeline_tag';

const _api = 'https://huggingface.co/api/models';
const _revisionAsked = '$_api/Comfy-Org/z_image_turbo/revision/main';
const _revisionCanonical = '$_api/Comfy-Org/Z-Image-Turbo/revision/main';
const _pathsInfo = '$_api/Comfy-Org/Z-Image-Turbo/paths-info/$_sha';

HubReply _ok(String body) => (status: 200, body: body, location: null);

HubReply _moved(String location, [int status = 307]) =>
    (status: status, body: '', location: location);

HubReply _status(int status) => (status: status, body: '', location: null);

/// One request the client sent, as the transport saw it.
typedef _Sent = ({
  String method,
  String url,
  List<(String, String)>? form,
  Duration timeout,
});

/// Hugging Face as the fixtures say: a reply per method and address, and a
/// 404 for anything else. paths-info answers only for the paths asked, as
/// the real one does.
class _FakeHub {
  final sent = <_Sent>[];
  final gets = <String, HubReply>{};
  final posts = <String, HubReply Function(List<(String, String)> form)>{};

  Future<HubReply> get(Uri url, Duration timeout) async {
    sent.add((method: 'GET', url: '$url', form: null, timeout: timeout));
    return gets['$url'] ?? _status(404);
  }

  Future<HubReply> post(
    Uri url,
    List<(String, String)> form,
    Duration timeout,
  ) async {
    sent.add((method: 'POST', url: '$url', form: form, timeout: timeout));
    final answer = posts['$url'];
    return answer == null ? _status(404) : answer(form);
  }

  /// paths-info at [url] from [entries]: those whose path was asked.
  void pathsInfo(String url, List<Map<String, Object?>> entries) {
    posts[url] = (form) {
      final asked = {
        for (final (key, value) in form)
          if (key == 'paths') value,
      };
      return _ok(
        jsonEncode([
          for (final e in entries)
            if (asked.contains(e['path'])) e,
        ]),
      );
    };
  }

  /// Z-Image Turbo as Hugging Face serves it today: the old name answers
  /// 307 to the canonical one, which gives its commit; paths-info at that
  /// commit gives the files.
  void zImage({
    Map<String, Object?>? revision,
    List<Map<String, Object?>>? files,
  }) {
    gets[_revisionAsked] = _moved(
      '/api/models/Comfy-Org/Z-Image-Turbo/revision/main',
    );
    gets[_revisionCanonical] = _ok(
      jsonEncode(revision ?? _object('hf_revision_main.json')),
    );
    pathsInfo(_pathsInfo, files ?? _list('hf_paths_info.json'));
  }

  HfHubClient client({Duration? timeout}) => timeout == null
      ? HfHubClient(get: get, post: post)
      : HfHubClient(get: get, post: post, timeout: timeout);

  List<String> get lines => [for (final s in sent) '${s.method} ${s.url}'];
}

Future<HfPin> _pinZImage(_FakeHub hub) =>
    hub.client().pin('Comfy-Org/z_image_turbo', 'main', _vae);

/// The reason of a refused pin; fails the test on a pinned one.
String _refusal(HfPin pin) => switch (pin) {
  HfPinRefused(:final reason) => reason,
  HfPinned() => fail('pinned, expected a refusal'),
};

void main() {
  group('parseList', () {
    test('reads unsloth GGUF repos with their base and their licence', () {
      final repos = HfHubClient.parseList(
        _fixture('hf_list_unsloth_t2i.json'),
      )!;
      expect(repos, hasLength(6));

      final z = repos.singleWhere((r) => r.id == 'unsloth/Z-Image-Turbo-GGUF');
      expect(z.baseModels, ['Tongyi-MAI/Z-Image-Turbo']);
      expect(z.license, 'apache-2.0');
      expect(z.downloads, 1091858);
      expect(z.likes, 305);
      expect(z.trendingScore, 1.0);
      expect(z.gated, isFalse);
      expect(z.private, isFalse);
      expect(z.pipelineTag, 'text-to-image');
      expect(z.lastModified, DateTime.utc(2026, 10, 29, 8, 24, 1));
      expect(z.tags, contains('gguf'));

      // No base_model tag: no base, the licence all the same.
      final plain = repos.singleWhere((r) => r.id == 'unsloth/Z-Image-Turbo');
      expect(plain.baseModels, isEmpty);
      expect(plain.license, 'apache-2.0');

      final flux = repos.singleWhere((r) => r.id == 'unsloth/FLUX.1-dev-GGUF');
      expect(flux.baseModels, ['black-forest-labs/FLUX.1-dev']);
      expect(flux.license, 'other');
    });

    test('reads Comfy-Org: finetune bases, scores with and without '
        'decimals, no pipeline tag', () {
      final repos = HfHubClient.parseList(_fixture('hf_list_comfy_org.json'))!;
      expect(repos.map((r) => r.id), [
        'Comfy-Org/MiniMax-H3',
        'Comfy-Org/Wan-2.2',
        'Comfy-Org/Z-Image-Turbo',
        'Comfy-Org/Qwen-Image-2.1',
        'Comfy-Org/Flux-1-Dev',
        'Comfy-Org/RelayVSR',
      ]);
      final h3 = repos.first;
      expect(h3.downloads, 33056292);
      expect(h3.likes, 2818);
      expect(h3.trendingScore, 22.5);
      expect(h3.baseModels, ['MiniMaxAI/MiniMax-H3']);
      expect(h3.license, 'other');
      expect(h3.pipelineTag, isNull);

      final wan = repos[1];
      expect(wan.trendingScore, 20.0);
      expect(wan.pipelineTag, 'image-to-video');
    });

    test('a repo is gated unless Hugging Face says false', () {
      final items = _list('hf_list_unsloth_t2i.json').take(4).toList();
      items[0]['gated'] = 'auto';
      items[1]['gated'] = 'manual';
      items[2].remove('gated');
      final repos = HfHubClient.parseList(jsonEncode(items))!;
      expect(repos.map((r) => r.gated), [true, true, true, false]);
    });

    test('a repo is private unless Hugging Face says false', () {
      final items = _list('hf_list_unsloth_t2i.json').take(3).toList();
      items[0]['private'] = true;
      items[1].remove('private');
      final repos = HfHubClient.parseList(jsonEncode(items))!;
      expect(repos.map((r) => r.private), [true, true, false]);
    });

    test('skips a row without an owner/name id; null for what is no '
        'list', () {
      final items = _list('hf_list_unsloth_t2i.json').take(3).toList();
      items[0]['id'] = 'no-owner';
      items[1].remove('id');
      final repos = HfHubClient.parseList(jsonEncode([...items, 7, 'x']))!;
      expect(repos.map((r) => r.id), [items[2]['id']]);

      expect(HfHubClient.parseList('{"error":"x"}'), isNull);
      expect(HfHubClient.parseList('not json'), isNull);
    });

    test('base_model relations are stripped to the repo id, once each', () {
      final item = _list('hf_list_unsloth_t2i.json').first
        ..['tags'] = [
          'base_model:Qwen/Qwen-Image',
          'base_model:quantized:Qwen/Qwen-Image',
          'base_model:adapter:Org/Other-Model',
          'base_model:merge:Org/Third',
          'base_model:',
          'base_model:finetune:',
          'license:mit',
          'license:apache-2.0',
        ];
      final repo = HfHubClient.parseList(jsonEncode([item]))!.single;
      expect(repo.baseModels, [
        'Qwen/Qwen-Image',
        'Org/Other-Model',
        'Org/Third',
      ]);
      expect(repo.license, 'mit');
    });
  });

  group('parseRepo and parseRevision', () {
    test('the repo of Z-Image Turbo', () {
      final repo = HfHubClient.parseRepo(
        _fixture('hf_repo_z_image_turbo.json'),
      )!;
      expect(repo.id, 'Comfy-Org/Z-Image-Turbo');
      expect(repo.downloads, 10345217);
      expect(repo.likes, 1053);
      expect(repo.trendingScore, 4.5);
      expect(repo.baseModels, ['Tongyi-MAI/Z-Image-Turbo']);
      expect(repo.license, 'apache-2.0');
      expect(repo.gated, isFalse);
      expect(repo.private, isFalse);
      expect(repo.pipelineTag, isNull);
      expect(repo.lastModified, DateTime.utc(2026, 9, 23, 8, 2, 57));
      expect(HfHubClient.parseRepo('[]'), isNull);
      expect(HfHubClient.parseRepo('{"id":"no-owner"}'), isNull);
    });

    test('the revision: its canonical id, its commit, gated and private', () {
      final open = HfHubClient.parseRevision(
        _fixture('hf_revision_main.json'),
      )!;
      expect(open.id, 'Comfy-Org/Z-Image-Turbo');
      expect(open.sha, _sha);
      expect(open.gated, isFalse);
      expect(open.private, isFalse);

      final flux = HfHubClient.parseRevision(
        _fixture('hf_revision_flux1_dev_gated.json'),
      )!;
      expect(flux.id, 'black-forest-labs/FLUX.1-dev');
      expect(flux.gated, isTrue);

      expect(HfHubClient.parseRevision('[]'), isNull);
      expect(HfHubClient.parseRevision('{"sha":"$_sha"}'), isNull);
    });
  });

  group('parseTree and parsePathsInfo', () {
    test('the tree of unsloth/Z-Image-Turbo-GGUF: files only', () {
      final files = HfHubClient.parseTree(
        _fixture('hf_tree_unsloth_z_image_gguf.json'),
      )!;
      expect(files.map((f) => f.path), [
        '.gitattributes',
        'README.md',
        'z-image-turbo-BF16.gguf',
        'z-image-turbo-Q2_K.gguf',
        'z-image-turbo-Q4_K_M.gguf',
        'z-image-turbo-Q5_K_M.gguf',
        'z-image-turbo-Q6_K.gguf',
        'z-image-turbo-Q8_0.gguf',
      ]);
      final q6 = files.singleWhere((f) => f.path == 'z-image-turbo-Q6_K.gguf');
      expect(q6.bytes, 5387973696);
      expect(
        q6.sha256,
        '6c52dea7308232c378d0d78c8970c0f72d258a4ccee3b81bbab4eb4508d01048',
      );
      final readme = files.singleWhere((f) => f.path == 'README.md');
      expect(readme.bytes, 15686);
      expect(readme.sha256, isNull);
      expect(HfHubClient.parseTree('{}'), isNull);
    });

    test('paths-info: by path, the SHA-256 only from lfs', () {
      final files = HfHubClient.parsePathsInfo(_fixture('hf_paths_info.json'))!;
      expect(files.keys, {
        _vae,
        'split_files/diffusion_models/z_image_turbo_bf16.safetensors',
        'README.md',
      });
      expect(files[_vae]!.bytes, 335304388);
      expect(files[_vae]!.sha256, _vaeSha);
      expect(files['README.md']!.sha256, isNull);
      expect(HfHubClient.parsePathsInfo('"x"'), isNull);
    });

    test('an lfs oid that is no SHA-256 counts as none; a folder is no '
        'file', () {
      final entries = _list('hf_paths_info.json');
      (entries[0]['lfs'] as Map<String, Object?>)['oid'] = 'ABC';
      (entries[1]['lfs'] as Map<String, Object?>)['oid'] = _vaeSha
          .toUpperCase();
      final files = HfHubClient.parsePathsInfo(
        jsonEncode([
          ...entries,
          {'type': 'directory', 'oid': 'x', 'size': 0, 'path': 'split_files'},
          {'type': 'file', 'path': 'no-size'},
        ]),
      )!;
      expect(files[_vae]!.sha256, isNull);
      expect(
        files['split_files/diffusion_models/z_image_turbo_bf16.safetensors']!
            .sha256,
        isNull,
      );
      expect(files.containsKey('split_files'), isFalse);
      expect(files.containsKey('no-size'), isFalse);
    });
  });

  group('list, repo, tree and pathsInfo', () {
    test('list asks exactly what the call says, with the expand set', () async {
      final hub = _FakeHub();
      final url =
          '$_api?author=unsloth&pipeline_tag=text-to-image&sort=downloads'
          '&limit=50&$_expand';
      hub.gets[url] = _ok(_fixture('hf_list_unsloth_t2i.json'));
      final repos = await hub.client().list(
        author: 'unsloth',
        pipelineTag: 'text-to-image',
      );
      expect(repos!.map((r) => r.id), contains('unsloth/Z-Image-Turbo-GGUF'));
      expect(hub.lines, ['GET $url']);
      expect(hub.sent.single.timeout, const Duration(seconds: 10));
    });

    test('repo follows Hugging Face to the canonical name', () async {
      final hub = _FakeHub();
      hub.gets['$_api/Comfy-Org/z_image_turbo?$_expand'] = _moved(
        // As Hugging Face sends it: the brackets of the query unescaped.
        '/api/models/Comfy-Org/Z-Image-Turbo?expand[]=downloads'
        '&expand[]=likes&expand[]=trendingScore&expand[]=gated'
        '&expand[]=private&expand[]=lastModified&expand[]=tags'
        '&expand[]=pipeline_tag',
      );
      hub.gets['$_api/Comfy-Org/Z-Image-Turbo?$_expand'] = _ok(
        _fixture('hf_repo_z_image_turbo.json'),
      );
      final repo = await hub.client().repo('Comfy-Org/z_image_turbo');
      expect(repo!.id, 'Comfy-Org/Z-Image-Turbo');
      expect(hub.lines, [
        'GET $_api/Comfy-Org/z_image_turbo?$_expand',
        'GET $_api/Comfy-Org/Z-Image-Turbo?$_expand',
      ]);
    });

    test('tree of a repo and of a folder in it', () async {
      final hub = _FakeHub();
      final tree = _fixture('hf_tree_unsloth_z_image_gguf.json');
      hub.gets['$_api/unsloth/Z-Image-Turbo-GGUF/tree/main'] = _ok(tree);
      hub.gets['$_api/unsloth/Z-Image-Turbo-GGUF/tree/main/assets/img'] = _ok(
        '[]',
      );
      final client = hub.client();
      final files = await client.tree('unsloth/Z-Image-Turbo-GGUF', 'main');
      expect(files, hasLength(8));
      final none = await client.tree(
        'unsloth/Z-Image-Turbo-GGUF',
        'main',
        folder: 'assets/img',
      );
      expect(none, isEmpty);
      expect(hub.lines, [
        'GET $_api/unsloth/Z-Image-Turbo-GGUF/tree/main',
        'GET $_api/unsloth/Z-Image-Turbo-GGUF/tree/main/assets/img',
      ]);
    });

    test('pathsInfo posts the paths as a form, one field each', () async {
      final hub = _FakeHub();
      hub.pathsInfo(_pathsInfo, _list('hf_paths_info.json'));
      final files = await hub.client().pathsInfo(
        'Comfy-Org/Z-Image-Turbo',
        _sha,
        [_vae, 'README.md'],
      );
      expect(files!.keys, {_vae, 'README.md'});
      expect(hub.lines, ['POST $_pathsInfo']);
      expect(hub.sent.single.form, [('paths', _vae), ('paths', 'README.md')]);
    });

    test('pathsInfo follows a 307 with the same form; a 303 on a POST is '
        'not followed', () async {
      final hub = _FakeHub();
      final old = '$_api/Comfy-Org/z_image_turbo/paths-info/$_sha';
      hub.posts[old] = (_) =>
          _moved('/api/models/Comfy-Org/Z-Image-Turbo/paths-info/$_sha');
      hub.pathsInfo(_pathsInfo, _list('hf_paths_info.json'));
      final files = await hub.client().pathsInfo(
        'Comfy-Org/z_image_turbo',
        _sha,
        [_vae],
      );
      expect(files!.keys, {_vae});
      expect(hub.lines, ['POST $old', 'POST $_pathsInfo']);
      expect(hub.sent.last.form, [('paths', _vae)]);

      hub.posts[old] = (_) =>
          _moved('/api/models/Comfy-Org/Z-Image-Turbo/paths-info/$_sha', 303);
      expect(
        await hub.client().pathsInfo('Comfy-Org/z_image_turbo', _sha, [_vae]),
        isNull,
      );
    });

    test('no paths, no request', () async {
      final hub = _FakeHub();
      expect(await hub.client().pathsInfo('a/b', _sha, []), isEmpty);
      expect(hub.sent, isEmpty);
    });

    test('a name that is no repo id, revision or repo path asks '
        'nothing', () async {
      final hub = _FakeHub();
      final client = hub.client();
      expect(await client.repo('no-owner'), isNull);
      expect(await client.repo('a/b/c'), isNull);
      expect(await client.repo('../b'), isNull);
      expect(await client.tree('a/b', '..'), isNull);
      expect(await client.tree('a/b', 'main', folder: '../x'), isNull);
      expect(await client.tree('a/b', 'main', folder: 'a//b'), isNull);
      expect(await client.pathsInfo('a/b', 'a/b', [_vae]), isNull);
      expect(await client.pathsInfo('a/b', _sha, ['/etc/passwd']), isNull);
      expect(hub.sent, isEmpty);
    });

    test('a status other than 200, or a body that is no JSON, gives '
        'null', () async {
      final hub = _FakeHub();
      final client = hub.client();
      hub.gets['$_api/a/b?$_expand'] = _status(500);
      expect(await client.repo('a/b'), isNull);
      hub.gets['$_api/a/b?$_expand'] = _ok('<html>');
      expect(await client.repo('a/b'), isNull);
    });
  });

  group('pin', () {
    test('follows the 307 to the canonical repo and pins the commit', () async {
      final hub = _FakeHub()..zImage();
      final pin = await _pinZImage(hub);

      final pinned = pin as HfPinned;
      expect(pinned.repo, 'Comfy-Org/Z-Image-Turbo');
      expect(pinned.revision, _sha);
      expect(pinned.file.path, _vae);
      expect(pinned.file.bytes, 335304388);
      expect(pinned.file.sha256, _vaeSha);

      // paths-info goes to the pinned commit, never to «main».
      expect(hub.lines, [
        'GET $_revisionAsked',
        'GET $_revisionCanonical',
        'POST $_pathsInfo',
      ]);
      expect(hub.sent.last.form, [('paths', _vae)]);
    });

    test('a redirect to another site is refused and not followed', () async {
      for (final location in [
        'https://evil.example/api/models/Comfy-Org/Z-Image-Turbo/revision/main',
        '//evil.example/api/models/x/revision/main',
        'http://huggingface.co/api/models/Comfy-Org/Z-Image-Turbo/revision/main',
        'https://huggingface.co:8443/api/models/x/revision/main',
        'https://someone@huggingface.co/api/models/x/revision/main',
        'https://cdn-lfs.hf.co/api/models/x/revision/main',
      ]) {
        final hub = _FakeHub()..zImage();
        hub.gets[_revisionAsked] = _moved(location);
        expect(
          _refusal(await _pinZImage(hub)),
          'Hugging Face rimanda a un altro sito: non lo seguo',
          reason: location,
        );
        expect(hub.lines, ['GET $_revisionAsked'], reason: location);
      }
    });

    test('at most three redirects, all on huggingface.co', () async {
      for (final (hops, pinned) in [(3, true), (4, false)]) {
        final hub = _FakeHub()..zImage();
        var at = _revisionAsked;
        for (var i = 1; i <= hops; i++) {
          final next = '/api/models/Comfy-Org/hop$i/revision/main';
          hub.gets[at] = _moved(next);
          at = 'https://huggingface.co$next';
        }
        hub.gets[at] = _ok(_fixture('hf_revision_main.json'));
        final pin = await _pinZImage(hub);
        if (pinned) {
          expect(pin, isA<HfPinned>(), reason: '$hops');
        } else {
          expect(
            _refusal(pin),
            'Troppi rimandi da Hugging Face: non li seguo',
            reason: '$hops',
          );
        }
      }
    });

    test('a gated repo is refused before paths-info', () async {
      final hub = _FakeHub();
      hub.gets['$_api/black-forest-labs/FLUX.1-dev/revision/main'] = _ok(
        _fixture('hf_revision_flux1_dev_gated.json'),
      );
      final pin = await hub.client().pin(
        'black-forest-labs/FLUX.1-dev',
        'main',
        'flux1-dev.safetensors',
      );
      expect(_refusal(pin), 'Serve un account Hugging Face: la app non ne usa');
      expect(hub.sent.map((s) => s.method), ['GET']);

      final manual = _FakeHub()
        ..zImage(
          revision: _object('hf_revision_main.json')..['gated'] = 'manual',
        );
      expect(
        _refusal(await _pinZImage(manual)),
        'Serve un account Hugging Face: la app non ne usa',
      );
    });

    test('a private repo is refused', () async {
      final hub = _FakeHub()
        ..zImage(
          revision: _object('hf_revision_main.json')..['private'] = true,
        );
      expect(_refusal(await _pinZImage(hub)), 'Il repository non è pubblico');
      expect(hub.lines, isNot(contains('POST $_pathsInfo')));
    });

    test('a revision that is no 40-hex commit is refused', () async {
      for (final sha in ['main', _sha.substring(1), _sha.toUpperCase(), 7]) {
        final hub = _FakeHub()
          ..zImage(revision: _object('hf_revision_main.json')..['sha'] = sha);
        expect(
          _refusal(await _pinZImage(hub)),
          'Hugging Face non ha dato una revisione fissa',
          reason: '$sha',
        );
        expect(hub.lines, isNot(contains('POST $_pathsInfo')));
      }
      final missing = _FakeHub()
        ..zImage(revision: _object('hf_revision_main.json')..remove('sha'));
      expect(
        _refusal(await _pinZImage(missing)),
        'Hugging Face non ha dato una revisione fissa',
      );
    });

    test('a file without lfs is refused', () async {
      final files = _list('hf_paths_info.json');
      files.first.remove('lfs');
      final hub = _FakeHub()..zImage(files: files);
      expect(
        _refusal(await _pinZImage(hub)),
        'Il file non ha un hash SHA-256 su Hugging Face',
      );
    });

    test('a file over 100 GiB is refused; one of 100 GiB is not', () async {
      const limit = 100 * 1024 * 1024 * 1024;
      expect(HfHubClient.maxFileBytes, limit);
      for (final (bytes, pinned) in [(limit + 1, false), (limit, true)]) {
        final files = _list('hf_paths_info.json');
        files.first['size'] = bytes;
        (files.first['lfs'] as Map<String, Object?>)['size'] = bytes;
        final pin = await _pinZImage(_FakeHub()..zImage(files: files));
        if (pinned) {
          expect((pin as HfPinned).file.bytes, limit);
        } else {
          expect(
            _refusal(pin),
            'Il file è più grande di 100 GB: non lo scarico',
          );
        }
      }
    });

    test('a file Hugging Face does not list is refused', () async {
      final hub = _FakeHub()..zImage(files: []);
      expect(
        _refusal(await _pinZImage(hub)),
        "Il file non c'è su Hugging Face",
      );
    });

    test('Hugging Face that does not answer, answers 401 or another '
        'status', () async {
      final silent = _FakeHub()..zImage();
      final client = HfHubClient(
        get: (url, timeout) => throw const SocketException('down'),
        post: silent.post,
      );
      expect(
        _refusal(await client.pin('Comfy-Org/z_image_turbo', 'main', _vae)),
        'Hugging Face non risponde',
      );

      final hidden = _FakeHub()..zImage();
      hidden.gets[_revisionCanonical] = _status(401);
      expect(
        _refusal(await _pinZImage(hidden)),
        "Il repository non c'è o non è pubblico",
      );

      final broken = _FakeHub()..zImage();
      broken.gets[_revisionCanonical] = _status(500);
      expect(
        _refusal(await _pinZImage(broken)),
        'Hugging Face ha risposto 500',
      );

      final garbled = _FakeHub()..zImage();
      garbled.gets[_revisionCanonical] = _ok('<html>');
      expect(
        _refusal(await _pinZImage(garbled)),
        'La risposta di Hugging Face non si legge',
      );
    });

    test('a repo, revision or path that is no name is refused before any '
        'request', () async {
      final hub = _FakeHub()..zImage();
      final client = hub.client();
      for (final (repo, revision, path) in [
        ('Comfy-Org', 'main', _vae),
        ('Comfy-Org/z_image_turbo/x', 'main', _vae),
        ('Comfy-Org/z_image_turbo', '..', _vae),
        ('Comfy-Org/z_image_turbo', 'a/b', _vae),
        ('Comfy-Org/z_image_turbo', 'main', '../vae/ae.safetensors'),
        ('Comfy-Org/z_image_turbo', 'main', 'split_files//ae.safetensors'),
        ('Comfy-Org/z_image_turbo', 'main', '/split_files/ae.safetensors'),
        ('Comfy-Org/z_image_turbo', 'main', r'split_files\ae.safetensors'),
        ('Comfy-Org/z_image_turbo', 'main', ''),
      ]) {
        expect(
          _refusal(await client.pin(repo, revision, path)),
          'Indirizzo di Hugging Face non valido: non lo scarico',
          reason: '$repo $revision $path',
        );
      }
      expect(hub.sent, isEmpty);
    });
  });

  group('limits', () {
    test('a body over 4 MB gives null; one of 4 MB is read', () async {
      const cap = 4 * 1024 * 1024;
      expect(HfHubClient.maxBodyBytes, cap);
      final url = '$_api?author=a&sort=downloads&limit=50&$_expand';
      for (final (body, read) in [
        ('[${' ' * (cap - 2)}]', true),
        ('[${' ' * (cap - 1)}]', false),
        // Fewer characters than the cap, more bytes than it in UTF-8.
        ('["${'è' * (cap ~/ 2)}"]', false),
      ]) {
        final hub = _FakeHub();
        hub.gets[url] = _ok(body);
        final repos = await hub.client().list(author: 'a');
        expect(repos, read ? isEmpty : isNull);
      }
    });

    test('a transport that refuses a body over the cap gives null', () async {
      final client = HfHubClient(
        get: (url, timeout) => throw const HubBodyTooLarge(),
        post: (url, form, timeout) => throw const HubBodyTooLarge(),
      );
      expect(await client.list(author: 'a'), isNull);
      expect(
        _refusal(await client.pin('Comfy-Org/z_image_turbo', 'main', _vae)),
        'La risposta di Hugging Face supera 4 MB: non la leggo',
      );
    });

    test('a transport that never answers gives null at the timeout', () async {
      final hub = _FakeHub();
      final client = HfHubClient(
        get: (url, timeout) {
          hub.sent.add((
            method: 'GET',
            url: '$url',
            form: null,
            timeout: timeout,
          ));
          return Completer<HubReply>().future;
        },
        post: hub.post,
        timeout: const Duration(milliseconds: 20),
      );
      expect(await client.list(author: 'a'), isNull);
      expect(hub.sent.single.timeout, const Duration(milliseconds: 20));
    });

    test('every request carries only what the call passed', () async {
      final hub = _FakeHub()..zImage();
      final client = hub.client();
      await client.list(author: 'Comfy-Org', limit: 40);
      await client.list(
        author: 'unsloth',
        pipelineTag: 'image-to-video',
        search: 'wan 2.2',
        sort: 'likes',
        limit: 5,
      );
      await client.repo('Tongyi-MAI/Z-Image-Turbo');
      await client.tree('unsloth/Z-Image-Turbo-GGUF', _sha, folder: 'assets');
      await client.pathsInfo('Comfy-Org/Z-Image-Turbo', _sha, [_vae]);
      await _pinZImage(hub);

      expect(hub.lines, [
        'GET $_api?author=Comfy-Org&sort=downloads&limit=40&$_expand',
        'GET $_api?author=unsloth&pipeline_tag=image-to-video'
            '&search=wan+2.2&sort=likes&limit=5&$_expand',
        'GET $_api/Tongyi-MAI/Z-Image-Turbo?$_expand',
        'GET $_api/unsloth/Z-Image-Turbo-GGUF/tree/$_sha/assets',
        'POST $_pathsInfo',
        'GET $_revisionAsked',
        'GET $_revisionCanonical',
        'POST $_pathsInfo',
      ]);
      expect(
        [
          for (final s in hub.sent)
            if (s.form != null) s.form,
        ],
        [
          [('paths', _vae)],
          [('paths', _vae)],
        ],
      );
      expect(hub.sent.map((s) => s.timeout).toSet(), {
        const Duration(seconds: 10),
      });
    });
  });
}
