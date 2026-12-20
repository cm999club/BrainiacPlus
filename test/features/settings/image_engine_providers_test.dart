// The image engine's probe and doors (spec 2026-11-23-image-engine-deck,
// §8.4), and what ComfyUI's templates and nodes are (§10.1): ComfyUI on a
// fake transport, the container on a fake door, the cache on a temp folder
// of the test. No docker process, no socket, no prefs, no ~/.brainiac. The
// ticks run on the test's fake clock.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:brainiac_plus/core/image_engine/comfy_templates.dart';
import 'package:brainiac_plus/core/image_engine/io/comfy_container.dart';
import 'package:brainiac_plus/core/image_engine/io/image_engine_cache.dart';
import 'package:brainiac_plus/core/services/comfyui_client.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/image_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/image_models_providers.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'images_fakes.dart';

/// Reads nothing from the prefs and writes nothing to them.
class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;

  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

/// The settings, fixed: nothing read from or written to the prefs.
class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings seed) : super(_NullStorage()) {
    state = seed;
  }
}

/// ComfyUI as the image engine, at its default address.
const _comfyui = ExtendedAppSettings(
  imageBackend: ExtendedAppSettings.imageBackendComfyui,
);

/// A real reply of ComfyUI 0.46.0, from `test/fixtures/image_engine/`.
String _fixture(String name) =>
    File('test/fixtures/image_engine/$name').readAsStringSync();

/// ComfyUI's GETs, faked by path: [replies] answers (a path without one is a
/// port that refuses), [asked] keeps the paths in order, and [holds] keeps
/// a GET waiting until the test answers it.
class _FakeComfy {
  _FakeComfy([this.replies = const {}]);

  final Map<String, ComfyHttpReply> replies;
  final asked = <String>[];
  final holds = <String, Completer<ComfyHttpReply>>{};

  /// How many clients the probe asked for.
  var clients = 0;

  Future<ComfyHttpReply> _get(Uri url, Duration timeout) {
    asked.add(url.path);
    final hold = holds[url.path];
    if (hold != null) return hold.future;
    final reply = replies[url.path];
    if (reply == null) {
      return Future.error(const SocketException('Connection refused'));
    }
    return Future.value(reply);
  }

  ComfyUiClient client(String endpoint) {
    clients++;
    return fakeComfyClient(endpoint, get: _get);
  }

  int count(String path) => asked.where((p) => p == path).length;
}

/// ComfyUI 0.46.0 on this machine, answering: its `/system_stats`, and a
/// queue with one job running and two waiting.
_FakeComfy _answering() => _FakeComfy({
  '/system_stats': ComfyHttpReply(200, _fixture('system_stats_0.46.json')),
  '/queue': ComfyHttpReply(200, _fixture('queue_busy.json')),
});

/// A workflow with one node and no model: enough to be read.
const _tinyWorkflow = '{"nodes": [{"id": 9, "type": "SaveImage"}]}';

/// The templates of the index fixture, by name: true for a partner one
/// (`openSource: false`). Read from the JSON itself, not by the app's rule.
Map<String, bool> _fixtureTemplates() {
  final index = jsonDecode(_fixture('templates_index_min.json')) as List;
  return {
    for (final category in index.cast<Map<String, Object?>>())
      for (final t
          in (category['templates'] as List).cast<Map<String, Object?>>())
        t['name']! as String: t['openSource'] == false,
  };
}

/// The templates ComfyUI runs here alone: the ones whose workflow is read.
List<String> _localNames() => [
  for (final MapEntry(:key, :value) in _fixtureTemplates().entries)
    if (!value) key,
];

/// The partner templates: their workflow is never asked.
List<String> _partnerNames() => [
  for (final MapEntry(:key, :value) in _fixtureTemplates().entries)
    if (value) key,
];

/// What a workflow fixture gives for [name]: the two real ones, and a tiny
/// one for the others.
String _workflowFor(String name) => switch (name) {
  'image_z_image_turbo' => _fixture('template_z_image_turbo.json'),
  'video_wan2_2_5B_ti2v' => _fixture('template_wan22_5b.json'),
  _ => _tinyWorkflow,
};

/// ComfyUI's `/system_stats` saying its templates are [version] (null: it
/// does not say).
String _statsWith(
  String? version,
) => _fixture('system_stats_0.46.json').replaceFirst(
  '"installed_templates_version": "0.11.114"',
  '"installed_templates_version": ${version == null ? 'null' : '"$version"'}',
);

/// ComfyUI answering with templates at [version]: its index, and the
/// workflow of every local template but [failing] (a port that refuses).
_FakeComfy _templatesAnswering({
  String? version = '0.11.114',
  Set<String> failing = const {},
  bool index = true,
}) => _FakeComfy({
  '/system_stats': ComfyHttpReply(200, _statsWith(version)),
  if (index)
    '/templates/index.json': ComfyHttpReply(
      200,
      _fixture('templates_index_min.json'),
    ),
  for (final name in _localNames())
    if (!failing.contains(name))
      '/templates/$name.json': ComfyHttpReply(200, _workflowFor(name)),
});

/// The templates snapshot and ComfyUI's nodes on [comfy], with [cache] and
/// [settings] (ComfyUI at its default address).
ProviderContainer _templatesBox({
  required _FakeComfy comfy,
  required ImageEngineCache cache,
  ExtendedAppSettings settings = _comfyui,
}) => ProviderContainer(
  overrides: [
    extendedSettingsProvider.overrideWith((ref) => _Seed(settings)),
    comfyClientProvider.overrideWithValue(comfy.client),
    imageEngineCacheProvider.overrideWithValue(cache),
  ],
);

/// One read of [provider], watched while it runs (an autoDispose provider
/// nobody watches may go before its value comes); after it, nobody
/// watches.
Future<T> _readOnce<T>(
  ProviderContainer c,
  AutoDisposeFutureProvider<T> provider,
) async {
  final sub = c.listen(provider, (_, _) {});
  try {
    return await c.read(provider.future);
  } finally {
    sub.close();
  }
}

/// Everything a template says, as text: two templates read alike when
/// theirs are equal.
String _describe(ComfyTemplate t) => [
  t.name,
  t.title,
  t.description,
  t.category,
  t.tags.join('|'),
  t.models.join('|'),
  t.mediaType,
  '${t.date} ${t.usage} ${t.sizeBytes} ${t.openSource} ${t.minComfy}',
  'read: ${t.workflowRead}',
  for (final f in t.files)
    '${f.directory}/${f.name} ${f.url} ${f.repo} ${f.revision} '
        '${f.repoPath} ${f.bytes} ${f.downloadable}',
  (t.nodeTypes.toList()..sort()).join('|'),
].join('\n');

/// What the cached bodies of templates [version] parse to on this isolate:
/// the index, and each local template with its cached workflow read in.
Future<List<String>> _parsedHere(ImageEngineCache cache, String version) async {
  final folder = 'templates/$version';
  final local = _localNames().toSet();
  final index = parseTemplatesIndex((await cache.read('$folder/index.json'))!);
  final described = <String>[];
  for (final t in index.templates) {
    final body = local.contains(t.name)
        ? await cache.read('$folder/${t.name}.json')
        : null;
    final workflow = body == null ? null : parseTemplateWorkflow(body);
    described.add(
      _describe(
        workflow == null
            ? t
            : t.copyWithWorkflow(
                files: workflow.files,
                nodeTypes: workflow.nodeTypes,
              ),
      ),
    );
  }
  return described;
}

/// Waits in real time, at most 5 s, until [done]: a parse off the UI
/// isolate answers on its own clock.
Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 5000 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

/// The probe on [comfy] and [docker], with [settings] (ComfyUI at its
/// default address) and a look every [every] (one hour: only the first).
ProviderContainer _box({
  required _FakeComfy comfy,
  required FakeComfyContainerControl docker,
  ExtendedAppSettings settings = _comfyui,
  Duration every = const Duration(hours: 1),
}) => ProviderContainer(
  overrides: [
    extendedSettingsProvider.overrideWith((ref) => _Seed(settings)),
    comfyClientProvider.overrideWithValue(comfy.client),
    comfyContainerControlProvider.overrideWithValue(docker),
    comfyProbeEvery.overrideWithValue(every),
  ],
);

void main() {
  group('comfyLiveProvider', () {
    test('with no image engine: one look with no answer, and nothing is '
        'asked', () async {
      final comfy = _answering();
      final docker = FakeComfyContainerControl(lookup: ourComfyContainer());
      final c = _box(
        comfy: comfy,
        docker: docker,
        settings: const ExtendedAppSettings(),
      );
      addTearDown(c.dispose);
      c.listen(comfyLiveProvider, (_, _) {});
      final live = await c.read(comfyLiveProvider.future);
      expect(live.answers, isNull);
      expect(live.stats, isNull);
      expect(live.queue, isNull);
      expect(live.container, isNull);
      await pumpEventQueue();
      expect(comfy.clients, 0);
      expect(comfy.asked, isEmpty);
      expect(docker.calls, isEmpty);
    });

    test(
      'with an address the client refuses: the same, nothing asked',
      () async {
        final comfy = _answering();
        final docker = FakeComfyContainerControl(lookup: ourComfyContainer());
        final c = _box(
          comfy: comfy,
          docker: docker,
          settings: _comfyui.copyWith(
            imageEndpoint: 'http://192.168.0.103:8188',
          ),
        );
        addTearDown(c.dispose);
        c.listen(comfyLiveProvider, (_, _) {});
        expect((await c.read(comfyLiveProvider.future)).answers, isNull);
        await pumpEventQueue();
        expect(comfy.clients, 0);
        expect(comfy.asked, isEmpty);
        expect(docker.calls, isEmpty);
      },
    );

    testWidgets('with ComfyUI answering: what it says and its queue, and '
        'Docker is never asked', (t) async {
      final comfy = _answering();
      final docker = FakeComfyContainerControl(lookup: ourComfyContainer());
      final c = _box(
        comfy: comfy,
        docker: docker,
        every: const Duration(seconds: 4),
      );
      addTearDown(c.dispose);
      final seen = <ComfyLive>[];
      final sub = c.listen<AsyncValue<ComfyLive>>(comfyLiveProvider, (_, next) {
        final live = next.valueOrNull;
        if (next is AsyncData && live != null) seen.add(live);
      });
      await t.pump(Duration.zero);
      await t.pump(const Duration(seconds: 4));
      await t.pump(const Duration(seconds: 4));
      expect(seen, hasLength(3));
      final live = seen.last;
      expect(live.answers, isTrue);
      expect(live.stats?.version, '0.46.0');
      expect(live.queue, (running: 1, pending: 2));
      expect(live.container, isNull);
      expect(comfy.count('/system_stats'), 3);
      expect(comfy.count('/queue'), 3);
      expect(docker.calls, isEmpty);
      sub.close();
      c.dispose();
      await t.pump(Duration.zero);
    });

    testWidgets('with ComfyUI silent: Docker is asked once per look, and the '
        'queue of a silent port never', (t) async {
      final comfy = _FakeComfy();
      final docker = FakeComfyContainerControl(
        lookup: ourComfyContainer(running: false),
      );
      final c = _box(
        comfy: comfy,
        docker: docker,
        every: const Duration(seconds: 4),
      );
      addTearDown(c.dispose);
      final seen = <ComfyLive>[];
      final sub = c.listen<AsyncValue<ComfyLive>>(comfyLiveProvider, (_, next) {
        final live = next.valueOrNull;
        if (next is AsyncData && live != null) seen.add(live);
      });
      await t.pump(Duration.zero);
      expect(docker.calls, ['inspect']);
      await t.pump(const Duration(seconds: 4));
      expect(docker.calls, ['inspect', 'inspect']);
      await t.pump(const Duration(seconds: 4));
      expect(docker.calls, ['inspect', 'inspect', 'inspect']);
      expect(seen, hasLength(3));
      expect(seen.last.answers, isFalse);
      expect(seen.last.stats, isNull);
      expect(seen.last.queue, isNull);
      expect(seen.last.container?.verdict, ContainerVerdict.ours);
      expect(seen.last.container?.info?.running, isFalse);
      expect(comfy.count('/queue'), 0);
      sub.close();
      c.dispose();
      await t.pump(Duration.zero);
    });

    testWidgets('a look whose stats have not come skips the next: two ticks, '
        'one call', (t) async {
      final comfy = _answering()..holds['/system_stats'] = Completer();
      final docker = FakeComfyContainerControl(lookup: ourComfyContainer());
      final c = _box(
        comfy: comfy,
        docker: docker,
        every: const Duration(seconds: 4),
      );
      addTearDown(c.dispose);
      final sub = c.listen(comfyLiveProvider, (_, _) {});
      await t.pump(Duration.zero);
      expect(comfy.count('/system_stats'), 1);
      await t.pump(const Duration(seconds: 4));
      expect(comfy.count('/system_stats'), 1);
      // The answer comes: that look ends, and the next tick looks again.
      comfy.holds
          .remove('/system_stats')!
          .complete(ComfyHttpReply(200, _fixture('system_stats_0.46.json')));
      await t.pump(Duration.zero);
      expect((await c.read(comfyLiveProvider.future)).answers, isTrue);
      await t.pump(const Duration(seconds: 4));
      expect(comfy.count('/system_stats'), 2);
      sub.close();
      c.dispose();
      await t.pump(Duration.zero);
    });

    testWidgets('a Docker that answers slowly is never asked twice at once', (
      t,
    ) async {
      final comfy = _FakeComfy();
      final docker = FakeComfyContainerControl()..inspectHold = Completer();
      final c = _box(
        comfy: comfy,
        docker: docker,
        every: const Duration(seconds: 4),
      );
      addTearDown(c.dispose);
      final sub = c.listen(comfyLiveProvider, (_, _) {});
      await t.pump(Duration.zero);
      for (var tick = 0; tick < 5; tick++) {
        await t.pump(const Duration(seconds: 4));
      }
      expect(docker.calls, ['inspect']);
      expect(comfy.count('/system_stats'), 1);
      docker.inspectHold!.complete(
        const ContainerLookup(
          ContainerVerdict.dockerUnavailable,
          reason: 'Docker non risponde: permesso negato',
        ),
      );
      docker.inspectHold = null;
      await t.pump(Duration.zero);
      final live = await c.read(comfyLiveProvider.future);
      expect(live.answers, isFalse);
      expect(live.container?.reason, 'Docker non risponde: permesso negato');
      await t.pump(const Duration(seconds: 4));
      expect(docker.calls, ['inspect', 'inspect']);
      sub.close();
      c.dispose();
      await t.pump(Duration.zero);
    });

    testWidgets('a door that throws is Docker not answering', (t) async {
      final comfy = _FakeComfy();
      final docker = _ThrowingDoor();
      final c = _box(comfy: comfy, docker: docker);
      addTearDown(c.dispose);
      final sub = c.listen(comfyLiveProvider, (_, _) {});
      await t.pump(Duration.zero);
      final live = await c.read(comfyLiveProvider.future);
      expect(live.answers, isFalse);
      expect(live.container?.verdict, ContainerVerdict.dockerUnavailable);
      expect(live.container?.reason, startsWith('Docker non risponde: '));
      sub.close();
      c.dispose();
      await t.pump(Duration.zero);
    });

    testWidgets('nobody watching: no more looks', (t) async {
      final comfy = _answering();
      final docker = FakeComfyContainerControl(lookup: ourComfyContainer());
      final c = _box(
        comfy: comfy,
        docker: docker,
        every: const Duration(seconds: 4),
      );
      addTearDown(c.dispose);
      final sub = c.listen(comfyLiveProvider, (_, _) {});
      await t.pump(Duration.zero);
      expect(comfy.count('/system_stats'), 1);
      sub.close();
      await t.pump(Duration.zero);
      await t.pump(const Duration(seconds: 20));
      expect(comfy.count('/system_stats'), 1);
      c.dispose();
      await t.pump(Duration.zero);
    });

    // A look whose stats come after nobody watches any more stops there:
    // neither ComfyUI's queue nor Docker is asked for a provider that is
    // gone (task 4, Review Focus 5).
    testWidgets('a look running when the probe goes asks no /queue', (t) async {
      final comfy = _answering()..holds['/system_stats'] = Completer();
      final docker = FakeComfyContainerControl(lookup: ourComfyContainer());
      final c = _box(comfy: comfy, docker: docker);
      addTearDown(c.dispose);
      final sub = c.listen(comfyLiveProvider, (_, _) {});
      await t.pump(Duration.zero);
      expect(comfy.count('/system_stats'), 1);
      sub.close();
      await t.pump(Duration.zero);
      comfy.holds
          .remove('/system_stats')!
          .complete(ComfyHttpReply(200, _fixture('system_stats_0.46.json')));
      await t.pump(Duration.zero);
      expect(comfy.count('/queue'), 0);
      expect(docker.calls, isEmpty);
      c.dispose();
      await t.pump(Duration.zero);
    });

    testWidgets('…nor, its port silent, docker inspect', (t) async {
      final comfy = _FakeComfy()..holds['/system_stats'] = Completer();
      final docker = FakeComfyContainerControl(
        lookup: ourComfyContainer(running: false),
      );
      final c = _box(comfy: comfy, docker: docker);
      addTearDown(c.dispose);
      final sub = c.listen(comfyLiveProvider, (_, _) {});
      await t.pump(Duration.zero);
      expect(comfy.count('/system_stats'), 1);
      sub.close();
      await t.pump(Duration.zero);
      comfy.holds
          .remove('/system_stats')!
          .completeError(const SocketException('Connection refused'));
      await t.pump(Duration.zero);
      expect(docker.calls, isEmpty);
      expect(comfy.count('/queue'), 0);
      c.dispose();
      await t.pump(Duration.zero);
    });

    testWidgets('another address: the looks move there', (t) async {
      final comfy = _answering();
      final docker = FakeComfyContainerControl(lookup: ourComfyContainer());
      final c = _box(
        comfy: comfy,
        docker: docker,
        every: const Duration(seconds: 4),
      );
      addTearDown(c.dispose);
      final sub = c.listen(comfyLiveProvider, (_, _) {});
      await t.pump(Duration.zero);
      expect(comfy.clients, 1);
      await c
          .read(extendedSettingsProvider.notifier)
          .setSettings(
            _comfyui.copyWith(imageEndpoint: 'http://localhost:8190'),
          );
      await t.pump(Duration.zero);
      expect(comfy.clients, 2);
      await c
          .read(extendedSettingsProvider.notifier)
          .setSettings(const ExtendedAppSettings());
      await t.pump(Duration.zero);
      final asked = comfy.asked.length;
      await t.pump(const Duration(seconds: 20));
      expect(comfy.asked, hasLength(asked));
      expect((await c.read(comfyLiveProvider.future)).answers, isNull);
      sub.close();
      c.dispose();
      await t.pump(Duration.zero);
    });
  });

  group('comfyTemplatesProvider', () {
    late Directory tmp;
    late ImageEngineCache cache;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('comfy_templates_test-');
      cache = ImageEngineCache(root: p.join(tmp.path, 'image_engine'));
    });

    tearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    /// One read of the snapshot on [comfy], in a container of its own: a
    /// page opened again, or the app started again, on the same cache.
    Future<TemplatesSnapshot?> readOn(
      _FakeComfy comfy, {
      ExtendedAppSettings settings = _comfyui,
    }) async {
      final c = _templatesBox(comfy: comfy, cache: cache, settings: settings);
      addTearDown(c.dispose);
      return _readOnce(c, comfyTemplatesProvider);
    }

    test(
      'with ComfyUI answering: the index once and each local workflow '
      'once, cached by the templates version; a partner workflow never',
      () async {
        final comfy = _templatesAnswering();
        final before = DateTime.now();
        final snapshot = await readOn(comfy);
        final after = DateTime.now();

        expect(snapshot, isNotNull);
        expect(snapshot!.version, '0.11.114');
        expect(snapshot.fromCache, isFalse);
        expect(snapshot.skipped, 0);
        expect(snapshot.readAt.isBefore(before), isFalse);
        expect(snapshot.readAt.isAfter(after), isFalse);
        expect([
          for (final t in snapshot.templates) t.name,
        ], _fixtureTemplates().keys.toList());

        expect(comfy.count('/templates/index.json'), 1);
        for (final name in _localNames()) {
          expect(comfy.count('/templates/$name.json'), 1, reason: name);
        }
        for (final name in _partnerNames()) {
          expect(comfy.count('/templates/$name.json'), 0, reason: name);
        }

        final read = {
          for (final t in snapshot.templates)
            if (t.workflowRead) t.name,
        };
        expect(read, _localNames().toSet());
        final zImage = snapshot.templates.firstWhere(
          (t) => t.name == 'image_z_image_turbo',
        );
        expect(
          [for (final f in zImage.files) '${f.directory}/${f.name}'],
          unorderedEquals([
            'text_encoders/qwen_3_4b.safetensors',
            'vae/ae.safetensors',
            'diffusion_models/z_image_turbo_bf16.safetensors',
          ]),
        );

        expect(
          await cache.read('templates/0.11.114/index.json'),
          _fixture('templates_index_min.json'),
        );
        expect(
          await cache.read('templates/0.11.114/image_z_image_turbo.json'),
          _fixture('template_z_image_turbo.json'),
        );
        expect(
          await cache.read('templates/0.11.114/api_ideogram_v4_6_t2i.json'),
          isNull,
        );
      },
    );

    test('a second read with the cache filled asks for no template', () async {
      final comfy = _templatesAnswering();
      final first = await readOn(comfy);
      final second = await readOn(comfy);

      expect(comfy.count('/system_stats'), 2);
      expect(comfy.count('/templates/index.json'), 1);
      for (final name in _localNames()) {
        expect(comfy.count('/templates/$name.json'), 1, reason: name);
      }
      expect(second!.fromCache, isFalse);
      expect(second.version, '0.11.114');
      expect(second.readAt.isBefore(first!.readAt), isFalse);
      expect(
        [
          for (final t in second.templates)
            if (t.workflowRead) t.name,
        ],
        [
          for (final t in first.templates)
            if (t.workflowRead) t.name,
        ],
      );
    });

    test('a workflow that does not come stays unread and is asked again at '
        'the next read', () async {
      final failing = _templatesAnswering(failing: {'video_wan2_2_5B_ti2v'});
      final first = await readOn(failing);
      final wan = first!.templates.firstWhere(
        (t) => t.name == 'video_wan2_2_5B_ti2v',
      );
      expect(wan.workflowRead, isFalse);
      expect(
        await cache.read('templates/0.11.114/video_wan2_2_5B_ti2v.json'),
        isNull,
      );

      final answering = _templatesAnswering();
      final second = await readOn(answering);
      expect(answering.count('/templates/video_wan2_2_5B_ti2v.json'), 1);
      expect(answering.count('/templates/index.json'), 0);
      expect(answering.count('/templates/image_z_image_turbo.json'), 0);
      expect(
        second!.templates
            .firstWhere((t) => t.name == 'video_wan2_2_5B_ti2v')
            .workflowRead,
        isTrue,
      );
    });

    test('four workflows at a time', () async {
      final names = _localNames();
      final comfy = _templatesAnswering();
      for (final name in names) {
        comfy.holds['/templates/$name.json'] = Completer();
      }
      final c = _templatesBox(comfy: comfy, cache: MemoryImageEngineCache());
      addTearDown(c.dispose);
      final sub = c.listen(comfyTemplatesProvider, (_, _) {});
      addTearDown(sub.close);
      final snapshot = c.read(comfyTemplatesProvider.future);

      List<String> waiting() => [
        for (final name in names)
          if (comfy.count('/templates/$name.json') == 1 &&
              !comfy.holds['/templates/$name.json']!.isCompleted)
            name,
      ];
      for (var answered = 0; answered < names.length; answered++) {
        final expected = math.min(4, names.length - answered);
        // The first ones wait for the index, parsed off the UI isolate.
        await _until(() => waiting().length >= expected);
        // A fifth, if one could start, would be asked by now.
        await pumpEventQueue();
        final now = waiting();
        expect(now, hasLength(expected));
        comfy.holds['/templates/${now.first}.json']!.complete(
          const ComfyHttpReply(200, _tinyWorkflow),
        );
      }
      final read = (await snapshot)!.templates.where((t) => t.workflowRead);
      expect(read, hasLength(names.length));
    });

    test('with ComfyUI silent: the cached snapshot, from the cache, with '
        'when it was read', () async {
      final first = await readOn(_templatesAnswering());
      final silent = _FakeComfy();
      final snapshot = await readOn(silent);

      expect(silent.asked, ['/system_stats']);
      expect(snapshot, isNotNull);
      expect(snapshot!.fromCache, isTrue);
      expect(snapshot.version, '0.11.114');
      expect(snapshot.readAt, first!.readAt);
      expect(snapshot.skipped, 0);
      expect(
        [for (final t in snapshot.templates) t.name],
        [for (final t in first.templates) t.name],
      );
      expect({
        for (final t in snapshot.templates)
          if (t.workflowRead) t.name,
      }, _localNames().toSet());
    });

    test('with ComfyUI silent and nothing cached: null', () async {
      final silent = _FakeComfy();
      expect(await readOn(silent), isNull);
      expect(silent.asked, ['/system_stats']);
    });

    test(
      'with ComfyUI silent: the version read last, even an older one',
      () async {
        await readOn(_templatesAnswering(version: '0.12.0'));
        final last = await readOn(_templatesAnswering());
        final snapshot = await readOn(_FakeComfy());
        expect(await cache.versions(), ['0.11.114', '0.12.0']);
        expect(snapshot!.version, '0.11.114');
        expect(snapshot.readAt, last!.readAt);
      },
    );

    test('ComfyUI answering without its index: the cached snapshot', () async {
      final first = await readOn(_templatesAnswering());
      final noIndex = _templatesAnswering(version: '0.12.0', index: false);
      final snapshot = await readOn(noIndex);
      expect(noIndex.count('/templates/index.json'), 1);
      expect(snapshot!.fromCache, isTrue);
      expect(snapshot.version, '0.11.114');
      expect(snapshot.readAt, first!.readAt);
    });

    test('ComfyUI without a templates version: read as it is, nothing '
        'cached', () async {
      final comfy = _templatesAnswering(version: null);
      final first = await readOn(comfy);
      expect(first!.fromCache, isFalse);
      expect(first.version, '');
      expect(first.templates.where((t) => t.workflowRead), isNotEmpty);
      expect(await cache.versions(), isEmpty);
      await readOn(comfy);
      expect(comfy.count('/templates/index.json'), 2);
    });

    test(
      'with no image engine: null, nothing asked, nothing written',
      () async {
        final comfy = _templatesAnswering();
        expect(
          await readOn(comfy, settings: const ExtendedAppSettings()),
          isNull,
        );
        expect(comfy.asked, isEmpty);
        expect(tmp.listSync(), isEmpty);
      },
    );

    test('a snapshot, live or from the cache, is what its bodies parse to '
        'on the UI isolate', () async {
      final live = await readOn(_templatesAnswering());
      final cached = await readOn(_FakeComfy());
      final here = await _parsedHere(cache, '0.11.114');
      expect(here, hasLength(_fixtureTemplates().length));
      expect([for (final t in live!.templates) _describe(t)], here);
      expect([for (final t in cached!.templates) _describe(t)], here);
    });

    test('a new templates version keeps the cache to the two ComfyUI gave '
        'last', () async {
      await readOn(_templatesAnswering(version: '0.10.0'));
      await readOn(_templatesAnswering(version: '0.11.0'));
      expect(await cache.versions(), ['0.10.0', '0.11.0']);
      await readOn(_templatesAnswering(version: '0.12.0'));
      expect(await cache.versions(), ['0.11.0', '0.12.0']);
      expect(await cache.read('templates/0.10.0/index.json'), isNull);
    });

    test('after a rollback the version read last stays, the highest '
        'goes', () async {
      await readOn(_templatesAnswering(version: '0.12.0'));
      await readOn(_templatesAnswering(version: '0.11.0'));
      await readOn(_templatesAnswering(version: '0.10.0'));
      expect(await cache.versions(), ['0.10.0', '0.11.0']);
      final snapshot = await readOn(_FakeComfy());
      expect(snapshot!.version, '0.10.0');
    });

    test('a version read again from the cache removes nothing', () async {
      for (final version in ['0.10.0', '0.11.0', '0.12.0']) {
        await cache.write(
          'templates/$version/index.json',
          _fixture('templates_index_min.json'),
        );
      }
      final comfy = _templatesAnswering(version: '0.11.0');
      await readOn(comfy);
      expect(comfy.count('/templates/index.json'), 0);
      expect(await cache.versions(), ['0.10.0', '0.11.0', '0.12.0']);
    });

    test('pruning touches only the old versions\' folders, and follows no '
        'link', () async {
      final outside = Directory(p.join(tmp.path, 'outside'))..createSync();
      File(p.join(outside.path, 'keep.txt')).writeAsStringSync('intatto');
      await readOn(_templatesAnswering(version: '0.10.0'));
      await cache.write('suggestions.json', '{}');
      final templates = p.join(cache.root, 'templates');
      Link(p.join(templates, '0.10.0', 'escape')).createSync(outside.path);
      Link(p.join(templates, '0.9.0')).createSync(outside.path);
      Directory(p.join(templates, 'non una versione')).createSync();
      await readOn(_templatesAnswering(version: '0.11.0'));
      await readOn(_templatesAnswering(version: '0.12.0'));

      expect(await cache.versions(), ['0.11.0', '0.12.0', 'non una versione']);
      expect(
        FileSystemEntity.typeSync(
          p.join(templates, '0.9.0'),
          followLinks: false,
        ),
        FileSystemEntityType.link,
      );
      expect(outside.listSync().map((e) => p.basename(e.path)), ['keep.txt']);
      expect(await cache.read('suggestions.json'), '{}');
    });
  });

  group('comfyNodeFactsProvider', () {
    /// ComfyUI answering `/api/features` with [boot] and `/object_info`
    /// with the fixture (when [objectInfo]).
    _FakeComfy nodesAnswering({
      String boot = 'boot-1',
      bool objectInfo = true,
    }) => _FakeComfy({
      '/api/features': ComfyHttpReply(200, '{"server_boot_id": "$boot"}'),
      if (objectInfo)
        '/object_info': ComfyHttpReply(200, _fixture('object_info_min.json')),
    });

    ProviderContainer box(
      _FakeComfy comfy, {
      ExtendedAppSettings settings = _comfyui,
    }) {
      final c = _templatesBox(
        comfy: comfy,
        cache: MemoryImageEngineCache(),
        settings: settings,
      );
      addTearDown(c.dispose);
      return c;
    }

    test('/object_info once per boot of ComfyUI, kept while nobody watches, '
        'and read again after a new boot', () async {
      final comfy = nodesAnswering();
      final c = box(comfy);
      final first = await _readOnce(c, comfyNodeFactsProvider);
      expect(first, isNotNull);
      expect(first!.customPacks, {'websocket_image_save'});
      await pumpEventQueue();
      expect(c.exists(comfyNodeFactsProvider), isFalse);

      final second = await _readOnce(c, comfyNodeFactsProvider);
      expect(second, same(first));
      expect(comfy.count('/api/features'), 2);
      expect(comfy.count('/object_info'), 1);

      comfy.replies['/api/features'] = const ComfyHttpReply(
        200,
        '{"server_boot_id": "boot-2"}',
      );
      await pumpEventQueue();
      final third = await _readOnce(c, comfyNodeFactsProvider);
      expect(third, isNotNull);
      expect(third, isNot(same(first)));
      expect(comfy.count('/object_info'), 2);
    });

    test(
      'with ComfyUI silent: null, and /object_info is never asked',
      () async {
        final silent = _FakeComfy();
        expect(await _readOnce(box(silent), comfyNodeFactsProvider), isNull);
        expect(silent.asked, ['/api/features']);
      },
    );

    test('an /object_info that does not come is asked again at the next '
        'read', () async {
      final comfy = nodesAnswering(objectInfo: false);
      final c = box(comfy);
      expect(await _readOnce(c, comfyNodeFactsProvider), isNull);
      comfy.replies['/object_info'] = ComfyHttpReply(
        200,
        _fixture('object_info_min.json'),
      );
      await pumpEventQueue();
      expect(await _readOnce(c, comfyNodeFactsProvider), isNotNull);
      expect(comfy.count('/object_info'), 2);
    });

    test('with no image engine: null, nothing asked', () async {
      final comfy = nodesAnswering();
      final c = box(comfy, settings: const ExtendedAppSettings());
      expect(await _readOnce(c, comfyNodeFactsProvider), isNull);
      expect(comfy.asked, isEmpty);
    });
  });

  group('the pages\' doors (spec §10.4)', () {
    test('a workflow opens by its name, at the root of the address', () {
      expect(
        comfyTemplateUrl('http://127.0.0.1:8188', 'image_z_image_turbo'),
        Uri.parse('http://127.0.0.1:8188/?template=image_z_image_turbo'),
      );
      expect(
        comfyTemplateUrl('127.0.0.1:8188/', 'utility_z_image_turbo_2k.app'),
        Uri.parse(
          'http://127.0.0.1:8188/?template=utility_z_image_turbo_2k.app',
        ),
      );
      expect(
        comfyHomeUrl('http://localhost:8188/'),
        Uri.parse('http://localhost:8188/'),
      );
    });

    test('no address for a name ComfyUI does not serve, nor for an address '
        'the app refuses', () {
      for (final name in ['', '../x', 'a b', 'x?y=1', 'x#y', 'a/b']) {
        expect(
          () => comfyTemplateUrl('http://127.0.0.1:8188', name),
          throwsArgumentError,
          reason: name,
        );
      }
      for (final endpoint in ['http://192.168.1.5:8188', 'https://x:8188']) {
        expect(
          () => comfyTemplateUrl(endpoint, 'image_z_image_turbo'),
          throwsArgumentError,
          reason: endpoint,
        );
        expect(() => comfyHomeUrl(endpoint), throwsArgumentError);
      }
    });

    /// ComfyUI's previews, faked: [answer] says the bytes of a path (null:
    /// none), and each fetch waits for [gate] when it is set.
    ({ProviderContainer c, List<String> asked, int Function() most}) previews({
      List<int>? Function(String path)? answer,
      Completer<void>? gate,
      ExtendedAppSettings settings = _comfyui,
    }) {
      final asked = <String>[];
      var running = 0;
      var most = 0;
      final c = ProviderContainer(
        overrides: [
          extendedSettingsProvider.overrideWith((ref) => _Seed(settings)),
          comfyClientProvider.overrideWithValue(
            (endpoint) => fakeComfyClient(
              endpoint,
              getBytes: (url, timeout, maxBytes) async {
                asked.add(url.path);
                running++;
                most = math.max(most, running);
                try {
                  if (gate != null) await gate.future;
                  return answer == null ? const [1, 2, 3] : answer(url.path);
                } finally {
                  running--;
                }
              },
            ),
          ),
        ],
      );
      addTearDown(c.dispose);
      return (c: c, asked: asked, most: () => most);
    }

    test(
      'a preview is asked once and kept in memory, four at a time',
      () async {
        final gate = Completer<void>();
        final p = previews(gate: gate);
        final subs = [
          for (var i = 0; i < 6; i++)
            p.c.listen(comfyTemplateThumbnailProvider('t$i'), (_, _) {}),
        ];
        await pumpEventQueue();
        expect(p.asked, hasLength(4));
        gate.complete();
        await pumpEventQueue();
        expect(p.asked, [for (var i = 0; i < 6; i++) '/templates/t$i-1.webp']);
        expect(p.most(), 4);
        for (final sub in subs) {
          sub.close();
        }
        await pumpEventQueue();
        expect(await _readOnce(p.c, comfyTemplateThumbnailProvider('t0')), [
          1,
          2,
          3,
        ]);
        expect(p.asked, hasLength(6));
      },
    );

    test('a preview that does not come is asked again next time', () async {
      final p = previews(answer: (path) => null);
      expect(await _readOnce(p.c, comfyTemplateThumbnailProvider('a')), isNull);
      await pumpEventQueue();
      expect(await _readOnce(p.c, comfyTemplateThumbnailProvider('a')), isNull);
      expect(p.asked, ['/templates/a-1.webp', '/templates/a-1.webp']);
    });

    test('with no image engine: no preview, nothing asked', () async {
      final p = previews(settings: const ExtendedAppSettings());
      expect(await _readOnce(p.c, comfyTemplateThumbnailProvider('a')), isNull);
      expect(p.asked, isEmpty);
    });

    test('the user\'s workflows: ComfyUI\'s list, sorted; none when it is '
        'silent or not the image engine', () async {
      final comfy = _FakeComfy({
        '/api/userdata': const ComfyHttpReply(
          200,
          '["ritratto.json", "Animali.json", "note.txt"]',
        ),
      });
      final c = _templatesBox(comfy: comfy, cache: MemoryImageEngineCache());
      addTearDown(c.dispose);
      expect(await _readOnce(c, comfyUserWorkflowsProvider), [
        'Animali.json',
        'ritratto.json',
      ]);

      final silent = _templatesBox(
        comfy: _FakeComfy(),
        cache: MemoryImageEngineCache(),
      );
      addTearDown(silent.dispose);
      expect(await _readOnce(silent, comfyUserWorkflowsProvider), isEmpty);

      final none = _FakeComfy({
        '/api/userdata': const ComfyHttpReply(200, '["ritratto.json"]'),
      });
      final off = _templatesBox(
        comfy: none,
        cache: MemoryImageEngineCache(),
        settings: const ExtendedAppSettings(),
      );
      addTearDown(off.dispose);
      expect(await _readOnce(off, comfyUserWorkflowsProvider), isEmpty);
      expect(none.asked, isEmpty);
    });
  });

  group('the doors', () {
    test('a look every four seconds; ComfyUI at the address it is given', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect(c.read(comfyProbeEvery), const Duration(seconds: 4));
      expect(
        c.read(comfyClientProvider)('http://127.0.0.1:8188').baseUrl,
        'http://127.0.0.1:8188',
      );
    });

    test('the cache in ~/.brainiac/image_engine; in the fakes, in memory', () {
      final real = ProviderContainer();
      addTearDown(real.dispose);
      expect(real.read(imageEngineCacheProvider).root, ImageEngineCache().root);
      final faked = ProviderContainer(overrides: imageFakes());
      addTearDown(faked.dispose);
      expect(
        faked.read(imageEngineCacheProvider),
        isA<MemoryImageEngineCache>(),
      );
    });
  });

  // Task 21, fix round 1: ComfyUI started or stopped from outside.
  group('comfyReadAgainOnFlipProvider', () {
    test('ComfyUI is read again when the probe flips, both ways; never at '
        'a look that does not flip, nor at the first look', () async {
      final looks = StreamController<ComfyLive>();
      addTearDown(looks.close);
      var stats = 0, loaders = 0, nodes = 0, templates = 0;
      final c = ProviderContainer(
        overrides: [
          extendedSettingsProvider.overrideWith((ref) => _Seed(_comfyui)),
          ...imageFakes(liveStream: looks.stream),
          comfyStatsProvider.overrideWith((ref, endpoint) async {
            stats++;
            return null;
          }),
          comfyLoadersProvider.overrideWith((ref, endpoint) async {
            loaders++;
            return null;
          }),
          comfyNodeFactsProvider.overrideWith((ref) async {
            nodes++;
            return null;
          }),
          comfyTemplatesProvider.overrideWith((ref) async {
            templates++;
            return null;
          }),
        ],
      );
      addTearDown(c.dispose);
      // Read as the card and the pages read them, and the trigger alive as
      // the card keeps it.
      const at = 'http://127.0.0.1:8188';
      for (final read in <ProviderListenable<Object?>>[
        comfyStatsProvider(at),
        comfyLoadersProvider(at),
        comfyNodeFactsProvider,
        comfyTemplatesProvider,
        comfyReadAgainOnFlipProvider,
      ]) {
        c.listen(read, (_, _) {});
      }
      await pumpEventQueue();
      (int, int, int, int) reads() => (stats, loaders, nodes, templates);
      Future<void> look(ComfyLive live) async {
        looks.add(live);
        await pumpEventQueue();
      }

      expect(reads(), (1, 1, 1, 1));
      await look(const ComfyLive(answers: false));
      expect(reads(), (1, 1, 1, 1), reason: 'the first look');
      await look(const ComfyLive(answers: false));
      expect(reads(), (1, 1, 1, 1), reason: 'still silent');
      await look(const ComfyLive(answers: true));
      expect(reads(), (2, 2, 2, 2), reason: 'started from a terminal');
      await look(
        const ComfyLive(answers: true, queue: (running: 1, pending: 0)),
      );
      expect(reads(), (2, 2, 2, 2), reason: 'still answering, busier');
      await look(const ComfyLive(answers: false));
      expect(reads(), (3, 3, 3, 3), reason: 'stopped from a terminal');
      // Nothing asked of the probe: «Nessuno» or a refused address.
      await look(const ComfyLive());
      expect(reads(), (3, 3, 3, 3), reason: 'nothing asked');
    });
  });
}

/// A door whose inspect throws instead of turning the failure into a
/// reason.
class _ThrowingDoor extends FakeComfyContainerControl {
  @override
  Future<ContainerLookup> inspect() async {
    calls.add('inspect');
    throw StateError('docker inspect illeggibile');
  }
}
